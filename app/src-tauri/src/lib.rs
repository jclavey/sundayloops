// SundayLoops: the native side. Files (files.rs), kept to the files the user
// chose (scope.rs), the dialogs that choose them, and the window.
//
// Check mode: scripted runs for testing, set by environment variables.
// SUNDAYLOOPS_RUN chooses what runs (the renderer checks, e.g.
// "parity,loop,bench", or "editor", "files", "export"), SUNDAYLOOPS_SCENES the
// scenes (e.g. "gradient-snow,heavy") and SUNDAYLOOPS_ARGS more options, in
// query-string form. Results are written to SUNDAYLOOPS_RESULTS (by default
// app/results when built here, else Documents/SundayLoops Check Results),
// and the app quits when SUNDAYLOOPS_QUIT is set. On Windows,
// the app asks WebView2 for the discrete GPU; SUNDAYLOOPS_GPU=low asks for
// the integrated one, and SUNDAYLOOPS_GPU=system leaves it to Windows (or the
// GPU setting does: shipping.rs, which also has files opened from Finder or
// Explorer and updates).
//
// The desktop app starts with `run()`. The iPad app (the sundayloops-ipad
// repository) uses this crate as a library: it starts from `builder()`, adds
// its own plugins, and builds with its own configuration, ending with
// `on_event` as `run()` does.

#[cfg(target_os = "macos")]
mod mac_quit;
mod assistant;
mod awake;
mod failure;
mod files;
mod relay;
mod scope;
mod shipping;
mod socket;

/// `SundayLoops --mcp`: relays MCP between stdin/stdout and the running app (relay.rs).
pub fn run_mcp_relay() -> i32 { relay::run() }

use std::path::{Path, PathBuf};
use tauri::{Emitter, Manager};
use tauri_plugin_dialog::DialogExt;

use scope::Scope;

#[derive(serde::Serialize)]
struct RunConfig { run: String, scenes: String, args: String, quit: bool }

fn var(k: &str) -> String { std::env::var(k).unwrap_or_default() }

/// SUNDAYLOOPS_ARGS, where `{documents}` and `{resources}` stand for the app's
/// documents and resources folders: on a device their paths aren't known from outside.
fn check_args(app: &tauri::AppHandle) -> String {
    let documents = app.path().document_dir().ok().map(files::plain);
    let resources = app.path().resource_dir().ok().map(files::plain);
    with_folders(&var("SUNDAYLOOPS_ARGS"), documents.as_deref(), resources.as_deref())
}

fn with_folders(args: &str, documents: Option<&Path>, resources: Option<&Path>) -> String {
    let mut a = args.to_string();
    if let Some(d) = documents { a = a.replace("{documents}", &d.to_string_lossy()); }
    if let Some(r) = resources { a = a.replace("{resources}", &r.to_string_lossy()); }
    a
}

#[tauri::command]
fn run_config(app: tauri::AppHandle) -> RunConfig {
    RunConfig { run: var("SUNDAYLOOPS_RUN"), scenes: var("SUNDAYLOOPS_SCENES"), args: check_args(&app), quit: !var("SUNDAYLOOPS_QUIT").is_empty() }
}

/// The source folder this was built from, if it's on this computer (a build run where it was made).
fn source_dir() -> Option<PathBuf> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).parent()?.to_path_buf();
    p.join("package.json").exists().then_some(p)
}

fn results_dir(app: &tauri::AppHandle) -> PathBuf {
    if let Some(d) = std::env::var_os("SUNDAYLOOPS_RESULTS").filter(|d| !d.is_empty()) { return PathBuf::from(d); }
    if let Some(src) = source_dir() { return src.join("results"); }
    app.path().document_dir().unwrap_or_else(|_| std::env::temp_dir()).join("SundayLoops Check Results")
}

/// Saves a check's result file by plain name (no folders).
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

/// Saves a check's binary result (a PNG, say) by plain name: the body is the bytes, the name a header.
#[tauri::command]
fn save_result_bytes(app: tauri::AppHandle, request: tauri::ipc::Request) -> Result<(), String> {
    let name = request.headers().get("name").and_then(|v| v.to_str().ok()).map(files::percent_decode).ok_or("missing name")?;
    let tauri::ipc::InvokeBody::Raw(bytes) = request.body() else { return Err("expected raw bytes".into()) };
    if name.is_empty() || name.contains('/') || name.contains('\\') || name.contains("..") {
        return Err(format!("bad result name {name:?}"));
    }
    let dir = results_dir(&app);
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    std::fs::write(dir.join(&name), bytes).map_err(|e| e.to_string())
}

