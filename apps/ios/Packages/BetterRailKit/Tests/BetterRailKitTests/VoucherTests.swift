import Foundation
import Network
import Synchronization
import Testing

@testable import BetterRailKit

private let hour: TimeInterval = 3600

/// 2026-10-15 12:00 in Israel
private let now = IsraelTime.date(fromAPI: "2026-10-15T12:00")!

private func train(number: Int = 2, from: Int, to: Int = VoucherHelpers.voucherStationId, departure: Date = now)
    -> Train
{
    Train(
        trainNumber: number, originStationId: from, destinationStationId: to, departureTime: departure,
        departureTimeString: "", arrivalTime: departure.addingTimeInterval(hour), arrivalTimeString: "",
        originPlatform: 1,
        destinationPlatform: 1, stopStations: [], routeStations: [], delay: 0
    )
}

private func voucher(_ code: String, arrival: Date = now, createdAt: Date = now) -> Voucher {
    Voucher(
        confirmationCode: code, trainNumber: 2, departureDate: "2026-10-15",
        departureTime: arrival.addingTimeInterval(-hour),
        arrivalTime: arrival, fromStationId: 4600, toStationId: VoucherHelpers.voucherStationId, passengers: 1,
        phone: "0501234567", createdAt: createdAt
    )
}

struct VoucherHelpersTests {
    @Test func bookableFrom72HoursBeforeDepartureUntilAnHourAfterArrival() {
        let config = VoucherConfig(
            isActive: true, bookingWindowHours: 72, lateBookingMinutes: 60, lowCapacityPercent: 5,
            defaultTrainCapacity: 500
        )
        func bookable(_ departure: Double, _ arrival: Double) -> Bool {
            VoucherHelpers.isBookable(
                departure: now.addingTimeInterval(departure * hour), arrival: now.addingTimeInterval(arrival * hour),
                config: config, now: now
            )
        }
        #expect(!bookable(73, 74))
        #expect(bookable(72, 73))
        #expect(bookable(-1.5, -0.5))
        #expect(!bookable(-2.5, -1.5))
    }

    @Test func aVoucherMatchesTheSameTrainsNavonLegFromAnyStation() {
        let held = voucher("1")
        func route(_ train: Train) -> RouteItem {
            RouteItem(
                departureTime: train.departureTime, departureTimeString: "", arrivalTime: train.arrivalTime,
                arrivalTimeString: "", trains: [train]
            )
        }
        #expect(VoucherHelpers.routeVoucher([held], route: route(train(from: 4600))) == held)
        // Same train, boarding at a different station
        #expect(VoucherHelpers.routeVoucher([held], route: route(train(from: 3700))) == held)
        // Another train, or the same train number on another day
        #expect(VoucherHelpers.routeVoucher([held], route: route(train(number: 3, from: 4600))) == nil)
        #expect(VoucherHelpers.routeVoucher([held], route: route(train(from: 4600, departure: now + 24 * hour))) == nil)
    }

    @Test func theSMSCodeIsExactlyItsLengthOfDigits() {
        #expect(VoucherHelpers.extractCode(from: "Your code: 123456. Valid 5 min", length: 6) == "123456")
        #expect(VoucherHelpers.extractCode(from: "1234567 then 654321", length: 6) == "654321")
        #expect(VoucherHelpers.extractCode(from: "No code 12345", length: 6) == nil)
        #expect(VoucherHelpers.normalizeIsraeliMobile("+972 50-123-4567") == "0501234567")
        #expect(VoucherHelpers.normalizeIsraeliMobile("03-1234567") == nil)
    }
}

struct VouchersStateTests {
    @Test func aVoucherIsKeptUntilADayAfterArrival() {
        let state = VouchersState(vouchers: [
            voucher("old", arrival: now - 25 * hour), voucher("recent", arrival: now - 23 * hour),
        ])
        #expect(state.pruned(at: now).vouchers.map(\.confirmationCode) == ["recent"])
    }

