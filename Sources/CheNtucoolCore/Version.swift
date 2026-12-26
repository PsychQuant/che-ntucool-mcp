/// The version both executables report: `che-ntucool --version`,
/// `CheNtucoolMCP --version`, and `serverInfo.version` of the MCP server.
///
/// This is the only place it is written in the source. `scripts/release.sh`
/// runs the built binaries and stops when they report another version than the
/// one being released.
public enum CheNtucoolVersion {
    public static let current = "0.5.0"
}