/// The example projects: public/projects when built here, else the copy bundled as a resource.
fn examples(app: &tauri::AppHandle) -> PathBuf {
    match source_dir() {
        Some(src) => src.join("public/projects"),
        // Plain, without Windows' \\?\ prefix: the page adds "/name.json".
        None => files::plain(app.path().resource_dir().unwrap_or_default()).join("projects"),
    }
}

#[tauri::command]
fn examples_dir(app: tauri::AppHandle) -> String { examples(&app).to_string_lossy().into() }

/// The built-in sprite library: the copy bundled as a resource (once in the Mac app, shared by both
/// architectures, rather than in the page, which each architecture embeds), else public/sprite-library
/// when run from the source (npm run tauri dev before its resources are copied).
fn sprite_library(app: &tauri::AppHandle) -> PathBuf {
    let bundled = files::plain(app.path().resource_dir().unwrap_or_default()).join("sprite-library");
    match source_dir() {
        Some(src) if !bundled.join("index.json").exists() => src.join("public/sprite-library"),
        _ => bundled,
    }
}

#[tauri::command]
fn sprite_library_dir(app: tauri::AppHandle) -> String { sprite_library(&app).to_string_lossy().into() }

#[tauri::command]
fn quit(app: tauri::AppHandle) {
    #[cfg(target_os = "macos")]
    mac_quit::allow();
    app.exit(0);
}

// MARK: Dialogs. The path the user picks is allowed (scope.rs) before the page gets it.

fn picked(scope: &Scope, path: Option<tauri_plugin_dialog::FilePath>, extension: Option<&str>) -> Option<String> {
    let mut p = path?.into_path().ok()?;
    if let Some(ext) = extension && !p.extension().is_some_and(|e| e.eq_ignore_ascii_case(ext)) {
        let mut name = p.file_name()?.to_os_string();
        name.push(format!(".{ext}"));
        p.set_file_name(name);
    }
    scope.allow_picked(&p).map(|p| p.to_string_lossy().into())
}

/// A file dialog, in front of the window on the desktop (mobile has no window to attach it to).
fn file_dialog<R: tauri::Runtime>(window: &tauri::Window<R>) -> tauri_plugin_dialog::FileDialogBuilder<R> {
    let d = window.dialog().file();
    #[cfg(desktop)]
    let d = d.set_parent(window);
    d
}

/// A dialog starting in `directory`, if it's given and still there.
fn in_folder<R: tauri::Runtime>(d: tauri_plugin_dialog::FileDialogBuilder<R>, directory: Option<String>) -> tauri_plugin_dialog::FileDialogBuilder<R> {
    match directory.map(PathBuf::from) {
        Some(dir) if dir.is_dir() => d.set_directory(dir),
        _ => d,
    }
}

/// Open: a project file, or project JSON.
#[tauri::command]
async fn pick_project(window: tauri::Window, scope: tauri::State<'_, Scope>, directory: Option<String>) -> Result<Option<String>, ()> {
    let path = in_folder(file_dialog(&window), directory)
        .add_filter("SundayLoops project", &["sundayloop"]).blocking_pick_file();
    Ok(picked(&scope, path, None))
}

/// Save As: a project file (the extension is added if missing).
#[tauri::command(rename_all = "camelCase")]
async fn pick_project_destination(window: tauri::Window, scope: tauri::State<'_, Scope>, file_name: String, directory: Option<String>) -> Result<Option<String>, ()> {
    let path = in_folder(file_dialog(&window), directory).set_file_name(file_name)
        .add_filter("SundayLoops project", &["sundayloop"]).blocking_save_file();
    Ok(picked(&scope, path, Some("sundayloop")))
}

/// An image to import.
#[tauri::command]
async fn pick_image(window: tauri::Window, scope: tauri::State<'_, Scope>, from: Option<String>) -> Result<Option<String>, ()> {
    let mut dialog = file_dialog(&window)
        .add_filter("Images", &["png", "jpg", "jpeg", "webp", "heic", "tif", "tiff", "gif", "bmp", "svg"]);
    // The iPad has two pickers: Photos (what an images-only filter shows by itself) and Files.
    // The desktop has one, and ignores this.
    if from.as_deref() == Some("files") { dialog = dialog.set_picker_mode(tauri_plugin_dialog::PickerMode::Document); }
    let path = dialog.blocking_pick_file();
    Ok(picked(&scope, path, None))
}

