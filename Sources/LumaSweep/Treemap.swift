import SwiftUI

enum LensLayout: String, CaseIterable {
    case bubbles, treemap

    var title: String { self == .bubbles ? "Bubbles" : "Treemap" }
}

// Partition only the size-sorted page already used by Space Lens. No extra
// traversal or retained directory index. Zero, linked and unknown items stay
// available in the synchronized list without inventing space for them.
struct TreemapPage {
    struct Tile: Identifiable {
        let node: SpaceNode
        let rank: Int
        let bounds: CGRect
        var id: String { node.path }
    }

    let tiles: [Tile]
    let listOnly: Int
    let total: Int64
    let partial: Bool

    init(_ page: [SpaceNode], in size: CGSize) {
        let indices = page.indices.filter { page[$0].canMapArea }
        listOnly = page.count - indices.count
        var sum: Int64 = 0
        var incomplete = page.contains { !$0.flags.isDisjoint(with: [.partial, .unavailable]) }
        for index in indices {
            let result = sum.addingReportingOverflow(page[index].size)
            sum = result.overflow ? .max : result.partialValue
            incomplete = incomplete || result.overflow
        }
        partial = incomplete
        total = sum

        var result = [Tile]()
        // Bisect the longest side near half the weight. Each child inherits
        // exactly its fraction of the parent area, even for skewed sizes.
        func place(_ group: ArraySlice<Int>, in rect: CGRect) {
            guard let index = group.first else { return }
            if group.count == 1 {
                result.append(Tile(node: page[index], rank: index, bounds: rect))
                return
            }
            let weight = group.reduce(0.0) { $0 + Double(page[$1].size) }
            var first = 0.0
            var split = group.startIndex
            for i in group.indices.dropLast() {
                let next = first + Double(page[group[i]].size)
                if first > 0 && abs(next - weight / 2) >= abs(first - weight / 2) { break }
                split = i + 1
                first = next
            }
            let horizontal = rect.width >= rect.height
            let length = horizontal ? rect.width : rect.height
            let cut = min(length, length * CGFloat(first / weight))
            let (a, b) = rect.divided(atDistance: cut, from: horizontal ? .minXEdge : .minYEdge)
            place(group[..<split], in: a)
            place(group[split...], in: b)
        }
        if size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 {
            place(indices[...], in: CGRect(origin: .zero, size: size))
        }
        tiles = result
    }
}

extension SpaceNode {
    var canMapArea: Bool {
        size > 0 && flags.isDisjoint(with: [.unavailable, .countedElsewhere])
    }
}

struct TreemapCanvas<Actions: View>: View {
    let nodes: [SpaceNode]
    let parent: SpaceNode
    let focused: String?
    let hover: LensHover
    let motion: Bool
    let activate: (SpaceNode) -> Void
    @ViewBuilder let actions: (SpaceNode) -> Actions

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: geometry.size.width, height: max(0, geometry.size.height - 26))
            let page = TreemapPage(nodes, in: size)
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text("This page").fontWeight(.semibold)
                    Text("·")
                    Text((page.partial ? "≥ " : "") + bytes(page.total) + (nodes.first?.logical == nil ? " logical" : " on disk"))
                        .monospacedDigit()
                    Spacer(minLength: 4)
                    if page.listOnly > 0 {
                        Text("\(page.listOnly) in list only")
                            .help("Zero-byte, previously counted and unreadable entries have no tile.")
                    } else {
                        Text("Area by measured size")
                    }
                }
                .font(.caption).foregroundStyle(.white.opacity(0.85))
                .lineLimit(1).frame(height: 20).padding(.horizontal, 3)

                ZStack(alignment: .topLeading) {
                    if page.tiles.isEmpty {
                        Text("No measurable space on this page. Review the entries in the list.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    ForEach(page.tiles) { tile in
                        let frame = tile.bounds
                        LensHighlight(hover: hover, path: tile.id, focused: focused) { active in
                            TreemapCell(tile: tile, active: active, motion: motion) { activate(tile.node) }
                        }
                        .contextMenu { actions(tile.node) }
                        .onHover { hover.tile(tile.id, inside: $0) }
                        .position(x: frame.midX, y: frame.midY)
                    }
                    LensPointer(hover: hover) { path in
                        if let tile = page.tiles.first(where: { $0.id == path }) {
                            let rect = tile.bounds
                            let anchor = PackedBubble(point: CGPoint(x: rect.midX, y: rect.midY),
                                                      radius: min(rect.height / 2, size.height * 0.32))
                            let placement = anchor.previewFrame(in: size)
                            // Both map layouts preview share of the full folder,
                            // even while the tiles are filtered or paged.
                            LensPreview(node: tile.node, total: parent.flags.contains(.partial) ? 0 : parent.size)
                                .frame(width: placement.width, height: placement.height)
                                .position(x: placement.midX, y: placement.midY)
                                .transition(.opacity.animation(motion ? .easeOut(duration: 0.12) : nil))
                        }
                    }.allowsHitTesting(false).zIndex(2)
                }
                .frame(width: size.width, height: size.height)
            }
        }
    }
}

private struct TreemapCell: View {
    let tile: TreemapPage.Tile
    let active: Bool
    let motion: Bool
    let action: () -> Void

    private static let colors: [(UInt32, UInt32)] = [
        (0x7163dd, 0x4936ad), (0x3185ba, 0x194785), (0xad4caa, 0x742676),
        (0x238f94, 0x12536f), (0x8a59cb, 0x573291), (0xc15b82, 0x813260),
        (0x516ed3, 0x2b388e), (0x258589, 0x174659)
    ]

    var body: some View {
        let size = tile.bounds.size
        let short = min(size.width, size.height)
        let large = short >= 105 && size.width >= 133
        let node = tile.node
        let colors = Self.colors[tile.rank % Self.colors.count]
        let shape = RoundedRectangle(cornerRadius: min(13, short * 0.12), style: .continuous)
        Button(action: action) {
            ZStack {
                shape.fill(LinearGradient(colors: [Color(hex: colors.0), Color(hex: colors.1)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(shape.fill(.white.opacity(active ? 0.16 : 0)))
                    .overlay(shape.strokeBorder(.white.opacity(active ? 0.96 : 0.21), lineWidth: active ? 2 : 0.7))
                VStack(spacing: large ? 6 : 3) {
                    if (large || (short >= 23 && (size.width < 57 || size.height >= 74))) {
                        if node.directory {
                            FolderGlyph(size: large ? min(56, short * 0.24) : min(24, short * 0.48),
                                        active: active, motion: motion, tint: Color(hex: 0xc3ebff))
                        } else {
                            Image(systemName: node.flags.contains(.link) ? "link" : "doc.fill")
                                .font(.system(size: large ? 27 : 13))
                        }
                    }
                    if size.width >= 57 && size.height >= 25 {
                        Text(node.name)
                            .font(.system(size: large ? 16 : 11, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        if size.height >= 45 {
                            Text(node.sizeLabel)
                                .font(.system(size: large ? 13 : 10, weight: .medium))
                                .monospacedDigit().foregroundStyle(.white.opacity(0.87))
                                .lineLimit(1).minimumScaleFactor(0.72)
                        }
                    }
                }
                .frame(width: max(0, size.width - 14))
                .offset(y: active && large && motion ? -2 : 0)
            }
            .padding(min(2, short * 0.04))
            .frame(width: size.width, height: size.height).clipped()
            .contentShape(Rectangle())
            .animation(motion ? .easeOut(duration: 0.15) : nil, value: active)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(node.path), \(node.measurement(category: nil))")
        .accessibilityHint(node.storageNote ?? "Show details")
    }
}
