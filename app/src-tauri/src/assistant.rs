// The app's end of the assistant's socket. The page starts it when it's ready
// to answer (`assistant_listen`); each line from a relay goes to the page as an
// `assistant-message` event, and the page's replies come back through
// `assistant_send`. The tools themselves run in the page (src/assistant).
//
// Paths a tool call names (a project to open or create, an image, an export)
// are let into the file scope here, before the page sees them: the socket can
// only be reached by this user, through the relay Claude runs for them.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use tauri::{Emitter, Manager};

use crate::scope::Scope;
use crate::socket::{self, Listener, Stream};

#[derive(Default)]
pub struct Link {
    conns: Mutex<HashMap<u64, Arc<Stream>>>,
    next: AtomicU64,
    path: Mutex<Option<PathBuf>>,
}

#[derive(Clone, serde::Serialize)]
struct Message { conn: u64, line: String }

/// Starts listening (once); returns the socket's path.
#[tauri::command]
pub fn assistant_listen(app: tauri::AppHandle, link: tauri::State<'_, Arc<Link>>) -> Result<String, String> {
    let mut listening = link.path.lock().unwrap();
    if let Some(p) = listening.as_ref() { return Ok(p.to_string_lossy().into()); }
    let path = socket::socket_path().ok_or("no folder for the assistant's socket")?;
    let listener = Listener::bind(&path).map_err(|e| format!("The assistant can't connect: {e}"))?;
    *listening = Some(path.clone());
    let link = link.inner().clone();
    std::thread::spawn(move || {
        // The listener lives as long as this thread, which is as long as the app.
        while let Ok(stream) = listener.accept() {
            let id = link.next.fetch_add(1, Ordering::Relaxed) + 1;
            let stream = Arc::new(stream);
            link.conns.lock().unwrap().insert(id, stream.clone());
            let (app, link) = (app.clone(), link.clone());
            std::thread::spawn(move || {
                for line in stream.lines() {
                    allow_paths(&app.state::<Scope>(), &line);
                    let _ = app.emit_to("main", "assistant-message", Message { conn: id, line });
                }
                link.conns.lock().unwrap().remove(&id);
                let _ = app.emit_to("main", "assistant-closed", id);
            });
        }
    });
    Ok(path.to_string_lossy().into())
}

/// Sends one message to a relay. An error if it has gone.
#[tauri::command]
pub fn assistant_send(link: tauri::State<'_, Arc<Link>>, conn: u64, line: String) -> Result<(), String> {
    let stream = link.conns.lock().unwrap().get(&conn).cloned().ok_or("the assistant has disconnected")?;
    stream.write_line(&line).map_err(|e| e.to_string())
}

/// Lets a file beside a project the scope already allows be written: an export's default
/// destination ("Name 1080p60 20s.mp4" beside the project). Only a plain .mp4 name.
#[tauri::command(rename_all = "camelCase")]
pub fn allow_beside(scope: tauri::State<'_, Scope>, project: String, file_name: String) -> Result<String, String> {
    beside(&scope, &project, &file_name)
}

fn beside(scope: &Scope, project: &str, file_name: &str) -> Result<String, String> {
    scope.check(project)?;
    let plain = !file_name.is_empty() && !file_name.contains(['/', '\\']) && file_name != ".." && file_name != ".";
    if !plain || !file_name.to_ascii_lowercase().ends_with(".mp4") {
        return Err(format!("{file_name:?} isn't a movie file name"));
    }
    let dest = Path::new(project).parent().ok_or("the project has no folder")?.join(file_name);
    scope.add_file(&dest).map(|p| p.to_string_lossy().into()).ok_or_else(|| "not an absolute path".into())
}

