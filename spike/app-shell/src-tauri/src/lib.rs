// SundayLoops app-shell spike, step 1: the WebGPU spike's checks, run inside
// Tauri's own web view. SPIKE_RUN (tests, e.g. "parity,loop,bench"),
// SPIKE_SCENES (e.g. "gradient-snow,heavy") and SPIKE_ARGS (more options, in
// the page's query-string form) choose what runs; results are written to
// SPIKE_RESULTS (by default spike/app-shell/results when built here, else
// Documents/SundayLoops Spike Results), and the app quits when SPIKE_QUIT is set.
// On Windows, SPIKE_GPU=high or low asks WebView2 for that GPU.

mod files;

use std::path::PathBuf;
use tauri::Manager;

#[derive(serde::Serialize)]
struct RunConfig { run: String, scenes: String, args: String, quit: bool }

#[tauri::command]
fn run_config() -> RunConfig {
    let var = |k: &str| std::env::var(k).unwrap_or_default();
    RunConfig { run: var("SPIKE_RUN"), scenes: var("SPIKE_SCENES"), args: var("SPIKE_ARGS"), quit: !var("SPIKE_QUIT").is_empty() }
}

/// The source folder this was built from, if it's on this computer (a build run where it was made).
fn source_dir() -> Option<PathBuf> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).parent()?.to_path_buf();
    p.join("package.json").exists().then_some(p)
}

fn results_dir(app: &tauri::AppHandle) -> PathBuf {
    if let Some(d) = std::env::var_os("SPIKE_RESULTS").filter(|d| !d.is_empty()) { return PathBuf::from(d); }
    if let Some(src) = source_dir() { return src.join("results"); }
    app.path().document_dir().unwrap_or_else(|_| std::env::temp_dir()).join("SundayLoops Spike Results")
}

/// Saves a result file by plain name (no folders), as serve.py does for the page.
#[tauri::command]
fn save_result(app: tauri::AppHandle, name: String, contents: String) -> Result<(), String> {
    if name.is_empty() || name.contains('/') || name.contains('\\') || name.contains("..") {
        return Err(format!("bad result name {name:?}"));
    }
    let dir = results_dir(&app);
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    std::fs::write(dir.join(&name), contents).map_err(|e| e.to_string())?;
    eprintln!("saved {name}");
    Ok(())
}

/// The spike's example projects: spike/webgpu/projects (linked into public/) when
/// built here, else the copy bundled as a resource.
#[tauri::command]
fn examples_dir(app: tauri::AppHandle) -> String {
    match source_dir() {
        Some(src) => src.join("public/projects"),
        // Plain, without Windows' \\?\ prefix: the page adds "/name.json".
        None => files::plain(app.path().resource_dir().unwrap_or_default()).join("projects"),
    }.to_string_lossy().into()
}

#[tauri::command]
fn quit(app: tauri::AppHandle) { app.exit(0); }

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            // The window is made here (create: false in tauri.conf.json) so WebView2 can be given a GPU.
            let config = app.config().app.windows[0].clone();
            #[allow(unused_mut)]
            let mut builder = tauri::WebviewWindowBuilder::from_config(app.handle(), &config)?;
            #[cfg(windows)]
            {
                // Tauri's own default arguments, plus the GPU asked for.
                let mut args = String::from("--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection");
                match std::env::var("SPIKE_GPU").unwrap_or_default().as_str() {
                    "high" => args.push_str(" --force_high_performance_gpu"),
                    "low" => args.push_str(" --force_low_power_gpu"),
                    _ => {}
                }
                builder = builder.additional_browser_args(&args);
            }
            builder.build()?;
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            run_config, save_result, quit, examples_dir,
            files::read_project, files::project_assets, files::untitled_path, files::save_project, files::bring_images,
            files::read_file, files::write_asset, files::write_file, files::list_assets, files::remove_unused
        ])
        .run(tauri::generate_context!())
        .expect("error while running the app-shell spike");
}
