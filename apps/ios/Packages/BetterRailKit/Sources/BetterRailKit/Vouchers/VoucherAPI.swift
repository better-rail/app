import Foundation

/// The voucher booking rules (`VoucherConfig` in `voucher-api.types.ts`).
public struct VoucherConfig: Sendable, Hashable {
    public var isActive: Bool
    /// How far ahead a voucher can be booked
    public var bookingWindowHours: Double
    /// How long after arrival a voucher can still be booked
    public var lateBookingMinutes: Double
    /// Below this share of seats left, availability is highlighted
    public var lowCapacityPercent: Double
    public var defaultTrainCapacity: Double

    public init(
        isActive: Bool, bookingWindowHours: Double, lateBookingMinutes: Double, lowCapacityPercent: Double,
        defaultTrainCapacity: Double
    ) {
        self.isActive = isActive
        self.bookingWindowHours = bookingWindowHours
        self.lateBookingMinutes = lateBookingMinutes
        self.lowCapacityPercent = lowCapacityPercent
        self.defaultTrainCapacity = defaultTrainCapacity
    }
}

/// A row of `GetTrainsWithRemainingCapacity`. Rows can come without a train number; RN skips past them when it looks a
/// train up, so one such row mustn't fail the whole day.
public struct TrainRemainingCapacity: Sendable, Codable, Hashable {
    public var trainNumber: Int?
    public var departureDate: String?
    public var remaining: Int?
}

public struct CapacityLimit: Sendable, Codable, Hashable {
    public var trainNumber: Int
    public var departureDate: String
    public var currentPassengers: Int
    public var maxPassengersPerCustomerPerTrip: Int
}

public struct OrderVoucherParams: Sendable, Hashable {
    public var trainNumber: Int
    /// yyyy-MM-dd
    public var departureDate: String
    public var fromStationId: Int
    public var toStationId: Int
    public var passengers: Int

    public init(trainNumber: Int, departureDate: String, fromStationId: Int, toStationId: Int, passengers: Int) {
        self.trainNumber = trainNumber
        self.departureDate = departureDate
        self.fromStationId = fromStationId
        self.toStationId = toStationId
        self.passengers = passengers
    }
}

/// A failed voucher request.
public enum VoucherAPIError: Error, Sendable {
    /// No response: offline, DNS, timeout (RN `isConnectionError`)
    case connection
    case cancelled
    /// The server answered with an error status, and the envelope's (localized) message when it sent one
    case httpStatus(Int, serverMessage: String?)
    /// A successful status whose envelope failed, or an order without a numeric code (RN `VoucherApiError`)
    case rejected(serverMessage: String?)
    case decoding(String)

    /// The server's own message (`voucherErrorMessage`)
    public var serverMessage: String? {
        switch self {
        case .httpStatus(_, let message), .rejected(let message): message
        case .connection, .cancelled, .decoding: nil
        }
    }
}

/// Israel Rail's Jerusalem entry vouchers (`voucher-api.ts`), called straight from the device so riders' phone numbers
/// and SMS codes never pass through our server. Verifying a code sets a 5-minute `authToken` cookie that the capacity
/// and order calls rely on; `session` keeps it as RN's networking does.
public struct VoucherAPI: Sendable {
    public static let baseURL = URL(string: "https://rail-api.rail.co.il/common/api/v1")!
    /// The key rail.co.il ships publicly
    public static let subscriptionKey = "5e64d66cf03f4547bcac5de2de06b566"
    static let systemType = 2

    public var client: APIClient
    /// Sent as the rail API's `languageId`
    public var language: AppLanguage

