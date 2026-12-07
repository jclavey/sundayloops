//! A port of the spike's renderer.js to wgpu: composites a scene's layers at
//! a phase in one compute pass, ping-ponging two textures; one submit per
//! frame. Kept as close to the page as possible so the timings compare.

use crate::wgsl::{self, Reflection};
use serde_json::Value;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::time::Instant;

pub struct Gpu {
    pub device: wgpu::Device,
    pub queue: wgpu::Queue,
    pub info: wgpu::AdapterInfo,
    pub timestamps: bool,
}

impl Gpu {
    /// The discrete GPU (high performance), as the app and the page ask for.
    pub fn new() -> Gpu {
        let mut desc = wgpu::InstanceDescriptor::new_without_display_handle();
        desc.backends = wgpu::Backends::PRIMARY;
        let instance = wgpu::Instance::new(desc);
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance, ..Default::default()
        })).expect("no GPU adapter");
        let timestamps = adapter.features().contains(wgpu::Features::TIMESTAMP_QUERY);
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
            required_features: if timestamps { wgpu::Features::TIMESTAMP_QUERY } else { wgpu::Features::empty() },
            ..Default::default()
        })).expect("no device");
        device.on_uncaptured_error(std::sync::Arc::new(|e| panic!("wgpu: {e}")));
        Gpu { device, queue, info: adapter.get_info(), timestamps }
    }

    pub fn wait_for(&self, index: wgpu::SubmissionIndex) {
        self.device.poll(wgpu::PollType::Wait { submission_index: Some(index), timeout: None }).expect("poll");
    }

    pub fn wait(&self) {
        self.device.poll(wgpu::PollType::wait_indefinitely()).expect("poll");
    }

    fn read(&self, buffer: &wgpu::Buffer) -> Vec<u8> {
        let slice = buffer.slice(..);
        slice.map_async(wgpu::MapMode::Read, |r| r.expect("map"));
        self.wait();
        let out = slice.get_mapped_range().expect("mapped").to_vec();
        buffer.unmap();
        out
    }
}

/// WGPU_BENCH_CHECKS=none drops the shader runtime checks wgpu adds (bounds
/// checks, loop bounding, integer division checks); =bounds keeps only the
/// bounds checks; =loops keeps only loop bounding. Default: all, as safe wgpu.
fn shader_module(d: &wgpu::Device, label: &str, code: String) -> wgpu::ShaderModule {
    let desc = wgpu::ShaderModuleDescriptor { label: Some(label), source: wgpu::ShaderSource::Wgsl(code.into()) };
    let mut checks = wgpu::ShaderRuntimeChecks::unchecked();
    match std::env::var("WGPU_BENCH_CHECKS").as_deref() {
        Ok("none") => {}
        Ok("bounds") => checks.bounds_checks = true,
        Ok("loops") => checks.force_loop_bounding = true,
        _ => return d.create_shader_module(desc),
    }
    // Safety: the spike's own shaders, checked for correctness against Metal.
    unsafe { d.create_shader_module_trusted(desc, checks) }
}

struct Kernel { pipeline: wgpu::ComputePipeline, refl: Reflection }

struct LayerResources { uniforms: wgpu::Buffer, settings: wgpu::Buffer, images: Vec<(u32, wgpu::TextureView)> }

pub struct Renderer<'a> {
    gpu: &'a Gpu,
    scene: &'a Value,
    format: wgpu::TextureFormat,
    kernels: HashMap<String, Kernel>,
    layers: Vec<LayerResources>,
    sampler: wgpu::Sampler,
    textures: Vec<wgpu::Texture>,
    bind_groups: Vec<wgpu::BindGroup>,
    size: (u32, u32),
    queries: Option<(wgpu::QuerySet, wgpu::Buffer)>,
    pub problems: HashMap<String, Vec<String>>,
    pub compile_ms: HashMap<String, f64>,
}

