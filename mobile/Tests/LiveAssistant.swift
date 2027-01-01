// Optional, disposable simulator target. Never included in production or
// in the offline smoke tests. Read the API token once from a private FIFO.
import Foundation

extension Workspace {
    @MainActor func smoke() async {
        guard ProcessInfo.processInfo.environment["KAKU_LIVE_ASSISTANT"] == "1" else { return }
        func result(_ text: String) {
            try? text.write(to: URL.documentsDirectory.appending(path: "live-result"), atomically: true, encoding: .utf8)
        }
        let fifo = FileManager.default.temporaryDirectory.appending(path: "deepseek-test-input")
        let token = await Task.detached {
            guard let handle = try? FileHandle(forReadingFrom: fifo) else { return "" }
            defer { try? handle.close() }
            guard let data = try? handle.readToEnd(), data.count <= 8192 else { return "" }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
        guard !token.isEmpty else { result("FAILED Could not read the test credential.");return }
        let chat = AssistantChat()
        chat.intent = .command
        chat.draft = "Give the POSIX command to print the current working directory. Reply only with that command in a sh code block."
        do {
            let config = AssistantConfig()
            guard config.scope == "https://api.deepseek.com/chat/completions", config.streaming,
                  config.model == "deepseek-flash" else { result("FAILED Unexpected test configuration."); return }
            let plan = try chat.review(config: config)
            await chat.submit(plan, token: token, limit: 96).value
            if let problem = chat.problem { result("FAILED " + problem); return }
            guard let reply = chat.messages.last, reply.role == "assistant",
                  reply.text.components(separatedBy: .newlines).contains(where: { $0.trimmingCharacters(in: .whitespaces) == "pwd" })
            else { result("FAILED Expected command missing.");return }
            result("PASS DeepSeek Flash returned pwd through the native assistant. No command was run.")
        } catch { result("FAILED Could not prepare the synthetic request.") }
    }
}
