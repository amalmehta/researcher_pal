import Foundation

/// Drives the `claude` CLI that is already installed on this Mac, in headless streaming mode, and turns its
/// NDJSON output into a transcript. No API key: it uses the CLI's own login.
///
/// The app is the CLI's permission host (`--permission-prompt-tool stdio`): when the assistant wants to do
/// something that needs approval (run a command, write outside the paper's folder), the CLI asks over stdin/stdout
/// and the app shows the request. Without a host, a headless CLI denies every such request on its own, so the
/// skills could not download a paper, extract its text or run an exercise's tests.
@MainActor
final class ClaudeRunner: ObservableObject {
    struct Item: Identifiable, Codable {
        enum Kind: String, Codable { case user, assistant, tool, result, error }
        var id = UUID()
        let kind: Kind
        let text: String
        /// What the transcript shows: a short label for the long prompts the app writes.
        var label: String?
        var shown: String { label ?? text }
    }

    /// Sonnet by default: tutoring and research on material that's already built and checked don't need Opus,
    /// and it costs about a fifth as much. Opus stays one click away in Settings.
    nonisolated static let defaultModel = "sonnet"

    struct Settings {
        var model: String = ClaudeRunner.defaultModel
        var permissionMode: String = "acceptEdits"
        var commands: CommandPolicy = .ask
        var maxBudgetUSD: Double = 10
        /// Folders outside the run's own that the assistant may write without asking (the knowledge graph's).
        var extraDirectories: [URL] = []
    }

    enum CommandPolicy: String, CaseIterable {
        case ask, always, never
    }

    /// Something the assistant is waiting for the user to allow or deny.
    struct PermissionRequest: Identifiable {
        let id: String              // the CLI's request_id
        let title: String
        let summary: String         // the command, file or URL, shown verbatim
        let detail: String?         // the assistant's own explanation, when it gave one
        let tool: String
        fileprivate let input: [String: Any]
    }

    enum Decision { case allow, allowAll, deny }

    /// How one turn ended, for the run history (cost estimates) and the queue.
    struct Summary {
        let label: String
        let costUSD: Double
        let seconds: TimeInterval
        let failed: Bool
        let stopped: Bool
        let model: String
    }

    /// What is kept on disk between launches, so a tutoring conversation survives quitting the app.
    private struct Saved: Codable {
        var sessionID: String?
        var items: [Item]
        var costUSD: Double
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var isRunning = false
    @Published private(set) var sessionID: String?
    /// Everything this conversation has cost so far, over all its turns.
    @Published private(set) var costUSD: Double = 0
    @Published private(set) var needsLogin = false
    @Published private(set) var lastError: String?
    @Published private(set) var permissionRequests: [PermissionRequest] = []
    /// What the run in progress is called ("Analyze this paper").
    @Published private(set) var runningLabel: String?

    /// Called on the main actor when a turn ends or is stopped, and whenever `isRunning` changes.
    var onFinish: ((Summary) -> Void)?
    var onStateChange: (() -> Void)?

    /// The folder this runner works in, and where its conversation is saved.
    let directory: URL
    private var store: URL { directory.appendingPathComponent(".rp-session.json") }

    /// "Allow all" lasts for the rest of the conversation, replies included, and ends with clear().
    private var allowAll = false

    /// One claude process. Output is kept as bytes until a whole line has arrived.
    private struct Run {
        let id = UUID()
        let process: Process
        let input: FileHandle
        let label: String
        let model: String
        let started = Date()
        var out = Data()
        var err = Data()
        var openStreams = 2
        var exitStatus: Int32?
        var cost: Double = 0
        var failed = false
    }

    /// The run in progress. Callbacks carry their run's id, so a stopped run's late output and exit are ignored.
    private var current: Run?

    var hasConversation: Bool { sessionID != nil }

    init(directory: URL) {
        self.directory = directory
        // Answering a CLI that has just exited writes to a closed pipe. Ignore SIGPIPE so that write fails
        // quietly instead of the signal killing the app.
        signal(SIGPIPE, SIG_IGN)
        if let data = try? Data(contentsOf: store), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            items = saved.items
            sessionID = saved.sessionID
            costUSD = saved.costUSD
        }
    }

    /// Forgets the conversation, on disk too.
    func clear() {
        items = []
        sessionID = nil
        costUSD = 0
        needsLogin = false
        lastError = nil
        permissionRequests = []
        allowAll = false
        try? FileManager.default.removeItem(at: store)
    }

    /// Start a fresh conversation.
    func start(prompt: String, label: String? = nil, settings: Settings) {
        guard !isRunning else { return }
        clear()
        run(prompt: prompt, label: label, settings: settings, resume: nil)
    }

    /// Continue the conversation if there is one (the skills pause and ask; a saved one picks up where it stopped),
    /// otherwise start one with `fresh`, which is the same message with the context a new conversation needs.
    func send(_ text: String, label: String? = nil, fresh: String? = nil, settings: Settings) {
        guard !isRunning else { return }
        if let sessionID {
            run(prompt: text, label: label, settings: settings, resume: sessionID)
        } else {
            run(prompt: fresh ?? text, label: label ?? text, settings: settings, resume: nil)
        }
    }

