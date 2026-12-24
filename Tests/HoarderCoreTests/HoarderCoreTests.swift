import Foundation
import Testing

@testable import HoarderCore

@Test func parsesWorktreePorcelainSkippingMain() {
    let blocks = [
        ["worktree /repo", "HEAD abc", "branch refs/heads/main"],
        ["worktree /wt/new\nline", "HEAD def", "branch refs/heads/feat/x"],
        ["worktree /wt/detached", "HEAD 123", "detached", "locked reason here"],
    ]
    let porcelain = blocks.map { $0.map { $0 + "\0" }.joined() + "\0" }.joined()
    #expect(
        WorktreeScanner.parse(porcelain: porcelain) == [
            .init(path: "/wt/new\nline", branch: "feat/x"),
            .init(path: "/wt/detached", branch: nil, locked: true),
        ])
    // git before 2.36 has no -z: the same listing, newline-separated.
    let lines = blocks.dropFirst().dropFirst().map { $0.joined(separator: "\n") + "\n" }.joined(separator: "\n")
    #expect(
        WorktreeScanner.parse(porcelain: blocks[0].joined(separator: "\n") + "\n\n" + lines, separator: "\n") == [
            .init(path: "/wt/detached", branch: nil, locked: true)
        ])
}

@Test(arguments: [
    // present, locked, dirty, merged, pushed, ageDays, expected
    (false, false, false, false, false, 1, Verdict.reclaimable),  // orphan, whatever its age
    (true, false, true, true, true, 90, .keep),  // dirty beats merged
    (true, true, false, true, true, 90, .keep),  // locked
    (true, false, false, true, true, 3, .keep),  // too recent to judge
    (true, false, false, true, true, 20, .reclaimable),  // clean and merged
    (true, false, false, false, false, 20, .review),  // clean, stale, unmerged
])
func classifiesWorktrees(
    present: Bool, locked: Bool, dirty: Bool, merged: Bool, pushed: Bool, age: Int,
    expected: Verdict
) {
    let now = Date.now
    let worktree = WorktreeScanner.Worktree(
        repo: "r", gitDir: "/r/.git", entry: .init(path: "/wt", branch: "b", locked: locked), present: present,
        dirty: dirty, merged: merged, pushed: pushed, lastActive: now.addingTimeInterval(-Double(age) * 86_400))
    #expect(WorktreeScanner.classify(worktree, staleAfterDays: 14, now: now).0 == expected)
}

@Test(arguments: [
    // present, locked, dirty, expected flags (nil: no command)
    (true, false, false, Optional("worktree remove '/wt'")),
    (true, false, true, "worktree remove --force '/wt'"),
    (true, true, false, "worktree remove -f -f '/wt'"),
    (true, true, true, "worktree remove -f -f '/wt'"),
    (false, true, false, nil),
])
func forcesWorktreeRemovalOnlyPastWhatTheScanSaw(present: Bool, locked: Bool, dirty: Bool, expected: String?) {
    let worktree = WorktreeScanner.Worktree(
        repo: "r", gitDir: "/r/.git", entry: .init(path: "/wt", branch: "b", locked: locked), present: present,
        dirty: dirty, merged: false, pushed: false, lastActive: nil)
    #expect(WorktreeScanner.removeCommand(worktree) == expected.map { "git --git-dir='/r/.git' " + $0 })
}

@Test func parsesDockerSizes() {
    #expect(DockerScanner.parseSize("14.18GB (44%)") == 14_180_000_000)
    #expect(DockerScanner.parseSize("20.48kB") == 20_480)
    #expect(DockerScanner.parseSize("0B") == 0)
    #expect(DockerScanner.parseSize("garbage") == nil)
}

private let containers = [
    DockerScanner.Container(name: "registry", image: "registry:2", mounts: "infrastructure_registry-data", state: "exited"),
    DockerScanner.Container(name: "api-db-1", image: "postgres:16", mounts: "postgres-data,/Users/dev/api", state: "running"),
]

