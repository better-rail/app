import BetterRailKit
import BetterRailUI
import SwiftUI

/// `voucher-order-screen.tsx`, the first step: the mobile number Israel Rail texts the code and the voucher to.
struct VoucherOrderScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var isSending = false
    @State private var error: String?

    var body: some View {
        Group {
            if let train = environment.navigationParams.voucherTrain {
                VoucherOrderContent(
                    train: train, savedPhone: environment.vouchers.phone, isSending: isSending, error: $error,
                    sendCode: sendCode)
            }
        }
        .voucherScreen(title: Localized.string("voucher.orderTitle"))
        .onAppear { environment.telemetry.track("voucher_started") }
    }

    private func sendCode(_ phone: String) {
        // The phone pad has no return key, but a fast second tap lands before the button disables
        guard !isSending else { return }
        guard let normalized = VoucherHelpers.normalizeIsraeliMobile(phone) else {
            error = Localized.string("voucher.invalidPhone")
            return
        }
        error = nil
        isSending = true
        let request = router.voucherRequest()
        Task {
            defer { isSending = false }
            do {
                try await VoucherFlow.api(environment).sendCode(phone: normalized)
                try? environment.vouchers.setPhone(normalized)
                environment.telemetry.track("voucher_code_sent")
                router.complete(request, opening: .voucher(.code(phone: normalized)))
            } catch {
                self.error = VoucherFlow.errorText(error)
                VoucherFlow.trackFailure("send_code", error, telemetry: environment.telemetry)
            }
        }
    }
}

struct VoucherOrderContent: View {
    let train: Train
    let savedPhone: String
    let isSending: Bool
    @Binding var error: String?
    let sendCode: (String) -> Void

    @State private var phone: String
    @FocusState private var isFocused: Bool
    @Environment(\.appTheme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection

    init(train: Train, savedPhone: String, isSending: Bool, error: Binding<String?>, sendCode: @escaping (String) -> Void) {
        self.train = train
        self.savedPhone = savedPhone
        self.isSending = isSending
        _error = error
        self.sendCode = sendCode
        _phone = State(initialValue: savedPhone)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VoucherHero(
                    trainNumber: train.trainNumber, departureTime: train.departureTime, arrivalTime: train.arrivalTime,
                    fromStationId: train.originStationId, toStationId: train.destinationStationId, height: 176)
                    .padding(.bottom, Spacing[4])

                Text(Localized.string("voucher.phoneTitle"))
                    .font(.heebo(24, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(theme.colors.text)
                Text(Localized.string("voucher.phoneHint"))
                    .font(.heebo(15))
                    .foregroundStyle(theme.colors.label)
                    .padding(.top, 4)
                    .padding(.bottom, Spacing[4])

                phoneField

                // Reserved even when empty, so an error doesn't shift the button
                Text(error ?? " ")
                    .font(.heebo(13, weight: .semibold))
                    .foregroundStyle(theme.colors.error)
                    .frame(minHeight: 20, alignment: .top)
                    .padding(.top, 6)

                Button { sendCode(phone) } label: {
                    if isSending { ProgressView().tint(theme.colors.whiteText.color) } else {
                        Text(Localized.string("voucher.sendCode"))
                    }
                }
                .buttonStyle(.themedGlass())
                .disabled(isSending || phone.isEmpty)
                .accessibilityIdentifier("voucher-send-code")

                Text(Localized.string("voucher.privacyNote"))
                    .font(.heebo(13))
                    .foregroundStyle(theme.colors.label)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing[3])
            }
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .padding(Spacing[4])
            .padding(.bottom, Spacing[5] - Spacing[4])
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { if savedPhone.isEmpty { isFocused = true } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voucher-order-screen")
    }

    private var phoneField: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return TextField(
            "", text: $phone,
            prompt: Text(verbatim: "050-123-4567").foregroundStyle(theme.colors.placeholder))
            .font(.heebo(20, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(theme.colors.text)
            .keyboardType(.phonePad)
            .textContentType(.telephoneNumber)
            .focused($isFocused)
            // RN's natural alignment puts the number on the right in Hebrew; UIKit would align digits left there
            .multilineTextAlignment(layoutDirection == .rightToLeft ? .trailing : .leading)
            .environment(\.layoutDirection, .leftToRight)
            .padding(.horizontal, Spacing[4])
            .frame(height: 56)
            .background(theme.colors.inputBackground, in: shape)
            .overlay {
                if error != nil {
                    shape.strokeBorder(theme.colors.error, lineWidth: 1.5)
                } else {
                    shape.strokeBorder(theme.colors.separator, lineWidth: 1 / 3)
                }
            }
            .onChange(of: phone) { error = nil }
            .accessibilityLabel(Localized.string("voucher.phoneTitle"))
            .accessibilityIdentifier("voucher-phone")
    }
}

#if DEBUG
#Preview("Voucher order") {
    @Previewable @State var error: String? = nil
    NavigationStack {
        VoucherOrderContent(train: Train.voucherPreview, savedPhone: "", isSending: false, error: $error) { _ in }
            .voucherScreen(title: "Voucher order")
    }
    .appLanguage(.hebrew)
}
#endif
