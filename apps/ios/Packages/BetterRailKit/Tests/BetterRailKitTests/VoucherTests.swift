import Foundation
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
