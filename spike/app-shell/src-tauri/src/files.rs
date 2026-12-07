// Project files, as LoopCore's ProjectFile and ImageAssets do on the Mac.
//
//     Name.mbg/            a folder (macOS shows it as one file)
//       project.json
//       assets/            imported images, referred to by file name
//
// Bare project JSON can be read and written too; its images are in an
// `assets/` folder beside it. The page does the JSON and the image decoding
// and scaling; this does only the file work. The spike trusts its own page
// with any path: a real app would keep to the folders the user chose.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};
use tauri::Manager;

const JSON_NAME: &str = "project.json";
const ASSETS_NAME: &str = "assets";

fn is_package(p: &Path) -> bool {
    p.extension().is_some_and(|e| e.eq_ignore_ascii_case("mbg"))
}

fn assets_folder(project: &Path) -> PathBuf {
    if is_package(project) { project.join(ASSETS_NAME) } else { project.parent().unwrap_or(Path::new(".")).join(ASSETS_NAME) }
}

fn err(e: impl std::fmt::Display) -> String { e.to_string() }

#[derive(serde::Serialize)]
pub struct Opened { json: String, assets: String }

/// Reads a package's project.json, or a bare JSON file, and says where its images are.
#[tauri::command]
pub fn read_project(path: String) -> Result<Opened, String> {
    let p = PathBuf::from(&path);
    let json_path = if is_package(&p) { p.join(JSON_NAME) } else { p.clone() };
    let json = fs::read_to_string(&json_path).map_err(|e| format!("Couldn't read {}: {e}", json_path.display()))?;
    Ok(Opened { json, assets: assets_folder(&p).to_string_lossy().into() })
}

/// Where an untitled project autosaves: the app's own Application Support folder.
#[tauri::command]
pub fn untitled_path(app: tauri::AppHandle) -> Result<String, String> {
    let dir = app.path().app_data_dir().map_err(err)?;
    fs::create_dir_all(&dir).map_err(err)?;
    Ok(dir.join("Untitled.mbg").to_string_lossy().into())
}

/// Writes a package (or bare JSON if `path` doesn't end in .mbg). The package
/// is built beside the destination and swapped in, so a failed save never
/// leaves half a project. Images come from `assets_from`'s folder: all of them
/// from a package (undo may bring back a layer that used one), only `used`
/// from a bare JSON file's folder (it may be shared). Hard links where the
/// disk allows: images never change once imported.
#[tauri::command]
pub fn save_project(path: String, json: String, assets_from: Option<String>, used: Vec<String>) -> Result<(), String> {
    let dest = PathBuf::from(&path);
    if !is_package(&dest) {
        let tmp = dest.with_extension(format!("json.{}.tmp", stamp()));
        fs::write(&tmp, json).map_err(err)?;
        return fs::rename(&tmp, &dest).map_err(err);
    }
    let parent = dest.parent().ok_or("No folder to save in")?;
    let stem = dest.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    let staging = parent.join(format!(".{stem}-{}.mbg", stamp()));
    let result = (|| -> Result<(), String> {
        fs::create_dir(&staging).map_err(err)?;
        fs::write(staging.join(JSON_NAME), &json).map_err(err)?;
        let assets = staging.join(ASSETS_NAME);
        fs::create_dir(&assets).map_err(err)?;
        if let Some(from) = assets_from {
            let from = PathBuf::from(from);
            let names = if is_package(&from) { None } else { Some(used) };
            share(names.as_deref(), &assets_folder(&from), &assets)?;
        }
        if dest.exists() {
            // Swap: the old package goes aside, the new one in, then the old is removed.
            let old = parent.join(format!(".{stem}-{}-old.mbg", stamp()));
            fs::rename(&dest, &old).map_err(err)?;
            if let Err(e) = fs::rename(&staging, &dest) { let _ = fs::rename(&old, &dest); return Err(err(e)); }
            let _ = fs::remove_dir_all(&old);
        } else {
            fs::rename(&staging, &dest).map_err(err)?;
        }
        Ok(())
    })();
    if staging.exists() { let _ = fs::remove_dir_all(&staging); }
    result
}