    func stop() {
        guard let run = current else { return }
        run.process.terminate()
        current = nil
        isRunning = false
        runningLabel = nil
        permissionRequests = []
        append(Item(kind: .error, text: "Stopped."))
        save()
        onFinish?(Summary(label: run.label, costUSD: run.cost, seconds: Date().timeIntervalSince(run.started),
                          failed: true, stopped: true, model: run.model))
        onStateChange?()
    }

    /// Answers one of the assistant's permission requests. "Allow all" also answers every other open request.
    func answer(_ request: PermissionRequest, _ decision: Decision) {
        guard permissionRequests.contains(where: { $0.id == request.id }) else { return }
        if decision == .allowAll {
            allowAll = true
            permissionRequests.forEach { respond(to: $0, allow: true) }
        } else {
            respond(to: request, allow: decision == .allow)
        }
    }

    private func append(_ item: Item) {
        if StreamParser.looksLikeLoginFailure(item.text) { needsLogin = true }
        items.append(item)
    }

    private func save() {
        let saved = Saved(sessionID: sessionID, items: items, costUSD: costUSD)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: store, options: .atomic)
    }

    nonisolated static func arguments(settings: Settings, directory: URL, resume: String?) -> [String] {
        // The prompt goes in on stdin as a stream-json message, so stdin stays open for permission answers.
        var arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                         "--permission-prompt-tool", "stdio",
                         "--permission-mode", settings.permissionMode,
                         "--model", settings.model,
                         "--add-dir", directory.path]
        for extra in settings.extraDirectories {
            arguments += ["--add-dir", extra.path]
        }
        if settings.maxBudgetUSD > 0 {
            arguments += ["--max-budget-usd", String(format: "%.2f", settings.maxBudgetUSD)]
        }
        // Every run, replies included: the skills are written for a terminal, so say where they are.
        arguments += ["--append-system-prompt", appContext]
        switch settings.commands {
        case .ask: break
        case .always: arguments += ["--allowedTools", "Bash"]
        case .never: arguments += ["--disallowedTools", "Bash"]
        }
        if let resume {
            arguments += ["--resume", resume]
        }
        return arguments
    }

    private func run(prompt: String, label: String?, settings: Settings, resume: String?) {
        guard !isRunning else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        append(Item(kind: .user, text: prompt, label: label))
        isRunning = true
        runningLabel = label ?? "Reply"
        lastError = nil
        needsLogin = false

        // A login shell so the app picks up the same PATH (and therefore the same `claude`) as Terminal. `exec`
        // makes claude replace the shell, so Stop terminates claude itself rather than only its parent shell.
        // RESEARCHER_PAL_CLAUDE points at a specific binary instead.
        let claude = ProcessInfo.processInfo.environment["RESEARCHER_PAL_CLAUDE"] ?? "claude"
        let arguments = Self.arguments(settings: settings, directory: directory, resume: resume)
        let command = "exec " + ([claude] + arguments).map(Shell.quote).joined(separator: " ")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = ["-lc", command]
        task.currentDirectoryURL = directory
        task.environment = Shell.inherited

        let input = Pipe(), out = Pipe(), err = Pipe()
        task.standardInput = input
        task.standardOutput = out
        task.standardError = err

        let run = Run(process: task, input: input.fileHandleForWriting, label: label ?? "Reply", model: settings.model)
        let id = run.id
        // The main queue is FIFO, so chunks are handled in the order they were read. An empty read is end of
        // file: remove the handler there, or Foundation keeps calling it with empty data.
        for (pipe, isError) in [(out, false), (err, true)] {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.received(chunk, isError: isError, run: id) }
                }
            }
        }
        task.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.exited(status: status, run: id) }
            }
        }

        do {
            current = run
            try task.run()
            send(["type": "user", "message": ["role": "user", "content": prompt]])
            onStateChange?()
        } catch {
            current = nil
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            isRunning = false
            runningLabel = nil
            lastError = "Could not start claude: \(error.localizedDescription)"
            append(Item(kind: .error, text: lastError!))
            onFinish?(Summary(label: run.label, costUSD: 0, seconds: 0, failed: true, stopped: false, model: run.model))
            onStateChange?()
        }
    }

    private func received(_ chunk: Data, isError: Bool, run id: UUID) {
        guard var run = current, run.id == id else { return }
        if chunk.isEmpty {
            run.openStreams -= 1
        } else if isError {
            run.err.append(chunk)
        } else {
            run.out.append(chunk)
        }
        // Whole lines only; at end of file, whatever is left is the last line.
        let lines = isError ? StreamParser.takeLines(from: &run.err, all: chunk.isEmpty)
                            : StreamParser.takeLines(from: &run.out, all: chunk.isEmpty)
        current = run
        if isError {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { append(Item(kind: .error, text: text)) }
        } else {
            lines.flatMap(StreamParser.parse(line:)).forEach(handle)
        }
        finishIfDone()
    }

    private func exited(status: Int32, run id: UUID) {
        guard current?.id == id else { return }
        current?.exitStatus = status
        finishIfDone()
    }

    private func handle(_ event: StreamParser.Event) {
        switch event {
        case .session(let id):
            sessionID = id
        case .text(let text):
            append(Item(kind: .assistant, text: text))
        case .tool(let step):
            append(Item(kind: .tool, text: step))
        case .ask(let ask):
            let pending = PermissionRequest(id: ask.requestID, title: ask.title, summary: ask.summary,
                                            detail: ask.detail, tool: ask.tool, input: ask.input)
            if allowAll {
                respond(to: pending, allow: true, wasAsked: false)
            } else {
                permissionRequests.append(pending)
                onStateChange?()
            }
        case .unsupported(let requestID, let subtype):
            // Nothing else the CLI can ask a host for is needed here; say so rather than leave it waiting.
            send(["type": "control_response", "response": [
                "subtype": "error", "request_id": requestID,
                "error": "Researcher Pal doesn't handle \(subtype)."]])
        case .cancel(let requestID):
            // The CLI no longer needs an answer (the turn ended, say).
            permissionRequests.removeAll { $0.id == requestID }
        case .result(let outcome):
            // The turn is over: closing stdin lets the CLI exit. A reply starts a new process with --resume.
            try? current?.input.close()
            if let id = outcome.sessionID { sessionID = id }
            let spent = outcome.costUSD ?? 0
            current?.cost = spent
            current?.failed = outcome.failed
            costUSD += spent
            for reason in outcome.reasons {
                // The failure usually arrived as the assistant's last message already: show it once, as an error.
                if let last = items.last, last.kind == .assistant, last.text == reason {
                    items.removeLast()
                }
                append(Item(kind: .error, text: reason))
            }
            let summary = "\(outcome.turns) turn\(outcome.turns == 1 ? "" : "s") · $\(String(format: "%.2f", spent))"
            append(Item(kind: outcome.failed ? .error : .result, text: (outcome.failed ? "Failed · " : "Done · ") + summary))
        }
    }

    private func respond(to request: PermissionRequest, allow: Bool, wasAsked: Bool = true) {
        permissionRequests.removeAll { $0.id == request.id }
        let answer: [String: Any] = allow
            ? ["behavior": "allow", "updatedInput": request.input]
            : ["behavior": "deny", "message": "The user declined this in Researcher Pal."]
        send(["type": "control_response", "response": ["subtype": "success", "request_id": request.id, "response": answer]])
        if allow {
            append(Item(kind: .tool, text: (wasAsked ? "Allowed: " : "Allowed (allow all): ") + request.summary))
        } else {
            append(Item(kind: .error, text: "Declined: " + request.summary))
        }
        onStateChange?()
    }

    /// Writes one JSON message to the CLI's stdin.
    private func send(_ message: [String: Any]) {
        guard let input = current?.input,
              var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
        data.append(UInt8(ascii: "\n"))
        try? input.write(contentsOf: data)
    }

    /// A run is over once the process has exited and both pipes have been read to the end, so the last lines
    /// of output (usually the result) are always shown before the run is marked finished.
    private func finishIfDone() {
        guard let run = current, run.openStreams == 0, let status = run.exitStatus else { return }
        current = nil
        isRunning = false
        runningLabel = nil
        permissionRequests = []
        var failed = run.failed
        if status != 0 && status != 15 && !needsLogin {
            lastError = "The assistant exited with status \(status)"
            append(Item(kind: .error, text: lastError!))
            failed = true
        }
        save()
        onFinish?(Summary(label: run.label, costUSD: run.cost, seconds: Date().timeIntervalSince(run.started),
                          failed: failed || needsLogin, stopped: false, model: run.model))
        onStateChange?()
    }

    /// What the assistant needs to know to talk well inside the app rather than a terminal.
    nonisolated static let appContext = """
    You are running inside Researcher Pal, a Mac app, not a terminal. Its purpose is to make a researcher's life \
    easier with explanations that are easy to read without losing any depth or nuance. Write every message that way: \
    open with the point in one or two plain sentences, then give the full detail underneath under short bold labels \
    or a list: the exact equation, what each symbol means, the assumption it rests on, the caveat, and where it is in \
    the paper (section, equation, figure). Simplify the wording, never the content: no condition, caveat or number is \
    dropped to make a message shorter; move it below the summary instead. Define each symbol the first time it \
    appears. The chat panel renders Markdown fully (headings, lists, tables, code, and math in $...$ or $$...$$), so \
    use structure that helps scanning, but keep each message focused on one thing and ask one question at a time, \
    waiting for the answer before the next. A paper's material is in the app's tabs: Concept map, Animations, \
    Paper (the PDF), Exercises, Quiz, and Ideas (Sources for a case study). Point to those tabs by name. Don't list file paths, and don't \
    tell the person to open files in a browser or run commands in a terminal; run commands yourself when needed \
    (the app asks them for permission). The one exception: when they need to write code, name the single file to \
    edit (e.g. exercises/02_mla/impl.py); they edit it in the Exercises tab, which has an editor and a Run tests button, and you offer to run its tests too.
    """

}
