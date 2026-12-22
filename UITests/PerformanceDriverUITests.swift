import XCTest

/// Drives `-fixtures` for Instruments runs; skipped unless `ZANACHKA_PERF` names a phase.
/// Run with `TEST_RUNNER_ZANACHKA_PERF=launch|hitches|idle|scroll|overview|rosette|navigate xcodebuild test-without-building ...` while xctrace attaches.
@MainActor
final class PerformanceDriverUITests: XCTestCase {
    private let phase = ProcessInfo.processInfo.environment["ZANACHKA_PERF"] ?? ""
    private let app = XCUIApplication()
    /// Navigation bars after each tap, so a run shows which screens it reached.
    private var reached: [String] = []

    func testDrive() throws {
        try XCTSkipIf(phase.isEmpty, "Instruments driver only")
        if phase == "launch" {
            app.launchArguments = ["-fixtures"]
            measure(metrics: [XCTApplicationLaunchMetric()]) { app.launch() }
            return
        }
        if phase == "hitches" {
            app.launchArguments = ["-fixtures"]
            app.launch()
            let all = app.buttons["All payments"]
            XCTAssertTrue(app.tabBars.buttons["Overview"].waitForExistence(timeout: 15))
            scrollTo(all)
            all.tap()
            let list = app.collectionViews.firstMatch
            measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric]) {
                list.swipeUp(velocity: .fast)
                list.swipeDown(velocity: .fast)
            }
            return
        }
        app.launchArguments = ["-fixtures", "-AppleLanguages", "(en)"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Overview"].waitForExistence(timeout: 15))
        // Time for xctrace to attach before anything moves.
        pause(10)
        switch phase {
        case "idle": idle()
        case "scroll": scroll()
        case "overview": overview()
        case "rosette": rosette()
        default: navigate(rounds: 4)
        }
        print("PERF reached:", reached.joined(separator: " | "))
        // Time for `leaks` and `footprint` on the settled process.
        pause(phase == "navigate" ? 30 : 3)
    }

    /// Each tab left alone for 8 s, so its idle CPU stands apart in the trace.
    private func idle() {
        for tab in ["Overview", "Upcoming", "Savings", "Search", "Overview"] {
            app.tabBars.buttons[tab].tap()
            pause(8)
        }
    }

    /// Overview itself (rosette, recap, review cards, categories, chart), flicked down and back up.
    private func overview() {
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        for _ in 0..<4 {
            for _ in 0..<4 { list.swipeUp(velocity: .fast) }
            for _ in 0..<4 { list.swipeDown(velocity: .fast) }
        }
    }

    /// Short drags at the top of Overview, so the rosette stays on screen the whole time.
    private func rosette() {
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let low = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let high = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        for _ in 0..<12 {
            low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .fast, thenHoldForDuration: 0.3)
            high.press(forDuration: 0.05, thenDragTo: low, withVelocity: .fast, thenHoldForDuration: 0.3)
        }
    }

    /// The month's full day list, flicked down and back up.
    private func scroll() {
        let all = app.buttons["All payments"]
        scrollTo(all)
        all.tap()
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        for _ in 0..<3 {
            for _ in 0..<6 { list.swipeUp(velocity: .fast) }
            for _ in 0..<6 { list.swipeDown(velocity: .fast) }
        }
    }

    /// Receipts, category pages, sheets, month swipes and trips to the background, repeated.
    private func navigate(rounds: Int) {
        for _ in 0..<rounds {
            app.tabBars.buttons["Overview"].tap()
            let list = app.collectionViews.firstMatch
            for _ in 0..<3 { drag(list, from: 0.3, to: 0.9) }

            // Month swipes on the rosette header: one month back, then forward again.
            let header = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
            header.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.22)))
            pause(1.5)
            header.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.22)))
            pause(1.5)

            // Category list, one category, back twice.
            scrollTo(topCategories)
            open(topCategories)
            open(app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Groceries'")).firstMatch)
            toRoot()

            // A receipt from the latest payments.
            let row = app.collectionViews.firstMatch.buttons
                .matching(NSPredicate(format: "label CONTAINS '₴' AND NOT (label BEGINSWITH 'Transport,')")).firstMatch
            scrollTo(row)
            open(row)
            reached.append("receipt: \(app.navigationBars["Receipt"].exists)")
            close("Close")

            // The add-purchase and Settings sheets.
            app.buttons["Add purchase"].firstMatch.tap()
            close("Cancel")
            app.buttons["Settings"].firstMatch.tap()
            close("Close")

            // Other tabs, then the background and back, which covers and restores the content.
            for tab in ["Upcoming", "Savings", "Search"] { app.tabBars.buttons[tab].tap() }
            XCUIDevice.shared.press(.home)
            pause(1)
            app.activate()
            _ = app.tabBars.firstMatch.waitForExistence(timeout: 5)
        }
    }

    /// The Categories row reads its top categories; the fixtures' top two are Transport and Groceries.
    private var topCategories: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Transport,' AND label CONTAINS 'Groceries'")).firstMatch
    }

    private func scrollTo(_ element: XCUIElement) {
        let list = app.collectionViews.firstMatch
        for _ in 0..<10 {
            // Clear of the navigation bar and the tab bar, which overlap the list.
            let frame = element.exists ? element.frame : .null
            if !frame.isNull, frame.minY > 180, frame.maxY < list.frame.maxY - 110 { break }
            let up = !(element.exists && frame.minY <= 180)
            drag(list, from: up ? 0.8 : 0.3, to: up ? 0.3 : 0.8)
        }
        // A tap on a list still gliding only stops it.
        pause(2)
    }

    /// Taps once the screen is still, the way a person would.
    private func open(_ element: XCUIElement) {
        guard element.waitForExistence(timeout: 3) else { return }
        pause(1)
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        pause(1.5)
        reached.append(app.navigationBars.allElementsBoundByIndex.map(\.identifier).joined(separator: "/"))
    }

    /// Scrolls along the right edge, outside the Review cards, which take vertical drags as swipes.
    private func drag(_ list: XCUIElement, from: CGFloat, to: CGFloat) {
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: from))
            .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: to)))
    }

    private func close(_ label: String) {
        let button = app.buttons[label].firstMatch
        if button.waitForExistence(timeout: 3) { button.tap() }
        pause(0.8)
    }

    /// Pops Overview to its first page, as tapping its selected tab does.
    private func toRoot() {
        for _ in 0..<3 where app.navigationBars.buttons["BackButton"].exists {
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
            pause(1)
        }
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