@Test(arguments: [
    // volume, links, expected verdict and command
    ("infrastructure_registry-data", "1", Verdict.keep, Optional("docker rm -f registry && docker volume rm infrastructure_registry-data")),
    ("buildx_buildkit_ci-release0_state", "1", .keep, "docker buildx prune --builder ci-release -f"),
    ("buildx_buildkit_gone-checks0_state", "0", .review, "docker volume rm buildx_buildkit_gone-checks0_state"),
    ("postgres-data", "1", .keep, "docker rm -f api-db-1 && docker volume rm postgres-data"),
    ("old-data", "0", .review, "docker volume rm old-data"),
])
func judgesVolumesByOwner(name: String, links: String, verdict: Verdict, command: String?) {
    let volume = DockerScanner.Volume(name: name, size: "3GB", links: links)
    let row = DockerScanner.classify(volume, builderNodes: ["ci-release0": "ci-release"], containers: containers)
    #expect(row?.verdict == verdict)
    #expect(row?.cleanup == command)
}

@Test func namesTheContainerAVolumeGoesWith() {
    let volume = DockerScanner.Volume(name: "postgres-data", size: "3GB", links: "1")
    let row = DockerScanner.classify(volume, builderNodes: [:], containers: containers)
    #expect(row?.detail == "mounted by api-db-1, running")
    #expect(row?.warning == "Removes container api-db-1 and deletes the volume's data; not undoable")
}

@Test func neverOffersBuildKitVolumesWhenBuildersAreUnknown() {
    let volume = DockerScanner.Volume(name: "buildx_buildkit_gone0_state", size: "3GB", links: "0")
    let row = DockerScanner.classify(volume, builderNodes: nil, containers: [])
    #expect(row?.verdict == .keep && row?.cleanup == nil)
}

/// Clean safe runs every reclaimable row, so a rule guarding data set to reclaimable stops at review.
@Test func rulesThatGuardDataNeverBecomeSafe() {
    var rules = InUseRules()
    rules.uncommittedWorktrees = .reclaimable
    rules.mountedVolumes = .reclaimable
    rules.liveBuilderCache = .reclaimable
    let worktree = WorktreeScanner.Worktree(
        repo: "r", gitDir: "/r/.git", entry: .init(path: "/wt", branch: "b"), present: true, dirty: true,
        merged: true, pushed: true, lastActive: .distantPast)
    #expect(WorktreeScanner.classify(worktree, staleAfterDays: 14, rules: rules).0 == .review)
    let mounted = DockerScanner.classify(
        .init(name: "postgres-data", size: "3GB", links: "1"), builderNodes: [:], containers: containers, rules: rules)
    #expect(mounted?.verdict == .review)
    // A builder's cache loses nothing a build cannot remake, so it may be safe.
    let cache = DockerScanner.classify(
        .init(name: "buildx_buildkit_ci0_state", size: "3GB", links: "1"), builderNodes: ["ci0": "ci"], containers: [],
        rules: rules)
    #expect(cache?.verdict == .reclaimable)
}

/// Including review adds the review rows that lose nothing; a review row with a warning never joins.
@Test func cleanSafeTakesReviewRowsOnlyWhenTheyLoseNothing() {
    let builder = DockerScanner.classify(
        .init(name: "buildx_buildkit_gone0_state", size: "3GB", links: "0"), builderNodes: [:], containers: [])
    let database = DockerScanner.classify(.init(name: "pgdata", size: "3GB", links: "0"), builderNodes: [:], containers: [])
    #expect(builder?.verdict == .review && database?.verdict == .review && database?.warning != nil)
    #expect(builder?.inCleanSafe(includingReview: false) == false)
    #expect(builder?.inCleanSafe(includingReview: true) == true)
    #expect(database?.inCleanSafe(includingReview: true) == false)
}

