import SwiftUI

struct LiveScore: Hashable {
  let high: Int
  let low: Int

  init(_ first: Int, _ second: Int) {
    high = max(first, second)
    low = min(first, second)
  }

  var label: String { "\(high)-\(low)" }

  init?(alertHigh: String?, alertLow: String?) {
    guard let high = alertHigh.flatMap(Int.init), let low = alertLow.flatMap(Int.init),
          (0...158).contains(high), (0...high).contains(low) else { return nil }
    self.init(high, low)
  }
}

struct LiveScoreFocus: Equatable {
  let id = UUID()
  let score: LiveScore
}

struct LiveGame: Decodable, Identifiable {
  let id: String
  let away: String
  let home: String
  var awayScore: Int
  var homeScore: Int
  var status: String
  var final: Bool
  var isLateGame: Bool? = nil

  var score: LiveScore { LiveScore(awayScore, homeScore) }
  var matchup: String { "\(away) \(awayScore) at \(home) \(homeScore)" }
  var canSendWatchAlert: Bool { !final && isLateGame == true }
}

struct LiveTarget: Identifiable {
  let game: LiveGame
  let team: String
  let play: String
  let points: Int
  var id: String { "\(game.id)-\(team)-\(points)" }
}

struct LiveMark {
  var games: [LiveGame] = []
  var targets: [LiveTarget] = []
}

struct LiveWatchAlert: Identifiable {
  let score: LiveScore
  let target: LiveTarget
  let isDemo: Bool

  var id: String { "\(target.game.id):\(target.game.awayScore):\(target.game.homeScore)" }
  var title: String { isDemo ? "Simulation: Scorigami watch" : "Scorigami watch" }
  var detail: String { "\(target.game.matchup)\n\(target.team): \(target.play) away from \(score.label)" }

  static func candidates(in marks: [LiveScore: LiveMark], isDemo: Bool) -> [Self] {
    let sorted = marks.flatMap { score, mark in
      mark.targets.compactMap { target -> Self? in
        guard target.game.canSendWatchAlert else { return nil }
        return Self(score: score, target: target, isDemo: isDemo)
      }
    }.sorted { lhs, rhs in
      (lhs.target.points, lhs.target.game.id, lhs.score.high, lhs.score.low, lhs.target.team) <
        (rhs.target.points, rhs.target.game.id, rhs.score.high, rhs.score.low, rhs.target.team)
    }
    var seen: Set<String> = []
    return sorted.filter { seen.insert($0.id).inserted }
  }
}

enum LiveSelection: Identifiable {
  case all
  case cell(LiveScore)

  var id: String {
    switch self {
    case .all: return "live"
    case .cell(let score): return score.label
    }
  }
}

@MainActor
final class LiveScoreboard: ObservableObject {
  @Published private(set) var games: [LiveGame] = []
  @Published private(set) var isDemo = false
  @Published private(set) var demoPaused = false
  @Published private(set) var demoRunID = 0
  @Published private(set) var updatedAt: Date?
  @Published private(set) var feedUnavailable = false

  private var demoStep = 0
  private static let feedURL = URL(string: "https://pomace.net/scorigami-live.json")!

  private struct Snapshot: Decodable {
    let updatedAt: Double
    let games: [LiveGame]
  }

  var activeCount: Int { games.reduce(0) { $0 + ($1.final ? 0 : 1) } }

  func run() async {
    while !Task.isCancelled {
      if !isDemo {
        await refresh()
      }
      let interval: UInt64 = isDemo ? 7 : (activeCount > 0 ? 30 : 120)
      do {
        try await Task.sleep(nanoseconds: interval * 1_000_000_000)
      } catch {
        return
      }
      if isDemo && !demoPaused && activeCount > 0 {
        games = Self.demoGames(step: demoStep)
        demoStep += 1
      }
    }
  }

  #if DEBUG
  func startDemo() {
    demoRunID += 1
    isDemo = true
    demoPaused = false
    demoStep = 1
    games = Self.demoGames(step: 0)
  }
  #endif

  func stopDemo() {
    games = []
    updatedAt = nil
    feedUnavailable = false
    isDemo = false
  }

  func toggleDemoPause() {
    demoPaused.toggle()
  }

  private func refresh() async {
    do {
      let request = URLRequest(url: Self.feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
      let (data, response) = try await URLSession.shared.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
      let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
      try Task.checkCancellation()
      guard !isDemo else { return }
      let timestamp = Date(timeIntervalSince1970: snapshot.updatedAt)
      guard abs(timestamp.timeIntervalSinceNow) <= 180 else { throw URLError(.resourceUnavailable) }
      games = snapshot.games.filter { (0...150).contains($0.homeScore) && (0...150).contains($0.awayScore) }
      updatedAt = timestamp
      feedUnavailable = false
    } catch {
      guard !Task.isCancelled, !isDemo else { return }
      feedUnavailable = true
      games = []
      updatedAt = nil
    }
  }

  func marks(isUnseen: (LiveScore) -> Bool) -> [LiveScore: LiveMark] {
    var result: [LiveScore: LiveMark] = [:]
    let finals = Set(games.filter(\.final).map(\.score))
    let plays = [(2, "a safety"), (3, "a field goal"), (6, "a touchdown with no conversion"),
                 (7, "a touchdown and extra point"), (8, "a touchdown and two-point conversion")]
    for game in games where !game.final {
      result[game.score, default: LiveMark()].games.append(game)
      for (points, play) in plays {
        for (team, score) in [(game.away, LiveScore(game.awayScore + points, game.homeScore)),
                              (game.home, LiveScore(game.awayScore, game.homeScore + points))] {
          if isUnseen(score) && !finals.contains(score) {
            result[score, default: LiveMark()].targets.append(
              LiveTarget(game: game, team: team, play: play, points: points)
            )
          }
        }
      }
    }
    return result
  }

  func demoGamesFinished() -> Bool {
    isDemo && activeCount == 0
  }

  private static func demoGames(step: Int) -> [LiveGame] {
    let teams = [("Bills", "Dolphins", 19, 11), ("Ravens", "Bengals", 19, 11),
                 ("Bears", "Packers", 14, 17), ("Texans", "Colts", 13, 8),
                 ("49ers", "Seahawks", 24, 20), ("Lions", "Vikings", 10, 10),
                 ("Chiefs", "Broncos", 17, 15), ("Eagles", "Cowboys", 27, 24)]
    // The first Q4 snapshot keeps the Q3 scores so the replay shows the alert cutoff.
    let scoringStep = max(0, step - 1)
    let isLateGame = step > 0
    return teams.enumerated().map { index, team in
      let final = scoringStep >= 13 + index
      let fieldGoal = scoringStep >= index + 1 ? 3 : 0
      let touchdown = scoringStep >= index + 5 ? 7 : 0
      let extraFieldGoal = scoringStep >= index + 9 ? 3 : 0
      let quarter = isLateGame ? "Q4" : "Q3"
      return LiveGame(id: "demo-\(index)", away: team.0, home: team.1,
                      awayScore: team.2 + fieldGoal + extraFieldGoal,
                      homeScore: team.3 + touchdown, status: final ? "Final" : quarter, final: final,
                      isLateGame: isLateGame && !final)
    }
  }
}
