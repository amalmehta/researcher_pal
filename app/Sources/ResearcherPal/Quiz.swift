import SwiftUI
import WebKit

/// The before-and-after quiz: the same questions taken cold and again after the exercises, so there is a number
/// for what studying the paper changed. Questions are in quiz/questions.json; the answers stay with the hidden
/// solutions (.solutions/quiz.json) and are shown only after the second attempt.
struct Quiz {
    struct Question: Codable, Equatable {
        var id: String
        var concept: String?
        var question: String
        var options: [String]
        var source: String?
    }

    struct Answer: Codable, Equatable {
        var correct: Int
        var why: String?
    }

    struct Attempt: Codable, Equatable {
        var when: String
        /// "before" for the first attempt, "after" for every later one.
        var kind: String
        var answers: [String: Int]
        var score: Int
        var total: Int
    }

    private struct QuestionsFile: Codable { var paper: String?; var questions: [Question] }
    private struct AnswersFile: Codable { var answers: [String: Answer] }
    private struct ResultsFile: Codable { var attempts: [Attempt] }

    var questions: [Question]
    var answers: [String: Answer]
    var attempts: [Attempt]

    static func questionsURL(in paper: URL) -> URL { paper.appendingPathComponent("quiz/questions.json") }
    static func answersURL(in paper: URL) -> URL { paper.appendingPathComponent(".solutions/quiz.json") }
    static func resultsURL(in paper: URL) -> URL { paper.appendingPathComponent("quiz/results.json") }

    static func load(in paper: URL) -> Quiz? {
        let decoder = JSONDecoder()
        guard let data = try? Data(contentsOf: questionsURL(in: paper)),
              let file = try? decoder.decode(QuestionsFile.self, from: data), !file.questions.isEmpty else { return nil }
        let answers = (try? Data(contentsOf: answersURL(in: paper))).flatMap { try? decoder.decode(AnswersFile.self, from: $0) }
        let results = (try? Data(contentsOf: resultsURL(in: paper))).flatMap { try? decoder.decode(ResultsFile.self, from: $0) }
        return Quiz(questions: file.questions, answers: answers?.answers ?? [:], attempts: results?.attempts ?? [])
    }

    /// Marks a set of answers. A question left blank, or one with no recorded answer, counts as wrong.
    func grade(_ chosen: [String: Int], at date: Date = Date()) -> Attempt {
        let score = questions.filter { question in
            guard let pick = chosen[question.id], let answer = answers[question.id] else { return false }
            return pick == answer.correct
        }.count
        return Attempt(when: ISO8601DateFormatter.utc.string(from: date), kind: attempts.isEmpty ? "before" : "after",
                       answers: chosen, score: score, total: questions.count)
    }

    mutating func record(_ attempt: Attempt, in paper: URL) {
        attempts.append(attempt)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(ResultsFile(attempts: attempts)) else { return }
        try? FileManager.default.createDirectory(at: Self.resultsURL(in: paper).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.resultsURL(in: paper), options: .atomic)
    }

    var before: Attempt? { attempts.first { $0.kind == "before" } }
    var latestAfter: Attempt? { attempts.last { $0.kind == "after" } }

