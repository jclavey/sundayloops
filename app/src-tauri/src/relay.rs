// `SundayLoops --mcp`: the MCP server Claude runs. It speaks MCP (JSON-RPC 2.0,
// one message per line) on stdin and stdout and passes tool calls to the
// running app over its socket, launching the app if it isn't running. The
// tools run in the app (src/assistant), so they show in its preview and undo
// there. Nothing but protocol messages may go to stdout.
//
// `initialize`, `ping` and `tools/list` are answered here, from the tool list
// built in (assistant-tools.json, generated from the app's tools), so starting
// Claude doesn't open the app: only a tool call does. Paths in a call are made
// absolute here, against Claude's working folder, which the app doesn't know.
//
// The built-in list is this relay's: a Claude session keeps its relay running
// while the app is updated or rebuilt underneath it. So each time the relay
// connects to the app it asks for the app's own list, and if that differs it
// takes it and tells Claude (notifications/tools/list_changed): otherwise the
// session would go on without tools the app has added (as `save` was, when
// autosave went).

use std::collections::HashSet;
use std::io::{BufRead, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use crate::socket::{self, Stream};

const TOOLS: &str = include_str!("../assistant-tools.json");
/// The id of the relay's own request for the app's tool list (Claude's ids are its own numbers).
const TOOLS_REQUEST: &str = "sundayloops-relay:tools/list";
/// Newest first. A client asking for one of these gets it; otherwise the newest.
const PROTOCOL_VERSIONS: &[&str] = &["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
/// How long to wait for the app to start listening after launching it.
const LAUNCH_WAIT: Duration = Duration::from_secs(15);

/// Where the relay writes: stdout, one message per line.
type Out = Arc<dyn Fn(&str) + Send + Sync>;

struct Relay {
    out: Out,
    socket: PathBuf,
    launch: Box<dyn Fn() -> Result<(), String> + Send + Sync>,
    cwd: PathBuf,
    home: Option<PathBuf>,
    /// The server's name and instructions, from the built-in list (the tools themselves are in `State`).
    about: Value,
    state: Arc<Mutex<State>>,
}

#[derive(Default)]
struct State {
    link: Option<Arc<Stream>>,
    /// The tools offered: the built-in list until the app gives its own.
    tools: Value,
    /// Calls sent to the app and not yet answered, by id (as JSON text).
    pending: HashSet<String>,
    /// Calls the client cancelled: MCP says they get no reply.
    cancelled: HashSet<String>,
}

/// Runs the relay until stdin closes. Returns the exit code.
pub fn run() -> i32 {
    let stdout = Mutex::new(std::io::stdout());
    let out: Out = Arc::new(move |line: &str| {
        let mut o = stdout.lock().unwrap();
        let _ = o.write_all(line.as_bytes()).and_then(|_| o.write_all(b"\n")).and_then(|_| o.flush());
    });
    let Some(socket) = socket::socket_path() else {
        eprintln!("SundayLoops --mcp: no home folder for the app's socket");
        return 1;
    };
    let relay = Relay::new(out, socket, Box::new(launch_app));
    for line in std::io::stdin().lock().lines().map_while(Result::ok) { relay.handle(&line); }
    0
}

impl Relay {
    fn new(out: Out, socket: PathBuf, launch: Box<dyn Fn() -> Result<(), String> + Send + Sync>) -> Relay {
        let mut about: Value = serde_json::from_str(TOOLS).expect("assistant-tools.json is JSON");
        let tools = about["tools"].take();
        let home = std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).map(PathBuf::from);
        let state = Arc::new(Mutex::new(State { tools, ..Default::default() }));
        Relay { out, socket, launch, cwd: std::env::current_dir().unwrap_or_default(), home, about, state }
    }

    fn send(&self, msg: &Value) { (self.out)(&msg.to_string()) }

    fn handle(&self, line: &str) {
        let line = line.trim();
        if line.is_empty() { return; }
        let Ok(msg) = serde_json::from_str::<Value>(line) else {
            return self.send(&error(Value::Null, -32700, "Parse error"));
        };
        match msg {
            Value::Array(batch) => {
                let replies: Vec<Value> = batch.into_iter().filter_map(|m| self.message(m)).collect();
                if !replies.is_empty() { self.send(&Value::Array(replies)); }
            }
            m => if let Some(r) = self.message(m) { self.send(&r) },
        }
    }

    /// The reply to one message, if it gets one here. A tool call's reply comes later, from the app.
    fn message(&self, msg: Value) -> Option<Value> {
        let Some(method) = msg["method"].as_str() else {
            // A response to us (we never ask), or nonsense with an id.
            let is_response = msg.get("result").is_some() || msg.get("error").is_some();
            return msg.get("id").filter(|_| !is_response).map(|id| error(id.clone(), -32600, "Invalid request"));
        };
        if method == "notifications/cancelled" {
            self.cancel(&msg);
            return None;
        }
        let id = msg.get("id")?.clone(); // other notifications: initialized, ...
        let params = &msg["params"];
        match method {
            "initialize" => {
                let asked = params["protocolVersion"].as_str().unwrap_or("");
                let version = PROTOCOL_VERSIONS.iter().find(|v| **v == asked).unwrap_or(&PROTOCOL_VERSIONS[0]);
                Some(result(id, json!({
                    "protocolVersion": version,
                    "capabilities": {"tools": {"listChanged": true}},
                    "serverInfo": {"name": self.about["name"], "version": env!("CARGO_PKG_VERSION")},
                    "instructions": self.about["instructions"],
                })))
            }
            "ping" => Some(result(id, json!({}))),
            "tools/list" => Some(result(id, json!({"tools": self.state.lock().unwrap().tools.clone()}))),
            "tools/call" => {
                let Some(name) = params["name"].as_str() else {
                    return Some(error(id, -32602, "tools/call needs a tool name"));
                };
                let known = self.state.lock().unwrap().tools.as_array().is_some_and(|ts| ts.iter().any(|t| t["name"] == name));
                if !known { return Some(error(id, -32602, &format!("Unknown tool: {name}"))); }
                let mut msg = msg;
                self.absolute_paths(&mut msg["params"]["arguments"]);
                self.call(id, &msg)
            }
            _ => Some(error(id, -32601, &format!("Method not found: {method}"))),
        }
    }

    /// Passes a call to the app; its reply (and progress) is relayed by the connection's
    /// reader. A reply here only if the app can't be reached.
    fn call(&self, id: Value, msg: &Value) -> Option<Value> {
        let key = id.to_string();
        for attempt in 0..2 {
            let link = match self.connection(attempt > 0) {
                Ok(l) => l,
                Err(e) => return Some(tool_error(id, &e)),
            };
            self.state.lock().unwrap().pending.insert(key.clone());
            if link.write_line(&msg.to_string()).is_ok() { return None; }
            // The app went away since the last call: drop the link and try a fresh one.
            let mut st = self.state.lock().unwrap();
            st.pending.remove(&key);
            if st.link.as_ref().is_some_and(|l| Arc::ptr_eq(l, &link)) { st.link = None; }
        }
        Some(tool_error(id, "Couldn't send the request to the SundayLoops app. Quit it and open it again, then retry."))
    }

    fn cancel(&self, msg: &Value) {
        let Some(id) = msg["params"].get("requestId") else { return };
        let mut st = self.state.lock().unwrap();
        if !st.pending.contains(&id.to_string()) { return; }
        st.cancelled.insert(id.to_string());
        if let Some(l) = st.link.clone() { drop(st); let _ = l.write_line(&msg.to_string()); }
    }

    /// The connection to the app: the one open, or a new one, launching the app if
    /// nothing is listening.
    fn connection(&self, fresh: bool) -> Result<Arc<Stream>, String> {
        if !fresh && let Some(l) = self.state.lock().unwrap().link.clone() { return Ok(l); }
        let stream = match Stream::connect(&self.socket) {
            Ok(s) => s,
            Err(_) => {
                (self.launch)().map_err(|e| format!("SundayLoops isn't running, and couldn't be opened: {e}"))?;
                let start = Instant::now();
                loop {
                    if let Ok(s) = Stream::connect(&self.socket) { break s; }
                    if start.elapsed() > LAUNCH_WAIT {
                        return Err(format!("SundayLoops isn't running, and didn't start within {} seconds. Open it, then try again.", LAUNCH_WAIT.as_secs()));
                    }
                    std::thread::sleep(Duration::from_millis(200));
                }
            }
        };
        let link = Arc::new(stream);
        self.state.lock().unwrap().link = Some(link.clone());
        let (out, state, reader) = (self.out.clone(), self.state.clone(), link.clone());
        std::thread::spawn(move || relay_replies(reader, out, state));
        // The app's own tools, which may be newer than this relay's (its reply is handled in relay_replies).
        let _ = link.write_line(&json!({"jsonrpc": "2.0", "id": TOOLS_REQUEST, "method": "tools/list"}).to_string());
        Ok(link)
    }

    /// Path arguments made absolute: `~` is the home folder, relative paths are Claude's
    /// working folder's, and `..` is worked out (the app refuses paths with it).
    fn absolute_paths(&self, args: &mut Value) {
        for key in ["path", "from_image"] {
            let Some(p) = args.get(key).and_then(Value::as_str) else { continue };
            let expanded = match (p.strip_prefix('~'), &self.home) {
                (Some(rest), Some(home)) if rest.is_empty() || rest.starts_with(['/', '\\']) => home.join(rest.trim_start_matches(['/', '\\'])),
                _ => PathBuf::from(p),
            };
            args[key] = Value::String(lexical(&self.cwd.join(expanded)).to_string_lossy().into());
        }
    }
}

/// Relays what the app sends: progress as it comes, and each reply unless its call was
/// cancelled. If the app closes, calls still waiting are answered with an error.
fn relay_replies(link: Arc<Stream>, out: Out, state: Arc<Mutex<State>>) {
    for line in link.lines() {
        let Ok(msg) = serde_json::from_str::<Value>(&line) else { continue };
        if msg.get("method").is_some() { out(&line); continue; }
        let Some(id) = msg.get("id") else { continue };
        if id == TOOLS_REQUEST {
            // An app older than this relay doesn't answer it (an error): the built-in list stays.
            let Some(tools) = msg["result"].get("tools").filter(|t| t.is_array()) else { continue };
            let mut st = state.lock().unwrap();
            if st.tools == *tools { continue; }
            st.tools = tools.clone();
            drop(st);
            out(&json!({"jsonrpc": "2.0", "method": "notifications/tools/list_changed"}).to_string());
            continue;
        }
        let key = id.to_string();
        let mut st = state.lock().unwrap();
        st.pending.remove(&key);
        if st.cancelled.remove(&key) { continue; }
        drop(st);
        if let Some(e) = msg.get("error") {
            // The app doesn't know this tool: it's a different version from this relay.
            let text = format!("The running SundayLoops app couldn't do this ({}). It may be a different version from this MCP server: quit the app and open it again, then retry.",
                               e["message"].as_str().unwrap_or("error"));
            out(&tool_error(id.clone(), &text).to_string());
        } else {
            out(&line);
        }
    }
    let mut st = state.lock().unwrap();
    if st.link.as_ref().is_some_and(|l| Arc::ptr_eq(l, &link)) { st.link = None; }
    let waiting: Vec<String> = st.pending.drain().collect();
    let cancelled = std::mem::take(&mut st.cancelled);
    drop(st);
    for key in waiting.into_iter().filter(|k| !cancelled.contains(k)) {
        let id: Value = serde_json::from_str(&key).unwrap_or(Value::Null);
        out(&tool_error(id, "The SundayLoops app closed before answering, so this may or may not have been done. Use get_project to see the project as it is now.").to_string());
    }
}

fn result(id: Value, result: Value) -> Value { json!({"jsonrpc": "2.0", "id": id, "result": result}) }

fn error(id: Value, code: i64, message: &str) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
}

