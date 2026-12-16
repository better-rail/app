import SwiftUI
import WidgetKit

enum CircularProgressContent {
    case icon
    case time
}

struct CircularProgressView: View {
    var vm: ActivityViewModel
    var content: CircularProgressContent
    var tintColor: Color

    private var iconName: String {
        vm.status == .inExchange ? "arrow.left.arrow.right" : "train.side.front.car"
    }

    var body: some View {
        // A pushed state can end before it started (a late push); the ring then shows full
        let start = min(vm.statusStartDate, vm.statusEndDate)
        ZStack {
            ProgressView(
                timerInterval: start...vm.statusEndDate, countsDown: false, label: {}, currentValueLabel: { EmptyView() }
            )
            .progressViewStyle(.circular)
            .tint(tintColor)

            if content == .time && !vm.isStale && vm.context.attributes.frequentPushesEnabled && vm.minutesLeft < 100 {
                Text(String(vm.minutesLeft))
                    .font(.system(size: 11, weight: .semibold))
                    .contentTransition(.numericText())
            } else {
                Image(systemName: iconName).font(.system(size: 8.0))
                    .scaleEffect(x: vm.isRTL ? -1 : 1, y: 1, anchor: .center)
            }
        }
    }
}
