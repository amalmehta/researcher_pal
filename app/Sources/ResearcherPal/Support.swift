import Foundation

/// Where everything lives. RESEARCHER_PAL_HOME points the app at another library (a copy to try things on);
/// RESEARCHER_PAL_SKILLS at skills that aren't installed in ~/.claude/skills yet (a checkout being worked on).
enum AppPaths {
    static var home: URL {
        if let custom = ProcessInfo.processInfo.environment["RESEARCHER_PAL_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("researcher-pal", isDirectory: true)
    }

    static var skills: URL {
        if let custom = ProcessInfo.processInfo.environment["RESEARCHER_PAL_SKILLS"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/skills", isDirectory: true)
    }

    static func script(_ name: String, skill: String = "researcher-pal") -> URL {
        skills.appendingPathComponent(skill).appendingPathComponent("scripts").appendingPathComponent(name)
    }

    static var knowledgeGraph: URL { home.appendingPathComponent("knowledge_graph.md") }
    static var writing: URL { home.appendingPathComponent("writing", isDirectory: true) }
    static var review: URL { home.appendingPathComponent("review.json") }
    static var runHistory: URL { home.appendingPathComponent(".rp-runs.json") }
}

/// Runs a command in a login shell, so `python3`, `claude` and `tectonic` are the ones Terminal finds.
enum Shell {
    static func quote(_ argument: String) -> String {
        "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The environment a child needs to find the same library and skills as the app.
    static var inherited: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["RESEARCHER_PAL_HOME"] = AppPaths.home.path
        return env
    }

    /// `done` is called on the main queue with the exit status (-1 if it couldn't start, -2 if it timed out) and
    /// everything the command printed. Returns the process so a caller can stop it.
    @discardableResult
    static func run(_ command: String, in directory: URL? = nil, timeout: TimeInterval = 120,
                    done: @escaping (Int32, String) -> Void) -> Process {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = ["-lc", command]
        task.currentDirectoryURL = directory
        task.environment = inherited
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = FileHandle.nullDevice

        // Read as it arrives: a command that prints more than the pipe holds would otherwise block forever.
        let lock = NSLock()
        var collected = Data()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil; return }
            lock.lock(); collected.append(chunk); lock.unlock()
        }
        var timedOut = false
        let timer = DispatchWorkItem { [weak task] in
            guard let task, task.isRunning else { return }
            timedOut = true
            task.terminate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timer)
        task.terminationHandler = { finished in
            timer.cancel()
            // Whatever is still in the pipe after exit.
            let rest = pipe.fileHandleForReading.readDataToEndOfFile()
            pipe.fileHandleForReading.readabilityHandler = nil
            lock.lock(); collected.append(rest); let output = String(decoding: collected, as: UTF8.self); lock.unlock()
            let status = finished.terminationStatus
            DispatchQueue.main.async { done(timedOut ? -2 : status, output) }
        }
        do {
            try task.run()
        } catch {
            timer.cancel()
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { done(-1, "Could not start: \(error.localizedDescription)") }
        }
        return task
    }
}

extension ISO8601DateFormatter {
    static let utc: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

/// Calendar days as "YYYY-MM-DD", the form the knowledge graph and the review schedule use.
enum Day {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func string(_ date: Date = Date()) -> String { formatter.string(from: date) }
    static func date(_ string: String) -> Date? { formatter.date(from: string) }
    static func adding(_ days: Int, to day: String) -> String {
        let start = date(day) ?? Date()
        return string(Calendar(identifier: .gregorian).date(byAdding: .day, value: days, to: start) ?? start)
    }
}
