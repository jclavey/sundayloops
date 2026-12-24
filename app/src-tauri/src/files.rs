// Project files, as LoopCore's ProjectFile and ImageAssets do on the Mac.
//
//     Name.sundayloop      one file: a zip, entries stored, in this order
//       project.json
//       assets/<name>      imported images, referred to by file name
//       thumbnail.png      640 × 360 (320 × 180 up to 0.1.1), the design at phase 0 (for the start screen, the preset gallery and Quick Look)
//
// While a project is open its images are unpacked into a working folder in
// the cache (Open/<name>-<hash of path>/assets), where the renderer reads
// them and imports go. Saving writes the whole file again, atomically. Images
// have unique names and never change, so the working folder only gains them.
// The reader also takes deflated entries, one enclosing folder and __MACOSX
// entries, so a project folder zipped by Finder or Windows opens too.
//
// Bare project JSON can be read and written too; its images are in an
// `assets/` folder beside it. The page does the JSON and the image decoding
// and scaling; this does only the file work, and only on paths the scope
// allows (scope.rs).

use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};
use tauri::{Manager, State};

use crate::failure::{self, err};
use crate::scope::Scope;

const EXTENSION: &str = "sundayloop";
const JSON_NAME: &str = "project.json";
const ASSETS_NAME: &str = "assets";
const THUMBNAIL_NAME: &str = "thumbnail.png";

fn is_project_file(p: &Path) -> bool {
    p.extension().is_some_and(|e| e.eq_ignore_ascii_case(EXTENSION))
}

/// A path without Windows' `\\?\` prefix (which refuses `/` as a separator), as dunce does.
pub fn plain(p: PathBuf) -> PathBuf {
    let s = p.to_string_lossy();
    match s.strip_prefix(r"\\?\") {
        Some(rest) if !rest.starts_with("UNC\\") => PathBuf::from(rest.to_string()),
        _ => p,
    }
}

/// FNV-1a, so the same file always gets the same working folder.
fn fnv1a(s: &str) -> u64 {
    s.bytes().fold(0xcbf2_9ce4_8422_2325, |h, b| (h ^ b as u64).wrapping_mul(0x0100_0000_01b3))
}

/// Where a project's images are: its working folder for a project file, else `assets/` beside the JSON.
fn assets_folder(app: &tauri::AppHandle, project: &Path) -> PathBuf {
    if !is_project_file(project) {
        return project.parent().unwrap_or(Path::new(".")).join(ASSETS_NAME);
    }
    let stem = project.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    let cache = app.path().app_cache_dir().unwrap_or_else(|_| std::env::temp_dir());
    plain(cache).join("Open").join(format!("{stem}-{:016x}", fnv1a(&project.to_string_lossy()))).join(ASSETS_NAME)
}

#[derive(serde::Serialize)]
pub struct Opened { json: String, assets: String }

/// Where a project's images are (see assets_folder).
#[tauri::command(rename_all = "camelCase")]
pub fn project_assets(app: tauri::AppHandle, path: String) -> String {
    assets_folder(&app, Path::new(&path)).to_string_lossy().into()
}

/// Reads a project file (unpacking its images into the working folder), or a bare JSON file.
#[tauri::command]
pub fn read_project(app: tauri::AppHandle, scope: State<Scope>, path: String) -> Result<Opened, String> {
    scope.check(&path)?;
    let p = PathBuf::from(&path);
    let assets = assets_folder(&app, &p);
    let json = if is_project_file(&p) {
        read_zip(&p, &assets)?
    } else {
        fs::read_to_string(&p).map_err(err)?
    };
    Ok(Opened { json, assets: assets.to_string_lossy().into() })
}

fn read_zip(p: &Path, assets: &Path) -> Result<String, String> {
    let mut zip = zip::ZipArchive::new(fs::File::open(p).map_err(err)?).map_err(|e| match e {
        zip::result::ZipError::Io(i) => failure::io(&i),
        _ => failure::tag("not-project", None, "it isn't a zip"),
    })?;
    let names: Vec<String> = (0..zip.len()).filter_map(|i| zip.by_index_raw(i).ok().and_then(|f| f.name().ok().map(|n| n.to_string())))
        .filter(|n| !n.starts_with("__MACOSX/")).collect();
    // project.json at the top, or inside one enclosing folder (a zipped folder).
    let prefix = if names.iter().any(|n| n == JSON_NAME) { String::new() } else {
        names.iter().find(|n| n.matches('/').count() == 1 && n.ends_with(&format!("/{JSON_NAME}")))
            .map(|n| n[..n.len() - JSON_NAME.len()].to_string())
            .ok_or_else(|| failure::tag("damaged", None, "it has no project.json"))?
    };
    let mut json = String::new();
    zip.by_name(&format!("{prefix}{JSON_NAME}")).map_err(err)?.read_to_string(&mut json).map_err(err)?;
    // Images the working folder doesn't have yet.
    let image_prefix = format!("{prefix}{ASSETS_NAME}/");
    for n in &names {
        let Some(name) = n.strip_prefix(&image_prefix) else { continue };
        if name.is_empty() || name.contains('/') || name.starts_with('.') || assets.join(name).exists() { continue; }
        fs::create_dir_all(assets).map_err(err)?;
        let mut bytes = vec![];
        zip.by_name(n).map_err(err)?.read_to_end(&mut bytes).map_err(err)?;
        let tmp = assets.join(format!(".{name}.{}.tmp", stamp()));
        fs::write(&tmp, bytes).map_err(err)?;
        fs::rename(&tmp, assets.join(name)).map_err(err)?;
    }
    Ok(json)
}

