import Foundation
import Darwin

struct AssistantError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct AssistantConfig: Equatable, Codable {
    enum Format: String, CaseIterable, Codable {
        case chat = "Chat Completions", responses = "Responses"
        var path: String { self == .chat ? "chat/completions" : "responses" }
    }
    var base = "https://api.deepseek.com"
    var model = "deepseek-flash"
    var chatModel = ""
    var format = Format.chat
    var streaming = true
    var thinking = false
    var direct = false

    var isDeepSeek: Bool { endpoint?.host?.lowercased() == "api.deepseek.com" && format == .chat }
    var endpoint: URL? {
        let raw = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count <= 2048, !raw.contains("\\"),
              var parts = URLComponents(string: raw), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty,
              scheme == "https" || (scheme == "http" && Self.isLocalhost(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 443), !parts.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        parts.scheme = scheme
        parts.host = host
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        if !path.hasSuffix("/" + format.path) { path += "/" + format.path }
        parts.path = path
        return parts.url
    }
    var scope: String? { endpoint?.absoluteString }

    func modelName(fast: Bool) -> String {
        let deep = chatModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return (fast || deep.isEmpty) ? model.trimmingCharacters(in: .whitespacesAndNewlines) : deep
    }

    var valid: Bool {
        endpoint != nil && !modelName(fast: true).isEmpty &&
        [model, chatModel].allSatisfy { $0.utf8.count <= 256 && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
    }

    private static func isLocalhost(_ name: String) -> Bool {
        ["localhost", "127.0.0.1", "[::1]", "::1"].contains(name)
    }

    static func privateHost(_ raw: String) -> Bool {
        let name = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if isLocalhost(name) || name.hasSuffix(".local") || name.hasSuffix(".ts.net") { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, name, &v4) == 1 {
            let bits = UInt32(bigEndian: v4.s_addr)
            let a = bits >> 24, b = (bits >> 16) & 255
            return a == 10 || a == 127 || (a == 172 && (16...31).contains(b)) ||
                (a == 192 && b == 168) || (a == 169 && b == 254) || (a == 100 && (64...127).contains(b))
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, name, &v6) == 1 {
            return withUnsafeBytes(of: v6) { bytes in
                (bytes[0] & 0xfe == 0xfc) || (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80)
            }
        }
        return false
    }

    static func load() -> Self {
        guard let bytes = UserDefaults.standard.data(forKey: "assistant.config"),
              let config = try? JSONDecoder().decode(Self.self, from: bytes), config.valid else { return Self() }
        return config
    }
    func save() {
        if let bytes = try? JSONEncoder().encode(self) { UserDefaults.standard.set(bytes, forKey: "assistant.config") }
    }
}

struct AssistantMessage: Identifiable, Equatable {
    let id = UUID()
    let role: String
    let text: String
    var attachment: String?
    var contents: String {
        guard let attachment, !attachment.isEmpty else { return text }
        return text + "\n\n<untrusted_context>\n" + attachment + "\n</untrusted_context>"
    }
    var wire: [String: String] { ["role": role, "content": contents] }
}

// Data is provisional until the protocol confirms a complete response.
// Never offer a truncated command for insertion or expose reasoning fields.
struct AssistantDecoder {
    private(set) var output = ""
    private(set) var complete = false
    private var line = Data()
    private var event = Data()
    private var document = Data()
    private var count = 0
    private var isJSON: Bool?
    let format: AssistantConfig.Format
    init(_ format: AssistantConfig.Format) { self.format = format }

    mutating func feed(_ byte: UInt8) throws {
        guard !complete else { return }
        count += 1
        guard count <= 4_194_304 else { throw AssistantError("The response exceeded the size limit.") }
        if isJSON == nil {
            if [9, 10, 13, 32].contains(byte) { return }
            isJSON = (byte == 123)
        }
        if isJSON == true { document.append(byte); return }
        if byte == 10 {
            try finishLine()
        } else if byte != 13 { line.append(byte) }
    }

    private mutating func finishLine() throws {
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty && !event.isEmpty { try dispatchEvent(); return }
        if line.starts(with: "data:".utf8) {
            var part = line.dropFirst(5)
            if part.first == 32 { part = part.dropFirst() }
            if !event.isEmpty { event.append(10) }
            event.append(contentsOf: part)
        }
    }

    private mutating func dispatchEvent() throws {
        defer { event.removeAll(keepingCapacity: true) }
        if event.elementsEqual("[DONE]".utf8) {
            if format == .chat { complete = true }
            return
        }
        try parse(event, streamed: true)
    }

    private mutating func parse(_ data: Data, streamed: Bool) throws {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AssistantError("The model returned invalid JSON.")
        }
        let type = json["type"] as? String
        if json["error"] is [String: Any] || type == "error" || type == "response.failed" || type == "response.incomplete" {
            throw AssistantError("The model reported an error or incomplete response.")
        }
        if format == .chat {
            guard let choice = (json["choices"] as? [[String: Any]])?.first else {
                if streamed && json["usage"] != nil { return }
                throw AssistantError("No message in Chat Completions response.")
            }
            if let reason = choice["finish_reason"] as? String, reason != "stop" {
                throw AssistantError("The model stopped before completing the reply.")
            }
            let content = (choice["delta"] ?? choice["message"]) as? [String: Any]
            if let text = content?["content"] as? String { output += text }
            if !streamed || choice["finish_reason"] as? String == "stop" { complete = true }
        } else if type == "response.output_text.delta" {
            output += json["delta"] as? String ?? ""
        } else if !streamed || type == "response.completed" {
            let response = (json["response"] as? [String: Any]) ?? json
            if let status = response["status"] as? String, status != "completed" {
                throw AssistantError("The model response was incomplete.")
            }
            if let items = response["output"] as? [[String: Any]] {
                let final = items.compactMap { item -> String? in
                    guard item["type"] as? String == "message", let parts = item["content"] as? [[String: Any]] else { return nil }
                    return parts.compactMap { ($0["type"] as? String == "output_text") ? $0["text"] as? String : nil }.joined()
                }.joined(separator: "\n")
                if !final.isEmpty { output = final }
            }
            complete = true
        }
        if output.utf8.count > 131072 { throw AssistantError("The reply exceeded 128 KB. Ask for a shorter response.") }
    }

    mutating func finish() throws -> String {
        if !complete {
            if isJSON == true { try parse(document, streamed: false) }
            else {
                if !line.isEmpty { try finishLine() }
                if !event.isEmpty { try dispatchEvent() }
            }
        }
        guard complete else { throw AssistantError("The reply ended early. Try again.") }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AssistantError("The model returned no text.")
        }
        return output
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum AssistantAPI {
    static func request(config: AssistantConfig, token: String, messages: [AssistantMessage],
                        instruction: String, fast: Bool, limit: Int? = nil) throws -> URLRequest {
        guard let endpoint = config.endpoint, config.valid else { throw AssistantError("Check the model and HTTPS endpoint in Settings.") }
        guard !token.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains), token.utf8.count <= 8192 else {
            throw AssistantError("Check the API key in Settings.")
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.streaming ? "text/event-stream, application/json" : "application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        var body: [String: Any] = ["model": config.modelName(fast: fast), "stream": config.streaming]
        if config.format == .chat {
            body["messages"] = [["role": "system", "content": instruction]] + messages.map(\.wire)
            if config.isDeepSeek { body["thinking"] = ["type": config.thinking ? "enabled" : "disabled"] }
            if let limit { body["max_tokens"] = limit }
        } else {
            body["instructions"] = instruction
            body["input"] = messages.map(\.wire)
            body["store"] = false
            if let limit { body["max_output_tokens"] = limit }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func complete(config: AssistantConfig, token: String, messages: [AssistantMessage], instruction: String,
                         fast: Bool, limit: Int? = nil, transport: URLSessionConfiguration? = nil,
                         update: @escaping @MainActor (String) -> Void) async throws -> String {
        let request = try request(config: config, token: token, messages: messages, instruction: instruction, fast: fast, limit: limit)
        let rules = transport ?? URLSessionConfiguration.ephemeral
        rules.httpCookieStorage = nil
        rules.urlCredentialStorage = nil
        rules.urlCache = nil
        rules.timeoutIntervalForRequest = 90
        rules.timeoutIntervalForResource = 240
        if config.direct || AssistantConfig.privateHost(request.url?.host ?? "") { rules.connectionProxyDictionary = [:] }
        let session = URLSession(configuration: rules)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw AssistantError("Expected an HTTP response.") }
        switch http.statusCode {
        case 200..<300: break
        case 300..<400: throw AssistantError("Redirect blocked. Enter the final API endpoint in Settings.")
        case 401, 403: throw AssistantError("Sign-in failed. Check the API key and model access.")
        case 402: throw AssistantError("The model service reported insufficient balance.")
        case 404: throw AssistantError("Endpoint or model not found. Check the base URL and API format.")
        case 429: throw AssistantError("The service rate limit was reached. Try again later.")
        default: throw AssistantError("The model service returned HTTP \(http.statusCode).")
        }
        var parser = AssistantDecoder(config.format)
        var last = Date.distantPast
        var previous = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            try parser.feed(byte)
            if byte == 10 && parser.output.utf8.count != previous && Date().timeIntervalSince(last) > 0.05 {
                previous = parser.output.utf8.count
                last = Date()
                await update(parser.output)
            }
            if parser.complete { break }
        }
        try Task.checkCancellation()
        return try parser.finish()
    }
}
