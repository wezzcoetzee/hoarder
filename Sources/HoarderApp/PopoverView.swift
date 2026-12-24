import AppKit
import HoarderCore
import SwiftUI

enum Theme {
    static let dim = Color(red: 0.55, green: 0.57, blue: 0.61)
    static let amber = Color(red: 0.95, green: 0.72, blue: 0.29)
    static let green = Color(red: 0.37, green: 0.88, blue: 0.54)
    static let red = Color(red: 1.0, green: 0.42, blue: 0.40)
    static let keep = Color(red: 0.45, green: 0.47, blue: 0.52)
    static let keptTitle = Color(white: 0.72)
    static let command = Color(white: 0.8)
    static let line = Color(white: 0.15)
    static let hover = Color(white: 0.07)
    static let panel = Color(white: 0.12)
    /// Darker tints for the menu bar label when the menu bar is light.
    static let amberOnLight = Color(red: 0.5, green: 0.3, blue: 0.0)
    static let redOnLight = Color(red: 0.62, green: 0.08, blue: 0.06)

    static func color(_ verdict: Verdict) -> Color {
        switch verdict {
        case .reclaimable: green
        case .review: amber
        case .keep: keep
        }
    }
}

extension HoarderCore.Category {
    /// The category mid-sentence, as in the first scan's progress line.
    var inSentence: String {
        switch self {
        case .worktree: "worktrees"
        case .nodeModules: "node_modules"
        case .docker: "Docker"
        case .cache: "caches"
        }
    }

    /// One row's kind, beside its title in Clean safe's checklist.
    var singular: String {
        switch self {
        case .worktree: "worktree"
        case .nodeModules: "node_modules"
        case .docker: "Docker"
        case .cache: "cache"
        }
    }
}

/// Starts Docker Desktop on this Mac, for Open Docker beside "Docker is not running". Nil when it is not
/// installed: OrbStack, colima and the rest start their own way, and no button beats a wrong one.
/// Cached briefly so view body evaluations do not query LaunchServices on every render.
@MainActor
private enum DockerAppLookup {
    private static var cached: (url: URL?, checkedAt: Date)?

    static func url() -> URL? {
        if let cached, Date.now.timeIntervalSince(cached.checkedAt) < 60 { return cached.url }
        let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker")
        cached = (found, .now)
        return found
    }
}

@MainActor
func openDocker() -> (() -> Void)? {
    guard let app = DockerAppLookup.url() else { return nil }
    return { NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
}

/// "just now", "5 min ago", "3 h ago", "2 d ago".
func ago(_ date: Date, now: Date = .now) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    switch minutes {
    case ..<1: return "just now"
    case ..<60: return "\(minutes) min ago"
    case ..<1440: return "\(minutes / 60) h ago"
    default: return "\(minutes / 1440) d ago"
    }
}

/// A command as it runs: another device's goes over SSH.
func runnableCommand(_ command: String, on host: String?) -> String {
    host.map { "ssh \($0) \(shellQuote(command))" } ?? command
}

extension Verdict {
    /// How VoiceOver and the header name a verdict.
    var spoken: String {
        switch self {
        case .reclaimable: "safe to clean"
        case .review: "to review"
        case .keep: "in use"
        }
    }
}

/// Text buttons with a hit area larger than their glyphs, at least 24pt tall.
struct TextButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
    }
}

/// One ledger: the device strip or picker, the balance (free space, the sum, Clean safe), then rows
/// grouped by category. DESIGN.md describes each part.
struct PopoverView: View {
    let monitor: Monitor
    @Environment(\.openSettings) private var openSettings
    @State private var hovered: Finding.ID?
    @State private var confirming: Finding.ID?
    /// Clean safe was pressed and waits for Run.
    @State private var confirmingSafe = false
    /// The open row's verdict and command when it was opened, to notice a scan changing them.
    @State private var confirmedAs: String?
    /// A panel just opened and should be scrolled into view once the list has grown to fit it.
    @State private var revealPending = false
    @State private var expanded: Set<HoarderCore.Category> = []
    @State private var showingKept: Set<HoarderCore.Category> = []
    @State private var listHeight: CGFloat = 0
    @State private var checklistHeight: CGFloat = 0
    /// Each checklist entry's height, so the cap can end on a whole entry.
    @State private var entryHeights: [Finding.ID: CGFloat] = [:]
    /// Clean safe's checklist shows each row's command.
    @State private var showingCommands = false
    /// When Run was pressed, so a double-click that lands on Stop where Run was does not stop the run.
    @State private var runPressedAt: Date?
    /// The row the arrow keys last moved to, so the list scrolls it into view; the highlight itself is
    /// `hovered`, the same tone the pointer gives.
    @State private var keyboardRow: Finding.ID?
    /// Where the arrow keys last stopped, to carry on from when that row leaves the list.
    @State private var lastIndex: Int?
    /// Where the pointer was when the arrow keys last moved the highlight. Rows scrolling under a pointer
    /// that has not moved enter without it, and must not take the highlight back.
    @State private var keyMoveLocation: NSPoint?
    /// The checklist entry ↑ and ↓ last scrolled to while it waits for Run.
    @State private var checklistEntry = 0
    /// The machine picker's line in window coordinates, where its menu drops from when opened by key.
    @State private var pickerFrame = CGRect.zero
    @FocusState private var keyboardFocus: Bool
    /// VoiceOver focus on a row's line, for moving it to the row that takes a cleaned row's place.
    @AccessibilityFocusState private var focusedRow: Finding.ID?
    @AccessibilityFocusState private var checklistRunFocused: Bool
    /// VoiceOver follows Clean safe: to Stop when it starts, back to Clean safe when its checklist is cancelled.
    @AccessibilityFocusState private var stopFocused: Bool
    @AccessibilityFocusState private var cleanSafeFocused: Bool
    /// Where VoiceOver lands when a run ends and Clean safe cannot start again.
    @AccessibilityFocusState private var headlineFocused: Bool
    /// The device strip and header, and the footer: what the list shares the screen with.
    /// The popover's own window: Settings and Finder panels gaining or losing key are not the popover
    /// opening or closing.
    @State private var window: NSWindow?
    /// Tracks whether the popover is currently open so the footer's periodic timer pauses when hidden.
    @State private var isWindowKey = true
    @State private var topHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    private let listCap: CGFloat

    /// Rows a section shows before "N more".
    nonisolated private static let visibleRows = 5

    /// The optional arguments set the starting state, for `--snapshot`.
    init(
        monitor: Monitor, hovered: Finding.ID? = nil, keyboard: Finding.ID? = nil, confirming: Finding.ID? = nil,
        confirmingSafe: Bool = false, showingCommands: Bool = false, expanded: Set<HoarderCore.Category> = [],
        showingKept: Set<HoarderCore.Category> = [], listCap: CGFloat = 470
    ) {
        self.monitor = monitor
        self.listCap = listCap
        _hovered = State(initialValue: keyboard ?? hovered)
        _keyboardRow = State(initialValue: keyboard)
        _confirming = State(initialValue: confirming)
        _confirmingSafe = State(initialValue: confirmingSafe)
        _showingCommands = State(initialValue: showingCommands)
        _revealPending = State(initialValue: confirming != nil)
        _expanded = State(initialValue: expanded)
        _showingKept = State(initialValue: showingKept)
    }

    private var machine: Machine { monitor.selected }

    /// The list's cap: lower while the checklist or a run shows above it, and never taller than what the
    /// screen leaves under the header and above the footer, so the popover stays inside a small screen.
    /// An uncapped list (the snapshot's) has no screen to fit.
    private var runningCap: CGFloat {
        let cap = checklistPending || machine.batch != nil ? min(listCap, Self.listCapWithChecklist) : listCap
        guard cap.isFinite, let screen = NSScreen.main?.visibleFrame.height else { return cap }
        return min(cap, max(screen - topHeight - footerHeight - Self.screenMargin, Self.listFloor))
    }

