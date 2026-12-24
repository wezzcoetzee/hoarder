import Foundation

/// Linked git worktrees left behind by agents (t3, claude, codex, cursor) and by hand.
/// Repos are enumerated through `git worktree list`, because orphans (registration left, directory
/// gone) are invisible to the filesystem.
enum WorktreeScanner {
    struct Entry: Equatable {
        var path: String
        var branch: String?
        var locked = false
    }

    struct Worktree {
        let repo: String
        let gitDir: String
        let entry: Entry
        let present: Bool
        let dirty: Bool
        let merged: Bool
        let pushed: Bool
        /// The later of the branch tip's commit and the worktree's own HEAD changing (made, checked
        /// out, committed in). The tip alone would date a worktree made today from an old main as old.
        let lastActive: Date?
        /// Untracked paths, relative to the worktree, that `ignoredUntracked` says are not changes.
        var noise: [String] = []
    }

    static func scan(_ config: Config) async -> [Finding] {
        let dotGits = await Git.dotGits(under: config.existingRoots)
        let repos = Set(dotGits.compactMap(Git.commonDir(forDotGit:)))

        let worktrees = await withTaskGroup(of: [Worktree].self) { group in
            var pending = repos.makeIterator()
            func startNext() {
                guard let repo = pending.next() else { return }
                group.addTask { await inspect(gitDir: repo, ignoring: config.inUse.ignoredUntracked) }
            }
            for _ in 0..<min(Shell.parallelWalks, repos.count) { startNext() }
            var results: [Worktree] = []
            for await found in group {
                results += found
                startNext()
            }
            return results
        }
        // node_modules is sized once by NodeModulesScanner and folded back in by Hoarder.scan.
        let sizes = await Shell.sizes(of: worktrees.filter(\.present).map(\.entry.path), excluding: "node_modules")
        // `worktree prune` clears every orphan in a repo at once, so each repo's orphans share one row.
        let isOrphan = { (worktree: Worktree) in !worktree.present && !worktree.entry.locked }
        let orphans = Dictionary(grouping: worktrees.filter(isOrphan), by: \.gitDir).values.map(orphanFinding)
        return worktrees.filter { !isOrphan($0) }
            .map { finding(for: $0, bytes: sizes[$0.entry.path] ?? 0, config: config) } + orphans
    }

    /// Parses `git worktree list --porcelain`, dropping the first block: the main worktree. With `-z` the
    /// lines end in NUL, so a path containing a newline stays one path; git before 2.36 has no `-z` and
    /// ends them in newlines.
    static func parse(porcelain: String, separator: Character = "\0") -> [Entry] {
        var entries: [Entry] = []
        for block in porcelain.components(separatedBy: String(repeating: separator, count: 2)) {
            var entry: Entry?
            for line in block.split(separator: separator) {
                if line.hasPrefix("worktree ") {
                    entry = Entry(path: String(line.dropFirst("worktree ".count)))
                } else if line.hasPrefix("branch refs/heads/") {
                    entry?.branch = String(line.dropFirst("branch refs/heads/".count))
                } else if line == "locked" || line.hasPrefix("locked ") {
                    entry?.locked = true
                }
            }
            if let entry { entries.append(entry) }
        }
        return Array(entries.dropFirst())
    }

    /// `git status --porcelain -z`: whether anything counts as a change, and the untracked paths that
    /// `ignoring` matches. A rename or copy is followed by its old path, which is skipped.
    static func changes(porcelain: String, ignoring patterns: [String]) -> (dirty: Bool, noise: [String]) {
        var dirty = false
        var noise: [String] = []
        var entries = porcelain.split(separator: "\0").makeIterator()
        while let entry = entries.next() {
            guard entry.count > 3 else { continue }
            let status = entry.prefix(2), path = String(entry.dropFirst(3))
            if status.first == "R" || status.first == "C" { _ = entries.next() }
            if status == "??" && isIgnored(path, by: patterns) { noise.append(path) } else { dirty = true }
        }
        return (dirty, noise)
    }

