import AppKit
import HoarderCore
import Observation
import ServiceManagement
import SwiftUI

/// Owns the app's state: every machine (this Mac first, then config.json's devices), which one the
/// popover shows, and the settings that are not per machine. Free space is checked every minute and
/// each machine rescanned on the configured interval.
@Observable @MainActor
final class Monitor {
    private(set) var machines: [Machine]
    var selectedID = Machine.localID
    private(set) var config = Config()
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    /// Shown in the header. Kept apart, because config is re-read every minute and must not wipe a
    /// login error.
    /// Why config.json could not be read, or a warning about it (unknown keys).
    private(set) var loadError: String?
    /// Why the last save failed; kept until a save succeeds, since the minute's reload would hide it.
    private var saveError: String?
    /// What is wrong with config.json, for the popover header and Settings.
    var configError: String? { saveError ?? loadError }
    /// config.json parsed at least once since launch, so a broken file falls back to those settings.
    private var everLoaded = false
    /// Last observed file stamp of config.json so the per-minute check skips unchanged files.
    private var lastConfigStamp: ConfigStamp?
    private var hasLoadedConfig = false

    private struct ConfigStamp: Equatable {
        let modified: Date?
        let size: Int?
    }
    /// What applies while config.json has a problem: the settings in use when it does not parse, the
    /// key left out when it only has an unknown one. A save error says it all itself.
    var configFallback: String? {
        if configInvalid {
            return everLoaded ? "Using the last settings that loaded until it is fixed" : "Using defaults until it is fixed"
        }
        return saveError == nil && loadError != nil ? "Ignored until it is fixed" : nil
    }
    /// The page Settings opens on when the popover asks (a device's page, In use), then cleared.
    var settingsTarget: SettingsView.Page?
    /// config.json does not parse, so Settings stays read-only rather than overwrite the hand edit.
    private(set) var configInvalid = false
    private(set) var loginError: String?
    /// The user turned Hoarder's notifications off, so low-disk alerts cannot arrive.
    private(set) var notificationsOff = false
    /// Clean safe's scope: also the review rows that lose nothing. Picked in its checklist and kept
    /// across launches, so it is set once.
    var cleanIncludesReview = UserDefaults.standard.bool(forKey: Monitor.cleanIncludesReviewKey) {
        didSet { UserDefaults.standard.set(cleanIncludesReview, forKey: Self.cleanIncludesReviewKey) }
    }
    private static let cleanIncludesReviewKey = "cleanIncludesReview"

    /// What a device installs: this app's version, and any hoarder binaries bundled beside it.
    private static let build = Remote.Build(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
        binaries: Bundle.main.resourceURL)

    init() {
        machines = [Machine()]
        Notifier.setUp()
        loadConfig()
        Task { await watchDisk() }
        Task { await scanOnSchedule() }
        Task { await reloadOnReturn() }
    }

