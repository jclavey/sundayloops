import Foundation
import LoopAssistant
import LoopCore

// MCP server for AI assistant control. Claude Code starts it and talks to it
// over stdin and stdout:
//
//   claude mcp add sundayloops -- /Applications/SundayLoops.app/Contents/MacOS/sundayloops-mcp
//
// Each tool call goes to the running app if it's listening on its socket
// (changes show in the preview and undo there), and otherwise works on
// project files here.
//
// stdout carries only protocol messages; anything else goes to stderr.

let tools = AssistantTools()
if CommandLine.arguments.count > 1 {
    // A project to start with when the app isn't running: sundayloops-mcp <project.sundayloop>
    let url = URL(fileURLWithPath: (CommandLine.arguments[1] as NSString).expandingTildeInPath)
    tools.session = FileSession(url: url)
}
let router = AssistantRouter(tools: tools, name: "sundayloops", version: AppInfo.version,
                             send: MCPServer.stdoutWriter())
MCPServer.runStdio(noteCancellation: router.noteCancellation, handle: router.handle)
