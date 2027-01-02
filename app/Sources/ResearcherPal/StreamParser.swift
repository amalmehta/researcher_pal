import Foundation

/// Turns the `claude` CLI's stream-JSON output into the few events the app acts on. It holds no state and starts
/// no process, so it can be tested against recorded lines: this is the one place that breaks when the CLI's output
/// format changes.
enum StreamParser {
    enum Event {
        case session(String)
        case text(String)
        /// A tool call, already in plain words ("Read concept_graph.md").
        case tool(String)
        case ask(Ask)
        /// A request the app has no answer for; it must be refused rather than left waiting.
        case unsupported(requestID: String, subtype: String)
        case cancel(requestID: String)
        case result(Outcome)
    }

    /// The assistant wants to run a command or touch a file and is waiting for a yes or no.
    struct Ask {
        let requestID: String
        let tool: String
        let title: String
        let summary: String
        let detail: String?
        let input: [String: Any]
    }

    struct Outcome {
        let sessionID: String?
        /// What this process spent, as the CLI reports it.
        let costUSD: Double?
        let failed: Bool
        let reasons: [String]
        let turns: Int
    }

    static func parse(line raw: String) -> [Event] {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, let data = line.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }

        switch event["type"] as? String {
        case "system":
            return (event["session_id"] as? String).map { [.session($0)] } ?? []
        case "assistant":
            guard let message = event["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { return [] }
            return content.compactMap { part in
                switch part["type"] as? String {
                case "text":
                    let text = (part["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : .text(text)
                case "tool_use":
                    return .tool(describe(tool: part))
                default:
                    return nil
                }
            }
        case "control_request":
            guard let requestID = event["request_id"] as? String,
                  let request = event["request"] as? [String: Any] else { return [] }
            let subtype = request["subtype"] as? String ?? "this request"
            guard subtype == "can_use_tool" else { return [.unsupported(requestID: requestID, subtype: subtype)] }
            let tool = request["tool_name"] as? String ?? "tool"
            let input = request["input"] as? [String: Any] ?? [:]
            // The title is the app's own plain question; the assistant's explanation goes underneath, once.
            let summary = summary(tool: tool, input: input, display: request["display_name"] as? String)
            let explanation = (request["description"] as? String) ?? (input["description"] as? String)
            return [.ask(Ask(requestID: requestID, tool: tool, title: title(tool: tool), summary: summary,
                             detail: explanation == summary ? nil : explanation, input: input))]
        case "control_cancel_request":
            return (event["request_id"] as? String).map { [.cancel(requestID: $0)] } ?? []
        case "result":
            // A failed API call (an expired login, say) still reports subtype "success"; is_error is what says
            // the run failed.
            let subtype = event["subtype"] as? String ?? "success"
            let failed = event["is_error"] as? Bool == true || subtype != "success"
            var reasons: [String] = []
            if failed {
                reasons = (event["errors"] as? [String]) ?? []
                if let text = event["result"] as? String, !text.isEmpty { reasons.insert(text, at: 0) }
            }
            return [.result(Outcome(sessionID: event["session_id"] as? String,
                                    costUSD: event["total_cost_usd"] as? Double,
                                    failed: failed, reasons: reasons, turns: event["num_turns"] as? Int ?? 0))]
        default:
            return []
        }
    }

    /// Splits complete lines off the front of `buffer`, decoding each one whole: a pipe read can end in the middle
    /// of a multi-byte character. With `all`, the unterminated rest counts as a line too.
    static func takeLines(from buffer: inout Data, all: Bool) -> [String] {
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        if all, !buffer.isEmpty {
            lines.append(String(decoding: buffer, as: UTF8.self))
            buffer.removeAll()
        }
        return lines
    }

    /// The "not logged in" failure can arrive on stderr, in a result, or as ordinary assistant text.
    static func looksLikeLoginFailure(_ text: String) -> Bool {
        text.contains("OAuth") || text.contains("/login")
            || text.localizedCaseInsensitiveContains("authentication_error")
            || text.localizedCaseInsensitiveContains("401") && text.localizedCaseInsensitiveContains("api error")
    }

    static func title(tool: String) -> String {
        switch tool {
        case "Bash": return "Run a command?"
        case "Write", "Edit", "MultiEdit", "NotebookEdit": return "Change a file?"
        case "Read", "Glob", "Grep": return "Read files outside this folder?"
        case "WebFetch", "WebSearch": return "Use the web?"
        default: return "Use \(tool)?"
        }
    }

    static func summary(tool: String, input: [String: Any], display: String?) -> String {
        for key in ["command", "file_path", "notebook_path", "path", "url", "query", "pattern"] {
            if let value = input[key] as? String { return value }
        }
        if let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes]),
           let json = String(data: data, encoding: .utf8), json != "{}" {
            return "\(display ?? tool) \(json.prefix(400))"
        }
        return display ?? tool
    }

    /// A step in plain words ("Read concept_graph.md", "Ran: run the exercise's tests"), not the raw tool call.
    static func describe(tool part: [String: Any]) -> String {
        let name = part["name"] as? String ?? "tool"
        let input = part["input"] as? [String: Any] ?? [:]
        let string = { (key: String) in (input[key] as? String).map { String($0.prefix(110)) } }
        let file = { (key: String) in string(key).map { URL(fileURLWithPath: $0).lastPathComponent } }
        switch name {
        case "Read": return "Read " + (file("file_path") ?? "a file")
        case "Write": return "Wrote " + (file("file_path") ?? "a file")
        case "Edit", "MultiEdit", "NotebookEdit": return "Edited " + (file("file_path") ?? file("notebook_path") ?? "a file")
        case "Bash": return string("description").map { "Ran: " + $0 } ?? "Ran a command"
        case "Glob", "Grep": return "Searched files" + (string("pattern").map { " for " + $0 } ?? "")
        case "Skill": return "Opened the " + (string("skill") ?? "") + " skill"
        case "WebSearch": return "Searched the web: " + (string("query") ?? "")
        case "WebFetch": return "Read " + (string("url").flatMap { URL(string: $0)?.host } ?? "a web page")
        case "TodoWrite": return "Updated its plan"
        case "Task", "Agent": return "Started a helper" + (string("description").map { ": " + $0 } ?? "")
        default: return name
        }
    }
}

/// The flags the app passes to `claude`. If a CLI update drops one, every run fails in a way that's hard to read, so
/// the app checks the CLI's own help text at launch and says which flag is gone.
enum CLIContract {
    static let requiredFlags = ["--print", "--input-format", "--output-format", "--verbose", "--permission-prompt-tool",
                                "--permission-mode", "--model", "--add-dir", "--max-budget-usd",
                                "--append-system-prompt", "--allowedTools", "--disallowedTools", "--resume"]

    static func missingFlags(inHelp help: String) -> [String] {
        requiredFlags.filter { !help.contains($0) }
    }

    /// "2.1.284" from "2.1.284 (Claude Code)".
    static func version(from output: String) -> String? {
        output.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression).map { String(output[$0]) }
    }
}
