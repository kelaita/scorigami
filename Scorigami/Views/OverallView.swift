//
//  OverallView.swift
//  Scorigami
//
//  Created by Paul Kelaita on 11/15/22.
//

import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct OverallView: View {
  @EnvironmentObject var viewModel: ScorigamiViewModel
  let liveMarks: [LiveScore: LiveMark]
  let alertFocus: LiveScoreFocus?
  let onFocusHandled: (LiveScoreFocus) -> Void
  let onLiveScore: (LiveScore) -> Void

  @State private var selectedScore: ScoreDetails?

  @State private var zoomScale: CGFloat = 1.0
  @State private var lastZoomScale: CGFloat = 1.0
  @State private var panOffset: CGSize = .zero
  @State private var lastPanOffset: CGSize = .zero
  @GestureState private var isDragging = false
  @State private var isPinching = false
  @State private var touches = HeatmapTouchSequence<ObjectIdentifier>()
  @State private var pinchAnchorPoint: CGPoint = .zero
  @State private var panAnimationID: UUID?
  @State private var programmaticZoomTask: Task<Void, Never>?

  private let axisWidth: CGFloat = 32.0
  private let topAxisHeight: CGFloat = 30.0

  var body: some View {
    GeometryReader { geo in
      let cellSize = Devices.getFrameHeight()
      let highestWinningScore = viewModel.getHighestWinningScore()
      let highestLosingScore = viewModel.getHighestLosingScore()
      let boardWidth = CGFloat(highestWinningScore + 1) * cellSize
      let boardHeight = CGFloat(highestLosingScore + 1) * cellSize
      let boardScaledWidth = boardWidth * zoomScale
      let boardScaledHeight = boardHeight * zoomScale
      let plotWidth = max(0.0, geo.size.width - axisWidth)
      let plotHeight = max(0.0, geo.size.height - topAxisHeight)
      let pendingFocus = plotWidth > 0 && plotHeight > 0 ? alertFocus : nil
      let effectiveOffset = clampedOffset(offset: panOffset,
                                          scale: zoomScale,
                                          boardWidth: boardWidth,
                                          boardHeight: boardHeight,
                                          plotWidth: plotWidth,
                                          plotHeight: plotHeight)

      ZStack(alignment: .topLeading) {
        Text("Winning Score")
          .frame(width: geo.size.width, alignment: .center)
          .font(.system(size: 12))
          .foregroundColor(.white)
          .bold()
          .offset(x: 0, y: 0)

        TopAxisLabels(highestWinningScore: highestWinningScore,
                      cellSize: cellSize,
                      axisWidth: axisWidth,
                      topAxisHeight: topAxisHeight,
                      zoomScale: zoomScale,
                      panOffset: effectiveOffset,
                      viewportWidth: geo.size.width)

        LeftAxisLabels(highestLosingScore: highestLosingScore,
                       cellSize: cellSize,
                       axisWidth: axisWidth,
                       topAxisHeight: topAxisHeight,
                       zoomScale: zoomScale,
                       panOffset: effectiveOffset,
                       viewportHeight: geo.size.height)

        ZStack(alignment: .topLeading) {
          OverviewBoard(cellSize: cellSize,
                        zoomScale: zoomScale,
                        plotWidth: plotWidth,
                        plotHeight: plotHeight,
                        panOffset: effectiveOffset,
                        isViewportMoving: isDragging || isPinching || panAnimationID != nil || programmaticZoomTask != nil,
                        liveMarks: liveMarks,
                        onLiveScore: { score in
                          guard !touches.includesMultipleTouches else { return }
                          onLiveScore(score)
                        },
                        onSelect: { cell, winningScore, losingScore in
                          guard !touches.includesMultipleTouches else { return }
                          showScoreDetails(cell: cell,
                                           winningScore: winningScore,
                                           losingScore: losingScore,
                                           cellSize: cellSize,
                                           boardWidth: boardWidth,
                                           boardHeight: boardHeight,
                                           plotWidth: plotWidth,
                                           plotHeight: plotHeight)
                        })
            .environmentObject(viewModel)
            .frame(width: boardScaledWidth, height: boardScaledHeight, alignment: .topLeading)
            .offset(x: effectiveOffset.width, y: effectiveOffset.height)
        }
        .frame(width: plotWidth, height: plotHeight, alignment: .topLeading)
        .clipped()
        .offset(x: axisWidth, y: topAxisHeight)
        .contentShape(Rectangle())
        .overlay(
          PinchZoomCaptureView(
            touches: touches,
            onBegan: { location in
              isPinching = true
              pinchAnchorPoint = location
              lastZoomScale = zoomScale
              lastPanOffset = panOffset
            },
            onChanged: { magnification, location in
              let nextScale = clampedScale(lastZoomScale * magnification)
              let adjustedOffset = adjustedOffsetForScale(oldScale: lastZoomScale,
                                                          newScale: nextScale,
                                                          oldOffset: lastPanOffset,
                                                          focusPoint: pinchAnchorPoint == .zero ? location : pinchAnchorPoint)
              zoomScale = nextScale
              panOffset = clampedOffset(offset: adjustedOffset,
                                        scale: zoomScale,
                                        boardWidth: boardWidth,
                                        boardHeight: boardHeight,
                                        plotWidth: plotWidth,
                                        plotHeight: plotHeight)
            },
            onEnded: {
              lastZoomScale = zoomScale
              panOffset = clampedOffset(offset: panOffset,
                                        scale: zoomScale,
                                        boardWidth: boardWidth,
                                        boardHeight: boardHeight,
                                        plotWidth: plotWidth,
                                        plotHeight: plotHeight)
              lastPanOffset = panOffset
            },
            onReleased: {
              guard isPinching else { return }
              isPinching = false
              pinchAnchorPoint = .zero
            }
          )
        )
        .simultaneousGesture(dragGesture(boardWidth: boardWidth,
                                         boardHeight: boardHeight,
                                         plotWidth: plotWidth,
                                         plotHeight: plotHeight))
        .simultaneousGesture(tapGesture(boardWidth: boardWidth,
                                        boardHeight: boardHeight,
                                        plotWidth: plotWidth,
                                        plotHeight: plotHeight,
                                        cellSize: cellSize))
      }
      .onChange(of: geo.size) { _ in
        let adjusted = clampedOffset(offset: panOffset,
                                     scale: zoomScale,
                                     boardWidth: boardWidth,
                                     boardHeight: boardHeight,
                                     plotWidth: plotWidth,
                                     plotHeight: plotHeight)
        panOffset = adjusted
        lastPanOffset = adjusted
      }
      .onChange(of: viewModel.resetRequestID) { _ in
        resetToOverview(boardWidth: boardWidth,
                        boardHeight: boardHeight,
                        plotWidth: plotWidth,
                        plotHeight: plotHeight)
      }
      .task(id: pendingFocus?.id) {
        guard let focus = pendingFocus, !Task.isCancelled else { return }
        if focus.score.high <= highestWinningScore && focus.score.low <= highestLosingScore {
          selectedScore = nil
          _ = zoomToCellIfNeeded(winningScore: focus.score.high, losingScore: focus.score.low,
                                 cellSize: cellSize, boardWidth: boardWidth, boardHeight: boardHeight,
                                 plotWidth: plotWidth, plotHeight: plotHeight, recenter: true)
        }
        onFocusHandled(focus)
      }
      .background(.black)
    }
    .sheet(item: $selectedScore) { details in
      GameScoreSheet(details: details)
        .scorigamiSheetBackground()
        .presentationDetents([.height(380), .large])
        .presentationDragIndicator(.visible)
    }
  }

  private func dragGesture(boardWidth: CGFloat,
                           boardHeight: CGFloat,
                           plotWidth: CGFloat,
                           plotHeight: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 3, coordinateSpace: .local)
      .updating($isDragging) { _, isDragging, _ in
        isDragging = true
      }
      .onChanged { value in
        if isPinching || touches.includesMultipleTouches { return }
        let candidate = CGSize(width: lastPanOffset.width + value.translation.width,
                               height: lastPanOffset.height + value.translation.height)
        panOffset = clampedOffset(offset: candidate,
                                  scale: zoomScale,
                                  boardWidth: boardWidth,
                                  boardHeight: boardHeight,
                                  plotWidth: plotWidth,
                                  plotHeight: plotHeight)
      }
      .onEnded { value in
        if isPinching || touches.includesMultipleTouches {
          lastPanOffset = panOffset
          return
        }
        let coastMultiplier: CGFloat = 0.6
        let predictedDelta = CGSize(width: value.predictedEndTranslation.width - value.translation.width,
                                    height: value.predictedEndTranslation.height - value.translation.height)
        let target = CGSize(width: panOffset.width + predictedDelta.width * coastMultiplier,
                            height: panOffset.height + predictedDelta.height * coastMultiplier)
        let clampedTarget = clampedOffset(offset: target,
                                          scale: zoomScale,
                                          boardWidth: boardWidth,
                                          boardHeight: boardHeight,
                                          plotWidth: plotWidth,
                                          plotHeight: plotHeight)
        coast(to: clampedTarget)
        lastPanOffset = panOffset
      }
  }

  private func coast(to target: CGSize) {
    guard target != panOffset else { return }
    let animationID = UUID()
    panAnimationID = animationID
    let clearAnimation = {
      if panAnimationID == animationID {
        panAnimationID = nil
      }
    }
    let spring = Animation.interpolatingSpring(stiffness: 170, damping: 28)
    if #available(iOS 17.0, *) {
      withAnimation(spring, completionCriteria: .removed) {
        panOffset = target
      } completion: {
        clearAnimation()
      }
    } else {
      withAnimation(spring) {
        panOffset = target
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) {
        clearAnimation()
      }
    }
  }

  private func tapGesture(boardWidth: CGFloat,
                          boardHeight: CGFloat,
                          plotWidth: CGFloat,
                          plotHeight: CGFloat,
                          cellSize: CGFloat) -> some Gesture {
    SpatialTapGesture(coordinateSpace: .local)
      .onEnded { value in
        if !touches.includesMultipleTouches && zoomScale < 2.35 {
          zoomToTappedCell(at: value.location,
                           boardWidth: boardWidth,
                           boardHeight: boardHeight,
                           plotWidth: plotWidth,
                           plotHeight: plotHeight,
                           cellSize: cellSize)
        }
      }
  }

  private func adjustedOffsetForScale(oldScale: CGFloat,
                                      newScale: CGFloat,
                                      oldOffset: CGSize,
                                      focusPoint: CGPoint) -> CGSize {
    let contentX = (focusPoint.x - oldOffset.width) / max(oldScale, 0.001)
    let contentY = (focusPoint.y - oldOffset.height) / max(oldScale, 0.001)
    return CGSize(width: focusPoint.x - (contentX * newScale),
                  height: focusPoint.y - (contentY * newScale))
  }

  private func clampedScale(_ rawScale: CGFloat) -> CGFloat {
    min(9.0, max(1.0, rawScale))
  }

  private func clampedOffset(offset: CGSize,
                             scale: CGFloat,
                             boardWidth: CGFloat,
                             boardHeight: CGFloat,
                             plotWidth: CGFloat,
                             plotHeight: CGFloat) -> CGSize {
    let minX = min(0.0, plotWidth - (boardWidth * scale))
    let minY = min(0.0, plotHeight - (boardHeight * scale))
    let x = min(0.0, max(minX, offset.width))
    let y = min(0.0, max(minY, offset.height))
    return CGSize(width: x, height: y)
  }

  private func showScoreDetails(cell: ScorigamiViewModel.Cell,
                                winningScore: Int,
                                losingScore: Int,
                                cellSize: CGFloat,
                                boardWidth: CGFloat,
                                boardHeight: CGFloat,
                                plotWidth: CGFloat,
                                plotHeight: CGFloat) {
    let haptic = UIImpactFeedbackGenerator(style: .light)
    haptic.prepare()
    haptic.impactOccurred()

    let didAnimateZoom = zoomToCellIfNeeded(winningScore: winningScore,
                                            losingScore: losingScore,
                                            cellSize: cellSize,
                                            boardWidth: boardWidth,
                                            boardHeight: boardHeight,
                                            plotWidth: plotWidth,
                                            plotHeight: plotHeight)

    if didAnimateZoom {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
        selectedScore = ScoreDetails(cell: cell)
      }
    } else {
      selectedScore = ScoreDetails(cell: cell)
    }
  }

  private func zoomToTappedCell(at location: CGPoint,
                                boardWidth: CGFloat,
                                boardHeight: CGFloat,
                                plotWidth: CGFloat,
                                plotHeight: CGFloat,
                                cellSize: CGFloat) {
    // This gesture lives on a view that is visually shifted by the axis offsets.
    // Normalize back into plot-space before converting to board coordinates.
    let normalizedLocation = CGPoint(x: location.x - axisWidth,
                                     y: location.y - topAxisHeight)

    let scaledCell = cellSize * zoomScale
    if scaledCell <= 0 {
      return
    }
    let effectiveOffset = clampedOffset(offset: panOffset,
                                        scale: zoomScale,
                                        boardWidth: boardWidth,
                                        boardHeight: boardHeight,
                                        plotWidth: plotWidth,
                                        plotHeight: plotHeight)
    let xOnBoard = (normalizedLocation.x - effectiveOffset.width) / scaledCell
    let yOnBoard = (normalizedLocation.y - effectiveOffset.height) / scaledCell
    let winningScore = Int(floor(xOnBoard))
    let losingScore = Int(floor(yOnBoard))
    if winningScore < 0 || losingScore < 0 {
      return
    }
    if losingScore > viewModel.getHighestLosingScore() || winningScore > viewModel.getHighestWinningScore() {
      return
    }
    let row = viewModel.getGamesForLosingScore(losingScore: losingScore)
    if winningScore >= row.count {
      return
    }
    let cell = row[winningScore]
    if cell.label != "" && liveMarks[LiveScore(winningScore, losingScore)] == nil {
      let haptic = UIImpactFeedbackGenerator(style: .light)
      haptic.prepare()
      haptic.impactOccurred()
      _ = zoomToCellIfNeeded(winningScore: winningScore,
                             losingScore: losingScore,
                             cellSize: cellSize,
                             boardWidth: boardWidth,
                             boardHeight: boardHeight,
                             plotWidth: plotWidth,
                             plotHeight: plotHeight)
    }
  }

  private func zoomToCellIfNeeded(winningScore: Int,
                                  losingScore: Int,
                                  cellSize: CGFloat,
                                  boardWidth: CGFloat,
                                  boardHeight: CGFloat,
                                  plotWidth: CGFloat,
                                  plotHeight: CGFloat,
                                  recenter: Bool = false) -> Bool {
    let targetScale = clampedScale(9.0)
    if !recenter && zoomScale >= targetScale - 0.01 {
      return false
    }

    let targetCell = cellSize * targetScale
    let cellCenterX = CGFloat(winningScore) * targetCell + (targetCell / 2.0)
    let cellCenterY = CGFloat(losingScore) * targetCell + (targetCell / 2.0)
    let rawOffset = CGSize(width: (plotWidth / 2.0) - cellCenterX,
                           height: (plotHeight / 2.0) - cellCenterY)
    let clampedTargetOffset = clampedOffset(offset: rawOffset,
                                            scale: targetScale,
                                            boardWidth: boardWidth,
                                            boardHeight: boardHeight,
                                            plotWidth: plotWidth,
                                            plotHeight: plotHeight)
    animateZoomAndPan(toScale: targetScale,
                      toOffset: clampedTargetOffset)
    return true
  }

  private func animateZoomAndPan(toScale: CGFloat,
                                 toOffset: CGSize,
                                 duration: Double = 0.65) {
    let startScale = zoomScale
    let startOffset = panOffset
    programmaticZoomTask?.cancel()
    programmaticZoomTask = Task { @MainActor in
      let frameCount = 40
      for frame in 0...frameCount {
        if Task.isCancelled { return }
        let t = CGFloat(frame) / CGFloat(frameCount)
        let eased = t * t * (3.0 - (2.0 * t)) // smoothstep
        zoomScale = startScale + (toScale - startScale) * eased
        panOffset = CGSize(width: startOffset.width + (toOffset.width - startOffset.width) * eased,
                           height: startOffset.height + (toOffset.height - startOffset.height) * eased)
        if frame < frameCount {
          try? await Task.sleep(nanoseconds: UInt64((duration / Double(frameCount)) * 1_000_000_000))
        }
      }
      zoomScale = toScale
      panOffset = toOffset
      lastZoomScale = toScale
      lastPanOffset = toOffset
      programmaticZoomTask = nil
    }
  }

  private func resetToOverview(boardWidth: CGFloat,
                               boardHeight: CGFloat,
                               plotWidth: CGFloat,
                               plotHeight: CGFloat) {
    let targetScale: CGFloat = 1.0
    let targetOffset = clampedOffset(offset: .zero,
                                     scale: targetScale,
                                     boardWidth: boardWidth,
                                     boardHeight: boardHeight,
                                     plotWidth: plotWidth,
                                     plotHeight: plotHeight)
    if abs(zoomScale - targetScale) < 0.001 &&
        abs(panOffset.width - targetOffset.width) < 0.001 &&
        abs(panOffset.height - targetOffset.height) < 0.001 {
      return
    }
    animateZoomAndPan(toScale: targetScale,
                      toOffset: targetOffset,
                      duration: 0.55)
  }
}