    @Test func mergingAddsMissingCodesKeepsWhatsHereAndThePhone() {
        var native = VouchersState(vouchers: [voucher("a")], phone: "")
        native.vouchers[0].passengers = 3
        var legacyA = voucher("a")
        legacyA.passengers = 1
        let legacy = VouchersState(
            vouchers: [legacyA, voucher("b"), voucher("expired", arrival: now - 48 * hour)], phone: "0501234567")

        let merged = native.merging(legacy, at: now)
        #expect(merged.vouchers.map(\.confirmationCode) == ["a", "b"])
        #expect(merged.vouchers[0].passengers == 3)
        #expect(merged.phone == "0501234567")
        #expect(VouchersState(phone: "0529999999").merging(legacy, at: now).phone == "0529999999")
    }

    @Test func theUpcomingVoucherIsTheEarliestNotYetArrived() {
        let vouchers = [
            voucher("arrived", arrival: now - hour), voucher("later", arrival: now + 5 * hour),
            voucher("next", arrival: now + 2 * hour),
        ]
        #expect(vouchers.upcomingVoucher(at: now)?.confirmationCode == "next")
    }
}

@MainActor
struct VoucherOrderTests {
    @Test func anOrderedVoucherWhoseWriteFailsIsKeptUntilItsSaved() async throws {
        let directory = try ScratchDirectory()
        defer { directory.remove() }
        let store = VouchersStore(directory: directory.url, now: { now })
        await store.load()
        let ordered = voucher("A1")

        try directory.setPermissions(0o555)
        await #expect(throws: (any Error).self) { try await store.addOrdered(ordered) }
        #expect(store.vouchers == [ordered] && store.isUnsaved(confirmationCode: "A1"))

        try directory.setPermissions(0o755)
        try await store.saveUnsaved()
        #expect(store.vouchers == [ordered] && !store.isUnsaved(confirmationCode: "A1"))
        let reloaded = VouchersStore(directory: directory.url, now: { now })
        await reloaded.load()
        #expect(reloaded.vouchers == [ordered])
    }

    @Test func aReplyMovesOnlyTheStepThatSentItInItsOwnModal() throws {
        let phone = "0501234567"
        let code = Route.voucher(.code(phone: phone))
        let passengers = Route.voucher(.passengers(phone: phone))
        let modal = ModalStack(id: UUID(), root: .voucher(.order), path: [])
        let request = try #require(FlowStepRequest(flow: .voucher, modals: [modal]))
        #expect(request.path(opening: code, replacingStep: false, in: [modal]) == [code])

        // Dismissed, then another train's booking opened at the same step
        let another = ModalStack(id: UUID(), root: .voucher(.order), path: [])
        #expect(request.path(opening: code, replacingStep: false, in: [another]) == nil)
        #expect(request.path(opening: code, replacingStep: false, in: []) == nil)
        // The rider moved on in the same modal
        var moved = modal
        moved.path = [code]
        #expect(request.path(opening: code, replacingStep: false, in: [moved]) == nil)

        let verify = try #require(FlowStepRequest(flow: .voucher, modals: [moved]))
        #expect(verify.path(opening: passengers, replacingStep: true, in: [moved]) == [passengers])
        #expect(FlowStepRequest(flow: .voucher, modals: [ModalStack(id: UUID(), root: .settings(nil), path: [])]) == nil)
    }
}

struct VoucherAPITests {
    private func api(_ transport: VoucherTransport) -> VoucherAPI {
        VoucherAPI(language: .english, transport: transport)
    }

