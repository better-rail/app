import Foundation

/// What to tell the rider about a failed voucher request (`voucher-error.ts`); the screen resolves `localizationKey`.
public enum VoucherFailure: Sendable, Hashable {
    case connection
    /// The sign-in cookie lasts 5 minutes; past that, capacity and order calls are rejected
    case codeExpired
    /// A status code with its own string (`voucher.errors.<code>`)
    case known(String)
    /// Free text from the server, already localized
    case message(String)
    case generic

    static let knownErrorCodes: Set<String> = ["INVALID_OTP", "OTP_NOT_FOUND", "MAX_PASSENGERS_PER_TRIP_EXCEEDED"]

    /// `voucherErrorText`
    public init(_ error: any Error) {
        let apiError = error as? VoucherAPIError
        if case .connection = apiError {
            self = .connection
        } else if case .httpStatus(401, _) = apiError {
            self = .codeExpired
        } else if let message = apiError?.serverMessage, !message.isEmpty {
            if Self.knownErrorCodes.contains(message) {
                self = .known(message)
            } else if !Self.isStatusCode(message) {
                // Unmapped status codes (UPPER_SNAKE) aren't meant for people; free text is already localized
                self = .message(message)
            } else {
                self = .generic
            }
        } else {
            self = .generic
        }
    }

    /// The string to show; nil for `.message`, whose text is the server's own.
    public var localizationKey: String? {
        switch self {
        case .connection: "voucher.connectionError"
        case .codeExpired: "voucher.codeExpired"
        case .known(let code): "voucher.errors.\(code)"
        case .message: nil
        case .generic: "voucher.genericError"
        }
    }

    /// Analytics-safe failure category; free-text server messages are dropped (`voucherErrorReason`).
    public static func reason(for error: any Error) -> String {
        let apiError = error as? VoucherAPIError
        if case .connection = apiError { return "connection" }
        if case .httpStatus(401, _) = apiError { return "session_expired" }
        if let message = apiError?.serverMessage, !message.isEmpty {
            return isStatusCode(message) ? message : "server_message"
        }
        if case .httpStatus(let status, _) = apiError { return "http_\(status)" }
        return "unknown"
    }

    static func isStatusCode(_ message: String) -> Bool {
        message.wholeMatch(of: /[A-Z_]+/) != nil
    }
}
