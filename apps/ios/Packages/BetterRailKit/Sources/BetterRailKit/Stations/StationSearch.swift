import Foundation

/// Fuzzy station search (`packages/stations/src/search.ts`, Android `StationSearch.kt`): a port of its Fuse.js 7.5
/// configuration (Bitap with `threshold: 0.32`, `ignoreLocation: true`, weighted keys and field-length norm), so
/// results rank the same. Text is compared as UTF-16 code units, as JavaScript does.
public struct StationSearch: Sendable {
    private struct Field: Sendable {
        var text: [UInt16]
        var norm: Double
    }

    static let threshold = 0.32

    /// Each key's weight, normalized to sum to 1 as Fuse does: hebrew 2, english 2, alias, russian, arabic, and the
    /// Hebrew names as typed on an English keyboard
    private static let weights: [Double] = {
        let raw: [Double] = [2, 2, 1, 1, 1, 1]
        let total = raw.reduce(0, +)
        return raw.map { $0 / total }
    }()

    private let stations: [Station]
    /// Per station, per key, the key's non-empty values
    private let records: [[[Field]]]

    public init(stations: [Station]) {
        self.stations = stations
        records = stations.map { station in
            let keys: [[String]] = [
                [station.hebrew], [station.english], station.alias, [station.russian], [station.arabic],
                ([station.hebrew] + station.alias.filter(Self.hasHebrew)).map(hebrewToQwerty),
            ]
            return keys.map { values in
                values.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .map { Field(text: Array($0.lowercased().utf16), norm: Self.fieldNorm($0)) }
            }
        }
    }

    /// The search over the stations of the catalogue in use
    public static var current: StationSearch { RailCatalogue.current.search }

    /// Matching stations, best first; an empty query matches none, as the picker shows no results until the rider types
    public func search(_ query: String) -> [Station] {
        guard !query.isEmpty else { return [] }
        let searcher = BitapSearcher(pattern: Array(query.lowercased().utf16))
        var scored: [(index: Int, score: Double)] = []
        for (index, record) in records.enumerated() {
            var total = 1.0
            var matched = false
            for (keyIndex, fields) in record.enumerated() {
                let weight = Self.weights[keyIndex]
                for field in fields {
                    guard let result = searcher.score(in: field.text) else { continue }
                    matched = true
                    // Fuse replaces an exact match's 0 with EPSILON so it still ranks by weight
                    let score = result == 0 ? Double.ulpOfOne : result
                    total *= pow(score, weight * field.norm)
                }
            }
            if matched { scored.append((index, total)) }
        }
        scored.sort { $0.score != $1.score ? $0.score < $1.score : $0.index < $1.index }
        return scored.map { stations[$0.index] }
    }

    private static func hasHebrew(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) || (0xFB1D...0xFB4F).contains($0.value) }
    }

    /// 1/√tokens rounded to 3 decimals, as Fuse's field norm (tokens split on whitespace)
    private static func fieldNorm(_ text: String) -> Double {
        var tokens = 0
        var inWord = false
        for unit in text.utf16 {
            let separator = (9...13).contains(unit) || unit == 32 || unit == 160
            if !separator, !inWord { tokens += 1 }
            inWord = !separator
        }
        return (1000 / Double(max(tokens, 1)).squareRoot() + 0.5).rounded(.down) / 1000
    }
}

// Standard Hebrew keyboard (SI-1452): each Hebrew character → the Latin key it sits on
private let hebrewToLatinKey: [Character: Character] = [
    "ק": "e", "ר": "r", "א": "t", "ט": "y", "ו": "u", "ן": "i", "ם": "o", "פ": "p", "ש": "a", "ד": "s", "ג": "d",
    "כ": "f", "ע": "g", "י": "h", "ח": "j", "ל": "k", "ך": "l", "ף": ";", "ז": "z", "ס": "x", "ב": "c", "ה": "v",
    "נ": "b", "מ": "n", "צ": "m", "ת": ",", "ץ": ".", "'": "w", ".": "/",
]

/// What typing `text` with the keyboard left on English produces, e.g. "השלום" → "vakuo".
public func hebrewToQwerty(_ text: String) -> String {
    String(text.map { hebrewToLatinKey[$0] ?? $0 })
}

/// Fuse's Bitap searcher for one pattern, with `ignoreLocation` and the station search's threshold
private struct BitapSearcher {
    private struct Chunk {
        var pattern: [UInt16]
        var alphabet: [UInt16: Int]
    }

    private let pattern: [UInt16]
    private let chunks: [Chunk]

