import XCTest

@MainActor
final class ZanachkaUITests: XCTestCase {
    func testTabsInEnglish() {
        assertTabs(language: "en", tabs: ["Overview", "Upcoming", "Savings", "Search"])
    }

    func testTabsInUkrainian() {
        assertTabs(language: "uk", tabs: ["Огляд", "Попереду", "Заощадження", "Пошук"])
    }

    /// `-fixtures` skips onboarding and uses sample data.
    private func assertTabs(language: String, tabs: [String]) {
        let app = XCUIApplication()
        app.launchArguments = ["-fixtures", "-AppleLanguages", "(\(language))"]
        app.launch()

        XCTAssertTrue(app.tabBars.buttons[tabs[0]].waitForExistence(timeout: 10))
        for tab in tabs.dropFirst() {
            XCTAssertTrue(app.tabBars.buttons[tab].exists, tab)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "tabs-\(language)"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