    @Test func configTakesTheFallbackForMissingZeroAndUnparsableValues() async throws {
        let body =
            #"{"result":[{"key":"isCapacityLimitionActive","value":"true"},{"key":"reservationAvailableTime","value":"48"},{"key":"ReservationMinutesLimit","value":"0"},{"key":"VouchersLimitPercent","value":"abc"},{"key":"DefaultTrainVouchers","value":null}]}"#
        let config = try await api(VoucherTransport(body: body)).getConfig()
        #expect(
            config
                == VoucherConfig(
                    isActive: true, bookingWindowHours: 48, lateBookingMinutes: 60, lowCapacityPercent: 5,
                    defaultTrainCapacity: 500))
    }

    @Test func requestsCarryTheSubscriptionKeyAndLanguage() async throws {
        let transport = VoucherTransport(
            body: #"{"result":{"success":true,"errorMessage":"OTP_SENT_SUCCESS","data":null}}"#)
        try await api(transport).sendCode(phone: "0501234567")
        let request = try #require(transport.requests.withLock { $0.first })
        #expect(request.url?.absoluteString == "https://rail-api.rail.co.il/common/api/v1/Otp/Send")
        #expect(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key") == VoucherAPI.subscriptionKey)
        let sent = try #require(
            request.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: String] })
        #expect(sent == ["userContact": "0501234567", "type": "phone", "languageId": "English"])
    }

    @Test func aFailedEnvelopeCarriesTheServersMessage() async throws {
        let transport = VoucherTransport(
            body: #"{"errorMessages":["fallback"],"result":{"success":false,"errorMessage":"INVALID_OTP","data":null}}"#
        )
        let error = await #expect(throws: VoucherAPIError.self) {
            try await api(transport).verifyCode(phone: "0501234567", code: "123456")
        }
        #expect(error?.serverMessage == "INVALID_OTP")
        #expect(VoucherFailure(try #require(error)) == .known("INVALID_OTP"))
    }

    @Test func aNonNumericConfirmationCodeIsAnErrorMessage() async throws {
        let transport = VoucherTransport(
            body: #"{"result":{"success":true,"errorMessage":null,"data":{"confirmationCode":"הרכבת מלאה"}}}"#)
        let params = OrderVoucherParams(
            trainNumber: 2, departureDate: "2026-10-15", fromStationId: 4600, toStationId: 680, passengers: 2)
        let error = await #expect(throws: VoucherAPIError.self) { try await api(transport).order(params) }
        #expect(VoucherFailure(try #require(error)) == .message("הרכבת מלאה"))

        let ok = VoucherTransport(
            body: #"{"result":{"success":true,"errorMessage":null,"data":{"confirmationCode":"98765"}}}"#)
        #expect(try await api(ok).order(params) == "98765")
    }

    @Test func aTrainWithoutANumberDoesntFailTheDay() async throws {
        let body = """
            {"result":{"success":true,"errorMessage":null,"data":[\
            {"trainNumber":null,"departureDate":"2026-10-15","remaining":3},\
            {"trainNumber":512,"departureDate":"2026-10-15","remaining":0}]}}
            """
        let capacity = try await api(VoucherTransport(body: body)).getRemainingCapacity(date: "2026-10-15")
        #expect(capacity[0].trainNumber == nil)
        #expect(capacity.first { $0.trainNumber == 512 }?.remaining == 0)
    }

    // Over a local server, so the cookie goes through the voucher session's own cookie handling (a URLProtocol stub
    // would bypass it)
    @Test func theSignInCookieFromVerifyingReachesCapacityAndOrder() async throws {
        let server = try LocalVoucherServer()
        let port = try await server.start()
        defer { server.stop() }
        let baseURL = try #require(URL(string: "http://127.0.0.1:\(port)/common/api/v1"))
        defer {
            for cookie in HTTPCookieStorage.shared.cookies(for: baseURL) ?? [] {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        let api = VoucherAPI(language: .hebrew, baseURL: baseURL)

        try await api.verifyCode(phone: "0501234567", code: "12345")
        _ = try await api.getCapacityLimit(trainNumber: 512, departureDate: "2026-10-15")
        let params = OrderVoucherParams(
            trainNumber: 512, departureDate: "2026-10-15", fromStationId: 4600, toStationId: 680, passengers: 1
        )
        #expect(try await api.order(params) == "123456789012")

        let cookies = server.cookies.withLock { $0 }
        #expect(cookies["Otp/Verify"] == .some(nil))
        #expect(cookies["TripReservation/GetCapacityLimit"]??.contains("authToken=abc") == true)
        #expect(cookies["TripReservation/OrderSeatForTrip"]??.contains("authToken=abc") == true)
    }

    @Test func anExpiredSignInAndAnHTTPErrorAreToldApart() async throws {
        let expired = await #expect(throws: VoucherAPIError.self) {
            try await api(VoucherTransport(status: 401, body: "")).getCapacityLimit(
                trainNumber: 2, departureDate: "2026-10-15")
        }
        #expect(VoucherFailure(try #require(expired)) == .codeExpired)
        #expect(VoucherFailure.reason(for: try #require(expired)) == "session_expired")

        let serverError = await #expect(throws: VoucherAPIError.self) {
            try await api(VoucherTransport(status: 500, body: #"{"errorMessages":["SOME_STATUS"]}"#))
                .getRemainingCapacity(date: "2026-10-15")
        }
        // Unmapped status codes aren't shown to people, but are reported
        #expect(VoucherFailure(try #require(serverError)) == .generic)
        #expect(VoucherFailure.reason(for: try #require(serverError)) == "SOME_STATUS")
        #expect(VoucherFailure.reason(for: VoucherAPIError.httpStatus(502, serverMessage: nil)) == "http_502")
        #expect(VoucherFailure(VoucherAPIError.connection) == .connection)
    }
}

/// An HTTP server on 127.0.0.1 standing in for rail-api.rail.co.il, one request per connection: verifying sets the
/// sign-in cookie, and every request's `Cookie` header is kept by path.
private final class LocalVoucherServer: Sendable {
    let cookies = Mutex<[String: String?]>([:])
    private let listener: NWListener
    private let queue = DispatchQueue(label: "voucher-test-server")

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
    }

    func start() async throws -> UInt16 {
        let queue = queue
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            receive(on: connection, buffer: Data())
        }
        let listener = listener
        let resumed = Flag()
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if resumed.set() { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): if resumed.set() { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, isComplete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                respond(path: request.path, cookie: request.cookie, on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                receive(on: connection, buffer: buffer)
            }
        }
    }

    /// The path below the API base and the `Cookie` header, once the headers and body are in.
    private static func parse(_ buffer: Data) -> (path: String, cookie: String?)? {
        guard let end = buffer.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
        }
        guard buffer.count - end.upperBound >= Int(headers["content-length"] ?? "") ?? 0 else { return nil }
        let target = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        let path = String(target.split(separator: "?").first ?? "")
            .replacingOccurrences(of: "/common/api/v1/", with: "")
        return (path, headers["cookie"])
    }

    private func respond(path: String, cookie: String?, on connection: NWConnection) {
        cookies.withLock { $0[path] = .some(cookie) }
        var setCookie = ""
        let data: String
        switch path {
        case "Otp/Verify":
            setCookie = "Set-Cookie: authToken=abc; Path=/; HttpOnly\r\n"
            data = "null"
        case "TripReservation/GetCapacityLimit":
            data =
                #"{"trainNumber":512,"departureDate":"2026-10-15","currentPassengers":0,"maxPassengersPerCustomerPerTrip":4}"#
        default:
            data = #"{"confirmationCode":"123456789012"}"#
        }
        let body = Data(#"{"result":{"success":true,"errorMessage":null,"data":\#(data)}}"#.utf8)
        let head =
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n"
            + "Connection: close\r\n\(setCookie)\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// Set once; `set()` says whether this call set it.
private final class Flag: Sendable {
    private let value = Mutex(false)

    func set() -> Bool {
        value.withLock { done in
            defer { done = true }
            return !done
        }
    }
}

/// Answers every request with a fixed response and keeps the requests.
private final class VoucherTransport: HTTPTransport {
    let requests = Mutex<[URLRequest]>([])
    let status: Int
    let body: Data

    init(status: Int = 200, body: String) {
        self.status = status
        self.body = Data(body.utf8)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.withLock { $0.append(request) }
        let url = try #require(request.url)
        return (body, try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
}
