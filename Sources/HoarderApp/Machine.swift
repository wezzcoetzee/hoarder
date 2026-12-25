import AppKit
import HoarderCore
import Observation
import SwiftUI

/// One device's state: its latest scan, free space, low-disk alerts, and cleaning. This Mac scans
/// in-process; every other device runs the hoarder CLI over SSH through `Remote`.
@Observable @MainActor
final class Machine: Identifiable {
    let id: String
    /// "This Mac", or the device's SSH host without a tailnet suffix (`displayName`).
    let name: String
    /// Nil for this Mac.
    let host: String?
    private let remote: Remote?
    /// Set from config.json each minute by `Monitor`.
    var config = Config()
    var device: Device?

    private(set) var report: Report?
    private(set) var disk: DiskSpace?
    private(set) var scanning = false
    /// Rows being cleaned, with the name the header shows, kept here so a scan cannot drop the line.
    private(set) var cleaning: [Finding.ID: String] = [:]
    private(set) var alertState: AlertState
    /// Why a clean failed, per row. Kept while the row exists.
    private(set) var failures: [Finding.ID: Failure] = [:]
    /// Rows refused since the popover opened. They keep their place in the list until it closes, even
    /// once judged in use, so the row the header points at is where it was.
    private(set) var refused: Set<Finding.ID> = []
    /// Refused rows that were in use when forced: they stay in their in-use group rather than move out of it.
    private var refusedInUse: Set<Finding.ID> = []
    /// Refused rows on a device, waiting for its rescan to judge them again.
    private(set) var rechecking: Set<Finding.ID> = []
    /// The Clean safe run in progress, for the header's checklist; nil when none is.
    private(set) var batch: Batch?
    /// The last clean lost its ssh connection, so it may never have run.
    private var connectionDropped = false
    /// Scanners finished in the scan running now, for the first scan's progress line. This Mac only.
    private(set) var scanned: Set<HoarderCore.Category> = []
    /// The section order when the first clean since the popover opened started; see `sectionOrder`.
    private var frozenSections: [HoarderCore.Category]?
    /// "Cleaned X, 2.1 GB" after a clean succeeds, until the popover closes.
    private(set) var lastCleaned: String?
    /// The last Clean safe left rows not done, so its outcome line is not the green of a full run.
    private(set) var lastCleanedPartly = false
    /// "Not cleaned: Homebrew downloads" after a clean fails, until the popover closes.
    private(set) var lastFailed: String?
    /// The first refused row, which the header's line opens.
    private(set) var lastFailedID: Finding.ID?
    /// Docker prunes free space inside a VM disk on macOS, and on the disk itself on Linux.
    var dockerInVM: Bool { platform.map { $0.os == "darwin" } ?? true }
    /// Learned on the first scan or connection test; this Mac's is known up front.
    private(set) var platform: Remote.Platform?
    /// Why the device could not be reached, or its scan not read. The last report stays shown.
    var problem: String? { connectionProblem ?? scanProblem }
    /// SSH does not answer. A scan can also fail on a device that answers (a report it cannot read, an
    /// install that failed); that device still shows its free space, and its commands still run.
    var isUnreachable: Bool { connectionProblem != nil }
    private var connectionProblem: String?
    private var scanProblem: String?
    /// Cleaned while a scan was running, so that scan's result does not bring the rows back.
    private var cleanedDuringScan: Set<Finding.ID> = []
    /// When the last scan started, so a device that keeps failing is retried on schedule, not every minute.
    private var lastScanStart: Date?
    /// A scan was asked for while one ran (an In use rule changed); it runs when that one ends.
    private var rescanQueued = false
    private var checkingDisk = false

    static let localID = "local"

    /// This Mac.
    init() {
        id = Self.localID
        name = "This Mac"
        host = nil
        remote = nil
        alertState = Self.loadAlertState(id: Self.localID)
        disk = DiskSpace.current()
        platform = Remote.Platform(os: "darwin", arch: Self.arch)
    }

    /// What the popover and Settings call a device: its host without a tailnet or Bonjour suffix, so
    /// "box.tail1234.ts.net" reads "box". The full host stays in `host`, for SSH and Settings' Host row.
    static func displayName(_ host: String) -> String {
        guard [".ts.net", ".local"].contains(where: host.hasSuffix) else { return host }
        return String(host.prefix { $0 != "." })
    }