    /// A pattern names a file or folder anywhere in the worktree (".DS_Store") or a path inside it
    /// (".vscode/settings.json"). git lists an untracked folder with a trailing slash.
    static func isIgnored(_ path: String, by patterns: [String]) -> Bool {
        let path = path.hasSuffix("/") ? String(path.dropLast()) : path
        return patterns.contains { pattern in
            let pattern = pattern.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !pattern.isEmpty else { return false }
            return path == pattern || path.hasSuffix("/" + pattern) || path.hasPrefix(pattern + "/")
                || path.contains("/" + pattern + "/")
        }
    }

    static func classify(
        _ worktree: Worktree, staleAfterDays: Int, rules: InUseRules = InUseRules(), now: Date = .now
    ) -> (Verdict, String) {
        let age = worktree.lastActive.map { days(since: $0, now: now) } ?? 0
        if !worktree.present && !worktree.entry.locked {
            return (.reclaimable, "orphan: directory gone, registration left")
        }
        if worktree.dirty { return (rules.uncommittedWorktrees.guarded, "uncommitted changes") }
        if worktree.entry.locked { return (rules.lockedWorktrees.guarded, "locked") }
        if age < staleAfterDays { return (.keep, "active, \(age)d old") }
        if worktree.merged { return (.reclaimable, "merged, \(age)d old") }
        let unpushed = worktree.pushed ? "" : ", never pushed"
        return (.review, "unmerged\(unpushed), \(age)d old")
    }

    /// One worktree read again, as its row; nil when git no longer lists it.
    static func recheck(path: String, bytes: Int64, config: Config) async -> Finding? {
        guard let gitDir = Git.commonDir(forDotGit: path + "/.git"),
            let worktree = await inspect(gitDir: gitDir, ignoring: config.inUse.ignoredUntracked, only: path).first
        else { return nil }
        return finding(for: worktree, bytes: bytes, config: config)
    }