@Test func untrackedNoiseIsNotAChangeAndGoesBeforeTheRemove() {
    let porcelain = ["?? .DS_Store", "?? .claude/", "?? docs/.DS_Store"].map { $0 + "\0" }.joined()
    let ignoring = [".DS_Store", ".claude/"]
    let (dirty, noise) = WorktreeScanner.changes(porcelain: porcelain, ignoring: ignoring)
    #expect(!dirty && noise == [".DS_Store", ".claude/", "docs/.DS_Store"])
    // A tracked change, a rename (followed by its old path) or other untracked file still counts.
    #expect(WorktreeScanner.changes(porcelain: " M .DS_Store\0", ignoring: ignoring).dirty)
    #expect(WorktreeScanner.changes(porcelain: "R  new.txt\0.DS_Store\0", ignoring: ignoring).dirty)
    #expect(WorktreeScanner.changes(porcelain: "?? notes.txt\0?? .DS_Store\0", ignoring: ignoring).dirty)

    let worktree = WorktreeScanner.Worktree(
        repo: "r", gitDir: "/r/.git", entry: .init(path: "/wt", branch: "b"), present: true, dirty: false,
        merged: true, pushed: true, lastActive: nil, noise: [".DS_Store", ".claude/"])
    #expect(
        WorktreeScanner.removeCommand(worktree)
            == "rm -rf '/wt/.DS_Store' '/wt/.claude/' && git --git-dir='/r/.git' worktree remove '/wt'")
}

@Test func findsTmpfsByTheMountInEffect() {
    let mounts = "/dev/sda1 / ext4 rw 0 0\n/dev/sda2 /tmp ext4 rw 0 0\ntmpfs /tmp tmpfs rw,nosuid 0 0\ntmpfs /run tmpfs rw 0 0\n"
    #expect(CacheScanner.isTmpfs("/tmp", mounts: mounts))
    #expect(!CacheScanner.isTmpfs("/", mounts: mounts))
    #expect(!CacheScanner.isTmpfs("/var/tmp", mounts: mounts))
}

private func finding(_ path: String, _ bytes: Int64) -> Finding {
    Finding(
        category: .worktree, title: path, detail: "", paths: [path], bytes: bytes, lastActivity: nil,
        verdict: .reclaimable, cleanup: nil)
}

@Test func totalsSkipPathsNestedInsideCountedOnes() {
    let report = Report(
        findings: [finding("/wt/a/node_modules", 40), finding("/wt/a", 100), finding("/wt/ab", 5)],
        notes: [], scannedAt: .now, duration: 0)
    #expect(report.total(.reclaimable) == 105)
}

@Test func cleaningDropsNestedRowsAndShrinksTheContainingOne() {
    let worktree = finding("/wt/a", 100), modules = finding("/wt/a/node_modules", 40), sibling = finding("/wt/ab", 5)
    let report = Report(findings: [worktree, modules, sibling], notes: [], scannedAt: .now, duration: 0)
    #expect(report.removing(worktree).findings.map(\.paths) == [["/wt/ab"]])
    let afterModules = report.removing(modules)
    #expect(afterModules.findings.map(\.bytes) == [60, 5])
}

@Test(arguments: [
    (
        "fatal: '/Users/dev/.worktrees/a' contains modified or untracked files, use --force to delete it",
        "it has uncommitted changes now"
    ),
    ("zsh:1: command not found: pnpm", "pnpm is not on the login shell's PATH; add its folder to PATH in your shell profile"),
    ("bash: pnpm: command not found", "pnpm is not on the login shell's PATH; add its folder to PATH in your shell profile"),
    ("rm: /home/dev/.cache/go-build/0a: Permission denied\n", "rm: ~/.cache/go-build/0a: Permission denied"),
    (
        "go: unlinkat /Users/dev/Library/Caches/go-build/00: directory not empty",
        "something wrote to it while cleaning; try again"
    ),
    ("", "exited with an error"),
])
func describesFailuresInPlainWords(output: String, expected: String) {
    #expect(describeFailure(output) == expected)
}

