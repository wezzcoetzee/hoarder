import Foundation

/// A device scanned over SSH. The `hoarder` CLI runs there, so the scanners see that machine's files and
/// tools. The CLI is installed into `~/.local/share/hoarder/<build>/` on first use and again whenever
/// this app's build changes; nothing else on the device is touched until the user runs a cleanup.
public actor Remote {
    public struct Build: Sendable {
        /// The release tag (without its v) that Linux binaries are downloaded from.
        public let version: String
        /// A folder of bundled `hoarder-<os>-<arch>` binaries, used before any download.
        public let binaries: URL?

        public init(version: String, binaries: URL?) {
            self.version = version
            self.binaries = binaries
        }
    }

    /// `uname -sm` of the device, lowercased: "linux", "x86_64".
    public struct Platform: Sendable, Equatable, Hashable {
        public let os: String
        public let arch: String

        public init(os: String, arch: String) {
            self.os = os
            self.arch = arch
        }

        /// "Linux x86_64", "macOS arm64".
        public var label: String {
            let name =
                switch os {
                case "darwin": "macOS"
                case "linux": "Linux"
                default: os
                }
            return "\(name) \(arch)"
        }
    }

    public struct Failure: Error, Sendable, Equatable {
        public let message: String
    }

    public nonisolated let host: String
    private let build: Build
    private var platform: Platform?
    private var installed: Set<String> = []
    /// Cached install folder id and bundled binary per platform so `shasum` runs once, not every minute.
    private var binaryCache: [Platform: (id: String, bundled: URL?)] = [:]
    /// Installs under way, by build id. A scan and a free-space check reach a new build together, and
    /// both writing the same binary at once would break each other's copy.
    private var installing: [String: Task<Failure?, Never>] = [:]

    private static let releases = "https://github.com/wezzcoetzee/hoarder/releases/download"
    /// Reuse one SSH connection per host across per-minute free-space checks, scans and cleanups.
    private static let controlPath: String = {
        let temp = FileManager.default.temporaryDirectory.path
        // Unix domain sockets are capped at 104 bytes on macOS; `%C` expands to a 40-char hash.
        if temp.utf8.count < 58 { return (temp as NSString).appendingPathComponent("h-%C") }
        return "/tmp/hoarder-\(ProcessInfo.processInfo.userName)-%C"
    }()
    /// Never prompt: a background scan has no one to answer a password or host key question.
    private static let sshOptions = [
        "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15",
        "-o", "ControlMaster=auto", "-o", "ControlPath=\(controlPath)", "-o", "ControlPersist=120",
    ]

    public init(host: String, build: Build) {
        self.host = host
        self.build = build
    }

    public func scan(roots: [String]?) async throws(Failure) -> Report {
        let rootArguments = (roots ?? []).flatMap { ["--root", shellQuote($0)] }
        let output = try await hoarder(["--json"] + rootArguments, timeout: 900)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(Report.self, from: Data(output.utf8))
        } catch {
            throw Failure(message: "\(host) sent a report this version cannot read")
        }
    }

    public func diskSpace() async throws(Failure) -> DiskSpace {
        let output = try await hoarder(["--free"], timeout: 30, loginShell: false)
        guard let disk = try? JSONDecoder().decode(DiskSpace.self, from: Data(output.utf8)) else {
            throw Failure(message: "\(host) did not report its free space")
        }
        return disk
    }

    /// Runs a finding's cleanup command on the device, in its login shell, as `Hoarder.clean` does here.
    /// Runs a cleanup. `connectionLost` is ssh's own failure (exit 255): the command may never have run.
    public func clean(_ command: String) async -> (ok: Bool, output: String, connectionLost: Bool) {
        let output = await ssh(command, includeErrors: true, timeout: 1800, maxOutputBytes: 64 * 1024)
        return (output.ok, output.stdout.trimmingCharacters(in: .whitespacesAndNewlines), output.status == 255)
    }

    public func detectPlatform() async throws(Failure) -> Platform {
        if let platform { return platform }
        let output = await ssh("uname -sm", timeout: 30, loginShell: false)
        let parts = output.stdout.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard output.ok, parts.count == 2 else { throw failure(output) }
        let detected = Platform(os: parts[0], arch: parts[1])
        platform = detected
        return detected
    }

    /// Where `ssh` really connects, when a Host entry in ~/.ssh/config points the name elsewhere.
    public nonisolated func resolvedHostName() async -> String? {
        let output = await Shell.run("ssh", ["-G", "--", host], timeout: 10)
        let name = output.stdout.split(separator: "\n").first { $0.hasPrefix("hostname ") }
            .map { String($0.dropFirst("hostname ".count)) }
        return name.flatMap { $0.caseInsensitiveCompare(host) == .orderedSame ? nil : $0 }
    }

    // MARK: Running hoarder there

    private func hoarder(_ arguments: [String], timeout: TimeInterval, loginShell: Bool = true) async throws(Failure) -> String {
        let platform = try await detectPlatform()
        let (id, bundled) = await self.binary(for: platform)
        let command = (["\"$HOME/.local/share/hoarder/\(id)/hoarder\""] + arguments).joined(separator: " ")
        var output = await ssh(command, timeout: timeout, loginShell: loginShell)
        // 127: the shell found no such file, so this build was never installed there. Asked again once
        // it is, which covers a call that got 127 while another call's install was finishing.
        if output.status == 127 {
            try await installOnce(id: id, bundled: bundled, platform: platform)
            output = await ssh(command, timeout: timeout, loginShell: loginShell)
        }
        guard output.ok else { throw failure(output) }
        return output.stdout
    }

    /// Joins an install already under way instead of starting a second one. A failed one is forgotten,
    /// so the next call tries again.
    private func installOnce(id: String, bundled: URL?, platform: Platform) async throws(Failure) {
        guard !installed.contains(id) else { return }
        let task =
            installing[id]
            ?? Task {
                do throws(Failure) {
                    try await install(id: id, bundled: bundled, platform: platform)
                    return nil
                } catch {
                    return error
                }
            }
        installing[id] = task
        let failure = await task.value
        installing[id] = nil
        if let failure { throw failure }
    }

    /// The install folder's name and the bundled binary, if any. A bundled binary's name carries its
    /// hash, so a rebuilt app reinstalls even when the version did not change.
    private func binary(for platform: Platform) async -> (id: String, bundled: URL?) {
        if let cached = binaryCache[platform] { return cached }
        let version = build.version.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        guard let bundled = build.binaries?.appendingPathComponent("hoarder-\(platform.os)-\(platform.arch)"),
            exists(bundled.path)
        else {
            let result: (String, URL?) = (version, nil)
            binaryCache[platform] = result
            return result
        }
        let hash = await Shell.run("shasum", ["-a", "256", bundled.path]).stdout.prefix(12)
        let result: (String, URL?) = ("\(version)-\(hash)", bundled)
        binaryCache[platform] = result
        return result
    }

    /// Writes the binary to a temporary name, checks it all arrived, and renames it, so a cut connection
    /// never leaves half a binary in place, then removes the folders of older builds.
    private func install(id: String, bundled: URL?, platform: Platform) async throws(Failure) {
        let root = "\"$HOME/.local/share/hoarder\""
        let folder = "\"$HOME/.local/share/hoarder/\(id)\""
        let part = "\(folder)/hoarder.part"
        let fetch: String
        if let bundled {
            guard let size = try? bundled.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                throw Failure(message: "Could not copy hoarder onto \(host)")
            }
            // A cut upload ends cat with the same EOF as a finished one, so the size is what tells them apart.
            fetch = "cat > \(part); test $(wc -c < \(part)) -eq \(size)"
        } else {
            // curl -f already fails on a short or refused download.
            fetch = "curl -fsSL \(shellQuote("\(Self.releases)/v\(build.version)/hoarder-\(platform.os)-\(platform.arch)")) -o \(part)"
        }
        let script = [
            "set -e", "mkdir -p \(folder)", fetch, "chmod +x \(part)", "mv \(part) \(folder)/hoarder",
            "for old in \(root)/*; do [ \"$old\" = \(folder) ] || rm -rf \"$old\"; done",
        ].joined(separator: "; ")
        let output = await ssh(script, includeErrors: bundled == nil, input: bundled, timeout: 300)
        guard output.ok else {
            if output.status == 255 { throw failure(output) }
            throw Failure(
                message: bundled == nil
                    ? "Could not download hoarder \(build.version) for \(platform.os) \(platform.arch) onto \(host)"
                    : "Could not copy hoarder onto \(host)")
        }
        installed.insert(id)
    }

    private func ssh(
        _ command: String, includeErrors: Bool = false, input: URL? = nil,
        timeout: TimeInterval, loginShell: Bool = true, maxOutputBytes: Int? = nil
    ) async -> Shell.Output {
        // A login shell when the command needs the device's own PATH (bun, go, docker in ~/.local/bin).
        let remoteCommand = loginShell ? "exec \"${SHELL:-sh}\" -lc \(shellQuote(command))" : command
        return await Shell.run(
            "ssh", Self.sshOptions + ["--", host, remoteCommand], includeErrors: includeErrors,
            input: input, timeout: timeout, maxOutputBytes: maxOutputBytes)
    }

    private func failure(_ output: Shell.Output) -> Failure {
        Failure(message: Self.describe(output, host: host))
    }

    /// ssh's last line of complaint, in words that say what to do. ssh exits 255 when the connection
    /// itself failed; anything else is the remote command's own status.
    static func describe(_ output: Shell.Output, host: String) -> String {
        let text = output.stderr.isEmpty ? output.stdout : output.stderr
        let line =
            text.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        // ssh's banner for a changed key comes before its last line, and the usual fix would refuse.
        if text.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
            return "\(host)'s host key changed; if you expect that, run: ssh-keygen -R \(host)"
        }
        let known: [(String, String)] = [
            ("Host key verification failed", "Host key not trusted; to accept it, run: ssh \(host)"),
            ("Permission denied", "SSH refused the login; to see why, run: ssh \(host)"),
            ("Could not resolve hostname", "No device named \(host) on the tailnet or in ~/.ssh/config; if the name is wrong, remove it and add the right one"),
            ("timed out", "Did not answer; check it is awake and on the tailnet"),
            ("No route to host", "Did not answer; check it is awake and on the tailnet"),
            ("Connection refused", "\(host) refused SSH; turn on its SSH server (Remote Login on a Mac)"),
        ]
        if let match = known.first(where: { line.contains($0.0) }) { return match.1 }
        if output.status == -1 { return "Could not run ssh" }
        return line.isEmpty ? "\(host): exited with status \(output.status)" : "\(host): \(line)"
    }
}
