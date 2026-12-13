import BetterRailKit
import BetterRailUI
import CoreText
import Foundation
import SwiftUI
import Synchronization

/// The map's station and city names, set in Heebo with CoreText (RN's Skia paragraphs in `rail-map.tsx`): measured
/// to place them (`placeLabels` in the kit), then laid out line by line at a tight pitch. Worked out once per day
/// type and language, since placing every name is the slow part of a first draw.
final class RailMapNames: @unchecked Sendable {
    /// A name as drawn: each line with its baseline's left end, in map units, and where its ink is (for taps)
    struct Label {
        let stationId: String
        let side: LabelSide
        let lines: [(line: CTLine, origin: CGPoint)]
        let ink: MapBox
    }

    /// A city's name in its frame: its baseline's left end and the top and height of its line box, in map units
    struct CityLabel {
        let id: String
        let line: CTLine
        let origin: CGPoint
        let top: Double
        let height: Double
    }

    let placement: LabelPlacement
    let labels: [Label]
    let cityLabels: [CityLabel]
    /// The aeroplane after the airport's name: its centre, in map units
    let plane: MapPoint?

    /// Text is set at this many times its size in map units: CoreText at a 2-point size rounds its metrics
    static let textScale: CGFloat = 10

    private static let cache = Mutex<[String: RailMapNames]>([:])

    /// The names for a map in a language; worked out on the first call
    static func names(for model: RailMapModel, language: AppLanguage) -> RailMapNames {
        let key = "\(model.dayType.rawValue)-\(language.rawValue)"
        if let known = cache.withLock({ $0[key] }) { return known }
        let names = RailMapNames(model: model, language: language)
        cache.withLock { $0[key] = names }
        return names
    }

    /// Works out a map's names ahead of time, so the first map drawn after it (a disruption's picture, say) need not
    /// before it can draw (`useRailMapWarmup`)
    static func warmUp(dayType: DayType = .current(), language: AppLanguage) async {
        guard let model = RailMap.bundled?.model(dayType) else { return }
        await Task.detached(priority: .utility) { _ = RailMapNames.names(for: model, language: language) }.value
    }

    private init(model: RailMapModel, language: AppLanguage) {
        let c = model.constants
        let stations = try? Stations.bundled.get()
        let requests = Dictionary(model.labels.map { ($0.stationId, $0) }, uniquingKeysWith: { first, _ in first })
        func text(_ stationId: String, _ nameOnly: Bool) -> String {
            model.labelText(stationId: stationId, stationNameOnly: nameOnly, language: language, stations: stations)
        }

        var probes: [String: MapSize] = [:]
        let placement = model.placeLabels { stationId, maxWidth in
            let key = "\(stationId)@\(maxWidth)"
            if let probed = probes[key] { return probed }
            let name = text(stationId, requests[stationId]?.stationNameOnly ?? false)
            let size = RailMapText.nameFontSize(name, constants: c)
            let font = RailMapNames.font(size: size)
            let lines = RailMapNames.lines(of: name, font: font, maxWidth: maxWidth)
            let longest = lines.map { RailMapNames.width(of: $0) }.max() ?? 0
            let lineHeight = RailMapNames.lineHeight(font)
            let measured = MapSize(
                width: min(longest, maxWidth),
                height: RailMapNames.blockHeight(lineHeight, lines: max(1, lines.count), size: size, constants: c))
            probes[key] = measured
            return measured
        }
        self.placement = placement

        // Each name's lines, set as RN's buildLabel sets them
        let builtLabels: [Label] = placement.labels.map { label in
            let name = text(label.stationId, label.stationNameOnly)
            let size = RailMapText.nameFontSize(name, constants: c)
            let font = RailMapNames.font(size: size)
            var lines = RailMapNames.lines(of: name, font: font, maxWidth: label.maxWidth)
            if lines.isEmpty { lines = [RailMapNames.line(name, font: font)] }
            let pitch = size * c.labelLineHeight
            let lineHeight = RailMapNames.lineHeight(font)
            let height = RailMapNames.blockHeight(lineHeight, lines: lines.count, size: size, constants: c)
            let ascent = Double(CTFontGetAscent(font)) / RailMapNames.textScale
            // Beside a marker the letters, not the line box, are centred on it: the letters' middle from their ink
            // bounds relative to the baseline, a little higher as they read on device
            let ink = -Double(CTLineGetBoundsWithOptions(lines[0], .useGlyphPathBounds).midY) / RailMapNames.textScale
            let lettersMiddle = ascent + Double(lines.count - 1) * pitch / 2 + ink - 0.1 * size
            let top =
                switch label.side {
                case .above: label.anchor.y - height
                case .below: label.anchor.y
                case .left, .right: label.anchor.y - lettersMiddle
                }
            let widths = lines.map { RailMapNames.width(of: $0) }
            // Towards the marker: right-aligned on the left, left-aligned on the right, centred above and below
            func left(_ width: Double) -> Double {
                switch label.side {
                case .left: label.anchor.x - width
                case .right: label.anchor.x
                case .above, .below: label.anchor.x - width / 2
                }
            }
            let inkWidth = min(widths.max() ?? 0, label.maxWidth)
            return Label(
                stationId: label.stationId, side: label.side,
                lines: lines.enumerated().map { i, line in
                    (line, CGPoint(x: left(widths[i]), y: top + Double(i) * pitch + ascent))
                },
                ink: MapBox(left: left(inkWidth), top: top, right: left(inkWidth) + inkWidth, bottom: top + height))
        }
        labels = builtLabels

        // The cities' names: left edge at the frame's caption point, the line box's top a little above its baseline
        cityLabels = placement.frames.map { frame in
            let name = frame.frame.name[language]
            let size = c.cityFontSize * (RailMapText.isRtlScript(name) ? 1 : c.latinScale)
            let font = RailMapNames.font(size: size)
            let height = RailMapNames.lineHeight(font)
            let top = frame.caption.y - height * 0.82
            let ascent = Double(CTFontGetAscent(font)) / RailMapNames.textScale
            return CityLabel(
                id: frame.id, line: RailMapNames.line(name, font: font),
                origin: CGPoint(x: frame.caption.x, y: top + ascent), top: top, height: height)
        }

        let airport = builtLabels.first { $0.stationId == model.airport.stationId }
        plane = airport.map { label in
            let gap = model.airport.height * 0.7
            return MapPoint(
                x: label.side == .left ? label.ink.left - gap : label.ink.right + gap,
                y: (label.ink.top + label.ink.bottom) / 2)
        }
    }