struct ScoreDetails: Identifiable {
  let id = UUID()
  let score: String
  let occurrences: Int
  let gamesUrl: String
  let lastGame: String
  let plural: String

  init(cell: ScorigamiViewModel.Cell) {
    score = cell.label
    occurrences = cell.occurrences
    gamesUrl = cell.gamesUrl
    lastGame = cell.lastGame
    plural = cell.plural
  }
}

let scorigamiSheetCharcoal = Color(white: 0.12)

extension View {
  func scorigamiSheetBackground() -> some View {
    modifier(ScorigamiSheetBackground())
  }
}

private struct ScorigamiSheetBackground: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  func body(content: Content) -> some View {
    Group {
      if #available(iOS 16.4, *) {
        content.presentationBackground(scorigamiSheetCharcoal.opacity(reduceTransparency ? 1 : 0.96))
      } else {
        content.background(scorigamiSheetCharcoal.ignoresSafeArea())
      }
    }
    .preferredColorScheme(.dark)
  }
}

struct GameScoreSheet: View {
  let details: ScoreDetails
  @EnvironmentObject var viewModel: ScorigamiViewModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(details.score)
        .font(.system(size: 30, weight: .bold))
        .frame(maxWidth: .infinity, alignment: .center)
      if details.occurrences > 0 {
        if !viewModel.isRecencyFilterActive() {
          Text("This score has happened \(details.occurrences) time\(details.plural).")
            .font(.system(size: 17, weight: .semibold))
        }
        Text("Most recent game:")
          .font(.system(size: 14))
          .foregroundStyle(.white.opacity(0.72))
        Text(details.lastGame)
          .font(.system(size: 16))
          .lineLimit(2)
        if let url = URL(string: details.gamesUrl), !details.gamesUrl.isEmpty {
          Link(destination: url) {
            Text("View games")
              .multilineTextAlignment(.center)
              .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.borderedProminent)
          .padding(.top, 10)
        }
      } else {
        Text("SCORIGAMI!")
          .font(.system(size: 22, weight: .heavy))
          .foregroundColor(.orange)
        Text("No game has ever ended with this score...yet.")
          .font(.system(size: 17, weight: .semibold))
      }
      Spacer(minLength: 8)
      Button(action: {
        dismiss()
      }) {
        Text("Done")
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity, minHeight: 44)
      }
      .buttonStyle(.bordered)
    }
    .padding(.horizontal, 20)
    .padding(.top, 18)
    .padding(.bottom, 18)
  }
}

