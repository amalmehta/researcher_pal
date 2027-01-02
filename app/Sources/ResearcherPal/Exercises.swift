import SwiftUI
import AppKit

/// A plain code editor: monospaced, four spaces for Tab, and none of the text system's "smart" substitutions,
/// which would turn the quotes and dashes in a Python file into characters Python can't read.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.textContainerInset = NSSize(width: 6, height: 8)
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        init(_ parent: CodeEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertTab(_:)) {
                view.insertText("    ", replacementRange: view.selectedRange())
                return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                // Keep the current line's indentation, one level deeper after a colon.
                let text = view.string as NSString
                let cursor = view.selectedRange().location
                let line = text.lineRange(for: NSRange(location: cursor, length: 0))
                let upToCursor = text.substring(with: NSRange(location: line.location, length: cursor - line.location))
                let indent = String(upToCursor.prefix { $0 == " " })
                let deeper = upToCursor.trimmingCharacters(in: .whitespaces).hasSuffix(":") ? "    " : ""
                view.insertText("\n" + indent + deeper, replacementRange: view.selectedRange())
                return true
            }
            return false
        }
    }
}

/// What running an exercise's tests came to.
enum TestOutcome: Equatable {
    case passed, failed
    /// pytest couldn't run the tests at all (no interpreter, a missing library, a syntax error at import).
    case broken(String)

    /// pytest's exit codes: 0 all passed, 1 some failed, 2–5 interrupted, internal error, bad usage, nothing
    /// collected. A stub that still raises NotImplementedError fails its tests, which is exit 1.
    static func from(status: Int32, output: String) -> TestOutcome {
        // `python -m pytest` without pytest exits 1, the same code as a failing test, so look for it first.
        if output.contains("No module named pytest") || output.contains("No module named 'pytest'") {
            return .broken("This Python doesn't have pytest. Choose another one in Settings, or install pytest for it.")
        }
        switch status {
        case 0: return .passed
        case 1: return .failed
        case -2: return .broken("The tests ran for more than 10 minutes and were stopped.")
        case 127: return .broken("That Python wasn't found. Choose another one in Settings.")
        default:
            if let missing = output.range(of: #"No module named '?([\w.]+)'?"#, options: .regularExpression) {
                return .broken("\(output[missing]). This Python is missing a library the exercise needs.")
            }
            return .broken("The tests couldn't run (exit \(status)). The output below says why.")
        }
    }
}

enum ExerciseFiles {
    /// The files the learner writes in, in the order to offer them: impl.py, answer.md, then anything else that
    /// isn't the instructions or the tests.
    static func editable(in folder: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let mine = all.filter { url in
            let name = url.lastPathComponent
            return !url.hasDirectoryPath && !name.hasPrefix(".") && !name.hasPrefix("test_") && name != "README.md"
                && ["py", "md", "txt"].contains(url.pathExtension) && name != "conftest.py"
        }
        let rank = { (url: URL) -> Int in
            switch url.lastPathComponent { case "impl.py": return 0; case "answer.md": return 1; default: return 2 }
        }
        return mine.sorted { (rank($0), $0.lastPathComponent) < (rank($1), $1.lastPathComponent) }
    }

    static func isCoded(_ folder: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { $0.hasPrefix("test_") && $0.hasSuffix(".py") }
    }

    /// The interpreter the paper's own notes say to use ("Run them with `python3.9 -m pytest …`"), if they do.
    static func interpreter(namedIn text: String) -> String? {
        guard let range = text.range(of: #"\b(python[\d.]*) -m pytest"#, options: .regularExpression) else { return nil }
        return String(text[range]).components(separatedBy: " ").first
    }
}

/// The Exercises tab: the list with how far you've got, the instructions, and a place to do the work — write the
/// code or the answer, run the tests, and ask for a hint — without leaving the app.
struct ExerciseWorkspace: View {
    let paper: Paper
    @ObservedObject var runner: ClaudeRunner
    let settings: ClaudeRunner.Settings
    @Binding var selection: URL?
    /// Opens the conversation panel (a hint or a check is answered there).
    let showChat: () -> Void
    var onSelectText: ((String) -> Void)?

    @EnvironmentObject private var library: Library
    @AppStorage("python") private var python = "python3"
    @State private var file: URL?
    @State private var text = ""
    @State private var savedText = ""
    @State private var output = ""
    @State private var outcome: TestOutcome?
    @State private var testing: Process?
    @State private var showInstructions = true
    @State private var redoing = false

    private var current: URL { selection.flatMap { paper.exercises.contains($0) ? $0 : nil } ?? paper.nextExercise ?? paper.exercises[0] }
    private var name: String { current.lastPathComponent }
    private var progress: ExerciseProgress? { paper.progress[name] }

