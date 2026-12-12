import BetterRailKit
import BetterRailUI
import SwiftUI
import UIKit

/// As in `date-picker-modal.ios.tsx`, leave/arrive changes immediately. The date stays local while the wheel scrolls
/// (no route prefetch per tick) and is committed when the sheet goes away, by the checkmark or a swipe.
struct DatePickerSheet: View {
    @Binding var dateType: DateType
    var onCommit: (Date) -> Void

    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PlannerDateDraft
    /// The segmented control's height, which the checkmark's circle takes
    @State private var controlHeight: CGFloat = 32
    private let wheelHeight: CGFloat = 192
    private let minimumDate = Date.now

    init(initialDate: Date, dateType: Binding<DateType>, onCommit: @escaping (Date) -> Void) {
        _dateType = dateType
        self.onCommit = onCommit
        _draft = State(initialValue: PlannerDateDraft(initialDate))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing[3]) {
                Picker(selection: $dateType) {
                    Text(Localized.string("plan.leaveAt")).tag(DateType.departure)
                    Text(Localized.string("plan.arriveAt")).tag(DateType.arrival)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlHeight = $0 }
                .haptic(.impactLight, trigger: dateType)

                confirmButton
            }
            .padding(.horizontal, Spacing[4])
            .padding(.top, Spacing[5])
            .padding(.bottom, Spacing[2])

            WheelDateTimePicker(date: $draft.selection, minimumDate: minimumDate, locale: language.dateLocale)
                // Keep both stations visible. UIKit draws the outer rows beyond a short wheel.
                .frame(height: wheelHeight)
                .contentShape(.rect)
                .mask {
                    LinearGradient(
                        colors: [.clear, .black, .black, .black, .clear],
                        startPoint: .top, endPoint: .bottom)
                }
        }
        // Start at the content height so the sheet doesn't resize partway through its slide.
        .presentationDetents([.height(Spacing[5] + controlHeight + Spacing[2] + wheelHeight)])
        .presentationDragIndicator(.visible)
        // Keep Find Routes in place behind the wheel without its blue tint showing through.
        .presentationBackground(.thickMaterial)
        .onDisappear(perform: commit)
    }

    private var confirmButton: some View {
        // 44pt to tap around a circle as tall as the segments
        let inset = max((44 - controlHeight) / 2, 0)
        return Button {
            commit()
            dismiss()
        } label: {
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: controlHeight, height: controlHeight)
                .glassEffect(
                    .regular.tint(theme.hasOwnColors ? theme.colors.primary.color : .blue).interactive(), in: .circle
                )
                .padding(inset)
                .contentShape(.rect)
                .padding(-inset)
        }
        .buttonStyle(.unstyled)
        .accessibilityLabel(Localized.string("common.ok"))
    }

    private func commit() {
        if let date = draft.commit(now: .now) { onCommit(date) }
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