    // MARK: - CoreText

    /// Heebo Medium (RN's weight 500) at a name's size, scaled up by `textScale`
    static func font(size: Double) -> CTFont {
        BetterRailFonts.register()
        return CTFontCreateWithName(FontName.heebo(.medium) as CFString, size * textScale, nil)
    }

    /// A line of text whose colour comes from the context it's drawn in, so one line serves every palette
    static func line(_ text: String, font: CTFont) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    /// The text broken into lines at `maxWidth` map units, and at its own line breaks
    static func wrap(_ text: String, font: CTFont, maxWidth: Double) -> [CTLine] {
        var lines: [CTLine] = []
        for paragraph in text.components(separatedBy: "\n") where !paragraph.isEmpty {
            let attributed = NSAttributedString(
                string: paragraph, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let length = (paragraph as NSString).length
            var start = 0
            while start < length {
                let count = CTTypesetterSuggestLineBreak(typesetter, start, maxWidth * textScale)
                guard count > 0 else { break }
                let piece = (paragraph as NSString).substring(with: NSRange(location: start, length: count))
                let trimmed = piece.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
                lines.append(line(trimmed, font: font))
                start += count
            }
        }
        return lines
    }

    /// A name's lines at `maxWidth` map units: a two-part name that doesn't fit on one line goes on two without its
    /// dash, and anything still too wide wraps
    static func lines(of name: String, font: CTFont, maxWidth: Double) -> [CTLine] {
        wrap(wrappedName(name, font: font, maxWidth: maxWidth), font: font, maxWidth: maxWidth)
    }

    /// A two-part name that doesn't fit on one line is set as two lines without the dash (`wrappedName`)
    static func wrappedName(_ text: String, font: CTFont, maxWidth: Double) -> String {
        guard let parts = RailMapText.nameParts(text) else { return text }
        return wrap(text, font: font, maxWidth: maxWidth).count > 1 ? parts.joined(separator: "\n") : text
    }

    /// A line's width without its trailing spaces, in map units
    static func width(of line: CTLine) -> Double {
        (CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)) / textScale
    }

    /// The font's line box, in map units
    static func lineHeight(_ font: CTFont) -> Double {
        Double(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)) / textScale
    }

    /// The height a name of `lines` lines fills, each line's box `lineHeight` tall, at the tight pitch (`blockHeight`)
    static func blockHeight(_ lineHeight: Double, lines: Int, size: Double, constants: RailMapConstants) -> Double {
        lineHeight + Double(lines - 1) * size * constants.labelLineHeight
    }
}