    /// A hand edit to config.json counts as soon as the user comes back from the editor, not at the
    /// next minute's read, so a fixed file unlocks Settings at once.
    private func reloadOnReturn() async {
        for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
            loadConfig()
        }
    }

    /// A still monitor for `--snapshot`: shows the given machines, never scans, alerts or cleans.
    init(
        preview machines: [Machine], selected: Machine.ID, config: Config, notificationsOff: Bool,
        configError: String? = nil, configInvalid: Bool = false, cleanIncludesReview: Bool = false
    ) {
        self.machines = machines
        // Set in init, so it is not saved over the user's own pick.
        self.cleanIncludesReview = cleanIncludesReview
        self.config = config
        self.notificationsOff = notificationsOff
        loadError = configError
        self.configInvalid = configInvalid
        selectedID = selected
    }

    var local: Machine { machines[0] }
    var selected: Machine { machines.first { $0.id == selectedID } ?? local }
    /// Other devices under their limit, which the menu bar names (one) or counts (more) beside this
    /// Mac's free space. Only devices that answer: an unreachable one's figure is out of date.
    var lowDevices: [Machine] { machines.dropFirst().filter { !$0.isUnreachable && $0.isLow } }

    /// The popover reopens on what the menu bar names: the one low device while This Mac is fine,
    /// otherwise This Mac. A machine mid Clean safe stays shown, so its Stop is still in reach.
    func selectWhatTheMenuBarNames() {
        guard selected.batch == nil else { return }
        selectedID = !local.isLow && lowDevices.count == 1 ? lowDevices[0].id : Machine.localID
    }

    func scan() async {
        loadConfig()
        await selected.scan()
    }

    func dismissCleaned() {
        machines.forEach { $0.dismissCleaned() }
    }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Open at login: \(error.localizedDescription)"
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Every Settings control goes through here: it writes config.json and applies it at once.
    func updateConfig(_ change: (inout Config) -> Void) {
        // The file as it is now, so a hand edit since the last minute's read is not written over.
        loadConfig()
        guard !configInvalid else { return }
        var next = config
        change(&next)
        do {
            try next.save()
            saveError = nil
            loadConfig(force: true)
        } catch {
            saveError = "Could not save config.json: \(error.localizedDescription)"
        }
    }

    /// An In use rule changed: This Mac is judged again now rather than at the next hourly scan.
    func rulesChanged() {
        local.scanSoon()
    }

    /// An empty folder list means the device uses its own config, so it is not stored as `[]`.
    func updateDevice(_ host: String, _ change: (inout Device) -> Void) {
        updateConfig { config in
            guard let index = config.devices.firstIndex(where: { $0.host == host }) else { return }
            change(&config.devices[index])
            if config.devices[index].projectRoots?.isEmpty == true { config.devices[index].projectRoots = nil }
        }
    }

    /// Adds a device and scans it. Takes a name or a pasted URL such as `https://box.tail1234.ts.net/`,
    /// keeping only the host. Returns why it was not added, for Settings to show under the field.
    @discardableResult
    func addDevice(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        let host = URL(string: trimmed).flatMap { $0.scheme != nil ? $0.host() : nil } ?? trimmed
        guard !configInvalid else { return "Fix config.json first" }
        guard !host.isEmpty else { return "Type a host name" }
        guard host != Machine.localID else { return "\"\(host)\" is This Mac's name; use another" }
        guard Self.canWatch(host) else { return "Not a host name" }
        guard !config.devices.contains(where: { $0.host == host }) else { return "Already added" }
        // "homeserver" and "homeserver.tail1234.ts.net" are one device shown under one name.
        if let twin = config.devices.first(where: { Machine.displayName($0.host) == Machine.displayName(host) }) {
            return "Already added as \(twin.host)"
        }
        updateConfig { config in
            if !config.devices.contains(where: { $0.host == host }) { config.devices.append(Device(host: host)) }
        }
        // Scanned now rather than on the next minute's tick, so Settings shows its status right away.
        if let machine = machines.first(where: { $0.id == host }) { Task { await machine.scan() } }
        return nil
    }

    func removeDevice(_ host: String) {
        updateConfig { $0.devices.removeAll { $0.host == host } }
    }

    func editConfig() {
        do {
            try Config.writeDefaultsIfMissing()
            NSWorkspace.shared.open(Config.fileURL)
        } catch {
            saveError = "Could not create \(Config.fileURL.path): \(error.localizedDescription)"
        }
    }

    /// Free space (and config) every minute, independent of scans, so an alert never waits on a 45s
    /// scan and a new limit applies within a minute.
    private func watchDisk() async {
        while !Task.isCancelled {
            loadConfig()
            for machine in machines { Task { await machine.refreshDisk() } }
            let denied = await Notifier.isDenied()
            if notificationsOff != denied { notificationsOff = denied }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    /// Each machine on its own, so a slow device never holds up this Mac's scan.
    private func scanOnSchedule() async {
        while !Task.isCancelled {
            for machine in machines where machine.isScanDue() { Task { await machine.scan() } }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    private func loadConfig(force: Bool = false) {
        let values = try? Config.fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let stamp = values.map { ConfigStamp(modified: $0.contentModificationDate, size: $0.fileSize) }
        if !force, hasLoadedConfig, stamp == lastConfigStamp { return }
        hasLoadedConfig = true
        lastConfigStamp = stamp

        let data = try? Data(contentsOf: Config.fileURL)
        do {
            let loaded = try data.map { try JSONDecoder().decode(Config.self, from: $0) } ?? Config()
            if config != loaded { config = loaded }
            let unknown = data.map(Config.unknownKeys) ?? []
            everLoaded = true
            let nextError =
                unknown.isEmpty
                ? nil
                : "config.json: "
                    + unknown.map { key in Config.suggestion(for: key).map { "\(key) should be \($0)" } ?? "unknown key \(key)" }
                    .joined(separator: ", ")
            if loadError != nextError { loadError = nextError }
            if configInvalid { configInvalid = false }
        } catch {
            let nextError = Self.describe(error)
            if loadError != nextError { loadError = nextError }
            if !configInvalid { configInvalid = true }
        }
        syncMachines()
    }

    /// Machines follow config.json's devices: kept ones keep their state, new ones start scanning on
    /// the next tick, removed ones go.
    private func syncMachines() {
        var seen: Set<String> = []
        let devices = config.devices.filter { Self.canWatch($0.host) && seen.insert($0.host).inserted }
        let existing = Dictionary(uniqueKeysWithValues: machines.map { ($0.id, $0) })
        let next =
            [local]
            + devices.map { device in
                let machine = existing[device.host] ?? Machine(device: device, build: Self.build)
                if machine.device != device { machine.device = device }
                return machine
            }
        if next.map(\.id) != machines.map(\.id) { machines = next }
        for machine in machines where machine.config != config {
            machine.config = config
        }
        if !machines.contains(where: { $0.id == selectedID }) { selectedID = Machine.localID }
    }

    /// A host ssh can take as a name, not an option, that is not This Mac's own id: a device called
    /// "local" would share it and take This Mac's place.
    private static func canWatch(_ host: String) -> Bool {
        !host.isEmpty && !host.hasPrefix("-") && host != Machine.localID
            && !host.contains { $0.isWhitespace || $0 == "/" }
    }

    /// A config error in the words of the file, not of Swift's decoder.
    private static func describe(_ error: Error) -> String {
        let key = { (context: DecodingError.Context) in Self.inWords(context.codingPath) }
        switch error {
        case DecodingError.typeMismatch(let type, let context):
            return "config.json has an error: \(key(context)) should be \(kind(type))"
        case DecodingError.dataCorrupted(let context) where !context.codingPath.isEmpty:
            return "config.json has an error: \(key(context)) has a bad value"
        case DecodingError.dataCorrupted(let context):
            // Foundation says where: "Unexpected character … around line 12, column 3."
            let detail = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            let line = detail?.firstMatch(of: /line (\d+)/).map { " near line \($0.1)" } ?? ""
            return "config.json is not valid JSON" + line
        default:
            return "config.json is not valid JSON"
        }
    }

    /// A key path in words: "devices.0.host" reads "device 1's host", since nobody counts from 0.
    private static func inWords(_ path: [CodingKey]) -> String {
        guard path.count >= 2, path[0].stringValue == "devices", let index = path[1].intValue else {
            return path.map(\.stringValue).joined(separator: ".")
        }
        let rest = path.dropFirst(2).map(\.stringValue).joined(separator: ".")
        return "device \(index + 1)" + (rest.isEmpty ? "" : "'s \(rest)")
    }

    private static func kind(_ type: Any.Type) -> String {
        switch type {
        case is Int.Type: "a whole number"
        case is [String].Type: "a list of folders"
        case is String.Type: "text"
        default: "a different kind of value"
        }
    }
}
