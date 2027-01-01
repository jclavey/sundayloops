//! What an installed app needs (PLAN phase 6): files opened from Finder or
//! Explorer, updates, and the GPU setting.
//!
//! **Opened files.** On the Mac they arrive as `RunEvent::Opened` (at launch
//! or later); on Windows as arguments, at launch or, when the app is already
//! running, through the single-instance plugin from the second copy. Until the
//! page has started they're kept; then they go to it as `files-opened`, which
//! it handles as files dropped on the window. Each is allowed into the file
//! scope as if picked in a dialog.
//!
//! **Updates** come through Tauri's updater, signed with the updater's own key
//! (not Apple's or Microsoft's: see PLAN, "no paid signing"). It reads
//! `latest.json` from the website only (`sundayloops.app/download/`), where a
//! tool in the maintainer's tools repository copies what CI builds for each
//! `v*` tag, with the files it points at. The site can lag a
//! release: until it's updated, copies are told there's nothing new. Only a
//! higher version is offered (the updater's own semver comparison), so the
//! pre-launch 2.x releases, from before the numbering restarted at 0.1.0,
//! never update to this series: reinstall those by hand.
//! It's asked for first at `updates.sundayloops.app`, with the app's version and
//! system (`?v=1.0.0&os=darwin`, or `windows`), which adds one to the day's
//! count and sends it on to the website's copy; if that fails or is slow
//! (`CHECK_TIMEOUT`), the website is asked directly. Nothing else is sent, and
//! nothing that identifies the computer; the website's privacy page says so, so
//! change both together.
//!
//! **The GPU** (Windows): WebView2 is given the discrete GPU unless the
//! setting (`settings.json` in the app's data folder, `gpu`) or
//! `SUNDAYLOOPS_GPU` says `low` (the integrated one) or `system`.

use std::path::{Path, PathBuf};
use std::sync::Mutex;
#[cfg(desktop)]
use std::time::Duration;

use tauri::{Emitter, Manager};
#[cfg(desktop)]
use tauri_plugin_updater::{Update, UpdaterExt};

use crate::scope::Scope;

/// Files the page can take: projects and images.
pub const KINDS: &[&str] = &["sundayloop", "png", "jpg", "jpeg", "webp", "heic", "tif", "tiff", "gif", "bmp", "svg"];

/// The paths that are files of a kind the page takes, allowed into the scope.
pub fn allow_files(scope: &Scope, paths: &[PathBuf]) -> Vec<String> {
    paths.iter()
        .filter(|p| p.is_file() && p.extension().is_some_and(|e| KINDS.iter().any(|k| e.eq_ignore_ascii_case(k))))
        .filter_map(|p| scope.allow_picked(p)).map(|p| p.to_string_lossy().into()).collect()
}

/// Files opened before the page was ready for them (None once it is).
#[derive(Default)]
pub struct Pending(Mutex<Option<Vec<String>>>);

impl Pending {
    pub fn new() -> Self { Self(Mutex::new(Some(Vec::new()))) }
}

/// Files opened before setup has made the scope: the Mac can send a file that
/// launched the app before `setup` runs. `setup` passes them on (`opened_early`).
static EARLY: Mutex<Vec<PathBuf>> = Mutex::new(Vec::new());

/// Files opened from outside the app: kept, or handed to the page.
pub fn opened(app: &tauri::AppHandle, paths: &[PathBuf]) {
    let (Some(scope), Some(_)) = (app.try_state::<Scope>(), app.try_state::<Pending>()) else {
        EARLY.lock().unwrap().extend_from_slice(paths);
        return;
    };
    let files = allow_files(&scope, paths);
    if files.is_empty() { return; }
    let pending = app.state::<Pending>();
    let mut kept = pending.0.lock().unwrap();
    match kept.as_mut() {
        Some(list) => list.extend(files),
        None => { let _ = app.emit("files-opened", files); }
    }
    drop(kept);
    if let Some(w) = app.get_webview_window("main") {
        #[cfg(desktop)]
        { let _ = w.unminimize(); let _ = w.set_focus(); }
        #[cfg(mobile)]
        let _ = w;
    }
}

/// Setup has made the scope: the files opened before it.
pub fn opened_early(app: &tauri::AppHandle) {
    let paths = std::mem::take(&mut *EARLY.lock().unwrap());
    if !paths.is_empty() { opened(app, &paths); }
}

/// The page has started: the files opened so far, and later ones come as events.
#[tauri::command]
pub fn take_opened_files(pending: tauri::State<'_, Pending>) -> Vec<String> {
    pending.0.lock().unwrap().take().unwrap_or_default()
}

/// File arguments (Windows: Explorer passes the file as the first argument),
/// made absolute against the folder the app was started from.
pub fn file_args<I: IntoIterator<Item = String>>(args: I, cwd: &Path) -> Vec<PathBuf> {
    args.into_iter().filter(|a| !a.starts_with('-')).map(|a| {
        let p = PathBuf::from(a);
        if p.is_absolute() { p } else { cwd.join(p) }
    }).collect()
}

// MARK: Updates

/// An updater error, tagged for the page (failure.rs): no connection, a
/// download that didn't check out, or an app that can't replace itself where
/// it is (a disk image, or a folder this account can't change).
#[cfg(desktop)]
fn update_err(e: tauri_plugin_updater::Error) -> String {
    use tauri_plugin_updater::Error as E;
    let kind = match &e {
        E::Reqwest(_) | E::Network(_) | E::ReleaseNotFound | E::Http(_) => "offline",
        E::Minisign(_) | E::Base64(_) | E::SignatureUtf8(_) | E::InvalidUpdaterFormat | E::BinaryNotFoundInArchive => "damaged",
        E::Io(i) => match crate::failure::kind(i) { "permission" | "read-only" => "cant-install", k => k },
        E::TempDirNotOnSameMountPoint | E::PreviousAppNotRestored(_) | E::FailedToDetermineExtractPath | E::TempDirNotFound
            | E::AuthenticationFailed | E::PackageInstallFailed => "cant-install",
        _ => "other",
    };
    crate::failure::tag(kind, None, e)
}

