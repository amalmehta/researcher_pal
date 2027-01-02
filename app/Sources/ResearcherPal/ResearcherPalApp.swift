import SwiftUI
import UniformTypeIdentifiers

@main
struct ResearcherPalApp: App {
    @StateObject private var library = Library()
    @StateObject private var center = RunCenter()
    @StateObject private var setup = SetupCheck()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(center)
                .environmentObject(setup)
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Add Paper…") { NotificationCenter.default.post(name: .addPaper, object: nil) }
                    .keyboardShortcut("o")
                Button("Write a Paper…") { NotificationCenter.default.post(name: .newWriting, object: nil) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Refresh Library") { library.refresh() }
                    .keyboardShortcut("r")
                Divider()
                Button("Check Setup…") { NotificationCenter.default.post(name: .checkSetup, object: nil) }
            }
        }
        Settings { SettingsView().environmentObject(center) }
    }
}

extension Notification.Name {
    static let addPaper = Notification.Name("addPaper")
    static let newWriting = Notification.Name("newWriting")
    static let checkSetup = Notification.Name("checkSetup")
}

// MARK: - main window

struct ContentView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var center: RunCenter
    @EnvironmentObject private var setup: SetupCheck
    @AppStorage("python") private var python = "python3"
    @AppStorage("reviewIncludesSeen") private var reviewIncludesSeen = false
    @State private var selection: String?
    @State private var referenceField = ""
    @State private var dropTargeted = false
    @State private var error: String?
    @State private var showSetup = false
    @State private var showNewWriting = false
    @State private var search = ""
    /// Where to land in a paper opened from Today or a search result, and a count that makes it land again.
    @State private var destination: (paper: String, place: PaperDestination)?
    @State private var visit = 0
    @State private var comparisons = Comparison.all()
    @AppStorage("model") private var model = ClaudeRunner.defaultModel
    @AppStorage("permissionMode") private var permissionMode = "acceptEdits"
    @AppStorage("commands") private var commands = ClaudeRunner.CommandPolicy.ask.rawValue
    @AppStorage("maxBudgetUSD") private var maxBudget = 10.0

    private var selectedComparison: Comparison? { comparisons.first { $0.id == selection } }
    private var selected: Paper? { library.papers.first { $0.id == selection } }
    private var selectedProject: WritingProject? { library.projects.first { $0.id == selection } }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                if setup.blocked { setupBanner }
                detail
            }
        }
        .navigationTitle("Researcher Pal")
        .searchable(text: $search, placement: .sidebar, prompt: "Search your library")
        .onChange(of: selection) { _, new in
            // Picking something in the sidebar ends a search and forgets where the last jump landed.
            if let new, destination?.paper != new { destination = nil }
        }
        .onChange(of: library.revision) { _, _ in
            let found = Comparison.all()
            if found != comparisons { comparisons = found }
        }
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: .addPaper)) { _ in openPanel() }
        .onReceive(NotificationCenter.default.publisher(for: .newWriting)) { _ in showNewWriting = true }
        .onReceive(NotificationCenter.default.publisher(for: .checkSetup)) { _ in showSetup = true }
        .sheet(isPresented: $showSetup) { SetupView(check: setup) }
        .sheet(isPresented: $showNewWriting) {
            NewWritingProjectSheet { project in
                library.refresh()
                selection = project.id
            }
        }
        .alert("That didn't work", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
        .onAppear {
            // A finished analysis is recorded in the knowledge graph at once, so the graph exists without tutoring.
            center.onJobFinished = { directory in
                library.refresh()
                library.seedKnowledgeGraph(for: directory)
            }
            setup.run(python: python)
            if selection == nil, !library.papers.isEmpty { selection = TodayView.selectionID }
        }
    }

    @ViewBuilder private var detail: some View {
        if !search.trimmingCharacters(in: .whitespaces).isEmpty {
            SearchResultsView(query: search.trimmingCharacters(in: .whitespaces), open: open)
        } else if selection == TodayView.selectionID {
            TodayView(openReview: { selection = ReviewView.selectionID }, open: open)
        } else if let selectedComparison {
            CompareView(comparison: selectedComparison, runner: center.runner(for: selectedComparison.directory))
                .id(selectedComparison.id)
        } else if selection == CareerView.selectionID {
            CareerView(runner: center.runner(for: CareerView.folder))
        } else if selection == KnowledgeGraphView.selectionID {
            KnowledgeGraphView(open: open)
        } else if selection == ReviewView.selectionID {
            ReviewView(open: open, mark: mark)
        } else if let selectedProject {
            WritingView(project: selectedProject, runner: center.runner(for: selectedProject.directory))
                .id(selectedProject.id)
        } else if let selected {
            PaperView(paper: selected, runner: center.runner(for: selected.directory),
                      start: destination?.paper == selected.id ? destination?.place : nil,
                      compare: { other in compare(selected, with: other) })
                .id(selected.id + "#\(visit)")
        } else {
            EmptyLibraryView(dropTargeted: dropTargeted)
        }
    }

    /// Opens the paper or case study in `folder` (from the knowledge graph or a review card).
    private func open(_ folder: URL) {
        let path = folder.standardizedFileURL.path
        if let paper = library.papers.first(where: { $0.directory.standardizedFileURL.path == path }) {
            selection = paper.id
        }
    }

    /// Opens a paper at a tab (and exercise), from Today or a search result.
    private func open(_ paper: Paper, at place: PaperDestination?) {
        search = ""
        destination = place.map { (paper.id, $0) }
        visit += 1
        selection = paper.id
    }

    /// Has a paper's tutor mark an answer typed on a review card, and shows that paper's conversation.
    private func mark(_ folder: URL, _ prompt: String) {
        let path = folder.standardizedFileURL.path
        guard let paper = library.papers.first(where: { $0.directory.standardizedFileURL.path == path }) else { return }
        let runner = center.runner(for: paper.directory)
        guard !runner.isRunning else { return }
        let settings = ClaudeRunner.Settings(model: model, permissionMode: permissionMode,
                                             commands: ClaudeRunner.CommandPolicy(rawValue: commands) ?? .ask,
                                             maxBudgetUSD: maxBudget, extraDirectories: [AppPaths.home])
        runner.send(prompt, label: "Mark my answer", fresh: prompt, settings: settings)
        open(paper, at: nil)
    }

    private func compare(_ a: Paper, with b: Paper) {
        Comparison.create(a, b) { result in
            switch result {
            case .success(let comparison):
                comparisons = Comparison.all()
                selection = comparison.id
            case .failure(let problem):
                error = problem.localizedDescription
            }
        }
    }

    private var setupBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(setup.summary ?? "Setup needs attention.").font(.callout).lineLimit(2)
            Spacer()
            Button("Show") { showSetup = true }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.orange.opacity(0.14))
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                Section {
                    Label("Today", systemImage: "sun.max").tag(TodayView.selectionID)
                    reviewRow.tag(ReviewView.selectionID)
                    Label("Knowledge graph", systemImage: "point.3.connected.trianglepath.dotted").tag(KnowledgeGraphView.selectionID)
                    Label("Career fit", systemImage: "sparkles").tag(CareerView.selectionID)
                }
                Section("Papers") {
                    ForEach(library.papers.filter { $0.kind == .paper }, content: row)
                }
                if library.papers.contains(where: { $0.kind == .caseStudy }) {
                    Section("Case studies") {
                        ForEach(library.papers.filter { $0.kind == .caseStudy }, content: row)
                    }
                }
                if !comparisons.isEmpty {
                    Section("Comparisons") {
                        ForEach(comparisons) { comparison in
                            Label(comparison.title, systemImage: "rectangle.split.2x1").lineLimit(2)
                                .tag(comparison.id)
                                .contextMenu {
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([comparison.directory]) }
                                    Button("Move to Trash", role: .destructive) {
                                        try? FileManager.default.trashItem(at: comparison.directory, resultingItemURL: nil)
                                        comparisons = Comparison.all()
                                    }
                                }
                        }
                    }
                }
                Section("Writing") {
                    ForEach(library.projects) { project in
                        HStack(spacing: 9) {
                            Image(systemName: "pencil.and.outline").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 16)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(project.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                                activity(project.directory) ?? Text(project.venue)
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .tag(project.id)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([project.directory]) }
                        }
                    }
                    Button { showNewWriting = true } label: { Label("Write a paper…", systemImage: "plus") }
                        .buttonStyle(.link).font(.callout)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Add a paper").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    TextField("arXiv ID, DOI, link or title", text: $referenceField)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addReference)
                    Button(action: addReference) {
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 18))
                    }
                    .buttonStyle(.borderless)
                    .disabled(referenceField.isEmpty)
                    .help("Download an open-access copy")
                }
                HStack(spacing: 4) {
                    Button("Choose a PDF…", action: openPanel).buttonStyle(.link)
                    Text("or drop one anywhere").foregroundStyle(.tertiary)
                }
                .font(.caption)
                if let spent = center.spendingSummary {
                    Text(spent).font(.caption2).foregroundStyle(.tertiary)
                        .help("What every run in the app has cost this month, as Claude Code reported it. Settings shows earlier months.")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .navigationSplitViewColumnWidth(min: 240, ideal: 280)
    }

    private var reviewRow: some View {
        _ = library.revision
        let due = ReviewView.dueCount(includeSeen: reviewIncludesSeen)
        return HStack {
            Label("Review", systemImage: "arrow.triangle.2.circlepath")
            Spacer()
            if due > 0 {
                Text("\(due)").font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.18), in: Capsule())
            }
        }
    }

    /// "Analyzing…", "Needs your OK" or "Queued" for a folder with something going on; nil when it's idle.
    private func activity(_ directory: URL) -> Text? {
        if center.isWaiting(directory) { return Text("Needs your OK").foregroundColor(.orange) }
        if center.isRunning(directory) { return Text("Working…").foregroundColor(.accentColor) }
        if let place = center.position(inQueue: directory) { return Text("Queued (\(place))") }
        return nil
    }

    private func row(_ paper: Paper) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: paper.kind == .caseStudy ? "exclamationmark.shield" : (paper.isLearned ? "doc.text.fill" : "doc.text"))
                .font(.system(size: 13))
                .foregroundStyle(paper.isLearned ? Color.accentColor : Color.secondary)
                .frame(width: 16)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(paper.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let activity = activity(paper.directory) {
                    activity.font(.caption)
                } else if paper.downloading {
                    Text("Downloading…").font(.caption).foregroundStyle(.secondary)
                } else if !paper.isLearned {
                    Text(paper.kind == .caseStudy ? "Not built yet" : "Not analyzed yet").font(.caption).foregroundStyle(.secondary)
                } else if !paper.exercises.isEmpty {
                    // How far through the exercises, at a glance.
                    HStack(spacing: 7) {
                        ProgressView(value: Double(paper.passedExercises), total: Double(paper.required.count))
                            .progressViewStyle(.linear).frame(width: 54)
                            .tint(paper.passedExercises == paper.required.count ? .green : .accentColor)
                        Text("\(paper.passedExercises) of \(paper.required.count) exercises")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .help(paper.title)
        .tag(paper.id)
        .contextMenu {
            let others = library.papers.filter { $0.isLearned && $0.id != paper.id }
            if paper.isLearned, !others.isEmpty {
                Menu("Compare with") {
                    ForEach(others) { other in Button(other.title) { compare(paper, with: other) } }
                }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([paper.directory]) }
            Button("Move to Trash", role: .destructive) { try? library.delete(paper) }
        }
    }

    private func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { add { try library.addPDF(at: url) } }
    }

    private func addReference() {
        let text = referenceField.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        referenceField = ""
        addReference(text)
    }

    /// Selects the new paper at once (shown as downloading), then follows it if the folder is renamed after its
    /// title, or explains why there was nothing to download.
    private func addReference(_ text: String) {
        add {
            try library.addReference(text) { result in
                switch result {
                case .added(let paper): selection = paper.id
                case .failed(let why): error = why
                }
            }
        }
    }

    private func add(_ work: () throws -> Paper) {
        do {
            selection = try work().id
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        // A writing project takes dropped files itself, as inputs.
        guard selectedProject == nil else { return false }
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.pathExtension.lowercased() == "pdf" else { return }
                    Task { @MainActor in add { try library.addPDF(at: url) } }
                }
            } else {
                _ = provider.loadObject(ofClass: NSString.self) { text, _ in
                    // A dropped link or DOI (dropped plain text is too easy to drop by accident to treat as a title).
                    guard let text = (text as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          text.hasPrefix("http") || text.range(of: #"^(doi:\s*)?10\.\d{4,9}/\S+$"#, options: .regularExpression) != nil
                            || Library.arxivID(from: text) != nil else { return }
                    Task { @MainActor in addReference(text) }
                }
            }
        }
        return true
    }
}

