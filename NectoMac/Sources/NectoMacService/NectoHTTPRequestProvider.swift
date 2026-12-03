//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation
import NectoModel
import os

/// Executes a plugin's HTTP request on the Mac, outside the WebView's CORS policy.
///
/// HTTPS reaches any host. Plain HTTP only reaches this Mac, where local mock and
/// development servers run, so nothing leaves the Mac unencrypted.
public final class NectoHTTPRequestProvider: NectoOperationProvider {
    public static let key = "necto.desktop.http.request"

    public let descriptor = NectoBridgeDescriptor(
        binding: NectoBridgeBinding(name: key, version: 1),
        kind: .once,
        inputSchema: [
            "type": "object",
            "properties": [
                "url": ["type": "string"],
                "method": ["type": "string"],
                "headers": ["type": "object"],
                "bodyBase64": ["type": "string"],
            ],
            "required": ["url", "method"],
            "additionalProperties": false,
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "status": ["type": "integer"],
                "ok": ["type": "boolean"],
                "headers": ["type": "object"],
                "bodyBase64": ["type": "string"],
            ],
            "required": ["status", "ok", "headers", "bodyBase64"],
            "additionalProperties": true,
        ]
    )

    /// How long a request may go without hearing from the server. The registry owns
    /// the operation's deadline, but an operation may declare none.
    static let idleTimeout: TimeInterval = 60

    /// The body is held in memory and returned as Base64, so it is bounded well under
    /// the 32 MiB control message limit.
    static let maximumResponseBytes = 16 * 1_048_576

    private let session: URLSession
    private let idleTimeout: TimeInterval
    private let maximumResponseBytes: Int

    public convenience init() {
        self.init(configuration: .ephemeral)
    }

    init(
        configuration: URLSessionConfiguration,
        idleTimeout: TimeInterval = NectoHTTPRequestProvider.idleTimeout,
        maximumResponseBytes: Int = NectoHTTPRequestProvider.maximumResponseBytes
    ) {
        self.idleTimeout = idleTimeout
        self.maximumResponseBytes = maximumResponseBytes
        let configuration = configuration.copy() as! URLSessionConfiguration
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        // The registry owns each operation's deadline and cancels only its task.
        configuration.timeoutIntervalForRequest = idleTimeout
        configuration.timeoutIntervalForResource = .greatestFiniteMagnitude
        session = URLSession(configuration: configuration)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func invoke(input: NectoJSONValue, context _: NectoInvocationContext) async throws -> NectoJSONValue {
        let request = try Self.request(from: input, idleTimeout: idleTimeout)
        let redirects = RedirectPolicy()

        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: redirects)
            // Stops a body this method no longer reads; a finished task ignores it.
            defer { bytes.task.cancel() }
            try Task.checkCancellation()
            guard !redirects.rejected.withLock({ $0 }) else {
                throw NectoBridgeError(code: .providerFailed, message: "The server redirected to a URL this bridge cannot reach")
            }
            guard let response = response as? HTTPURLResponse else {
                throw NectoBridgeError(code: .providerFailed, message: "The server did not return an HTTP response")
            }
            let limit = maximumResponseBytes
            let tooLarge = NectoBridgeError(
                code: .providerFailed,
                message: "The response exceeded \(limit) bytes",
                details: ["maximumBytes": .number(Double(limit))]
            )
            guard response.expectedContentLength <= Int64(limit) else { throw tooLarge }
            var data = Data()
            data.reserveCapacity(max(0, Int(response.expectedContentLength)))
            for try await byte in bytes {
                guard data.count < limit else { throw tooLarge }
                data.append(byte)
            }
            // Header names are case-insensitive, so plugins read them in one casing.
            var headers: [String: NectoJSONValue] = [:]
            for (name, value) in response.allHeaderFields {
                if let name = name as? String {
                    headers[name.lowercased()] = .string(String(describing: value))
                }
            }
            return [
                "status": .number(Double(response.statusCode)),
                "ok": .bool((200...299).contains(response.statusCode)),
                "headers": .object(headers),
                "bodyBase64": .string(data.base64EncodedString()),
            ]
        } catch is CancellationError {
            throw NectoBridgeError(code: .cancelled, message: "The HTTP request was cancelled")
        } catch let error as URLError {
            let code: NectoBridgeErrorCode
            switch error.code {
            case .cancelled: code = .cancelled
            case .timedOut: code = .timeout
            default: code = .providerFailed
            }
            // Foundation error descriptions may contain the URL or authentication details.
            throw NectoBridgeError(
                code: code,
                message: "The HTTP request failed",
                details: ["urlErrorCode": .number(Double(error.errorCode))]
            )
        } catch let error as NectoBridgeError {
            throw error
        } catch {
            throw NectoBridgeError(code: .providerFailed, message: "The HTTP request failed")
        }
    }

    private static func request(from input: NectoJSONValue, idleTimeout: TimeInterval) throws -> URLRequest {
        guard let rawURL = input["url"]?.stringValue, let url = URL(string: rawURL), isReachable(url) else {
            throw NectoBridgeError(
                code: .invalidInput,
                message: "url must be an absolute HTTPS URL, or an HTTP URL on localhost"
            )
        }
        guard let method = input["method"]?.stringValue, isValidHTTPToken(method) else {
            throw NectoBridgeError(code: .invalidInput, message: "method must be a non-empty HTTP token")
        }
        var request = URLRequest(url: url, timeoutInterval: idleTimeout)
        request.httpShouldHandleCookies = false
        request.httpMethod = method
        if let value = input["headers"] {
            guard let headers = value.objectValue else {
                throw NectoBridgeError(code: .invalidInput, message: "headers must be an object of strings")
            }
            // Names are case-insensitive, so two spellings of one would race to set it.
            var names = Set<String>()
            for (name, value) in headers {
                guard isValidHTTPToken(name), names.insert(name.lowercased()).inserted,
                      let text = value.stringValue,
                      text.utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }) else {
                    throw NectoBridgeError(
                        code: .invalidInput,
                        message: "headers must contain distinct HTTP names and string values"
                    )
                }
                request.setValue(text, forHTTPHeaderField: name)
            }
        }
        if let value = input["bodyBase64"] {
            guard let text = value.stringValue, let data = Data(base64Encoded: text) else {
                throw NectoBridgeError(code: .invalidInput, message: "bodyBase64 must contain valid Base64 data")
            }
            request.httpBody = data
        }
        return request
    }

    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]

    fileprivate static func isReachable(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        switch url.scheme?.lowercased() {
        case "https": return true
        case "http": return loopbackHosts.contains(host)
        default: return false
        }
    }

    /// Every spelling that reaches this Mac, wider than the HTTP allow-list so that a
    /// redirect cannot slip in as `127.0.0.2`, `0.0.0.0`, `2130706433` or `localhost.`.
    fileprivate static func isOnThisMac(_ url: URL) -> Bool {
        guard var host = url.host?.lowercased() else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host.hasSuffix(".localhost") { return true }
        // inet_aton reads the legacy forms the resolver accepts, such as 127.1.
        var ipv4 = in_addr()
        if inet_aton(host, &ipv4) != 0 {
            return isOnThisMac(ipv4: UInt32(bigEndian: ipv4.s_addr))
        }
        var ipv6 = in6_addr()
        guard inet_pton(AF_INET6, host, &ipv6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: ipv6) { Array($0) }
        if bytes[..<15].allSatisfy({ $0 == 0 }) { return bytes[15] <= 1 }
        guard bytes[..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff else { return false }
        return isOnThisMac(ipv4: bytes[12...].reduce(0) { $0 << 8 | UInt32($1) })
    }

    private static func isOnThisMac(ipv4 address: UInt32) -> Bool {
        address >> 24 == 127 || address == 0
    }

    private static func isValidHTTPToken(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || "!#$%&'*+-.^_`|~".utf8.contains($0)
        }
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
        let rejected = OSAllocatedUnfairLock(initialState: false)

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            // A server elsewhere must not pick which service on this Mac receives the request.
            guard let destination = request.url, NectoHTTPRequestProvider.isReachable(destination),
                  !NectoHTTPRequestProvider.isOnThisMac(destination)
                    || response.url.map(NectoHTTPRequestProvider.isOnThisMac) == true else {
                rejected.withLock { $0 = true }
                completionHandler(nil)
                return
            }
            var request = request
            // Like fetch, credentials set for one origin are not sent to another.
            if let source = task.originalRequest?.url, Self.origin(of: source) != Self.origin(of: destination) {
                request.setValue(nil, forHTTPHeaderField: "Authorization")
                request.setValue(nil, forHTTPHeaderField: "Cookie")
            }
            completionHandler(request)
        }

        private static func origin(of url: URL) -> String {
            let scheme = url.scheme?.lowercased() ?? ""
            let port = url.port ?? (scheme == "http" ? 80 : 443)
            return "\(scheme)://\(url.host?.lowercased() ?? ""):\(port)"
        }
    }
}