/// How long each address in `tauri.conf.json` has to answer a check, before the
/// next is tried. It isn't put on the download of the update itself.
#[cfg(desktop)]
const CHECK_TIMEOUT: Duration = Duration::from_secs(10);

#[cfg(desktop)]
async fn check(app: &tauri::AppHandle) -> Result<Option<Update>, tauri_plugin_updater::Error> {
    app.updater_builder().timeout(CHECK_TIMEOUT).build()?.check().await
}

#[derive(serde::Serialize)]
#[cfg_attr(mobile, allow(dead_code))]
pub struct UpdateInfo { version: String, notes: Option<String> }

/// A newer release, if there is one. `automatic` checks (at launch) are skipped
/// for a build run where it was made (a developer's build). Mobile apps are
/// updated by their store, so there's never one there.
#[cfg(mobile)]
#[tauri::command]
pub async fn update_check(_app: tauri::AppHandle, _automatic: bool) -> Result<Option<UpdateInfo>, String> { Ok(None) }

#[cfg(desktop)]
#[tauri::command]
pub async fn update_check(app: tauri::AppHandle, automatic: bool) -> Result<Option<UpdateInfo>, String> {
    if automatic && crate::source_dir().is_some() { return Ok(None); }
    let update = check(&app).await.map_err(update_err)?;
    Ok(update.map(|u| UpdateInfo { version: u.version.clone(), notes: u.body.clone().filter(|b| !b.trim().is_empty()) }))
}

/// Downloads and installs the newer release, then restarts into it. The page
/// has already offered to save. On Windows the installer closes the app itself.
#[cfg(mobile)]
#[tauri::command]
pub async fn update_install(_app: tauri::AppHandle) -> Result<(), String> { Err("Updates come from the App Store.".into()) }

#[cfg(desktop)]
#[tauri::command]
pub async fn update_install(app: tauri::AppHandle) -> Result<(), String> {
    let update = check(&app).await.map_err(update_err)?
        .ok_or("There's no newer version to install.")?;
    update.download_and_install(|_, _| {}, || {}).await.map_err(update_err)?;
    #[cfg(target_os = "macos")]
    crate::mac_quit::allow();
    app.restart();
}

// MARK: The GPU setting

fn settings_path(app: &tauri::AppHandle) -> Option<PathBuf> {
    app.path().app_data_dir().ok().map(|d| crate::files::plain(d).join("settings.json"))
}

fn read_settings(app: &tauri::AppHandle) -> serde_json::Map<String, serde_json::Value> {
    settings_path(app).and_then(|p| std::fs::read_to_string(p).ok())
        .and_then(|t| serde_json::from_str::<serde_json::Value>(&t).ok())
        .and_then(|v| v.as_object().cloned()).unwrap_or_default()
}

/// `high` (the default), `low` or `system`: `SUNDAYLOOPS_GPU` if set, else the setting.
pub fn gpu_choice(app: &tauri::AppHandle) -> String {
    let env = std::env::var("SUNDAYLOOPS_GPU").unwrap_or_default();
    let choice = if env.is_empty() { read_settings(app).get("gpu").and_then(|v| v.as_str()).unwrap_or("").to_string() } else { env };
    match choice.as_str() { "low" | "system" => choice, _ => "high".into() }
}

/// The GPU setting, and whether it's overridden by `SUNDAYLOOPS_GPU`.
#[tauri::command]
pub fn gpu_setting(app: tauri::AppHandle) -> (String, bool) {
    (gpu_choice(&app), !std::env::var("SUNDAYLOOPS_GPU").unwrap_or_default().is_empty())
}

/// Saves the GPU setting; it applies from the next launch.
#[tauri::command]
pub fn set_gpu_setting(app: tauri::AppHandle, choice: String) -> Result<(), String> {
    if !["high", "low", "system"].contains(&choice.as_str()) { return Err(format!("unknown GPU setting {choice:?}")); }
    let path = settings_path(&app).ok_or("no data folder")?;
    let mut settings = read_settings(&app);
    settings.insert("gpu".into(), choice.into());
    if let Some(dir) = path.parent() { std::fs::create_dir_all(dir).map_err(|e| e.to_string())?; }
    std::fs::write(&path, serde_json::to_string_pretty(&settings).unwrap()).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn file_arguments_are_made_absolute_and_flags_skipped() {
        let cwd = if cfg!(windows) { PathBuf::from(r"C:\Users\me") } else { PathBuf::from("/Users/me") };
        let abs = if cfg!(windows) { r"D:\Songs\Advent.sundayloop" } else { "/Songs/Advent.sundayloop" };
        let got = file_args(["--flag".to_string(), "Advent.sundayloop".into(), abs.into()], &cwd);
        assert_eq!(got, vec![cwd.join("Advent.sundayloop"), PathBuf::from(abs)]);
    }

    #[test]
    fn pending_files_are_taken_once() {
        let p = Pending::new();
        p.0.lock().unwrap().as_mut().unwrap().push("a.sundayloop".into());
        assert_eq!(p.0.lock().unwrap().take().unwrap(), vec!["a.sundayloop".to_string()]);
        assert!(p.0.lock().unwrap().is_none());
    }
}
