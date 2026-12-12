import BetterRailKit
import BetterRailUI
import LinkPresentation
import MessageUI
import SwiftUI
import UIKit

/// What a route's Share opens: the link preview the recipient will get, and a row of places to
/// send it — WhatsApp first, then Messages and Telegram when they can open, Copy Link, and the system sheet for the rest.
/// Only the link is shared: chat apps unfurl it into the same picture.
struct RouteShareSheet: View {
    let link: RouteShareLink

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var copied = false
    @State private var copyReset: Task<Void, Never>?
    @State private var sheetHeight: CGFloat = 420
    @State private var cardImage: UIImage?

    enum Target: String, CaseIterable, Identifiable {
        case whatsapp, messages, telegram, copy, more
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: Spacing[5]) {
            header
            preview
            targets
        }
        .padding(.horizontal, Spacing[5])
        .padding(.top, Spacing[5])
        .padding(.bottom, Spacing[3])
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheetHeight = $0 }
        .presentationDetents([.height(sheetHeight)])
        .presentationDragIndicator(.hidden)
        .onAppear { environment.telemetry.track("route_share_opened") }
        .task { cardImage = RouteShareCard.render(link) }
    }

    // MARK: Header

    private var header: some View {
        ZStack {
            Text(Localized.string("shareRoute.title"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel(Localized.string("common.close"))
            }
        }
    }

    // MARK: Preview

    /// The card as a chat app unfurls the link: the picture, then the title and the site
    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(RouteShareCard.size.width / RouteShareCard.size.height, contentMode: .fit)
                .overlay {
                    GeometryReader { proxy in
                        RouteShareCard(link: link)
                            .scaleEffect(proxy.size.width / RouteShareCard.size.width, anchor: .topLeading)
                            .accessibilityHidden(true)
                    }
                }
                .clipped()
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: link.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: link.url.host() ?? "better-rail.co.il")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, Spacing[3])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.tertiary)
            .environment(\.layoutDirection, link.locale.isRightToLeft ? .rightToLeft : .leftToRight)
        }
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Localized.string("shareRoute.previewLabel", link.routePhrase, link.date, link.departure, link.arrival))
    }

    // MARK: Targets

    private var availableTargets: [Target] {
        Target.allCases.filter { target in
            switch target {
            case .messages: MFMessageComposeViewController.canSendText()
            case .telegram: UIApplication.shared.canOpenURL(URL(string: "tg://")!)
            default: true
            }
        }
    }

    private var targets: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(availableTargets) { target in
                Button {
                    share(to: target)
                } label: {
                    VStack(spacing: Spacing[2]) {
                        icon(target)
                            .frame(width: 60, height: 60)
                            .accessibilityHidden(true)
                        Text(label(target))
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.unstyled)
                .accessibilityIdentifier("route-share-\(target.rawValue)")
            }
        }
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
    }

    @ViewBuilder
    private func icon(_ target: Target) -> some View {
        switch target {
        case .whatsapp:
            Circle().fill(Color(red: 37 / 255, green: 211 / 255, blue: 102 / 255))
                .overlay { Image("ShareTargets/whatsapp").resizable().scaledToFit().padding(15) }
                .foregroundStyle(.white)
        case .telegram:
            Circle().fill(.white)
                .overlay { Image("ShareTargets/telegram").resizable().scaledToFit() }
                .foregroundStyle(Color(red: 38 / 255, green: 165 / 255, blue: 228 / 255))
        case .messages:
            Circle().fill(Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255))
                .overlay { Image(systemName: "message.fill").font(.system(size: 26)) }
                .foregroundStyle(.white)
        case .copy:
            Circle().fill(.fill.secondary)
                .overlay {
                    Image(systemName: copied ? "checkmark" : "link")
                        .font(.system(size: 22, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                .foregroundStyle(.primary)
        case .more:
            Circle().fill(.fill.secondary)
                .overlay { Image(systemName: "ellipsis").font(.system(size: 22, weight: .semibold)) }
                .foregroundStyle(.primary)
        }
    }

    private func label(_ target: Target) -> String {
        switch target {
        case .whatsapp: Localized.string("shareRoute.whatsapp")
        case .messages: Localized.string("shareRoute.messages")
        case .telegram: Localized.string("shareRoute.telegram")
        case .copy: Localized.string(copied ? "shareRoute.copied" : "shareRoute.copyLink")
        case .more: Localized.string("shareRoute.more")
        }
    }

    // MARK: Sharing

    private func share(to target: Target) {
        let url = link.url.absoluteString
        switch target {
        case .whatsapp:
            // The app when it's there, else WhatsApp's own page, which hands over to the app or the web
            let app = URL(string: "whatsapp://send?text=\(Self.encode(url))")!
            let web = URL(string: "https://api.whatsapp.com/send?text=\(Self.encode(url))")!
            open(UIApplication.shared.canOpenURL(app) ? app : web, target: target)
        case .telegram:
            open(URL(string: "tg://msg_url?url=\(Self.encode(url))")!, target: target)
        case .messages:
            MessageComposer.present(body: url) { sent in
                guard sent else { return }
                shared(target)
                dismiss()
            }
        case .copy:
            UIPasteboard.general.url = link.url
            shared(target)
            withAnimation(.snappy) { copied = true }
            AccessibilityNotification.Announcement(Localized.string("shareRoute.copied")).post()
            copyReset?.cancel()
            copyReset = Task {
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
                withAnimation(.snappy) { copied = false }
            }
        case .more:
            SystemShareSheet.present(url: link.url, title: link.title, image: cardImage) { activity in
                shared(target, activity: activity)
                dismiss()
            }
        }
    }

    private func open(_ url: URL, target: Target) {
        openURL(url) { accepted in
            guard accepted else { return }
            shared(target)
            dismiss()
        }
    }

    private func shared(_ target: Target, activity: String? = nil) {
        var properties: [String: any Sendable] = ["target": target.rawValue]
        if let activity { properties["activity"] = activity }
        environment.telemetry.track("route_shared", properties)
    }

    private static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

// MARK: - Messages

/// `MFMessageComposeViewController` over the share sheet
@MainActor
private enum MessageComposer {
    private static var delegate: Delegate?

    static func present(body: String, completion: @escaping @MainActor (Bool) -> Void) {
        guard delegate == nil, let top = InAppBrowser.topViewController() else { return }
        let controller = MFMessageComposeViewController()
        let delegate = Delegate(completion: completion)
        self.delegate = delegate
        controller.messageComposeDelegate = delegate
        controller.body = body
        top.present(controller, animated: true)
    }

    @MainActor private final class Delegate: NSObject, @MainActor MFMessageComposeViewControllerDelegate {
        let completion: @MainActor (Bool) -> Void

        init(completion: @escaping @MainActor (Bool) -> Void) {
            self.completion = completion
        }

        func messageComposeViewController(
            _ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult
        ) {
            let sent = result == .sent
            // The sheet can only go once the composer above it has
            controller.dismiss(animated: true) { [completion] in
                Task { @MainActor in
                    MessageComposer.delegate = nil
                    completion(sent)
                }
            }
        }
    }
}

// MARK: - System share sheet

/// The rest of the apps: the link, with the card as the sheet's header so it reads like the preview above it
@MainActor
private enum SystemShareSheet {
    static func present(url: URL, title: String, image: UIImage?, completion: @escaping (String) -> Void) {
        guard let top = InAppBrowser.topViewController() else { return }
        let controller = UIActivityViewController(
            activityItems: [LinkItem(url: url, title: title, image: image)], applicationActivities: nil)
        controller.completionWithItemsHandler = { activity, completed, _, _ in
            guard completed else { return }
            completion(activity?.rawValue ?? "unknown")
        }
        controller.popoverPresentationController?.sourceView = top.view
        top.present(controller, animated: true)
    }

    private final class LinkItem: NSObject, UIActivityItemSource {
        let url: URL
        let title: String
        let image: UIImage?

        init(url: URL, title: String, image: UIImage?) {
            self.url = url
            self.title = title
            self.image = image
        }

        func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { url }

        func activityViewController(
            _ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?
        ) -> Any? { url }

        func activityViewController(
            _ controller: UIActivityViewController, subjectForActivityType type: UIActivity.ActivityType?
        ) -> String { title }

        func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
            let metadata = LPLinkMetadata()
            metadata.originalURL = url
            metadata.url = url
            metadata.title = title
            if let image { metadata.imageProvider = NSItemProvider(object: image) }
            return metadata
        }
    }
}

// MARK: - Presenting

/// A route to share, made when Share is tapped; nil when its stations aren't known
struct RouteShareRequest: Identifiable {
    let id = UUID()
    let link: RouteShareLink

    init?(route: RouteItem, originId: String, destinationId: String, language: AppLanguage, stations: Stations) {
        guard
            let link = RouteShareLink.make(
                route: route, originId: originId, destinationId: destinationId, language: language, stations: stations)
        else { return nil }
        self.link = link
    }
}

extension View {
    func routeShareSheet(_ request: Binding<RouteShareRequest?>) -> some View {
        sheet(item: request) { RouteShareSheet(link: $0.link) }
    }
}
