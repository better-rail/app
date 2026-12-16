import SwiftUI

extension ButtonStyle where Self == UnstyledButtonStyle {
    /// No press or disabled look, as RN's `Pressable`: route cards (the context menu lift is the feedback) and labels
    /// whose interactive glass reacts itself
    static var unstyled: UnstyledButtonStyle { UnstyledButtonStyle() }
}

struct UnstyledButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
