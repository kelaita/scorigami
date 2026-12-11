import SwiftUI

struct LiveGamesView: View {
  @ObservedObject var scoreboard: LiveScoreboard
  let selection: LiveSelection
  let isUnseen: (LiveScore) -> Bool
  @Binding var alertsEnabled: Bool
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var push: PushNotifications

  var body: some View {
    NavigationStack {
      List {
        switch selection {
        case .all:
          scoreboardContent
        case .cell(let score):
          cellContent(score)
        }
      }
      .scrollContentBackground(.hidden)
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
  }

  private var title: String {
    switch selection {
    case .all: return "Live NFL"
    case .cell(let score): return score.label
    }
  }

  @ViewBuilder
  private var scoreboardContent: some View {
    Section {
      if !scoreboard.isDemo && scoreboard.feedUnavailable {
        Text("Live scores are unavailable.")
      } else if scoreboard.isDemo && scoreboard.activeCount == 0 {
        Text("Simulation complete.")
      } else if !scoreboard.isDemo && scoreboard.updatedAt == nil {
        Text("Checking for live games...")
      } else if scoreboard.activeCount == 0 {
        Text("No live games right now. Check back during an NFL game to follow it on the heatmap.")
      } else {
        Text(scoreboard.activeCount == 1 ? "1 game in progress" : "\(scoreboard.activeCount) games in progress")
          .font(.subheadline.weight(.semibold))
      }
      Toggle("In-app alerts", isOn: $alertsEnabled)
      Text("In the fourth quarter or overtime, alert at each new score that's one play away from a Scorigami.")
        .font(.footnote)
        .foregroundStyle(.secondary)
      if push.isAvailable && !scoreboard.isDemo {
        Toggle("Push alerts", isOn: Binding(get: { push.isEnabled }, set: push.setEnabled))
          .disabled(push.isUpdating)
        Text(push.message ?? "Up to one notification per game in the fourth quarter or overtime, even when Scorigami isn't open.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      ForEach(scoreboard.games) { game in
        gameRow(game)
      }
    } header: {
      Text(scoreboard.isDemo ? "Simulation - fictional scores" : "Scoreboard")
    } footer: {
      if let updatedAt = scoreboard.updatedAt, !scoreboard.isDemo {
        Text("Updated \(updatedAt.formatted(date: .omitted, time: .shortened))")
      }
      if scoreboard.activeCount > 0 {
        Text("Pulsing cyan: current score. Dotted gold: Scorigami within one scoring sequence.")
      }
    }
    #if DEBUG
    Section {
      if scoreboard.isDemo {
        if scoreboard.demoGamesFinished() {
          Button("Replay eight games") { scoreboard.startDemo() }
        } else {
          Button(scoreboard.demoPaused ? "Resume simulation" : "Pause simulation") {
            scoreboard.toggleDemoPause()
          }
        }
        Button("Stop simulation") { scoreboard.stopDemo() }
      } else {
        Button("Simulate eight games") { scoreboard.startDemo() }
      }
    } header: {
      Text("Simulation")
    }
    #endif
  }

  @ViewBuilder
  private func cellContent(_ score: LiveScore) -> some View {
    if scoreboard.isDemo {
      Text("Simulation - fictional scores").foregroundStyle(.secondary)
    }
    if let mark = scoreboard.marks(isUnseen: isUnseen)[score] {
      if !mark.games.isEmpty {
        Section("Current score") { ForEach(mark.games) { gameRow($0) } }
      }
      if !mark.targets.isEmpty {
        Section("Scorigami watch") {
          ForEach(mark.targets) { target in
            VStack(alignment: .leading, spacing: 4) {
              Text(target.game.matchup).font(.headline)
              Text("\(target.team): \(target.play) away").foregroundStyle(.secondary)
            }
          }
        }
      }
    } else {
      Text("No live games are tracking this score now.")
    }
  }

  private func gameRow(_ game: LiveGame) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(game.matchup).font(.headline)
      Text(game.status).font(.subheadline).foregroundStyle(.secondary)
      if !game.final && isUnseen(game.score) {
        Text("Scorigami if it ends now").font(.subheadline.weight(.semibold))
      }
    }
  }
}