struct TopAxisLabels: View {
  let highestWinningScore: Int
  let cellSize: CGFloat
  let axisWidth: CGFloat
  let topAxisHeight: CGFloat
  let zoomScale: CGFloat
  let panOffset: CGSize
  let viewportWidth: CGFloat

  var body: some View {
    let ticks = winningTicks(maxScore: highestWinningScore)
    ZStack(alignment: .topLeading) {
      ForEach(ticks, id: \.self) { score in
        let scaledCell = cellSize * zoomScale
        let xCenter = axisWidth + panOffset.width + (CGFloat(score) * scaledCell) + (scaledCell / 2.0)
        if xCenter >= axisWidth - 26.0 && xCenter <= viewportWidth {
          Text(String(score))
            .font(.system(size: 10))
            .foregroundColor(.white)
            .position(x: xCenter, y: topAxisHeight - 9.0)
        }
      }
    }
  }

  private func winningTicks(maxScore: Int) -> [Int] {
    let step = zoomScale > 2.6 ? 1 : 5
    return Array(stride(from: 0, through: maxScore, by: step))
  }
}

struct LeftAxisLabels: View {
  let highestLosingScore: Int
  let cellSize: CGFloat
  let axisWidth: CGFloat
  let topAxisHeight: CGFloat
  let zoomScale: CGFloat
  let panOffset: CGSize
  let viewportHeight: CGFloat