    private static let listCapWithChecklist: CGFloat = 200
    private static let screenMargin: CGFloat = 40
    /// So a crowded header never squeezes the list out entirely.
    private static let listFloor: CGFloat = 100

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if monitor.machines.count > 1 {
                    deviceStrip
                    Theme.line.frame(height: 1)
                }
                header
                Theme.line.frame(height: 1)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                topHeight = $0
            }
            // An empty report has no list, so the header's rule meets the footer's without a gap between.
            if let report = machine.report, !report.findings.isEmpty {
                // A menu bar window sizes to its content, and a ScrollView has no height of its own,
                // so the list is measured and the scroll area takes that height, up to a cap.
                ScrollViewReader { proxy in
                    ScrollView {
                        sections(report)
                            .padding(.vertical, 6)
                            .onGeometryChange(for: CGFloat.self) {
                                $0.size.height
                            } action: {
                                listHeight = $0
                            }
                    }
                    .frame(height: min(listHeight, runningCap))
                    .onChange(of: confirming, initial: true) { _, id in
                        // On the next turn, once the panel has its height, so Run lands in view.
                        if let id { DispatchQueue.main.async { proxy.scrollTo(id) } }
                    }
                    .onChange(of: keyboardRow) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                    // And once more when the list has grown by the panel, which is when its height is
                    // final. Only once, so expanding a section later never jumps back to the panel.
                    .onChange(of: listHeight) {
                        guard revealPending, let confirming else { return }
                        proxy.scrollTo(confirming)
                        revealPending = false
                    }
                    // A new scan can drop the row a panel was opened on, or change its verdict or
                    // command; close the panel then, so Run never acts on what was not shown.
                    .onChange(of: report.scannedAt) {
                        let row = report.findings.first { $0.id == confirming }
                        if row.map(Self.signature) != confirmedAs { confirming = nil }
                    }
                }
                Theme.line.frame(height: 1)
            }
            footer
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    footerHeight = $0
                }
        }
        .frame(width: 400)
        .background(Color.black)
        .foregroundStyle(.white)
        .font(.system(size: 13))
        .preferredColorScheme(.dark)
        // The controls inside keep their focus effect (Full Keyboard Access); only the root's own is off.
        .focusEffectDisabled(false)
        // The keyboard path: ↑ and ↓ through the rows, Return to open one and Return again to run it
        // (the panel's Run answers that one), Esc to close. Focus lands here whenever the popover opens.
        .focusable()
        .focusEffectDisabled()
        .focused($keyboardFocus)
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.return) { openHighlighted() }
        .onKeyPress(.space) {
            guard checklistPending || machine.batch != nil else { return .ignored }
            showingCommands.toggle()
            return .handled
        }
        .onAppear { keyboardFocus = true }
        .background(WindowReader { window = $0 })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard note.object as? NSWindow === window else { return }
            isWindowKey = true
            keyboardFocus = true
        }
        // A scan that changes what Clean safe could run closes the checklist, as it does a row's panel:
        // what it lists is no longer what Run does. A scan that changes nothing there leaves it open, and
        // so does switching its scope, since both scopes come out of this one list.
        .onChange(of: machine.toClean(includingReview: true).map(\.id)) {
            guard confirmingSafe else { return }
            confirmingSafe = false
            AccessibilityNotification.Announcement("Clean safe closed: a scan changed the list").post()
        }
        // A device that stops answering closes its checklist and any open panel: there is nothing to run
        // the commands on.
        .onChange(of: Reachability(id: machine.id, unreachable: machine.isUnreachable)) { old, new in
            guard new.unreachable, !old.unreachable, old.id == new.id else { return }
            confirming = nil
            confirmingSafe = false
            // A run in progress posts its own outcome.
            if machine.batch == nil { AccessibilityNotification.Announcement("\(machine.name) is unreachable").post() }
        }
        // Closing the popover drops a half-finished confirm, so it never reopens armed, and retires
        // the success line, which has been seen.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            guard note.object as? NSWindow === window else { return }
            isWindowKey = false
            hovered = nil
            confirming = nil
            confirmingSafe = false
            showingCommands = false
            entryHeights.removeAll()
            keyboardRow = nil
            lastIndex = nil
            keyMoveLocation = nil
            monitor.dismissCleaned()
            monitor.selectWhatTheMenuBarNames()
        }
        // Stop leaves the view when a run ends, taking VoiceOver focus with it: Clean safe if it can start
        // again, else the headline, as a single row's Run does.
        .onChange(of: machine.batch == nil) { old, ended in
            guard ended, !old else { return }
            DispatchQueue.main.async {
                if canStartCleanSafe { cleanSafeFocused = true } else { headlineFocused = true }
            }
        }
    }

    private struct Reachability: Equatable {
        let id: Machine.ID
        let unreachable: Bool
    }

    // MARK: Header

    private var header: some View {
        let balance = balance
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Critical swaps in a warning sign, as the menu bar does, so it differs from low by shape too.
                // An unreachable device says so in red instead: its last figure is no reading of now.
                HStack(spacing: 6) {
                    if machine.isCritical && !machine.isUnreachable { Image(systemName: "exclamationmark.triangle.fill") }
                    Text(heading(balance))
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(
                    machine.isUnreachable || machine.isCritical ? Theme.red : machine.isLow ? Theme.amber : .white
                )
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headlineFocused)
                Spacer(minLength: 0)
                cleanSafeButton
            }
            // What is wrong sits right under the heading, ahead of the sum and the status lines, with the
            // same 4pt step below it that the status lines get above them. "box is unreachable" would only
            // repeat the heading; a reason with more in it stays.
            if hasProblemLines(balance) {
                VStack(alignment: .leading, spacing: 4) {
                    if let problem = machine.problem, problem != heading(balance) { problemLine(problem) }
                    if let error = monitor.configError {
                        problemLine(error)
                        // A warning (an unknown key) needs the file as much as a parse error does.
                        HStack(spacing: 0) {
                            if let fallback = monitor.configFallback { Text(fallback).foregroundStyle(Theme.dim) }
                            Button("Open config.json") { monitor.editConfig() }
                                .buttonStyle(TextButtonStyle())
                                .padding(.leading, monitor.configFallback == nil ? -6 : 0)
                        }
                        .padding(.vertical, -5)
                    }
                    if let error = monitor.loginError { problemLine(error) }
                }
                .padding(.bottom, 4)
            }
            if machine.isUnreachable {
                let disk = machine.disk
                HStack(spacing: 0) {
                    if let disk { Text("\(gigabytes(disk.free)) free when last seen").foregroundStyle(Theme.dim) }
                    Button("Device settings") { showSettings(machineSettingsPage) }
                        .buttonStyle(TextButtonStyle())
                        .padding(.leading, disk == nil ? -6 : 0)
                }
                .padding(.vertical, -5)
            }
            if let report = machine.report {
                if let balance {
                    ledger(balance)
                    safeChecklist
                    cleanSafeConfirm
                } else {
                    // Only kept rows left: say so, rather than "nothing" above a list of them.
                    Text(report.findings.isEmpty ? "Nothing to clean" : "Nothing safe to clean or to review; the rows below are in use")
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if !machine.isUnreachable {
                Text(firstScanProgress).foregroundStyle(Theme.dim)
            }
            // Outcomes and states, set 4pt apart from the sum so the first never reads as part of it.
            if hasStatusLines {
                VStack(alignment: .leading, spacing: 4) {
                    // While Clean safe runs, its checklist says all of this row by row.
                    if machine.batch == nil {
                        ForEach(machine.cleaning.values.sorted(), id: \.self) {
                            Text("Cleaning \($0)").foregroundStyle(Theme.dim)
                        }
                        if let lastCleaned = machine.lastCleaned {
                            // Green is a clean that finished; one that left rows not done is not good news.
                            Text(lastCleaned).foregroundStyle(machine.lastCleanedPartly ? Theme.dim : Theme.green)
                        }
                        if let lastFailed = machine.lastFailed, !checklistPending {
                            Button(action: showFailedRow) {
                                Text(lastFailed)
                                    .foregroundStyle(Theme.red)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(TextButtonStyle())
                            .padding(.horizontal, -6)
                            .padding(.vertical, -5)
                            .accessibilityHint("Opens the row")
                        }
                    }
                    if let snoozedUntil = machine.alertState.snoozedUntil, machine.alertState.isSnoozed() {
                        HStack(spacing: 0) {
                            Text(Self.snoozedLine(until: snoozedUntil))
                                .foregroundStyle(Theme.dim)
                            // ⌘S, like Snooze, which takes its place again once unsnoozed.
                            Button("Unsnooze", action: unsnooze)
                                .buttonStyle(TextButtonStyle())
                                .keyboardShortcut("s")
                                .help("Unsnooze the low-disk alert (⌘S)")
                                .accessibilityLabel("Unsnooze low-disk alert")
                        }
                        .padding(.vertical, -5)
                    }
                    if machine.isLow && monitor.notificationsOff {
                        HStack(spacing: 0) {
                            Text("Notifications are off").foregroundStyle(Theme.dim)
                            Button("Open System Settings") { NSWorkspace.shared.open(Notifier.settingsURL) }
                                .buttonStyle(TextButtonStyle())
                        }
                        .padding(.vertical, -5)
                    }
                    ForEach(notes, id: \.self) { note in
                        let open = note == KnownState.startDocker && machine.host == nil ? openDocker() : nil
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(note).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                            if let open { Button("Open Docker", action: open).buttonStyle(TextButtonStyle()) }
                        }
                        // Takes back the button's padding, like the other status lines; with no button there is none.
                        .padding(.vertical, open == nil ? 0 : -5)
                    }
                }
                .padding(.top, 4)
            }
        }
        .font(.system(size: 12))
        .padding(12)
    }

    private var notes: [String] { machine.report?.notes ?? [] }

    /// Whether the header has a problem line under the headline; keep in step with those lines.
    private func hasProblemLines(_ balance: Balance?) -> Bool {
        (machine.problem.map { $0 != heading(balance) } ?? false) || monitor.configError != nil
            || monitor.loginError != nil
    }

    /// Whether the header has an outcome, state or note line below the sum; keep in step with those lines.
    private var hasStatusLines: Bool {
        let outcome =
            machine.batch == nil
            && (!machine.cleaning.isEmpty || machine.lastCleaned != nil || (machine.lastFailed != nil && !checklistPending))
        let snoozed = machine.alertState.snoozedUntil != nil && machine.alertState.isSnoozed()
        return outcome || snoozed || (machine.isLow && monitor.notificationsOff) || !notes.isEmpty
    }

    /// A header line saying what is wrong, selectable so the text can be pasted into a search or a report.
    private func problemLine(_ text: String) -> some View {
        ProblemText(text)
    }

    /// The header's sum. On a Mac, Docker's prunes free space inside its VM disk rather than on the Mac,
    /// so that share is listed apart and left out of what the Mac has after Clean safe.
    private struct Balance {
        let safe: Int64
        let insideDocker: Int64
        let review: Int64
        /// Free space once the safe rows are cleaned; nil when they would not change it, or the machine is
        /// not low, so there is no limit to compare against, or it is unreachable and nothing can run.
        let after: Int64?
    }

    /// Nil when there is no report or nothing in it to clean. Safe counts what Clean safe would run, so
    /// a row that failed is not in it.
    private var balance: Balance? {
        guard let report = machine.report else { return nil }
        let safe = machine.safeTotals
        let review = report.total(.review)
        guard safe.onDisk + safe.insideDocker + review > 0 else { return nil }
        let after =
            safe.onDisk > 0 && machine.isLow && !machine.isUnreachable ? machine.disk.map { $0.free + safe.onDisk } : nil
        return Balance(safe: safe.onDisk, insideDocker: safe.insideDocker, review: review, after: after)
    }

    /// The balance laid out like the rows below: a verdict dot, a label, the size at the trailing
    /// edge, then the sum.
    private func ledger(_ balance: Balance) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if balance.safe > 0 {
                ledgerRow(.reclaimable, "Safe to clean", balance.safe)
            }
            if balance.insideDocker > 0 {
                if balance.safe > 0 {
                    ledgerRow(nil, "plus inside Docker's disk", balance.insideDocker).foregroundStyle(Theme.dim)
                } else {
                    ledgerRow(.reclaimable, "Safe to clean inside Docker's disk", balance.insideDocker)
                }
            }
            if balance.review > 0 {
                ledgerRow(.review, "To review", balance.review)
            }
            if let after = balance.after {
                Theme.line.frame(height: 1).padding(.vertical, 3)
                afterRow(after)
            }
        }
        .padding(.top, 2)
    }

    /// With no verdict the dot's place stays empty, so the label lines up with the rows above it.
    private func ledgerRow(_ verdict: Verdict?, _ label: String, _ bytes: Int64) -> some View {
        HStack(spacing: 8) {
            if let verdict { Dot(verdict: verdict) } else { Color.clear.frame(width: 7, height: 7) }
            Text(label)
            Spacer(minLength: 8)
            Text(formatBytes(bytes)).font(.system(size: 13)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    /// Where Clean safe leaves this machine against its limit; shown only while it is under it now.
    private func afterRow(_ after: Int64) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("After Clean safe").font(.system(size: 13, weight: .semibold))
            Text("\(machine.isLow(after) ? "still under" : "above") your \(machine.alertBelowGB) GB limit")
                .foregroundStyle(Theme.dim)
            Spacer(minLength: 8)
            Text(gigabytes(after)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(machine.isCritical(after) ? Theme.red : machine.isLow(after) ? Theme.amber : .white)
        .accessibilityElement(children: .combine)
    }

    /// What Clean safe will run, then how far it has got: one line per row, in the order they run, with
    /// the commands a click away before it starts. Scrolls past a few hundred points so a long batch
    /// cannot push the list off screen.
    @ViewBuilder
    private var safeChecklist: some View {
        let batch = machine.batch
        let pending = checklistPending ? toClean.map { Batch.Item(finding: $0) } : []
        let items = batch?.items ?? pending
        let withCommands = showingCommands
        let spacing = checklistSpacing
        let capped = checklistHeight > Self.checklistCap
        if !items.isEmpty {
            Theme.line.frame(height: 1).padding(.top, 4).padding(.bottom, 1)
            if checklistPending && offersScope { scopePicker }
            if checklistPending, let leftOut = machine.leftOutSummary(includingReview: includesReview) {
                Text(leftOut)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Self.checklistInset)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: spacing) {
                        ForEach(items) { item in
                            checklistRow(item, showingCommand: withCommands)
                                .onGeometryChange(for: CGFloat.self) {
                                    $0.size.height
                                } action: {
                                    entryHeights[item.id] = $0
                                }
                        }
                    }
                    // So the cap never cuts a command flush.
                    .padding(.bottom, withCommands ? 6 : 0)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        checklistHeight = $0
                    }
                }
                .frame(height: capped ? wholeEntriesHeight(items, spacing: spacing) : checklistHeight)
                .scrollIndicators(capped ? .visible : .never)
                // The cut reads as an edge, so a row half out of view does not look like a drawing error.
                .overlay(alignment: .bottom) {
                    if capped { Theme.line.frame(height: 1) }
                }
                // ↑ and ↓ while it waits for Run, entry by entry.
                .onChange(of: checklistEntry) { _, entry in
                    if items.indices.contains(entry) { proxy.scrollTo(items[entry].id, anchor: .top) }
                }
            }
            // Live through the run too, so the block keeps its shape and nothing moves under the pointer.
            Button(showingCommands ? "Hide the commands" : items.count == 1 ? "Show the command" : "Show the \(items.count) commands") {
                showingCommands.toggle()
            }
            .buttonStyle(TextButtonStyle())
            .foregroundStyle(Theme.dim)
            .help("Space shows or hides the commands")
            .accessibilityHint("Space")
            .padding(.leading, Self.checklistInset - 6)
            .padding(.vertical, -5)
            // The cap's rule already separates it from a cut list; an uncut one needs the air.
            .padding(.top, capped ? 0 : 4)
        }
    }

    private static let checklistCap: CGFloat = 240

    private var checklistSpacing: CGFloat { showingCommands ? 8 : 3 }

    /// The last entry ↑ and ↓ can scroll to the top: past it the list is already at its end, and a press
    /// would move nothing. Entries are measured in the same pass that lays them out.
    private func lastChecklistEntry(_ items: [Batch.Item]) -> Int {
        let spacing = checklistSpacing
        let viewport = checklistHeight > Self.checklistCap ? wholeEntriesHeight(items, spacing: spacing) : checklistHeight
        var tail: CGFloat = 0
        var first = items.count
        for item in items.reversed() {
            guard let height = entryHeights[item.id] else { break }
            let next = tail == 0 ? height : tail + spacing + height
            if next > viewport { break }
            tail = next
            first -= 1
        }
        return min(first, max(items.count - 1, 0))
    }

    /// The most whole entries that fit under the cap, so it never cuts through a line. The first entry
    /// always shows, and the cap itself stands in until entries are measured.
    private func wholeEntriesHeight(_ items: [Batch.Item], spacing: CGFloat) -> CGFloat {
        var height: CGFloat = 0
        for item in items {
            guard let entry = entryHeights[item.id] else { break }
            let next = height == 0 ? entry : height + spacing + entry
            if next > Self.checklistCap && height > 0 { break }
            height = next
        }
        // A little air above the cut's rule, less than the gap to the next entry.
        return height > 0 ? height + 2 : Self.checklistCap
    }
    /// Lines up with the sum's labels, past the dot column.
    private static let checklistInset: CGFloat = 15

    /// A row's title on the left, then its kind, which the word for how it went takes the place of once the
    /// row has run, so the title never re-truncates as words change; on the right its size, which holds
    /// still. A row inside Docker's disk has its
    /// size dim, as the header's "plus inside Docker's disk" figure: it does not free this disk. So does a
    /// row of 0 MB, as in the ledger.
    private func checklistRow(_ item: Batch.Item, showingCommand: Bool) -> some View {
        let outcome: (word: String, color: Color)? =
            switch item.status {
            case .pending: nil
            case .cleaning: ("cleaning", Theme.green)
            case .done: ("done", Theme.green.opacity(0.7))
            case .notDone: ("not done", Theme.red)
            }
        let category = item.finding.category
        let insideDocker = machine.dockerInVM && category == .docker
        let kind = insideDocker ? "inside Docker's disk" : category.singular
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.finding.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    // In the inset's dot column, as in the ledger, so review rows stand apart from safe ones.
                    .overlay(alignment: .leading) {
                        Dot(verdict: item.finding.verdict).offset(x: -Self.checklistInset)
                    }
                    .help(item.finding.fullName)
                    .foregroundStyle(item.status == .done ? Theme.dim : .white)
                    .layoutPriority(1)
                Text(outcome?.word ?? kind)
                    .font(.system(size: 12))
                    .foregroundStyle(outcome?.color ?? Theme.dim)
                    .fixedSize()
                Spacer(minLength: 8)
                Text(formatBytes(item.finding.bytes))
                    .foregroundStyle(outcome == nil && !insideDocker && item.finding.bytes > 0 ? .white : Theme.dim)
                    .monospacedDigit()
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
            if showingCommand, let command = item.finding.cleanup {
                Text(runnableCommand(command, on: machine.host))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.command)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.leading, Self.checklistInset)
    }

    /// Clean safe's checklist is open and waits for Run. Another device's commands go over SSH, so one
    /// that does not answer has nothing to run them on.
    private var checklistPending: Bool {
        confirmingSafe && machine.cleaning.isEmpty && machine.batch == nil && !machine.isUnreachable
    }

    /// " on Name" for what runs on another device, so Clean safe names where it acts; This Mac adds nothing.
    private var onDevice: String { machine.host == nil ? "" : " on \(machine.name)" }

    /// Clean safe takes in the review rows that lose nothing: the user picked that scope, or there is
    /// nothing safe, so review is all it could run.
    private var includesReview: Bool { monitor.cleanIncludesReview || machine.safeToClean.isEmpty }

    /// What Clean safe runs in its current scope.
    private var toClean: [Finding] { machine.toClean(includingReview: includesReview) }

    /// Review rows are in what it runs, so it is named Clean all and its words turn amber.
    private var cleansReview: Bool { toClean.contains { $0.verdict == .review } }

    private var cleanSafeTitle: String { cleansReview ? "Clean all" : "Clean safe" }

    /// The scope is a choice only when both safe rows and review rows that lose nothing are there.
    private var offersScope: Bool {
        !machine.safeToClean.isEmpty && machine.toClean(includingReview: true).contains { $0.verdict == .review }
    }

    /// Safe or Safe + review, at the top of the checklist. The pick is remembered, so Clean safe then Run
    /// cleans both from then on.
    private var scopePicker: some View {
        Picker(
            "Clean",
            selection: Binding(get: { monitor.cleanIncludesReview }, set: { monitor.cleanIncludesReview = $0 })
        ) {
            Text("Safe").tag(false)
            Text("Safe + review").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help("Review rows whose command loses data are never included; run those from their row")
        .padding(.leading, Self.checklistInset)
        .padding(.vertical, 2)
        // ↑ and ↓ scroll entries from the top again, as the list just changed.
        .onChange(of: monitor.cleanIncludesReview) { checklistEntry = 0 }
    }

    private var canStartCleanSafe: Bool {
        !confirmingSafe && !toClean.isEmpty && machine.cleaning.isEmpty && machine.batch == nil
            && !machine.isUnreachable
    }

    /// Opens Clean safe's checklist; Run there starts it. The button and the gear menu share this.
    private func startCleanSafe() {
        confirming = nil
        confirmingSafe = true
        checklistEntry = 0
    }

    @ViewBuilder
    private var cleanSafeButton: some View {
        if canStartCleanSafe {
            Button(cleanSafeTitle, action: startCleanSafe)
                .buttonStyle(TextButtonStyle())
                .foregroundStyle(cleansReview ? Theme.amber : Theme.green)
                // ⇧⌘C, then Return: Clean safe without the pointer.
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .help("Lists what it will run first (⇧⌘C)")
                .accessibilityHint("Lists the \(toClean.count) cleanups it will run\(onDevice), then asks. Shift-Command-C")
                .accessibilityFocused($cleanSafeFocused)
                .padding(.vertical, -5)
                .padding(.trailing, -6)
        }
    }

    /// Run and Cancel at the checklist's inset, like a row's panel, with how many it will run beside them.
    /// Once running, Stop and how far it has got take exactly their place, so nothing moves.
    @ViewBuilder
    private var cleanSafeConfirm: some View {
        let count = toClean.count
        if let batch = machine.batch {
            checklistActions(trailing: "\(min(batch.finished + 1, batch.items.count)) of \(batch.items.count)") {
                // No Esc: a stray key must never interrupt a run.
                // Not disabled once pressed: a disabled button would dim its own words.
                Button(batch.stopping ? "Stopping after this one" : "Stop after this one") {
                    // A double-click on Run lands here as its second click.
                    // Only a mouse press can be that second click; ⌘. always stops.
                    let sinceRun = runPressedAt.map { Date().timeIntervalSince($0) } ?? .infinity
                    let eventType = NSApp.currentEvent?.type
                    let byKey = eventType == .keyDown || eventType == .keyUp
                    guard !batch.stopping, byKey || sinceRun > NSEvent.doubleClickInterval else { return }
                    machine.stopCleanSafe()
                }
                .foregroundStyle(batch.stopping ? Theme.dim : .white)
                .keyboardShortcut(".", modifiers: .command)
                .help("Stops once the row running now is done (⌘.)")
                .accessibilityHint("Command-period")
                .accessibilityFocused($stopFocused)
            }
            // As Run's place was, so VoiceOver follows Clean safe from Run to Stop.
            .onAppear { stopFocused = true }
        } else if checklistPending && count > 0 {
            checklistActions(trailing: count == 1 ? "Runs 1\(onDevice)" : "Runs \(count)\(onDevice), one at a time") {
                Button {
                    confirmingSafe = false
                    runPressedAt = .now
                    let includingReview = includesReview
                    Task { await machine.cleanSafe(includingReview: includingReview) }
                } label: {
                    Text("Run \(Image(systemName: "return"))")
                }
                .foregroundStyle(cleansReview ? Theme.amber : Theme.green)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("Run all \(count) \(cleansReview ? "" : "safe ")cleanups\(onDevice)")
                .accessibilityFocused($checklistRunFocused)
                Button("Cancel") {
                    confirmingSafe = false
                    // Once Clean safe is back, so it exists to take focus.
                    DispatchQueue.main.async { cleanSafeFocused = true }
                }
                .keyboardShortcut(.cancelAction)
            }
            // As a row's panel does, so VoiceOver lands on Run when Clean safe is pressed.
            .onAppear { checklistRunFocused = true }
        }
    }

    /// The checklist's buttons at its inset, with a dim note at the trailing edge.
    private func checklistActions<Buttons: View>(trailing: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: 0) {
            buttons()
            Spacer(minLength: 8)
            Text(trailing).foregroundStyle(Theme.dim).monospacedDigit()
        }
        .buttonStyle(TextButtonStyle())
        .padding(.leading, Self.checklistInset - 6)
        .padding(.vertical, -5)
    }

    // MARK: Devices

    /// Past this many machines the tabs would be too narrow for free space, so the strip becomes a
    /// picker: one line and a menu.
    private static let tabLimit = 4

    /// Tabs while every name fits its equal-width tab whole, else the picker, which shows the full name:
    /// three hosts that truncate to the same "build…e.com" cannot be told apart.
    @ViewBuilder
    private var deviceStrip: some View {
        if monitor.machines.count > Self.tabLimit {
            devicePicker
        } else {
            ViewThatFits(in: .horizontal) {
                deviceTabs
                devicePicker
            }
        }
    }

    /// Equal-width cells whose ideal width is the widest cell times the count, so `ViewThatFits` takes the
    /// tabs only when the widest label fits in a share of the row.
    private struct EqualWidthRow: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            let ideal = (sizes.map(\.width).max() ?? 0) * CGFloat(subviews.count)
            return CGSize(width: proposal.width ?? ideal, height: sizes.map(\.height).max() ?? 0)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let width = bounds.width / CGFloat(max(subviews.count, 1))
            for (index, subview) in subviews.enumerated() {
                subview.place(
                    at: CGPoint(x: bounds.minX + width * CGFloat(index), y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            }
        }
    }

    /// One cell per machine, each with its free space. ⌘1 to ⌘9 pick them in order.
    private var deviceTabs: some View {
        EqualWidthRow {
            ForEach(Array(monitor.machines.enumerated()), id: \.element.id) { index, device in
                let on = device.id == machine.id
                Button {
                    select(device)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name).font(.system(size: 12, weight: .semibold))
                        Text(device.shortStatus).foregroundStyle(device.statusColor).monospacedDigit()
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(on ? Theme.panel : .clear)
                    .overlay(alignment: .bottom) {
                        if on { Rectangle().fill(.white).frame(height: 1) }
                    }
                    .overlay(alignment: .leading) {
                        if index > 0 { Theme.line.frame(width: 1) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(Self.shortcut(index))
                .help(index < 9 ? "\(device.name), ⌘\(index + 1)" : device.name)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityLabel("\(device.name), \(device.statusInWords)")
                .accessibilityHint(index < 9 ? "Command-\(index + 1)" : "")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The machine shown, then what needs attention across all of them. Clicking opens a menu of every
    /// machine; ⌘1 to ⌘9 still pick them while it is closed.
    private var devicePicker: some View {
        Button(action: showMachineMenu) {
            // A long name costs the count its place first, then wraps to a second line rather than being clipped.
            ViewThatFits(in: .horizontal) {
                pickerLine(withCount: true)
                pickerLine(withCount: false)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            pickerFrame = $0
        }
        .background {
            ZStack {
                ForEach(Array(monitor.machines.prefix(9).enumerated()), id: \.element.id) { index, device in
                    Button("") { select(device) }.keyboardShortcut(Self.shortcut(index))
                }
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
        .accessibilityLabel(
            "\(machine.name), \(machine.statusInWords). "
                + summaryParts.map(\.text).joined(separator: ", ")
        )
        .accessibilityHint("Opens a menu of every machine")
    }

    private func pickerLine(withCount: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(machine.name).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 8)
            machineSummary(withCount: withCount).lineLimit(1).monospacedDigit().fixedSize()
        }
    }

    /// "2 low · 2 unreachable · 6 machines", each count in words so it does not rest on its color.
    private var summaryParts: [(text: String, color: Color)] {
        let low = monitor.machines.filter { !$0.isUnreachable && $0.isLow }.count
        let unreachable = monitor.machines.filter(\.isUnreachable).count
        return [
            low > 0 ? ("\(low) low", Theme.amber) : nil,
            unreachable > 0 ? ("\(unreachable) unreachable", Theme.red) : nil,
            ("\(monitor.machines.count) machines", Theme.dim),
        ].compactMap { $0 }
    }

    /// Without the count, the machines total (always last) is left off.
    private func machineSummary(withCount: Bool) -> Text {
        let parts = (withCount ? summaryParts : Array(summaryParts.dropLast())).map { Text($0.text).foregroundStyle($0.color) }
        guard let first = parts.first else { return Text("") }
        return parts.dropFirst().reduce(first) { Text("\($0)\(Text(" · ").foregroundStyle(Theme.dim))\($1)") }
    }

    /// A native menu, each machine with its free space on the trailing edge and its ⌘ shortcut. Opened by
    /// the pointer it has the machine shown checked and under it; opened by key (or VoiceOver) it drops
    /// from the picker line, since the pointer may be anywhere.
    private func showMachineMenu() {
        let font = NSFont.menuFont(ofSize: 0)
        let rows = monitor.machines.map { ($0, $0.statusInWords) }
        let width = { (text: String) in (text as NSString).size(withAttributes: [.font: font]).width }
        let column = (rows.map { width($0.0.name) + 32 + width($0.1) }.max() ?? 0).rounded(.up)
        let tabs = NSMutableParagraphStyle()
        tabs.tabStops = [NSTextTab(textAlignment: .right, location: column)]

        let menu = NSMenu()
        for (index, (device, status)) in rows.enumerated() {
            let title = NSMutableAttributedString(string: device.name + "\t", attributes: [.font: font, .paragraphStyle: tabs])
            title.append(
                NSAttributedString(
                    string: status,
                    attributes: [
                        .font: font, .paragraphStyle: tabs, .foregroundColor: Self.menuStatusColor(device),
                    ]))
            let item = ClosureMenuItem(title: device.name, keyEquivalent: index < 9 ? "\(index + 1)" : "") { select(device) }
            item.attributedTitle = title
            item.state = device.id == machine.id ? .on : .off
            menu.addItem(item)
        }
        let byMouse = NSApp.currentEvent.map { Self.mouseEvents.contains($0.type) } ?? false
        if !byMouse, let window = NSApp.keyWindow {
            // Window coordinates run down from the window's top; screen ones run up.
            let below = NSPoint(x: window.frame.minX + pickerFrame.minX, y: window.frame.maxY - pickerFrame.maxY)
            menu.popUp(positioning: nil, at: below, in: nil)
        } else {
            menu.popUp(positioning: menu.items.first { $0.state == .on }, at: NSEvent.mouseLocation, in: nil)
        }
    }

    private static let mouseEvents: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]

    private static func shortcut(_ index: Int) -> KeyboardShortcut? {
        index < 9 ? KeyboardShortcut(KeyEquivalent(Character("\(index + 1)"))) : nil
    }

    /// The menu's status color: `Machine.statusColor`, with the menu's own grey where nothing is wrong.
    private static func menuStatusColor(_ device: Machine) -> NSColor {
        device.isUnreachable || device.isCritical || device.isLow ? NSColor(device.statusColor) : .secondaryLabelColor
    }

    /// Open panels, hover and expanded sections belong to the device they were opened on.
    private func select(_ device: Machine) {
        guard device.id != monitor.selectedID else { return }
        monitor.selectedID = device.id
        hovered = nil
        lastIndex = nil
        confirming = nil
        confirmingSafe = false
        entryHeights.removeAll()
        expanded = []
        showingKept = []
    }

    /// How far the first scan has got, by the scanners that finished. They run side by side, so there is
    /// no honest percentage, only which are done. A device's scan is one call, so it never gets past
    /// the first line.
    private var firstScanProgress: String {
        let all = HoarderCore.Category.allCases
        let done = all.filter(machine.scanned.contains), left = all.filter { !machine.scanned.contains($0) }
        guard !done.isEmpty, !left.isEmpty else { return "The first scan takes about a minute" }
        return "Checked \(listed(done.map(\.inSentence))), still checking \(listed(left.map(\.inSentence)))"
    }

    /// The limit is left out when the sum's last line already states it. An unreachable device names
    /// itself, since there is no free space to state.
    private func heading(_ balance: Balance?) -> String {
        if machine.isUnreachable { return "\(machine.name) is unreachable" }
        guard let disk = machine.disk else { return "Free space unknown" }
        return freeSpace(
            disk.free, limitGB: machine.alertBelowGB, low: machine.isLow && balance?.after == nil,
            critical: machine.isCritical)
    }

    // MARK: Sections

    /// In `Machine.sectionOrder`: most safe to clean first, Docker last, held still while cleaning.
    private func sections(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(machine.sectionOrder(report), id: \.self) { category in
                section(report, category, report.total(.reclaimable, in: category) + report.total(.review, in: category))
            }
        }
    }

    /// One section's rows as the list shows them, shared with keyboard navigation so the arrow keys
    /// move through exactly what is on screen.
    private struct SectionRows {
        let category: HoarderCore.Category
        let actionable: [Finding]
        let kept: [Finding]
        /// The first few rows, always shown.
        let visible: [Finding]
        /// The rows "N more" opens beneath its line, once it is open.
        let revealed: [Finding]
        /// Kept rows on screen: a lone one always, several once their group is open.
        let keptShown: [Finding]

        /// The "N more" line, when the section has rows past the first few.
        var moreID: String? { actionable.count > PopoverView.visibleRows ? PopoverView.moreID(category) : nil }
        /// The "N in use" line, when several rows are kept.
        var keptID: String? { kept.count > 1 ? PopoverView.keptID(category) : nil }

        /// What the arrow keys visit, in the order the section shows it: the two lines are stops too.
        var keyOrder: [String] {
            visible.map(\.id) + [moreID].compactMap { $0 } + revealed.map(\.id) + [keptID].compactMap { $0 }
                + keptShown.map(\.id)
        }
    }

    private func rows(_ report: Report, _ category: HoarderCore.Category) -> SectionRows {
        let rows = report.findings.filter { $0.category == category }
        // A row refused since the popover opened keeps its place, even once judged in use.
        let staysInList = machine.isListed
        let actionable = rows.filter(staysInList)
        let kept = rows.filter { !staysInList($0) }
        let revealed = expanded.contains(category) ? Array(actionable.dropFirst(Self.visibleRows)) : []
        let keptShown = kept.count == 1 || keptOpen(category) ? kept : []
        return SectionRows(
            category: category, actionable: actionable, kept: kept, visible: Array(actionable.prefix(Self.visibleRows)),
            revealed: revealed, keptShown: keptShown)
    }

    /// Every stop on screen, top to bottom, for the arrow keys.
    private func rowsOnScreen(_ report: Report) -> [String] {
        machine.sectionOrder(report).flatMap { rows(report, $0).keyOrder }
    }

    @ViewBuilder
    private func section(_ report: Report, _ category: HoarderCore.Category, _ bytes: Int64) -> some View {
        let shown = rows(report, category)
        let actionable = shown.actionable, kept = shown.kept
        let isExpanded = expanded.contains(category)
        let hidden = actionable.dropFirst(Self.visibleRows)
        let hiddenBytes = hidden.reduce(0) { $0 + $1.bytes }
        let moreLabel = "\(isExpanded ? "Hide " : "")\(hidden.count) more"

        HStack {
            Text(category.label).font(.system(size: 13, weight: .semibold))
            Spacer()
            if bytes > 0 {
                Text(formatBytes(bytes)).foregroundStyle(Theme.dim).monospacedDigit()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 3)
        .accessibilityAddTraits(.isHeader)

        ForEach(shown.visible) { row($0) }

        if let moreID = shown.moreID {
            Button {
                toggleMore(category, in: actionable)
            } label: {
                HStack {
                    Text(moreLabel)
                    Spacer()
                    Text(formatBytes(hiddenBytes)).monospacedDigit()
                }
            }
            .buttonStyle(TextButtonStyle())
            .foregroundStyle(Theme.dim)
            .padding(.leading, FindingRow.textInset - 6)
            .padding(.trailing, 6)
            .keyboardStop(moreID, hovered: hovered, keyboard: keyboardRow)
            .accessibilityLabel("\(moreLabel) in \(category.label), \(formatBytes(hiddenBytes))")
            .accessibilityHint(isExpanded ? "Hides them" : "Shows them")
        }

        ForEach(shown.revealed) { row($0) }

        if let keptID = shown.keptID { keptSummary(report, category, id: keptID, count: kept.count) }
        ForEach(shown.keptShown) { row($0) }
    }

    /// "N more" and "Hide N more": a click or Return.
    private func toggleMore(_ category: HoarderCore.Category, in actionable: [Finding]) {
        if expanded.contains(category) {
            expanded.remove(category)
            let shown = Set(actionable.prefix(Self.visibleRows).map(\.id))
            if let confirming, !shown.contains(confirming), actionable.contains(where: { $0.id == confirming }) {
                self.confirming = nil
            }
        } else {
            expanded.insert(category)
        }
    }

    /// In-use groups start open when nothing is safe or to review, so the header's "the rows below are in
    /// use" is true; `showingKept` then records the user's flip from that.
    private func keptOpen(_ category: HoarderCore.Category) -> Bool {
        showingKept.contains(category) != (balance == nil)
    }

    /// "N in use" and "Hide N in use": a click or Return.
    private func toggleKept(_ category: HoarderCore.Category) {
        if showingKept.contains(category) { showingKept.remove(category) } else { showingKept.insert(category) }
    }

    nonisolated private static func moreID(_ category: HoarderCore.Category) -> String { "more-\(category.rawValue)" }
    nonisolated private static func keptID(_ category: HoarderCore.Category) -> String { "kept-\(category.rawValue)" }

    /// Why this row's Run does not work right now, which its panel says in place of Run. The row that is
    /// itself cleaning has none: it shows "cleaning" instead.
    private func unavailableReason(for finding: Finding) -> String? {
        if machine.isUnreachable { return "Unreachable, so nothing can run" }
        if machine.batch != nil { return "Clean safe is running" }
        let otherCleaning = machine.cleaning.keys.contains { $0 != finding.id }
        return otherCleaning ? "Another cleanup is running" : nil
    }

    private func row(_ finding: Finding) -> some View {
        FindingRow(
            finding: finding,
            host: machine.host,
            onDevice: onDevice,
            openInUseSettings: machine.host == nil ? { showSettings(.inUse) } : nil,
            dockerInVM: machine.dockerInVM,
            hovered: hovered == finding.id,
            keyboardFocused: keyboardRow == finding.id,
            confirming: confirming == finding.id,
            cleaning: machine.cleaning[finding.id] != nil,
            rechecking: machine.rechecking.contains(finding.id),
            failure: machine.failures[finding.id],
            unavailable: unavailableReason(for: finding),
            focus: $focusedRow,
            onActivate: { toggle(finding) },
            onRun: { run(finding) },
            onCancel: { confirming = nil }
        )
        .id(finding.id)
        .onHover { inside in
            // The pointer takes over from the arrow keys, so only one highlight shows, but only a pointer
            // that moved: a row scrolled under a still one enters without it.
            if inside {
                guard NSEvent.mouseLocation != keyMoveLocation else { return }
                hovered = finding.id
                keyboardRow = nil
                lastIndex = nil
                keyMoveLocation = nil
            } else if hovered == finding.id {
                hovered = nil
            }
        }
    }

    /// Runs a row's cleanup. Its panel held VoiceOver focus and is gone, so focus moves to the row now at
    /// its place (the one above when it was last), or back to the row when the command failed and it stayed.
    private func run(_ finding: Finding) {
        confirming = nil
        let before = machine.report.map(findingsOnScreen) ?? []
        Task {
            await machine.clean(finding)
            let after = machine.report.map(findingsOnScreen) ?? []
            let target =
                after.contains(finding.id)
                ? finding.id
                : before.firstIndex(of: finding.id).flatMap { after.isEmpty ? nil : after[min($0, after.count - 1)] }
            // Once the list has redrawn without the row, so the target exists to take focus.
            DispatchQueue.main.async { focusedRow = target }
        }
    }

    /// The findings among `rowsOnScreen`, top to bottom.
    private func findingsOnScreen(_ report: Report) -> [Finding.ID] {
        let ids = Set(report.findings.map(\.id))
        return rowsOnScreen(report).filter(ids.contains)
    }

    /// Opens a row's panel, or closes it if it is the one open: a click or Return.
    private func toggle(_ finding: Finding) {
        if confirming == finding.id { confirming = nil } else { open(finding) }
    }

    private func open(_ finding: Finding) {
        confirming = finding.id
        confirmingSafe = false
        confirmedAs = Self.signature(finding)
        revealPending = true
    }

    /// The header's refusal line: opens the row it is about, in its section if that has it folded away.
    private func showFailedRow() {
        guard let report = machine.report, let id = machine.lastFailedID,
            let finding = report.findings.first(where: { $0.id == id })
        else { return }
        let section = rows(report, finding.category)
        if !(section.visible + section.revealed + section.keptShown).contains(where: { $0.id == id }) {
            if section.actionable.contains(where: { $0.id == id }) {
                expanded.insert(finding.category)
            } else {
                showingKept.insert(finding.category)
            }
        }
        open(finding)
    }

    /// ↑ and ↓ move the highlight through the stops on screen, from the open or highlighted row, and
    /// close any open panel on the way. While Clean safe's checklist waits for Run they scroll it entry by
    /// entry instead, with no highlight. A row that left the list (Run cleaned it) vacates its slot, so
    /// the next press lands on the stop that took its place or the one above, not back at the top.
    private func move(_ step: Int) -> KeyPress.Result {
        if checklistPending {
            let items = toClean.map { Batch.Item(finding: $0) }
            checklistEntry = min(max(checklistEntry + step, 0), lastChecklistEntry(items))
            return .handled
        }
        guard let report = machine.report else { return .ignored }
        let ids = rowsOnScreen(report)
        guard !ids.isEmpty else { return .ignored }
        let clamped = { min(max($0, 0), ids.count - 1) }
        let next =
            if let from = (hovered ?? confirming).flatMap(ids.firstIndex(of:)) {
                clamped(from + step)
            } else if let lastIndex {
                clamped(step > 0 ? lastIndex : lastIndex - 1)
            } else {
                step > 0 ? 0 : ids.count - 1
            }
        confirming = nil
        confirmingSafe = false
        hovered = ids[next]
        keyboardRow = ids[next]
        lastIndex = next
        keyMoveLocation = NSEvent.mouseLocation
        return .handled
    }

    /// Return opens the highlighted row, or toggles the "N more" or "N in use" line. Once a panel is open
    /// its Run answers Return, so this only handles the first press.
    private func openHighlighted() -> KeyPress.Result {
        guard confirming == nil, !confirmingSafe, let id = hovered, let report = machine.report else { return .ignored }
        for category in HoarderCore.Category.allCases {
            if id == Self.moreID(category) {
                toggleMore(category, in: rows(report, category).actionable)
                return .handled
            }
            if id == Self.keptID(category) {
                toggleKept(category)
                return .handled
            }
        }
        guard let finding = report.findings.first(where: { $0.id == id }) else { return .ignored }
        toggle(finding)
        return .handled
    }

    private static func signature(_ finding: Finding) -> String {
        "\(finding.verdict.rawValue)|\(finding.cleanup ?? "")"
    }

    /// What "N in use" adds up to. Docker's VM disk (a kept Docker row with no command) holds the volumes
    /// listed with it, so counting both would count them twice; the row still shows its own size.
    private func keptTotal(_ report: Report, _ category: HoarderCore.Category) -> Int64 {
        let total = report.total(.keep, in: category)
        guard category == .docker else { return total }
        return total
            - report.findings.filter { $0.category == .docker && $0.verdict == .keep && $0.cleanup == nil }
            .reduce(0) { $0 + $1.bytes }
    }

    /// "5 in use" with their total; "Hide 5 in use" once open. Clicking lists them, each with why it is kept.
    private func keptSummary(_ report: Report, _ category: HoarderCore.Category, id: String, count: Int) -> some View {
        let showing = keptOpen(category)
        let label = "\(showing ? "Hide " : "")\(count) in use"
        let total = formatBytes(keptTotal(report, category))
        return Button {
            toggleKept(category)
        } label: {
            HStack(spacing: 8) {
                Text(label).lineLimit(1)
                Spacer()
                Text(total).monospacedDigit()
            }
            .foregroundStyle(Theme.dim)
            .padding(.leading, FindingRow.textInset)
            .padding(.trailing, 12)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardStop(id, hovered: hovered, keyboard: keyboardRow)
        .accessibilityLabel("\(label) in \(category.label), \(total)")
        .accessibilityHint(showing ? "Hides them" : "Lists them with why each is kept")
    }

    // MARK: Footer

    /// Only once an alert was sent: before that there is nothing to snooze. An unreachable device's free
    /// space is its last figure, not a reading, so there is nothing to snooze either.
    private var canSnooze: Bool {
        !machine.isUnreachable && machine.isLow && machine.alertState.alerted && !machine.alertState.isSnoozed() && !monitor.notificationsOff
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Group {
                if isWindowKey {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(scannedLabel(now: context.date))
                    }
                } else {
                    Text(scannedLabel(now: .now))
                }
            }
            .foregroundStyle(Theme.dim)
            .lineLimit(1)
            .padding(.leading, 6)
            Spacer(minLength: 8)
            if canSnooze {
                Button("Snooze 1 day", action: snooze)
                    .keyboardShortcut("s")
                    .help("Snooze the low-disk alert for 1 day (⌘S)")
                    .accessibilityLabel("Snooze low-disk alert for 1 day")
                    .accessibilityInputLabels(["Snooze"])
            }
            // "Scanning" takes Rescan's slot, so nothing slides under the cursor.
            ZStack {
                Button("Rescan", action: rescan)
                    .keyboardShortcut("r")
                    .help("Rescan (⌘R)")
                    .opacity(machine.scanning ? 0 : 1)
                    .disabled(machine.scanning)
                    .accessibilityHidden(machine.scanning)
                Text("Scanning")
                    .foregroundStyle(Theme.dim)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .opacity(machine.scanning ? 1 : 0)
                    .accessibilityHidden(!machine.scanning)
            }
            Menu {
                // The popover's actions with their shortcuts, where a Mac user looks for them.
                Button("\(cleanSafeTitle)…", action: startCleanSafe)
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(!canStartCleanSafe)
                Button("Rescan", action: rescan)
                    .keyboardShortcut("r")
                    .disabled(machine.scanning)
                Button("Snooze 1 day", action: snooze)
                    .keyboardShortcut("s")
                    .disabled(!canSnooze)
                Divider()
                Button("Settings…") { showSettings(machineSettingsPage) }
                    .keyboardShortcut(",")
                Divider()
                // Quitting mid-cleanup would drop a run part way, with nothing to say where it stopped.
                Button("Quit Hoarder") { NSApplication.shared.terminate(nil) }
                    .disabled(monitor.machines.contains { $0.batch != nil || !$0.cleaning.isEmpty })
            } label: {
                Image(systemName: "gearshape")
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
            .accessibilityHint("Clean safe, Rescan, Snooze, Settings and Quit")
        }
        .buttonStyle(TextButtonStyle())
        .font(.system(size: 12))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    private static func snoozedLine(until date: Date) -> String {
        let day = Calendar.current.isDateInToday(date) ? "today" : "tomorrow"
        return "Alert snoozed until \(date.formatted(date: .omitted, time: .shortened)) \(day)"
    }

    /// The status line appears or goes without moving focus, so VoiceOver is told what changed.
    private func snooze() {
        machine.snooze()
        let line = machine.alertState.snoozedUntil.map(Self.snoozedLine(until:)) ?? "Alert snoozed"
        AccessibilityNotification.Announcement(line).post()
    }

    private func unsnooze() {
        machine.unsnooze()
        AccessibilityNotification.Announcement("Alert on again").post()
    }

    /// Rescan by button or ⌘R; the announcement tells VoiceOver it started, since "Scanning" only swaps in.
    private func rescan() {
        AccessibilityNotification.Announcement("Rescanning \(machine.name)").post()
        Task { await monitor.scan() }
    }

    /// On a device, Settings opens on that device's page; This Mac has none, so it opens where it last was.
    private var machineSettingsPage: SettingsView.Page? { machine.host == nil ? nil : .machine(machine.id) }

    /// A menu bar app is never frontmost, so the window would open behind the others.
    private func showSettings(_ page: SettingsView.Page?) {
        monitor.settingsTarget = page
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    private func scannedLabel(now: Date) -> String {
        machine.report.map { "Scanned \(ago($0.scannedAt, now: now))" } ?? ""
    }
}

extension View {
    /// The arrow keys' highlight: a ring, since the hover tone alone is too faint to find (1.1:1 on black).
    fileprivate func keyboardRing(_ on: Bool) -> some View {
        overlay {
            if on { Rectangle().strokeBorder(Theme.dim, lineWidth: 1) }
        }
    }

    /// A line the arrow keys stop at that is not a finding: the same tone and ring a row gets.
    fileprivate func keyboardStop(_ id: String, hovered: String?, keyboard: String?) -> some View {
        background(hovered == id ? Theme.hover : .clear).keyboardRing(keyboard == id).id(id)
    }
}

/// Reclaimable is a filled dot, review a ring, keep a small dim dot: the shape carries the verdict too.
struct Dot: View {
    let verdict: Verdict

    var body: some View {
        Group {
            switch verdict {
            case .reclaimable: Circle().fill(Theme.green)
            case .review: Circle().strokeBorder(Theme.amber, lineWidth: 1.6)
            case .keep: Circle().fill(Theme.keep).padding(1)
            }
        }
        .frame(width: 7, height: 7)
        .accessibilityHidden(true)
    }
}

/// One finding. Clicking it opens a panel with the full reason, and for a row with a command the exact
/// command and Run; hover shows "Clean" on those that can run now. Kept rows can be cleaned too: grey when nothing
/// is lost, red with the finding's warning when the command loses data (uncommitted changes, a lock, a
/// volume's contents).
struct FindingRow: View {
    /// Where row text starts: horizontal padding, dot, spacing. Lines below the title align to it.
    static let textInset: CGFloat = 12 + 7 + 8
    private static let commandCap: CGFloat = 120

    let finding: Finding
    /// The device the command runs on over SSH; nil for this Mac.
    let host: String?
    /// " on Name" after a spoken Run on another device, empty for this Mac.
    let onDevice: String
    /// Opens Settings on the In use page; only this Mac's rows have one, since another device's rules live on its page.
    let openInUseSettings: (() -> Void)?
    let dockerInVM: Bool
    let hovered: Bool
    /// The arrow keys put the highlight here; it gets a ring, since the hover tone alone is too faint
    /// to find (1.1:1 on black).
    let keyboardFocused: Bool
    let confirming: Bool
    let cleaning: Bool
    /// Refused on a device and waiting for its rescan; the verdict shown may be out of date.
    let rechecking: Bool
    let failure: Failure?
    /// Why Run cannot work now (the device is down, Clean safe or another row is running); the panel says so in its place.
    let unavailable: String?
    /// VoiceOver focus for the whole list, keyed by row id: closing the panel returns it to this row, and
    /// the list moves it to a neighbour when this row is cleaned away.
    let focus: AccessibilityFocusState<Finding.ID?>.Binding
    let onActivate: () -> Void
    let onRun: () -> Void
    let onCancel: () -> Void

    @AccessibilityFocusState private var panelFocused: Bool
    /// A failed row's panel shows the command's own output, which is otherwise only the tooltip.
    @State private var showingOutput = false

    private var cleanable: Bool { finding.cleanup != nil }
    private var kept: Bool { finding.verdict == .keep }

    private var displayedCommand: String? {
        finding.cleanup.map { runnableCommand($0, on: host) }
    }

    private var actionColor: Color {
        finding.warning != nil ? Theme.red : kept ? Theme.keptTitle : Theme.color(finding.verdict)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: onActivate) { line }
                .buttonStyle(.plain)
                .allowsHitTesting(!cleaning)
                .help("\(finding.title)\n\(finding.detail)")
                .accessibilityLabel("\(finding.title), \(finding.verdict.spoken), \(formatBytes(finding.bytes)), \(finding.detail)")
                .accessibilityValue(cleaning ? "cleaning" : failure.map { "not cleaned, \($0.reason)" } ?? "")
                .accessibilityHint(cleanable ? "Shows the cleanup command" : "Shows where it is")
                .accessibilityFocused(focus, equals: finding.id)

            // The plain reason; the command's own output is on hover, for when the reason is not enough.
            if let failure {
                Text("Not cleaned: \(failure.reason)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .help(failure.output)
                    .accessibilityHidden(true)
                    .padding(.leading, Self.textInset)
                    .padding(.trailing, 12)
                    .padding(.bottom, 4)
            }
            if confirming { panel }
        }
        .background(confirming ? Theme.panel : hovered ? Theme.hover : .clear)
        .keyboardRing(keyboardFocused)
    }

    private var line: some View {
        HStack(alignment: .top, spacing: 8) {
            Dot(verdict: finding.verdict).padding(.top, 5)
            Group {
                if confirming {
                    // Open: the closed two-line layout, the title in full and wrapping, so the reason stays with it.
                    VStack(alignment: .leading, spacing: 1) {
                        title.fixedSize(horizontal: false, vertical: true)
                        reason.fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    // The reason shows whole: beside the title when it fits, otherwise under it.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            title.fixedSize()
                            reason.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            title.lineLimit(1)
                            reason.fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// The title gives way in the middle, so a branch keeps its distinctive end.
    private var title: some View {
        Text(finding.title)
            .foregroundStyle(kept ? Theme.keptTitle : .white)
            .truncationMode(.middle)
    }

    /// While cleaning or checking again, the reason's place says so, and the size stays put.
    private var reason: some View {
        Text(cleaning ? "cleaning" : rechecking ? "checking again" : finding.detail)
            .font(.system(size: 12))
            .foregroundStyle(cleaning ? Theme.color(finding.verdict) : Theme.dim)
    }

    /// The size, or "Clean" on hover over a cleanable row, laid out under the size so the row never
    /// reflows.
    private var trailing: some View {
        let showAction = cleanable && hovered && !confirming && !cleaning && unavailable == nil
        return ZStack(alignment: .trailing) {
            Text(formatBytes(finding.bytes))
                .monospacedDigit()
                .foregroundStyle(cleaning || kept || failure != nil || finding.bytes == 0 ? Theme.dim : .white)
                .opacity(showAction ? 0 : 1)
            if cleanable {
                Text("Clean").foregroundStyle(actionColor).opacity(showAction ? 1 : 0)
            }
        }
        .accessibilityHidden(true)
    }

    /// A command that loses data, or one that already failed, needs ⌘Return: a Return meant to open the
    /// row never runs the first, and repeating a known failure is deliberate.
    private var needsCommandKey: Bool { finding.warning != nil || failure != nil }

    private var runShortcut: KeyboardShortcut {
        needsCommandKey ? KeyboardShortcut(.return, modifiers: .command) : .defaultAction
    }

    /// A row that failed offers the same command again, in so many words.
    private var runWord: String { failure == nil ? "Run" : "Try again" }

    private var runLabel: Text {
        needsCommandKey
            ? Text("\(runWord) \(Image(systemName: "command"))\(Image(systemName: "return"))")
            : Text("\(runWord) \(Image(systemName: "return"))")
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 6) {
            if cleanable, let warning = finding.warning {
                Text(warning)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if cleanable, finding.category == .worktree, finding.cleanup?.contains("worktree remove") == true {
                Text("Removes the folder; the branch and its commits stay")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
            }
            if cleanable, finding.category == .docker, dockerInVM {
                Text("Frees space inside Docker's disk; the Mac's free space may not change at once")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if cleanable, let command = displayedCommand {
                // A many-folder command scrolls in a capped box, so Run stays in view. A hidden copy
                // sizes the box in the same layout pass; the scroll view is laid over it.
                let text = Text(command)
                    .font(.system(size: 11, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                text.hidden()
                    .frame(maxHeight: Self.commandCap, alignment: .top)
                    .overlay {
                        ScrollView { text.foregroundStyle(Theme.command).textSelection(.enabled) }
                    }
            }
            if showingOutput, let failure {
                Text(failure.output.isEmpty ? "The command printed nothing" : failure.output)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if !cleanable {
                // A line of its own: beside Close and Show in Finder it would wrap on a 400pt panel.
                Text("Nothing to run; it shows where the space is")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 0) {
                if cleanable && !cleaning && unavailable == nil {
                    Button(action: onRun) { runLabel }
                        .foregroundStyle(actionColor)
                        .keyboardShortcut(runShortcut)
                        .help(
                            finding.warning != nil
                                ? "Loses data, so Return alone does not run it (⌘Return)"
                                : failure != nil ? "Failed before, so Return alone does not run it again (⌘Return)" : ""
                        )
                        .accessibilityLabel(
                            failure == nil
                                ? "Run cleanup for \(finding.title)\(onDevice)" : "Try cleanup again for \(finding.title)\(onDevice)"
                        )
                        .accessibilityInputLabels(failure == nil ? ["Run", "Run cleanup"] : ["Try again", "Run", "Run cleanup"])
                        .accessibilityHint([finding.warning, needsCommandKey ? "Command-Return" : nil].compactMap { $0 }.joined(separator: " "))
                        .accessibilityFocused($panelFocused)
                    Button("Cancel", action: close)
                        .keyboardShortcut(.cancelAction)
                } else {
                    // Sized like a button, so the line sits where Run would.
                    if cleanable, !cleaning, let unavailable {
                        Text(unavailable).foregroundStyle(Theme.dim).padding(.horizontal, 6).padding(.vertical, 5)
                    }
                    Button("Close", action: close)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityFocused($panelFocused)
                }
                // Orphaned worktrees list folders that are already gone, and another device's paths are not here.
                if host == nil, let first = finding.paths.first, FileManager.default.fileExists(atPath: first) {
                    Button("Show in Finder", action: reveal)
                }
                if host == nil, failure?.reason == KnownState.dockerNotRunning, let open = openDocker() {
                    Button("Open Docker", action: open)
                }
                // Not beside a failure's buttons, which already fill the line.
                if kept, failure == nil, let openInUseSettings {
                    Button("In use settings", action: openInUseSettings)
                }
                if failure != nil {
                    Button(showingOutput ? "Hide output" : "Show output") { showingOutput.toggle() }
                }
            }
            .buttonStyle(TextButtonStyle())
            .font(.system(size: 12))
            .padding(.leading, -6)
            .padding(.top, -3)
        }
        .padding(.leading, Self.textInset)
        .padding(.trailing, 12)
        .padding(.bottom, 4)
        .onAppear { panelFocused = true }
    }

    /// VoiceOver goes back to the row only when the user closes its panel, not when opening another
    /// row closes it, so two rows never ask for focus at once.
    private func close() {
        onCancel()
        focus.wrappedValue = finding.id
    }

    private func reveal() {
        // One item: a many-folder row would otherwise open a Finder window per folder.
        guard let first = finding.paths.first else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first)])
    }
}

/// A menu item that runs a closure, for the machine menu built from SwiftUI.
private final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, keyEquivalent: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: keyEquivalent)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Not decoded from a nib") }

    @objc private func fire() { run() }
}

/// Reports the window a view lands in, for telling the popover's own window from Settings.
private struct WindowReader: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Reader(found: found) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Reader: NSView {
        let found: @MainActor (NSWindow) -> Void

        init(found: @escaping @MainActor (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // After the view update that moved it, so setting state here is not a change during an update.
            guard let window else { return }
            DispatchQueue.main.async { [found] in found(window) }
        }
    }
}