struct EmptyLibraryView: View {
    let dropTargeted: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: dropTargeted ? "doc.fill.badge.plus" : "doc.text.magnifyingglass")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Drop a paper in").font(.title2)
            Text("A PDF, or an arXiv ID, DOI, link or title. Researcher Pal builds a concept map, animations and\nexercises, then tutors you through them.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(dropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
    }
}

/// An icon and a short value, close together (sidebar counts).
struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon; configuration.title }
    }
}

// MARK: - one paper

struct PaperView: View {
    let paper: Paper
    @ObservedObject var runner: ClaudeRunner
    /// Starts a comparison with another paper.
    var compare: ((Paper) -> Void)?
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var center: RunCenter
    @AppStorage("model") private var model = ClaudeRunner.defaultModel
    @AppStorage("permissionMode") private var permissionMode = "acceptEdits"
    @AppStorage("commands") private var commands = ClaudeRunner.CommandPolicy.ask.rawValue
    @State private var needsCommands = false
    @AppStorage("maxBudgetUSD") private var maxBudget = 10.0
    @State private var tab: Tab
    @State private var animation: URL?
    @State private var exercise: URL?
    /// Parts a paper analyzed by an older version lacks, and topics it builds on that aren't learned yet.
    @State private var missingParts: [String] = []
    @State private var prerequisites: [Prerequisite] = []
    @State private var explaining = false