  var body: some View {
    let ticks = losingTicks(maxScore: highestLosingScore)
    ZStack(alignment: .topLeading) {
      ForEach(ticks, id: \.self) { score in
        let scaledCell = cellSize * zoomScale
        let yCenter = topAxisHeight + panOffset.height + (CGFloat(score) * scaledCell) + (scaledCell / 2.0)
        if yCenter >= topAxisHeight - 6.0 && yCenter <= viewportHeight {
          Text(String(score))
            .font(.system(size: 10))
            .foregroundColor(.white)
            .frame(width: axisWidth, alignment: .center)
            .position(x: axisWidth / 2.0, y: yCenter)
        }
      }
    }
  }

  private func losingTicks(maxScore: Int) -> [Int] {
    let step = zoomScale > 2.6 ? 1 : 5
    return Array(stride(from: 0, through: maxScore, by: step))
  }
}

struct OverviewBoard: View {
  @EnvironmentObject var viewModel: ScorigamiViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase

  let cellSize: CGFloat
  let zoomScale: CGFloat
  let plotWidth: CGFloat
  let plotHeight: CGFloat
  let panOffset: CGSize
  let isViewportMoving: Bool
  let liveMarks: [LiveScore: LiveMark]
  let onLiveScore: (LiveScore) -> Void
  let onSelect: (ScorigamiViewModel.Cell, Int, Int) -> Void

