import SwiftUI

/// `app/active-ride`: the live ride's route details in a page sheet, its route from the ride itself. The sheet's close
/// button comes from the modal host, white over the photo as RN's `headerLeft`.
struct ActiveRideScreen: View {
    var body: some View {
        RouteDetailsScreen(kind: .activeRide)
    }
}