    var body: some View {
        // Fixed columns, not split views: nested inside the paper's own split they left the instructions blank.
        GeometryReader { area in
          HStack(spacing: 0) {
            List(paper.exercises, id: \.self, selection: Binding(get: { current }, set: { choose($0) })) { item in
                HStack(alignment: .top, spacing: 7) {
                    statusIcon(paper.progress[item.lastPathComponent]?.status).frame(width: 15).padding(.top, 2)
                    Text(PaperView.title(ofExercise: item.appendingPathComponent("README.md"))).lineLimit(3)
                        .foregroundStyle(paper.stretch.contains(item.lastPathComponent) ? .secondary : .primary)
                }
                .padding(.vertical, 3)
                .tag(item as URL?)
            }
            .frame(width: 220)
            Divider()
            let rest = max(area.size.width - 222, 200)
            if showInstructions {
                WebPane(fileURL: current.appendingPathComponent("README.md"), readAccess: paper.directory,
                        revision: library.revision, onSelect: onSelectText)
                    .id(current)
                    .frame(width: (rest * 0.45).rounded())
                Divider()
            }
            work.frame(maxWidth: .infinity)
          }
        }
        .onAppear { load() }
        .onChange(of: current) { _, _ in load() }
        .onDisappear { save() }
    }

    @ViewBuilder private func statusIcon(_ status: ExerciseProgress.Status?) -> some View {
        switch status {
        case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "circle.lefthalf.filled").foregroundStyle(.orange)
        case .started: Image(systemName: "circle.dotted").foregroundStyle(.orange)
        case nil: Image(systemName: "circle").foregroundStyle(.tertiary)
        }
    }

