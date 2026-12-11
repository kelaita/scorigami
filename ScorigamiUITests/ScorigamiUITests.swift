//
//  ScorigamiUITests.swift
//  ScorigamiUITests
//
//  Created by Paul Kelaita on 10/19/22.
//

import XCTest

final class ScorigamiUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    func testLegendToolbarSwitchesModesWithoutShiftingHeatmap() {
        let app = XCUIApplication()
        app.launch()

        let mode = app.buttons["Heatmap mode"]
        let options = app.buttons["Options"]
        let reset = app.buttons["Reset"]
        let title = app.staticTexts["Winning Score"]
        let hint = app.staticTexts["Zoom in, then tap for score info"]
        XCTAssertTrue(mode.waitForExistence(timeout: 15))
        XCTAssertTrue(options.isHittable)
        XCTAssertTrue(reset.isHittable)
        XCTAssertEqual(mode.value as? String, "Frequency")
        XCTAssertLessThan(mode.frame.maxX, options.frame.minX)
        XCTAssertLessThan(options.frame.maxX, reset.frame.minX)
        XCTAssertEqual(mode.frame.midY, options.frame.midY, accuracy: 1)
        XCTAssertEqual(options.frame.midY, reset.frame.midY, accuracy: 1)

        let heatmapTop = title.frame.minY
        let heatmapBottom = hint.frame.minY
        mode.tap()
        app.buttons["Recency"].tap()
        XCTAssertEqual(mode.value as? String, "Recency")
        XCTAssertEqual(title.frame.minY, heatmapTop, accuracy: 1)
        XCTAssertEqual(hint.frame.minY, heatmapBottom, accuracy: 1)

        options.tap()
        XCTAssertTrue(app.staticTexts["Frequency Scale"].waitForExistence(timeout: 5))
    }

    func testOptionsOpensAboutScorigami() {
        let app = XCUIApplication()
        app.launch()

        let options = app.buttons["Options"]
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Live games"].isHittable)
        XCTAssertFalse(app.buttons["Info"].exists)

        options.tap()
        let about = app.buttons["About Scorigami"]
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        about.tap()

        let aboutBar = app.navigationBars["About Scorigami"]
        XCTAssertTrue(aboutBar.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["About Scorigami"].exists == false)
        aboutBar.buttons.firstMatch.tap()
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["About Scorigami"].exists)
    }

    func testScoreDetailsRemainsReadableAndDismissible() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["Winning Score"].waitForExistence(timeout: 15))
        let twenties = app.staticTexts.matching(identifier: "20").allElementsBoundByIndex.map(\.frame)
        let twentyX = try XCTUnwrap(twenties.min { $0.midY < $1.midY }).midX
        let twentyY = try XCTUnwrap(twenties.map(\.midY).max())
        let fifteenY = try XCTUnwrap(app.staticTexts.matching(identifier: "15").allElementsBoundByIndex
            .map(\.frame.midY).max())
        let seventeenY = fifteenY + (twentyY - fifteenY) * 0.4
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: twentyX - app.frame.minX, dy: seventeenY - app.frame.minY)).tap()

        let cell = app.staticTexts["20-17"]
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()

        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Most recent game:"].exists)
        XCTAssertTrue(app.links["View games"].exists || app.buttons["View games"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Charcoal score details"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        done.tap()
        XCTAssertTrue(cell.isHittable)
        XCTAssertFalse(done.exists)
    }

    #if DEBUG
    func testScorigamiWatchSheetAndAlertBanner() {
        let app = XCUIApplication()
        app.launchArguments += ["-liveAlertsEnabled", "YES"]
        app.launch()

        let live = app.buttons["Live games"]
        XCTAssertTrue(live.waitForExistence(timeout: 15))
        live.tap()
        XCTAssertTrue(app.navigationBars["Live NFL"].waitForExistence(timeout: 5))
        app.buttons["Simulate eight games"].tap()
        app.buttons["Done"].tap()

        let banner = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Simulation: Scorigami watch"))
            .firstMatch
        let target = app.buttons["Live score 22-11"]
        XCTAssertTrue(target.isHittable, "The Watch marker is visible in Q3")
        XCTAssertFalse(banner.exists, "No in-app alert before Q4")
        XCTAssertTrue(banner.waitForExistence(timeout: 12), "The current score can alert at the start of Q4")
        XCTAssertTrue(target.isHittable)
        target.tap()

        XCTAssertTrue(app.navigationBars["22-11"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Scorigami watch"].isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Charcoal Scorigami watch"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Done"].tap()
        XCTAssertTrue(target.isHittable)
    }
    #endif

    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            // This measures how long it takes to launch your application.
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }
}