fn stamp() -> u128 { SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0) }

fn share(names: Option<&[String]>, from: &Path, to: &Path) -> Result<(), String> {
    let Ok(entries) = fs::read_dir(from) else { return Ok(()) };
    for e in entries.flatten() {
        let name = e.file_name().to_string_lossy().to_string();
        if name.starts_with('.') || names.is_some_and(|n| !n.contains(&name)) { continue; }
        let dst = to.join(&name);
        if dst.exists() { continue; }
        if fs::hard_link(e.path(), &dst).is_err() { fs::copy(e.path(), &dst).map_err(err)?; }
    }
    Ok(())
}

/// Brings the images a bare JSON project uses into a package's assets (opening JSON as untitled).
#[tauri::command]
pub fn bring_images(from_assets: String, to_project: String, names: Vec<String>) -> Result<(), String> {
    if names.is_empty() { return Ok(()); }
    let to = assets_folder(Path::new(&to_project));
    fs::create_dir_all(&to).map_err(err)?;
    share(Some(&names), Path::new(&from_assets), &to)
}

/// A file's bytes (images for the renderer, and image files to import).
#[tauri::command]
pub fn read_file(path: String) -> Result<tauri::ipc::Response, String> {
    fs::read(&path).map(tauri::ipc::Response::new).map_err(|e| format!("Couldn't read {path}: {e}"))
}

/// Writes an imported image into an assets folder, under the name the page chose.
#[tauri::command]
pub fn write_asset(request: tauri::ipc::Request) -> Result<(), String> {
    let h = request.headers();
    let get = |k: &str| h.get(k).and_then(|v| v.to_str().ok()).map(|s| percent_decode(s)).ok_or(format!("missing {k}"));
    let folder = PathBuf::from(get("folder")?);
    let name = get("name")?;
    if name.contains('/') || name.contains('\\') || name.starts_with('.') { return Err(format!("bad asset name {name:?}")); }
    let tauri::ipc::InvokeBody::Raw(bytes) = request.body() else { return Err("expected raw bytes".into()) };
    fs::create_dir_all(&folder).map_err(err)?;
    fs::write(folder.join(name), bytes).map_err(err)
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            if let Ok(v) = u8::from_str_radix(&s[i + 1..i + 3], 16) { out.push(v); i += 3; continue; }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into()
}

/// Writes a file (an exported movie), replacing any there, by way of a temporary file beside it.
#[tauri::command]
pub fn write_file(request: tauri::ipc::Request) -> Result<(), String> {
    let path = request.headers().get("path").and_then(|v| v.to_str().ok()).map(percent_decode).ok_or("missing path")?;
    let tauri::ipc::InvokeBody::Raw(bytes) = request.body() else { return Err("expected raw bytes".into()) };
    let dest = PathBuf::from(&path);
    let tmp = dest.with_extension(format!("{}.tmp", stamp()));
    fs::write(&tmp, bytes).map_err(err)?;
    fs::rename(&tmp, &dest).map_err(err)
}

/// The image files in an assets folder.
#[tauri::command]
pub fn list_assets(folder: String) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(&folder).map(|d| d.flatten()
        .map(|e| e.file_name().to_string_lossy().to_string()).filter(|n| !n.starts_with('.')).collect()).unwrap_or_default();
    names.sort();
    names
}

/// Deletes images the project doesn't use. Only when there's no undo history
/// that could bring one back (after opening).
#[tauri::command]
pub fn remove_unused(folder: String, keep: Vec<String>) -> Vec<String> {
    let mut removed = vec![];
    for name in list_assets(folder.clone()) {
        if !keep.contains(&name) && fs::remove_file(Path::new(&folder).join(&name)).is_ok() { removed.push(name); }
    }
    removed
}