impl<'a> Renderer<'a> {
    pub fn new(gpu: &'a Gpu, scene: &'a Value, scene_dir: &Path, shaders: &Path, format: wgpu::TextureFormat) -> Renderer<'a> {
        let d = &gpu.device;
        let format_name = match format { wgpu::TextureFormat::Rgba32Float => "rgba32float", _ => "rgba16float" };
        let mut kernels = HashMap::new();
        let mut compile_ms = HashMap::new();
        for l in scene["layers"].as_array().unwrap() {
            let ty = l["type"].as_str().unwrap();
            if kernels.contains_key(ty) { continue; }
            let code = wgsl::load(shaders, &format!("layer-{ty}.wgsl"), &[("WORKING_FORMAT", format_name)]);
            let refl = wgsl::reflect(&code, ty);
            let t0 = Instant::now();
            let module = shader_module(d, ty, code);
            let pipeline = d.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
                label: Some(ty), layout: None, module: &module, entry_point: Some(l["shader"].as_str().unwrap()),
                compilation_options: Default::default(), cache: None,
            });
            compile_ms.insert(ty.to_string(), (t0.elapsed().as_secs_f64() * 1000.0).round());
            kernels.insert(ty.to_string(), Kernel { pipeline, refl });
        }

        let mut images = Images::new(gpu, shaders);
        let mut problems = HashMap::new();
        let mut layers = vec![];
        for l in scene["layers"].as_array().unwrap() {
            let k = &kernels[l["type"].as_str().unwrap()];
            let (bytes, p) = wgsl::pack(&k.refl, &l["values"]);
            if !p.is_empty() { problems.insert(l["type"].as_str().unwrap().to_string(), p); }
            let settings = d.create_buffer(&wgpu::BufferDescriptor { label: None, size: bytes.len() as u64,
                usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });
            gpu.queue.write_buffer(&settings, 0, &bytes);
            let uniforms = d.create_buffer(&wgpu::BufferDescriptor { label: None, size: 32,
                usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });
            let views = k.refl.images.iter().map(|(binding, name)| {
                let file = l["values"].get(name).and_then(|v| v.as_str()).map(|f| scene_dir.join(f));
                (*binding, images.view(file))
            }).collect();
            layers.push(LayerResources { uniforms, settings, images: views });
        }
        let sampler = d.create_sampler(&wgpu::SamplerDescriptor {
            mag_filter: wgpu::FilterMode::Linear, min_filter: wgpu::FilterMode::Linear, mipmap_filter: wgpu::MipmapFilterMode::Linear,
            address_mode_u: wgpu::AddressMode::ClampToEdge, address_mode_v: wgpu::AddressMode::ClampToEdge, ..Default::default()
        });
        let queries = gpu.timestamps.then(|| (
            d.create_query_set(&wgpu::QuerySetDescriptor { label: None, ty: wgpu::QueryType::Timestamp, count: 2 }),
            d.create_buffer(&wgpu::BufferDescriptor { label: None, size: 16,
                usage: wgpu::BufferUsages::QUERY_RESOLVE | wgpu::BufferUsages::COPY_SRC, mapped_at_creation: false }),
        ));
        gpu.wait();
        Renderer { gpu, scene, format, kernels, layers, sampler, textures: vec![], bind_groups: vec![], size: (0, 0), queries, problems, compile_ms }
    }

    fn targets(&mut self, width: u32, height: u32) {
        if self.size == (width, height) { return; }
        let d = &self.gpu.device;
        self.textures = (0..2).map(|_| d.create_texture(&wgpu::TextureDescriptor {
            label: None, size: wgpu::Extent3d { width, height, depth_or_array_layers: 1 }, mip_level_count: 1, sample_count: 1,
            dimension: wgpu::TextureDimension::D2, format: self.format,
            usage: wgpu::TextureUsages::STORAGE_BINDING | wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[], texture_binding_view_dimension: None,
        })).collect();
        let views: Vec<_> = self.textures.iter().map(|t| t.create_view(&Default::default())).collect();
        // Layer i reads texture (i+1)%2 and writes i%2, as in Renderer.encode.
        self.bind_groups = self.scene["layers"].as_array().unwrap().iter().enumerate().map(|(i, l)| {
            let k = &self.kernels[l["type"].as_str().unwrap()];
            let res = &self.layers[i];
            let mut entries = vec![
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&views[(i + 1) % 2]) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&views[i % 2]) },
                wgpu::BindGroupEntry { binding: 2, resource: res.uniforms.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 3, resource: res.settings.as_entire_binding() },
            ];
            if let Some(b) = k.refl.sampler_binding { entries.push(wgpu::BindGroupEntry { binding: b, resource: wgpu::BindingResource::Sampler(&self.sampler) }); }
            for (b, v) in &res.images { entries.push(wgpu::BindGroupEntry { binding: *b, resource: wgpu::BindingResource::TextureView(v) }); }
            d.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: &k.pipeline.get_bind_group_layout(0), entries: &entries })
        }).collect();
        self.size = (width, height);
    }

    /// Encodes the stack at `phase`; returns the index of the texture holding the result.
    pub fn encode(&mut self, phase: f32, width: u32, height: u32, enc: &mut wgpu::CommandEncoder, timestamp: bool) -> usize {
        self.targets(width, height);
        let layers = self.scene["layers"].as_array().unwrap();
        let duration = self.scene["duration"].as_f64().unwrap() as f32;
        for (i, l) in layers.iter().enumerate() {
            let mut u = [0u8; 32];
            u[0..4].copy_from_slice(&(width as f32).to_le_bytes());
            u[4..8].copy_from_slice(&(height as f32).to_le_bytes());
            u[8..12].copy_from_slice(&phase.to_le_bytes());
            u[12..16].copy_from_slice(&duration.to_le_bytes());
            u[16..20].copy_from_slice(&(l["opacity"].as_f64().unwrap() as f32).to_le_bytes());
            u[20..24].copy_from_slice(&(l["blendMode"].as_u64().unwrap() as u32).to_le_bytes());
            u[24..28].copy_from_slice(&(l["seed"].as_u64().unwrap() as u32).to_le_bytes());
            u[28..32].copy_from_slice(&(if i == 0 { 1u32 } else { 0 }).to_le_bytes());
            self.gpu.queue.write_buffer(&self.layers[i].uniforms, 0, &u);
        }
        let timestamp_writes = match (&self.queries, timestamp) {
            (Some((qs, _)), true) => Some(wgpu::ComputePassTimestampWrites { query_set: qs, beginning_of_pass_write_index: Some(0), end_of_pass_write_index: Some(1) }),
            _ => None,
        };
        {
            let mut pass = enc.begin_compute_pass(&wgpu::ComputePassDescriptor { label: None, timestamp_writes });
            for (i, l) in layers.iter().enumerate() {
                pass.set_pipeline(&self.kernels[l["type"].as_str().unwrap()].pipeline);
                pass.set_bind_group(0, &self.bind_groups[i], &[]);
                pass.dispatch_workgroups(width.div_ceil(16), height.div_ceil(16), 1);
            }
        }
        if let (Some((qs, resolve)), true) = (&self.queries, timestamp) { enc.resolve_query_set(qs, 0..2, resolve, 0); }
        (layers.len() - 1) % 2
    }

    fn copy_out(&self, enc: &mut wgpu::CommandEncoder, tex: usize, buffer: &wgpu::Buffer, offset: u64, width: u32, height: u32) {
        let bpp = self.format.block_copy_size(None).unwrap();
        enc.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo { texture: &self.textures[tex], mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            wgpu::TexelCopyBufferInfo { buffer, layout: wgpu::TexelCopyBufferLayout { offset, bytes_per_row: Some(width * bpp), rows_per_image: Some(height) } },
            wgpu::Extent3d { width, height, depth_or_array_layers: 1 },
        );
    }

    fn readback_buffer(&self, size: u64) -> wgpu::Buffer {
        self.gpu.device.create_buffer(&wgpu::BufferDescriptor { label: None, size,
            usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ, mapped_at_creation: false })
    }

    /// One frame, read back as raw texel bytes (rows from the top). The
    /// sizes used have rows that are multiples of 256 bytes.
    pub fn render_bytes(&mut self, phase: f32, width: u32, height: u32) -> Vec<u8> {
        let mut enc = self.gpu.device.create_command_encoder(&Default::default());
        let tex = self.encode(phase, width, height, &mut enc, false);
        let bpp = self.format.block_copy_size(None).unwrap();
        let buf = self.readback_buffer((width * bpp * height) as u64);
        self.copy_out(&mut enc, tex, &buf, 0, width, height);
        self.gpu.queue.submit([enc.finish()]);
        self.gpu.read(&buf)
    }

    /// One frame as Float32 RGBA. Needs Rgba32Float.
    pub fn render_pixels(&mut self, phase: f32, width: u32, height: u32) -> Vec<f32> {
        assert_eq!(self.format, wgpu::TextureFormat::Rgba32Float);
        self.render_bytes(phase, width, height).chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect()
    }

    /// Every frame of the loop at a small size, read back in batches, as the
    /// brightness and flashing checks need. Returns a checksum of the bytes.
    pub fn render_loop_small(&mut self, n: usize, width: u32, height: u32, batch: usize) -> u64 {
        let bpp = self.format.block_copy_size(None).unwrap();
        let frame = (width * bpp * height) as u64;
        let buf = self.readback_buffer(frame * batch as u64);
        let mut sum = 0u64;
        let mut i = 0;
        while i < n {
            let count = batch.min(n - i);
            for j in 0..count {
                let mut enc = self.gpu.device.create_command_encoder(&Default::default());
                let tex = self.encode((i + j) as f32 / n as f32, width, height, &mut enc, false);
                self.copy_out(&mut enc, tex, &buf, frame * j as u64, width, height);
                self.gpu.queue.submit([enc.finish()]);
            }
            let bytes = self.gpu.read(&buf);
            sum = bytes[..(frame as usize * count)].iter().fold(sum, |s, &b| s.wrapping_mul(31).wrapping_add(b as u64));
            i += count;
        }
        sum
    }

    /// One frame, waited for: GPU time from timestamps (ms) if available, and wall time.
    pub fn timed_frame(&mut self, phase: f32, width: u32, height: u32) -> (Option<f64>, f64) {
        let t0 = Instant::now();
        let mut enc = self.gpu.device.create_command_encoder(&Default::default());
        self.encode(phase, width, height, &mut enc, true);
        let read = self.queries.as_ref().map(|(_, resolve)| {
            let b = self.readback_buffer(16);
            enc.copy_buffer_to_buffer(resolve, 0, &b, 0, 16);
            b
        });
        let idx = self.gpu.queue.submit([enc.finish()]);
        self.gpu.wait_for(idx.expect("submitted"));
        let wall = t0.elapsed().as_secs_f64() * 1000.0;
        let gpu = read.map(|b| {
            let t = self.gpu.read(&b);
            let t0 = u64::from_le_bytes(t[0..8].try_into().unwrap());
            let t1 = u64::from_le_bytes(t[8..16].try_into().unwrap());
            (t1.wrapping_sub(t0)) as f64 * self.gpu.queue.get_timestamp_period() as f64 / 1e6
        });
        (gpu, wall)
    }
}

