import Foundation

/// Every failure the AirLabs layer can report. Messages never contain the API key or request URLs.
public enum AirLabsError: Error, Equatable, Sendable, LocalizedError {
    case missingAPIKey
    case invalidAPIKey
    case expiredAPIKey
    case minuteLimitExceeded
    case hourLimitExceeded
    case monthLimitExceeded
    case invalidParameters(String)
    case unknownMethod
    case internalServerError
    case unknownAPIError(code: String, message: String)
    case http(status: Int)
    case network(code: Int, description: String)
    case invalidResponse(String)
    case quotaExhausted(QuotaDenial)
    case keyRejectedEarlier

    /// Builds an error from AirLabs' `{"error": {"code", "message"}}` body. `not_found` is not an error here; callers handle it.
    static func fromAPI(code: String?, message: String?) -> AirLabsError {
        let msg = (message ?? "").prefix(200).description
        switch code {
        case "unknown_api_key": return .invalidAPIKey
        case "expired_api_key": return .expiredAPIKey
        case "minute_limit_exceeded": return .minuteLimitExceeded
        case "hour_limit_exceeded": return .hourLimitExceeded
        case "month_limit_exceeded": return .monthLimitExceeded
        case "wrong_params": return .invalidParameters(msg)
        case "unknown_method": return .unknownMethod
        case "internal_error": return .internalServerError
        default: return .unknownAPIError(code: code ?? "unknown", message: msg)
        }
    }

    public var errorDescription: String? { userMessage }

    public var userMessage: String {
        switch self {
        case .missingAPIKey: "No AirLabs API key is set. Add it in Settings."
        case .invalidAPIKey: "AirLabs rejected the API key. Check it in Settings."
        case .expiredAPIKey: "The AirLabs API key has expired. Renew it on airlabs.co and update it in Settings."
        case .keyRejectedEarlier: "Requests are paused because AirLabs rejected the API key. Save a valid key in Settings to resume."
        case .minuteLimitExceeded: "AirLabs per-minute limit reached. Requests pause for a minute."
        case .hourLimitExceeded: "AirLabs hourly limit reached. Requests pause for an hour."
        case .monthLimitExceeded: "AirLabs reports the monthly allowance is used up. Requests pause until the reset date."
        case .invalidParameters(let m): "AirLabs did not accept the request parameters\(m.isEmpty ? "" : ": \(m)")."
        case .unknownMethod: "AirLabs does not support this request."
        case .internalServerError: "AirLabs had an internal error. Try again later."
        case .unknownAPIError(let code, let m): "AirLabs error (\(code))\(m.isEmpty ? "" : ": \(m)")."
        case .http(let status): "AirLabs returned HTTP \(status)."
        case .network(_, let d): "Network problem: \(d)"
        case .invalidResponse(let d): "Unexpected response from AirLabs (\(d))."
        case .quotaExhausted(let denial): denial.message
        }
    }

    /// Whether the error blocks further requests for a while (so the UI can say "paused").
    public var isRateLimit: Bool {
        switch self {
        case .minuteLimitExceeded, .hourLimitExceeded, .monthLimitExceeded, .quotaExhausted: true
        default: false
        }
    }

    /// Maps transport errors without leaking the failing URL (which contains the key).
    static func transport(_ error: Error) -> AirLabsError {
        if let u = error as? URLError {
            let text: String = switch u.code {
            case .notConnectedToInternet: "you appear to be offline."
            case .timedOut: "the request timed out."
            case .networkConnectionLost: "the connection was lost."
            case .cannotFindHost, .dnsLookupFailed: "AirLabs could not be reached."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate:
                "a secure connection could not be established."
            default: "request failed (code \(u.code.rawValue))."
            }
            return .network(code: u.code.rawValue, description: text)
        }
        return .network(code: -1, description: "request failed.")
    }
}