    /// Every linked worktree of a repo, or only the one at `only`. `ignoring` is `ignoredUntracked`.
    private static func inspect(gitDir: String, ignoring: [String], only: String? = nil) async -> [Worktree] {
        let listing = await git(gitDir, "worktree", "list", "--porcelain", "-z")
        let parsed =
            if listing.ok {
                parse(porcelain: listing.stdout)
            } else {
                // Ubuntu 22.04's git (2.34) refuses -z.
                parse(porcelain: await git(gitDir, "worktree", "list", "--porcelain").stdout, separator: "\n")
            }
        let entries = parsed.filter { only == nil || $0.path == only }
        guard !entries.isEmpty else { return [] }

        let base = await defaultBranch(gitDir)
        let merged: Set<String> =
            if let base {
                Set(
                    await git(gitDir, "branch", "--format=%(refname:short)", "--merged=\(base)").stdout
                        .split(separator: "\n").map(String.init))
            } else { [] }
        let repo = ((gitDir as NSString).deletingLastPathComponent as NSString).lastPathComponent

        return await withTaskGroup(of: Worktree.self) { group in
            var pending = entries.makeIterator()
            func startNext() {
                guard let entry = pending.next() else { return }
                group.addTask {
                    let present = exists(entry.path)
                    let (dirty, noise) =
                        if present {
                            changes(porcelain: await gitIn(entry.path, "status", "--porcelain", "-z").stdout, ignoring: ignoring)
                        } else { (false, []) }
                    // A present worktree is asked about its own HEAD; via --git-dir, HEAD is the main checkout's.
                    let log =
                        if present {
                            await gitIn(entry.path, "log", "-1", "--format=%ct", "HEAD")
                        } else {
                            await git(gitDir, "log", "-1", "--format=%ct", "--end-of-options", entry.branch ?? "HEAD")
                        }
                    let tip = TimeInterval(log.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                        .map(Date.init(timeIntervalSince1970:))
                    // HEAD is rewritten when the worktree is made or switches branch, its log on every
                    // move (when reflogs are on, which bare repos turn off).
                    let ownGitDir = present ? Git.gitDir(forDotGit: entry.path + "/.git") : nil
                    let moved = ownGitDir.map { dir in ["HEAD", "logs/HEAD"].compactMap { modificationDate(dir + "/" + $0) } } ?? []
                    let pushed =
                        if let branch = entry.branch {
                            await git(gitDir, "show-ref", "-q", "--verify", "refs/remotes/origin/\(branch)").ok
                        } else { false }
                    return Worktree(
                        repo: repo, gitDir: gitDir, entry: entry, present: present, dirty: dirty,
                        merged: entry.branch.map(merged.contains) ?? false, pushed: pushed,
                        lastActive: ([tip].compactMap { $0 } + moved).max(), noise: noise)
                }
            }
            for _ in 0..<min(4, entries.count) { startNext() }
            var results: [Worktree] = []
            for await worktree in group {
                results.append(worktree)
                startNext()
            }
            return results
        }
    }

    private static func defaultBranch(_ gitDir: String) async -> String? {
        let head = await git(gitDir, "symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD")
        if head.ok { return head.stdout.trimmingCharacters(in: .whitespacesAndNewlines) }
        for candidate in ["origin/main", "origin/master", "main", "master"] {
            if await git(gitDir, "rev-parse", "-q", "--verify", candidate).ok { return candidate }
        }
        return nil
    }

    /// A background scan must not start fsmonitor helpers, watchman daemons, or gpg. Clean filters
    /// (git-lfs and the like) still run during `status`, exactly as they do in the user's shell prompt.
    private static let safeConfig = ["-c", "core.fsmonitor=false", "-c", "log.showSignature=false"]

    private static func git(_ gitDir: String, _ arguments: String...) async -> Shell.Output {
        await Shell.run("git", safeConfig + ["--git-dir=\(gitDir)"] + arguments)
    }

    private static func gitIn(_ worktree: String, _ arguments: String...) async -> Shell.Output {
        await Shell.run("git", safeConfig + ["-C", worktree] + arguments)
    }

    private static func finding(for worktree: Worktree, bytes: Int64, config: Config) -> Finding {
        let (verdict, detail) = classify(worktree, staleAfterDays: config.staleWorktreeDays, rules: config.inUse)
        let warning =
            !worktree.present
            ? nil
            : worktree.entry.locked
                ? "Ignores the lock and deletes any uncommitted changes; not undoable"
                : worktree.dirty ? "Deletes the uncommitted changes; not undoable" : nil
        return Finding(
            category: .worktree, title: "\(worktree.repo) · \(worktree.entry.branch ?? "detached")",
            detail: detail, paths: [worktree.entry.path], bytes: bytes, lastActivity: worktree.lastActive,
            verdict: verdict, cleanup: removeCommand(worktree), warning: warning)
    }

    /// Forces only past what the scan saw: a clean worktree gets no --force, so git refuses one that
    /// picked up changes since. A dirty one needs --force and a locked one -f -f; both carry a warning.
    /// Untracked files that do not count as changes would still make git refuse, so they are deleted
    /// first, by name, and anything else that appeared since still stops it.
    static func removeCommand(_ worktree: Worktree) -> String? {
        guard worktree.present else { return nil }
        let force = worktree.entry.locked ? " -f -f" : worktree.dirty ? " --force" : ""
        let remove = "git --git-dir=\(shellQuote(worktree.gitDir)) worktree remove\(force) \(shellQuote(worktree.entry.path))"
        guard force.isEmpty, !worktree.noise.isEmpty else { return remove }
        let noise = worktree.noise.map { shellQuote(worktree.entry.path + "/" + $0) }.joined(separator: " ")
        return "rm -rf \(noise) && \(remove)"
    }

    private static func orphanFinding(_ orphans: [Worktree]) -> Finding {
        let first = orphans[0]
        let count = orphans.count == 1 ? "1 orphan" : "\(orphans.count) orphans"
        return Finding(
            category: .worktree, title: "\(first.repo) · \(count)",
            detail: "folders gone, tidies git's list", paths: orphans.map(\.entry.path).sorted(),
            bytes: 0, lastActivity: orphans.compactMap(\.lastActive).max(), verdict: .reclaimable,
            cleanup: "git --git-dir=\(shellQuote(first.gitDir)) worktree prune")
    }
}
