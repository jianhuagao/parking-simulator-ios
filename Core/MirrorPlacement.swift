import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Bounds for a mirror's centre. Saved coordinates are fractions of
/// this region so a rotation or camera change cannot strand the mirror.
struct MirrorPlacement {
    let region: CGRect
    let home: CGPoint

    init(screen: CGSize, safe: CGRect, lens: CGSize, left: Bool,
         margin: CGFloat, centreY: CGFloat) {
        let halfW = lens.width / 2 + 5
        let halfH = lens.height / 2 + 5
        let nearEdge = left ? safe.minX : screen.width / 2
        let farEdge = left ? screen.width / 2 : safe.maxX
        let minX = nearEdge + halfW + 3
        let maxX = max(minX, farEdge - halfW - 3)
        let minY = safe.minY + 64 + halfH
        let maxY = max(minY, min(safe.maxY - 10, screen.height - 26) - 156 - halfH)
        region = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let x = left ? nearEdge + margin + lens.width / 2 : farEdge - margin - lens.width / 2
        home = CGPoint(x: min(maxX, max(minX, x)), y: min(maxY, max(minY, centreY)))
    }

    func centre(_ fraction: CGPoint?, drag: CGSize = .zero) -> CGPoint {
        let x = fraction.map { region.minX + region.width * $0.x } ?? home.x
        let y = fraction.map { region.minY + region.height * $0.y } ?? home.y
        return CGPoint(x: min(region.maxX, max(region.minX, x + drag.width)),
                       y: min(region.maxY, max(region.minY, y + drag.height)))
    }

    func moved(_ fraction: CGPoint?, by drag: CGSize) -> CGPoint {
        let end = centre(fraction, drag: drag)
        return CGPoint(x: (end.x - region.minX) / max(1, region.width),
                       y: (end.y - region.minY) / max(1, region.height))
    }
}

/// In hidden-car mode reserve the same camera area in both gears.
/// Portrait uses one row. Landscape keeps a lane open in the middle.
struct WindshieldLayout {
    let solo: CGRect
    let front: CGRect
    let rear: CGRect
    let viewport: CGRect
    let mirrorSize: CGSize
    let mirrorY: CGFloat

    init(screen: CGSize, safe: CGRect, banner: CGFloat, mirrors: Bool, fit: Bool) {
        let top = safe.minY + banner
        let bottom = min(safe.maxY - 10, screen.height - 26) - 162
        if screen.width > screen.height {
            let y = safe.minY + 66
            let available = max(98, bottom - y)
            let lensH = min(86, max(42, (available - 16) * 0.42))
            mirrorSize = CGSize(width: lensH / 0.72, height: lensH)
            let side = min(204, safe.width * 0.275)
            let maxH = min((side - 16) * 0.57, available - (mirrors ? lensH + 16 : 0))
            let h = max(42, maxH)
            let w = h / 0.57
            front = CGRect(x: safe.minX + 10, y: y, width: w, height: h)
            solo = front
            rear = CGRect(x: safe.maxX - w - 10, y: y, width: w, height: h)
            mirrorY = y + h + 11 + lensH / 2
            viewport = CGRect(x: safe.minX + side, y: top, width: safe.width - 2 * side,
                              height: max(100, safe.maxY - top - 6))
        } else {
            let lensW = min(116, safe.width * 0.23)
            mirrorSize = CGSize(width: lensW, height: lensW * 0.72)
            let strip = mirrors ? mirrorSize.height + 16 : 0
            let rowH = min(172, min((safe.width - 24) * 0.33, max(72, (bottom - top - strip) * 0.36)))
            let width = min(safe.width - 24, rowH / (0.57 * 0.58))
            let mainW = width * 0.58, smallW = width * 0.42
            let centre = top + rowH / 2
            solo = CGRect(x: safe.midX - rowH, y: top, width: rowH * 2, height: rowH)
            front = CGRect(x: safe.midX - width / 2 - 4, y: centre - smallW * 0.285,
                           width: smallW, height: smallW * 0.57)
            rear = CGRect(x: front.maxX + 8, y: centre - mainW * 0.285,
                          width: mainW, height: mainW * 0.57)
            mirrorY = fit ? bottom - strip / 2 : max(screen.height * 0.40 + 16,
                                                       solo.maxY + 12 + mirrorSize.height / 2)
            let mapY = solo.maxY + 8
            viewport = CGRect(x: safe.minX + 6, y: mapY, width: safe.width - 12,
                              height: max(80, bottom - strip - mapY - 6))
        }
    }
}
