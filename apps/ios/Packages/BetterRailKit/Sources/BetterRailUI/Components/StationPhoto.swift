import BetterRailKit
import SwiftUI
import Synchronization

#if canImport(UIKit)
import UIKit
#endif

/// The bundled station photos (`packages/stations/images`, generated into `Images.xcassets/Stations`), keyed by the
/// station's `image`.
public enum StationPhotos {
    /// The photo's asset name, or nil when the station has none. A station the catalogue added since this build may
    /// name a photo the app doesn't ship: it has none until the next release.
    public static func assetName(for stationId: String) -> String? {
        guard let key = (try? Stations.current.get())?[stationId]?.image else { return nil }
        let name = "Stations/\(key)"
        #if canImport(UIKit)
        let shipped = known.withLock { known in
            if let shipped = known[name] { return shipped }
            let shipped = UIImage(named: name, in: .module, with: nil) != nil
            known[name] = shipped
            return shipped
        }
        guard shipped else { return nil }
        #endif
        return name
    }

    #if canImport(UIKit)
    /// Whether the bundle has each asset asked for so far
    private static let known = Mutex<[String: Bool]>([:])
    #endif

    public static func image(for stationId: String) -> Image? {
        assetName(for: stationId).map { Image(decorative: $0, bundle: .module) }
    }

    #if canImport(UIKit)
    /// For UIKit and image rendering
    public static func uiImage(for stationId: String) -> UIImage? {
        assetName(for: stationId).flatMap { UIImage(named: $0, in: .module, with: nil) }
    }
    #endif

    #if os(iOS)
    /// The photo for a widget, no larger than it takes to fill `size` (in pixels). WidgetKit leaves a widget blank when
    /// an image in it has over 4.4 times the widget's own pixels, which nearly every photo has in the small widget.
    /// The entries of a timeline draw the same photo, so it's scaled once and kept.
    public static func widgetImage(for stationId: String, filling size: CGSize) -> UIImage? {
        guard size.width > 0, size.height > 0, let name = assetName(for: stationId) else { return nil }
        let key = "\(name) \(size.width)x\(size.height)"
        if let image = widgetImages.withLock({ $0[key] }) { return image }
        guard let photo = UIImage(named: name, in: .module, with: nil) else { return nil }
        let pixels = CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale)
        guard let image = photo.preparingThumbnail(of: scaledDown(pixels, toFill: size)) else { return nil }
        widgetImages.withLock { $0[key] = image }
        return image
    }

    private static let widgetImages = Mutex<[String: UIImage]>([:])
    #endif

    /// `size` scaled down, never up, to the smallest that covers `frame`, keeping its proportions
    static func scaledDown(_ size: CGSize, toFill frame: CGSize) -> CGSize {
        let scale = min(1, max(frame.width / size.width, frame.height / size.height))
        return CGSize(width: (size.width * scale).rounded(.up), height: (size.height * scale).rounded(.up))
    }
}

/// RN's colored PNG icons (`apps/mobile/assets`), generated into `Images.xcassets/Glyphs` and drawn as they are. RN's
/// single-color glyphs are SF Symbols here (`ticket`, `arrow.left`, … at their call sites).
public enum Glyph: String, Sendable, CaseIterable {
    case important
    case clock
    case walking

    public var image: Image { Image("Glyphs/\(rawValue)", bundle: .module) }
}

extension Image {
    /// RN's `railway-station.png`, tinted at the call site: a station without a photo, and a stop on the route timeline
    public static var railwayStation: Image { Image(decorative: "Glyphs/railway-station", bundle: .module) }
}

/// RN's full-color images (`apps/mobile/assets`), generated into `Images.xcassets/Brand`.
public enum BrandImage: String, Sendable, CaseIterable {
    case appIcon = "app-icon"

    public var image: Image { Image("Brand/\(rawValue)", bundle: .module) }
}

/// A station's photo filling the frame it's given (cropped, as RN's `cover`). Without a photo it shows RN's placeholder:
/// the railway station symbol on the input placeholder background (`station-search-entry.tsx`).
public struct StationPhoto: View {
    let stationId: String
    let showsPlaceholder: Bool

    @Environment(\.appTheme) private var theme

    /// - Parameter showsPlaceholder: false leaves the frame empty without a photo, as RN's route header does
    public init(stationId: String, showsPlaceholder: Bool = true) {
        self.stationId = stationId
        self.showsPlaceholder = showsPlaceholder
    }

    public init(stationId: Int, showsPlaceholder: Bool = true) {
        self.init(stationId: String(stationId), showsPlaceholder: showsPlaceholder)
    }

    public var body: some View {
        if let image = StationPhotos.image(for: stationId) {
            Color.clear
                .overlay { image.resizable().scaledToFill() }
                .clipped()
                .accessibilityHidden(true)
        } else if !showsPlaceholder {
            Color.clear
        } else {
            Rectangle().fill(theme.colors.inputPlaceholderBackground)
                .overlay {
                    Image.railwayStation
                        .resizable()
                        .scaledToFit()
                        .frame(width: 48, height: 48)
                        .foregroundStyle(theme.colors.dim)
                        .padding(.bottom, Spacing[2])
                        .accessibilityHidden(true)
                }
                .accessibilityHidden(true)
        }
    }
}

#Preview("Station photos") {
    VStack(spacing: Spacing[3]) {
        StationPhoto(stationId: 3700).frame(height: 200)
        HStack(spacing: Spacing[3]) {
            StationPhoto(stationId: 680).frame(width: 175, height: 125).clipShape(.rect(cornerRadius: 10))
            StationPhoto(stationId: "0").frame(width: 175, height: 125).clipShape(.rect(cornerRadius: 10))
        }
    }
    .padding()
}
