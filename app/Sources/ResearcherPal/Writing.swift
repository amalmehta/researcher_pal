import SwiftUI
import UniformTypeIdentifiers

/// A paper of your own being written with the paper-writer skill: ~/researcher-pal/writing/<slug>/ holds what you
/// bring (inputs/: results, notes, code, drafts) and what the skill writes (paper/<venue>/: LaTeX, figures, PDF).
struct WritingProject: Identifiable, Hashable {
    var slug: String
    var title: String
    var venue: String
    var callForPapers: String
    var directory: URL
    /// What's in inputs/, by name.
    var inputs: [URL]
    /// The venue folders under paper/ (one per venue the paper has been written or retargeted for).
    var venues: [URL]

    var id: String { "writing/" + slug }
    var inputsFolder: URL { directory.appendingPathComponent("inputs") }
    var paperFolder: URL { directory.appendingPathComponent("paper") }
    var ideas: URL { paperFolder.appendingPathComponent("ideas/ideas.md") }
    var hasStarted: Bool { FileManager.default.fileExists(atPath: paperFolder.appendingPathComponent("intake.md").path) || !venues.isEmpty }

    private struct Meta: Codable { var title: String; var venue: String; var callForPapers: String }

    static func all() -> [WritingProject] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: AppPaths.writing, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap(load).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    static func load(_ directory: URL) -> WritingProject? {
        let fm = FileManager.default
        guard directory.hasDirectoryPath, !directory.lastPathComponent.hasPrefix("."),
              let data = try? Data(contentsOf: directory.appendingPathComponent("project.json")),
              let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return nil }
        let list = { (folder: URL) in
            ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { !$0.lastPathComponent.hasPrefix(".") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        let paper = directory.appendingPathComponent("paper")
        let venues = list(paper).filter { folder in
            folder.hasDirectoryPath && ["main.tex", "outline.md", "venue.md"].contains {
                fm.fileExists(atPath: folder.appendingPathComponent($0).path)
            }
        }
        return WritingProject(slug: directory.lastPathComponent, title: meta.title, venue: meta.venue,
                              callForPapers: meta.callForPapers, directory: directory,
                              inputs: list(directory.appendingPathComponent("inputs")), venues: venues)
    }

    static func create(title: String, venue: String, callForPapers: String) throws -> WritingProject {
        let fm = FileManager.default
        let base = Library.baseSlug(title).isEmpty ? "paper" : Library.baseSlug(title)
        var slug = base
        var n = 2
        while fm.fileExists(atPath: AppPaths.writing.appendingPathComponent(slug).path) {
            slug = "\(base)-\(n)"
            n += 1
        }
        let directory = AppPaths.writing.appendingPathComponent(slug, isDirectory: true)
        try fm.createDirectory(at: directory.appendingPathComponent("inputs"), withIntermediateDirectories: true)
        let meta = Meta(title: title, venue: venue, callForPapers: callForPapers)
        try JSONEncoder().encode(meta).write(to: directory.appendingPathComponent("project.json"), options: .atomic)
        guard let project = load(directory) else { throw CocoaError(.fileReadCorruptFile) }
        return project
    }

    /// Copies files or folders into inputs/, keeping both when a name is taken.
    func add(_ urls: [URL]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: inputsFolder, withIntermediateDirectories: true)
        for url in urls {
            var target = inputsFolder.appendingPathComponent(url.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: target.path) {
                let stem = url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension
                target = inputsFolder.appendingPathComponent(ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)")
                n += 1
            }
            try? fm.copyItem(at: url, to: target)
        }
    }
}

