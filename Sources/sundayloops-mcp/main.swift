import Foundation
import LoopAssistant
import LoopCore

// MCP server for AI assistant control. Claude Code starts it and talks to it
// over stdin and stdout:
//
//   claude mcp add sundayloops -- /Applications/SundayLoops.app/Contents/MacOS/sundayloops-mcp
//
// For now it edits project files directly (the app should be closed, or not
// have the same project open). Talking to the running app comes next.
//
// stdout carries only protocol messages; anything else goes to stderr.

setvbuf(stdout, nil, _IOFBF, 1 << 16)
let tools = AssistantTools()
if CommandLine.arguments.count > 1 {
    // A project to start with: sundayloops-mcp <project.mbg>
    let url = URL(fileURLWithPath: (CommandLine.arguments[1] as NSString).expandingTildeInPath)
    tools.session = FileSession(url: url)
}
let server = MCPServer(provider: tools, name: "sundayloops", version: AppInfo.version, send: MCPServer.stdoutWriter())
server.runStdio()
