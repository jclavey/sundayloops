// SundayLoops app-shell spike, step 1: the WebGPU spike's checks, run inside
// Tauri's own web view. SPIKE_RUN (tests, e.g. "parity,loop,bench"),
// SPIKE_SCENES (e.g. "gradient-snow,heavy") and SPIKE_ARGS (more options, in
// the page's query-string form) choose what runs; results are written to
// spike/app-shell/results, and the app quits when SPIKE_QUIT is set.

mod files;

use std::path::PathBuf;

#[derive(serde::Serialize)]
struct RunConfig { run: String, scenes: String, args: String, quit: bool }

#[tauri::command]
fn run_config() -> RunConfig {
    let var = |k: &str| std::env::var(k).unwrap_or_default();
    RunConfig { run: var("SPIKE_RUN"), scenes: var("SPIKE_SCENES"), args: var("SPIKE_ARGS"), quit: !var("SPIKE_QUIT").is_empty() }
}

fn results_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).parent().unwrap().join("results")
}

/// Saves a result file by plain name (no folders), as serve.py does for the page.
#[tauri::command]
fn save_result(name: String, contents: String) -> Result<(), String> {
    if name.is_empty() || name.contains('/') || name.contains('\\') || name.contains("..") {
        return Err(format!("bad result name {name:?}"));
    }
    let dir = results_dir();
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    std::fs::write(dir.join(&name), contents).map_err(|e| e.to_string())?;
    eprintln!("saved {name}");
    Ok(())
}

/// The spike's example projects (spike/webgpu/projects, linked into public/).
#[tauri::command]
fn examples_dir() -> String {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).parent().unwrap().join("public/projects").to_string_lossy().into()
}

#[tauri::command]
fn quit(app: tauri::AppHandle) { app.exit(0); }

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![
            run_config, save_result, quit, examples_dir,
            files::read_project, files::untitled_path, files::save_project, files::bring_images,
            files::read_file, files::write_asset, files::write_file, files::list_assets, files::remove_unused
        ])
        .run(tauri::generate_context!())
        .expect("error while running the app-shell spike");
}
