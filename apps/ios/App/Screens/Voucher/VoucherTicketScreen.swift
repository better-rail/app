import BetterRailKit
import BetterRailUI
import CoreImage.CIFilterBuiltins
import SwiftUI

/// `voucher-screen.tsx`: the booked voucher as a boarding pass. Ordering can't be undone by going back, so the screen
/// has no back button or swipe-back; it only closes.
struct VoucherTicketScreen: View {
    let code: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var confirmsRemoval = false
    @State private var saveFailed = false

    var body: some View {
        let voucher = environment.vouchers.vouchers.first { $0.confirmationCode == code }
        let isRoot = router.isVoucherRoot(.voucher(.ticket(code: code)))
        Group {
            if let voucher {
                VoucherTicketContent(
                    voucher: voucher, remove: { confirmsRemoval = true }, done: { router.closeVoucherFlow() })
            }
        }
        // The order went through but its write failed: saving it again never orders again
        .task { saveFailed = environment.vouchers.isUnsaved(confirmationCode: code) }
        .alert(Localized.string("common.error"), isPresented: $saveFailed) {
            Button(Localized.string("common.cancel"), role: .cancel) {}
            Button(Localized.string("common.tryAgain")) {
                Task {
                    do { try await environment.vouchers.saveUnsaved() } catch { saveFailed = true }
                }
            }
        } message: {
            Text(Localized.string("voucher.genericError"))
        }
        .voucherScreen(
            title: voucher.map { Localized.string(VoucherHelpers.titleKey(fromStationId: $0.fromStationId)) } ?? "")
        .navigationBarBackButtonHidden()
        .toolbar {
            // The modal host gives the flow's first screen its close button
            if !isRoot {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Localized.string("common.close"), systemImage: "xmark") { router.closeVoucherFlow() }
                }
            }
        }
        .background(PopGestureBlocker())
        .onAppear { environment.telemetry.track("voucher_viewed") }
        .alert(Localized.string("voucher.removeTitle"), isPresented: $confirmsRemoval) {
            Button(Localized.string("common.cancel"), role: .cancel) {}
            Button(Localized.string("voucher.remove"), role: .destructive) {
                environment.telemetry.track("voucher_removed")
                try? environment.vouchers.remove(confirmationCode: code)
                router.closeVoucherFlow()
            }
        } message: {
            Text(Localized.string("voucher.removeMessage"))
        }
    }
}

struct VoucherTicketContent: View {
    let voucher: Voucher
    let remove: () -> Void
    let done: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private static let notchSize: CGFloat = 20

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: Spacing[4]) {
                    pass
                    Text(Localized.string("voucher.cancelHint"))
                        .font(.heebo(14))
                        .lineSpacing(20 - 14 * 1.2)
                        .foregroundStyle(theme.colors.label)
                        .multilineTextAlignment(.center)
                    // The app can't tell when a voucher was cancelled by SMS, so the rider clears it to order again
                    Button(action: remove) {
                        Text(Localized.string("voucher.removeCancelled"))
                            .font(.heebo(14, weight: .semibold))
                            .foregroundStyle(theme.colors.accentText)
                            .multilineTextAlignment(.center)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, -Spacing[3])
                    .accessibilityIdentifier("voucher-remove")
                    // Pinned to the bottom, below the scrollable voucher
                    Spacer(minLength: 0)
                    Button(Localized.string("common.done"), action: done)
                        .buttonStyle(.themedGlass())
                        .accessibilityIdentifier("voucher-done")
                }
                .dynamicTypeSize(...Typography.maxDynamicTypeSize)
                .padding(Spacing[4])
                .frame(minHeight: geometry.size.height)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voucher-ticket-screen")
    }

    /// A boarding pass: the trip on top, the scannable part below the tear line
    private var pass: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(spacing: 0) {
            VoucherHero(
                trainNumber: voucher.trainNumber, departureTime: voucher.departureTime,
                arrivalTime: voucher.arrivalTime, fromStationId: voucher.fromStationId,
                toStationId: voucher.toStationId, cornerRadius: 0)
            tearLine
            VStack(spacing: 0) {
                // Encodes the confirmation code, like the QR rail.co.il shows after ordering
                QRCodeImage(text: voucher.confirmationCode)
                    .frame(width: 180, height: 180)
                    .accessibilityHidden(true)
                // Groups of four, isolated left to right so right-to-left text doesn't reorder them
                Text(verbatim: "\u{2066}\(Self.grouped(voucher.confirmationCode))\u{2069}")
                    .font(.heebo(20, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.black)
                    .textSelection(.enabled)
                    .padding(.top, Spacing[4])
                Text(Localized.plural("voucher.forPassengers", count: voucher.passengers))
                    .font(.heebo(17, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Spacing[4])
            .padding(.bottom, Spacing[5])
        }
        // White in dark mode too, so the QR code keeps its contrast for scanners
        .background(.white)
        .clipShape(shape)
        .overlay {
            if colorScheme == .dark { shape.strokeBorder(.white.opacity(0.1), lineWidth: 1) }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.1), radius: 10, y: 8)
    }

    private var tearLine: some View {
        HStack(spacing: 0) {
            notch.padding(.leading, -Self.notchSize / 2)
            // Dashes spread across, as RN's 22 views
            HStack(spacing: 0) {
                ForEach(0..<22, id: \.self) { index in
                    if index > 0 { Spacer(minLength: 0) }
                    Capsule().fill(Color(red: 0xC7 / 255, green: 0xC7 / 255, blue: 0xCC / 255)).frame(width: 6, height: 1.5)
                }
            }
            .padding(.horizontal, Spacing[3])
            notch.padding(.trailing, -Self.notchSize / 2)
        }
        .frame(height: Self.notchSize)
        .accessibilityHidden(true)
    }

    /// Half circles cut into the pass's edges, in the screen's color
    private var notch: some View {
        Circle().fill(theme.colors.background).frame(width: Self.notchSize, height: Self.notchSize)
    }

    static func grouped(_ code: String) -> String {
        var result = ""
        for (index, character) in code.enumerated() {
            if index > 0, index % 4 == 0 { result.append(" ") }
            result.append(character)
        }
        return result
    }
}

/// The code as a QR (`CIQRCodeGenerator`, error correction M, no quiet zone), drawn black on white without smoothing.
private struct QRCodeImage: View {
    let text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.none)
                .scaledToFit()
        }
    }

    private static func render(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // The generator adds a one-module margin; RN draws none
        let cropped = output.cropped(to: output.extent.insetBy(dx: 1, dy: 1))
        return CIContext().createCGImage(cropped, from: cropped.extent)
    }
}

/// The ticket can't be swiped back to the passengers step: the order can't be undone
private struct PopGestureBlocker: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = false
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }
    }
}

#if DEBUG
#Preview("Voucher ticket") {
    let train = VoucherFixtures.train
    NavigationStack {
        VoucherTicketContent(
            voucher: Voucher(
                confirmationCode: "202612130517", trainNumber: train.trainNumber, departureDate: "2026-12-13",
                departureTime: train.departureTime, arrivalTime: train.arrivalTime, fromStationId: 3700,
                toStationId: 680, passengers: 2, phone: "0501234567", createdAt: .now),
            remove: {}, done: {}
        )
        .voucherScreen(title: "Jerusalem travel voucher")
    }
    .appLanguage(.hebrew)
}
#endif