/// Images (ImageTextures.swift): display-encoded RGBA8 with premultiplied
/// alpha, fully mipmapped with the spike's area-weighted filter. Cached by file.
struct Images<'a> {
    gpu: &'a Gpu,
    mip: wgpu::ComputePipeline,
    cache: HashMap<PathBuf, wgpu::TextureView>,
    placeholder: Option<wgpu::TextureView>,
}

impl<'a> Images<'a> {
    fn new(gpu: &'a Gpu, shaders: &Path) -> Images<'a> {
        let code = wgsl::load(shaders, "mipmap.wgsl", &[]);
        let module = gpu.device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("mipmap"), source: wgpu::ShaderSource::Wgsl(code.into()) });
        let mip = gpu.device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
            label: Some("mipmap"), layout: None, module: &module, entry_point: Some("mip"), compilation_options: Default::default(), cache: None });
        Images { gpu, mip, cache: HashMap::new(), placeholder: None }
    }

    fn view(&mut self, file: Option<PathBuf>) -> wgpu::TextureView {
        if let Some(f) = file.filter(|f| f.exists()) {
            if !self.cache.contains_key(&f) { let v = self.load(&f); self.cache.insert(f.clone(), v); }
            return self.cache[&f].clone();
        }
        // A layer with no image, or a missing file: dark grey, as on the Mac.
        if self.placeholder.is_none() {
            let t = self.texture(1, 1, 1);
            self.write(&t, &[24, 24, 24, 255], 1, 1);
            self.placeholder = Some(t.create_view(&Default::default()));
        }
        self.placeholder.clone().unwrap()
    }

    fn texture(&self, w: u32, h: u32, levels: u32) -> wgpu::Texture {
        self.gpu.device.create_texture(&wgpu::TextureDescriptor {
            label: None, size: wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 }, mip_level_count: levels, sample_count: 1,
            dimension: wgpu::TextureDimension::D2, format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST | wgpu::TextureUsages::STORAGE_BINDING,
            view_formats: &[], texture_binding_view_dimension: None,
        })
    }

    fn write(&self, t: &wgpu::Texture, data: &[u8], w: u32, h: u32) {
        self.gpu.queue.write_texture(
            wgpu::TexelCopyTextureInfo { texture: t, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            data,
            wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(w * 4), rows_per_image: Some(h) },
            wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 },
        );
    }

    fn load(&self, file: &Path) -> wgpu::TextureView {
        // Decoded unpremultiplied, then premultiplied in display-encoded
        // values, as the browser's copy and the Mac's bitmap do.
        let img = image::open(file).unwrap_or_else(|e| panic!("{}: {e}", file.display())).to_rgba8();
        let (w, h) = img.dimensions();
        let mut px = img.into_raw();
        for p in px.chunks_exact_mut(4) {
            let a = p[3] as u32;
            for c in &mut p[..3] { *c = ((*c as u32 * a + 127) / 255) as u8; }
        }
        let levels = 32 - w.max(h).leading_zeros();
        let tex = self.texture(w, h, levels);
        self.write(&tex, &px, w, h);
        let mut enc = self.gpu.device.create_command_encoder(&Default::default());
        for l in 1..levels {
            let (lw, lh) = ((w >> l).max(1), (h >> l).max(1));
            let level = |m: u32| tex.create_view(&wgpu::TextureViewDescriptor { base_mip_level: m, mip_level_count: Some(1), ..Default::default() });
            let bg = self.gpu.device.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: &self.mip.get_bind_group_layout(0), entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&level(l - 1)) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&level(l)) },
            ]});
            let mut pass = enc.begin_compute_pass(&Default::default());
            pass.set_pipeline(&self.mip);
            pass.set_bind_group(0, &bg, &[]);
            pass.dispatch_workgroups(lw.div_ceil(8), lh.div_ceil(8), 1);
        }
        self.gpu.queue.submit([enc.finish()]);
        tex.create_view(&Default::default())
    }
}
