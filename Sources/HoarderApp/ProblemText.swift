import SwiftUI

/// A problem line in red. A fix that ends "run: <command>" puts the command on its own line in mono,
/// so it never wraps mid-command and copies cleanly ("Host key not trusted; to accept it, run:", then
/// `ssh homeserver`).
struct ProblemText: View {
    private let prose: String
    private let command: String?

    init(_ message: String) {
        if let range = message.range(of: "run: ", options: .backwards) {
            prose = String(message[..<range.lowerBound]) + "run:"
            command = String(message[range.upperBound...])
        } else {
            prose = message
            command = nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(prose)
            if let command { Text(command).font(.system(size: 12, design: .monospaced)) }
        }
        .foregroundStyle(Theme.red)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
}
