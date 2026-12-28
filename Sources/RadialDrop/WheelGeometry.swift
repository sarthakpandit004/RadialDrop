import AppKit

/// Shared drawing and hit-testing geometry for the radial wheel.
/// Visual gaps are cosmetic; hit testing still uses the full angular sector
/// so a drop never falls into a dead zone between slices.
enum WheelGeometry {
    static func sliceAngle(count: Int) -> CGFloat {
        guard count > 0 else { return 2 * .pi }
        return 2 * .pi / CGFloat(count)
    }

    /// Clockwise gap between neighbouring segments, in radians.
    static func gap(count: Int) -> CGFloat {
        switch count {
        case ...1: return 0
        case 2...6: return 3.4 * .pi / 180
        case 7...8: return 2.6 * .pi / 180
        case 9...10: return 2.0 * .pi / 180
        default: return 1.35 * .pi / 180
        }
    }

    /// Angles are clockwise from 12 o'clock.
    static func sliceIndex(at point: CGPoint, center: CGPoint, count: Int, inner: CGFloat, outer: CGFloat) -> Int? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = hypot(dx, dy)
        guard count > 0, distance >= inner - 6, distance <= outer + 16 else { return nil }

        var angle = atan2(dx, dy)
        if angle < 0 { angle += 2 * .pi }
        return Int(angle / sliceAngle(count: count)) % count
    }

    static func midAngle(index: Int, count: Int) -> CGFloat {
        (CGFloat(index) + 0.5) * sliceAngle(count: count)
    }

    static func point(center: CGPoint, radius: CGFloat, angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius * sin(angle), y: center.y + radius * cos(angle))
    }

    /// Inset annular sector with a small corner radius so each slice reads as its own part.
    static func segmentPath(center: CGPoint, inner: CGFloat, outer: CGFloat,
                            index: Int, count: Int, corner: CGFloat) -> NSBezierPath {
        let slice = sliceAngle(count: count)
        let gap = Self.gap(count: count)
        let start = CGFloat(index) * slice + gap / 2
        let end = CGFloat(index + 1) * slice - gap / 2
        return roundedSector(center: center, inner: inner, outer: outer, start: start, end: end, corner: corner)
    }

    private static func roundedSector(center: CGPoint, inner: CGFloat, outer: CGFloat,
                                      start: CGFloat, end: CGFloat, corner: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        let sweep = max(end - start, 0.01)
        let maxCorner = min(corner, (outer - inner) / 3, sweep * min(inner, outer) / 3)
        let c = max(maxCorner, 0)

        if c < 0.6 {
            path.move(to: point(center: center, radius: outer, angle: start))
            addArc(path, center: center, radius: outer, start: start, end: end)
            path.line(to: point(center: center, radius: inner, angle: end))
            addArc(path, center: center, radius: inner, start: end, end: start)
            path.close()
            return path
        }

        let outerInset = c / outer
        let innerInset = c / inner

        let outerStart = point(center: center, radius: outer, angle: start + outerInset)
        path.move(to: outerStart)
        addArc(path, center: center, radius: outer, start: start + outerInset, end: end - outerInset)

        path.line(to: point(center: center, radius: outer - c, angle: end))
        path.line(to: point(center: center, radius: inner + c, angle: end))
        path.line(to: point(center: center, radius: inner, angle: end - innerInset))

        addArc(path, center: center, radius: inner, start: end - innerInset, end: start + innerInset)

        path.line(to: point(center: center, radius: inner + c, angle: start))
        path.line(to: point(center: center, radius: outer - c, angle: start))
        path.line(to: outerStart)
        path.close()
        path.lineJoinStyle = .round
        return path
    }

    /// AppKit arcs are counter-clockwise from +x. Our angles are clockwise from +y.
    private static func addArc(_ path: NSBezierPath, center: CGPoint, radius: CGFloat, start: CGFloat, end: CGFloat) {
        let startDeg = 90 - start * 180 / .pi
        let endDeg = 90 - end * 180 / .pi
        path.appendArc(withCenter: center, radius: radius, startAngle: startDeg, endAngle: endDeg, clockwise: end > start)
    }
}
