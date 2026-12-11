//
//  ScorigamiTests.swift
//  ScorigamiTests
//
//  Created by Paul Kelaita on 10/19/22.
//

import XCTest
@testable import Scorigami

final class ScorigamiTests: XCTestCase {

    func testNotificationParsesOnlyValidScoreCoordinates() {
        XCTAssertEqual(LiveScore(alertHigh: "22", alertLow: "11"), LiveScore(22, 11))
        XCTAssertNil(LiveScore(alertHigh: "11", alertLow: "22"))
        XCTAssertNil(LiveScore(alertHigh: nil, alertLow: "11"))
        XCTAssertNil(LiveScore(alertHigh: "159", alertLow: "0"))
    }

    func testLiveAlertsIncludeEveryGameAndChooseClosestTarget() {
        let game = LiveGame(id: "1", away: "Bills", home: "Dolphins", awayScore: 19, homeScore: 11,
                            status: "Q4", final: false, isLateGame: true)
        let other = LiveGame(id: "2", away: "Ravens", home: "Bengals", awayScore: 19, homeScore: 11,
                             status: "OT", final: false, isLateGame: true)
        let safety = LiveScore(19, 13)
        let marks = [
            safety: LiveMark(targets: [LiveTarget(game: game, team: "Dolphins", play: "a safety", points: 2)]),
            LiveScore(22, 11): LiveMark(targets: [LiveTarget(game: game, team: "Bills", play: "a field goal", points: 3)]),
            LiveScore(21, 11): LiveMark(targets: [LiveTarget(game: other, team: "Ravens", play: "a safety", points: 2)]),
        ]
        let alerts = LiveWatchAlert.candidates(in: marks, isDemo: false)
        XCTAssertEqual(alerts.map(\.id), ["1:19:11", "2:19:11"])
        XCTAssertEqual(alerts.first?.score, safety)
        XCTAssertEqual(alerts.first?.target.team, "Dolphins")
    }

    func testInAppAlertIdentityChangesWithScoreNotGameClock() {
        var game = LiveGame(id: "1", away: "Bills", home: "Dolphins", awayScore: 19, homeScore: 11,
                            status: "Q3", final: false)
        func alert(for game: LiveGame) -> LiveWatchAlert {
            LiveWatchAlert(score: LiveScore(game.awayScore + 3, game.homeScore),
                           target: LiveTarget(game: game, team: game.away, play: "a field goal", points: 3),
                           isDemo: false)
        }
        let initial = alert(for: game)
        func candidates(for alert: LiveWatchAlert) -> [LiveWatchAlert] {
            LiveWatchAlert.candidates(in: [alert.score: LiveMark(targets: [alert.target])], isDemo: false)
        }
        XCTAssertTrue(candidates(for: initial).isEmpty)
        game.status = "Q4"
        game.isLateGame = true
        XCTAssertEqual(candidates(for: alert(for: game)).map(\.id), [initial.id])
        game.awayScore += 3
        XCTAssertNotEqual(alert(for: game).id, initial.id)
        game.final = true
        XCTAssertTrue(candidates(for: alert(for: game)).isEmpty)
    }

    func testOlderLiveFeedWithoutLateGameFlagDecodesWithoutEnablingAlerts() throws {
        let data = Data(#"{"id":"1","away":"Bills","home":"Dolphins","awayScore":19,"homeScore":11,"status":"Q4","final":false}"#.utf8)
        let game = try JSONDecoder().decode(LiveGame.self, from: data)
        XCTAssertEqual(game.score, LiveScore(19, 11))
        XCTAssertFalse(game.canSendWatchAlert)
    }

    func testPinchRemainsIneligibleForTapUntilFreshTouch() {
        let touches = HeatmapTouchSequence<Int>()
        touches.began([1])
        XCTAssertFalse(touches.includesMultipleTouches)

        touches.began([2])
        XCTAssertTrue(touches.includesMultipleTouches)
        XCTAssertFalse(touches.ended([1]))
        XCTAssertTrue(touches.hasTouches)
        XCTAssertTrue(touches.includesMultipleTouches)

        XCTAssertTrue(touches.ended([2]))
        XCTAssertFalse(touches.hasTouches)
        XCTAssertTrue(touches.includesMultipleTouches, "A tap callback from the last lift must still be blocked")

        touches.began([3])
        XCTAssertFalse(touches.includesMultipleTouches)
        XCTAssertTrue(touches.ended([3]))
        XCTAssertFalse(touches.includesMultipleTouches)
    }

    func testSecondFingerReturningDoesNotStartFreshSequence() {
        let touches = HeatmapTouchSequence<Int>()
        touches.began([1, 2])
        XCTAssertFalse(touches.ended([2]))
        touches.began([3])
        XCTAssertTrue(touches.includesMultipleTouches)
        XCTAssertTrue(touches.cancel())
        XCTAssertTrue(touches.includesMultipleTouches)
        touches.began([4])
        XCTAssertFalse(touches.includesMultipleTouches)
    }

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // This is an example of a functional test case.
        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // Any test you write for XCTest can be annotated as throws and async.
        // Mark your test throws to produce an unexpected failure when your test encounters an uncaught error.
        // Mark your test async to allow awaiting for asynchronous code to complete. Check the results with assertions afterwards.
    }

    func testPerformanceExample() throws {
        // This is an example of a performance test case.
        self.measure {
            // Put the code you want to measure the time of here.
        }
    }

}
