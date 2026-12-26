import Foundation
import CheMCPKit
import CheNtucoolCore

// Entry point. `--version` is answered before the server exists, so it touches
// neither the keychain nor Safari.
if let reply = LaunchOptions.reply(to: CommandLine.arguments) {
    print(reply)
    exit(0)
}
let server = await NtucoolMCPServer()
await server.run()
