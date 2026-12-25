import CheNtucoolCore

/// The MCP server takes no options except `--version`. MCP clients start it
/// without arguments; `--version` is for a person or a script asking which
/// build this is.
enum LaunchOptions {
    /// What to print before exiting, or nil to start the server.
    /// `arguments` is `CommandLine.arguments`, program name included.
    static func reply(to arguments: [String]) -> String? {
        arguments.dropFirst().contains("--version") ? CheNtucoolVersion.current : nil
    }
}