/// A new folder in the temporary one, by its real path: rows carry the paths git prints, which are real
/// paths, and macOS's temporary folder is behind /var.
private func temporaryFolder() throws -> String {
    let made = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    try FileManager.default.createDirectory(atPath: made, withIntermediateDirectories: true)
    return realpath(made, nil).map { pointer in
        defer { free(pointer) }
        return String(cString: pointer)
    } ?? made
}

/// `<base>/repo` with one commit on main, committed at `date` when given, and a worktree of a new
/// branch `feature` at `<base>/wt`.
private func repoWithWorktree(in base: String, committedAt date: String? = nil) async throws -> (repo: String, worktree: String) {
    let repo = base + "/repo", worktree = base + "/wt"
    try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
    let commit = ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "init"]
    for arguments in [
        ["init", "-q", "-b", "main"], commit, ["worktree", "add", "-q", worktree, "-b", "feature"],
    ] {
        let environment = arguments == commit ? date.map { ["GIT_COMMITTER_DATE=\($0)"] } ?? [] : []
        #expect(await Shell.run("env", environment + ["git", "-C", repo] + arguments, includeErrors: true).ok)
    }
    return (repo, worktree)
}

/// The refusal case end to end, against a real repo: a merged worktree that an agent touched after the
/// scan comes back kept, with the --force command, and one whose folder went is gone.
@Test func recheckingARefusedWorktreeJudgesItAgain() async throws {
    let base = try temporaryFolder()
    defer { try? FileManager.default.removeItem(atPath: base) }
    let (_, worktree) = try await repoWithWorktree(in: base)
    try "edit".write(toFile: worktree + "/notes.txt", atomically: true, encoding: .utf8)
    let scanned = Finding(
        category: .worktree, title: "repo · feature", detail: "merged, 20d old", paths: [worktree],
        bytes: 42, lastActivity: nil, verdict: .reclaimable, cleanup: "git worktree remove '\(worktree)'")

    guard case .judged(let fresh) = await Hoarder.recheck(scanned, config: Config()) else {
        Issue.record("expected the worktree to be judged again")
        return
    }
    #expect(fresh.verdict == .keep && fresh.detail == "uncommitted changes" && fresh.bytes == 42)
    #expect(fresh.cleanup?.contains("worktree remove --force") == true)
    #expect(fresh.id == scanned.id)

    try FileManager.default.removeItem(atPath: worktree)
    guard case .gone = await Hoarder.recheck(scanned, config: Config()) else {
        Issue.record("expected a removed folder to be gone")
        return
    }
}

/// A worktree an agent made just now from a main last committed to years ago counts as merged, but it
/// is active: dating it by the tip alone would put it in Clean safe while the agent sets it up.
@Test func datesAWorktreeByItsOwnHeadAsWellAsItsTip() async throws {
    let base = try temporaryFolder()
    defer { try? FileManager.default.removeItem(atPath: base) }
    let (_, worktree) = try await repoWithWorktree(in: base, committedAt: "2020-01-01T00:00:00Z")
    let scanned = Finding(
        category: .worktree, title: "repo · feature", detail: "", paths: [worktree], bytes: 0, lastActivity: nil,
        verdict: .reclaimable, cleanup: nil)
    guard case .judged(let fresh) = await Hoarder.recheck(scanned, config: Config()) else {
        Issue.record("expected the worktree to be judged")
        return
    }
    #expect(fresh.verdict == .keep && fresh.detail == "active, 0d old")
}