    init(device: Device, build: Remote.Build) {
        id = device.host
        name = Self.displayName(device.host)
        host = device.host
        remote = Remote(host: device.host, build: build)
        self.device = device
        alertState = Self.loadAlertState(id: device.host)
    }

    /// A still machine for `--snapshot`: shows the given state, never scans, alerts or cleans.
    init(
        preview host: String?, report: Report?, disk: DiskSpace?, config: Config, alertState: AlertState,
        scanning: Bool, cleaning: [Finding.ID: String], failures: [Finding.ID: String], lastCleaned: String?,
        lastFailed: String?, problem: String?, platform: Remote.Platform? = nil, batch: Batch? = nil,
        scanned: Set<HoarderCore.Category> = [], frozenSections: [HoarderCore.Category]? = nil
    ) {
        self.batch = batch
        self.frozenSections = frozenSections
        self.scanned = scanned
        id = host ?? Self.localID
        name = host.map(Self.displayName) ?? "This Mac"
        self.host = host
        remote = nil
        self.report = report
        self.disk = disk
        self.config = config
        self.alertState = alertState
        self.scanning = scanning
        self.cleaning = cleaning
        self.failures = failures.mapValues { Failure(reason: describeFailure($0), output: $0) }
        refused = Set(failures.keys)
        // A failure on a row the report holds in use was a forced clean, made from its in-use group.
        refusedInUse = Set(failures.keys.filter { id in report?.findings.first { $0.id == id }?.verdict == .keep })
        self.lastCleaned = lastCleaned
        self.lastFailed = lastFailed
        connectionProblem = problem
        self.platform = platform ?? (host == nil ? Remote.Platform(os: "darwin", arch: Self.arch) : nil)
    }

    private static var arch: String {
        #if arch(arm64)
            "arm64"
        #else
            "x86_64"
        #endif
    }

    /// Where the device's SSH Host entry really points, for Settings; nil for this Mac or a plain name.
    func resolvedHostName() async -> String? {
        await remote?.resolvedHostName()
    }

    /// What Settings' Test connection runs: the same platform and free-space calls a scan starts with.
    /// A test that gets through also retires the last scan's problem and scans again, so a device fixed
    /// by hand (a host key accepted, a binary installed) shows its list straight away.
    func testConnection() async {
        guard let remote else { return await refreshDisk() }
        do {
            platform = try await remote.detectPlatform()
        } catch {
            connectionProblem = error.message
            return
        }
        await refreshDisk()
        guard connectionProblem == nil, scanProblem != nil || report == nil else { return }
        scanProblem = nil
        await scan()
    }

    var alertBelowGB: Int { config.alertBelowGB(for: device) }
    private var alertLimitBytes: Int64 { Int64(alertBelowGB) * 1_000_000_000 }
    var isLow: Bool { disk.map { isLow($0.free) } ?? false }
    /// Under a quarter of the limit: the heading and menu bar turn red and say "critically low".
    var isCritical: Bool { disk.map { isCritical($0.free) } ?? false }
    /// The same tests for a free figure other than the current one, such as after Clean safe.
    func isLow(_ free: Int64) -> Bool { free < alertLimitBytes }
    func isCritical(_ free: Int64) -> Bool { free < alertLimitBytes / 4 }

    func isScanDue(now: Date = .now) -> Bool {
        guard !scanning else { return false }
        return lastScanStart.map { now.timeIntervalSince($0) >= Double(config.scanEveryMinutes) * 60 } ?? true
    }

    func scan() async {
        guard !scanning else { return }
        scanning = true
        lastScanStart = .now
        cleanedDuringScan = []
        scanned = []
        // Rows refused once this scan is under way were judged before the refusal; they wait for the next.
        let judging = rechecking
        let fresh: Report
        if let remote {
            do {
                platform = try await remote.detectPlatform()
                // Free space first: installing the binary and the scan itself can take minutes, and
                // the device should show it answered as soon as it has.
                await refreshDisk()
                fresh = try await remote.scan(roots: device?.projectRoots)
                connectionProblem = nil
                scanProblem = nil
            } catch {
                scanProblem = error.message
                endScan(judging: judging)
                // Tells a device that stopped answering from one whose scan failed.
                await refreshDisk()
                return
            }
        } else {
            fresh = await Hoarder.scan(config: config) { category in
                Task { @MainActor in self.scanned.insert(category) }
            }
        }
        let current = cleanedDuringScan.reduce(fresh) { report, id in
            report.findings.first { $0.id == id }.map(report.removing) ?? report
        }
        report = current
        // A failure stays while its row can still be cleaned, kept rows included; a row with no command
        // left drops it, and the header says why instead of pointing at a row that no longer shows it.
        let cleanable = Set(current.findings.filter { $0.cleanup != nil }.map(\.id))
        failures = failures.filter { cleanable.contains($0.key) }
        if let id = lastFailedID, lastFailed != nil, !cleanable.contains(id) {
            let now = current.findings.first { $0.id == id }
            lastFailed = now.map { "Not cleaned: \($0.shortName), now in use: \($0.detail)" }
        }
        frozenSections = nil
        endScan(judging: judging)
        await refreshDisk()
    }