/// Where an untitled project autosaves: the app's own data folder.
#[tauri::command]
pub fn untitled_path(app: tauri::AppHandle) -> Result<String, String> {
    let dir = plain(app.path().app_data_dir().map_err(err)?);
    fs::create_dir_all(&dir).map_err(err)?;
    Ok(dir.join(format!("Untitled.{EXTENSION}")).to_string_lossy().into())
}

/// Writes a project file (or bare JSON if `path` doesn't end in .sundayloop),
/// to a temporary file beside it that's then renamed over it, so a failed save
/// never leaves half a project. Images come from `assets_from`'s folder: all of
/// them from a project file (undo may bring back a layer that used one), only
/// `used` from a bare JSON file's folder (it may be shared). They're also
/// linked into the destination's working folder, for a Save As.
#[tauri::command]
pub fn save_project(app: tauri::AppHandle, scope: State<Scope>, path: String, json: String, assets_from: Option<String>, used: Vec<String>,
                    thumbnail: Option<Vec<u8>>, only_used: Option<bool>) -> Result<(), String> {
    scope.check(&path)?;
    let dest = PathBuf::from(&path);
    let tmp = dest.with_file_name(format!(".{}.{}.tmp", dest.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(), stamp()));
    if !is_project_file(&dest) {
        fs::write(&tmp, json).map_err(err)?;
        return failure::replace(&tmp, &dest);
    }
    let mut images: Vec<(String, PathBuf)> = vec![];
    if let Some(from) = assets_from.map(PathBuf::from) {
        let folder = assets_folder(&app, &from);
        scope.check(&folder)?;
        // From a project file, all its images (kept for undo too), unless only the used ones are asked for (a copy).
        let all = is_project_file(&from) && !only_used.unwrap_or(false);
        for name in asset_names(&folder) {
            if all || used.contains(&name) { images.push((name.clone(), folder.join(&name))); }
        }
    }
    let result = (|| -> Result<(), String> {
        let mut zip = zip::ZipWriter::new(fs::File::create(&tmp).map_err(err)?);
        let stored = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
        zip.start_file(JSON_NAME, stored).map_err(err)?;
        zip.write_all(json.as_bytes()).map_err(err)?;
        for (name, file) in &images {
            zip.start_file(format!("{ASSETS_NAME}/{name}"), stored).map_err(err)?;
            zip.write_all(&fs::read(file).map_err(err)?).map_err(err)?;
        }
        if let Some(png) = &thumbnail {
            zip.start_file(THUMBNAIL_NAME, stored).map_err(err)?;
            zip.write_all(png).map_err(err)?;
        }
        zip.finish().map_err(err)?.sync_all().map_err(err)?;
        failure::replace(&tmp, &dest)
    })();
    if tmp.exists() { let _ = fs::remove_file(&tmp); }
    result?;
    // Save As: the copy's working folder gets the images too (linked: they never change).
    let to = assets_folder(&app, &dest);
    if !images.is_empty() && images[0].1.parent() != Some(to.as_path()) {
        fs::create_dir_all(&to).map_err(err)?;
        for (name, file) in &images {
            let dst = to.join(name);
            if !dst.exists() && fs::hard_link(file, &dst).is_err() { fs::copy(file, &dst).map_err(err)?; }
        }
    }
    Ok(())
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

/// Brings the images a bare JSON project uses into a project's working folder (opening JSON as untitled).
#[tauri::command]
pub fn bring_images(app: tauri::AppHandle, scope: State<Scope>, from_assets: String, to_project: String, names: Vec<String>) -> Result<(), String> {
    if names.is_empty() { return Ok(()); }
    let to = assets_folder(&app, Path::new(&to_project));
    scope.check(&from_assets)?;
    scope.check(&to)?;
    fs::create_dir_all(&to).map_err(err)?;
    share(Some(&names), Path::new(&from_assets), &to)
}

/// The thumbnail saved in a project file: empty if it has none or can't be read.
#[tauri::command]
pub fn read_thumbnail(scope: State<Scope>, path: String) -> tauri::ipc::Response {
    let bytes = scope.check(&path).ok().and_then(|_| thumbnail(Path::new(&path))).unwrap_or_default();
    tauri::ipc::Response::new(bytes)
}

fn thumbnail(p: &Path) -> Option<Vec<u8>> {
    let mut zip = zip::ZipArchive::new(fs::File::open(p).ok()?).ok()?;
    // At the top, or inside one enclosing folder (a zipped folder).
    let name = (0..zip.len()).filter_map(|i| zip.by_index_raw(i).ok().and_then(|f| f.name().ok().map(|n| n.to_string())))
        .find(|n| !n.starts_with("__MACOSX/") && (n == THUMBNAIL_NAME || (n.matches('/').count() == 1 && n.ends_with(&format!("/{THUMBNAIL_NAME}")))))?;
    let mut bytes = vec![];
    zip.by_name(&name).ok()?.read_to_end(&mut bytes).ok()?;
    Some(bytes)
}

/// A file's bytes (images for the renderer, and image files to import).
#[tauri::command]
pub fn read_file(scope: State<Scope>, path: String) -> Result<tauri::ipc::Response, String> {
    scope.check(&path)?;
    fs::read(&path).map(tauri::ipc::Response::new).map_err(err)
}

/// Writes an imported image into an assets folder, under the name the page chose.
#[tauri::command]
pub fn write_asset(scope: State<Scope>, request: tauri::ipc::Request) -> Result<(), String> {
    let h = request.headers();
    let get = |k: &str| h.get(k).and_then(|v| v.to_str().ok()).map(|s| percent_decode(s)).ok_or(format!("missing {k}"));
    let folder = PathBuf::from(get("folder")?);
    let name = get("name")?;
    if name.contains('/') || name.contains('\\') || name.starts_with('.') { return Err(format!("bad asset name {name:?}")); }
    scope.check(&folder)?;
    let tauri::ipc::InvokeBody::Raw(bytes) = request.body() else { return Err("expected raw bytes".into()) };
    fs::create_dir_all(&folder).map_err(err)?;
    fs::write(folder.join(name), bytes).map_err(err)
}

pub fn percent_decode(s: &str) -> String {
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
pub fn write_file(scope: State<Scope>, request: tauri::ipc::Request) -> Result<(), String> {
    let path = request.headers().get("path").and_then(|v| v.to_str().ok()).map(percent_decode).ok_or("missing path")?;
    scope.check(&path)?;
    let tauri::ipc::InvokeBody::Raw(bytes) = request.body() else { return Err("expected raw bytes".into()) };
    let dest = PathBuf::from(&path);
    let tmp = dest.with_extension(format!("{}.tmp", stamp()));
    if let Err(e) = fs::write(&tmp, bytes) { let _ = fs::remove_file(&tmp); return Err(err(e)); }
    failure::replace(&tmp, &dest)
}

/// The image files in an assets folder.
#[tauri::command]
pub fn list_assets(scope: State<Scope>, folder: String) -> Result<Vec<String>, String> {
    scope.check(&folder)?;
    Ok(asset_names(Path::new(&folder)))
}

fn asset_names(folder: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(folder).map(|d| d.flatten()
        .map(|e| e.file_name().to_string_lossy().to_string()).filter(|n| !n.starts_with('.')).collect()).unwrap_or_default();
    names.sort();
    names
}

/// Deletes images the project doesn't use. Only when there's no undo history
/// that could bring one back (after opening).
#[tauri::command]
pub fn remove_unused(scope: State<Scope>, folder: String, keep: Vec<String>) -> Result<Vec<String>, String> {
    scope.check(&folder)?;
    let mut removed = vec![];
    for name in asset_names(Path::new(&folder)) {
        if !keep.contains(&name) && fs::remove_file(Path::new(&folder).join(&name)).is_ok() { removed.push(name); }
    }
    Ok(removed)
}

// MARK: - The user's own palettes and presets (files/userStore.ts)

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UserFolders { palettes: String, preset_projects: String, preset_layers: String }

/// The folders for the user's palettes and presets, in the app's data folder, made if missing.
#[tauri::command]
pub fn user_folders(app: tauri::AppHandle) -> Result<UserFolders, String> {
    let data = plain(app.path().app_data_dir().map_err(err)?);
    let [palettes, projects, layers] = [data.join("Palettes"), data.join("Presets").join("Projects"), data.join("Presets").join("Layers")];
    for f in [&palettes, &projects, &layers] { fs::create_dir_all(f).map_err(err)?; }
    let s = |p: PathBuf| p.to_string_lossy().to_string();
    Ok(UserFolders { palettes: s(palettes), preset_projects: s(projects), preset_layers: s(layers) })
}

#[tauri::command]
pub fn file_exists(scope: State<Scope>, path: String) -> Result<bool, String> {
    scope.check(&path)?;
    Ok(Path::new(&path).exists())
}

/// Moves a file to the Trash (the Recycle Bin on Windows), so it can be put back; or deletes it.
/// On mobile, which has no Trash to move it to, it's always deleted.
#[tauri::command]
pub fn trash_file(scope: State<Scope>, path: String, permanently: bool) -> Result<(), String> {
    scope.check(&path)?;
    #[cfg(desktop)]
    { if permanently { fs::remove_file(&path).map_err(err) } else { trash::delete(&path).map_err(err) } }
    #[cfg(mobile)]
    { let _ = permanently; fs::remove_file(&path).map_err(err) }
}
