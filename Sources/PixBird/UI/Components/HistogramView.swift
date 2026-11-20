import SwiftUI

/// Compact RGB + luminance histogram drawn from `AppState.histogram`.
/// Channels are composited additively (like a real histogram overlay); the luma curve is
/// stroked in white. Clipping indicators sit in the header.
struct HistogramView: View {
    let histogram: HistogramData

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            plot
                .frame(height: 72)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.plot)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .padding(.top, 2)
        .padding(.bottom, 13)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.t("editor.histogram.title"))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(L.t("editor.histogram.title").uppercased())
                .font(.pbSectionLabel)
                .tracking(1.3)
                .foregroundStyle(Theme.textTertiary)
            Spacer(minLength: 6)
            clipIndicator(
                label: L.t("editor.histogram.shadows"),
                tooltip: L.t("editor.histogram.shadows.tooltip"),
                value: histogram.shadowClip,
                tint: Theme.shadowClip
            )
            clipIndicator(
                label: L.t("editor.histogram.highlights"),
                tooltip: L.t("editor.histogram.highlights.tooltip"),
                value: histogram.highlightClip,
                tint: Theme.highlightClip
            )
        }
    }

    private func clipIndicator(label: String, tooltip: String, value: Double, tint: Color) -> some View {
        let isClipping = value > 0.002
        return HStack(spacing: 3) {
            Circle()
                .fill(isClipping ? tint : Color.white.opacity(0.16))
                .frame(width: 4.5, height: 4.5)
            Text("\(label) \(percent(value))")
                .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                .foregroundStyle(isClipping ? tint.opacity(0.95) : Theme.textTertiary)
        }
        .help(tooltip)
    }

    private func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100)
    }

    private var plot: some View {
        ZStack {
            if histogram.isAvailable {
                Canvas { context, size in
                    draw(in: &context, size: size)
                }
            } else {
                Text(L.t("editor.histogram.analysing"))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        guard histogram.isAvailable, size.width > 4, size.height > 4 else { return }

        // Vertical quarter grid.
        var grid = Path()
        for step in 1..<4 {
            let x = size.width * CGFloat(step) / 4
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
        }
        for step in 1..<3 {
            let y = size.height * CGFloat(step) / 3
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(grid, with: .color(.white.opacity(0.038)), lineWidth: 1)

        // Luminance body: a soft white mound behind the colour channels.
        if histogram.luma.count > 1 {
            let lumaPoints = plotPoints(smoothed(histogram.luma), size: size)
            let lumaArea = filledArea(lumaPoints, size: size)
            context.fill(
                lumaArea,
                with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.13), Color.white.opacity(0.015)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            context.stroke(
                smoothedPath(lumaPoints),
                with: .color(.white.opacity(0.28)),
                lineWidth: 0.9
            )
        }

        // RGB channels as crisp scope traces with a faint glow.
        let channels: [(Color, [Double])] = [
            (Color(hex: 0xFF5A4E), histogram.red),
            (Color(hex: 0x4FE07D), histogram.green),
            (Color(hex: 0x4C93FF), histogram.blue)
        ]
        context.blendMode = .plusLighter
        for (tint, values) in channels where values.count > 1 {
            let path = smoothedPath(plotPoints(smoothed(values), size: size))
            context.stroke(path, with: .color(tint.opacity(0.12)), lineWidth: 3.4)
            context.stroke(path, with: .color(tint.opacity(0.72)), lineWidth: 1.1)
        }
        context.blendMode = .normal

        // Baseline.
        var baseline = Path()
        baseline.move(to: CGPoint(x: 0, y: size.height - 0.5))
        baseline.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
        context.stroke(baseline, with: .color(.white.opacity(0.06)), lineWidth: 1)
    }

    /// Two passes of a 1-2-1 kernel: removes bin jitter without hiding the distribution.
    private func smoothed(_ values: [Double]) -> [Double] {
        guard values.count > 2 else { return values }
        var result = values
        for _ in 0..<2 {
            var next = result
            for index in 1..<(result.count - 1) {
                next[index] = (result[index - 1] + 2 * result[index] + result[index + 1]) / 4
            }
            result = next
        }
        return result
    }

    private func plotPoints(_ values: [Double], size: CGSize) -> [CGPoint] {
        let count = values.count
        guard count > 1 else { return [] }
        let topInset: CGFloat = 3
        let usableHeight = size.height - topInset - 1
        return values.enumerated().map { index, value in
            let x = CGFloat(index) / CGFloat(count - 1) * size.width
            let y = topInset + (1 - CGFloat(min(max(value, 0), 1))) * usableHeight
            return CGPoint(x: x, y: y)
        }
    }

    private func filledArea(_ points: [CGPoint], size: CGSize) -> Path {
        var path = smoothedPath(points)
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: size.height))
        path.closeSubpath()
        return path
    }

    /// Catmull-Rom-ish smoothing: good enough for a histogram, cheap to compute.
    private func smoothedPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard points.count > 2 else {
            if let first = points.first {
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
            }
            return path
        }
        path.move(to: points[0])
        for index in 0..<(points.count - 1) {
            let p0 = index > 0 ? points[index - 1] : points[index]
            let p1 = points[index]
            let p2 = points[index + 1]
            let p3 = index + 2 < points.count ? points[index + 2] : p2
            let cp1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let cp2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: cp1, control2: cp2)
        }
        return path
    }
}

private extension CGPoint {
    static func + (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    static func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }
}