struct NewWritingProjectSheet: View {
    let created: (WritingProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var venue = "NeurIPS"
    @State private var other = ""
    @State private var callForPapers = ""
    @State private var problem: String?

    private static let builtIn = ["NeurIPS", "ICML", "ICLR"]
    private var chosenVenue: String { venue == "Other" ? other.trimmingCharacters(in: .whitespaces) : venue }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Write a paper").font(.title2.weight(.semibold))
            Text("You bring the results, notes, code and any draft; the assistant turns them into a paper in the venue's format. It never invents a result, a number or a citation: anything it doesn't have becomes a visible TODO.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Working title", text: $title)
                Picker("Venue", selection: $venue) {
                    ForEach(Self.builtIn, id: \.self) { Text($0).tag($0) }
                    Text("Another conference or journal").tag("Other")
                }
                if venue == "Other" {
                    TextField("Its name", text: $other)
                }
                TextField("Call for papers link", text: $callForPapers, prompt: Text(venue == "Other" ? "Needed: the rules are read from it" : "Optional: the current rules are checked against it"))
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create") { create() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || chosenVenue.isEmpty
                              || (venue == "Other" && callForPapers.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private func create() {
        do {
            let project = try WritingProject.create(title: title.trimmingCharacters(in: .whitespaces), venue: chosenVenue,
                                                    callForPapers: callForPapers.trimmingCharacters(in: .whitespaces))
            created(project)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct WritingView: View {
    let project: WritingProject
    @ObservedObject var runner: ClaudeRunner
    @EnvironmentObject private var library: Library
    @AppStorage("model") private var model = ClaudeRunner.defaultModel
    @AppStorage("permissionMode") private var permissionMode = "acceptEdits"
    @AppStorage("commands") private var commands = ClaudeRunner.CommandPolicy.ask.rawValue
    @AppStorage("maxBudgetUSD") private var maxBudget = 10.0
    @State private var tab = Tab.inputs
    @State private var venueFolder: URL?
    @State private var showChat = false
    @State private var replyText = ""
    @State private var retargeting = false
    @State private var newVenue = ""
    @State private var dropTargeted = false

    enum Tab: String, CaseIterable { case inputs = "What you bring", outline = "Outline", paper = "Paper", checks = "Checks", ideas = "Ideas" }

    private var settings: ClaudeRunner.Settings {
        .init(model: model, permissionMode: permissionMode, commands: ClaudeRunner.CommandPolicy(rawValue: commands) ?? .ask,
              maxBudgetUSD: maxBudget, extraDirectories: [])
    }

    /// The venue folder being shown: the chosen one, else the newest.
    private var current: URL? { venueFolder.flatMap { project.venues.contains($0) ? $0 : nil } ?? project.venues.last }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                content.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                if showChat {
                    RunPane(runner: runner, emptyHint: "Press “Start writing” to begin. The assistant asks what it needs here, one question at a time.",
                            replyText: $replyText, settings: settings, fresh: { continuePrompt(then: $0) })
                        .frame(minWidth: 320, idealWidth: 420, maxWidth: 640)
                }
            }
        }
        .onAppear { showChat = !runner.items.isEmpty || runner.isRunning }
        .onChange(of: runner.isRunning) { _, running in if running { showChat = true } }
        .alert("Retarget to another venue", isPresented: $retargeting) {
            TextField("Venue, e.g. ICLR 2027", text: $newVenue)
            Button("Retarget") { retarget() }.disabled(newVenue.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The paper is copied into a new folder and rebuilt against that venue's template and rules. The original stays as it is.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("YOUR PAPER").font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                    Text(project.title).font(.system(size: 22, weight: .semibold, design: .serif)).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text(details).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                actions
            }
            HStack {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if project.venues.count > 1 {
                    Picker("", selection: Binding(get: { current }, set: { venueFolder = $0 })) {
                        ForEach(project.venues, id: \.self) { Text($0.lastPathComponent).tag(URL?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
                Spacer()
                Button { showChat.toggle() } label: { Image(systemName: "bubble.left.and.text.bubble.right") }
                    .help(showChat ? "Hide the conversation" : "Show the conversation")
            }
        }
        .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14)
    }

    private var details: String {
        var parts = [project.venue]
        parts.append(project.inputs.isEmpty ? "nothing added yet" : "\(project.inputs.count) input\(project.inputs.count == 1 ? "" : "s")")
        if let current { parts.append(FileManager.default.fileExists(atPath: current.appendingPathComponent("main.pdf").path) ? "compiled" : "not compiled yet") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 8) {
            if runner.isRunning {
                ProgressView().controlSize(.small)
                Button("Stop", role: .destructive) { runner.stop() }
            } else {
                Button { write() } label: {
                    Label(project.hasStarted ? "Continue writing" : "Start writing", systemImage: "pencil.and.outline")
                }
                .buttonStyle(.borderedProminent)
                .disabled(project.inputs.isEmpty)
                .help(project.inputs.isEmpty ? "Add your results, notes or a draft first" : "")
                Menu {
                    Button("Compile and check") { compile() }.disabled(current == nil)
                    Button("Suggest improvements") { improve() }.disabled(current == nil)
                    Button("Retarget to another venue…") { newVenue = ""; retargeting = true }.disabled(current == nil)
                    Divider()
                    if let pdf = current?.appendingPathComponent("main.pdf"), FileManager.default.fileExists(atPath: pdf.path) {
                        Button("Open the PDF") { NSWorkspace.shared.open(pdf) }
                    }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([project.directory]) }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .inputs:
            inputs
        case .outline:
            page(current?.appendingPathComponent("outline.md"), missing: "The outline is written after the assistant has read what you brought and asked what's missing.")
        case .paper:
            if let pdf = current?.appendingPathComponent("main.pdf"), FileManager.default.fileExists(atPath: pdf.path) {
                PaperPDFView(url: pdf).id("\(pdf.path)-\(library.revision)")
            } else {
                missing("No PDF yet", "It appears here once the paper compiles.")
            }
        case .checks:
            page(current?.appendingPathComponent("checks.md"), missing: "Page limit, anonymity, unsourced numbers, citations and figures are checked after each compile.")
        case .ideas:
            page(project.ideas, missing: "“Suggest improvements” (under More) writes a ranked report: what reviewers will ask, what evidence is missing, and what to fix in the writing.")
        }
    }

    @ViewBuilder private func page(_ url: URL?, missing text: String) -> some View {
        if let url, FileManager.default.fileExists(atPath: url.path) {
            WebPane(fileURL: url, readAccess: project.directory, revision: library.revision).id(url)
        } else {
            missing("Nothing here yet", text)
        }
    }

    private func missing(_ title: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: "tray", description: Text(text))
    }

    private var inputs: some View {
        VStack(spacing: 0) {
            if project.inputs.isEmpty {
                ContentUnavailableView {
                    Label("Drop in what you have", systemImage: "square.and.arrow.down.on.square")
                } description: {
                    Text("Results (CSV, JSON, logs), notes or an outline, your code folder, an existing draft and .bib file. The paper is built only from these.")
                } actions: {
                    Button("Add files…") { choose() }
                }
            } else {
                List(project.inputs, id: \.self) { url in
                    HStack {
                        Image(systemName: url.hasDirectoryPath ? "folder" : "doc")
                            .foregroundStyle(.secondary).frame(width: 18)
                        Text(url.lastPathComponent)
                        Spacer()
                        Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless).help("Show in Finder")
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        Button("Open") { NSWorkspace.shared.open(url) }
                        Button("Move to Trash", role: .destructive) {
                            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
                            library.refresh()
                        }
                    }
                }
                Divider()
                HStack {
                    Button("Add files…") { choose() }
                    Text("or drop them here").foregroundStyle(.tertiary)
                    Spacer()
                }
                .padding(10)
            }
        }
        .background(dropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        project.add([url])
                        library.refresh()
                    }
                }
            }
            return true
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK else { return }
        project.add(panel.urls)
        library.refresh()
    }

    // MARK: - runs

    private var where_: String {
        let cfp = project.callForPapers.isEmpty ? "" : " The call for papers is \(project.callForPapers)."
        return """
        My project folder is \(project.directory.path). What I'm bringing (results, notes, code, drafts) is in \
        \(project.inputsFolder.path). Write the paper under \(project.paperFolder.path)/<venue folder>/, with the \
        shared figure scripts in \(project.paperFolder.path)/figures_scripts. The venue is \(project.venue).\(cfp)
        """
    }

    private func write() {
        tab = project.hasStarted ? tab : .outline
        if runner.hasConversation {
            runner.send("Let's carry on with the paper from where we stopped. Tell me in three lines where we are, then take the next step.",
                        label: "Continue writing", settings: settings)
        } else if project.hasStarted {
            runner.start(prompt: continuePrompt(then: "Tell me in three lines where the paper stands, then propose the next step and wait for my answer."),
                         label: "Continue writing", settings: settings)
        } else {
            runner.start(prompt: """
            Use the paper-writer skill to help me write my paper for \(project.venue). \(where_) Start at the intake \
            step: read everything in the inputs folder, tell me what you found and what's missing, and ask me what you \
            need, one question at a time. Never invent a result, a number or a citation; what you don't have becomes a \
            visible TODO.
            """, label: "Start writing", settings: settings)
        }
    }

    /// What a new conversation about an existing project needs to be told first.
    private func continuePrompt(then request: String) -> String {
        """
        Use the paper-writer skill to keep helping me with my paper. \(where_) Read intake.md, the venue folder's \
        outline.md and checks.md, and the draft to see where it stands. Don't redo finished steps. \(request)
        """
    }

    private func compile() {
        guard let current else { return }
        tab = .checks
        let ask = "Compile the paper in \(current.path) and run the paper-writer skill's check_paper.py on it. Fix the FAILs that are formatting or layout. Ask me before changing anything that touches a claim, a number or a citation. Write the report to checks.md."
        runner.send(ask, label: "Compile and check", fresh: continuePrompt(then: ask), settings: settings)
    }

    private func improve() {
        guard let current else { return }
        tab = .ideas
        let ask = "Use the paper-ideas skill in own-draft mode on the paper in \(current.path). Write the report to \(project.ideas.path). Stop at the ranked list and ask me before applying an edit or running an experiment."
        runner.send(ask, label: "Suggest improvements", fresh: ask, settings: settings)
    }

    private func retarget() {
        guard let current else { return }
        let venue = newVenue.trimmingCharacters(in: .whitespaces)
        let ask = "Retarget the paper in \(current.path) to \(venue) (the paper-writer skill's retargeting step): copy it into a new venue folder beside this one, rebuild it against that venue's template and rules, and tell me what had to change to fit."
        runner.send(ask, label: "Retarget to \(venue)", fresh: continuePrompt(then: ask), settings: settings)
    }
}
