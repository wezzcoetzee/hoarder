import Foundation

enum Shell {
    /// A menu bar app launched from Finder inherits a bare PATH, so the usual tool locations are added.
    private static let environment: [String: String] = {
        let extra = [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/local/go/bin", "~/go/bin", "~/.bun/bin",
            "~/Library/pnpm", "~/.local/bin", "~/.rd/bin", "~/.orbstack/bin",
            "/Applications/Docker.app/Contents/Resources/bin",
        ].map(expand)
        var environment = ProcessInfo.processInfo.environment
        let inherited = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = (inherited.split(separator: ":").map(String.init) + extra).joined(separator: ":")
        // Apps launched by launchd have no TERM. Tailscale's bundled CLI takes that to mean it was
        // opened from Finder and tries to start its GUI instead of answering, so `tailscale status`
        // fails from the app but not a terminal.
        environment["TERM"] = environment["TERM"] ?? "dumb"
        return environment
    }()

    /// Holds a running `Process` across threads so task cancellation can terminate it safely.
    private final class ProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        func attach(_ process: Process) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if cancelled { return false }
            self.process = process
            return true
        }

        func clear() {
            lock.lock()
            process = nil
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let running = process
            lock.unlock()
            if let running, running.isRunning { running.terminate() }
        }
    }

    struct Output {
        let status: Int32
        let stdout: String
        /// Empty when `includeErrors` sent it into `stdout`.
        var stderr = ""
        var ok: Bool { status == 0 }
    }

    /// Reads `handle` until EOF. When `limit` is set, keeps only the last `limit` bytes in memory so a
    /// verbose cleanup cannot grow the app's RAM without bound.
    private static func readAll(from handle: FileHandle, limit: Int?) -> Data {
        defer { try? handle.close() }
        guard let limit else { return handle.readDataToEndOfFile() }
        var buffer = Data()
        while true {
            let chunk = (try? handle.read(upToCount: 16_384)) ?? Data()
            if chunk.isEmpty { break }
            buffer.append(chunk)
            if buffer.count > limit * 2 {
                buffer = Data(buffer.suffix(limit))
            }
        }
        return buffer.count > limit ? Data(buffer.suffix(limit)) : buffer
    }

    /// `includeErrors` sends stderr into `stdout`, for commands whose failure message is shown to the user.
    /// `input` is fed to the command's stdin. `maxOutputBytes` caps buffered output to its tail when set.
    /// A command still running after `timeout` is terminated, so a wedged daemon or an unreachable host
    /// cannot stall a scan forever.
    static func run(
        _ tool: String, _ arguments: [String], includeErrors: Bool = false, input: URL? = nil,
        timeout: TimeInterval = 300, maxOutputBytes: Int? = nil
    ) async -> Output {
        let box = ProcessBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // A thread of its own rather than a GCD worker: each command blocks while it reads, and a scan
                // runs several at once. Blocked workers exhausted GCD's pool, so the stderr reads below never got
                // a thread and the scan hung.
                Thread {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    process.arguments = [tool] + arguments
                    process.environment = environment
                    // Apps launched by launchd also start in "/", which is read-only on macOS. Some tools write
                    // temp files to their working directory (pnpm's store link check), so run from home instead.
                    process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                    let pipe = Pipe(), errors = Pipe()
                    process.standardOutput = pipe
                    process.standardError = includeErrors ? pipe : errors
                    let inputHandle = input.flatMap { try? FileHandle(forReadingFrom: $0) }
                    process.standardInput = inputHandle ?? FileHandle.nullDevice
                    defer {
                        box.clear()
                        try? inputHandle?.close()
                        if includeErrors { try? errors.fileHandleForReading.close() }
                    }
                    guard box.attach(process) else {
                        try? pipe.fileHandleForReading.close()
                        try? errors.fileHandleForReading.close()
                        continuation.resume(returning: Output(status: -1, stdout: ""))
                        return
                    }
                    do {
                        try process.run()
                    } catch {
                        try? pipe.fileHandleForReading.close()
                        try? errors.fileHandleForReading.close()
                        continuation.resume(returning: Output(status: -1, stdout: ""))
                        return
                    }
                    // Cancel the timeout timer as soon as the process exits so finished Process objects
                    // are not retained for minutes in GCD's timer queue.
                    let timeoutWork = DispatchWorkItem { [weak process] in
                        if let process, process.isRunning { process.terminate() }
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
                    defer { timeoutWork.cancel() }

                    // Drain both pipes before waiting, or a full pipe buffer deadlocks the child.
                    nonisolated(unsafe) var errorData = Data()
                    let drained = DispatchGroup()
                    if !includeErrors {
                        drained.enter()
                        Thread {
                            errorData = readAll(from: errors.fileHandleForReading, limit: maxOutputBytes)
                            drained.leave()
                        }.start()
                    }
                    let data = readAll(from: pipe.fileHandleForReading, limit: maxOutputBytes)
                    drained.wait()
                    process.waitUntilExit()
                    continuation.resume(
                        returning: Output(
                            status: process.terminationStatus,
                            stdout: String(decoding: data, as: UTF8.self),
                            stderr: String(decoding: errorData, as: UTF8.self)))
                }.start()
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Walking a tree is bound by per-file syscalls, so trees are walked in parallel, a few at a time.
    static let parallelWalks = 8

    /// Allocated size of each path. `excluding` skips entries with that name at any depth (BSD du -I,
    /// GNU du --exclude). du exits non-zero when any file is unreadable but still prints the total, so the
    /// status is ignored. Multiple paths are batched per `du` process to reduce subprocess overhead.
    static func sizes(of paths: [String], excluding: String? = nil) async -> [String: Int64] {
        guard !paths.isEmpty else { return [:] }
        #if os(Linux)
            let arguments = ["-sk"] + (excluding.map { ["--exclude=\($0)"] } ?? [])
        #else
            let arguments = ["-sk"] + (excluding.map { ["-I", $0] } ?? [])
        #endif
        // Paths containing newlines cannot be parsed line-by-line in a batch, so they run one at a time.
        let (multiline, simple) = paths.reduce(into: ([String](), [String]())) { result, path in
            if path.contains("\n") { result.0.append(path) } else { result.1.append(path) }
        }
        let chunkSize = max(1, min(16, (simple.count + parallelWalks - 1) / parallelWalks))
        var batches: [[String]] = stride(from: 0, to: simple.count, by: chunkSize).map {
            Array(simple[$0..<min($0 + chunkSize, simple.count)])
        }
        batches.append(contentsOf: multiline.map { [$0] })

        return await withTaskGroup(of: [(String, Int64)].self) { group in
            var pending = batches.makeIterator()
            func startNext() {
                guard let batch = pending.next() else { return }
                group.addTask {
                    if batch.count == 1, let path = batch.first {
                        let output = await run("du", arguments + ["--", path])
                        guard let bytes = output.stdout.split(separator: "\t").first.flatMap({ Int64($0) }).map({ $0 * 1024 })
                        else { return [] }
                        return [(path, bytes)]
                    }
                    let output = await run("du", arguments + ["--"] + batch)
                    return output.stdout.split(separator: "\n").compactMap { line in
                        let parts = line.split(separator: "\t", maxSplits: 1)
                        guard parts.count == 2, let kb = Int64(parts[0]) else { return nil }
                        return (String(parts[1]), kb * 1024)
                    }
                }
            }
            for _ in 0..<min(parallelWalks, batches.count) { startNext() }
            var sizes: [String: Int64] = [:]
            for await batchSizes in group {
                for (path, bytes) in batchSizes { sizes[path] = bytes }
                startNext()
            }
            return sizes
        }
    }
}

func expand(_ path: String) -> String {
    (path as NSString).expandingTildeInPath
}

func exists(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: path)
}
