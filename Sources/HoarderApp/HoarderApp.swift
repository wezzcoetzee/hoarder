import AppKit
import HoarderCore
import SwiftUI

@main
enum Entry {
    static func main() {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--snapshot"), arguments.count > flag + 2 else {
            HoarderApp.main()
            return
        }
        MainActor.assumeIsolated {
            do {
                try Snapshot.render(
                    report: arguments[flag + 1], to: arguments[flag + 2],
                    state: arguments.count > flag + 3 ? arguments[flag + 3] : nil)
            } catch {
                FileHandle.standardError.write(Data("snapshot failed: \(error)\n".utf8))
                exit(1)
            }
        }
    }
}

struct HoarderApp: App {
    @State private var monitor = Monitor()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(monitor: monitor)
        } label: {
            MenuBarLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(monitor: monitor)
        }
    }
}

/// Free space next to a drive icon. Template-rendered normally, so it follows the menu bar's appearance;
/// amber under the limit and red under a quarter of it, which needs a pre-rendered image because the
/// menu bar ignores view tints.
struct MenuBarLabel: View {
    let monitor: Monitor
    var imageScale = NSScreen.main?.backingScaleFactor ?? 2
    @Environment(\.colorScheme) private var menuBarScheme

    private var local: Machine { monitor.local }

    /// A host name's first part; an IP address stays whole.
    private static func shortName(_ name: String) -> String {
        name.allSatisfy { $0.isNumber || $0 == "." || $0 == ":" } ? name : String(name.prefix { $0 != "." })
    }

    var body: some View {
        let free = local.disk.map { gigabytes($0.free, compact: true) } ?? "–"
        // One low device is named, so the menu bar says which without opening the popover. A dotted
        // host keeps its first part (build-east-1, not build-e…le.com, whose tail every host shares);
        // a long name then gives way in the middle to keep the label short.
        let low = monitor.lowDevices
        let text =
            switch low.count {
            case 0: free
            case 1: "\(free) · \(middleTruncated(Self.shortName(low[0].name), to: 14)) low"
            case let count: "\(free) · \(count) low"
            }
        Group {
            if let warning = warning {
                Image(nsImage: tinted(text: text, warning: warning))
            } else {
                label(text)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private enum WarningTone: Equatable {
        case amberLight, amberDark, redLight, redDark

        var color: Color {
            switch self {
            case .amberLight: Theme.amberOnLight
            case .amberDark: Theme.amber
            case .redLight: Theme.redOnLight
            case .redDark: Theme.red
            }
        }
    }

    /// The menu bar is light or dark independently of the popover, so the tint follows it. Another
    /// device under its limit tints it amber too; only this Mac turns it red.
    private var warning: WarningTone? {
        let light = menuBarScheme == .light
        if local.isCritical { return light ? .redLight : .redDark }
        if local.isLow || !monitor.lowDevices.isEmpty { return light ? .amberLight : .amberDark }
        return nil
    }

    private var spoken: String {
        let low = monitor.lowDevices
        let others =
            switch low.count {
            case 0: ""
            case 1: ", \(low[0].name) low"
            case let count: ", \(count) other devices low"
            }
        guard let disk = local.disk else { return "Hoarder, free space unknown" + others }
        return "Hoarder, " + freeSpace(disk.free, limitGB: local.alertBelowGB, low: local.isLow, critical: local.isCritical) + others
    }

    /// Critical swaps the drive for a warning sign, so it differs from low by shape, not only colour.
    private func label(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: local.isCritical ? "exclamationmark.triangle.fill" : "internaldrive")
            Text(text)
        }
        .font(Font(NSFont.menuBarFont(ofSize: 0)))
    }

    private struct ImageKey: Equatable {
        let text: String
        let warning: WarningTone
        let critical: Bool
        let scale: CGFloat
    }

    /// Single-entry cache so minute-by-minute disk updates that keep the same label do not allocate
    /// a new Retina bitmap via ImageRenderer every time.
    @MainActor private static var cachedImage: (key: ImageKey, image: NSImage)?

    private func tinted(text: String, warning: WarningTone) -> NSImage {
        let key = ImageKey(text: text, warning: warning, critical: local.isCritical, scale: imageScale)
        if let cached = Self.cachedImage, cached.key == key { return cached.image }
        let renderer = ImageRenderer(content: label(text).foregroundStyle(warning.color))
        renderer.scale = imageScale
        let image = renderer.nsImage ?? NSImage()
        image.isTemplate = false
        Self.cachedImage = (key, image)
        return image
    }
}

/// "build-r…-ci-01": a name cut in the middle, so both its start and its distinctive end survive.
func middleTruncated(_ text: String, to limit: Int) -> String {
    guard text.count > limit, limit > 1 else { return text }
    let keep = limit - 1
    return text.prefix((keep + 1) / 2) + "…" + text.suffix(keep / 2)
}
