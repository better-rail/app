import BetterRailKit
import SwiftUI

/// The route card's surface (`route-card.tsx` `containerBase`): the input background, a 12pt continuous corner and a
/// faint shadow, padded 8 × 16 by default.
public struct ThemedCard<Content: View>: View {
    var padding: EdgeInsets
    var content: Content

    @Environment(\.appTheme) private var theme

    public init(
        padding: EdgeInsets = EdgeInsets(top: Spacing[2], leading: Spacing[4], bottom: Spacing[2], trailing: Spacing[4]),
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(theme.colors.inputBackground, in: .rect(cornerRadius: 12, style: .continuous))
            // RN's shadowOpacity 0.05 with the default 3pt radius
            .shadow(color: Palette.black.color.opacity(0.05), radius: 3)
    }
}

#Preview("Cards") {
    VStack(spacing: Spacing[3]) {
        ForEach([AccentTheme.default, .telAviv, .jerusalem, .haifa], id: \.self) { accent in
            let theme = AppTheme(accent: accent)
            ThemedCard {
                HStack {
                    Text(verbatim: "08:12").font(theme.routeTimeFont())
                    Spacer()
                    Text(verbatim: "09:03").font(theme.routeTimeFont())
                }
                .frame(height: 70)
            }
            .environment(\.appTheme, theme)
        }
    }
    .padding()
    .background(SemanticColors.base.background)
}
