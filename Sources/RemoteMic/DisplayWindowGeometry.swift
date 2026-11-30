import CoreGraphics

enum DisplayWindowGeometry {
    /// Keep the window's size where possible and its position within the free
    /// space around it. A smaller display may require fitting the window.
    static func targetFrame(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        let size = CGSize(width: min(window.width, target.width), height: min(window.height, target.height))
        func fraction(_ offset: CGFloat, _ available: CGFloat) -> CGFloat {
            available > 0 ? min(1, max(0, offset / available)) : 0.5
        }
        let x = fraction(window.minX - source.minX, source.width - window.width)
        let y = fraction(window.minY - source.minY, source.height - window.height)
        return CGRect(x: target.minX + x * (target.width - size.width),
                      y: target.minY + y * (target.height - size.height),
                      width: size.width, height: size.height)
    }
}
