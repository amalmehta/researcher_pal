import SwiftUI

/// What the app needs from the Mac, checked with the Mac's own commands (nothing here costs a run): the `claude`
/// CLI and the flags the app passes it, its login, the skills, a Python that can run the exercises, and the
/// optional tools.
@MainActor
final class SetupCheck: ObservableObject {
    enum State: Equatable { case checking, ok, warning, failed }

    struct Item: Identifiable, Equatable {
        let id: String
        var title: String
        var state: State = .checking
        var detail = ""
        /// What to do about it, in one line.
        var fix = ""
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var running = false

    /// Something is wrong enough that a run would fail.
    var blocked: Bool { items.contains { $0.state == .failed } }
    var summary: String? {
        items.first { $0.state == .failed }.map { $0.detail.isEmpty ? $0.title : $0.detail }
    }

    func run(python: String) {
        guard !running else { return }
        running = true
        items = [
            Item(id: "claude", title: "Claude Code"),
            Item(id: "flags", title: "Claude Code's options"),
            Item(id: "login", title: "Signed in"),
            Item(id: "skills", title: "Skills"),
            Item(id: "python", title: "Python for the exercises"),
            Item(id: "libraries", title: "Python libraries"),
            Item(id: "node", title: "Animation checks"),
            Item(id: "tectonic", title: "LaTeX (for writing papers)"),
        ]
        let claude = ProcessInfo.processInfo.environment["RESEARCHER_PAL_CLAUDE"] ?? "claude"
        var left = 8
        let finish = { [weak self] in
            left -= 1
            if left == 0 { self?.running = false }
        }

        Shell.run("\(Shell.quote(claude)) --version", timeout: 30) { [weak self] status, output in
            if status == 0, let version = CLIContract.version(from: output) {
                self?.set("claude", .ok, "Version \(version)")
            } else {
                self?.set("claude", .failed, "The `claude` command wasn't found.",
                          fix: "Install Claude Code (npm install -g @anthropic-ai/claude-code), then reopen the app.")
                self?.set("flags", .failed, "Can't be checked without Claude Code.")
                self?.set("login", .failed, "Can't be checked without Claude Code.")
                left -= 2
            }
            finish()
            guard status == 0 else { return }
            Shell.run("\(Shell.quote(claude)) --help", timeout: 30) { [weak self] _, help in
                let missing = CLIContract.missingFlags(inHelp: help)
                if missing.isEmpty {
                    self?.set("flags", .ok, "Every option the app uses is there.")
                } else {
                    self?.set("flags", .failed, "This version no longer has: \(missing.joined(separator: ", ")).",
                              fix: "The app was written for an older Claude Code. Runs may fail until the app is updated.")
                }
                finish()
            }
            Shell.run("\(Shell.quote(claude)) auth status", timeout: 30) { [weak self] status, output in
                let loggedIn = output.contains("\"loggedIn\": true") || output.contains("\"loggedIn\":true")
                if status == 0 && loggedIn {
                    self?.set("login", .ok, "Uses your Claude Code login; there is no API key to set.")
                } else if output.contains("loggedIn") {
                    self?.set("login", .failed, "Claude Code isn't signed in.",
                              fix: "Run `claude` in Terminal, type /login and finish in the browser.")
                } else {
                    // An older CLI without `auth status`: the first run will say if the login is missing.
                    self?.set("login", .warning, "Couldn't tell. If a run says “not logged in”, run `claude` in Terminal and type /login.")
                }
                finish()
            }
        }

        let skills = ["researcher-pal", "paper-writer", "paper-ideas", "career-fit"]
        if let folder = AppPaths.protectedFolder(holding: AppPaths.skills.appendingPathComponent("researcher-pal")) {
            // Looking inside would itself make macOS ask, so this goes by the link alone. The app's own scripts
            // are built in; Claude Code reads the skills from where they are linked.
            set("skills", .warning, "Linked from your \(folder) folder. macOS asks once whether Researcher Pal may read \(folder); until you answer, a run that needs the skills waits.",
                fix: "Allow it when asked, or keep the checkout outside Desktop, Documents and Downloads and link the skills again.")
        } else {
            let missingSkills = skills.filter { !FileManager.default.fileExists(atPath: AppPaths.skills.appendingPathComponent($0).appendingPathComponent("SKILL.md").path) }
            let oldSkills = !FileManager.default.fileExists(atPath: AppPaths.script("knowledge_graph.py").path)
            if !missingSkills.isEmpty {
                set("skills", .failed, "Not installed: \(missingSkills.joined(separator: ", ")).",
                    fix: "From the repo: link each folder in skills/ into ~/.claude/skills (docs/INSTRUCTIONS.md has the command).")
            } else if oldSkills {
                set("skills", .warning, "Installed, but an older version: the knowledge graph script is missing.",
                    fix: "Update the repo the skills are linked from (git pull).")
            } else {
                set("skills", .ok, "All four are installed.")
            }
        }
        finish()

        Shell.run("\(Shell.quote(python)) --version", timeout: 30) { [weak self] status, output in
            if status == 0 {
                self?.set("python", .ok, output.trimmingCharacters(in: .whitespacesAndNewlines) + " (`\(python)`)")
            } else {
                self?.set("python", .failed, "`\(python)` wasn't found.", fix: "Install Python 3.9 or later, or name another interpreter in Settings.")
            }
            finish()
        }
        let probe = "import importlib.util as u; print(' '.join(m for m in ['pytest','numpy','scipy','torch'] if u.find_spec(m) is None))"
        Shell.run("\(Shell.quote(python)) -c \(Shell.quote(probe))", timeout: 60) { [weak self] status, output in
            let missing = output.split(separator: " ").map(String.init).filter { ["pytest", "numpy", "scipy", "torch"].contains($0) }
            if status != 0 {
                self?.set("libraries", .warning, "Couldn't be checked without Python.")
            } else if missing.contains("pytest") {
                self?.set("libraries", .failed, "pytest is missing, so no exercise's tests can run.",
                          fix: "\(python) -m pip install pytest")
            } else if missing.isEmpty {
                self?.set("libraries", .ok, "pytest, NumPy, SciPy and PyTorch are all there.")
            } else {
                let needs = missing.map { $0 == "torch" ? "PyTorch (machine-learning papers)" : $0 == "numpy" ? "NumPy (most papers)" : "SciPy (scientific models)" }
                self?.set("libraries", .warning, "Missing: \(needs.joined(separator: ", ")). Exercises that need them won't run.",
                          fix: "\(python) -m pip install \(missing.joined(separator: " "))")
            }
            finish()
        }
        Shell.run("command -v node", timeout: 30) { [weak self] status, _ in
            self?.set("node", .ok, status == 0 ? "Uses Node." : "Uses the JavaScript engine built into macOS (Node isn't installed, and isn't needed).")
            finish()
        }
        Shell.run("command -v tectonic || ls ~/.local/bin/tectonic", timeout: 30) { [weak self] status, _ in
            if status == 0 {
                self?.set("tectonic", .ok, "Tectonic is installed.")
            } else {
                self?.set("tectonic", .warning, "Tectonic isn't installed. Studying papers doesn't need it; compiling your own does.",
                          fix: "Install it from tectonic-typesetting.github.io.")
            }
            finish()
        }
    }

    private func set(_ id: String, _ state: State, _ detail: String, fix: String = "") {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].state = state
        items[index].detail = detail
        items[index].fix = fix
    }
}

struct SetupView: View {
    @ObservedObject var check: SetupCheck
    @Environment(\.dismiss) private var dismiss
    @AppStorage("python") private var python = "python3"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Setup check").font(.title2.weight(.semibold))
                Spacer()
                if check.running { ProgressView().controlSize(.small) }
            }
            Text("What Researcher Pal needs from this Mac. Checking costs nothing: no run is started.")
                .font(.callout).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(check.items) { item in
                    HStack(alignment: .top, spacing: 10) {
                        icon(item.state).frame(width: 18).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.callout.weight(.medium))
                            if !item.detail.isEmpty {
                                Text(item.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            if !item.fix.isEmpty {
                                Text(item.fix).font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 7)
                    Divider()
                }
            }
            HStack {
                Button("Check again") { check.run(python: python) }.disabled(check.running)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear { if check.items.isEmpty { check.run(python: python) } }
    }

    @ViewBuilder private func icon(_ state: SetupCheck.State) -> some View {
        switch state {
        case .checking: ProgressView().controlSize(.small)
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }
}
