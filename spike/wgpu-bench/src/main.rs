//! The WebGPU spike's renderer, run natively through wgpu: the same scenes,
//! the same WGSL shaders, the same checks and timings as the web page
//! (spike/webgpu), so native and browser can be compared on one machine.
//!
//!   wgpu-bench <scene> [parity] [loop] [bench] [readback] [--batch N] [--json out.json]
//!
//! <scene> is a folder under spike/webgpu/scenes (or a path to one). With no
//! tests named, it runs all of them. A human summary goes to stdout; --json
//! writes the results in the page's format.

mod renderer;
mod wgsl;

use renderer::Renderer;
use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use std::time::Instant;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut scene_arg = None;
    let mut tests = vec![];
    let mut batch = 240usize;
    let mut json_out = None;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--batch" => { i += 1; batch = args[i].parse().expect("--batch N"); }
            "--json" => { i += 1; json_out = Some(PathBuf::from(&args[i])); }
            t @ ("parity" | "loop" | "bench" | "readback") => tests.push(t.to_string()),
            s if scene_arg.is_none() => scene_arg = Some(s.to_string()),
            other => fail(&format!("unknown argument {other}")),
        }
        i += 1;
    }
    let Some(scene_arg) = scene_arg else { fail("usage: wgpu-bench <scene> [parity] [loop] [bench] [readback] [--batch N] [--json out.json]") };
    if tests.is_empty() { tests = ["parity", "loop", "bench", "readback"].map(String::from).to_vec(); }

    let root = spike_root();
    let scene_dir = if Path::new(&scene_arg).is_dir() { PathBuf::from(&scene_arg) } else { root.join("webgpu/scenes").join(&scene_arg) };
    let scene: Value = serde_json::from_slice(&std::fs::read(scene_dir.join("scene.json")).unwrap_or_else(|e| fail(&format!("{}: {e}", scene_dir.display()))))
        .expect("scene.json");
    let shaders = root.join("webgpu/shaders");

    let t0 = Instant::now();
    let gpu = renderer::Gpu::new();
    let device_ms = ms(t0);
    println!("{} ({:?}), device in {:.0} ms", gpu.info.name, gpu.info.backend, device_ms);

    let mut results = serde_json::Map::new();
    results.insert("adapter".into(), json!({ "name": gpu.info.name, "backend": format!("{:?}", gpu.info.backend), "driver": gpu.info.driver_info }));
    results.insert("deviceMs".into(), json!(r3(device_ms)));

    for test in &tests {
        let r = match test.as_str() {
            "parity" => parity(&gpu, &scene, &scene_dir, &shaders),
            "loop" => loop_check(&gpu, &scene, &scene_dir, &shaders),
            "bench" => bench(&gpu, &scene, &scene_dir, &shaders, batch),
            "readback" => readback(&gpu, &scene, &scene_dir, &shaders),
            _ => unreachable!(),
        };
        results.insert(test.clone(), r);
    }
    if let Some(p) = json_out {
        std::fs::write(&p, serde_json::to_string_pretty(&Value::Object(results)).unwrap()).expect("write json");
    }
}

fn parity(gpu: &renderer::Gpu, scene: &Value, dir: &Path, shaders: &Path) -> Value {
    let t0 = Instant::now();
    let mut r = Renderer::new(gpu, scene, dir, shaders, wgpu::TextureFormat::Rgba32Float);
    let prepare_ms = ms(t0);
    let mut frames = vec![];
    for rf in scene["references"].as_array().unwrap() {
        let (w, h) = (rf["width"].as_u64().unwrap() as u32, rf["height"].as_u64().unwrap() as u32);
        let phase = rf["phase"].as_f64().unwrap() as f32;
        let metal: Vec<f32> = std::fs::read(dir.join(rf["file"].as_str().unwrap())).expect("reference frame")
            .chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect();
        let native = r.render_pixels(phase, w, h);
        let c = compare(&native, &metal);
        println!("parity {phase:.2}: max {:.3} codes, mean {:.4}, over ½ code {} px", c.max_codes, c.mean_codes, c.over_half);
        frames.push(json!({ "phase": phase, "maxCodes": r3(c.max_codes), "meanCodes": r3(c.mean_codes), "pixelsOverHalfCode": c.over_half, "pixels": c.pixels }));
    }
    if !r.problems.is_empty() { println!("settings problems: {:?}", r.problems); }
    json!({ "prepareMs": r3(prepare_ms), "settingsProblems": r.problems, "frames": frames })
}

fn loop_check(gpu: &renderer::Gpu, scene: &Value, dir: &Path, shaders: &Path) -> Value {
    let mut r = Renderer::new(gpu, scene, dir, shaders, wgpu::TextureFormat::Rgba32Float);
    let (w, h) = (960, 540);
    let n = scene["frameCount"].as_u64().unwrap() as usize;
    let p0 = r.render_pixels(0.0, w, h);
    let p1 = r.render_pixels(1.0, w, h);
    let join = compare(&r.render_pixels((n - 1) as f32 / n as f32, w, h), &p0).mean_codes;
    let steps: Vec<f64> = [1, n / 3, 2 * n / 3].iter().map(|&f| {
        let a = r.render_pixels(f as f32 / n as f32, w, h);
        let b = r.render_pixels((f - 1) as f32 / n as f32, w, h);
        compare(&a, &b).mean_codes
    }).collect();
    let exact = p0 == p1;
    let ok = join <= 2.0 * steps.iter().cloned().fold(0.0, f64::max) + 1e-3;
    println!("loop: phase 1 equals phase 0: {exact}; join {join:.3} vs {:?}: {}", steps.iter().map(|s| r3(*s)).collect::<Vec<_>>(), if ok { "ok" } else { "STEP" });
    json!({ "phase1EqualsPhase0": exact, "joinStepMeanCodes": r3(join), "otherStepsMeanCodes": steps.iter().map(|s| r3(*s)).collect::<Vec<_>>(), "joinOK": ok })
}

