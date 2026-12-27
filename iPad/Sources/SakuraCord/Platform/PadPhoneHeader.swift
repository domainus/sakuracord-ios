import SwiftUI

/// The toolbar supplies the button's glass and touch target.
struct PadSidebarLabel: View {
    let count: Int

    var body: some View {
        Image(systemName: "sidebar.leading")
            .overlay(alignment: .topTrailing) {
                if count > 0 {
                    Text(count > 99 ? "99+" : "\(count)")
                        .font(.caption2.bold())
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 17, minHeight: 17)
                        .background(MentionRed.color, in: Capsule())
                        .fixedSize()
                        .offset(x: 14, y: -18)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Toggle Sidebar")
            .accessibilityValue(count > 0 ? "\(count) unread" : "")
    }
}