    init(pattern: [UInt16]) {
        self.pattern = pattern
        func chunk(_ part: ArraySlice<UInt16>) -> Chunk {
            let part = Array(part)
            var alphabet: [UInt16: Int] = [:]
            for (i, unit) in part.enumerated() { alphabet[unit, default: 0] |= 1 << (part.count - i - 1) }
            return Chunk(pattern: part, alphabet: alphabet)
        }
        let maxBits = 32
        if pattern.count > maxBits {
            var chunks: [Chunk] = []
            let remainder = pattern.count % maxBits
            let end = pattern.count - remainder
            var i = 0
            while i < end {
                chunks.append(chunk(pattern[i..<i + maxBits]))
                i += maxBits
            }
            if remainder > 0 { chunks.append(chunk(pattern[(pattern.count - maxBits)...])) }
            self.chunks = chunks
        } else {
            chunks = [chunk(pattern[...])]
        }
    }

    /// The match score (0 = exact), or nil when the text doesn't match
    func score(in text: [UInt16]) -> Double? {
        if pattern == text { return 0 }
        var total = 0.0
        var hasMatch = false
        for chunk in chunks {
            let (isMatch, score) = Self.bitap(text, chunk.pattern, chunk.alphabet)
            if isMatch { hasMatch = true }
            total += score
        }
        return hasMatch ? total / Double(chunks.count) : nil
    }

    // Fuse's bitap with ignoreLocation, kept line for line, quirks included (the last computed score wins)
    private static func bitap(_ text: [UInt16], _ pattern: [UInt16], _ alphabet: [UInt16: Int]) -> (Bool, Double) {
        let patternLen = pattern.count
        let textLen = text.count
        let expectedLocation = 0
        var currentThreshold = StationSearch.threshold
        var bestLocation = expectedLocation
        func calcScore(_ errors: Int) -> Double { Double(errors) / Double(patternLen) }

        var index = indexOf(pattern, in: text, from: bestLocation)
        while index > -1 {
            currentThreshold = min(calcScore(0), currentThreshold)
            bestLocation = index + patternLen
            index = bestLocation > textLen ? -1 : indexOf(pattern, in: text, from: bestLocation)
        }

        bestLocation = -1
        var lastBitArr: [Int] = []
        var finalScore = 1.0
        var binMax = patternLen + textLen
        let mask = 1 << (patternLen - 1)

        for i in 0..<patternLen {
            var binMin = 0
            var binMid = binMax
            while binMin < binMid {
                if calcScore(i) <= currentThreshold { binMin = binMid } else { binMax = binMid }
                binMid = Int((Double(binMax - binMin) / 2 + Double(binMin)).rounded(.down))
            }
            binMax = binMid
            var start = max(1, expectedLocation - binMid + 1)
            let finish = min(expectedLocation + binMid, textLen) + patternLen
            var bitArr = [Int](repeating: 0, count: finish + 2)
            bitArr[finish + 1] = (1 << i) - 1
            var j = finish
            while j >= start {
                let currentLocation = j - 1
                let charMatch = currentLocation < textLen ? alphabet[text[currentLocation]] ?? 0 : 0
                bitArr[j] = ((bitArr[j + 1] << 1) | 1) & charMatch
                if i != 0 {
                    let l1 = j + 1 < lastBitArr.count ? lastBitArr[j + 1] : 0
                    let l0 = j < lastBitArr.count ? lastBitArr[j] : 0
                    bitArr[j] |= ((l1 | l0) << 1) | 1 | l1
                }
                if bitArr[j] & mask != 0 {
                    finalScore = calcScore(i)
                    if finalScore <= currentThreshold {
                        currentThreshold = finalScore
                        bestLocation = currentLocation
                        if bestLocation <= expectedLocation { break }
                        start = max(1, 2 * expectedLocation - bestLocation)
                    }
                }
                j -= 1
            }
            if calcScore(i + 1) > currentThreshold { break }
            lastBitArr = bitArr
        }
        return (bestLocation >= 0, max(0.001, finalScore))
    }

    /// JavaScript's `text.indexOf(pattern, from)` on UTF-16 code units
    private static func indexOf(_ pattern: [UInt16], in text: [UInt16], from: Int) -> Int {
        let from = max(from, 0)
        guard pattern.count <= text.count - from else { return pattern.isEmpty && from <= text.count ? from : -1 }
        if pattern.isEmpty { return from }
        var i = from
        while i + pattern.count <= text.count {
            if text[i] == pattern[0], Array(text[i..<i + pattern.count]) == pattern { return i }
            i += 1
        }
        return -1
    }
}
