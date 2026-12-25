# Privacy Policy

## Data Collection

This MCP server:
- Runs entirely locally on your Mac
- Does not collect or transmit any personal data to the developer or any third party
- Connects only to the NTU COOL (Canvas LMS) API endpoint you configure — no other network destination
- Does not connect to any other external server
- Without a working token, sends its requests to NTU COOL through a Safari tab
  where you are logged in (see "Safari session")

## Credential Storage

A Canvas Personal Access Token is optional. If you use one, it is stored
exclusively in the macOS login keychain (service `ntu-cool-canvas`). It is never
read from an environment variable, written to a config file, or logged.

## Safari session

When the keychain has no token, or NTU COOL rejects it, the server uses Safari:

- It asks Safari for the addresses of all open tabs, to find the ones on
  `cool.ntu.edu.tw`. The addresses of other tabs are not kept, logged or sent.
- It runs JavaScript in one of those tabs, so requests go out with your NTU COOL
  login. On a write it also reads the page's `_csrf_token` cookie, which goes
  back to NTU COOL with the request.
- It writes the name and Canvas id of the logged-in user to its error output,
  which your client may keep in a log file.

macOS asks for your permission first (Automation), and Safari has to allow
JavaScript from Apple Events. Without both, the server cannot use Safari.

## Data Storage

No course, assignment, submission, or roster data is cached or persisted by this
server beyond the lifetime of a single tool call — every query re-fetches live
data from NTU COOL.

## Scope

Reads (courses, assignments, announcements, submissions, files, roster) are
unguarded. Writes — posting grades and publishing announcements — require a
confirmation this server asks you for directly through your client's own
dialog, plus a single-use token bound to the exact payload you were shown. A
client that cannot show that dialog cannot write at all.

## Third-Party Services

This extension communicates only with the NTU COOL Canvas API
(`cool.ntu.edu.tw`), using the token you supply or your Safari login. It does
not use any other third-party service.

## Contact

For questions about this privacy policy, please open an issue at:
https://github.com/PsychQuant/che-ntucool-mcp/issues
