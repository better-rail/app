import BetterRailKit
import BetterRailUI
import SwiftUI

/// The website's Open Graph picture for a journey (`apps/web/src/lib/og/hero.ts`), drawn natively at its 1200×630 size:
/// the origin's photo, the brand in the top corner, then the day, the times and the route. Chat apps unfurl the shared
/// link into that picture, so this is what the recipient will see. It follows the page's language, not the app's.
struct RouteShareCard: View {
    static let size = CGSize(width: 1200, height: 630)
    private static let pad: CGFloat = 64

    let link: RouteShareLink

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 12 / 255, green: 58 / 255, blue: 102 / 255)
            photo
            shade
            VStack(alignment: .leading, spacing: 0) {
                brand
                Spacer(minLength: 0)
                trip
            }
            .padding(.horizontal, Self.pad)
            .padding(.top, 52)
            // The web sets the route's baseline 64 from the bottom; its descenders hang below that
            .padding(.bottom, Self.pad - 12)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .foregroundStyle(.white)
        .environment(\.layoutDirection, link.locale.isRightToLeft ? .rightToLeft : .leftToRight)
        .onAppear { BetterRailFonts.register() }
    }

    @ViewBuilder
    private var photo: some View {
        if let image = StationPhotos.image(for: link.originId) {
            image.resizable().scaledToFill()
                .frame(width: Self.size.width, height: Self.size.height)
        } else {
            LinearGradient(
                stops: [
                    .init(color: Color(red: 42 / 255, green: 164 / 255, blue: 244 / 255), location: 0),
                    .init(color: Color(red: 10 / 255, green: 111 / 255, blue: 191 / 255), location: 0.55),
                    .init(color: Color(red: 12 / 255, green: 58 / 255, blue: 102 / 255), location: 1),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// A little darker at the top for the brand, a lot at the bottom for the text
    private var shade: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.5), location: 0),
                .init(color: .black.opacity(0.06), location: 0.3),
                .init(color: .black.opacity(0.14), location: 0.4),
                .init(color: .black.opacity(0.55), location: 0.6),
                .init(color: .black.opacity(0.88), location: 1),
            ], startPoint: .top, endPoint: .bottom)
    }

    private var brand: some View {
        HStack(spacing: 14) {
            BrandImage.appIcon.image
                .resizable()
                .scaledToFit()
                .frame(width: 44, height: 44)
                .background(.white)
                .clipShape(.rect(cornerRadius: 44 * 0.22, style: .continuous))
            Text(verbatim: link.locale == .hebrew ? "בטר רייל" : "Better Rail")
                .font(.custom(FontName.heebo(.bold), fixedSize: 28))
        }
    }

    private var trip: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: link.date)
                .font(.custom(FontName.heebo(.medium), fixedSize: 30))
                .opacity(0.85)
            HStack(spacing: 96 * 0.3) {
                Text(verbatim: link.departure)
                Image(systemName: "arrow.forward")
                    .font(.system(size: 66, weight: .semibold))
                Text(verbatim: link.arrival)
            }
            .font(.custom(FontName.heebo(.bold), fixedSize: 96))
            .environment(\.layoutDirection, link.locale.isRightToLeft ? .rightToLeft : .leftToRight)
            .padding(.top, -6)
            Text(verbatim: link.routePhrase)
                .font(.custom(FontName.heebo(.bold), fixedSize: 40))
                .lineLimit(1)
                .minimumScaleFactor(26 / 40)
                .padding(.top, -8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The card as an image, for the system share sheet's header
    @MainActor
    static func render(_ link: RouteShareLink, scale: CGFloat = 0.5) -> UIImage? {
        BetterRailFonts.register()
        let renderer = ImageRenderer(content: RouteShareCard(link: link))
        renderer.scale = scale
        return renderer.uiImage
    }
}
