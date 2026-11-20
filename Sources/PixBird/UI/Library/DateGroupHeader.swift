import SwiftUI

/// Small caps section label, count and hairline rule introducing one date group.
struct DateGroupHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(1.35)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)

            Text("\(count)")
                .font(.system(size: 9.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.white.opacity(0.055), in: Capsule())

            HLine()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L.f(
            count == 1 ? "library.group.a11y.one" : "library.group.a11y.other",
            title,
            count
        ))
    }
}
