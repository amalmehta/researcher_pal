import SwiftUI

/// Two papers side by side: the topics they share and the ones only one has (worked out by the skill's
/// compare_papers.py from the two concept maps), then what each claims and where they differ, written on request.
/// Kept in ~/researcher-pal/comparisons/<a>__<b>/comparison.md.
struct Comparison: Identifiable, Hashable {
    var directory: URL
    var title: String
    var first: URL
    var second: URL

    var id: String { "compare/" + directory.lastPathComponent }
    var page: URL { directory.appendingPathComponent("comparison.md") }
    /// The sections a tutor run fills in are still the script's placeholders.
    var isWritten: Bool {
        guard let text = try? String(contentsOf: page, encoding: .utf8) else { return false }
        return !text.contains(Self.placeholder)
    }

    static let placeholder = "_To be written from the papers._"

    private struct Meta: Codable { var title: String; var first: String; var second: String }

    /// The folder for a pair, the same whichever paper was picked first.
    static func folderName(_ a: String, _ b: String) -> String {
        [a, b].sorted().map { String($0.prefix(50)) }.joined(separator: "__")
    }

    static func all() -> [Comparison] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: AppPaths.comparisons, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap(load).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    static func load(_ directory: URL) -> Comparison? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("comparison.json")),
              let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return nil }
        return Comparison(directory: directory, title: meta.title, first: URL(fileURLWithPath: meta.first),
                          second: URL(fileURLWithPath: meta.second))
    }

    /// Makes the comparison's page from the two concept maps (no assistant run), or returns the one that exists.
    static func create(_ a: Paper, _ b: Paper, done: @escaping (Result<Comparison, Error>) -> Void) {
        let directory = AppPaths.comparisons.appendingPathComponent(folderName(a.slug, b.slug), isDirectory: true)
        if let existing = load(directory) { return done(.success(existing)) }
        let script = AppPaths.script("compare_papers.py")
        guard FileManager.default.fileExists(atPath: script.path) else {
            return done(.failure(Failure.message("The comparison script isn't installed (\(script.path)). Update the skills.")))
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return done(.failure(error))
        }
        let comparison = Comparison(directory: directory, title: "\(a.title) vs \(b.title)", first: a.directory, second: b.directory)
        let command = "exec python3 " + [script.path, a.directory.path, b.directory.path, "--out", comparison.page.path]
            .map(Shell.quote).joined(separator: " ")
        Shell.run(command, timeout: 60) { status, output in
            guard status == 0, FileManager.default.fileExists(atPath: comparison.page.path) else {
                try? FileManager.default.removeItem(at: directory)
                return done(.failure(Failure.message(output.trimmingCharacters(in: .whitespacesAndNewlines))))
            }
            let meta = Meta(title: comparison.title, first: a.directory.path, second: b.directory.path)
            try? JSONEncoder().encode(meta).write(to: directory.appendingPathComponent("comparison.json"), options: .atomic)
            done(.success(comparison))
        }
    }

    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
    }

    /// The request that fills in the three written sections.
    var writePrompt: String {
        """
        Compare two papers I've studied with the researcher-pal skill. Their folders are \(first.path) and \
        \(second.path): each has concept_graph.md (the concept map, with citations) and the paper itself (paper.txt, \
        paper.pdf). The file \(page.path) already lists the topics they share and the ones only one has; keep that \
        part as it is. Replace the placeholder line under each of "What each claims", "Where they agree" and \
        "Where they disagree" with the real thing, written from the two papers. Every statement cites where in \
        each paper it comes from (section, equation, table, figure or page). Where the two don't address the same \
        question, say so instead of finding a disagreement that isn't there, and label anything from outside the \
        two papers **not in paper**. Don't change anything in the two paper folders. When it's written, tell me \
        in three lines what the comparison shows.
        """
    }
}

struct CompareView: View {
    let comparison: Comparison
    @ObservedObject var runner: ClaudeRunner
    @EnvironmentObject private var library: Library
    @AppStorage("model") private var model = ClaudeRunner.defaultModel
    @AppStorage("permissionMode") private var permissionMode = "acceptEdits"
    @AppStorage("commands") private var commands = ClaudeRunner.CommandPolicy.ask.rawValue
    @AppStorage("maxBudgetUSD") private var maxBudget = 10.0
    @State private var replyText = ""
    @State private var showChat = false

    private var settings: ClaudeRunner.Settings {
        .init(model: model, permissionMode: permissionMode, commands: ClaudeRunner.CommandPolicy(rawValue: commands) ?? .ask,
              maxBudgetUSD: maxBudget, extraDirectories: [comparison.first, comparison.second])
    }

    var body: some View {
        _ = library.revision
        let written = comparison.isWritten
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("COMPARISON").font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                    Text(comparison.title).font(.system(size: 20, weight: .semibold, design: .serif)).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(written ? "Shared topics, and what each paper claims."
                         : "The shared topics come from the two concept maps. What each claims and where they differ is written on request.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if runner.isRunning {
                    ProgressView().controlSize(.small)
                    Button("Stop", role: .destructive) { runner.stop() }
                } else if !written {
                    Button { write() } label: { Label("Write the comparison", systemImage: "text.badge.plus") }
                        .buttonStyle(.borderedProminent)
                        .help("A tutor run reads both papers and fills in the three written sections, with citations")
                }
                Button { showChat.toggle() } label: { Image(systemName: "bubble.left.and.text.bubble.right") }
                    .help(showChat ? "Hide the conversation" : "Show the conversation")
            }
            .controlSize(.large)
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14)
            Divider()
            HStack(spacing: 0) {
                WebPane(fileURL: comparison.page, readAccess: AppPaths.home, revision: library.revision)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showChat {
                    Divider()
                    RunPane(runner: runner, emptyHint: "Ask anything about how these two papers relate.",
                            replyText: $replyText, settings: settings, fresh: { ask($0) })
                        .frame(width: 380)
                }
            }
        }
        .onAppear { showChat = runner.isRunning || !runner.permissionRequests.isEmpty }
        .onChange(of: runner.isRunning) { _, running in if running { showChat = true } }
    }

    private func write() {
        showChat = true
        runner.start(prompt: comparison.writePrompt, label: "Write the comparison", settings: settings)
    }

    private func ask(_ message: String) -> String {
        """
        I'm comparing the papers in \(comparison.first.path) and \(comparison.second.path); the comparison so far is \
        \(comparison.page.path). Answer from the two papers and cite where in each. Don't edit any file unless I ask.

        \(message)
        """
    }
}
