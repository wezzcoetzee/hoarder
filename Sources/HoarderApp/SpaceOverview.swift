import HoarderCore
import SwiftUI

/// The scale ends at the larger of the alert threshold and projected free space.
struct SpaceMeter: View {
    let free: Int64
    let after: Int64
    let limit: Int64
    let currentColor: Color

    var body: some View {
        Canvas { context, size in
            let scale = size.width / CGFloat(max(after, limit, 1))
            let step = size.width / 40
            for index in 0..<40 {
                let x = CGFloat(index) * step
                let center = x + step / 2
                let color = center < CGFloat(free) * scale ? currentColor : center < CGFloat(after) * scale ? Theme.green : Theme.line
                context.fill(Path(CGRect(x: x, y: 5, width: step - 3, height: size.height - 10)), with: .color(color))
            }
            if limit > 0 {
                let x = min(size.width - 2, CGFloat(limit) * scale)
                context.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(.white))
            }
        }
        .frame(height: 34)
        .padding(.top, 4)
        .accessibilityHidden(true)
    }
}

struct CategorySummary: View {
    let category: HoarderCore.Category
    let bytes: Int64
    let review: Int64
    let dockerInVM: Bool
    let isOpen: Bool
    @State private var hovering = false

    private var icon: (name: String, tint: Color) {
        switch category {
        case .cache: ("square.3.layers.3d", Theme.amber)
        case .worktree: ("arrow.triangle.branch", Color(red: 0.85, green: 0.77, blue: 1))
        case .nodeModules: ("shippingbox", Theme.green)
        case .docker: ("externaldrive", Color(red: 0.69, green: 0.85, blue: 1))
        }
    }

    private var subtitle: String {
        if category == .docker && dockerInVM {
            return review > 0 ? "Docker disk · \(formatBytes(review)) to review" : "Inside Docker’s disk only"
        }
        if review > 0 { return "\(formatBytes(review)) to review" }
        if bytes == 0 { return "View findings" }
        switch category {
        case .cache: return "Build and package caches"
        case .worktree: return "Merged branches and orphans"
        case .nodeModules: return "Idle dependency folders"
        case .docker: return "Build cache and images"
        }
    }

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon.name)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(icon.tint)
                .frame(width: 32, height: 32)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(category.label).font(.system(size: 14, weight: .medium))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 0)
            if bytes > 0 {
                Text(formatBytes(bytes))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .accessibilityLabel("\(formatBytes(bytes)) safe")
            }
            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.dim)
                .frame(width: 12)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(hovering ? Theme.hover : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