    /// RN's session (`RCTHTTPRequestHandler`): the shared cookie store, every cookie accepted. `URLSession.shared` only
    /// accepts cookies from the main document's domain.
    public static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpCookieStorage = .shared
        return configuration
    }

    public static let session = URLSession(configuration: sessionConfiguration())

    public init(
        language: AppLanguage, transport: any HTTPTransport = URLSessionTransport(session: VoucherAPI.session),
        baseURL: URL = VoucherAPI.baseURL
    ) {
        client = APIClient(configuration: APIConfiguration(baseURL: baseURL), transport: transport)
        client.timeout = 20
        self.language = language
    }

    public func getConfig() async throws(VoucherAPIError) -> VoucherConfig {
        // Unlike the other endpoints, `result` is the list itself rather than a { success, data } object
        let data = try await send("GET", "configuration/bysystemtype", query: ["systemTypeId": "\(Self.systemType)"])
        let response: ConfigResponse
        do {
            response = try JSONDecoder().decode(ConfigResponse.self, from: data)
        } catch {
            throw .decoding(String(describing: error))
        }
        var values: [String: String?] = [:]
        for entry in response.result ?? [] { values[entry.key] = entry.value }
        // JS `Number(value) || fallback`: missing, unparsable and zero all take the fallback
        func number(_ key: String, or fallback: Double) -> Double {
            let text = (values[key] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let value = Double(text), !value.isNaN, value != 0 else { return fallback }
            return value
        }
        return VoucherConfig(
            isActive: values["isCapacityLimitionActive"] == "true",
            bookingWindowHours: number("reservationAvailableTime", or: 72),
            lateBookingMinutes: number("ReservationMinutesLimit", or: 60),
            lowCapacityPercent: number("VouchersLimitPercent", or: 5),
            defaultTrainCapacity: number("DefaultTrainVouchers", or: 500)
        )
    }

    /// Seats left on every voucher train for a date (yyyy-MM-dd). Needs no sign-in.
    public func getRemainingCapacity(date: String) async throws(VoucherAPIError) -> [TrainRemainingCapacity] {
        let data = try await send("GET", "TripReservation/GetTrainsWithRemainingCapacity", query: ["date": date])
        return try Self.unwrap(data, as: [TrainRemainingCapacity].self) ?? []
    }

    public func sendCode(phone: String) async throws(VoucherAPIError) {
        let body: [String: String] = ["userContact": phone, "type": "phone", "languageId": language.railAPIName]
        _ = try Self.unwrap(try await send("POST", "Otp/Send", body: body), as: UnreadVoucherJSON.self)
    }

    public func verifyCode(phone: String, code: String) async throws(VoucherAPIError) {
        let body = ["userContact": phone, "type": "phone", "otp": code, "languageId": language.railAPIName]
        _ = try Self.unwrap(try await send("POST", "Otp/Verify", body: body), as: UnreadVoucherJSON.self)
    }

    /// How many vouchers the signed-in phone already holds on a train, and the per-phone cap.
    public func getCapacityLimit(
        trainNumber: Int, departureDate: String
    ) async throws(VoucherAPIError) -> CapacityLimit {
        let query = [
            "trainNumber": "\(trainNumber)", "departureDate": departureDate, "SystemTypeId": "\(Self.systemType)",
        ]
        let data = try await send("GET", "TripReservation/GetCapacityLimit", query: query)
        // RN returns the null `data` as is; nothing can use it
        guard let limit = try Self.unwrap(data, as: CapacityLimit.self) else { throw .decoding("No capacity limit") }
        return limit
    }

    /// Books the vouchers and returns their confirmation code. Israel Rail also texts it to the rider.
    public func order(_ params: OrderVoucherParams) async throws(VoucherAPIError) -> String {
        let body = OrderBody(
            fromStation: String(params.fromStationId), toStation: String(params.toStationId),
            departureDate: params.departureDate, numberSeats: params.passengers, systemTypeId: String(Self.systemType),
            trainNumber: params.trainNumber, type: "phone", languageId: language.railAPIName
        )
        let data = try await send("POST", "TripReservation/OrderSeatForTrip", body: body)
        let code = try Self.unwrap(data, as: OrderResult.self)?.confirmationCode
        // The website treats a non-numeric confirmation code as an error message
        guard let code, !code.isEmpty, code.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw .rejected(serverMessage: code?.isEmpty == false ? code : nil)
        }
        return code
    }

    // MARK: - Transport

    private func send(
        _ method: String, _ path: String, query: [String: String] = [:], body: (some Encodable)? = nil as Never?
    ) async throws(VoucherAPIError) -> Data {
        var request: URLRequest
        do {
            let items = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            request = try client.makeRequest(method: method, path: path, query: items, body: body)
        } catch {
            throw .decoding(String(describing: error))
        }
        request.setValue(Self.subscriptionKey, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        // The authToken cookie the code check sets
        request.httpShouldHandleCookies = true
        do throws(APIError) {
            return try await client.send(request)
        } catch {
            switch error {
            case .cancelled: throw .cancelled
            case .httpStatus(let status, let body):
                throw .httpStatus(status, serverMessage: Self.errorMessage(in: body))
            case .transport: throw .connection
            case .invalidRequest(let message), .decoding(let message): throw .decoding(message)
            case .missingResult: throw .rejected(serverMessage: nil)
            }
        }
    }

    /// `result.data` of a successful envelope; a failed one throws with the server's message.
    static func unwrap<T: Decodable>(_ data: Data, as type: T.Type) throws(VoucherAPIError) -> T? {
        guard let envelope = try? JSONDecoder().decode(VoucherEnvelope<T>.self, from: data) else {
            // Not an envelope at all: RN finds no `result.success`
            guard let loose = try? JSONDecoder().decode(VoucherEnvelope<UnreadVoucherJSON>.self, from: data) else {
                throw .rejected(serverMessage: nil)
            }
            if loose.result?.success != true { throw .rejected(serverMessage: loose.serverMessage) }
            throw .decoding("Unexpected voucher response")
        }
        guard let result = envelope.result, result.success else {
            throw .rejected(serverMessage: envelope.serverMessage)
        }
        return result.data
    }

    /// RN `voucherErrorMessage` on an error response: `result.errorMessage`, else the first of `errorMessages`.
    static func errorMessage(in body: Data) -> String? {
        (try? JSONDecoder().decode(VoucherEnvelope<UnreadVoucherJSON>.self, from: body))?.serverMessage
    }
}