/// A tool's error result, which the assistant reads and can act on.
fn tool_error(id: Value, text: &str) -> Value {
    result(id, json!({"content": [{"type": "text", "text": text}], "isError": true}))
}

/// `a/b/../c` as `a/c`, without touching the disk (the file may not exist yet).
fn lexical(p: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for c in p.components() {
        match c {
            Component::ParentDir => { out.pop(); }
            Component::CurDir => {}
            c => out.push(c),
        }
    }
    out
}

/// Opens the app: the bundle this relay is in (Mac), or this executable without
/// `--mcp`, detached from Claude's process.
fn launch_app() -> Result<(), String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    #[cfg(target_os = "macos")]
    if let Some(bundle) = exe.ancestors().find(|a| a.extension().is_some_and(|e| e == "app")) {
        return std::process::Command::new("/usr/bin/open").arg(bundle)
            .stdin(std::process::Stdio::null()).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null())
            .status().map_err(|e| e.to_string())
            .and_then(|s| if s.success() { Ok(()) } else { Err(format!("open exited with {s}")) });
    }
    let mut cmd = std::process::Command::new(exe);
    cmd.stdin(std::process::Stdio::null()).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const DETACHED_PROCESS: u32 = 0x0000_0008;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
        cmd.creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP);
    }
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        cmd.process_group(0); // not stopped with Claude's process group
    }
    cmd.spawn().map(|_| ()).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::socket::Listener;
    use std::sync::mpsc;

    fn relay(socket: PathBuf, launch: Box<dyn Fn() -> Result<(), String> + Send + Sync>) -> (Relay, mpsc::Receiver<Value>) {
        let (tx, rx) = mpsc::channel();
        let tx = Mutex::new(tx);
        let out: Out = Arc::new(move |l: &str| { tx.lock().unwrap().send(serde_json::from_str(l).unwrap()).unwrap(); });
        let mut r = Relay::new(out, socket, launch);
        r.cwd = PathBuf::from(if cfg!(windows) { r"C:\work\carols" } else { "/work/carols" });
        r.home = Some(PathBuf::from(if cfg!(windows) { r"C:\Users\me" } else { "/Users/me" }));
        (r, rx)
    }

    fn sock(name: &str) -> PathBuf { std::env::temp_dir().join(format!("sl-r{name}-{}.sock", std::process::id())) }

    fn next(rx: &mpsc::Receiver<Value>) -> Value { rx.recv_timeout(Duration::from_secs(5)).expect("a message") }

    fn call(id: i64, tool: &str, args: Value) -> String {
        json!({"jsonrpc": "2.0", "id": id, "method": "tools/call", "params": {"name": tool, "arguments": args}}).to_string()
    }

    /// A stand-in app: answers each call with its arguments, after sending progress.
    fn fake_app(path: &Path) -> std::thread::JoinHandle<()> {
        let listener = Listener::bind(path).unwrap();
        std::thread::spawn(move || {
            let s = Arc::new(listener.accept().unwrap());
            for line in s.lines() {
                let m: Value = serde_json::from_str(&line).unwrap();
                if m["method"] == "notifications/cancelled" { continue; }
                if m["params"]["name"] == "remove_layer" { break; } // stands for the app quitting
                if m["params"]["name"] == "export" {
                    s.write_line(&json!({"jsonrpc": "2.0", "method": "notifications/progress", "params": {"progress": 0.5}}).to_string()).unwrap();
                }
                let text = m["params"]["arguments"].to_string();
                s.write_line(&result(m["id"].clone(), json!({"content": [{"type": "text", "text": text}], "isError": false})).to_string()).unwrap();
            }
            drop(listener);
        })
    }

    #[test]
    fn answers_the_protocol_without_the_app() {
        let (r, rx) = relay(sock("proto"), Box::new(|| panic!("no launch for initialize or tools/list")));
        r.handle(r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#);
        let init = next(&rx);
        assert_eq!(init["result"]["protocolVersion"], "2025-06-18");
        assert!(init["result"]["instructions"].as_str().unwrap().contains("SundayLoops"));
        r.handle(r#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#);
        assert_eq!(next(&rx)["result"]["protocolVersion"], PROTOCOL_VERSIONS[0]);
        r.handle(r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#);
        r.handle(r#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#);
        let tools = next(&rx);
        assert!(tools["result"]["tools"].as_array().unwrap().iter().any(|t| t["name"] == "render_still"));
        r.handle(&call(4, "no_such_tool", json!({})));
        assert_eq!(next(&rx)["error"]["code"], -32602);
        r.handle("not json");
        assert_eq!(next(&rx)["error"]["code"], -32700);
        r.handle(r#"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#);
        assert_eq!(next(&rx)["error"]["code"], -32601);
        assert!(rx.try_recv().is_err(), "the notification got no reply");
    }

    #[test]
    fn calls_go_to_the_app_with_paths_made_absolute() {
        let path = sock("call");
        let app = fake_app(&path);
        let (r, rx) = relay(path, Box::new(|| panic!("the app is already running")));
        r.handle(&call(1, "open_project", json!({"path": "Advent.sundayloop"})));
        let reply = next(&rx);
        let args: Value = serde_json::from_str(reply["result"]["content"][0]["text"].as_str().unwrap()).unwrap();
        assert_eq!(PathBuf::from(args["path"].as_str().unwrap()), r.cwd.join("Advent.sundayloop"));
        r.handle(&call(2, "import_image", json!({"path": "~/Pictures/../Desktop/star.png"})));
        let args: Value = serde_json::from_str(next(&rx)["result"]["content"][0]["text"].as_str().unwrap()).unwrap();
        assert_eq!(PathBuf::from(args["path"].as_str().unwrap()), r.home.clone().unwrap().join("Desktop").join("star.png"));
        r.handle(&call(3, "export", json!({})));
        assert_eq!(next(&rx)["method"], "notifications/progress", "progress is relayed as it comes");
        assert_eq!(next(&rx)["id"], 3);
        r.handle(&call(4, "remove_layer", json!({})));
        app.join().unwrap();
    }

    #[test]
    fn a_closed_app_is_launched_and_waited_for() {
        let path = sock("launch");
        let started = Arc::new(Mutex::new(None));
        let (p, s) = (path.clone(), started.clone());
        let (r, rx) = relay(path, Box::new(move || {
            // Starts listening a little later, as an app does.
            let p = p.clone();
            *s.lock().unwrap() = Some(std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(500));
                fake_app(&p).join().unwrap();
            }));
            Ok(())
        }));
        r.handle(&call(1, "get_project", json!({})));
        assert_eq!(next(&rx)["id"], 1);
        r.handle(&call(2, "remove_layer", json!({})));
        let app = started.lock().unwrap().take().unwrap();
        app.join().unwrap();
        // The app quit with a call waiting: it's answered with an error, and the next call launches it again.
        assert!(next(&rx)["result"]["content"][0]["text"].as_str().unwrap().contains("closed before answering"));
    }

    #[test]
    fn an_app_that_cant_start_is_a_readable_error() {
        let (r, rx) = relay(sock("nolaunch"), Box::new(|| Err("not installed".into())));
        r.handle(&call(1, "get_project", json!({})));
        let reply = next(&rx);
        assert_eq!(reply["result"]["isError"], true);
        assert!(reply["result"]["content"][0]["text"].as_str().unwrap().contains("couldn't be opened: not installed"));
    }

    /// A stand-in app that answers the relay's tools/list with `tools` (or an error, as an older app
    /// does, for null), then answers each call with its tool's name, until `calls` have come.
    fn app_with_tools(path: &Path, tools: Value, calls: usize) -> std::thread::JoinHandle<()> {
        let listener = Listener::bind(path).unwrap();
        std::thread::spawn(move || {
            let s = Arc::new(listener.accept().unwrap());
            for (i, line) in s.lines().enumerate() {
                let m: Value = serde_json::from_str(&line).unwrap();
                let reply = if m["method"] == "tools/list" {
                    if tools.is_null() { error(m["id"].clone(), -32601, "Method not found: tools/list") } else { result(m["id"].clone(), json!({"tools": tools})) }
                } else {
                    result(m["id"].clone(), json!({"content": [{"type": "text", "text": m["params"]["name"]}], "isError": false}))
                };
                s.write_line(&reply.to_string()).unwrap();
                if i == calls { break; }
            }
        })
    }

    fn built_in() -> Value { serde_json::from_str::<Value>(TOOLS).unwrap()["tools"].clone() }

    #[test]
    fn a_newer_apps_tools_replace_the_relays() {
        let path = sock("newer");
        let mut tools = built_in();
        tools.as_array_mut().unwrap().push(json!({"name": "make_tea", "description": "Added after this relay was built", "inputSchema": {"type": "object"}}));
        let app = app_with_tools(&path, tools.clone(), 2);
        let (r, rx) = relay(path, Box::new(|| Err("running".into())));
        r.handle(r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#);
        assert_eq!(next(&rx)["result"]["capabilities"]["tools"]["listChanged"], true);
        r.handle(&call(2, "make_tea", json!({})));
        assert_eq!(next(&rx)["error"]["code"], -32602, "not offered until the relay has the app's list");
        r.handle(&call(3, "get_project", json!({})));
        // The app's list comes in as the relay connects: Claude is told, before the call's reply.
        assert_eq!(next(&rx)["method"], "notifications/tools/list_changed");
        assert_eq!(next(&rx)["id"], 3);
        r.handle(r#"{"jsonrpc":"2.0","id":4,"method":"tools/list"}"#);
        assert_eq!(next(&rx)["result"]["tools"], tools);
        r.handle(&call(5, "make_tea", json!({})));
        assert_eq!(next(&rx)["result"]["content"][0]["text"], "make_tea");
        app.join().unwrap();
    }

    #[test]
    fn the_same_or_an_older_apps_tools_change_nothing() {
        for (name, tools) in [("same", built_in()), ("older", Value::Null)] {
            let path = sock(name);
            let app = app_with_tools(&path, tools, 1);
            let (r, rx) = relay(path, Box::new(|| Err("running".into())));
            r.handle(&call(1, "get_project", json!({})));
            assert_eq!(next(&rx)["id"], 1, "{name}: no notification, and the relay's own request isn't relayed");
            app.join().unwrap();
            r.handle(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#);
            assert_eq!(next(&rx)["result"]["tools"], built_in(), "{name}");
            assert!(rx.try_recv().is_err(), "{name}: nothing more");
        }
    }

    #[test]
    fn a_cancelled_call_gets_no_reply() {
        let path = sock("cancel");
        let listener = Listener::bind(&path).unwrap();
        let app = std::thread::spawn(move || {
            let s = Arc::new(listener.accept().unwrap());
            let mut lines = s.lines();
            let ask: Value = serde_json::from_str(&lines.next().unwrap()).unwrap();
            assert_eq!(ask["method"], "tools/list", "on connecting, the relay asks for the app's tools");
            let call: Value = serde_json::from_str(&lines.next().unwrap()).unwrap();
            let cancel: Value = serde_json::from_str(&lines.next().unwrap()).unwrap();
            assert_eq!(cancel["method"], "notifications/cancelled", "the app hears of it, to stop the work");
            // Over the socket the app still answers, so nothing waits forever.
            s.write_line(&result(call["id"].clone(), json!({"content": [], "isError": false})).to_string()).unwrap();
            let next: Value = serde_json::from_str(&lines.next().unwrap()).unwrap();
            s.write_line(&result(next["id"].clone(), json!({"content": [], "isError": false})).to_string()).unwrap();
        });
        let (r, rx) = relay(path, Box::new(|| Err("running".into())));
        r.handle(&call(7, "export", json!({})));
        r.handle(r#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#);
        r.handle(&call(8, "get_project", json!({})));
        assert_eq!(next(&rx)["id"], 8, "the cancelled call's reply was dropped");
        app.join().unwrap();
    }
}
