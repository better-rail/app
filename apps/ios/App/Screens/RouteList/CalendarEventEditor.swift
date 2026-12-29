import BetterRailUI
import EventKit
import EventKitUI
import SwiftUI

/// The system's new event form for a route (`addRouteToCalendar` in `calendar-helpers.ts`). The form runs out of
/// process, so it needs no calendar permission, which RN's `addEventWithForm` asked for first.
struct CalendarEventEditor: UIViewControllerRepresentable {
    let draft: CalendarEventDraft
    /// true when the event was saved
    let onFinish: (Bool) -> Void

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.startDate = draft.startDate
        event.endDate = draft.endDate
        event.location = draft.location
        event.notes = draft.notes
        event.url = draft.url
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) {
            self.onFinish = onFinish
        }

        func eventEditViewController(
            _ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction
        ) {
            onFinish(action == .saved)
        }
    }
}

/// A route's calendar event waiting for the form
struct CalendarRequest: Identifiable {
    let id = UUID()
    let draft: CalendarEventDraft
}
