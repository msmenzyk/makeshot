import AppKit

// `SuperShot --mcp` runs the stdio MCP server for agents instead of the menu bar app.
if CommandLine.arguments.contains("--mcp") {
    MCPServer.run()
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