/// Where to export a movie (the extension is added if missing).
#[tauri::command(rename_all = "camelCase")]
async fn pick_movie_destination(window: tauri::Window, scope: tauri::State<'_, Scope>, file_name: String, directory: Option<String>) -> Result<Option<String>, ()> {
    let path = in_folder(file_dialog(&window), directory).set_file_name(file_name)
        .add_filter("MPEG-4 video", &["mp4"]).blocking_save_file();
    Ok(picked(&scope, path, Some("mp4")))
}

/// Shows a file in Finder or Explorer (after an export).
#[tauri::command]
fn reveal_file(scope: tauri::State<'_, Scope>, path: String) -> Result<(), String> {
    scope.check(&path)?;
    #[cfg(target_os = "macos")]
    let r = std::process::Command::new("open").arg("-R").arg(&path).spawn();
    #[cfg(windows)]
    let r = std::process::Command::new("explorer").arg(format!("/select,{path}")).spawn();
    #[cfg(not(any(target_os = "macos", windows)))]
    let r = std::process::Command::new("xdg-open").arg(Path::new(&path).parent().unwrap_or(Path::new("."))).spawn();
    r.map(|_| ()).map_err(|e| e.to_string())
}

/// A page on the website, in the default browser: the guides (Help › SundayLoops
/// Guides) or donations (Help › Support SundayLoops, which the site redirects to
/// Ko-fi, so the address changes in one place). Only these addresses, never one
/// from the page.
#[tauri::command]
fn open_website(page: String) -> Result<(), String> {
    let url = website_url(page)?;
    let url = url.as_str();
    #[cfg(target_os = "macos")]
    let r = std::process::Command::new("open").arg(url).spawn();
    #[cfg(windows)]
    let r = std::process::Command::new("explorer").arg(url).spawn();
    #[cfg(not(any(target_os = "macos", windows)))]
    let r = std::process::Command::new("xdg-open").arg(url).spawn();
    r.map(|_| ()).map_err(|e| e.to_string())
}

/// A page on the website, by name: the only addresses the app opens. The iPad,
/// which can't run `open`, opens them through its own plugin.
#[tauri::command]
fn website_url(page: String) -> Result<String, String> {
    match page.as_str() {
        "guides" => Ok("https://sundayloops.app/guides".into()),
        "donate" => Ok("https://sundayloops.app/donate".into()),
        _ => Err(format!("no such page: {page}")),
    }
}

/// Files dropped on the window: project files, project JSON and images are
/// allowed (as if picked in a dialog), then handed to the page.
fn dropped(window: &tauri::Window, paths: &[PathBuf]) {
    let _ = window.emit("files-dropped", shipping::allow_files(&window.state::<Scope>(), paths));
}

/// The scope at launch: the app's own folders, the examples, the files picked before, and check mode's paths.
fn make_scope(app: &tauri::AppHandle) -> Scope {
    let data = app.path().app_data_dir().ok().map(files::plain);
    let mut folders: Vec<PathBuf> = [data.clone(), app.path().app_cache_dir().ok().map(files::plain)].into_iter().flatten().collect();
    folders.push(examples(app));
    folders.push(sprite_library(app));
    let scope = Scope::new(folders, data.as_deref().map(scope::store_path));
    if !var("SUNDAYLOOPS_RUN").is_empty() {
        for p in scope::check_mode_paths(&check_args(app)) {
            scope.allow_folder(&p);
            scope.add_file(Path::new(&p));
        }
    }
    scope
}

/// The desktop app.
#[cfg(desktop)]
pub fn run() {
    builder().build(tauri::generate_context!()).expect("error while starting SundayLoops").run(on_event);
}

