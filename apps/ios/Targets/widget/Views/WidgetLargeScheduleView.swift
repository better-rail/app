import SwiftUI

struct WidgetLargeScheduleView: View {
    let upcomingTrains: [UpcomingTrain]
    let status: TrainDetail.Status

    private var message: LocalizedStringKey {
        switch status {
        case .failed: "Something went wrong."
        case .unconfigured: "Edit the widget to choose your stations."
        default: "No more trains for today."
        }
    }

    var body: some View {
        if upcomingTrains.isEmpty {
            VStack {
                Spacer()
                Image(systemName: "tram").padding(.vertical, 1).font(.system(size: 24))
                Text(message)
                Spacer()
            }.padding(.bottom, 16)
        } else {
            WidgetScheduleTable(upcomingTrains: upcomingTrains, compact: true)
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 10)
        }
    }
}
