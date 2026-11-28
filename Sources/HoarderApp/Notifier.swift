import Foundation
import HoarderCore
import UserNotifications

/// Low-disk notifications. macOS only grants them to a bundled app, so a bare `swift run` skips them.
enum Notifier {
    private static let available = Bundle.main.bundleIdentifier != nil
    private static let delegate = ForegroundBanners()

    /// Asks for permission at launch, so the prompt never interrupts the moment the disk runs low.
    static func setUp() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
    }

    static func isDenied() async -> Bool {
        guard available else { return false }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=dev.hoarder.app")!

    /// One notification per machine, titled with its host when it is not this Mac.
    @MainActor
    static func lowDisk(on machine: Machine, free: Int64) {
        guard available else { return }
        // Figures first and the name capped, since a banner cuts a long title.
        let title = freeSpace(
            free, limitGB: machine.alertBelowGB, low: true, critical: machine.isCritical(free),
            on: machine.host == nil ? nil : middleTruncated(machine.name, to: 16))
        let body = machine.report == nil ? "Open Hoarder to see what can go." : suggestion(for: machine)
        let identifier = machine.host.map { "low-disk-\($0)" } ?? "low-disk"
        Task {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            try? await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }
}

extension Finding {
    /// The title with its category, since "Build cache" alone does not say whose. Reads mid-sentence.
    var fullName: String {
        switch category {
        case .docker: "Docker " + title.prefix(1).lowercased() + title.dropFirst()
        case .worktree: "worktree " + title
        case .nodeModules: "node_modules in " + title
        case .cache: title
        }
    }

    /// The title alone, as the checklist lists it, for the header's lines; Docker rows keep "Docker"
    /// since "Build cache" alone does not say whose. Notifications, read away from the list, use fullName.
    var shortName: String { category == .docker ? fullName : title }
}

/// The one free-space sentence: popover heading, notification title, and the menu bar's spoken label.
/// Critical says so in words, so it differs from low by more than its red. `on` names a device.
func freeSpace(_ free: Int64, limitGB: Int, low: Bool, critical: Bool, on device: String? = nil) -> String {
    let figure = "\(gigabytes(free)) free" + (device.map { " on \($0)" } ?? "")
    if critical { return "\(figure), critically low" }
    return low ? "\(figure), under your \(limitGB) GB limit" : figure
}

/// What to clean first: what Clean safe would free, as the header sums it, and its biggest row. Rows
/// that free space on the disk come first in Clean safe, so the biggest of those is named when there
/// is one.
@MainActor
private func suggestion(for machine: Machine) -> String {
    let safe = machine.safeToClean
    if let biggest = safe.filter({ !machine.dockerInVM || $0.category != .docker }).max(by: { $0.bytes < $1.bytes })
        ?? safe.max(by: { $0.bytes < $1.bytes })
    {
        let totals = machine.safeTotals
        let amount = Machine.freedAmount(totals.onDisk, insideDocker: totals.insideDocker)
        let name = middleTruncated(biggest.fullName, to: 40)
        return "Safe to clean: \(amount). Biggest: \(name), \(formatBytes(biggest.bytes))."
    }
    let review = machine.report?.total(.review) ?? 0
    return review > 0 ? "Nothing is safe to clean. \(formatBytes(review)) to review." : "Nothing to clean right now."
}

/// Without this, macOS hides the banner while the popover is open, because the app is frontmost then.
private final class ForegroundBanners: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// Whole gigabytes, one decimal under 10 GB, the way the menu bar shows it; terabytes to one decimal
/// from 1000 GB. `compact` is the menu bar's form: "22G", "2.0T".
func gigabytes(_ bytes: Int64, compact: Bool = false) -> String {
    let value = Double(bytes) / 1e9
    if value >= 999.5 { return String(format: "%.1f", value / 1000) + (compact ? "T" : " TB") }
    return (value < 10 ? String(format: "%.1f", value) : String(Int(value.rounded()))) + (compact ? "G" : " GB")
}