    init(paper: Paper, runner: ClaudeRunner, start: PaperDestination? = nil, compare: ((Paper) -> Void)? = nil) {
        self.paper = paper
        self.runner = runner
        self.compare = compare
        _tab = State(initialValue: start?.tab ?? .overview)
        _exercise = State(initialValue: start?.exercise)
    }
    @State private var replyText = ""
    @State private var exporting = false
    @State private var exportError: String?
    @State private var showChat = false
    @State private var paperBeside = false
    @State private var jump: PDFJump?
    @State private var jumpProblem: String?
    @State private var selectedText = ""
    @State private var question = ""
    @State private var pages = 0

    enum Tab: String, CaseIterable {
        case overview = "Overview", map = "Concept map", paper = "Paper", animations = "Animations",
             exercises = "Exercises", quiz = "Quiz", ideas = "Ideas", sources = "Sources"
    }

    /// A case study shows its sources where a paper shows the PDF and its improvement ideas.
    private var tabs: [Tab] {
        paper.kind == .caseStudy ? [.overview, .map, .animations, .exercises, .quiz, .sources]
            : [.overview, .map] + (paper.hasPDF ? [.paper] : []) + [.animations, .exercises, .quiz, .ideas]
    }

    private var settings: ClaudeRunner.Settings {
        // The knowledge graph lives next to the papers folder and is shared by every paper.
        .init(model: model, permissionMode: permissionMode, commands: ClaudeRunner.CommandPolicy(rawValue: commands) ?? .ask,
              maxBudgetUSD: maxBudget, extraDirectories: [AppPaths.home])
    }

    private var queued: Bool { center.isQueued(paper.directory) }
    /// The saved conversation is a tutoring one, so the button continues it instead of starting over.
    private var tutoring: Bool { runner.items.first?.label == Self.tutorLabel && runner.hasConversation }
    private static let tutorLabel = "Learn with a tutor"
    private static let analyzeLabel = "Analyze this paper"
    private static let updateLabel = "Bring up to date"

