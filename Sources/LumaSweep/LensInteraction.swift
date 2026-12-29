import SwiftUI

// One controller per window. Pointer motion never publishes a change to Store
// or the scan catalog. Repeated events within a single target are a no-op.
@MainActor
final class LensHover: ObservableObject {
    enum Target: Equatable {
        case row(String), bubble(String), tile(String)
        var path: String {
            switch self {
            case .row(let path), .bubble(let path), .tile(let path): return path
            }
        }
    }
    @Published private(set) var target: Target?
    var path: String? { target?.path }

    func set(_ next: Target?) {
        if next != target { target = next }
    }
    func row(_ path: String, inside: Bool) {
        if inside { set(.row(path)) }
        else if target == .row(path) { set(nil) }
    }
    func tile(_ path: String, inside: Bool) {
        if inside { set(.tile(path)) }
        else if target == .tile(path) { set(nil) }
    }
    func track(_ point: CGPoint?, frames: [PackedBubble], nodes: [SpaceNode]) {
        if let point, let index = frames.firstIndex(where: { $0.contains(point) }), nodes.indices.contains(index) {
            set(.bubble(nodes[index].path))
        } else if case .bubble = target {
            set(nil)
        }
    }
}

extension PackedBubble {
    // The visual lift never changes a hit target, even mid-animation.
    func contains(_ location: CGPoint) -> Bool {
        let dx = location.x - point.x, dy = location.y - point.y
        return dx * dx + dy * dy <= radius * radius
    }

    func previewFrame(in size: CGSize) -> CGRect {
        let width = min(212, max(0, size.width - 8))
        let height = min(54, max(0, size.height - 8))
        let x = min(max(4, point.x - width / 2), size.width - width - 4)
        let above = point.y - radius - height - 9
        let below = point.y + radius + 9
        let y = above >= 4 ? above : min(below, size.height - height - 4)
        return CGRect(x: x, y: max(0, y), width: width, height: height)
    }
}

struct LensHistory {
    struct Location {
        var folder: SpaceNode?
        var query = ""
        var offset = 0
    }
    var current = Location()
    private var past: [Location] = []
    private var future: [Location] = []
    var canGoBack: Bool { !past.isEmpty }
    var canGoForward: Bool { !future.isEmpty }
    var ancestors: [Location] { past }

    mutating func jump(to index: Int) {
        guard past.indices.contains(index) else { return }
        while past.count > index { back() }
    }

    mutating func enter(_ folder: SpaceNode) {
        past.append(current)
        future.removeAll()
        current = Location(folder: folder)
    }
    mutating func back() {
        guard let previous = past.popLast() else { return }
        future.append(current)
        current = previous
    }
    mutating func forward() {
        guard let next = future.popLast() else { return }
        past.append(current)
        current = next
    }
    mutating func search(_ query: String) {
        current.query = query
        current.offset = 0
    }
}

// A fixed-size folder with an articulated front and a sheet tucked inside.
// Geometry stays constant when the folder opens, including in compact rows.
struct FolderGlyph: View {
    let size: CGFloat
    let active: Bool
    let motion: Bool
    var tint = Color(hex: 0x83d8ff)
    var body: some View {
        let open = active && motion
        ZStack(alignment: .bottom) {
            Image(systemName: "folder.fill").resizable()
                .foregroundStyle(tint.opacity(active ? 0.84 : 1))
            if open {
                RoundedRectangle(cornerRadius: size * 0.06)
                    .fill(.white.gradient)
                    .frame(width: size * 0.79, height: size * 0.53)
                    .offset(y: -size * 0.29)
                    .rotationEffect(.degrees(-6))
                    .transition(.offset(y: size * 0.22).combined(with: .opacity))
                RoundedRectangle(cornerRadius: size * 0.09)
                    .fill(LinearGradient(colors: [Color(hex: 0xc0eeff), tint],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: size, height: size * 0.56)
                    .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: size, height: size * 0.8)
        .offset(y: open ? -min(size * 0.07, 3) : 0)
        .animation(motion ? .snappy(duration: 0.22, extraBounce: 0.04) : nil, value: active)
        .accessibilityHidden(true)
    }
}

struct LensPreview: View {
    let node: SpaceNode
    let total: Int64
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(node.name).font(.system(size: 13, weight: .semibold)).truncationMode(.middle)
            HStack(spacing: 5) {
                Text(node.previewSize)
                Spacer(minLength: 0)
                if total > 0 && node.size > 0 && node.flags.isDisjoint(with: [.unavailable, .partial]) {
                    Text((Double(node.size) / Double(total)).formatted(.percent.precision(.fractionLength(0...1))))
                        .foregroundStyle(Color(hex: 0x9ee6ff))
                }
            }.font(.system(size: 11, weight: .medium)).monospacedDigit()
        }
        .lineLimit(1).foregroundStyle(.white)
        .padding(.horizontal, 13).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0x1c123a, opacity: 0.97), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.27)))
        .shadow(color: .black.opacity(0.26), radius: 8, y: 4)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
