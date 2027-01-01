import Foundation
import UserNotifications
import AppKit

/// One finished run, kept so the next one can be estimated from what the last ones really cost.
struct RunRecord: Codable, Equatable {
    var label: String
    var model: String
    var pages: Int
    var costUSD: Double
    var seconds: Double
    var date: String
}

/// "About $1.20–$2.10 and 9–14 minutes", worked out from past runs of the same kind.
struct RunEstimate: Equatable {
    var lowUSD: Double
    var highUSD: Double
    var lowMinutes: Double
    var highMinutes: Double
    var basedOn: Int

    /// Past runs with the same label and model, scaled by page count. Nothing is assumed: with no such run there
    /// is no estimate, and the caller says so instead of showing a made-up number.
    static func from(history: [RunRecord], label: String, model: String, pages: Int) -> RunEstimate? {
        let similar = history.filter { $0.label == label && $0.model == model && $0.pages > 0 && $0.costUSD > 0 }
        guard !similar.isEmpty, pages > 0 else { return nil }
        let costPerPage = similar.map { $0.costUSD / Double($0.pages) }
        let secondsPerPage = similar.map { $0.seconds / Double($0.pages) }
        return RunEstimate(lowUSD: costPerPage.min()! * Double(pages), highUSD: costPerPage.max()! * Double(pages),
                           lowMinutes: secondsPerPage.min()! * Double(pages) / 60,
                           highMinutes: secondsPerPage.max()! * Double(pages) / 60, basedOn: similar.count)
    }

    var text: String {
        let money = lowUSD == highUSD || basedOn == 1
            ? String(format: "about $%.2f", highUSD) : String(format: "$%.2f–$%.2f", lowUSD, highUSD)
        let time = basedOn == 1 || Int(lowMinutes.rounded()) == Int(highMinutes.rounded())
            ? "about \(max(1, Int(highMinutes.rounded()))) min"
            : "\(max(1, Int(lowMinutes.rounded())))–\(max(1, Int(highMinutes.rounded()))) min"
        return "\(money) and \(time), going by your \(basedOn) earlier run\(basedOn == 1 ? "" : "s") on this model"
    }
}

/// Every conversation in the app: one runner per folder (a paper, a writing project, Career fit), so a run belongs
/// to the thing it is about and keeps going when you look at something else. Long unattended jobs (analyzing a
/// paper) wait in a queue and run one at a time; conversations you are part of start at once.
@MainActor
final class RunCenter: ObservableObject {
    struct Job: Identifiable {
        let id = UUID()
        let directory: URL
        let title: String
        let prompt: String
        let label: String
        let settings: ClaudeRunner.Settings
        let pages: Int
    }

    @Published private(set) var queue: [Job] = []
    @Published private(set) var history: [RunRecord] = []
    /// Folders with a run in progress, and those waiting for an answer to a permission request.
    @Published private(set) var running: Set<String> = []
    @Published private(set) var waiting: Set<String> = []

    /// Called when an unattended job finishes without failing, so the library can record what it built.
    var onJobFinished: ((URL) -> Void)?

    private var runners: [String: ClaudeRunner] = [:]
    /// The unattended job in progress, with its page count for the history.
    private var active: Job?

    init() {
        if let data = try? Data(contentsOf: AppPaths.runHistory),
           let saved = try? JSONDecoder().decode([RunRecord].self, from: data) {
            history = saved
        }
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    private func key(_ directory: URL) -> String { directory.standardizedFileURL.path }

    func runner(for directory: URL) -> ClaudeRunner {
        let key = key(directory)
        if let existing = runners[key] { return existing }
        let runner = ClaudeRunner(directory: directory)
        runner.onStateChange = { [weak self, weak runner] in
            guard let self, let runner else { return }
            Self.setMembership(&self.running, key, runner.isRunning)
            Self.setMembership(&self.waiting, key, !runner.permissionRequests.isEmpty)
        }
        runner.onFinish = { [weak self] summary in self?.finished(summary, in: directory) }
        runners[key] = runner
        return runner
    }

    private static func setMembership(_ set: inout Set<String>, _ key: String, _ member: Bool) {
        if member != set.contains(key) {
            if member { set.insert(key) } else { set.remove(key) }
        }
    }

    func isRunning(_ directory: URL) -> Bool { running.contains(key(directory)) }
    func isWaiting(_ directory: URL) -> Bool { waiting.contains(key(directory)) }
    func isQueued(_ directory: URL) -> Bool { queue.contains { key($0.directory) == key(directory) } }
    func position(inQueue directory: URL) -> Int? {
        queue.firstIndex { key($0.directory) == key(directory) }.map { $0 + 1 }
    }

    /// Adds an unattended job. It starts now if nothing unattended is running, otherwise when its turn comes.
    func enqueue(_ job: Job) {
        guard !isQueued(job.directory), active.map({ key($0.directory) != key(job.directory) }) ?? true else { return }
        queue.append(job)
        startNext()
    }

    func cancelQueued(_ directory: URL) {
        queue.removeAll { key($0.directory) == key(directory) }
    }

    private func startNext() {
        guard active == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        let runner = runner(for: job.directory)
        guard !runner.isRunning else {
            // The folder is busy with a conversation; try again when that turn ends.
            queue.insert(job, at: 0)
            return
        }
        active = job
        runner.start(prompt: job.prompt, label: job.label, settings: job.settings)
    }

    private func finished(_ summary: ClaudeRunner.Summary, in directory: URL) {
        let wasJob = active.map { key($0.directory) == key(directory) } ?? false
        if wasJob, let job = active {
            active = nil
            if !summary.failed {
                record(RunRecord(label: job.label, model: summary.model, pages: job.pages, costUSD: summary.costUSD,
                                 seconds: summary.seconds, date: Day.string()))
                onJobFinished?(directory)
            }
            if !summary.stopped {
                notify(title: summary.failed ? "\(job.label) didn't finish" : "\(job.label): done",
                       body: job.title)
            }
        }
        startNext()
    }

    private func record(_ run: RunRecord) {
        history.append(run)
        if history.count > 200 { history.removeFirst(history.count - 200) }
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? FileManager.default.createDirectory(at: AppPaths.home, withIntermediateDirectories: true)
        try? data.write(to: AppPaths.runHistory, options: .atomic)
    }

    func estimate(label: String, model: String, pages: Int) -> RunEstimate? {
        RunEstimate.from(history: history, label: label, model: model, pages: pages)
    }

    /// A banner when the app isn't in front (needs the built .app; `swift run` has no bundle to notify from).
    private func notify(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