    /// The page for one state of the quiz. `review` shows a finished attempt: after the "before" attempt only the
    /// score (telling which were right would teach the test); after an "after" attempt, every answer and why.
    func page(review: Attempt?) -> String {
        var payload: [String: Any] = [
            "questions": questions.map { ["id": $0.id, "question": $0.question, "options": $0.options, "source": $0.source ?? ""] },
        ]
        if let review {
            payload["chosen"] = review.answers
            if review.kind == "after" {
                payload["answers"] = answers.mapValues { ["correct": $0.correct, "why": $0.why ?? ""] as [String: Any] }
            }
        }
        let json = (try? JSONSerialization.data(withJSONObject: payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return Self.template.replacingOccurrences(of: "/*DATA*/{}", with: json)
    }

    private static let template = #"""
    <!doctype html><html><head><meta charset="utf-8">
    <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.css">
    <script src="https://cdn.jsdelivr.net/npm/marked@12.0.2/marked.min.js"></script>
    <script src="https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.js"></script>
    <style>
      :root { color-scheme: light dark; --ink: #1d1f23; --dim: #646b75; --line: #e4e6ea; --card: #f6f7f9;
              --accent: #2563eb; --good: #15803d; --good-bg: #e2f5e8; --bad: #b42318; --bad-bg: #fdecea; }
      @media (prefers-color-scheme: dark) { :root { --ink: #ece8df; --dim: #9aa1a9; --line: #2a2f37; --card: #171a1f;
              --accent: #58c4dd; --good: #83c167; --good-bg: #142a1d; --bad: #fc8b80; --bad-bg: #3a1d1b; } }
      body { margin: 0; color: var(--ink); background: transparent; font: 15px/1.55 -apple-system, BlinkMacSystemFont, sans-serif; }
      main { max-width: 720px; margin: 0 auto; padding: 22px 28px 60px; }
      .q { border-top: 1px solid var(--line); padding: 18px 0 8px; }
      .q:first-child { border-top: 0; }
      .n { font-size: 11px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: var(--dim); }
      .text > :first-child { margin-top: 4px; }
      label { display: flex; gap: 10px; align-items: flex-start; padding: 8px 11px; margin: 6px 0; border: 1px solid var(--line);
              border-radius: 8px; cursor: pointer; }
      label:hover { background: var(--card); }
      label p { margin: 0; }
      input { margin-top: 4px; accent-color: var(--accent); }
      .review label { cursor: default; } .review label:hover { background: none; }
      label.right { border-color: var(--good); background: var(--good-bg); }
      label.wrong { border-color: var(--bad); background: var(--bad-bg); }
      .why { color: var(--dim); font-size: 13.5px; margin: 6px 0 0; }
      .src { color: var(--dim); font-size: 12px; }
      button { font: inherit; font-weight: 600; color: white; background: var(--accent); border: 0; border-radius: 8px;
               padding: 9px 18px; margin-top: 18px; cursor: pointer; }
      button:disabled { opacity: .45; cursor: default; }
      .left { color: var(--dim); margin-left: 12px; font-size: 13px; }
      code { font: 12.5px ui-monospace, Menlo, monospace; background: var(--card); border-radius: 4px; padding: 1px 5px; }
    </style></head><body><main id="out"></main>
    <script>
      const DATA = /*DATA*/{};
      const out = document.getElementById("out");
      const esc = s => String(s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
      function render(text) {
        const math = [];
        const keep = (t, d) => "@@M" + (math.push([t, d]) - 1) + "@@";
        const src = String(text).replace(/\$\$([\s\S]+?)\$\$/g, (m, t) => keep(t, true))
                                .replace(/(?<![\w$\\])\$([^$\n]+?)\$(?![\w$])/g, (m, t) => keep(t, false));
        const html = window.marked ? marked.parse(src, { mangle: false, headerIds: false }) : "<p>" + esc(src) + "</p>";
        return html.replace(/@@M(\d+)@@/g, (m, i) => {
          const [tex, display] = math[+i];
          if (!window.katex) return esc(tex);
          try { return katex.renderToString(tex, { displayMode: display, throwOnError: false }); } catch (e) { return esc(tex); }
        });
      }
      const review = DATA.chosen !== undefined;
      const graded = DATA.answers !== undefined;
      out.className = review ? "review" : "";
      out.innerHTML = DATA.questions.map((q, i) => {
        const key = graded && DATA.answers[q.id];
        const options = q.options.map((o, j) => {
          const picked = review && DATA.chosen[q.id] === j;
          const cls = key ? (j === key.correct ? "right" : picked ? "wrong" : "") : "";
          return '<label class="' + cls + '"><input type="radio" name="' + esc(q.id) + '" value="' + j + '"' +
            (picked ? " checked" : "") + (review ? " disabled" : "") + "><div>" + render(o) + "</div></label>";
        }).join("");
        return '<section class="q"><div class="n">Question ' + (i + 1) + " of " + DATA.questions.length + "</div>" +
          '<div class="text">' + render(q.question) + "</div>" + options +
          (key && key.why ? '<div class="why">' + render(key.why) + "</div>" : "") +
          (graded && q.source ? '<div class="src">' + esc(q.source) + "</div>" : "") + "</section>";
      }).join("") + (review ? "" : '<button id="go" disabled>Submit</button><span class="left" id="left"></span>');
      if (!review) {
        const go = document.getElementById("go"), left = document.getElementById("left");
        const chosen = () => Object.fromEntries([...document.querySelectorAll("input:checked")].map(i => [i.name, +i.value]));
        const update = () => {
          const n = DATA.questions.length - Object.keys(chosen()).length;
          go.disabled = n > 0;
          left.textContent = n > 0 ? n + " left. Guess if you aren't sure: a blank counts as wrong." : "";
        };
        document.addEventListener("change", update);
        update();
        go.addEventListener("click", () => window.webkit.messageHandlers.quiz.postMessage(chosen()));
      }
    </script></body></html>
    """#
}

/// The quiz page in a web view; submitting hands the chosen options back to the app.
private struct QuizPage: NSViewRepresentable {
    let html: String
    let submit: ([String: Int]) -> Void

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(WebPane.WeakHandler(context.coordinator), name: "quiz")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        context.coordinator.shown = html
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.submit = submit
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        view.loadHTMLString(html, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator(submit) }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var submit: ([String: Int]) -> Void
        var shown = ""
        init(_ submit: @escaping ([String: Int]) -> Void) { self.submit = submit }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            submit(body.compactMapValues { ($0 as? NSNumber)?.intValue })
        }
    }
}

struct QuizView: View {
    let paper: Paper
    /// Asks the assistant to write a quiz for a paper that doesn't have one.
    let make: () -> Void
    let busy: Bool

    @EnvironmentObject private var library: Library
    @State private var taking = false
    @State private var shownAttempt: Quiz.Attempt?

    var body: some View {
        _ = library.revision
        return Group {
            if let quiz = Quiz.load(in: paper.directory) {
                loaded(quiz)
            } else {
                ContentUnavailableView {
                    Label("No quiz yet", systemImage: "questionmark.bubble")
                } description: {
                    Text("Ten or so questions on what matters in the paper. Take them before you start and again at the end, and you get a number for what you learned.")
                } actions: {
                    Button("Make a quiz") { make() }.disabled(busy || !paper.isLearned)
                }
            }
        }
    }

    private func loaded(_ quiz: Quiz) -> some View {
        let review = taking ? nil : (shownAttempt ?? quiz.attempts.last)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(quiz)).font(.headline)
                    Text(detail(quiz, review: review)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if taking {
                    Button("Cancel") { taking = false }
                } else if !quiz.attempts.isEmpty {
                    Button(quiz.latestAfter == nil ? "Take it again" : "Retake") { taking = true; shownAttempt = nil }
                        .help(quiz.latestAfter == nil ? "Best after the exercises: this is the “after” score" : "")
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
            Divider()
            if quiz.answers.isEmpty {
                ContentUnavailableView("This quiz has no answer key", systemImage: "exclamationmark.triangle",
                                       description: Text("Its answers (.solutions/quiz.json) are missing, so it can't be marked. Ask the tutor to rebuild the quiz."))
            } else {
                QuizPage(html: quiz.page(review: review)) { chosen in
                    var quiz = quiz
                    let attempt = quiz.grade(chosen)
                    quiz.record(attempt, in: paper.directory)
                    taking = false
                    shownAttempt = attempt
                }
                .id(taking ? "taking" : (review?.when ?? "first"))
            }
        }
        .onAppear { if quiz.attempts.isEmpty { taking = true } }
    }

    private func headline(_ quiz: Quiz) -> String {
        switch (quiz.before, quiz.latestAfter) {
        case (nil, _): return "Before you start"
        case (let before?, nil): return "Before: \(before.score) of \(before.total)"
        case (let before?, let after?):
            let gain = after.score - before.score
            return "Before \(before.score) of \(before.total) → after \(after.score) of \(after.total)" + (gain > 0 ? "  (+\(gain))" : "")
        }
    }

    private func detail(_ quiz: Quiz, review: Quiz.Attempt?) -> String {
        if quiz.attempts.isEmpty {
            return "Take it cold, guessing where you have to. You'll see only your score; the answers come after the second attempt."
        }
        if taking { return "Same questions as before. This time the answers and the reasons are shown." }
        if review?.kind == "before" {
            return "Which ones you got right stays hidden for now, so the second attempt measures what you learned, not what you remember of this page."
        }
        return "Green is the right answer; red is what you chose when it differed."
    }
}