    /// A row refused mid-scan asked for a scan that could not start, so it gets the next one now.
    private func endScan(judging: Set<Finding.ID>) {
        rechecking.subtract(judging)
        scanning = false
        if !rechecking.isEmpty || rescanQueued {
            rescanQueued = false
            Task { await scan() }
        }
    }

    /// Scans now, or once the scan running ends, so a changed rule shows without waiting for the hour.
    func scanSoon() {
        if scanning { rescanQueued = true } else { Task { await scan() } }
    }

    /// Sections with the most that is safe to clean come first, so the top section is where to start.
    /// Docker goes last: its prunes free space inside Docker's disk, not on the Mac right away. Once a
    /// clean starts, the order holds until the popover closes or a scan lands, so the section being
    /// worked in never moves while you are in it.
    func sectionOrder(_ report: Report) -> [HoarderCore.Category] {
        let fresh = Self.rankedSections(report)
        guard let frozenSections else { return fresh }
        return frozenSections.filter(fresh.contains) + fresh.filter { !frozenSections.contains($0) }
    }

    static func rankedSections(_ report: Report) -> [HoarderCore.Category] {
        HoarderCore.Category.allCases
            .filter { category in report.findings.contains { $0.category == category } }
            .map { ($0, report.total(.reclaimable, in: $0), report.total(.review, in: $0)) }
            .sorted { ($0.0 == .docker ? 0 : 1, $0.1, $0.2) > ($1.0 == .docker ? 0 : 1, $1.1, $1.2) }
            .map(\.0)
    }

    /// What Clean safe runs, in the ledger's order: rows that free space on this disk first, Docker's
    /// in-VM prunes last. A row that failed is left out until a scan judges it again, so Clean safe never
    /// repeats a known failure; its own panel still offers Try again.
    func toClean(includingReview: Bool) -> [Finding] {
        Self.cleanOrder(
            report?.findings.filter { failures[$0.id] == nil } ?? [], dockerInVM: dockerInVM,
            includingReview: includingReview)
    }

    var safeToClean: [Finding] { toClean(includingReview: false) }

    /// The rows of `rows` Clean safe runs, Docker's in-VM prunes last. The snapshot's batch uses it too.
    nonisolated static func cleanOrder(_ rows: [Finding], dockerInVM: Bool, includingReview: Bool = false) -> [Finding] {
        let rows = rows.filter { $0.inCleanSafe(includingReview: includingReview) }
        let insideDocker = { (row: Finding) in dockerInVM && row.category == .docker }
        return rows.filter { !insideDocker($0) } + rows.filter(insideDocker)
    }

    /// Apply the same nested-path adjustments to the projection and category subtotals.
    var safeReport: Report? {
        guard let report else { return nil }
        return report.findings.filter { failures[$0.id] != nil }.reduce(report) { $0.removing($1) }
    }

    var safeTotals: (onDisk: Int64, insideDocker: Int64) {
        guard let pending = safeReport else { return (0, 0) }
        let insideDocker = dockerInVM ? pending.total(.reclaimable, in: .docker) : 0
        return (pending.total(.reclaimable) - insideDocker, insideDocker)
    }