  private enum AutoMapUpdate: Equatable {
    case deferred
    case ready(ClosedRange<Int>?)
  }

  var body: some View {
    let showLabels = zoomScale >= 2.35
    let scaledCell = cellSize * zoomScale
    let textSize = min(14.0, max(4.5, scaledCell * 0.24))
    let occurrenceTextSize = max(4.0, textSize * 0.72)
    let roundedCells = zoomScale >= 3.0
    let cellInset = roundedCells ? min(1.5, scaledCell * 0.08) : 0.25
    let cornerRadius = roundedCells ? min(4.0, scaledCell * 0.18) : 0.0
    let maxWinning = viewModel.getHighestWinningScore()
    let maxLosing = viewModel.getHighestLosingScore()
    let startCol = max(0, Int(floor(-panOffset.width / max(scaledCell, 0.001))))
    let endCol = min(maxWinning, Int(ceil((plotWidth - panOffset.width) / max(scaledCell, 0.001))))
    let startRow = max(0, Int(floor(-panOffset.height / max(scaledCell, 0.001))))
    let endRow = min(maxLosing, Int(ceil((plotHeight - panOffset.height) / max(scaledCell, 0.001))))
    let visibleMarks = liveMarks.filter { score, _ in
      score.high >= startCol && score.high <= endCol && score.low >= startRow && score.low <= endRow
    }
    let currentMarks = visibleMarks.filter { !$0.value.games.isEmpty }
    let autoMapUpdate: AutoMapUpdate = isViewportMoving ? .deferred : .ready(
      viewModel.isAutoMapEnabled
        ? visibleValueRange(scaledCell: scaledCell, inset: cellInset, maxWinning: maxWinning, maxLosing: maxLosing)
        : nil
    )

    ZStack(alignment: .topLeading) {
      Canvas { context, _ in
        for losingScore in 0...maxLosing {
          let row = viewModel.getGamesForLosingScore(losingScore: losingScore)
          for winningScore in 0..<row.count {
            let cell = row[winningScore]
            let color = resolvedFillColor(cell: cell)
            let rect = CGRect(x: CGFloat(winningScore) * scaledCell + cellInset,
                              y: CGFloat(losingScore) * scaledCell + cellInset,
                              width: max(0, scaledCell - (2.0 * cellInset)),
                              height: max(0, scaledCell - (2.0 * cellInset)))
            if cornerRadius > 0 {
              let rounded = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
              context.fill(rounded.path(in: rect), with: .color(color))
            } else {
              context.fill(Path(rect), with: .color(color))
            }
          }
        }
        for (score, mark) in visibleMarks {
          drawLiveMark(context, score: score, mark: mark, side: scaledCell, inset: cellInset)
        }
      }
      if showLabels && endCol >= startCol && endRow >= startRow {
        ForEach(startRow...endRow, id: \.self) { losingScore in
          let row = viewModel.getGamesForLosingScore(losingScore: losingScore)
          ForEach(startCol...min(endCol, row.count - 1), id: \.self) { winningScore in
            let cell = row[winningScore]
            if cell.label != "" {
              if detailText(for: cell) != nil {
                ZStack {
                  Text(cell.label)
                    .font(.system(size: textSize, weight: .bold))
                    .minimumScaleFactor(0.2)
                    .lineLimit(1)
                    .offset(y: -scaledCell * 0.08)
                  if let detail = detailText(for: cell) {
                    Text(detail)
                      .font(.system(size: occurrenceTextSize, weight: .semibold))
                      .minimumScaleFactor(0.1)
                      .lineLimit(1)
                      .allowsTightening(true)
                      .multilineTextAlignment(.trailing)
                      .frame(width: scaledCell * 0.78, alignment: .trailing)
                      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                      .padding(.trailing, max(1.0, scaledCell * 0.08))
                      .padding(.bottom, max(1.0, scaledCell * 0.06))
                  }
                }
                .foregroundColor(viewModel.getTextColor(cell: cell))
                .frame(width: scaledCell * 0.92, height: scaledCell * 0.88, alignment: .center)
                .position(x: CGFloat(winningScore) * scaledCell + (scaledCell / 2.0),
                  y: CGFloat(losingScore) * scaledCell + (scaledCell / 2.0))
                .onTapGesture {
                  onSelect(cell, winningScore, losingScore)
                }
              } else {
                Text(cell.label)
                  .font(.system(size: textSize, weight: .bold))
                  .minimumScaleFactor(0.2)
                  .lineLimit(1)
                  .offset(y: -scaledCell * 0.08)
                  .foregroundColor(viewModel.getTextColor(cell: cell))
                  .position(x: CGFloat(winningScore) * scaledCell + (scaledCell / 2.0),
                            y: CGFloat(losingScore) * scaledCell + (scaledCell / 2.0))
                  .onTapGesture {
                    onSelect(cell, winningScore, losingScore)
                  }
              }
            }
          }
        }
      }
      ForEach(Array(visibleMarks.keys), id: \.self) { score in
        Button {
          onLiveScore(score)
        } label: {
          Color.clear
            .frame(width: scaledCell, height: scaledCell)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Live score \(score.label)")
        .position(x: (CGFloat(score.high) + 0.5) * scaledCell, y: (CGFloat(score.low) + 0.5) * scaledCell)
      }
    }
    .drawingGroup(opaque: true)
    .background(.black)
    .overlay(alignment: .topLeading) {
      if !currentMarks.isEmpty {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || scenePhase != .active)) { timeline in
          let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
          let glow = reduceMotion ? 0.5 : (1 - cos(phase * 2 * .pi)) / 2
          let width = liveMarkWidth(side: scaledCell)
          ZStack(alignment: .topLeading) {
            ForEach(Array(currentMarks.keys), id: \.self) { score in
              if let mark = currentMarks[score] {
                Canvas { context, size in
                  var context = context
                  let cell = CGRect(origin: .zero, size: size)
                  if mark.games.count > 1 {
                    var mask = Path(cell)
                    mask.addEllipse(in: liveBadgeRect(in: cell))
                    context.clip(to: mask, style: FillStyle(eoFill: true))
                  }
                  let margin = cellInset + width / 2
                  let outline = cell.insetBy(dx: margin, dy: margin)
                  if mark.targets.isEmpty {
                    let depth = width * 0.8
                    context.stroke(Path(outline.insetBy(dx: depth, dy: depth)),
                                   with: .color(.cyan.opacity(0.15 + 0.55 * glow)), lineWidth: depth * 2)
                  }
                  context.stroke(Path(outline), with: .color(.white.opacity(0.65 * glow)), lineWidth: width)
                }
                .frame(width: scaledCell, height: scaledCell)
                .position(x: (CGFloat(score.high) + 0.5) * scaledCell,
                          y: (CGFloat(score.low) + 0.5) * scaledCell)
              }
            }
          }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
    }
    .onAppear { updateAutoMapRange(autoMapUpdate) }
    .onChange(of: autoMapUpdate) { updateAutoMapRange($0) }
  }

  private func drawLiveMark(_ context: GraphicsContext, score: LiveScore, mark: LiveMark,
                            side: CGFloat, inset: CGFloat) {
    let width = liveMarkWidth(side: side)
    let cell = CGRect(x: CGFloat(score.high) * side, y: CGFloat(score.low) * side, width: side, height: side)
    if !mark.games.isEmpty {
      let outline = Path(cell.insetBy(dx: inset + width / 2, dy: inset + width / 2))
      context.stroke(outline, with: .color(.black), lineWidth: width + 1)
      context.stroke(outline, with: .color(.cyan), lineWidth: width)
    }
    if !mark.targets.isEmpty {
      let margin = inset + width * (mark.games.isEmpty ? 0.5 : 1.7)
      let outline = Path(cell.insetBy(dx: margin, dy: margin))
      context.stroke(outline, with: .color(Color(red: 1, green: 0.78, blue: 0.3)),
                     style: StrokeStyle(lineWidth: width, dash: [width * 1.7, width * 1.4]))
    }
    if mark.games.count > 1 {
      let badge = liveBadgeRect(in: cell)
      context.fill(Path(ellipseIn: badge), with: .color(.cyan))
      context.draw(Text("\(mark.games.count)").font(.system(size: badge.width * 0.75, weight: .bold))
        .foregroundColor(.black), at: CGPoint(x: badge.midX, y: badge.midY))
    }
  }

  private func liveMarkWidth(side: CGFloat) -> CGFloat {
    max(0.8, min(2.5, side * 0.13))
  }

  private func liveBadgeRect(in cell: CGRect) -> CGRect {
    let side = min(15, cell.width * 0.82)
    return CGRect(x: cell.maxX - side, y: cell.minY, width: side, height: side)
  }

  private func visibleValueRange(scaledCell: CGFloat, inset: CGFloat,
                                 maxWinning: Int, maxLosing: Int) -> ClosedRange<Int>? {
    guard plotWidth > 0, plotHeight > 0, scaledCell > 0 else { return nil }
    let firstCol = max(0, Int(floor((inset - panOffset.width) / scaledCell)))
    let lastCol = min(maxWinning + 1, Int(ceil((plotWidth - panOffset.width - inset) / scaledCell)))
    let firstRow = max(0, Int(floor((inset - panOffset.height) / scaledCell)))
    let lastRow = min(maxLosing + 1, Int(ceil((plotHeight - panOffset.height - inset) / scaledCell)))
    guard firstCol < lastCol, firstRow < lastRow else { return nil }

    var minimum = Int.max
    var maximum = Int.min
    for rowIndex in firstRow..<lastRow {
      let row = viewModel.getGamesForLosingScore(losingScore: rowIndex)
      for colIndex in firstCol..<lastCol {
        guard let value = viewModel.autoMapValue(for: row[colIndex]) else { continue }
        minimum = min(minimum, value)
        maximum = max(maximum, value)
      }
    }
    return minimum <= maximum ? minimum...maximum : nil
  }

  private func updateAutoMapRange(_ update: AutoMapUpdate) {
    guard case .ready(let range) = update, viewModel.autoMapRange != range else { return }
    viewModel.autoMapRange = range
  }

  private func resolvedFillColor(cell: ScorigamiViewModel.Cell) -> Color {
    if cell.occurrences == 0 {
      return .black
    }

    let colorAndSat = viewModel.getColorAndSat(cell: cell)
    let baseColor = colorAndSat.0
    let sat = CGFloat(max(0.0, min(1.0, colorAndSat.1)))
    let baseUIColor = UIColor(baseColor)

    if viewModel.colorMapType == .redSpecturm && baseColor == .red {
      return viewModel.redSpectrumColor(at: Double(sat))
    }

    let uiColor = baseUIColor
    var hue: CGFloat = 0
    var saturation: CGFloat = 0
    var brightness: CGFloat = 0
    var alpha: CGFloat = 0

    if uiColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) {
      return Color(uiColor: UIColor(hue: hue,
                                    saturation: saturation * sat,
                                    brightness: brightness,
                                    alpha: alpha))
    }
    return baseColor
  }