#[derive(serde::Serialize)]
pub struct PathInfo { exists: bool, #[serde(rename = "folderExists")] folder_exists: bool }

/// Whether a path a tool call named (so in the scope) exists, and its folder: create_project
/// and save_as refuse a file that's there or a folder that isn't.
#[tauri::command]
pub fn assistant_path(scope: tauri::State<'_, Scope>, path: String) -> Result<PathInfo, String> {
    scope.check(&path)?;
    let p = Path::new(&path);
    Ok(PathInfo { exists: p.exists(), folder_exists: p.parent().is_some_and(Path::is_dir) })
}

/// The name the relay is registered under while the Swift app keeps `sundayloops` (PLAN: until phase 7).
pub const SERVER_NAME: &str = "sundayloops-next";

#[derive(serde::Serialize)]
pub struct Setup {
    command: String, #[serde(rename = "desktopJson")] desktop_json: String, exe: String,
    /// Claude Desktop's configuration file, where it would be on this computer.
    #[serde(rename = "desktopConfig")] desktop_config: Option<String>,
    /// Whether that file is there yet (Claude Desktop writes it when first set up).
    #[serde(rename = "desktopConfigExists")] desktop_config_exists: bool,
}

/// Claude Desktop's configuration file. The app only shows where it is: the user edits it
/// (Claude's own file; a one-click install is a Desktop Extension, PLAN phase 6).
fn claude_desktop_config() -> Option<std::path::PathBuf> {
    let var = |k: &str| std::env::var_os(k).filter(|v| !v.is_empty()).map(std::path::PathBuf::from);
    let name = "claude_desktop_config.json";
    #[cfg(target_os = "macos")]
    return var("HOME").map(|h| h.join("Library/Application Support/Claude").join(name));
    #[cfg(windows)]
    {
        let roaming = var("APPDATA").map(|a| a.join("Claude"));
        if roaming.as_ref().is_some_and(|d| d.is_dir()) { return roaming.map(|d| d.join(name)); }
        // Installed from the Microsoft Store, its AppData is kept inside its package (unverified).
        let packaged = var("LOCALAPPDATA").and_then(|l| std::fs::read_dir(l.join("Packages")).ok())
            .and_then(|mut it| it.find_map(|e| {
                let e = e.ok()?;
                let d = e.path().join(r"LocalCache\Roaming\Claude");
                (e.file_name().to_string_lossy().starts_with("Claude") && d.is_dir()).then_some(d)
            }));
        return packaged.or(roaming).map(|d| d.join(name));
    }
    #[cfg(not(any(target_os = "macos", windows)))]
    return var("XDG_CONFIG_HOME").or_else(|| var("HOME").map(|h| h.join(".config"))).map(|c| c.join("Claude").join(name));
}

/// Shows Claude Desktop's configuration file in Finder or Explorer (or its folder, if the
/// file isn't there yet). Never creates or changes anything.
#[tauri::command]
pub fn reveal_claude_config() -> Result<(), String> {
    let file = claude_desktop_config().ok_or("no home folder")?;
    let folder = file.parent().ok_or("no folder")?.to_path_buf();
    if !folder.is_dir() {
        return Err("Claude Desktop doesn't seem to be installed for this account: its settings folder isn't there. Install it, open it once, then try again.".into());
    }
    #[cfg(target_os = "macos")]
    let r = if file.exists() { std::process::Command::new("open").arg("-R").arg(&file).spawn() }
            else { std::process::Command::new("open").arg(&folder).spawn() };
    #[cfg(windows)]
    let r = if file.exists() { std::process::Command::new("explorer").arg(format!("/select,{}", file.display())).spawn() }
            else { std::process::Command::new("explorer").arg(&folder).spawn() };
    #[cfg(not(any(target_os = "macos", windows)))]
    let r = std::process::Command::new("xdg-open").arg(&folder).spawn();
    r.map(|_| ()).map_err(|e| e.to_string())
}

/// How to connect Claude to this copy of the app (Help › Connect to Claude…): the Claude
/// Code command, and the entry for Claude Desktop's configuration.
#[tauri::command]
pub fn assistant_setup() -> Result<Setup, String> {
    let exe = crate::files::plain(std::env::current_exe().map_err(|e| e.to_string())?).to_string_lossy().to_string();
    Ok(setup_for(&exe))
}

fn setup_for(exe: &str) -> Setup {
    let quoted = if cfg!(windows) { format!("\"{exe}\"") } else { format!("'{}'", exe.replace('\'', "'\\''")) };
    let desktop = serde_json::json!({ "mcpServers": { SERVER_NAME: { "command": exe, "args": ["--mcp"] } } });
    let config = claude_desktop_config();
    Setup {
        command: format!("claude mcp add --scope user {SERVER_NAME} -- {quoted} --mcp"),
        desktop_json: serde_json::to_string_pretty(&desktop).unwrap_or_default(),
        exe: exe.to_string(),
        desktop_config_exists: config.as_ref().is_some_and(|c| c.exists()),
        desktop_config: config.map(|c| c.to_string_lossy().into()),
    }
}

/// The tools' arguments that name files, by tool. Projects are remembered (as if
/// picked), so they reopen from the recent list after a restart.
const PATHS: &[(&str, &str, bool)] = &[
    ("open_project", "path", true),
    ("create_project", "path", true),
    ("save_as", "path", true),
    ("export", "path", false),
    ("import_image", "path", false),
    ("set_palette", "from_image", false),
];

fn allow_paths(scope: &Scope, line: &str) {
    for (path, remember) in named_paths(line) {
        if remember { scope.allow_picked(&path); } else { scope.add_file(&path); }
    }
}

/// The absolute paths a tools/call line names (the relay has made them absolute).
fn named_paths(line: &str) -> Vec<(PathBuf, bool)> {
    let Ok(msg) = serde_json::from_str::<serde_json::Value>(line) else { return vec![] };
    if msg["method"] != "tools/call" { return vec![]; }
    let (tool, args) = (&msg["params"]["name"], &msg["params"]["arguments"]);
    PATHS.iter().filter(|(t, _, _)| tool == t)
        .filter_map(|(_, key, remember)| args[key].as_str().map(|p| (PathBuf::from(p), *remember)))
        .filter(|(p, _)| p.is_absolute())
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn abs(p: &str) -> String { if cfg!(windows) { format!(r"C:\Users\me\{p}") } else { format!("/Users/me/{p}") } }

    #[test]
    fn paths_from_tool_calls() {
        let call = |tool: &str, args: serde_json::Value| serde_json::json!({"jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": {"name": tool, "arguments": args}}).to_string();
        assert_eq!(named_paths(&call("open_project", serde_json::json!({"path": abs("a.sundayloop")}))),
                   vec![(PathBuf::from(abs("a.sundayloop")), true)]);
        assert_eq!(named_paths(&call("set_palette", serde_json::json!({"from_image": abs("p.png")}))),
                   vec![(PathBuf::from(abs("p.png")), false)]);
        assert!(named_paths(&call("open_project", serde_json::json!({"path": "relative.sundayloop"}))).is_empty());
        assert!(named_paths(&call("get_project", serde_json::json!({"path": abs("x")}))).is_empty(), "only the tools' path arguments");
        assert!(named_paths(r#"{"method":"notifications/cancelled","params":{"requestId":1}}"#).is_empty());
    }

    #[test]
    fn setup_commands_quote_the_path() {
        let s = setup_for("/Applications/Sunday Loops.app/Contents/MacOS/SundayLoops");
        if !cfg!(windows) {
            assert_eq!(s.command, "claude mcp add --scope user sundayloops-next -- '/Applications/Sunday Loops.app/Contents/MacOS/SundayLoops' --mcp");
        }
        let j: serde_json::Value = serde_json::from_str(&s.desktop_json).unwrap();
        assert_eq!(j["mcpServers"]["sundayloops-next"]["args"][0], "--mcp");
    }

    #[test]
    fn export_beside_its_project() {
        let scope = Scope::new(vec![], None);
        let project = abs("Docs/Advent.sundayloop");
        scope.allow_picked(Path::new(&project));
        let dest = abs(&format!("Docs{}Advent 1080p60 20s.mp4", std::path::MAIN_SEPARATOR)); // as the app joins it
        assert!(scope.check(&dest).is_err());
        assert!(beside(&scope, &project, "../evil.mp4").is_err());
        assert!(beside(&scope, &project, "notes.txt").is_err());
        assert!(beside(&scope, &abs("Docs/Other.sundayloop"), "x.mp4").is_err(), "only beside an allowed project");
        assert_eq!(beside(&scope, &project, "Advent 1080p60 20s.mp4"), Ok(dest.clone()));
        assert!(scope.check(&dest).is_ok());
    }
}