    /// Cleans every safe row (and, `includingReview`, every review row that loses nothing) in turn rather
    /// than at once, so a worktree and the node_modules inside it never race. A row an earlier clean took
    /// with it (nested node_modules) counts as done. Stop takes effect between rows: the running command
    /// finishes, since killing git or docker halfway could leave a mess.
    func cleanSafe(includingReview: Bool) async {
        let rows = toClean(includingReview: includingReview)
        guard batch == nil, !rows.isEmpty, !isUnreachable else { return }
        batch = Batch(items: rows.map { Batch.Item(finding: $0) })
        var cleaned = 0
        var freed: Int64 = 0
        var freedInDocker: Int64 = 0
        var stoppedAfter: Int?
        var lostDevice = false
        var dropped = false
        for (index, row) in rows.enumerated() {
            if batch?.stopping == true || lostDevice {
                stoppedAfter = index
                break
            }
            // The current row: cleaning one inside it may have shrunk it.
            guard let finding = report?.findings.first(where: { $0.id == row.id }) else {
                batch?.items[index].status = .done
                cleaned += 1
                continue
            }
            // A scan that landed since Run may have judged the row again. Only the command that was
            // listed runs, under the verdict it was listed with, so a worktree that picked up changes never
            // gets a --force nobody saw.
            guard finding.verdict == row.verdict, finding.cleanup == row.cleanup, finding.warning == row.warning else {
                batch?.items[index].status = .notDone
                failures[finding.id] = Failure(reason: "it changed since Clean safe started; open it to see why", output: "")
                refused.insert(finding.id)
                lastFailedID = finding.id
                lastFailed = refusalSummary
                continue
            }
            batch?.items[index].status = .cleaning
            let done = await clean(finding)
            // A dropped connection stops the run: every row left would drop too, and this one may never
            // have run, so it goes back to waiting rather than "not done".
            dropped = connectionDropped
            batch?.items[index].status = done ? .done : dropped ? .pending : .notDone
            if done {
                cleaned += 1
                if finding.category == .docker && dockerInVM { freedInDocker += finding.bytes } else { freed += finding.bytes }
            }
            // A device that stopped answering would fail every row left, each after a timeout.
            lostDevice = dropped || (remote != nil && connectionProblem != nil)
        }
        batch = nil
        // One row keeps that row's own line.
        guard rows.count > 1 else { return }
        let amount = Self.freedAmount(freed, insideDocker: freedInDocker)
        let message =
            if dropped {
                "Cleaned \(cleaned) of \(rows.count), then the connection to \(name) dropped"
            } else if lostDevice {
                "Cleaned \(cleaned) of \(rows.count), then \(name) stopped answering"
            } else if let stoppedAfter {
                "Stopped after \(stoppedAfter) of \(rows.count), cleaned \(amount)"
            } else {
                cleaned == rows.count
                    ? "Cleaned all \(cleaned), \(amount)" : "Cleaned \(cleaned) of \(rows.count), \(amount)"
            }
        lastCleaned = message
        lastCleanedPartly = cleaned < rows.count
        // One announcement for the run: the rows' own would queue up and talk over each other.
        AccessibilityNotification.Announcement(message).post()
    }

    /// "25.5 GB, plus 19.4 GB inside Docker's disk": what the Mac got back, with Docker's VM share apart,
    /// as the header's sum lists it.
    nonisolated static func freedAmount(_ freed: Int64, insideDocker: Int64) -> String {
        guard insideDocker > 0 else { return formatBytes(freed) }
        let docker = "\(formatBytes(insideDocker)) inside Docker's disk"
        return freed > 0 ? "\(formatBytes(freed)), plus \(docker)" : docker
    }

    func stopCleanSafe() {
        batch?.stopping = true
    }

