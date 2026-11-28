import AppKit
import HoarderCore
import SwiftUI

/// The Settings window: General, In use, then one page per machine, this Mac first. Every control writes
/// config.json straight away through `Monitor.updateConfig`, so there is no Save, and hand edits to the
/// file still apply within a minute. Whatever is wrong with config.json (it does not parse, a save
/// failed, an unknown key) shows under the page title; a file that does not parse also disables the
/// controls that write it, while the sidebar still browses and Test connection, Open System Settings
/// and Open config.json keep working.
struct SettingsView: View {
    enum Page: Hashable {
        case general
        case inUse
        case machine(Machine.ID)
    }

    let monitor: Monitor
    @State private var page: Page
    /// "Add by name" was pressed and shows its field.
    @State private var addingDevice = false
    @State private var peers: [Tailnet.Peer]?
    /// The tailnet lookup is still running, so a nil `peers` does not yet mean Tailscale is off.
    @State private var loadingPeers = true
    /// The sidebar has keyboard focus, so ↑ and ↓ move between pages.
    @FocusState private var sidebarFocused: Bool

    init(monitor: Monitor, page: Page = .general) {
        self.monitor = monitor
        _page = State(initialValue: page)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 200)
            Theme.line.frame(width: 1)
            ScrollView {
                detail
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            // A new identity per page, so a tall page does not open at the last page's scroll offset.
            .id(page)
        }
        .frame(width: 700, height: 460)
        .background(Color.black)
        .foregroundStyle(.white)
        .font(.system(size: 13))
        .preferredColorScheme(.dark)
        .task {
            peers = await Tailnet.peers()
            loadingPeers = false
        }
        .onChange(of: monitor.settingsTarget, initial: true) { _, target in
            guard let target else { return }
            if case .machine(let id) = target, !monitor.machines.contains(where: { $0.id == id }) {
                // The device went while Settings opened; stay where it was.
            } else {
                page = target
            }
            monitor.settingsTarget = nil
        }
        .onChange(of: monitor.machines.map(\.id)) { _, ids in
            if case .machine(let id) = page, !ids.contains(id) { page = .general }
        }
    }

    // MARK: Sidebar

    /// General and In use stay at the top and the add controls at the bottom; only the machines scroll,
    /// and only when they do not fit.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 1) {
            item(.general, label: "General") { Text("General") }
            item(.inUse, label: "In use") { Text("In use") }
            Text("MACHINES")
                .font(.system(size: 11))
                .kerning(0.5)
                .foregroundStyle(Theme.dim)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 10)
                .padding(.top, 14)
                .padding(.bottom, 3)
            ViewThatFits(in: .vertical) {
                machineList
                ScrollViewReader { proxy in
                    ScrollView { machineList }
                        .onChange(of: page) { _, page in
                            if case .machine(let id) = page { proxy.scrollTo(id) }
                        }
                }
            }
            addDevice.padding(.top, 16)
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        // Only the sidebar's own highlight is off; the controls inside keep their focus rings.
        .focusEffectDisabled(false)
        .focusable()
        .focused($sidebarFocused)
        .focusEffectDisabled()
        .defaultFocus($sidebarFocused, true)
        .onMoveCommand(perform: move)
    }

    private var machineList: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(monitor.machines) { machine in
                item(.machine(machine.id), label: "\(machine.name), \(machine.statusInWords)") {
                    // Wraps rather than truncating: hosts sharing a prefix and suffix would collapse to one
                    // label. The status word keeps its width and the name takes what is left.
                    Text(machine.name).lineLimit(2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    let status = sidebarStatus(machine)
                    Text(status.text)
                        .font(.system(size: 12))
                        .foregroundStyle(status.color)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                .help(machine.host ?? "This Mac")
                .id(machine.id)
            }
        }
    }

    /// Dim "scanning" in place of the figure while a machine with a figure scans, as the device strip does.
    private func sidebarStatus(_ machine: Machine) -> (text: String, color: Color) {
        if !machine.isUnreachable, machine.disk != nil, machine.scanning { return ("scanning", Theme.dim) }
        return (machine.shortStatus, machine.statusColor)
    }

    private func item(_ target: Page, label name: String, @ViewBuilder _ label: () -> some View) -> some View {
        Button {
            page = target
            sidebarFocused = true
        } label: {
            HStack(spacing: 0) { label() }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(page == target ? Theme.panel : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(page == target ? .isSelected : [])
    }

    private func move(_ direction: MoveCommandDirection) {
        let step =
            switch direction {
            case .up: -1
            case .down: 1
            default: 0
            }
        let pages: [Page] = [.general, .inUse] + monitor.machines.map { .machine($0.id) }
        guard step != 0, let index = pages.firstIndex(of: page) else { return }
        page = pages[min(max(index + step, 0), pages.count - 1)]
    }

    /// Tailnet peers that can run hoarder and are not added yet, then typing a name for anything else,
    /// such as a Host from ~/.ssh/config.
    /// Both rows sit at the machine rows' pitch. Adding writes config.json, so with a broken file the menu
    /// is disabled and Add by name shows the refusal under its field.
    private var addDevice: some View {
        VStack(alignment: .leading, spacing: 1) {
            if addingDevice {
                InlineAddField(prompt: "box or box.tailnet.ts.net", label: "Device host name", submit: add) {
                    addingDevice = false
                    sidebarFocused = true
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
            } else {
                let added = Set(monitor.config.devices.map(\.host))
                let offered = (peers ?? []).filter { $0.canScan && !added.contains($0.name) }
                Menu {
                    if loadingPeers {
                        Text("Looking for tailnet devices")
                    } else if peers == nil {
                        Text("Tailscale is not running; use Add by name")
                    } else if offered.isEmpty {
                        Text(
                            peers?.contains(where: \.canScan) == true
                                ? "Every Linux and Mac peer is added" : "No Linux or Mac peers on the tailnet")
                    }
                    ForEach(offered, id: \.name) { peer in
                        Button("\(peer.name)\(peer.online ? "" : " (offline)")") { add(peer.name) }
                    }
                } label: {
                    Text("Add from tailnet").foregroundStyle(Theme.green)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(monitor.configInvalid)
                .padding(.leading, 7)
                .padding(.vertical, 5)
                Button("Add by name") { addingDevice = true }
                    .buttonStyle(TextButtonStyle())
                    .foregroundStyle(monitor.configInvalid ? Theme.dim : Theme.green)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// Opens the added device's page. Returns why the name was refused, for the field to show.
    @discardableResult
    private func add(_ host: String) -> String? {
        let before = Set(monitor.config.devices.map(\.host))
        let reason = monitor.addDevice(host)
        if let added = monitor.config.devices.first(where: { !before.contains($0.host) }) { page = .machine(added.host) }
        return reason
    }

    // MARK: Pages

    /// The title is drawn here, not by each page, so the config banner can sit directly under it.
    private var detail: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = pageTitle { PageTitle(title) }
            ConfigBanner(monitor: monitor)
            pageContent
        }
    }

    private var machine: Machine? {
        guard case .machine(let id) = page else { return nil }
        return monitor.machines.first { $0.id == id }
    }

    private var pageTitle: String? {
        switch page {
        case .general: "General"
        case .inUse: "In use"
        case .machine: machine?.name
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .general:
            GeneralPage(monitor: monitor)
        case .inUse:
            InUsePage(monitor: monitor).disabled(monitor.configInvalid)
        case .machine:
            if let machine {
                MachinePage(monitor: monitor, machine: machine) { page = .general }
                    .id(machine.id)
            }
        }
    }
}

/// What is wrong with config.json, red and selectable, with the way to fix it. A file that does not
/// parse also says what applies meanwhile.
private struct ConfigBanner: View {
    let monitor: Monitor

    var body: some View {
        if let error = monitor.configError {
            VStack(alignment: .leading, spacing: 0) {
                Text(error)
                    .foregroundStyle(Theme.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if monitor.configInvalid, let fallback = monitor.configFallback {
                    // Longer than one line, so the button gets its own, aligned with the text above.
                    Text("\(fallback). Settings saved in config.json are read-only until then.")
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    openConfig.padding(.leading, -6)
                } else {
                    HStack(spacing: 0) {
                        if let fallback = monitor.configFallback { Text(fallback).foregroundStyle(Theme.dim) }
                        openConfig.padding(.leading, monitor.configFallback == nil ? -6 : 0)
                    }
                }
            }
        }
    }

    private var openConfig: some View {
        Button("Open config.json") { monitor.editConfig() }.buttonStyle(TextButtonStyle())
    }
}

// MARK: General

private struct GeneralPage: View {
    let monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What counts as in use has its own page. The free-space limit and folders are set per machine.")
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            SettingRow("Open at login") {
                Toggle("", isOn: Binding(get: { monitor.opensAtLogin }, set: { monitor.setOpensAtLogin($0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .namedBySetting()
            }
            if let loginError = monitor.loginError {
                SettingRow("") {
                    Text(loginError).foregroundStyle(Theme.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            SettingRow("Notifications") {
                Text(monitor.notificationsOff ? "Off" : "On")
                    .foregroundStyle(monitor.notificationsOff ? Theme.dim : Theme.green)
                Button("Open System Settings") { NSWorkspace.shared.open(Notifier.settingsURL) }
                    .buttonStyle(TextButtonStyle())
            }
            Theme.line.frame(height: 1)
            SettingRow("Full scan every") {
                NumberField(value: monitor.config.scanEveryMinutes, unit: .minutes, range: 5...1440) { value in
                    monitor.updateConfig { $0.scanEveryMinutes = value }
                }
                .disabled(monitor.configInvalid)
            }
            // The banner above already offers it while config.json has a problem.
            if monitor.configError == nil {
                Theme.line.frame(height: 1)
                HStack(spacing: 0) {
                    Text("Saved to ").foregroundStyle(Theme.dim)
                    Text("~/.config/hoarder/config.json")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.dim)
                    Button("Open config.json") { monitor.editConfig() }.buttonStyle(TextButtonStyle())
                }
                .font(.system(size: 12))
            }
        }
    }
}

// MARK: In use

/// The rules that make a row in use. Rules that guard data offer In use or Review; cleanable caches and a
/// live builder's cache can also be Safe, which puts them in Clean safe. This Mac's config only: a device
/// reads its own config.json, as it does for its folders. Every change rescans This Mac, so the rows
/// already on screen follow the rules.
private struct InUsePage: View {
    let monitor: Monitor
    @State private var addingPattern = false

    private var rules: InUseRules { monitor.config.inUse }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                "These rules decide what counts as in use on This Mac; in-use rows are never suggested. A device uses its own config.json."
            )
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
            heading("Worktrees", ruled: false)
            SettingRow("Uncommitted changes") { picker(\.uncommittedWorktrees) }
            SettingRow("Locked") { picker(\.lockedWorktrees) }
            SettingRow("Touched within") {
                NumberField(value: monitor.config.staleWorktreeDays, unit: .days, range: 1...365) { value in
                    update { $0.staleWorktreeDays = value }
                }
            }
            SettingRow("Ignore untracked") { ignoredUntracked }
            heading("node_modules")
            SettingRow("Used within") {
                NumberField(value: monitor.config.idleNodeModulesDays, unit: .days, range: 1...365) { value in
                    update { $0.idleNodeModulesDays = value }
                }
            }
            heading("Docker")
            SettingRow("Mounted volumes") { picker(\.mountedVolumes) }
            SettingRow("Registry volumes") { picker(\.registryVolumes) }
            SettingRow("Live builder cache") { picker(\.liveBuilderCache, allowsSafe: true) }
            heading("Caches")
            ForEach(Hoarder.cacheNames, id: \.title) { cache in
                SettingRow(cache.title) {
                    VerdictPicker(value: rules.caches[cache.title] ?? cache.verdict, allowsSafe: cache.cleanable) { value in
                        // The built-in verdict is stored as no entry, so a changed default still applies.
                        update { $0.inUse.caches[cache.title] = value == cache.verdict ? nil : value }
                    }
                }
            }
        }
    }

    private func update(_ change: (inout Config) -> Void) {
        monitor.updateConfig(change)
        monitor.rulesChanged()
    }

    /// A group's title, set off from the group above by a rule.
    private func heading(_ title: String, ruled: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if ruled { Theme.line.frame(height: 1) }
            Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
        }
        .padding(.top, 4)
    }

    private func picker(_ rule: WritableKeyPath<InUseRules, Verdict>, allowsSafe: Bool = false) -> some View {
        VerdictPicker(value: rules[keyPath: rule], allowsSafe: allowsSafe) { value in
            update { $0.inUse[keyPath: rule] = value }
        }
    }

    /// Untracked names or paths that do not make a worktree dirty, typed like a device's folders.
    private var ignoredUntracked: some View {
        let patterns = rules.ignoredUntracked
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(patterns.enumerated()), id: \.offset) { index, pattern in
                HStack(spacing: 8) {
                    Text(pattern).font(.system(size: 12, design: .monospaced))
                    Spacer(minLength: 0)
                    Button("Remove") { setPatterns(patterns.enumerated().filter { $0.offset != index }.map(\.element)) }
                        .buttonStyle(TextButtonStyle())
                        .foregroundStyle(Theme.dim)
                        .accessibilityLabel("Remove \(pattern)")
                }
            }
            if addingPattern {
                InlineAddField(prompt: ".claude/ or .DS_Store", label: "File or folder name", monospaced: true) { pattern in
                    appending(pattern, to: patterns, save: setPatterns)
                } dismiss: {
                    addingPattern = false
                }
            } else {
                Button("Add file or folder") { addingPattern = true }
                    .buttonStyle(TextButtonStyle())
                    .foregroundStyle(Theme.green)
                    .padding(.leading, -6)
            }
        }
        .frame(maxWidth: 360, alignment: .leading)
    }

    private func setPatterns(_ patterns: [String]) {
        update { $0.inUse.ignoredUntracked = patterns }
    }
}

// MARK: Machine

/// The same page for every machine. This Mac's limit and folders are the config's top-level ones; a
/// device's override them, and with none set it uses its own config.json.
private struct MachinePage: View {
    let monitor: Monitor
    let machine: Machine
    let onRemove: () -> Void
    @State private var resolved: String?
    @State private var testing = false
    /// Test connection has finished at least once on this page; its result shows beside the button.
    @State private var tested = false
    @State private var confirmingRemove = false
    /// Cancel takes focus when the confirm shows, so Return and VoiceOver land on the safe answer.
    @FocusState private var cancelFocused: Bool
    @State private var addingFolder = false

    private var device: Device? { monitor.config.devices.first { $0.host == machine.host } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow("Status") { status }
            if let host = machine.host {
                SettingRow("Host") {
                    Text(host).font(.system(size: 12, design: .monospaced))
                    if let resolved {
                        Text("connects to \(resolved) via ~/.ssh/config").foregroundStyle(Theme.dim)
                    }
                }
            }
            Group {
                SettingRow("Alert below") { limit }
                SettingRow("Project folders") { folders }
            }
            .disabled(monitor.configInvalid)
            if machine.host != nil {
                Theme.line.frame(height: 1)
                SettingRow("") { actions }
            }
        }
        .task { resolved = await machine.resolvedHostName() }
    }

    /// The free-space figure on its own line in the status colour; platform and scan age stay dim beneath,
    /// and the problem under them in red. An unreachable device says so, with its last figure dim.
    private var status: some View {
        let head =
            if machine.isUnreachable {
                Text(machine.shortStatus).foregroundStyle(Theme.red)
            } else if let disk = machine.disk {
                Text("\(gigabytes(disk.free)) free of \(gigabytes(disk.total))").foregroundStyle(
                    machine.isLow || machine.isCritical ? machine.statusColor : .primary)
            } else {
                Text(machine.scanning ? "Connecting" : "Not checked yet").foregroundStyle(Theme.dim)
            }
        let scan =
            if let report = machine.report {
                "scanned \(ago(report.scannedAt))"
            } else {
                machine.disk != nil && machine.scanning ? "scanning" : nil
            }
        let detail = [machine.platform?.label, scan].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            head
            if machine.isUnreachable, let disk = machine.disk {
                Text("\(gigabytes(disk.free)) free when last seen").foregroundStyle(Theme.dim)
            }
            if !detail.isEmpty { Text(detail).foregroundStyle(Theme.dim) }
            if let problem = machine.problem {
                ProblemText(problem)
            }
        }
        .monospacedDigit()
    }

    @ViewBuilder
    private var limit: some View {
        if let host = machine.host {
            let own = device?.alertBelowGB
            Toggle(
                "Own limit",
                isOn: Binding(
                    get: { own != nil },
                    set: { on in
                        monitor.updateDevice(host) { $0.alertBelowGB = on ? monitor.config.alertBelowGB : nil }
                    })
            )
            .toggleStyle(.switch).controlSize(.small)
            // Its title dims with the switch while config.json is read-only, as other titles do.
            .foregroundStyle(monitor.configInvalid ? Theme.dim : .white)
            if let own {
                NumberField(value: own, unit: .gigabytes, range: 1...10_000) { value in
                    monitor.updateDevice(host) { $0.alertBelowGB = value }
                }
            } else {
                Text("same as This Mac, \(monitor.config.alertBelowGB) GB").foregroundStyle(Theme.dim)
            }
        } else {
            NumberField(value: monitor.config.alertBelowGB, unit: .gigabytes, range: 1...10_000) { value in
                monitor.updateConfig { $0.alertBelowGB = value }
            }
        }
    }

    /// This Mac's folders are picked in Finder; a device's are typed, since they are paths on that
    /// machine. A folder this Mac cannot find is dimmed, since scans skip it.
    private var folders: some View {
        let roots = machine.host == nil ? monitor.config.projectRoots : device?.projectRoots ?? []
        return VStack(alignment: .leading, spacing: 4) {
            if roots.isEmpty, let host = machine.host {
                Text("Uses \(host)'s own config.json; folders added here replace its list").foregroundStyle(Theme.dim)
            }
            ForEach(Array(roots.enumerated()), id: \.offset) { index, root in
                let missing = machine.host == nil && !FileManager.default.fileExists(atPath: (root as NSString).expandingTildeInPath)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(root).font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(missing ? Theme.dim : .white)
                    if missing { Text("not found").foregroundStyle(Theme.dim) }
                    Spacer(minLength: 0)
                    Button("Remove") { setRoots(roots.enumerated().filter { $0.offset != index }.map(\.element)) }
                        .buttonStyle(TextButtonStyle())
                        .foregroundStyle(Theme.dim)
                        .accessibilityLabel("Remove \(root)")
                }
            }
            if addingFolder {
                InlineAddField(prompt: "~/folder on \(machine.name)", label: "Folder on \(machine.name)", monospaced: true) { path in
                    appending(path, to: roots, save: setRoots)
                } dismiss: {
                    addingFolder = false
                }
            } else {
                Button("Add folder") { machine.host == nil ? pickFolder(roots) : (addingFolder = true) }
                    .buttonStyle(TextButtonStyle())
                    .foregroundStyle(Theme.green)
                    .padding(.leading, -6)
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
    }

    private func setRoots(_ roots: [String]) {
        if let host = machine.host {
            monitor.updateDevice(host) { $0.projectRoots = roots }
        } else {
            monitor.updateConfig { $0.projectRoots = roots }
        }
    }

    /// Stored with ~ for the home folder, like the defaults, so the file reads the same on every Mac.
    private func pickFolder(_ roots: [String]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
        if !roots.contains(path) { setRoots(roots + [path]) }
    }

    /// Asking to remove replaces the row with the question, which would not fit beside Test connection.
    private var actions: some View {
        HStack(spacing: 0) {
            if confirmingRemove {
                Text("Stop watching?").foregroundStyle(Theme.dim)
                Button("Remove") {
                    if let host = machine.host { monitor.removeDevice(host) }
                    onRemove()
                }
                .foregroundStyle(Theme.red)
                .disabled(monitor.configInvalid)
                Button("Cancel") { confirmingRemove = false }
                    .keyboardShortcut(.cancelAction)
                    .focusable()
                    .focused($cancelFocused)
                    .onAppear { cancelFocused = true }
            } else {
                Button(testing ? "Testing" : "Test connection") {
                    guard !testing else { return }
                    testing = true
                    Task {
                        await machine.testConnection()
                        testing = false
                        tested = true
                        let problem = machine.problem
                        AccessibilityNotification.Announcement(problem.map { "Not connected: \($0)" } ?? "Connected").post()
                    }
                }
                // The problem line above says why a test failed.
                if tested, !testing {
                    Text(machine.problem == nil ? "Connected" : "Not connected")
                        .foregroundStyle(machine.problem == nil ? Theme.dim : Theme.red)
                }
                Spacer(minLength: 12)
                Button("Remove device") { confirmingRemove = true }
                    .foregroundStyle(Theme.red)
                    .disabled(monitor.configInvalid)
            }
        }
        .buttonStyle(TextButtonStyle())
        .padding(.leading, -6)
    }
}

// MARK: Controls

/// A page's 16pt title.
private struct PageTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }
}