/// When the scan root is the repo itself, a workspace package's node_modules still belongs to the repo.
@Test func groupsNodeModulesByTheRepoEvenWhenItIsTheScanRoot() throws {
    let base = try temporaryFolder()
    defer { try? FileManager.default.removeItem(atPath: base) }
    let package = base + "/packages/a"
    for folder in [base + "/.git", package + "/node_modules"] {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }
    #expect(NodeModulesScanner.projectRoot(of: package + "/node_modules", stoppingAt: [base]) == base)
    try FileManager.default.removeItem(atPath: base + "/.git")
    #expect(NodeModulesScanner.projectRoot(of: package + "/node_modules", stoppingAt: [base]) == package)
}

@Test func alertsOncePerDipAndAgainAfterSnooze() {
    let gb: Int64 = 1_000_000_000
    let limit = 40 * gb
    let now = Date.now
    var state = AlertState()
    #expect(state.evaluate(free: 50 * gb, limit: limit, now: now) == false)
    #expect(state.evaluate(free: 30 * gb, limit: limit, now: now) == true)
    #expect(state.evaluate(free: 25 * gb, limit: limit, now: now) == false)  // still the same dip
    #expect(state.evaluate(free: 41 * gb, limit: limit, now: now) == false)  // inside the margin, stays fired
    #expect(state.evaluate(free: 39 * gb, limit: limit, now: now) == false)
    state.snooze(until: now.addingTimeInterval(60))
    #expect(state.evaluate(free: 25 * gb, limit: limit, now: now) == false)  // snoozed
    #expect(state.evaluate(free: 25 * gb, limit: limit, now: now.addingTimeInterval(61)) == true)  // snooze over
    state.snooze(until: now.addingTimeInterval(60))
    #expect(state.evaluate(free: 45 * gb, limit: limit, now: now) == false)  // recovered: re-arms, ends snooze
    #expect(state.evaluate(free: 30 * gb, limit: limit, now: now) == true)
}

@Test func unsnoozingWhileLowCountsAsTheAlertButNotWhileAbove() {
    let gb: Int64 = 1_000_000_000
    let limit = 40 * gb
    let now = Date.now
    var state = AlertState()
    state.snooze(until: now.addingTimeInterval(60))
    state.unsnooze(low: true)
    #expect(!state.isSnoozed(now: now))
    #expect(state.evaluate(free: 30 * gb, limit: limit, now: now) == false)  // seen in the popover
    state.snooze(until: now.addingTimeInterval(60))
    state.unsnooze(low: false)  // inside the margin, so the snooze never ended on its own
    #expect(state.evaluate(free: 30 * gb, limit: limit, now: now) == true)  // the next dip still alerts
}

@Test func namesMisspelledConfigKeys() {
    let file = Data(#"{"alertBelowGB": 30, "alertBelowGb": 20, "projectRoot": []}"#.utf8)
    #expect(Config.unknownKeys(in: file) == ["alertBelowGb", "projectRoot"])
    #expect(Config.unknownKeys(in: Data("not json".utf8)).isEmpty)
    #expect(Config.suggestion(for: "alertBelowGb") == "alertBelowGB")
    #expect(Config.suggestion(for: "projectRoot") == nil)
}

@Test(arguments: [
    (255, "wezz@box: Permission denied (publickey).\n", "SSH refused the login; to see why, run: ssh box"),
    (
        255, "@@@\nWARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!\n@@@\nHost key verification failed.\n",
        "box's host key changed; if you expect that, run: ssh-keygen -R box"
    ),
    (1, "warning: noise\nCould not read free space\n", "box: Could not read free space"),
    (2, "", "box: exited with status 2"),
])
func describesSSHFailuresInWordsThatSayWhatToDo(status: Int32, stderr: String, expected: String) {
    #expect(Remote.describe(Shell.Output(status: status, stdout: "", stderr: stderr), host: "box") == expected)
}

@Test func readsTailnetPeersByTheirMagicDNSName() {
    let json = Data(
        #"{"Self": {"DNSName": "me.tail.ts.net."}, "Peer": {"a": {"HostName": "Wes's Mac mini", "DNSName": "wesleys-mac-mini.tail.ts.net.", "OS": "macOS", "Online": true}, "b": {"HostName": "localhost", "DNSName": "phone.tail.ts.net.", "OS": "iOS", "Online": false}}}"#
            .utf8)
    #expect(
        Tailnet.parse(json) == [
            .init(name: "phone", os: "iOS", online: false),
            .init(name: "wesleys-mac-mini", os: "macOS", online: true),
        ])
}

