import Foundation

@main enum AssistantTests {
    static func decode(_ value: String, _ format: AssistantConfig.Format) throws -> String {
        var decoder = AssistantDecoder(format)
        for b in value.utf8 { try decoder.feed(b) }
        return try decoder.finish()
    }
    @MainActor static func main() async throws {
        let config = AssistantConfig()
        precondition(config.valid && config.isDeepSeek && config.scope == "https://api.deepseek.com/chat/completions")
        let msg = AssistantMessage(role: "user", text: "Tiny example")
        let request = try AssistantAPI.request(config: config, token: "test-only", messages: [msg],
                                               instruction: "Example", fast: true)
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        precondition((body["thinking"] as? [String: String])?["type"] == "disabled" && body["stream"] as? Bool == true)
        for invalid in ["http://example.org", "https://user@site", "https://example.org/v1?token=x", "file:///secret",
                        "https://model.example#fragment", "https://site/a/../b", "https://domain:0/v1"] {
            precondition(AssistantConfig(base: invalid).endpoint == nil)
        }
        for internalHost in ["localhost", "127.0.0.1", "192.168.3.1", "100.65.0.1", "172.24.0.5", "10.0.0.1",
                             "instance.local", "fd00::12", "[::1]", "fe80::1"] {
            precondition(AssistantConfig.privateHost(internalHost))
        }
        precondition(!AssistantConfig.privateHost("api.deepseek.com") && !AssistantConfig.privateHost("172.32.1.1"))
        let safe = AssistantSafety.redact("token=demo-other API_KEY=\"test-secret\" Authorization: Bearer credential\n-----BEGIN PRIVATE KEY-----\nsecret\n-----END PRIVATE KEY-----")
        precondition(!safe.contains("credential") && !safe.contains("secret") && !safe.contains("demo-other"))
        precondition(AssistantSafety.insertable("pwd"))
        for bad in ["echo\nrun", "a\r", "b\t", "\u{1b}c", "echo \u{202e}", "test\u{2028}test", "  "] {
            precondition(!AssistantSafety.insertable(bad))
        }
        let response = try decode(#"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"ready"}]}]}"#, .responses)
        precondition(response == "ready")
        for invalid in [
            "data: {\"type\":\"response.output_text.delta\",\"delta\":\"oops\"}\n\ndata: [DONE]\n\n",
            "data: {\"type\":\"response.incomplete\"}\n\n", "data: {\"type\":\"response.failed\"}\n\n",
            "data: {\"type\":\"error\"}\n\n", "data: {\"type\":\"response.output_text.done\"}\n\n"] {
            precondition((try? decode(invalid, .responses)) == nil)
        }
        let chat = AssistantChat()
        var mock = OfflineModel.config
        chat.draft = "# list files"
        chat.context = "password=secret"
        let plan = try chat.review(config: mock)
        precondition(plan.intent == .command && plan.model == "fast-test" && !plan.included.contains("secret"))
        await chat.submit(plan, token: "", transport: OfflineModel.transport).value
        precondition(chat.problem == nil && chat.messages.last?.text == OfflineModel.sample && chat.messages.count == 2)
        chat.draft = "Explain"
        chat.useHistory = true
        let second = try chat.review(config: mock)
        precondition(second.history.count == 2 && second.model == "review-test")
        mock.format = .responses
        let newProvider = try chat.review(config: mock)
        precondition(newProvider.history.isEmpty)
        let req = try AssistantAPI.request(config: mock, token: "", messages: newProvider.messages, instruction: "Test", fast: false)
        let data = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        precondition(data["input"] != nil && data["store"] as? Bool == false && data["model"] as? String == "review-test")
        await chat.submit(newProvider, token: "", transport: OfflineModel.transport).value
        precondition(chat.messages.last?.text == "One 你好" && chat.messages.count == 2)
        chat.draft = "Still here"
        mock.format = .chat
        for path in ["denied", "redirect", "partial"] {
            mock.base = "https://assistant.invalid/" + path
            let test = try chat.review(config: mock)
            await chat.submit(test, token: "", transport: OfflineModel.transport).value
            precondition(chat.messages.count == 2 && chat.problem != nil && chat.draft == "Still here" && !chat.generating)
        }
        mock.base = "https://assistant.invalid/wait"
        let stop = try chat.review(config: mock)
        let work = chat.submit(stop, token: "", transport: OfflineModel.transport)
        try await Task.sleep(for: .milliseconds(100))
        chat.cancel()
        await work.value
        precondition(!chat.generating && chat.draft == "Still here" && chat.messages.count == 2)
        mock.base = "https://assistant.invalid/json"
        mock.streaming = false
        let last = try chat.review(config: mock)
        await chat.submit(last, token: "", transport: OfflineModel.transport).value
        precondition(chat.messages.last?.text == "One complete reply")
        chat.clear()
        precondition(chat.messages.isEmpty && chat.context.isEmpty && chat.draft.isEmpty)
        print("PASS: API scope, payloads, both stream decoders, redaction, chat isolation, error and cancellation handling")
    }
}
