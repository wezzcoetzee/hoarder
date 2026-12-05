import Foundation

public enum Category: String, Codable, Sendable, CaseIterable {
    case worktree, nodeModules, docker, cache

    public var label: String {
        switch self {
        case .worktree: "Worktrees"
        case .nodeModules: "node_modules"
        case .docker: "Docker"
        case .cache: "Caches"
        }
    }
}

/// How confident Hoarder is that the space can go.
public enum Verdict: String, Codable, Sendable, Comparable {
    /// Nothing is lost by deleting it now.
    case reclaimable
    /// Probably dead weight, but a human should glance at it first.
    case review
    /// In use. Shown so the size is visible, never suggested for cleanup.
    case keep

    private var rank: Int {
        switch self {
        case .reclaimable: 0
        case .review: 1
        case .keep: 2
        }
    }

    public static func < (lhs: Verdict, rhs: Verdict) -> Bool { lhs.rank < rhs.rank }

    /// Never reclaimable, for a rule that guards data (changes, a lock, a volume's contents): Clean safe
    /// must not run a command that loses work, whatever the config says.
    var guarded: Verdict { max(self, .review) }
}

public struct Finding: Codable, Sendable, Identifiable {
    public let category: Category
    public let title: String
    public let detail: String
    /// Filesystem paths the finding covers. Empty for things that live elsewhere, like Docker's VM.
    public let paths: [String]
    public internal(set) var bytes: Int64
    public let lastActivity: Date?
    public let verdict: Verdict
    /// The shell command that reclaims the space. Hoarder shows it and runs it only after the user confirms.
    public let cleanup: String?
    /// What running `cleanup` loses that a rescan cannot bring back, shown in red before Run.
    public var warning: String? = nil

    public var id: String { "\(category.rawValue):\(paths.first ?? title)" }

    /// Whether Clean safe runs it: every reclaimable row, plus, when the user includes review, the review
    /// rows whose command loses nothing. A review row with a warning always waits for its own Run.
    public func inCleanSafe(includingReview: Bool) -> Bool {
        guard cleanup != nil else { return false }
        return verdict == .reclaimable || includingReview && verdict == .review && warning == nil
    }
}

public struct Report: Codable, Sendable {
    public let findings: [Finding]
    /// Scanners that could not run, such as Docker when the daemon is stopped.
    public let notes: [String]
    public let scannedAt: Date
    public let duration: TimeInterval

    /// Bytes per verdict. A path nested inside another counted path is skipped, so a worktree and the
    /// node_modules inside it are not counted twice.
    public func total(_ verdict: Verdict, in category: Category? = nil) -> Int64 {
        let matching = findings.filter { $0.verdict == verdict && (category == nil || $0.category == category) }
        var counted: [String] = []
        var sum: Int64 = 0
        for finding in matching.sorted(by: { ($0.paths.first?.count ?? 0) < ($1.paths.first?.count ?? 0) }) {
            if let path = finding.paths.first, counted.contains(where: { path.hasPrefix($0 + "/") }) { continue }
            counted.append(contentsOf: finding.paths)
            sum += finding.bytes
        }
        return sum
    }
}

public extension Report {
    /// The report after a finding was cleaned, so the list updates without waiting for a rescan. Rows
    /// inside it go too (a worktree's node_modules), and a row containing it shrinks by its size.
    func removing(_ finding: Finding) -> Report {
        let inside = { (path: String, of: String) in path.hasPrefix(of + "/") }
        let rest = findings.compactMap { other -> Finding? in
            if other.id == finding.id { return nil }
            if let path = other.paths.first, finding.paths.contains(where: { path == $0 || inside(path, $0) }) { return nil }
            var other = other
            if let path = finding.paths.first, other.paths.contains(where: { inside(path, $0) }) {
                other.bytes = max(0, other.bytes - finding.bytes)
            }
            return other
        }
        return Report(findings: rest, notes: notes, scannedAt: scannedAt, duration: duration)
    }

    /// The report with one row swapped for a newer reading of it, in the same place.
    func replacing(_ finding: Finding) -> Report {
        Report(
            findings: findings.map { $0.id == finding.id ? finding : $0 }, notes: notes, scannedAt: scannedAt,
            duration: duration)
    }
}

/// One format for every size: whole MB under 1 GB, GB to one decimal under 1000 GB, then TB to one
/// decimal, so a column of sizes lines up.
public func formatBytes(_ bytes: Int64) -> String {
    let megabytes = (Double(bytes) / 1e6).rounded()
    if bytes > 0 && megabytes < 1 { return "< 1 MB" }
    if megabytes < 1000 { return "\(Int(megabytes)) MB" }
    let gigabytes = Double(bytes) / 1e9
    return gigabytes < 999.95 ? String(format: "%.1f GB", gigabytes) : String(format: "%.1f TB", gigabytes / 1000)
}

/// "a", "a and b", "a, b and c".
public func listed(_ items: [String]) -> String {
    guard let last = items.last, items.count > 1 else { return items.first ?? "" }
    return items.dropLast().joined(separator: ", ") + " and " + last
}
