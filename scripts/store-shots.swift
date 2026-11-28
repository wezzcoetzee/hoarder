// Composes the store shots in docs/store (JPEG) from the renders in docs/screenshots: a desktop at the Mac App
// Store's 2880x1800, Hoarder's label in its menu bar with the popover hanging from it, and a headline
// beside it. The renders are 2x, as the canvas is, so the popover shows at its real size.
// scripts/screenshots.sh runs it with the folder of each state's menu bar label (<state>.png), so a shot's
// label matches its popover: `swift scripts/store-shots.swift <labels>`.
import AppKit

let width: CGFloat = 2880
let height: CGFloat = 1800
let menuBarHeight: CGFloat = 48
let margin: CGFloat = 200
guard CommandLine.arguments.count == 2 else { fatalError("usage: swift scripts/store-shots.swift <menu bar labels folder>") }
let labels = CommandLine.arguments[1]

let amber = NSColor(red: 0.95, green: 0.72, blue: 0.29, alpha: 1)
let green = NSColor(red: 0.37, green: 0.88, blue: 0.54, alpha: 1)
let red = NSColor(red: 0.96, green: 0.45, blue: 0.42, alpha: 1)

struct Shot {
    /// A render in docs/screenshots, without ".png".
    let render: String
    let title: String
    /// The part of the title in the shot's signal color.
    let accent: String
    let color: NSColor
    let subtitle: String
}

let shots = [
    Shot(
        render: "overview", title: "Know what is filling your disk.", accent: "filling your disk", color: amber,
        subtitle: "Free space in the menu bar. Every cache, worktree, node_modules folder and Docker volume, sized and judged."),
    Shot(
        render: "confirm", title: "See the command before it runs.", accent: "before it runs", color: green,
        subtitle: "Open any row and the exact command is printed under it. Return runs it, Esc backs out."),
    Shot(
        render: "clean-safe", title: "Clean safe. One list, then Run.", accent: "Clean safe.", color: green,
        subtitle: "Only what rebuilds or downloads again. Nothing runs until you press Run."),
    Shot(
        render: "running", title: "Watch it work. Stop any time.", accent: "Stop any time.", color: green,
        subtitle: "One cleanup at a time, each marked done as it goes. Stop lets the current one finish first."),
    Shot(
        render: "force", title: "Nothing that loses work runs by accident.", accent: "loses work", color: red,
        subtitle: "Uncommitted changes keep a worktree. Forcing it shows a red warning and takes ⌘Return."),
    Shot(
        render: "picker", title: "Every Mac and Linux box on your tailnet.", accent: "on your tailnet", color: amber,
        subtitle: "Devices are scanned and cleaned over SSH, so one menu bar says which machine is running low."),
]

func load(_ path: String) -> (image: NSImage, pixels: NSSize) {
    guard let image = NSImage(contentsOfFile: path), let rep = image.representations.first else {
        fatalError("\(path) is missing; run scripts/screenshots.sh")
    }
    return (image, NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
}

func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, lineHeight: CGFloat) -> NSMutableAttributedString {
    let style = NSMutableParagraphStyle()
    style.lineHeightMultiple = lineHeight
    return NSMutableAttributedString(
        string: string,
        attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style,
            .kern: weight == .bold ? -size * 0.02 : 0,
        ])
}

func wallpaper() {
    NSGradient(colors: [
        NSColor(red: 0.06, green: 0.07, blue: 0.18, alpha: 1), NSColor(red: 0.20, green: 0.12, blue: 0.30, alpha: 1),
        NSColor(red: 0.62, green: 0.32, blue: 0.30, alpha: 1),
    ])!.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -35)
}

/// The menu bar, with Hoarder's label where the popover hangs from. Returns the label's centre.
func menuBar(_ shot: Shot) -> CGFloat {
    NSColor(white: 0, alpha: 0.4).setFill()
    NSRect(x: 0, y: height - menuBarHeight, width: width, height: menuBarHeight).fill()
    let white: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.white]
    NSAttributedString(string: "Sat 9:41", attributes: white).draw(at: NSPoint(x: width - 168, y: height - 38))
    var x = width - 196
    for symbol in ["battery.100", "wifi", "magnifyingglass"] {
        guard
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 26, weight: .regular).applying(.init(paletteColors: [.white])))
        else { continue }
        x -= image.size.width + 30
        image.draw(in: NSRect(x: x, y: height - menuBarHeight + (menuBarHeight - image.size.height) / 2, width: image.size.width, height: image.size.height))
    }
    let label = load("\(labels)/\(shot.render).png")
    let rect = NSRect(x: x - 30 - label.pixels.width, y: height - menuBarHeight, width: label.pixels.width, height: label.pixels.height)
    label.image.draw(in: rect)
    return rect.midX
}

/// The popover as it floats on the desktop: rounded corners, a hairline edge and a soft shadow.
func popover(_ name: String, centredOn x: CGFloat) -> NSRect {
    let render = load("docs/screenshots/\(name).png")
    let rect = NSRect(
        x: min(x - render.pixels.width / 2, width - render.pixels.width - 24),
        y: height - menuBarHeight - 12 - render.pixels.height, width: render.pixels.width, height: render.pixels.height)
    let outline = NSBezierPath(roundedRect: rect, xRadius: 22, yRadius: 22)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.55)
    shadow.shadowBlurRadius = 80
    shadow.shadowOffset = NSSize(width: 0, height: -24)
    shadow.set()
    NSColor.black.setFill()
    outline.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    outline.addClip()
    render.image.draw(in: rect)
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.12).setStroke()
    outline.lineWidth = 2
    outline.stroke()
    return rect
}

/// The headline and its line under it, as one block centred in the space left of the popover.
func headline(_ shot: Shot, leftOf popover: NSRect) {
    let column = popover.minX - margin - 160
    let title = text(shot.title, size: 124, weight: .bold, color: .white, lineHeight: 0.95)
    if let range = shot.title.range(of: shot.accent) {
        title.addAttribute(.foregroundColor, value: shot.color, range: NSRange(range, in: shot.title))
    }
    let subtitle = text(shot.subtitle, size: 48, weight: .regular, color: NSColor(white: 1, alpha: 0.8), lineHeight: 1.15)
    let titleHeight = ceil(title.boundingRect(with: NSSize(width: column, height: .infinity), options: .usesLineFragmentOrigin).height)
    let subtitleWidth = min(column, 1180)
    let subtitleHeight = ceil(
        subtitle.boundingRect(with: NSSize(width: subtitleWidth, height: .infinity), options: .usesLineFragmentOrigin).height)
    let gap: CGFloat = 48
    let top = (height - menuBarHeight + titleHeight + gap + subtitleHeight) / 2
    title.draw(
        with: NSRect(x: margin, y: top - titleHeight, width: column, height: titleHeight), options: .usesLineFragmentOrigin)
    subtitle.draw(
        with: NSRect(x: margin, y: top - titleHeight - gap - subtitleHeight, width: subtitleWidth, height: subtitleHeight),
        options: .usesLineFragmentOrigin)
}

try FileManager.default.createDirectory(atPath: "docs/store", withIntermediateDirectories: true)
for (index, shot) in shots.enumerated() {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    wallpaper()
    let labelCentre = menuBar(shot)
    headline(shot, leftOf: popover(shot.render, centredOn: labelCentre))
    NSGraphicsContext.restoreGraphicsState()
    // JPEG: the wallpaper's gradient makes a PNG about 4 MB a shot; the store takes either.
    let path = "docs/store/\(index + 1)-\(shot.render).jpg"
    try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: URL(fileURLWithPath: path))
    print(path)
}