    private var work: some View {
        let files = ExerciseFiles.editable(in: current)
        let coded = ExerciseFiles.isCoded(current)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { showInstructions.toggle() } label: { Image(systemName: "sidebar.left") }
                    .help(showInstructions ? "Hide the instructions" : "Show the instructions")
                if files.count > 1 {
                    Picker("", selection: Binding(get: { file ?? files[0] }, set: { open($0) })) {
                        ForEach(files, id: \.self) { Text($0.lastPathComponent).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                } else {
                    Text(file?.lastPathComponent ?? "").font(.callout.monospaced()).foregroundStyle(.secondary)
                }
                if text != savedText { Text("edited").font(.caption).foregroundStyle(.orange) }
                Spacer()
                Button("Hint") { hint() }
                    .disabled(runner.isRunning)
                    .help("Ask the tutor for the next hint, one step at a time. It reads your work first and never gives the answer unless you ask.")
                if coded {
                    if testing != nil {
                        ProgressView().controlSize(.small)
                        Button("Stop") { testing?.terminate() }
                    } else {
                        Button { runTests() } label: { Label("Run tests", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut("r", modifiers: [.command, .shift])
                            .help("Save and run this exercise's tests (⇧⌘R)")
                    }
                } else {
                    Button { check() } label: { Label("Check my answer", systemImage: "checkmark.bubble") }
                        .buttonStyle(.borderedProminent)
                        .disabled(runner.isRunning || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("The tutor reads your answer against the paper and says what holds and what's missing")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            Divider()
            if redoing {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.counterclockwise").foregroundStyle(Color.accentColor)
                    Text("Redoing from memory, from the starting files. Your earlier work is kept.")
                        .font(.callout).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Put my earlier work back") { giveUpRedo() }
                        .help("Ends the redo and restores what you had. It comes up again in a week.")
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.10))
                Divider()
            } else if progress?.status == .passed, ExerciseRedo.hasStarter(current) {
                HStack(spacing: 8) {
                    Text("Passed. Doing it again from the starting files, weeks later, is the real test.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Redo from memory") { beginRedo() }.controlSize(.small)
                        .help("Sets your work aside (it is kept) and puts the starting files back")
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                Divider()
            }
            if file == nil {
                ContentUnavailableView("Nothing to edit here", systemImage: "doc", description: Text("This exercise has no file to write in."))
            } else {
                CodeEditor(text: $text).frame(minHeight: 160, maxHeight: .infinity)
                if coded {
                    Divider()
                    results.frame(height: 190)
                }
            }
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                switch outcome {
                case .passed:
                    Label("Passed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed:
                    Label("Not passing yet", systemImage: "xmark.circle.fill").foregroundStyle(.orange)
                case .broken(let why):
                    Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                case nil:
                    Text(testing != nil ? "Running…" : (progress.map { "Last time: \($0.status.rawValue) · \($0.runs) run\($0.runs == 1 ? "" : "s")" } ?? "Not run yet"))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let progress, progress.hints > 0 {
                    Text("\(progress.hints) hint\(progress.hints == 1 ? "" : "s")").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            ScrollView {
                Text(output.isEmpty ? "Test output appears here." : output)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(output.isEmpty ? .tertiary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
        }
    }

    // MARK: - files

    private func choose(_ exercise: URL?) {
        save()
        selection = exercise
    }

    private func load() {
        outcome = nil
        output = ""
        // A clean copy of an exercise nobody has touched, so it can be redone from the start weeks later.
        ExerciseRedo.keepStarter(of: current, untouched: paper.progress[name] == nil)
        redoing = ExerciseRedo.isActive(current)
        let files = ExerciseFiles.editable(in: current)
        if let first = files.first {
            open(first)
        } else if !ExerciseFiles.isCoded(current) {
            // A worked problem whose answer file hasn't been started.
            open(current.appendingPathComponent("answer.md"))
        } else {
            file = nil
            text = ""
            savedText = ""
        }
    }

    private func open(_ url: URL) {
        if file != nil, file != url { save() }
        file = url
        text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        savedText = text
    }

    private func save() {
        guard let file, text != savedText else { return }
        guard (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil else { return }
        savedText = text
        if paper.progress[name] == nil {
            ProgressFile.update(in: paper.directory, exercise: name) { $0.status = .started }
        }
    }

    private func beginRedo() {
        save()
        guard ExerciseRedo.begin(current) else { return }
        load()
    }

    private func giveUpRedo() {
        ExerciseRedo.recordGivingUp(paper: paper, exercise: current)
        // What is in the editor is the redo; what was restored is on disk. Don't write the editor over it.
        savedText = text
        load()
        library.refresh()
    }

    // MARK: - tests

    private func runTests() {
        save()
        outcome = nil
        output = ""
        let graph = paper.conceptGraph.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let readme = (try? String(contentsOf: current.appendingPathComponent("README.md"), encoding: .utf8)) ?? ""
        // The paper's own notes name the interpreter its exercises were checked with; Settings is the fallback.
        let interpreter = ExerciseFiles.interpreter(namedIn: readme) ?? ExerciseFiles.interpreter(namedIn: graph) ?? python
        let command = "exec \(Shell.quote(interpreter)) -m pytest \(Shell.quote("exercises/" + name))"
        let exercise = name, directory = paper.directory, folder = current, studied = paper
        testing = Shell.run(command, in: directory, timeout: 600) { status, text in
            testing = nil
            let result = TestOutcome.from(status: status, output: text)
            output = text.trimmingCharacters(in: .whitespacesAndNewlines)
            outcome = result
            switch result {
            case .passed:
                ProgressFile.update(in: directory, exercise: exercise) { $0.status = .passed; $0.runs += 1 }
                ExerciseRedo.recordPass(paper: studied, exercise: folder)
                redoing = ExerciseRedo.isActive(current)
                library.setTopics(ConceptEntry.concepts(forExercise: exercise, in: graph), status: "learned",
                                  evidence: "exercise \(exercise.prefix(2)) passed in the app", paper: directory)
            case .failed:
                ProgressFile.update(in: directory, exercise: exercise) {
                    // Once passed, a later failing run (the learner is experimenting) doesn't take it away.
                    if $0.status != .passed { $0.status = .failed }
                    $0.runs += 1
                }
            case .broken:
                break
            }
            library.refresh()
        }
    }

    // MARK: - the tutor

    private var context: String {
        "I'm working on exercise \(name) of the paper in \(paper.directory.path), in the app's Exercises tab. My work is in exercises/\(name)/\(file?.lastPathComponent ?? "impl.py")."
    }

    private func hint() {
        save()
        let given = progress?.hints ?? 0
        ProgressFile.update(in: paper.directory, exercise: name) {
            $0.hints += 1
            if $0.status != .passed && $0.status != .failed { $0.status = .started }
        }
        let tests = output.isEmpty ? "I haven't run the tests yet." : "The latest test output:\n\n```\n\(output.suffix(3000))\n```"
        let ask = """
        \(context) Give me the next hint, following the researcher-pal skill's hint ladder (step 7): I've had \
        \(given) hint\(given == 1 ? "" : "s") on this exercise so far, so give rung \(min(given + 1, 3)) and only that \
        rung. Read my file first. Don't edit my files and don't show the solution. \(tests)
        """
        runner.send(ask, label: "Hint for \(title)", fresh: ask, settings: settings)
        showChat()
    }

    private func check() {
        save()
        ProgressFile.update(in: paper.directory, exercise: name) { if $0.status != .passed { $0.status = .started } }
        let ask = """
        \(context) It's a worked problem. Check my answer against the exercise's README and the paper, the way the \
        researcher-pal skill's tutor loop does (step 7): say what holds, what's missing or wrong, and point me to the \
        step to fix without writing it for me. If it's complete and correct, say so, ask me one "why" question, and \
        record it: set this exercise to "passed" in progress.json and mark its topic learned in the knowledge graph.
        """
        runner.send(ask, label: "Check my answer to \(title)", fresh: ask, settings: settings)
        showChat()
    }

    private var title: String { PaperView.title(ofExercise: current.appendingPathComponent("README.md")) }
}
