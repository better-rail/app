import Foundation

/// Where the Better Rail server lives (`api-config.ts`).
public struct APIConfiguration: Sendable, Hashable {
    public var baseURL: URL

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    public static let production = APIConfiguration(baseURL: URL(string: "https://api.better-rail.co.il/api/v1")!)
    /// `bun run api:dev` in apps/api (wrangler dev)
    public static let local = APIConfiguration(baseURL: URL(string: "http://127.0.0.1:8787/api/v1")!)
}

/// Sends a request; tests swap in fixtures.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    public var session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

public enum APIError: Error, Sendable {
    case invalidRequest(String)
    case cancelled
    case transport(any Error)
    case httpStatus(Int, body: Data)
    case decoding(String)
    /// The response decoded but has no `result` (RN: "Error fetching results")
    case missingResult
}

/// JSON over HTTP against the Better Rail server.
public struct APIClient: Sendable {
    public var configuration: APIConfiguration
    public var transport: any HTTPTransport
    /// RN's axios timeout
    public var timeout: TimeInterval = 30

    public init(configuration: APIConfiguration = .production, transport: any HTTPTransport = URLSessionTransport()) {
        self.configuration = configuration
        self.transport = transport
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// - Parameter path: relative to the base URL, e.g. "rail-api/rjpa/api/v1/timetable/searchTrainForMobile"
    public func makeRequest(
        method: String, path: String, query: [URLQueryItem] = [], body: (some Encodable)? = nil as Never?
    ) throws(APIError) -> URLRequest {
        var url = configuration.baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            do {
                request.httpBody = try Self.makeEncoder().encode(body)
            } catch {
                throw .invalidRequest(String(describing: error))
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    public func send<Response: Decodable>(_ request: URLRequest, as type: Response.Type) async throws(APIError) -> Response {
        let data = try await send(request)
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw .decoding(String(describing: error))
        }
    }

    /// The body of a 2xx response.
    public func send(_ request: URLRequest) async throws(APIError) -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch is CancellationError {
            throw .cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw .cancelled
        } catch {
            throw .transport(error)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw .httpStatus(http.statusCode, body: data)
        }
        return data
    }
}
