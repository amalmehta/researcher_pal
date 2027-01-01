import SwiftUI
import WebKit

/// Shows a local file: an animation as-is, or a Markdown file rendered to HTML next to it. The page reloads when
/// its file changes on disk (keeping the scroll position), reports the text the reader selects, and reports a
/// click on a citation ("§3.2.1, Eq. (1)") so the app can show that place in the paper.
struct WebPane: NSViewRepresentable {
    let fileURL: URL?
    let readAccess: URL
    /// Changes when something in the library changed on disk; only then is the file's date looked at again.
    var revision = 0
    var onSelect: ((String) -> Void)?
    var onCite: ((String) -> Void)?

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.add(WeakHandler(context.coordinator), name: "rp")
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.bridge, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        context.coordinator.pane = self
        context.coordinator.load(fileURL, in: view, readAccess: readAccess)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.pane = self
        if coordinator.shown != fileURL {
            coordinator.load(fileURL, in: view, readAccess: readAccess)
        } else if coordinator.revision != revision {
            coordinator.revision = revision
            // Same file: reload only if it was rewritten since it was shown.
            if let fileURL, Self.modified(fileURL) != coordinator.stamp {
                view.evaluateJavaScript("window.scrollY") { value, _ in
                    coordinator.restoreScroll = value as? Double ?? 0
                    coordinator.load(fileURL, in: view, readAccess: readAccess)
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var pane: WebPane?
        var shown: URL?
        var stamp: Date?
        var revision = 0
        var restoreScroll: Double = 0

        func load(_ fileURL: URL?, in view: WKWebView, readAccess: URL) {
            shown = fileURL
            revision = pane?.revision ?? revision
            guard let fileURL else {
                view.loadHTMLString(WebPane.placeholder, baseURL: nil)
                return
            }
            stamp = WebPane.modified(fileURL)
            if fileURL.pathExtension == "md" {
                guard let rendered = try? WebPane.renderMarkdown(at: fileURL) else {
                    view.loadHTMLString(WebPane.placeholder, baseURL: nil)
                    return
                }
                view.loadFileURL(rendered, allowingReadAccessTo: readAccess)
            } else {
                view.loadFileURL(fileURL, allowingReadAccessTo: readAccess)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if restoreScroll > 0 {
                webView.evaluateJavaScript("window.scrollTo(0, \(restoreScroll))")
                restoreScroll = 0
            }
        }

        /// Web links open in the browser. A link to another Markdown file (an exercise's "concept entry" link)
        /// opens that file rendered, at the same heading, instead of as raw text.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url else {
                decisionHandler(.allow)
                return
            }
            if url.scheme == "http" || url.scheme == "https" || url.scheme == "mailto" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
            } else if url.isFileURL, url.pathExtension == "md", let pane {
                decisionHandler(.cancel)
                var plain = URLComponents(url: url, resolvingAgainstBaseURL: false)
                let fragment = plain?.fragment
                plain?.fragment = nil
                guard let file = plain?.url, let rendered = try? WebPane.renderMarkdown(at: file) else { return }
                var target = URLComponents(url: rendered, resolvingAgainstBaseURL: false)
                target?.fragment = fragment
                webView.loadFileURL(target?.url ?? rendered, allowingReadAccessTo: pane.readAccess)
            } else {
                decisionHandler(.allow)
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let text = body["text"] as? String else { return }
            switch body["type"] as? String {
            case "selection": pane?.onSelect?(text)
            case "cite": pane?.onCite?(text)
            default: break
            }
        }
    }

    /// The content controller keeps its handler alive, and the handler (the coordinator) is kept by the view; a
    /// weak link in between lets both go when the pane does.
    final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }

    /// Runs in every page: tells the app what is selected (after the selection settles) and which citation was
    /// clicked.
    static let bridge = """
    (function () {
      const post = m => { try { window.webkit.messageHandlers.rp.postMessage(m); } catch (e) {} };
      let timer;
      document.addEventListener("selectionchange", () => {
        clearTimeout(timer);
        timer = setTimeout(() => post({ type: "selection", text: String(window.getSelection()).trim().slice(0, 2000) }), 250);
      });
      document.addEventListener("click", e => {
        const cite = e.target.closest && e.target.closest("[data-cite]");
        if (cite) { e.preventDefault(); post({ type: "cite", text: cite.dataset.cite }); }
      });
    })();
    """

    /// Writes a sibling HTML file so relative images, diagrams and links keep working.
    static func renderMarkdown(at url: URL) throws -> URL {
        let markdown = try String(contentsOf: url, encoding: .utf8)
        let html = DocumentPage.html(documents: [markdown], title: url.deletingPathExtension().lastPathComponent)
        let name = url.deletingPathExtension().lastPathComponent
        let out = url.deletingLastPathComponent()
            .appendingPathComponent((name.hasPrefix(".rp-") ? name : ".rp-" + name) + ".html")
        // Leave an identical page alone: rewriting it would look like a change to the folder.
        if (try? String(contentsOf: out, encoding: .utf8)) != html {
            try html.write(to: out, atomically: true, encoding: .utf8)
        }
        return out
    }

    static let placeholder = """
    <meta name="color-scheme" content="light dark"><body style="margin:0;color:#8a9099;font:14px -apple-system;\
    display:flex;align-items:center;justify-content:center;height:100vh">Nothing to show yet.</body>
    """
}

/// Markdown that isn't a file of its own (a review card, a generated overview): written beside the library as a
/// hidden page, then shown like any other.
enum ScratchPage {
    static func write(_ markdown: String, named name: String, in directory: URL) -> URL? {
        let out = directory.appendingPathComponent(".rp-\(name).md")
        if (try? String(contentsOf: out, encoding: .utf8)) != markdown {
            guard (try? markdown.write(to: out, atomically: true, encoding: .utf8)) != nil else { return nil }
        }
        return out
    }
}