extension EnvironmentValues {
    /// The name of the setting whose row a control sits in, for VoiceOver.
    @Entry var settingName = ""
}

extension View {
    /// Names a control after its `SettingRow`, whose label is not part of the control.
    fileprivate func namedBySetting() -> some View { modifier(NamedBySetting()) }
}

private struct NamedBySetting: ViewModifier {
    @Environment(\.settingName) private var name

    func body(content: Content) -> some View {
        content.accessibilityLabel(name)
    }
}

/// A dim label in a fixed column, then the control, so every page's values line up.
private struct SettingRow<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label).foregroundStyle(Theme.dim).frame(width: 150, alignment: .trailing)
            HStack(alignment: .firstTextBaseline, spacing: 8) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.settingName, label)
        }
    }
}

/// Adds typed `entry` to a list field's `list` through `save`. Returns why it was refused, for
/// `InlineAddField` to show: an entry already in the list says so instead of closing the field as if added.
/// Empty text adds nothing and closes quietly.
private func appending(_ entry: String, to list: [String], save: ([String]) -> Void) -> String? {
    guard !entry.isEmpty else { return nil }
    guard !list.contains(entry) else { return "Already listed" }
    save(list + [entry])
    return nil
}

/// A text field that takes focus when it appears and closes on Return or Escape. `submit` returns why
/// the text was refused, which stays under the field with the field open; nil closes it. `label` names
/// the field for VoiceOver, since the prompt is only an example.
private struct InlineAddField: View {
    let prompt: String
    let label: String
    var monospaced = false
    let submit: (String) -> String?
    let dismiss: () -> Void
    @State private var text = ""
    @State private var rejection: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(prompt, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(monospaced ? .system(size: 12, design: .monospaced) : nil)
                .accessibilityLabel(label)
                .focused($focused)
                .onSubmit {
                    rejection = submit(text.trimmingCharacters(in: .whitespaces))
                    if rejection == nil { dismiss() }
                }
                .onExitCommand(perform: dismiss)
                .onChange(of: text) { rejection = nil }
            if let rejection {
                Text(rejection).font(.system(size: 12)).foregroundStyle(Theme.red).textSelection(.enabled).padding(.horizontal, 4)
            }
        }
        .onAppear { focused = true }
    }
}