/// Everything but the configuration: plugins, setup and commands.
pub fn builder() -> tauri::Builder<tauri::Wry> {
    let checking = !var("SUNDAYLOOPS_RUN").is_empty();
    #[allow(unused_mut)]
    let mut builder = tauri::Builder::default();
    #[cfg(windows)]
    if !checking {
        // First, as the plugin asks: a second copy (a file opened from Explorer while the app
        // is running) hands its files to this one and quits. Check runs may run beside the app.
        builder = builder.plugin(tauri_plugin_single_instance::init(|app, argv, cwd| {
            shipping::opened(app, &shipping::file_args(argv.into_iter().skip(1), Path::new(&cwd)));
        }));
    }
    #[cfg(desktop)]
    { builder = builder.plugin(tauri_plugin_updater::Builder::new().build()); }
    builder
        .plugin(tauri_plugin_dialog::init())
        .setup(move |app| {
            #[cfg(target_os = "macos")]
            mac_quit::install(app.handle().clone());
            app.manage(make_scope(app.handle()));
            app.manage(shipping::Pending::new());
            shipping::opened_early(app.handle());
            // Windows: a file opened from Explorer is the first argument (the Mac sends RunEvent::Opened).
            if !checking && !cfg!(target_os = "macos") {
                let cwd = std::env::current_dir().unwrap_or_default();
                shipping::opened(app.handle(), &shipping::file_args(std::env::args().skip(1), &cwd));
            }
            app.manage(std::sync::Arc::new(assistant::Link::default()));
            // The window is made here (create: false in tauri.conf.json) so WebView2 can be given a GPU.
            let config = app.config().app.windows[0].clone();
            #[allow(unused_mut)]
            let mut builder = tauri::WebviewWindowBuilder::from_config(app.handle(), &config)?;
            #[cfg(windows)]
            {
                // Tauri's own default arguments, plus the GPU asked for.
                let mut args = String::from("--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection");
                // The discrete GPU unless asked otherwise: WebView2 otherwise picks the integrated
                // one, several times slower (PLAN: "pass it by default"). "system" leaves it to Windows.
                match shipping::gpu_choice(app.handle()).as_str() {
                    "low" => args.push_str(" --force_low_power_gpu"),
                    "system" => {}
                    _ => args.push_str(" --force_high_performance_gpu"),
                }
                builder = builder.additional_browser_args(&args);
            }
            builder.build()?;
            Ok(())
        })
        .on_window_event(|window, event| {
            if let tauri::WindowEvent::DragDrop(tauri::DragDropEvent::Drop { paths, .. }) = event { dropped(window, paths); }
        })
        .invoke_handler(tauri::generate_handler![
            run_config, save_result, save_result_bytes, quit, examples_dir, sprite_library_dir, reveal_file, open_website, website_url,
            pick_project, pick_project_destination, pick_image, pick_movie_destination,
            files::read_project, files::project_assets, files::untitled_path, files::save_project, files::bring_images,
            files::read_file, files::write_asset, files::write_file, files::list_assets, files::remove_unused,
            files::user_folders, files::file_exists, files::trash_file, files::read_thumbnail,
            assistant::assistant_listen, assistant::assistant_send, assistant::allow_beside, assistant::assistant_path, assistant::assistant_setup, assistant::reveal_claude_config,
            shipping::take_opened_files, shipping::update_check, shipping::update_install, shipping::gpu_setting, shipping::set_gpu_setting,
            awake::keep_awake
        ])
}

/// Files opened from outside the app (another app or the system), as for Finder or
/// Explorer: allowed into the scope and handed to the page (shipping.rs).
pub fn open_files(app: &tauri::AppHandle, paths: &[PathBuf]) { shipping::opened(app, paths); }

/// Keep the device awake during an export another way (the iPad: its screen on). See awake.rs.
pub use awake::hold_with as keep_awake_with;

/// Lets the page use a folder and everything in it (the iPad app's projects folder).
/// Call once the app has started (setup has made the scope): false before then.
pub fn allow_folder(app: &tauri::AppHandle, folder: &Path) -> bool {
    match app.try_state::<Scope>() { Some(scope) => { scope.allow_folder(folder); true } None => false }
}

/// The app's events, for `App::run`.
pub fn on_event(_app: &tauri::AppHandle, _event: tauri::RunEvent) {
    // Files opened from Finder (double-clicked, or dropped on the Dock icon), at launch or later.
    #[cfg(target_os = "macos")]
    if let tauri::RunEvent::Opened { urls } = _event {
        let paths: Vec<PathBuf> = urls.iter().filter_map(|u| u.to_file_path().ok()).collect();
        shipping::opened(_app, &paths);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn check_args_fill_in_the_app_folders() {
        let (docs, res) = (Path::new("/var/app/Documents"), Path::new("/var/app/SundayLoops.app"));
        assert_eq!(with_folders("dir={documents}/scenes&sprites={resources}/sprite-library", Some(docs), Some(res)),
            "dir=/var/app/Documents/scenes&sprites=/var/app/SundayLoops.app/sprite-library");
        assert_eq!(with_folders("dir=/Users/me/scenes", Some(docs), Some(res)), "dir=/Users/me/scenes");
        assert_eq!(with_folders("dir={documents}", None, None), "dir={documents}");
    }

    #[test]
    fn the_website_has_only_its_own_pages() {
        assert_eq!(website_url("guides".into()).unwrap(), "https://sundayloops.app/guides");
        assert_eq!(website_url("donate".into()).unwrap(), "https://sundayloops.app/donate");
        assert!(website_url("https://example.com".into()).is_err());
    }
}
