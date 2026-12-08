// Prevents additional console window on Windows in release, DO NOT REMOVE!!
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
  // `SundayLoops --mcp`: the MCP server Claude runs, relaying to the app (relay.rs).
  if std::env::args().nth(1).as_deref() == Some("--mcp") {
    std::process::exit(sundayloops_lib::run_mcp_relay());
  }
  sundayloops_lib::run();
}
