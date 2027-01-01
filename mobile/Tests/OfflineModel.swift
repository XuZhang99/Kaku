import Foundation

// The disposable app and host tests use a private URLProtocol. All requests
// from this configuration terminate here, even on invalid fixture URLs.
final class OfflineModel: URLProtocol, @unchecked Sendable {
    static var transport: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineModel.self]
        return config
    }

    static var config: AssistantConfig {
        AssistantConfig(base: "https://assistant.invalid/v1", model: "fast-test", chatModel: "review-test")
    }

    static let sample = """
    ### Check the build

    The command failed because the compiler cannot find **Build.swift**. Run this read-only check from the project root.

    \u{60}\u{60}\u{60}sh
    ls -l Sources/Build.swift
    \u{60}\u{60}\u{60}

    - Check the filename and its capitalization.
    - Confirm that the project root is correct.
    """

    private static func event(_ object: [String: Any]) -> String {
        let body = try! JSONSerialization.data(withJSONObject: object)
        return "data: " + String(decoding: body, as: UTF8.self) + "\r\n\r\n"
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "assistant.invalid" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        var code = 200
        var value = ""
        if url.path.hasPrefix("/denied/") { code = 401 }
        else if url.path.hasPrefix("/redirect/") { code = 302 }
        else if url.path.hasPrefix("/wait/") { return }
        else if url.path.hasPrefix("/partial/") {
            value = Self.event(["choices": [["delta": ["content": "unfinished"]]]])
        } else if url.path.hasSuffix("/responses") {
            value = Self.event(["type": "response.output_text.delta", "delta": "One"])
            value += Self.event(["type": "response.output_text.delta", "delta": " 你好"])
            value += Self.event(["type": "response.completed", "response": ["status": "completed"]])
        } else if url.path.hasPrefix("/json/") {
            value = #"{"choices":[{"message":{"content":"One complete reply"},"finish_reason":"stop"}]}"#
        } else {
            value = ": keep-alive\n\n"
            value += Self.event(["choices": [["delta": ["reasoning_content": "internal-test-data"]]]])
            for line in Self.sample.components(separatedBy: "\n").enumerated() {
                value += Self.event(["choices": [["delta": ["content": (line.offset == 0 ? "" : "\n") + line.element]]]])
            }
            value += Self.event(["choices": [["delta": [:], "finish_reason": "stop"]]]) + "data: [DONE]\n\n"
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": value.hasPrefix("{") ? "application/json" : "text/event-stream"
        ])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let bytes = Data(value.utf8)
        for start in stride(from: 0, to: bytes.count, by: 31) {
            client?.urlProtocol(self, didLoad: bytes.subdata(in: start..<min(start + 31, bytes.count)))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}
