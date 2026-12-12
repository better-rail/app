import BetterRailKit
import BetterRailUI
import SwiftUI

/// `voucher-code-screen.tsx`: the code Israel Rail texted. The full code is checked as soon as it's in; iOS offers it
/// from Messages above the keyboard.
struct VoucherCodeScreen: View {
    let phone: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var code = ""
    @State private var isVerifying = false
    @State private var error: String?
    @State private var resendIn = Self.resendCooldown
    @State private var resendNotice: String?
    @State private var isResending = false
    @State private var errorHaptic = 0

    static let codeLength = 5
    static let resendCooldown = 30

    var body: some View {
        VoucherCodeContent(
            phone: phone, code: $code, isVerifying: isVerifying, error: error, resendIn: resendIn,
            resendNotice: resendNotice, onCodeChange: onCodeChange, resend: resend,
            changeNumber: { router.popVoucherStep() }
        )
        .voucherScreen(title: "")
        .haptic(.error, trigger: errorHaptic)
        .task(id: resendIn) {
            guard resendIn > 0, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            resendIn -= 1
        }
    }

    private func onCodeChange(_ value: String) {
        // Autofill can report the full code twice; a second check of a spent code fails
        guard value.count == Self.codeLength, !isVerifying else { return }
        verify(value)
    }

    private func verify(_ enteredCode: String) {
        error = nil
        isVerifying = true
        let request = router.voucherRequest()
        Task {
            do {
                try await VoucherFlow.service(environment).verifyCode(phone: phone, code: enteredCode)
                environment.telemetry.track("voucher_code_verified", ["source": "typed"])
                // The code is spent, so going back from the next step returns to the phone number
                router.complete(request, opening: .voucher(.passengers(phone: phone)), replacingStep: true)
            } catch {
                errorHaptic += 1
                self.error = VoucherFlow.errorText(error)
                code = ""
                isVerifying = false
                VoucherFlow.trackFailure("verify", error, telemetry: environment.telemetry)
            }
        }
    }

    private func resend() {
        guard !isResending else { return }
        isResending = true
        error = nil
        resendNotice = nil
        resendIn = Self.resendCooldown
        Task {
            defer { isResending = false }
            do {
                try await VoucherFlow.service(environment).sendCode(phone: phone)
                resendNotice = Localized.string("voucher.codeResent")
                environment.telemetry.track("voucher_code_resent")
            } catch {
                VoucherFlow.trackFailure("resend", error, telemetry: environment.telemetry)
                self.error = VoucherFlow.errorText(error)
                // Nothing was sent, so there's nothing to wait for
                resendIn = 0
            }
        }
    }
}

struct VoucherCodeContent: View {
    let phone: String
    @Binding var code: String
    let isVerifying: Bool
    let error: String?
    let resendIn: Int
    let resendNotice: String?
    let onCodeChange: (String) -> Void
    let resend: () -> Void
    let changeNumber: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing[4]) {
                VStack(alignment: .leading, spacing: Spacing[4] - Spacing[2]) {
                    Text(Localized.string("voucher.codeTitle"))
                        .font(.heebo(24, weight: .bold))
                        .foregroundStyle(theme.colors.text)
                    subtitle
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                CodeInput(
                    value: $code, length: VoucherCodeScreen.codeLength, isEditable: !isVerifying,
                    hasError: error != nil && !isVerifying, onChange: onCodeChange)

                if isVerifying {
                    ProgressView().tint(theme.colors.label.color)
                }

                if let error {
                    Text(error)
                        .font(.heebo(15, weight: .semibold))
                        .foregroundStyle(theme.colors.error)
                        .multilineTextAlignment(.center)
                }

                if !isVerifying {
                    Button(action: resend) {
                        Text(
                            resendIn > 0
                                ? Localized.string("voucher.resendIn", resendIn) : Localized.string("voucher.resend")
                        )
                        .font(.heebo(15, weight: .semibold))
                        .foregroundStyle(resendIn > 0 ? theme.colors.label : theme.colors.accentText)
                        .padding(8)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(resendIn > 0)
                    .padding(-8)
                    .accessibilityIdentifier("voucher-resend")
                }

                if let resendNotice, !isVerifying {
                    Text(resendNotice)
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.greenText)
                        .multilineTextAlignment(.center)
                }
            }
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .padding(Spacing[4])
            .padding(.bottom, Spacing[5] - Spacing[4])
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voucher-code-screen")
    }

    /// "… sent a 5-digit code to 050-123-4567  Change number", the link inline after the text
    private var subtitle: some View {
        // Isolated left to right, so the dashes don't reorder the groups inside right-to-left text
        let formatted = "\u{2066}\(phone.prefix(3))-\(phone.dropFirst(3).prefix(3))-\(phone.dropFirst(6))\u{2069}"
        var text = AttributedString(Localized.string("voucher.codeSentTo", formatted) + "  ")
        text.foregroundColor = theme.colors.label.color
        var link = AttributedString(Localized.string("voucher.changeNumber"))
        link.font = .heebo(15, weight: .semibold)
        link.foregroundColor = theme.colors.accentText.color
        link.link = URL(string: "betterrail-voucher:change-number")
        return Text(text + link)
            .font(.heebo(15))
            .lineSpacing(21 - 15 * 1.2)
            .environment(\.openURL, OpenURLAction { _ in
                changeNumber()
                return .handled
            })
            .accessibilityIdentifier("voucher-code-subtitle")
    }
}

/// `code-input.tsx`: digit boxes over one hidden field, so the code autofill fills it in one go.
private struct CodeInput: View {
    @Binding var value: String
    let length: Int
    let isEditable: Bool
    let hasError: Bool
    let onChange: (String) -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        // Codes are read left to right in every language
        HStack(spacing: Spacing[2]) {
            ForEach(0..<length, id: \.self) { index in
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                Text(digit(at: index))
                    .font(.heebo(28, weight: .bold))
                    .foregroundStyle(theme.colors.text)
                    .frame(width: 50, height: 60)
                    .background(theme.colors.inputBackground, in: shape)
                    .overlay { shape.strokeBorder(borderColor(index), lineWidth: 2) }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .background {
            TextField("", text: $value)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($isFocused)
                .disabled(!isEditable)
                .foregroundStyle(.clear)
                .tint(.clear)
                .opacity(0.02)
                .accessibilityLabel(Localized.string("voucher.codeTitle"))
                .accessibilityIdentifier("voucher-code-input")
        }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .onChange(of: value) { _, text in
            let digits = String(text.filter(\.isASCIIDigit).prefix(length))
            if digits != text {
                value = digits
                return
            }
            onChange(digits)
        }
        // The field blurs while a code is checked; bring the keyboard back for the next attempt
        .onChange(of: isEditable, initial: true) { _, editable in if editable { isFocused = true } }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func digit(at index: Int) -> String {
        index < value.count ? String(value[value.index(value.startIndex, offsetBy: index)]) : ""
    }

    private func borderColor(_ index: Int) -> DynamicColor {
        if hasError { return theme.colors.error }
        if index == value.count, isEditable { return theme.colors.primary }
        return theme.colors.separator
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}

#if DEBUG
#Preview("Voucher code") {
    @Previewable @State var code = "12"
    NavigationStack {
        VoucherCodeContent(
            phone: "0501234567", code: $code, isVerifying: false, error: nil, resendIn: 24, resendNotice: nil,
            onCodeChange: { _ in }, resend: {}, changeNumber: {}
        )
        .voucherScreen(title: "")
    }
    .appLanguage(.hebrew)
}
#endif
