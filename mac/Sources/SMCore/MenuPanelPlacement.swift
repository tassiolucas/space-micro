import CoreGraphics
import Foundation

/// Where the menu-bar panel goes: right under the status item that was clicked, on that item's screen,
/// top-aligned and exactly as tall as its content (screen coordinates, origin at the bottom left, as in
/// AppKit). Pure, so the rules are tested without a screen.
public enum MenuPanelPlacement {
    /// Space between the menu bar and the panel's top edge.
    public static let gap: CGFloat = 4
    /// Space kept between the panel and the edges of the screen's visible area.
    public static let margin: CGFloat = 8

    /// - Parameters:
    ///   - anchor: the status item button's frame in screen coordinates.
    ///   - content: the panel's fitting size.
    ///   - visibleFrame: the anchor screen's `visibleFrame` (below the menu bar, above the Dock).
    public static func frame(anchor: CGRect, content: CGSize, visibleFrame: CGRect) -> CGRect {
        let width = min(content.width, max(0, visibleFrame.width - 2 * margin))
        let top = min(anchor.minY - gap, visibleFrame.maxY)
        let maxHeight = max(0, top - visibleFrame.minY - margin)
        let height = min(content.height, maxHeight)
        let left = min(max(anchor.midX - width / 2, visibleFrame.minX + margin), visibleFrame.maxX - margin - width)
        return CGRect(x: left.rounded(), y: (top - height).rounded(), width: width.rounded(), height: height.rounded())
    }

    /// The screen (index into `screens`, as full frames) the anchor lies on: the one containing its centre,
    /// else the one it overlaps most, else the first.
    public static func screenIndex(for anchor: CGRect, screens: [CGRect]) -> Int? {
        guard !screens.isEmpty else { return nil }
        let centre = CGPoint(x: anchor.midX, y: anchor.midY)
        if let i = screens.firstIndex(where: { $0.contains(centre) }) { return i }
        let areas = screens.map { s -> CGFloat in
            let r = s.intersection(anchor)
            return r.isNull ? 0 : r.width * r.height
        }
        if let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 { return best }
        return 0
    }
}