    @discardableResult
    func clean(_ finding: Finding) async -> Bool {
        guard cleaning[finding.id] == nil else { return false }
        if frozenSections == nil, let report { frozenSections = Self.rankedSections(report) }
        cleaning[finding.id] = finding.shortName
        failures[finding.id] = nil
        let result: (ok: Bool, output: String, connectionLost: Bool)
        if let remote, let command = finding.cleanup {
            result = await remote.clean(command)
        } else {
            let local = await Hoarder.clean(finding)
            result = (local.ok, local.output, false)
        }
        cleaning[finding.id] = nil
        connectionDropped = result.connectionLost
        var done = result.ok
        if result.connectionLost {
            // ssh itself failed, so the row may never have run: not its failure. The disk check that
            // follows marks the device unreachable if it is gone; if it still answers, this grey line
            // says why nothing changed. Clean safe says it in its own outcome.
            if batch == nil {
                let message = "Connection dropped, \(finding.shortName) may not have run"
                lastCleaned = message
                lastCleanedPartly = true
                AccessibilityNotification.Announcement(message).post()
            }
        } else if result.ok {
            // In a VM, Docker frees space inside its disk; the host gets it back only after the VM trims.
            let size = formatBytes(finding.bytes)
            finish(
                finding,
                saying: finding.bytes == 0
                    ? "Cleaned \(finding.shortName)"
                    : finding.category == .docker && dockerInVM
                        ? "Cleaned \(finding.shortName): \(size) freed inside Docker's disk"
                        : "Cleaned \(finding.shortName), \(size)")
        } else {
            // The last lines say what went wrong; a root-owned folder can print thousands before them.
            let tail = result.output.split(separator: "\n", omittingEmptySubsequences: false).suffix(20)
            let failure = Failure(reason: describeFailure(result.output), output: tail.joined(separator: "\n"))
            failures[finding.id] = failure
            refused.insert(finding.id)
            if finding.verdict == .keep { refusedInUse.insert(finding.id) }
            lastFailedID = finding.id
            done = await recheck(finding)
            if !done && batch == nil {
                AccessibilityNotification.Announcement("\(finding.fullName) not cleaned: \(failure.reason)").post()
            }
        }
        lastFailed = refusalSummary
        await refreshDisk()
        return done
    }

    private func finish(_ finding: Finding, saying message: String) {
        report = report?.removing(finding)
        if scanning { cleanedDuringScan.insert(finding.id) }
        failures[finding.id] = nil
        refused.remove(finding.id)
        refusedInUse.remove(finding.id)
        lastCleaned = message
        lastCleanedPartly = false
        if batch == nil { AccessibilityNotification.Announcement(message).post() }
    }

    /// git refuses a worktree that changed since the scan. On this Mac that worktree is read again at
    /// once, so its row shows the new verdict and command where it stands. A device has no single-row
    /// check, so it rescans and the row says "checking again" until then. True when the folder turned
    /// out to be gone, which counts as cleaned.
    private func recheck(_ finding: Finding) async -> Bool {
        guard finding.category == .worktree else { return false }
        guard remote == nil else {
            rechecking.insert(finding.id)
            Task { await scan() }
            return false
        }
        switch await Hoarder.recheck(finding, config: config) {
        case .gone:
            finish(finding, saying: "Already gone: \(finding.shortName)")
            return true
        case .judged(let fresh):
            report = report?.replacing(fresh)
        case .unchecked:
            break
        }
        return false
    }

    /// "Not cleaned: storefront · feat/x", or "3 cleanups not done, show the first", while
    /// refused rows are in view. The header's line opens the first of them.
    private var refusalSummary: String? {
        let rows = report?.findings.filter { refused.contains($0.id) && failures[$0.id] != nil } ?? []
        guard let first = rows.first else { return nil }
        return rows.count == 1
            ? "Not cleaned: \(middleTruncated(first.shortName, to: 48))"
            : "\(rows.count) cleanups not done, show the first"
    }

    /// Why the Clean safe checklist is missing rows: "Left out: Homebrew downloads, its last clean
    /// failed", or "Left out: 3 that failed last time"; with review included, the review rows that lose
    /// data. Nil when nothing is held back.
    func leftOutSummary(includingReview: Bool) -> String? {
        let findings = report?.findings ?? []
        let failed = Self.cleanOrder(findings, dockerInVM: dockerInVM, includingReview: includingReview)
            .filter { failures[$0.id] != nil }
        if let first = failed.first {
            return failed.count == 1
                ? "Left out: \(middleTruncated(first.shortName, to: 40)), its last clean failed"
                : "Left out: \(failed.count) that failed last time"
        }
        // Review rows whose command loses data stay with their own Run, so including review never takes them.
        guard includingReview else { return nil }
        let losing = findings.filter { $0.verdict == .review && $0.cleanup != nil && $0.warning != nil }
        guard let first = losing.first else { return nil }
        return losing.count == 1
            ? "Left out: \(middleTruncated(first.shortName, to: 40)), it loses data; run it from its row"
            : "Left out: \(losing.count) that lose data; run each from its row"
    }

    /// Whether a row is listed with the rows to act on rather than in its section's in-use group. A refused
    /// row keeps that place even once judged in use, so the row the header points at is where it was; one
    /// forced while in use stays in the group it was opened from.
    func isListed(_ row: Finding) -> Bool {
        row.verdict != .keep || refused.contains(row.id) && !refusedInUse.contains(row.id)
    }