  private func detailText(for cell: ScorigamiViewModel.Cell) -> String? {
    guard cell.occurrences > 0 else { return nil }
    if viewModel.gradientType == .recency {
      return "(\(viewModel.getMostRecentYear(gameDesc: cell.lastGame)))"
    }
    return "(\(cell.occurrences))"
  }
}

final class HeatmapTouchSequence<TouchID: Hashable> {
  private var active: Set<TouchID> = []
  private(set) var includesMultipleTouches = false
  var hasTouches: Bool { !active.isEmpty }

  func began(_ ids: Set<TouchID>) {
    if active.isEmpty { includesMultipleTouches = false }
    active.formUnion(ids)
    includesMultipleTouches = includesMultipleTouches || active.count > 1
  }

  @discardableResult
  func ended(_ ids: Set<TouchID>) -> Bool {
    let wasActive = hasTouches
    active.subtract(ids)
    // Keep the decision until a fresh touch begins: the last lift can still deliver a tap callback.
    return wasActive && !hasTouches
  }

  func cancel() -> Bool {
    ended(active)
  }
}

private final class HeatmapTouchObserver: UIGestureRecognizer {
  private let touches: HeatmapTouchSequence<ObjectIdentifier>
  var onReleased: (() -> Void)?

  init(touches: HeatmapTouchSequence<ObjectIdentifier>) {
    self.touches = touches
    super.init(target: nil, action: nil)
    cancelsTouchesInView = false
    delaysTouchesBegan = false
    delaysTouchesEnded = false
  }

