import AppKit
import SwiftUI

/// A precise, professional slider row: name on the left, hairline track in the middle,
/// live monospaced value on the right.
///
/// - Drag anywhere on the track to set a value; hold `⌥` while dragging for fine control.
/// - Double-click the name, value or track to return the parameter to its default.
struct PBSliderRow: View {
    let title: String
    let range: ClosedRange<Double>
    let neutralValue: Double
    var bipolar: Bool = false
    var step: Double = 1
    var isEnabled: Bool = true
    var horizontalPadding: CGFloat = Theme.Layout.railPadding
    let format: (Double) -> String
    @Binding var value: Double

    @State private var isDragging = false
    @State private var isHovering = false
    @State private var dragOriginValue: Double?
    @State private var dragOriginX: CGFloat = 0

    private var isModified: Bool {
        abs(value - neutralValue) > 0.0001
    }

    var body: some View {
        HStack(spacing: 8) {
            nameLabel
            track
            valueLabel
        }
        .frame(height: 26)
        .padding(.horizontal, horizontalPadding)
        .opacity(isEnabled ? 1 : 0.32)
        .allowsHitTesting(isEnabled)
        .onHover { isHovering = $0 }
        .help(L.f("editor.slider.tooltip", title))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = clamped(value + step * 20)
            case .decrement: value = clamped(value - step * 20)
            @unknown default: break
            }
        }
    }

    // MARK: Pieces

    private var nameLabel: some View {
        Text(title)
            .font(.pbLabel)
            .foregroundStyle(nameColor)
            .lineLimit(1)
            .frame(width: 64, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { reset() }
    }

    private var valueLabel: some View {
        Text(format(value))
            .font(.pbValue)
            .foregroundStyle(valueColor)
            .lineLimit(1)
            .frame(width: 42, alignment: .trailing)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { reset() }
    }

    private var track: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let knob: CGFloat = 11
            let usable = max(1, width - knob)
            let knobCenter = knob / 2 + usable * fraction
            let startCenter = knob / 2 + usable * (bipolar ? 0.5 : 0)
            let fillWidth = abs(knobCenter - startCenter)
            let fillCenter = (knobCenter + startCenter) / 2

            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: width, height: 3)
                    .position(x: width / 2, y: 10)

                if bipolar {
                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 1, height: 7)
                        .position(x: width / 2, y: 10)
                }

                Capsule()
                    .fill(fillColor)
                    .frame(width: fillWidth, height: 3)
                    .position(x: fillCenter, y: 10)

                if isHovering || isDragging {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        .frame(width: 17, height: 17)
                        .position(x: knobCenter, y: 10)
                }

                Circle()
                    .fill(Color.white.opacity(0.96))
                    .frame(width: knob, height: knob)
                    .overlay(
                        Circle().strokeBorder(
                            isDragging ? Theme.accent.opacity(0.95) : Color.black.opacity(0.18),
                            lineWidth: isDragging ? 1.5 : 0.5
                        )
                    )
                    .shadow(color: .black.opacity(0.45), radius: 1.2, y: 0.6)
                    .scaleEffect(isDragging ? 1.18 : (isHovering ? 1.08 : 1))
                    .position(x: knobCenter, y: 10)
                    .animation(.easeOut(duration: 0.12), value: isDragging)
                    .animation(.easeOut(duration: 0.12), value: isHovering)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { reset() }
            .gesture(dragGesture(width: width, usable: usable))
        }
        .frame(height: 20)
    }

    // MARK: Interaction

    private func dragGesture(width: CGFloat, usable: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                isDragging = true
                if dragOriginValue == nil {
                    let startFraction = fraction(at: gesture.startLocation.x, width: width, usable: usable)
                    let startValue = range.lowerBound + (range.upperBound - range.lowerBound) * startFraction
                    dragOriginValue = snapped(startValue)
                    dragOriginX = gesture.startLocation.x
                    setValue(dragOriginValue ?? value)
                }
                let delta = gesture.location.x - dragOriginX
                let span = range.upperBound - range.lowerBound
                let fine = NSEvent.modifierFlags.contains(.option)
                let sensitivity: Double = fine ? 0.18 : 1
                let candidate = (dragOriginValue ?? value) + Double(delta / usable) * span * sensitivity
                setValue(candidate)
            }
            .onEnded { _ in
                isDragging = false
                dragOriginValue = nil
            }
    }

    // MARK: Helpers

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return CGFloat((value - range.lowerBound) / span).clampedFraction()
    }

    private func fraction(at x: CGFloat, width: CGFloat, usable: CGFloat) -> CGFloat {
        guard usable > 0 else { return 0 }
        return ((x - 5.5) / usable).clampedFraction()
    }

    private func snapped(_ raw: Double) -> Double {
        guard step > 0 else { return raw }
        return (raw / step).rounded() * step
    }

    private func clamped(_ raw: Double) -> Double {
        min(max(raw, range.lowerBound), range.upperBound)
    }

    /// Avoids redundant writes (and therefore redundant preview renders) while dragging.
    private func setValue(_ raw: Double) {
        let next = clamped(snapped(raw))
        guard abs(next - value) > 1e-9 else { return }
        value = next
    }

    private func reset() {
        withAnimation(.easeOut(duration: 0.18)) {
            value = neutralValue
        }
    }

    // MARK: Colours

    private var nameColor: Color {
        if isHovering || isDragging { return Theme.textPrimary }
        return isModified ? Theme.textSecondary : Theme.textTertiary
    }

    private var valueColor: Color {
        if isDragging { return Theme.accent }
        if isHovering { return Theme.textPrimary }
        return isModified ? Theme.textSecondary : Theme.textTertiary
    }

    private var fillColor: Color {
        if isDragging || isHovering { return Theme.accent.opacity(0.85) }
        return Theme.accent.opacity(0.55)
    }
}

private extension CGFloat {
    func clampedFraction() -> CGFloat {
        Swift.min(Swift.max(self, 0), 1)
    }
}