    /// The outcome lines have been seen once the popover closes, and refused rows rejoin their group.
    func dismissCleaned() {
        lastCleaned = nil
        lastCleanedPartly = false
        lastFailed = nil
        refused = []
        refusedInUse = []
        frozenSections = nil
    }

    func snooze() {
        alertState.snooze(until: .now.addingTimeInterval(86_400))
        saveAlertState()
    }

    func unsnooze() {
        alertState.unsnooze(low: isLow)
        saveAlertState()
    }

    /// Free space, then the low-disk alert. A remote device costs one SSH round trip, so overlapping
    /// checks on a slow link are dropped.
    func refreshDisk() async {
        if let remote {
            guard !checkingDisk else { return }
            checkingDisk = true
            defer { checkingDisk = false }
            do {
                let latest = try await remote.diskSpace()
                if disk != latest { disk = latest }
                if connectionProblem != nil { connectionProblem = nil }
            } catch {
                if connectionProblem != error.message { connectionProblem = error.message }
                return
            }
        } else {
            let latest = DiskSpace.current()
            if disk != latest { disk = latest }
        }
        // No alert before the first scan: it would have nothing to suggest, and could fire before
        // notification permission is answered and be spent unseen.
        guard let disk, report != nil else { return }
        let before = alertState
        if alertState.evaluate(free: disk.free, limit: alertLimitBytes) {
            Notifier.lowDisk(on: self, free: disk.free)
        }
        if alertState != before { saveAlertState() }
    }

    /// This Mac keeps the key it always had, so updating does not re-arm a snoozed alert.
    private static func alertStateKey(id: String) -> String {
        id == localID ? "alertState" : "alertState.\(id)"
    }

    private static func loadAlertState(id: String) -> AlertState {
        UserDefaults.standard.data(forKey: alertStateKey(id: id))
            .flatMap { try? JSONDecoder().decode(AlertState.self, from: $0) } ?? AlertState()
    }

    private func saveAlertState() {
        UserDefaults.standard.set(try? JSONEncoder().encode(alertState), forKey: Self.alertStateKey(id: id))
    }
}

extension Machine {
    /// The free figure the device strip and the Settings sidebar show, or in a word why there is none.
    /// An unreachable device says so rather than showing a last figure in red, which reads as critical.
    var shortStatus: String {
        if isUnreachable { return "unreachable" }
        if batch != nil { return "cleaning" }
        guard let disk else { return scanning ? "connecting" : "checking" }
        return gigabytes(disk.free)
    }

    /// The status with its state in words ("8.0 GB, low"), for menus and VoiceOver, where color alone
    /// would carry it.
    /// While Clean safe runs it keeps the free figure the user is waiting on: "cleaning, 8.0 GB, low".
    var statusInWords: String {
        guard !isUnreachable, let disk else { return shortStatus }
        let state = isCritical ? "critical" : isLow ? "low" : nil
        let figure = batch == nil ? nil : gigabytes(disk.free)
        return [shortStatus, figure, state].compactMap { $0 }.joined(separator: ", ")
    }

    /// Red when unreachable or critical, green while Clean safe runs (as "cleaning" is in the rows),
    /// amber when low, dim otherwise: one rule for every place a machine's status shows. The headline
    /// and menu bar keep the low colour during a run.
    var statusColor: Color {
        if isUnreachable { return Theme.red }
        if batch != nil { return Theme.green }
        if isCritical { return Theme.red }
        return isLow ? Theme.amber : Theme.dim
    }
}

/// A refused cleanup: what its row says, and the command's own output for the row's tooltip.
struct Failure: Equatable {
    let reason: String
    let output: String
}

/// A Clean safe run: the rows it set out to clean, as they were when it started, and how each went.
/// Rows leave the report as they finish, so the header's checklist names them from here.
struct Batch {
    enum Status { case pending, cleaning, done, notDone }

    struct Item: Identifiable {
        let finding: Finding
        var status = Status.pending
        var id: Finding.ID { finding.id }
    }

    var items: [Item]
    /// Stop was pressed; the running row finishes and no other starts.
    var stopping = false

    /// Rows finished either way, so "3 of 11" names the one running.
    var finished: Int { items.filter { $0.status == .done || $0.status == .notDone }.count }
}