    var body: some View {
        VStack(spacing: 0) {
            header
            if let label = runner.interruptedLabel, !runner.isRunning { interrupted(label) }
            Divider()
            HSplitView {
                VStack(spacing: 0) {
                    content
                    if selectedText.count >= 3 { askBar }
                }
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                if showChat {
                    RunPane(runner: runner,
                            emptyHint: "Ask anything about this paper, or press “Learn with a tutor”. The conversation is kept between launches.",
                            replyText: $replyText, settings: settings, fresh: { askPrompt($0) })
                        .frame(minWidth: 300, idealWidth: 380, maxWidth: 480)
                }
            }
        }
        .alert("This needs to run commands", isPresented: $needsCommands) {
            Button("OK", role: .cancel) {}
        } message: { Text(Self.needsCommandsMessage) }
        .alert("Couldn't make the breakdown", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "") }
        .onAppear {
            showChat = runner.isRunning || !runner.permissionRequests.isEmpty
            pages = PaperPDFView.pageCount(of: paper.pdf)
            lookUp()
        }
        .onChange(of: runner.isRunning) { _, running in
            if running { showChat = true } else { lookUp() }
        }
        .sheet(isPresented: $explaining) {
            ExplainBackSheet(paper: paper) { id, name, text in
                let ask = ExplainBackSheet.prompt(directory: paper.directory, id: id, name: name, explanation: text)
                runner.send(ask, label: "Mark my explanation of \(name)", fresh: ask, settings: settings)
                showChat = true
            }
        }
        .onChange(of: tab) { _, _ in selectedText = ""; jumpProblem = nil }
    }

    /// What the paper lacks and what it needs first: two quick local checks, no assistant run.
    private func lookUp() {
        guard paper.isLearned else { return }
        PaperUpkeep.fetchMissingParts(for: paper) { missingParts = $0 }
        PaperUpkeep.fetchPrerequisites(for: paper) { prerequisites = $0 }
    }

    /// The app quit in the middle of a run: offer to pick it up in the same conversation.
    private func interrupted(_ label: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
            Text(runner.canResume
                 ? "“\(label)” was cut short when the app quit. What it had written is kept."
                 : "“\(label)” was cut short before it got going, so there is nothing to resume. Start it again.")
                .font(.callout).lineLimit(2)
            Spacer()
            if runner.canResume {
                Button("Resume") { runner.resumeInterrupted(settings: settings); showChat = true }
                    .buttonStyle(.borderedProminent)
                    .help("Continues in the same conversation, from what is already written")
            }
            Button("Dismiss") { runner.dismissInterruption() }
        }
        .padding(.horizontal, 22).padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(paper.kind == .caseStudy ? "CASE STUDY" : "PAPER")
                        .font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                    Text(paper.title)
                        .font(.system(size: 22, weight: .semibold, design: .serif))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text(details).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                actions
            }
            HStack {
                Picker("", selection: $tab) {
                    ForEach(tabs, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if tab == .map, paper.hasPDF {
                    Toggle(isOn: $paperBeside) { Label("Paper alongside", systemImage: "rectangle.split.2x1") }
                        .toggleStyle(.button)
                        .help("Show the PDF next to the map. Click a concept's Source line to jump there.")
                }
                Button { showChat.toggle() } label: { Image(systemName: "bubble.left.and.text.bubble.right") }
                    .help(showChat ? "Hide the conversation" : "Show the conversation")
            }
        }
        .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14)
    }

    /// "arXiv 2511.14759 · 4 animations · 3 of 9 exercises passed", or what's still to do.
    private var details: String {
        var parts: [String] = []
        if let origin = paper.origin { parts.append(origin) }
        if paper.downloading { parts.append("downloading…") }
        else if !paper.isLearned { parts.append(paper.kind == .caseStudy ? "not built yet" : "not analyzed yet") }
        else {
            if !paper.animations.isEmpty { parts.append("\(paper.animations.count) animation\(paper.animations.count == 1 ? "" : "s")") }
            if !paper.exercises.isEmpty { parts.append("\(paper.passedExercises) of \(paper.required.count) exercises passed") }
        }
        return parts.joined(separator: " · ")
    }

    /// One prominent next step, the PDF, and everything else under More.
    @ViewBuilder private var actions: some View {
        HStack(spacing: 8) {
            if runner.isRunning {
                ProgressView().controlSize(.small)
                Button("Stop", role: .destructive) { runner.stop() }
            } else if queued {
                Text("Queued").foregroundStyle(.secondary)
                Button("Cancel") { center.cancelQueued(paper.directory) }
            } else {
                // Built material is reused, never rebuilt: the tutor starts from what is already there.
                if paper.isLearned {
                    Button { tutor() } label: { Label(tutoring ? "Continue with the tutor" : "Learn with a tutor", systemImage: "graduationcap") }
                        .buttonStyle(.borderedProminent)
                } else if paper.kind == .paper {
                    Button { analyze() } label: { Label("Analyze this paper", systemImage: "sparkles") }
                        .buttonStyle(.borderedProminent)
                }
                if paper.isLearned {
                    if exporting {
                        ProgressView().controlSize(.small).padding(.horizontal, 8)
                    } else {
                        Button { download() } label: { Label("Download PDF", systemImage: "arrow.down.doc") }
                            .help("Save the whole analysis as one PDF: summary, map, concepts, key animation frames and exercises (no solutions)")
                    }
                }
                Menu {
                    if tutoring {
                        Button("Start the tutor over") { tutor(fresh: true) }
                    }
                    if paper.isLearned {
                        Button("Explain a concept back…") { explaining = true }
                        if !missingParts.isEmpty {
                            Button("Bring up to date") { bringUpToDate() }
                        }
                        Button("Save as a web page…") { download(asWebPage: true) }
                        Divider()
                    }
                    if paper.kind == .paper {
                        Button("Suggest improvements") { improve() }.disabled(!paper.isLearned)
                    }
                    if paper.hasPDF {
                        Button("Open the paper's PDF") { NSWorkspace.shared.open(paper.directory.appendingPathComponent("paper.pdf")) }
                    }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([paper.directory]) }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .overview:
            if !paper.isLearned {
                if runner.isRunning || queued { working } else if paper.kind == .paper { analyzePrompt } else { nothingYet }
            } else if let summary = overviewPage() {
                WebPane(fileURL: summary, readAccess: paper.directory, revision: library.revision, onSelect: { selectedText = $0 })
                    .id(summary)
            } else {
                nothingYet
            }
        case .map:
            // Two fixed halves rather than a nested split view, which left the page at its old width and clipped it.
            GeometryReader { area in
                let beside = paperBeside ? paper.pdf : nil
                let half = beside == nil ? area.size.width : (area.size.width / 2).rounded()
                HStack(spacing: 0) {
                    WebPane(fileURL: paper.conceptGraph, readAccess: paper.directory, revision: library.revision,
                            onSelect: { selectedText = $0 }, onCite: { cite($0) })
                        .frame(width: half)
                    if let pdf = beside {
                        Divider()
                        pdfPane(pdf).frame(width: area.size.width - half - 1)
                    }
                }
            }
        case .paper:
            if let pdf = paper.pdf { pdfPane(pdf) } else { nothingYet }
        case .animations:
            animationViewer
        case .exercises:
            if paper.exercises.isEmpty {
                nothingYet
            } else {
                ExerciseWorkspace(paper: paper, runner: runner, settings: settings, selection: $exercise,
                                  showChat: { showChat = true }, onSelectText: { selectedText = $0 })
            }
        case .quiz:
            QuizView(paper: paper, make: makeQuiz, busy: runner.isRunning)
        case .ideas:
            ideas
        case .sources:
            WebPane(fileURL: paper.sources, readAccess: paper.directory, revision: library.revision, onSelect: { selectedText = $0 })
        }
    }

    private func pdfPane(_ pdf: URL) -> some View {
        VStack(spacing: 0) {
            PaperPDFView(url: pdf, jump: jump, onSelect: { selectedText = $0 }, onJump: { jumpProblem = $0 })
            if let jumpProblem {
                Text(jumpProblem).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
            }
        }
    }

    /// A clicked citation ("§3.2.1, Eq. (1)") opens the paper beside the map at that place.
    private func cite(_ citation: String) {
        guard paper.hasPDF else { return }
        paperBeside = true
        jumpProblem = nil
        jump = PDFJump(citation: citation)
    }

    /// Shown while text is selected: a question about exactly that passage, without starting a tutoring session.
    private var askBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.quote").foregroundStyle(.secondary)
            Text("“" + selectedText.replacingOccurrences(of: "\n", with: " ").prefix(48) + (selectedText.count > 48 ? "…" : "") + "”")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            TextField("Ask about this, or leave empty to have it explained", text: $question)
                .textFieldStyle(.roundedBorder)
                .onSubmit(ask)
            Button("Ask", action: ask).buttonStyle(.borderedProminent).disabled(runner.isRunning)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func ask() {
        guard !runner.isRunning, selectedText.count >= 3 else { return }
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = selectedText.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        let message = """
        About this passage, which I selected in the \(tab.rawValue) tab:

        \(quote)

        \(asked.isEmpty ? "Explain it: the point in plain words first, then the detail." : asked)
        """
        let short = String(selectedText.replacingOccurrences(of: "\n", with: " ").prefix(40))
        runner.send(message, label: asked.isEmpty ? "Explain “\(short)…”" : "\(asked) (on “\(short)…”)",
                    fresh: askPrompt(message), settings: settings)
        question = ""
        selectedText = ""
        showChat = true
    }

    /// What a question needs when it opens a new conversation: where the paper is, and to answer from it.
    private func askPrompt(_ message: String) -> String {
        let what = paper.kind == .caseStudy
            ? "the case study in \(paper.directory.path) (concept_graph.md is its concept map; sources.md lists its sources, and the facts must stay within them)"
            : "the paper in \(paper.directory.path) (concept_graph.md is its concept map; paper.pdf and paper.txt are the paper itself)"
        return """
        I'm reading \(what). Answer my question from it and cite where: the section, equation, figure, table or page. \
        If it doesn't say, tell me so, and label anything you add from elsewhere **not in paper**. Keep the answer \
        focused on the question. Don't rebuild or edit any of the material, and don't start the tutor loop unless I ask.

        \(message)
        """
    }

    /// The landing page of an analyzed paper: its summary from the concept graph, how far you've got, and where to
    /// go next. Written next to the material (like the other rendered pages).
    private func overviewPage() -> URL? {
        guard let graph = paper.conceptGraph, let text = try? String(contentsOf: graph, encoding: .utf8) else { return nil }
        // The first "## " section is the paper's summary ("The paper in five lines"); the "> **Source:**" quote
        // above it says which version the material follows.
        let parts = text.components(separatedBy: "\n## ")
        let intro = parts.first ?? ""
        let source = intro.split(separator: "\n", omittingEmptySubsequences: false)
            .drop { !$0.hasPrefix(">") }.prefix { $0.hasPrefix(">") }.joined(separator: "\n")
        let summary = parts.count > 1 ? "## " + parts[1] : ""
        var page = ["# \(paper.title)", "", source, "", summary, ""]
        if !paper.exercises.isEmpty {
            page += ["## Where you are", ""]
            let passed = paper.passedExercises
            if passed == paper.required.count {
                page.append("- **All \(passed) exercises passed.** Take the quiz again to see what changed, and look at Ideas for what to explore next.")
            } else {
                let next = paper.nextExercise.map { Self.title(ofExercise: $0.appendingPathComponent("README.md")) } ?? ""
                page.append("- **\(passed) of \(paper.required.count) exercises passed.** Next: \(next), in the Exercises tab.")
            }
            if let quiz = Quiz.load(in: paper.directory) {
                if let before = quiz.before, let after = quiz.latestAfter {
                    page.append("- **Quiz:** \(before.score) of \(before.total) before, \(after.score) of \(after.total) after.")
                } else if let before = quiz.before {
                    page.append("- **Quiz:** \(before.score) of \(before.total) before starting. Take it again when the exercises are done.")
                } else {
                    page.append("- **Quiz:** not taken yet. Take it cold, before the exercises, so there's something to compare with.")
                }
            }
            page.append("")
        }
        if !prerequisites.isEmpty {
            page += ["## Worth knowing first", "",
                     "This paper builds on \(prerequisites.count == 1 ? "a topic" : "\(prerequisites.count) topics") you haven't learned yet. It still explains each one; these are where to go for more.", ""]
            for topic in prerequisites.prefix(8) {
                let where_ = topic.covers.isEmpty ? "no other paper in your library covers it"
                    : "covered in " + topic.covers.map { "*\($0.title)*" }.joined(separator: ", ")
                page.append("- **\(topic.title)**: \(where_).")
            }
            if prerequisites.count > 8 { page.append("- …and \(prerequisites.count - 8) more, in the Knowledge graph.") }
            page.append("")
        }
        if !missingParts.isEmpty {
            page += ["## Made by an older version", "",
                     "This paper was analyzed before some parts existed, so it lacks \(PaperUpkeep.sentence(missingParts)). **More ▸ Bring up to date** adds just those, without redoing the analysis or touching your work.", ""]
        }
        page += ["## Where to go next", ""]
        page.append("- **Concept map:** every idea and equation, as a map of cards; click one to see what it builds on. Click a Source line to open the paper at that place.")
        if !paper.animations.isEmpty {
            page.append("- **Animations:** \(paper.animations.count) interactive ones; drag the sliders to see what changes.")
        }
        if !paper.exercises.isEmpty {
            page.append("- **Exercises:** \(paper.exercises.count), in order, each building on the last. Write the code and run its tests right there; Hint asks the tutor for one step.")
        }
        page.append("- **Learn with a tutor** (top right) walks you through it one exercise at a time, starting from what you already know.")
        page.append("- **Select any text** in a tab to ask about exactly that passage.")
        page.append("- **Download PDF** saves the whole breakdown, typeset, with key frames from the animations.")
        return ScratchPage.write(page.joined(separator: "\n"), named: "overview", in: paper.directory)
    }

    private var nothingYet: some View {
        ContentUnavailableView("Nothing here yet", systemImage: "tray",
                               description: Text(paper.kind == .paper ? "Press “Analyze this paper” first." : "This case study hasn't been built yet."))
    }

    /// The analysis is running or waiting its turn.
    private var working: some View {
        VStack(spacing: 12) {
            if queued {
                Image(systemName: "hourglass").font(.system(size: 36)).foregroundStyle(.secondary)
                Text("Queued").font(.title2.weight(.semibold))
                Text("Papers are analyzed one at a time. This one is number \(center.position(inQueue: paper.directory) ?? 1) in line and starts on its own.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)
            } else {
                ProgressView()
                Text(runner.runningLabel ?? "Working…").font(.title2.weight(.semibold))
                Text("The concept map, animations and exercises appear in their tabs as they're written. Each step is in the conversation on the right, and you can look at other papers meanwhile: you'll get a notification when it's done.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One animation at a time, full width, chosen by its real title.
    @ViewBuilder private var animationViewer: some View {
        let items = paper.animations
        if items.isEmpty {
            nothingYet
        } else {
            let current = animation.flatMap { items.contains($0) ? $0 : nil } ?? items[0]
            let index = items.firstIndex(of: current) ?? 0
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Picker("", selection: Binding(get: { current }, set: { animation = $0 })) {
                        ForEach(items, id: \.self) { Text(Self.title(ofAnimation: $0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    Button { animation = items[index - 1] } label: { Image(systemName: "chevron.left") }
                        .disabled(index == 0)
                    Text("\(index + 1) of \(items.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Button { animation = items[index + 1] } label: { Image(systemName: "chevron.right") }
                        .disabled(index + 1 == items.count)
                }
                .padding(.horizontal, 22).padding(.vertical, 8)
                Divider()
                WebPane(fileURL: current, readAccess: paper.directory).id(current)
            }
        }
    }

    /// The full report when there is one; otherwise the three open questions written at analysis time, with the
    /// report one press away; otherwise how to get either.
    @ViewBuilder private var ideas: some View {
        if paper.ideas != nil {
            WebPane(fileURL: paper.ideas, readAccess: paper.directory, revision: library.revision, onSelect: { selectedText = $0 })
        } else if let questions = paper.openQuestions {
            VStack(spacing: 0) {
                HStack {
                    Text("These come from the paper alone. The full report checks each idea against later work and ranks them.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Write the full report") { improve() }.disabled(runner.isRunning)
                }
                .padding(.horizontal, 22).padding(.vertical, 10)
                Divider()
                WebPane(fileURL: questions, readAccess: paper.directory, revision: library.revision, onSelect: { selectedText = $0 })
            }
        } else {
            ContentUnavailableView {
                Label("No ideas yet", systemImage: "lightbulb")
            } description: {
                Text("A ranked report of the paper's weaknesses, open questions and follow-up directions, each tied to the paper and checked against later work. It takes a while, and it asks before doing anything.")
            } actions: {
                Button("Suggest improvements") { improve() }.disabled(runner.isRunning || !paper.isLearned)
            }
        }
    }

    /// An animation's own <title>, without the " · researcher-pal" suffix.
    static func title(ofAnimation url: URL) -> String {
        if let html = try? String(contentsOf: url, encoding: .utf8),
           let range = html.range(of: #"<title>[^<]*</title>"#, options: .regularExpression) {
            let title = html[range].replacingOccurrences(of: #"</?title>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: " · researcher-pal", with: "").trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { return title }
        }
        return url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// An exercise README's first heading ("01 · Sparse success reward").
    static func title(ofExercise readme: URL) -> String {
        if let text = try? String(contentsOf: readme, encoding: .utf8),
           let heading = text.split(separator: "\n").first(where: { $0.hasPrefix("# ") }) {
            return heading.dropFirst(2).trimmingCharacters(in: .whitespaces)
        }
        return readme.deletingLastPathComponent().lastPathComponent.replacingOccurrences(of: "_", with: " ")
    }

    private func download(asWebPage: Bool = false) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [asWebPage ? .html : .pdf]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let safeTitle = paper.title.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
        panel.nameFieldStringValue = "\(safeTitle) - breakdown." + (asWebPage ? "html" : "pdf")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        Breakdown.export(paper, to: url) { result in
            exporting = false
            switch result {
            case .success(let pdf): NSWorkspace.shared.open(pdf)
            case .failure(let error): exportError = error.localizedDescription
            }
        }
    }

    /// The first thing to do with a new paper: one button, shown big until the material exists.
    private var analyzePrompt: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles.rectangle.stack").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Analyze this paper").font(.title2.weight(.semibold))
            Text("""
            Builds a concept map of every idea and equation, interactive animations of the key ones, exercises that \
            rebuild the method, and a short quiz, all checked before you see them. Topics you've already met in other \
            papers are linked rather than taught again. It runs on its own without asking you questions.
            """)
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 520)
            Button { analyze() } label: { Text("Analyze this paper").padding(.horizontal, 10).padding(.vertical, 4) }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Text(costNote).font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center).frame(maxWidth: 520)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What this run is likely to cost, from what earlier ones did; never a guess.
    private var costNote: String {
        let size = pages > 0 ? "\(pages) pages. " : ""
        let cap = maxBudget > 0 ? String(format: "It stops at your $%.0f limit (Settings).", maxBudget) : "No spending limit is set (Settings)."
        if let estimate = center.estimate(label: Self.analyzeLabel, model: model, pages: pages) {
            return "\(size)Likely \(estimate.text). \(cap)"
        }
        return "\(size)No earlier analysis on this model to estimate from yet; a long paper takes a while and costs more than a tutoring turn. \(cap)"
    }

    /// Builds the paper's material in one go: no pause for questions and no tutoring (that's "Learn with a tutor",
    /// afterwards), and done only when the skill's checker passes. It waits its turn if another paper is being
    /// analyzed.
    /// Building or updating a paper's material can't be done without commands (fetching the paper, running the
    /// checker and the exercises' tests), so with commands switched off it is refused here, before it costs anything.
    static let needsCommandsMessage = "Building or updating a paper's material runs the skill's own checks and the exercises' tests. Commands are set to Never in Settings, so this would stop before writing anything. Change that setting to “Ask me each time” or “Run without asking”, then try again."

    static func canBuild(commands: String) -> Bool { commands != ClaudeRunner.CommandPolicy.never.rawValue }

    private func analyze() {
        guard Self.canBuild(commands: commands) else { needsCommands = true; return }
        // The downloaded or dropped PDF when there is one; otherwise what was typed, for the skill to fetch.
        let target = paper.hasPDF ? paper.directory.appendingPathComponent("paper.pdf").path : (paper.source ?? "this paper")
        let provenance = FileManager.default.fileExists(atPath: paper.directory.appendingPathComponent("source.json").path)
            ? " The PDF was downloaded; source.json beside it says from where, with the arXiv ID and LaTeX source link if it has them."
            : ""
        let prompt = """
        Use the researcher-pal skill to analyze \(target) and build its learning material in \(paper.directory.path) \
        (papers/<slug> is this folder itself, so write concept_graph.md, animations/ and exercises/ directly in it).\
        \(provenance) My knowledge graph is \(AppPaths.knowledgeGraph.path): read it first. Topics I already know or \
        have learned get the short entry that links to the earlier paper instead of being taught again; everything \
        else gets the full treatment. Do steps 1-4, 6 and 8, including steps 3a (verify every equation against the \
        page) and 3b (seed the knowledge graph), and the sections "After step 6: the quiz" and "After step 8: three \
        open questions". Don't stop at step 5 to ask me anything. Skip step 7 and the improvement-ideas report; I'll \
        start learning afterwards with "Learn with a tutor". It's done when the skill's check_learning.py, run with \
        --require-verification, reports no FAIL. Then tell me in a few lines what you built and anything I \
        should know about the paper, including any equation you could only partly read.
        """
        center.enqueue(.init(directory: paper.directory, title: paper.title, prompt: prompt, label: Self.analyzeLabel,
                             settings: settings, pages: pages))
        showChat = true
    }

    /// Adds only what an older analysis lacks (the skill's own section says how), as an unattended job.
    private func bringUpToDate() {
        guard Self.canBuild(commands: commands) else { needsCommands = true; return }
        let prompt = """
        Use the researcher-pal skill's section "Bringing an older paper up to date" on the material in \
        \(paper.directory.path). It was analyzed by an older version and lacks: \(PaperUpkeep.sentence(missingParts)). \
        Run check_learning.py on the folder with --missing to confirm, then write only the missing parts from the \
        existing concept map and the paper. Don't redo the analysis, don't rewrite entries that are there, and \
        don't touch my exercise work, progress.json or quiz results. My knowledge graph is \
        \(AppPaths.knowledgeGraph.path). It's done when --missing lists nothing and check_learning.py reports no \
        FAIL. Then tell me in a few lines what you added.
        """
        center.enqueue(.init(directory: paper.directory, title: paper.title, prompt: prompt, label: Self.updateLabel,
                             settings: settings, pages: pages))
        showChat = true
    }

    private func tutor(fresh: Bool = false) {
        showChat = true
        if tutoring && !fresh {
            runner.send("Let's carry on from where we stopped. Check progress.json for what I've passed since, then continue with the next exercise.",
                        label: "Continue with the tutor", settings: settings)
            return
        }
        let what = paper.kind == .caseStudy
            ? "the case study in \(paper.directory.path). It's a real incident: sources.md lists its sources, and the facts must stay within them."
            : "the paper in \(paper.directory.path)."
        runner.start(prompt: """
        Use the researcher-pal skill to tutor me on \(what) Its material is already built and checked: concept_graph.md, \
        animations/, and exercises/ with hidden reference solutions in .solutions/. Don't rebuild or rewrite any of it. \
        I do the exercises in the app's Exercises tab, which has an editor, a Run tests button and a Hint button; \
        progress.json in the paper's folder says which ones I've passed, so start from the first one I haven't. \
        Start at step 5: show me the overview, ask what I already know and where I want to start, then run the tutor \
        loop (step 7) one exercise at a time, recording what I learn in the knowledge graph and in progress.json.
        """, label: Self.tutorLabel, settings: settings)
    }

    private func improve() {
        tab = .ideas
        showChat = true
        let ask = """
        Suggest improvements for the paper in \(paper.directory.path), in learned-paper mode. Write the report \
        to \(paper.directory.path)/ideas/ideas.md. Stop at the ranked list and ask me before applying or running anything.
        """
        runner.start(prompt: ask, label: "Suggest improvements", settings: settings)
    }

    private func makeQuiz() {
        showChat = true
        let ask = """
        Use the researcher-pal skill's section "After step 6: the quiz" to write the before-and-after quiz for the material in \
        \(paper.directory.path). The concept map, animations and exercises are built and checked: don't change them. \
        Write only quiz/questions.json and .solutions/quiz.json, then run the skill's check_learning.py on the folder \
        with --no-tests and fix any FAIL it reports about the quiz.
        """
        runner.start(prompt: ask, label: "Make a quiz", settings: settings)
    }
}

// MARK: - the conversation

struct RunPane: View {
    @ObservedObject var runner: ClaudeRunner
    var emptyHint = "The conversation appears here, and you answer in the box below."
    @Binding var replyText: String
    let settings: ClaudeRunner.Settings
    /// Turns a typed message into the first message of a new conversation (adds where the paper is).
    let fresh: (String) -> String

    var body: some View {
        VStack(spacing: 0) {
            if runner.needsLogin { loginBanner }
            TranscriptView(items: runner.items, emptyHint: emptyHint)
            ForEach(runner.permissionRequests) { request in
                PermissionCard(request: request) { runner.answer(request, $0) }
            }
            Divider()
            HStack(spacing: 8) {
                TextField(runner.isRunning ? "Working…" : (runner.hasConversation ? "Reply…" : "Ask a question…"), text: $replyText)
                    .textFieldStyle(.roundedBorder)
                    .disabled(runner.isRunning)
                    .onSubmit(send)
                Button("Send", action: send).disabled(runner.isRunning || replyText.isEmpty)
                if runner.costUSD > 0 {
                    Text(String(format: "$%.2f", runner.costUSD))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .help("What this conversation has cost so far")
                }
                if !runner.items.isEmpty && !runner.isRunning {
                    Button { runner.clear() } label: { Image(systemName: "square.and.pencil") }
                        .buttonStyle(.borderless)
                        .help("Start a new conversation (this one is forgotten)")
                }
            }
            .padding(10)
        }
    }

    private var loginBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Not logged in").font(.callout.weight(.medium))
                Text("Run `claude` in Terminal, type /login, finish in the browser, then try again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Terminal") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.14))
    }

    private func send() {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !runner.isRunning, !text.isEmpty else { return }
        runner.send(text, fresh: fresh(text), settings: settings)
        replyText = ""
    }
}

/// The assistant is waiting: it wants to run a command or touch a file, and the user decides.
struct PermissionCard: View {
    let request: ClaudeRunner.PermissionRequest
    let decide: (ClaudeRunner.Decision) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(request.title).font(.callout.weight(.medium))
                Text(request.summary)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(6)
                    .textSelection(.enabled)
                if let detail = request.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Allow") { decide(.allow) }.buttonStyle(.borderedProminent)
                    Button("Allow all") { decide(.allowAll) }
                        .help("Allow this and everything else the assistant asks for in this conversation")
                    Button("Deny", role: .destructive) { decide(.deny) }
                }
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10))
    }
}