/// In use, Review, and Safe where the rule allows it, as a small segmented control.
private struct VerdictPicker: View {
    let value: Verdict
    let allowsSafe: Bool
    let onChange: (Verdict) -> Void

    var body: some View {
        Picker("", selection: Binding(get: { value }, set: { if $0 != value { onChange($0) } })) {
            Text("In use").tag(Verdict.keep)
            Text("Review").tag(Verdict.review)
            if allowsSafe { Text("Safe").tag(Verdict.reclaimable) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .namedBySetting()
    }
}

/// A whole number typed or stepped, clamped to its range, saved on Return, focus loss, or a step.
/// VoiceOver reads it with its unit spelled out.
private struct NumberField: View {
    enum Unit: String {
        case gigabytes, days, minutes

        var short: String {
            switch self {
            case .gigabytes: "GB"
            case .days: "days"
            case .minutes: "min"
            }
        }
    }

    let value: Int
    let unit: Unit
    let range: ClosedRange<Int>
    let onChange: (Int) -> Void

    var body: some View {
        let binding = Binding(
            get: { value },
            set: { new in
                let clamped = min(max(new, range.lowerBound), range.upperBound)
                if clamped != value { onChange(clamped) }
            })
        let spoken = "\(value) \(unit.rawValue)"
        HStack(spacing: 6) {
            TextField("", value: binding, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 60)
                .namedBySetting()
                .accessibilityValue(spoken)
            Stepper("", value: binding, in: range)
                .labelsHidden()
                .namedBySetting()
                .accessibilityValue(spoken)
            Text(unit.short).foregroundStyle(Theme.dim).accessibilityHidden(true)
        }
    }
}