/// The envelope every rail-api.rail.co.il response but the config is wrapped in (`RailEnvelope`).
struct VoucherEnvelope<T: Decodable>: Decodable {
    struct Result: Decodable {
        var success: Bool
        /// A status code ("OTP_SENT_SUCCESS") on success, or a localized message on failure
        var errorMessage: String?
        var data: T?

        enum CodingKeys: String, CodingKey { case success, errorMessage, data }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            success = (try? container.decodeIfPresent(Bool.self, forKey: .success)) ?? false
            errorMessage = try? container.decodeIfPresent(String.self, forKey: .errorMessage)
            data = success ? try container.decodeIfPresent(T.self, forKey: .data) : nil
        }
    }

    var errorMessages: [String]?
    var result: Result?

    enum CodingKeys: String, CodingKey { case errorMessages, result }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        errorMessages = try? container.decodeIfPresent([String].self, forKey: .errorMessages)
        result = try container.decodeIfPresent(Result.self, forKey: .result)
    }

    /// JS `result?.errorMessage ?? errorMessages?.[0]`: an empty message doesn't fall through
    var serverMessage: String? { result?.errorMessage ?? errorMessages?.first }
}

/// Any JSON value, unread.
struct UnreadVoucherJSON: Decodable {
    init(from decoder: any Decoder) throws {}
}

private struct ConfigResponse: Decodable {
    struct Entry: Decodable {
        var key: String
        var value: String?
    }

    var result: [Entry]?
}

private struct OrderBody: Encodable {
    var fromStation: String
    var toStation: String
    var departureDate: String
    var numberSeats: Int
    var systemTypeId: String
    var trainNumber: Int
    var type: String
    var languageId: String
}

private struct OrderResult: Decodable {
    var confirmationCode: String?
}