  override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
  override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    self.touches.began(Set(touches.map(ObjectIdentifier.init)))
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    finish(touches)
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
    finish(touches)
  }

  override func reset() {
    super.reset()
    if touches.cancel() { onReleased?() }
  }

  private func finish(_ endedTouches: Set<UITouch>) {
    if touches.ended(Set(endedTouches.map(ObjectIdentifier.init))) {
      state = .failed
      onReleased?()
    }
  }
}

private struct PinchZoomCaptureView: UIViewRepresentable {
  let touches: HeatmapTouchSequence<ObjectIdentifier>
  var onBegan: (CGPoint) -> Void
  var onChanged: (CGFloat, CGPoint) -> Void
  var onEnded: () -> Void
  var onReleased: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(configuration: self)
  }

  func makeUIView(context: Context) -> UIView {
    let view = UIView(frame: .zero)
    view.backgroundColor = .clear
    view.isUserInteractionEnabled = false
    return view
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    let coordinator = context.coordinator
    coordinator.configuration = self
    DispatchQueue.main.async { [weak uiView, weak coordinator] in
      guard let host = uiView?.superview else { return }
      coordinator?.installIfNeeded(on: host)
    }
  }

  static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
    coordinator.uninstall()
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var configuration: PinchZoomCaptureView
    private var pinchRecognizer: UIPinchGestureRecognizer?
    private var touchObserver: HeatmapTouchObserver?
    private weak var installedGestureView: UIView?
    private weak var targetHostView: UIView?
    private var pinchActive = false

    init(configuration: PinchZoomCaptureView) {
      self.configuration = configuration
    }

    func installIfNeeded(on view: UIView) {
      let gestureView = view.window ?? view
      if installedGestureView === gestureView, targetHostView === view, pinchRecognizer != nil {
        return
      }
      uninstall()
      let observer = HeatmapTouchObserver(touches: configuration.touches)
      observer.onReleased = { [weak self] in
        guard let self, !self.pinchActive else { return }
        self.configuration.onReleased()
      }
      gestureView.addGestureRecognizer(observer)
      let recognizer = UIPinchGestureRecognizer(target: self,
                                                action: #selector(handlePinch(_:)))
      recognizer.cancelsTouchesInView = false
      recognizer.delegate = self
      gestureView.addGestureRecognizer(recognizer)
      touchObserver = observer
      pinchRecognizer = recognizer
      installedGestureView = gestureView
      targetHostView = view
    }

    func uninstall() {
      if let observer = touchObserver {
        observer.onReleased = nil
        installedGestureView?.removeGestureRecognizer(observer)
      }
      if let recognizer = pinchRecognizer {
        installedGestureView?.removeGestureRecognizer(recognizer)
      }
      touchObserver = nil
      pinchRecognizer = nil
      installedGestureView = nil
      targetHostView = nil
      pinchActive = false
    }

    @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
      guard let hostView = targetHostView else { return }
      let location = recognizer.location(in: hostView)
      switch recognizer.state {
      case .began:
        guard hostView.bounds.contains(location) else {
          pinchActive = false
          return
        }
        pinchActive = true
        configuration.onBegan(location)
      case .changed:
        guard pinchActive else { return }
        configuration.onChanged(recognizer.scale, location)
      case .ended, .cancelled, .failed:
        guard pinchActive else { return }
        pinchActive = false
        configuration.onEnded()
        if !configuration.touches.hasTouches { configuration.onReleased() }
      default:
        break
      }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
      true
    }
  }
}
