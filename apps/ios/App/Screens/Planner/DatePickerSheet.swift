import BetterRailKit
import BetterRailUI
import SwiftUI
import UIKit

/// `date-picker-modal.ios.tsx`: leave at / arrive at, a date and time wheel in 15-minute steps from now, and OK. The
/// date commits on OK only, so the planner's prefetch doesn't refetch on every wheel tick; the date type applies at
/// once, as in RN. Dragging the sheet away cancels.
struct DatePickerSheet: View {
    let initialDate: Date
    @Binding var dateType: DateType
    var onConfirm: (Date) -> Void

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @State private var date: Date
    @State private var height: CGFloat = 340
    /// The sheet adds the bottom safe area to a height detent; RN's card ends right under OK
    @State private var bottomInset: CGFloat = 0
    @State private var typeChanges = 0
    private let minimumDate = Date.now

    init(initialDate: Date, dateType: Binding<DateType>, onConfirm: @escaping (Date) -> Void) {
        self.initialDate = initialDate
        _dateType = dateType
        self.onConfirm = onConfirm
        _date = State(initialValue: initialDate)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(selection: $dateType) {
                Text(Localized.string("plan.leaveAt")).tag(DateType.departure)
                Text(Localized.string("plan.arriveAt")).tag(DateType.arrival)
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Spacing[3])
            .padding(.top, 15)
            .onChange(of: dateType) { typeChanges += 1 }

            // RN's header tucks the wheel 6pt under the segments
            WheelDateTimePicker(date: $date, minimumDate: minimumDate, locale: language.dateLocale)
                .frame(height: 216)
                .padding(.top, -6)
                .padding(.bottom, 7)

            Divider()
            Button {
                onConfirm(date)
            } label: {
                Text(Localized.string("common.ok"))
                    .font(.system(size: 20))
                    .frame(maxWidth: .infinity, minHeight: 57)
                    .contentShape(.rect)
            }
            .tint(Color(uiColor: .systemBlue))
        }
        .haptic(.impactLight, trigger: typeChanges)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .bottom)
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.safeAreaInsets.bottom, initial: true) { bottomInset = $1 }
            }
        }
        .presentationDetents([.height(max(height - bottomInset, 200))])
        // RN's picker card is opaque, white or #0E0E0E
        .presentationBackground(colorScheme == .dark ? Color(red: 14 / 255, green: 14 / 255, blue: 14 / 255) : .white)
    }
}

/// `UIDatePicker` in wheels style: SwiftUI's `DatePicker` has no minute interval.
private struct WheelDateTimePicker: UIViewRepresentable {
    @Binding var date: Date
    let minimumDate: Date
    let locale: Locale

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .dateAndTime
        picker.preferredDatePickerStyle = .wheels
        picker.minuteInterval = 15
        // The planned time is Israel wall-clock time (the kit's rule, as on Android), whatever the device's zone
        picker.calendar = IsraelTime.calendar
        picker.timeZone = IsraelTime.timeZone
        picker.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return picker
    }

    func updateUIView(_ picker: UIDatePicker, context: Context) {
        context.coordinator.date = $date
        picker.locale = locale
        picker.minimumDate = minimumDate
        if picker.date != date { picker.date = date }
    }

    func makeCoordinator() -> Coordinator { Coordinator(date: $date) }

    @MainActor final class Coordinator: NSObject {
        var date: Binding<Date>

        init(date: Binding<Date>) {
            self.date = date
        }

        @objc func changed(_ picker: UIDatePicker) {
            date.wrappedValue = picker.date
        }
    }
}

extension AppLanguage {
    /// RN's `dateLocale`, which the date picker takes
    var dateLocale: Locale {
        switch self {
        case .hebrew: Locale(identifier: "he-IL")
        case .arabic: Locale(identifier: "ar-IL")
        case .russian: Locale(identifier: "ru-IL")
        case .english: Locale(identifier: "en-US")
        }
    }
}

#Preview("Date picker") {
    @Previewable @State var dateType = DateType.departure
    Color.clear.sheet(isPresented: .constant(true)) {
        DatePickerSheet(initialDate: .now, dateType: $dateType) { _ in }
    }
    .appLanguage(.hebrew)
}