@Test func savesOnlyChangedSettingsAndKeepsUnknownKeys() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("hoarder-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(#"{"alertBelowGb": 20, "scanEveryMinutes": 30}"#.utf8).write(to: url)
    var config = Config()
    config.alertBelowGB = 25
    config.devices = [Device(host: "homeserver", projectRoots: ["~/development"])]
    try config.save(to: url)
    let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
    // scanEveryMinutes went back to its default, so it leaves the file; the misspelling stays.
    #expect(saved.keys.sorted() == ["alertBelowGB", "alertBelowGb", "devices"])
    #expect(try JSONDecoder().decode(Config.self, from: Data(contentsOf: url)).devices == config.devices)
}

@Test func savesOnlyChangedInUseRulesAndDropsRemovedCaches() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("hoarder-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    var config = Config()
    config.inUse.lockedWorktrees = .review
    config.inUse.caches = ["Go modules": .keep, "npm cache": .reclaimable]
    try config.save(to: url)
    config.inUse.caches["npm cache"] = nil
    try config.save(to: url)
    let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
    let inUse = saved["inUse"] as? [String: Any] ?? [:]
    #expect(inUse.keys.sorted() == ["caches", "lockedWorktrees"])
    #expect(inUse["caches"] as? [String: String] == ["Go modules": "keep"])
    #expect(try JSONDecoder().decode(Config.self, from: Data(contentsOf: url)).inUse == config.inUse)
}

/// Sizes switch unit where the figure would otherwise grow a digit, so a column of sizes keeps its width.
@Test(arguments: [
    (Int64(0), "0 MB"),
    (Int64(400_000), "< 1 MB"),
    (Int64(999_600_000), "1.0 GB"),
    (Int64(999_940_000_000), "999.9 GB"),
    (Int64(999_960_000_000), "1.0 TB"),
    (Int64(2_108_200_000_000), "2.1 TB"),
])
func formatsSizesInOneColumnWidth(bytes: Int64, expected: String) {
    #expect(formatBytes(bytes) == expected)
}

@Test func batchesDuSizesAcrossDirectoriesAndRespectsExclude() async throws {
    let base = try temporaryFolder()
    defer { try? FileManager.default.removeItem(atPath: base) }
    let a = base + "/a", b = base + "/b", ignored = base + "/a/node_modules"
    for dir in [a, b, ignored] {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    let payload = Data(repeating: 65, count: 8192)
    try payload.write(to: URL(fileURLWithPath: a + "/file.bin"))
    try payload.write(to: URL(fileURLWithPath: b + "/file.bin"))
    try Data(repeating: 66, count: 65_536).write(to: URL(fileURLWithPath: ignored + "/big.bin"))

    let all = await Shell.sizes(of: [a, b])
    let excluded = await Shell.sizes(of: [a, b], excluding: "node_modules")
    #expect((all[a] ?? 0) > (excluded[a] ?? 0))
    #expect((excluded[a] ?? 0) > 0)
    #expect((excluded[b] ?? 0) > 0)
}

@Test func capsShellOutputToTailWhenLimitIsSet() async {
    let output = await Shell.run(
        "sh", ["-c", "i=0; while [ $i -lt 500 ]; do echo \"line-$i-0123456789abcdef\"; i=$((i+1)); done"],
        maxOutputBytes: 1024)
    #expect(output.ok)
    #expect(output.stdout.utf8.count <= 1024)
    #expect(output.stdout.contains("line-499-0123456789abcdef"))
}