// MARK: - settings

struct SettingsView: View {
    @AppStorage("model") private var model = ClaudeRunner.defaultModel
    @AppStorage("permissionMode") private var permissionMode = "acceptEdits"
    @AppStorage("commands") private var commands = ClaudeRunner.CommandPolicy.ask.rawValue
    @AppStorage("maxBudgetUSD") private var maxBudget = 10.0
    @AppStorage("python") private var python = "python3"

    var body: some View {
        Form {
            Picker("Model", selection: $model) {
                Text("Sonnet (default: fast, about a fifth of Opus's price)").tag("sonnet")
                Text("Opus (most capable, for the hardest papers)").tag("opus")
            }
            Picker("File changes", selection: $permissionMode) {
                Text("Write files without asking").tag("acceptEdits")
                Text("Ask every time").tag("default")
            }
            Picker("Commands", selection: $commands) {
                Text("Ask me each time").tag(ClaudeRunner.CommandPolicy.ask.rawValue)
                Text("Run without asking").tag(ClaudeRunner.CommandPolicy.always.rawValue)
                Text("Never").tag(ClaudeRunner.CommandPolicy.never.rawValue)
            }
            Text("Studying a paper runs commands: downloading it, reading its text, and testing the exercises.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Stop a run at")
                TextField("", value: $maxBudget, format: .currency(code: "USD")).frame(width: 90)
            }
            TextField("Python", text: $python, prompt: Text("python3"))
            Text("Used for the Run tests button when a paper doesn't name its own interpreter, e.g. python3.11 or a full path.")
                .font(.caption).foregroundStyle(.secondary)
            SpendingSummary()
            Text("Runs use the Claude Code login already on this Mac, so there is no API key to set. File ▸ Check Setup… shows what's installed.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 480)
    }
}

/// What the app's runs have cost, month by month, newest first.
struct SpendingSummary: View {
    @EnvironmentObject private var center: RunCenter

    var body: some View {
        let months = center.spending.sorted { $0.key > $1.key }.prefix(6)
        VStack(alignment: .leading, spacing: 3) {
            Text("Spent").font(.callout.weight(.medium))
            if months.isEmpty {
                Text("Nothing recorded yet. Every run's cost is added here when it ends.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(months), id: \.key) { month, spend in
                Text(String(format: "%@: $%.2f over %d run%@", month, spend.usd, spend.runs, spend.runs == 1 ? "" : "s"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}
