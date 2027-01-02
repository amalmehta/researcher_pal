import XCTest
import SwiftUI
import WebKit
@testable import ResearcherPal

/// Opens each main screen in a window that is never shown and checks its panes: every web page, editor and list
/// has real size and sits inside the window. These are the breaks that unit tests can't see and that did happen
/// (a page left at its old width and clipped; instructions laid out at zero size).
///
/// The screens read a small library made for the test: RESEARCHER_PAL_HOME points at it, and
/// RESEARCHER_PAL_SKILLS at an empty folder so no script is run.
@MainActor
final class LayoutTests: XCTestCase {
    private static var home: URL!
    private var library: Library!
    private var center: RunCenter!

    override class func setUp() {
        super.setUp()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rp-layout-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("papers"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("no-skills"), withIntermediateDirectories: true)
        setenv("RESEARCHER_PAL_HOME", root.path, 1)
        setenv("RESEARCHER_PAL_SKILLS", root.appendingPathComponent("no-skills").path, 1)
        home = root
    }

    override class func tearDown() {
        try? FileManager.default.removeItem(at: home)
        super.tearDown()
    }

    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipIf(NSScreen.screens.isEmpty, "No display to lay a window out on.")
        let papers = Self.home.appendingPathComponent("papers")
        _ = makePaper(in: papers, slug: "demo", exercises: 3, progress: [:])
        _ = makePaper(in: papers, slug: "other", exercises: 1, progress: [:])
        let graph = papers.appendingPathComponent("demo/concept_graph.md").path
        try """
        # Knowledge graph

        ## Topics

        | Topic | Status | Field | Papers | Evidence | Updated |
        |---|---|---|---|---|---|
        | `softmax`: Softmax | learned | Machine learning | [Demo paper](\(graph)#softmax) | exercise 01 passed | 2027-01-01 |
        """.write(to: AppPaths.knowledgeGraph, atomically: true, encoding: .utf8)
        library = Library()
        center = RunCenter()
    }

    /// Lays `view` out in a window of `size` and gives it a moment to settle.
    private func host<V: View>(_ view: V, size: NSSize = NSSize(width: 1180, height: 760)) -> NSWindow {
        let root = view.environmentObject(library).environmentObject(center).frame(width: size.width, height: size.height)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.orderBack(nil)
        addTeardownBlock { @MainActor in window.close() }
        for _ in 0..<12 {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return window
    }

    private func descendants<T: NSView>(of type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return view.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + descendants(of: type, in: $0) }
    }

    /// Every pane of the given kind is at least `minimum` in size and inside the window.
    private func assertPanes<T: NSView>(_ type: T.Type, in window: NSWindow, atLeast count: Int, minimum: NSSize = NSSize(width: 180, height: 120),
                                        file: StaticString = #filePath, line: UInt = #line) {
        let panes = descendants(of: type, in: window.contentView).filter { !$0.isHiddenOrHasHiddenAncestor }
        XCTAssertGreaterThanOrEqual(panes.count, count, "expected \(count) \(type) pane(s)", file: file, line: line)
        let bounds = window.contentView!.bounds.insetBy(dx: -1, dy: -1)
        for pane in panes {
            let frame = pane.convert(pane.bounds, to: nil)
            XCTAssertGreaterThanOrEqual(frame.width, minimum.width, "\(type) is too narrow: \(frame)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.height, minimum.height, "\(type) is too short: \(frame)", file: file, line: line)
            XCTAssertTrue(bounds.contains(frame), "\(type) runs outside the window: \(frame) in \(bounds)", file: file, line: line)
        }
    }

    private var demo: Paper { library.papers.first { $0.slug == "demo" }! }

    func testThePaperOverviewFillsItsPane() {
        let window = host(PaperView(paper: demo, runner: center.runner(for: demo.directory)))
        assertPanes(WKWebView.self, in: window, atLeast: 1)
    }

    func testTheConceptMapFillsItsPane() {
        let window = host(PaperView(paper: demo, runner: center.runner(for: demo.directory), start: PaperDestination(tab: .map)))
        assertPanes(WKWebView.self, in: window, atLeast: 1, minimum: NSSize(width: 600, height: 300))
    }

    func testTheExercisesShowTheListTheInstructionsAndTheEditorTogether() {
        let window = host(PaperView(paper: demo, runner: center.runner(for: demo.directory),
                                    start: PaperDestination(tab: .exercises, exercise: demo.exercises[1])))
        assertPanes(WKWebView.self, in: window, atLeast: 1, minimum: NSSize(width: 250, height: 300))
        assertPanes(NSTextView.self, in: window, atLeast: 1, minimum: NSSize(width: 250, height: 150))
        assertPanes(NSTableView.self, in: window, atLeast: 1, minimum: NSSize(width: 150, height: 150))
        // Opening an untouched exercise keeps its clean copy.
        XCTAssertTrue(ExerciseRedo.hasStarter(demo.exercises[1]))
    }

    func testTheExercisesStillFitInANarrowWindow() {
        let window = host(PaperView(paper: demo, runner: center.runner(for: demo.directory), start: PaperDestination(tab: .exercises)),
                          size: NSSize(width: 820, height: 560))
        assertPanes(WKWebView.self, in: window, atLeast: 1, minimum: NSSize(width: 150, height: 200))
        assertPanes(NSTextView.self, in: window, atLeast: 1, minimum: NSSize(width: 150, height: 100))
    }

    func testTheKnowledgeGraphShowsItsTopicsAndDetail() {
        let window = host(KnowledgeGraphView(open: { _ in }))
        assertPanes(NSTableView.self, in: window, atLeast: 1, minimum: NSSize(width: 200, height: 200))
    }

    func testAReviewCardShowsItsQuestionAndAPlaceToAnswer() {
        let window = host(ReviewView(open: { _ in }))
        assertPanes(WKWebView.self, in: window, atLeast: 1, minimum: NSSize(width: 600, height: 250))
        assertPanes(NSTextView.self, in: window, atLeast: 1, minimum: NSSize(width: 600, height: 60))
    }

    func testTodayAndSearchLayOutWithoutOverflow() {
        // Today draws its own cards (no AppKit panes to measure): it must lay out, and have something to offer.
        let today = host(TodayView(openReview: {}, open: { _, _ in }))
        XCTAssertEqual(today.contentView?.frame.size, NSSize(width: 1180, height: 760))
        let plan = TodayView.Plan.make(papers: library.papers, dueTopics: 1, states: [:], today: Day.string())
        XCTAssertEqual(plan.notStarted.count + plan.inProgress.count, 2)
        let search = host(SearchResultsView(query: "softmax", open: { _, _ in }))
        assertPanes(NSTableView.self, in: search, atLeast: 1, minimum: NSSize(width: 600, height: 300))
    }

    func testAComparisonShowsItsPage() throws {
        let folder = AppPaths.comparisons.appendingPathComponent("demo__other", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let comparison = Comparison(directory: folder, title: "Demo vs Other", first: demo.directory, second: demo.directory)
        try "# Demo vs Other\n\n## What each claims\n\n\(Comparison.placeholder)\n".write(to: comparison.page, atomically: true, encoding: .utf8)
        let window = host(CompareView(comparison: comparison, runner: center.runner(for: folder)))
        assertPanes(WKWebView.self, in: window, atLeast: 1, minimum: NSSize(width: 600, height: 300))
    }
}
