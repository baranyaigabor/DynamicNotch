import Foundation

/// What a finished run means to the user: the final answer, or a readable reason why there is none.
struct AgentReply: Equatable, Sendable {
    var text: String
    var failed = false
    var signedOut = false
}

extension AgentReply {
    init(provider: AgentProvider, output: AgentRunOutput) {
        if output.timedOut {
            self.init(text: "\(provider.title) took too long and was stopped.\(provider.leftover)", failed: true)
        } else if output.overflowed {
            self.init(text: "\(provider.title) produced too much output and was stopped.\(provider.leftover)", failed: true)
        } else {
            self = switch provider {
            case .claude: Self.claude(output)
            case .codex: Self.codex(output)
            case .antigravity: Self.antigravity(output)
            case .t3code: Self.t3code(output)
            }
        }
    }

    private typealias Record = [String: Any]

    private static func claude(_ output: AgentRunOutput) -> AgentReply {
        // One object, or with verbose output switched on an array of events.
        guard let result = records(output.stdout).last(where: { $0["type"] as? String == "result" }) else { return fallback(.claude, output) }
        let text = result["result"] as? String
        let subtype = result["subtype"] as? String ?? "success"
        if result["is_error"] as? Bool != true, subtype == "success" { return success(.claude, text) }
        var message = text ?? (result["errors"] as? [String])?.joined(separator: " ") ?? subtype
        if result["api_error"] as? String == "no_credential" { message = "Not logged in. \(message)" }
        return failure(.claude, message, status: result["api_error_status"] as? Int)
    }

    private static func codex(_ output: AgentRunOutput) -> AgentReply {
        var answer: String?, fatal: String?, lastError: String?, completed = false
        for record in records(output.stdout) {
            switch record["type"] as? String {
            case "item.completed":
                // Items of type "error" are warnings about the setup, not about this run.
                if let item = record["item"] as? Record, item["type"] as? String == "agent_message" { answer = item["text"] as? String }
            case "turn.completed": completed = true
            case "turn.failed": fatal = (record["error"] as? Record)?["message"] as? String ?? "The turn failed."
            // Also sent while it reconnects, so only the end of the run tells whether it mattered.
            case "error": lastError = record["message"] as? String
            default: break
            }
        }
        if let fatal { return failure(.codex, fatal) }
        if completed || (answer != nil && output.status == 0) { return success(.codex, answer) }
        if let lastError { return failure(.codex, lastError) }
        return fallback(.codex, output)
    }

    private static func antigravity(_ output: AgentRunOutput) -> AgentReply {
        guard let result = records(output.stdout).last(where: { $0["event"] as? String == "result" })?["result"] as? Record else {
            return fallback(.antigravity, output)
        }
        if result["status"] as? String == "SUCCESS" { return success(.antigravity, result["response"] as? String) }
        return failure(.antigravity, result["error"] as? String ?? "The run ended with status \(result["status"] as? String ?? "unknown").")
    }

    private static func t3code(_ output: AgentRunOutput) -> AgentReply {
        guard let thread = records(output.stdout).last(where: { $0["status"] is String }), let status = thread["status"] as? String else {
            return fallback(.t3code, output)
        }
        switch status {
        case "completed": return success(.t3code, thread["reply"] as? String)
        case "waiting": return AgentReply(text: "T3 Code is waiting for your answer. Open the thread in T3 Code to respond.", failed: true)
        default: return failure(.t3code, thread["error"] as? String ?? "The thread ended with status \(status).")
        }
    }

    private static func success(_ provider: AgentProvider, _ text: String?) -> AgentReply {
        let answer = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AgentReply(text: answer.isEmpty ? "\(provider.title) finished without a reply." : answer)
    }

    /// The whole output as JSON, or one JSON value per line.
    private static func records(_ data: Data) -> [Record] {
        func flatten(_ value: Any) -> [Record] { (value as? [Record]) ?? (value as? Record).map { [$0] } ?? [] }
        if let whole = try? JSONSerialization.jsonObject(with: data) { return flatten(whole) }
        return data.split(separator: UInt8(ascii: "\n")).flatMap { line in
            (try? JSONSerialization.jsonObject(with: Data(line))).map(flatten) ?? []
        }
    }

    /// Nothing to parse: the last lines on standard error usually say why.
    private static func fallback(_ provider: AgentProvider, _ output: AgentRunOutput) -> AgentReply {
        let lines = String(decoding: output.stderr, as: UTF8.self)
            .replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            .split(whereSeparator: \.isNewline).suffix(3).joined(separator: " ")
        return failure(provider, lines.isEmpty ? "It stopped without an answer (exit code \(output.status))." : lines)
    }

    private static func failure(_ provider: AgentProvider, _ raw: String, status: Int? = nil) -> AgentReply {
        let message = String(redacted(unwrapped(raw)).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(400))
        let lower = message.lowercased()
        func mentions(_ phrases: [String]) -> Bool { phrases.contains { lower.contains($0) } }
        func code(_ number: Int) -> Bool { status == number || lower.range(of: "\\b\(number)\\b", options: .regularExpression) != nil }

        if provider == .t3code, mentions(["no running t3 code server", "could not reach the t3 code server"]) {
            return AgentReply(text: "T3 Code is not running. Open it and run the task again.", failed: true)
        }
        if provider == .t3code, mentions(["no t3 code project matches"]) {
            return AgentReply(text: "This folder is not a T3 Code project. Add it in T3 Code first.", failed: true)
        }
        if status == 401 || mentions(["not logged in", "please run /login", "not signed in", "please sign in", "unauthorized", "authentication_error",
                                  "authentication failed", "invalid api key", "incorrect api key", "login required", "token expired", "token has expired"]) {
            return AgentReply(text: "\(provider.title) is signed out. \(provider.signInHint)", failed: true, signedOut: true)
        }
        if code(429) || mentions(["usage limit", "rate limit", "rate_limit", "hit your limit", "quota", "resource_exhausted", "too many requests"]) {
            return AgentReply(text: "\(provider.title) reached its usage limit. \(message)", failed: true)
        }
        return AgentReply(text: "\(provider.title) failed: \(message)", failed: true)
    }

    /// Error messages often carry the server's JSON. Only the sentence inside is for reading.
    private static func unwrapped(_ message: String) -> String {
        guard let start = message.firstIndex(of: "{"),
              let json = try? JSONSerialization.jsonObject(with: Data(message[start...].utf8)) as? Record else { return message }
        let inner = (json["error"] as? Record)?["message"] as? String ?? json["message"] as? String ?? json["error"] as? String
        return String(message[..<start]) + (inner.map(unwrapped) ?? "")
    }

    /// Tools sometimes quote a key or token in an error. None of it is kept.
    private static func redacted(_ message: String) -> String {
        message.replacingOccurrences(of: #"(?i)bearer\s+\S+|(?<![A-Za-z0-9])(sk-|sk_|ya29\.|AIza|eyJ|ghp_|gho_)[A-Za-z0-9_\-.*=]+"#,
                                     with: "[hidden]", options: .regularExpression)
    }
}
