import SwiftUI

struct CountdownView: View {
    let minutesLeft: Int
    let delay: Int

    var color: Color {
        delay == 0 ? .green : Color(uiColor: .label)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4.0) {
            Text(String(minutesLeft))
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .contentTransition(.numericText())
            Text("min").font(.system(size: 20, weight: .bold, design: .rounded))
        }.foregroundColor(color)
    }
}