/// As the page's bench: 60 frames waited for one by one (GPU time from
/// timestamps), then 240 frames queued back to back, in batches.
fn bench(gpu: &renderer::Gpu, scene: &Value, dir: &Path, shaders: &Path, batch: usize) -> Value {
    let mut r = Renderer::new(gpu, scene, dir, shaders, wgpu::TextureFormat::Rgba16Float);
    let mut sizes = vec![];
    for height in [360u32, 540, 720, 1080] {
        let width = height * 16 / 9;
        let (mut gpu_ms, mut wall) = (vec![], vec![]);
        for i in 0..60 {
            let (g, w) = r.timed_frame(i as f32 / 60.0, width, height);
            if i >= 5 { if let Some(g) = g { gpu_ms.push(g); } wall.push(w); }
        }
        let n = 240;
        let t0 = Instant::now();
        let mut previous: Option<wgpu::SubmissionIndex> = None;
        let mut i = 0;
        while i < n {
            let mut last = None;
            for j in i..(i + batch).min(n) {
                let mut enc = gpu.device.create_command_encoder(&Default::default());
                r.encode(j as f32 / n as f32, width, height, &mut enc, false);
                last = gpu.queue.submit([enc.finish()]);
            }
            if let Some(p) = previous.take() { gpu.wait_for(p); }
            previous = last;
            i += batch;
        }
        if let Some(p) = previous { gpu.wait_for(p); }
        let queued = ms(t0) / n as f64;
        let gm = if gpu_ms.is_empty() { None } else { Some(median(&gpu_ms)) };
        println!("bench {height}p: queued {queued:.3} ms/frame ({:.0} fps), gpu median {}, waited median {:.3}",
                 1000.0 / queued, gm.map(|g| format!("{g:.3}")).unwrap_or("n/a".into()), median(&wall));
        sizes.push(json!({ "width": width, "height": height, "gpuMedianMs": gm.map(r3), "waitedWallMedianMs": r3(median(&wall)),
                           "queuedMsPerFrame": r3(queued), "queuedFps": (1000.0 / queued).round() }));
    }
    json!({ "batch": batch, "timestampQuery": gpu.timestamps, "sizes": sizes, "compileMs": r.compile_ms })
}

/// Reading frames back to the CPU, as the brightness and flashing checks
/// (every frame of the loop at 192x108) and the parity checks (a whole
/// frame) do.
fn readback(gpu: &renderer::Gpu, scene: &Value, dir: &Path, shaders: &Path) -> Value {
    let mut r = Renderer::new(gpu, scene, dir, shaders, wgpu::TextureFormat::Rgba16Float);
    // One 1080p frame: render, copy, map, read. Median of 20 after 3 warm-up.
    let mut full = vec![];
    for i in 0..23 {
        let t0 = Instant::now();
        let px = r.render_bytes(i as f32 / 23.0, 1920, 1080);
        std::hint::black_box(&px);
        if i >= 3 { full.push(ms(t0)); }
    }
    // The whole loop at 192x108, read back in batches of 60 frames.
    let n = scene["frameCount"].as_u64().unwrap() as usize;
    let t0 = Instant::now();
    let checksum = r.render_loop_small(n, 192, 108, 60);
    let loop_ms = ms(t0);
    println!("readback: 1080p frame {:.3} ms (median); whole loop at 192x108 ({n} frames) {:.0} ms, {:.3} ms/frame", median(&full), loop_ms, loop_ms / n as f64);
    json!({ "fullFrame1080pMedianMs": r3(median(&full)), "smallLoopFrames": n, "smallLoopMs": r3(loop_ms),
            "smallLoopMsPerFrame": r3(loop_ms / n as f64), "checksum": checksum })
}

struct Comparison { max_codes: f64, mean_codes: f64, over_half: usize, pixels: usize }

/// As the page's compare(): the largest channel difference per pixel, in codes of 255.
fn compare(a: &[f32], b: &[f32]) -> Comparison {
    let (mut max, mut sum, mut over_half) = (0f64, 0f64, 0usize);
    let pixels = a.len() / 4;
    for p in 0..pixels {
        let mut m = 0f64;
        for c in 0..3 { m = m.max((a[p * 4 + c] as f64 - b[p * 4 + c] as f64).abs()); }
        sum += m;
        max = max.max(m);
        if m > 0.5 / 255.0 { over_half += 1; }
    }
    Comparison { max_codes: max * 255.0, mean_codes: sum / pixels as f64 * 255.0, over_half, pixels }
}

fn spike_root() -> PathBuf { PathBuf::from(env!("CARGO_MANIFEST_DIR")).parent().unwrap().to_path_buf() }
fn ms(t: Instant) -> f64 { t.elapsed().as_secs_f64() * 1000.0 }
fn r3(x: f64) -> f64 { (x * 1000.0).round() / 1000.0 }
fn median(a: &[f64]) -> f64 { let mut s = a.to_vec(); s.sort_by(|x, y| x.partial_cmp(y).unwrap()); s[s.len() / 2] }
fn fail(msg: &str) -> ! { eprintln!("{msg}"); std::process::exit(1) }
