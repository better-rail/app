import Foundation

/// JSON written exactly as JS `JSON.stringify` writes it: keys in the given order, no whitespace, slashes and non-ASCII
/// unescaped. `JSONEncoder` doesn't promise a key order, and the device sync hash compares RN's bytes.
indirect enum OrderedJSON {
    case string(String)
    case int(Int)
    case bool(Bool)
    case array([OrderedJSON])
    /// A nil value leaves the key out, as JS does for `undefined`
    case object([(String, OrderedJSON?)])

    var text: String {
        var output = ""
        write(to: &output)
        return output
    }

    private func write(to output: inout String) {
        switch self {
        case .string(let string): Self.write(string, to: &output)
        case .int(let number): output += String(number)
        case .bool(let flag): output += flag ? "true" : "false"
        case .array(let items):
            output += "["
            for (index, item) in items.enumerated() {
                if index > 0 { output += "," }
                item.write(to: &output)
            }
            output += "]"
        case .object(let members):
            output += "{"
            var first = true
            for (key, value) in members {
                guard let value else { continue }
                if !first { output += "," }
                first = false
                Self.write(key, to: &output)
                output += ":"
                value.write(to: &output)
            }
            output += "}"
        }
    }

    private static func write(_ string: String, to output: inout String) {
        output += "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": output += "\\\""
            case "\\": output += "\\\\"
            case "\u{08}": output += "\\b"
            case "\u{0C}": output += "\\f"
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            case _ where scalar.value < 0x20: output += String(format: "\\u%04x", scalar.value)
            default: output.unicodeScalars.append(scalar)
            }
        }
        output += "\""
    }
}

extension RecurringRide {
    /// RN's key order: the `RecurringRide` type's, which the ride sheet builds the object in
    var orderedJSON: OrderedJSON {
        .object([
            ("id", .string(id)),
            ("originId", .int(originId)),
            ("destinationId", .int(destinationId)),
            ("viaStationId", viaStationId.map(OrderedJSON.int)),
            ("departureTime", .string(departureTime)),
            ("days", .array(days.map(OrderedJSON.int))),
            ("date", date.map(OrderedJSON.string)),
            ("leadMinutes", .int(leadMinutes)),
            ("mode", .string(mode.rawValue)),
            ("enabled", .bool(enabled)),
            ("skipDates", .array(skipDates.map(OrderedJSON.string))),
        ])
    }
}
