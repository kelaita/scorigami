//
//  ContentView.swift
//  Scorigami
//
//  Created by Paul Kelaita on 10/19/22.
//

import SwiftUI
import UIKit

private let bottomControlFontSize: CGFloat = 12
private let bottomControlFontWeight: Font.Weight = .semibold
private let bottomControlFont: Font = .system(size: bottomControlFontSize,
                                              weight: bottomControlFontWeight)
private let bottomControlIconSize: CGFloat = 18
private let rightControlTrailing: CGFloat = 14
private let rightIconBox: CGFloat = 18
private let legendCaptionFont: Font = .system(size: 12, weight: .regular)
private let legendLeadingPadding: CGFloat = 20
private let legendMinLabelWidth: CGFloat = 46
private let legendItemSpacing: CGFloat = 2
private let legendBarLeading = legendLeadingPadding + legendMinLabelWidth + legendItemSpacing
private let mapToolbarHeight: CGFloat = 44

struct ContentView: View {
  
  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject private var push: PushNotifications
  @StateObject var viewModel: ScorigamiViewModel  = ScorigamiViewModel()
  @StateObject private var live = LiveScoreboard()
  @State private var liveSelection: LiveSelection?
  @State private var showingAbout = false
  @State private var alertFocus: LiveScoreFocus?
  @AppStorage("liveAlertsEnabled") private var alertsEnabled = false
  @AppStorage("alertedLiveScores") private var alertedLiveScores = ""
  @State private var alertedDemoGameIDs: Set<String> = []
  @State private var visibleLiveAlertID: String?
  @State private var isHeatmapVisible = false
  
  var body: some View {
    let marks = live.marks(isUnseen: viewModel.isUnseenLiveScore)
    let watchAlerts = alertsEnabled && isHeatmapVisible && liveSelection == nil && scenePhase == .active
      ? LiveWatchAlert.candidates(in: marks, isDemo: live.isDemo) : []
    let recentGameIDs = alertedLiveScores.split(separator: ",").map(String.init)
    let seen = live.isDemo ? alertedDemoGameIDs : Set(recentGameIDs)
    let candidate = watchAlerts.first { $0.id == visibleLiveAlertID }
      ?? watchAlerts.first { !seen.contains($0.id) }
    if !viewModel.isNetworkAvailable() {
      // if no network, put up a screen with exit as the only option;
      // no else needed since we're exiting here
      //
      NetworkFailureExitView()
    }
    ZStack {
      Color.black.ignoresSafeArea()
      VStack(spacing: 0) {
        NavOptions(isDemo: live.isDemo, liveCount: live.activeCount) {
          liveSelection = .all
        }
        OverallView(liveMarks: marks, alertFocus: isHeatmapVisible ? alertFocus : nil, onFocusHandled: { focus in
          if alertFocus == focus { alertFocus = nil }
        }) { score in
          liveSelection = .cell(score)
        }
          .transition(.scale)
          .environmentObject(viewModel)
          .overlay(alignment: .bottom) {
            if let alert = candidate, alert.id == visibleLiveAlertID {
              LiveWatchBanner(alert: alert, onOpen: {
                focusOnAlert(LiveScoreFocus(score: alert.score))
              }, onDismiss: { visibleLiveAlertID = nil })
              .padding(.horizontal, 12)
              .padding(.bottom, 8)
            }
          }
        Spacer()
        UIOptions {
          showingAbout = true
        }
        .environmentObject(viewModel)
      }
    }
    .task(id: [scenePhase == .active, live.isDemo]) {
      if scenePhase == .active { await live.run() }
    }
    .task(id: candidate?.id) {
      guard !Task.isCancelled else { return }
      guard let candidate, !seen.contains(candidate.id) else {
        visibleLiveAlertID = nil
        return
      }
      visibleLiveAlertID = candidate.id
      if candidate.isDemo {
        alertedDemoGameIDs.insert(candidate.id)
      } else {
        alertedLiveScores = (recentGameIDs + [candidate.id]).suffix(512).joined(separator: ",")
      }
      UIAccessibility.post(notification: .announcement, argument: "\(candidate.title). \(candidate.detail)")
      try? await Task.sleep(nanoseconds: 10_000_000_000)
      if !Task.isCancelled { visibleLiveAlertID = nil }
    }
    .onAppear {
      isHeatmapVisible = true
      handlePushFocus()
    }
    .onDisappear { isHeatmapVisible = false }
    .onChange(of: push.scoreToOpen) { _ in handlePushFocus() }
    .onChange(of: live.demoRunID) { _ in
      alertedDemoGameIDs.removeAll()
    }
    .sheet(item: $liveSelection) { selection in
      LiveGamesView(scoreboard: live, selection: selection, isUnseen: viewModel.isUnseenLiveScore, alertsEnabled: $alertsEnabled)
        .scorigamiSheetBackground()
        .presentationDetents(selection.id == "live" ? [.large] : [.medium, .large])
    }
    .onChange(of: scenePhase) { phase in
      if phase == .active {
        viewModel.handleAppDidBecomeActive()
      }
    }
    .navigationDestination(isPresented: $showingAbout) { AboutView() }
    .navigationBarTitleDisplayMode(.inline)
  }

  private func handlePushFocus() {
    guard let focus = push.scoreToOpen else { return }
    focusOnAlert(focus)
    push.consumeScoreToOpen()
  }

  private func focusOnAlert(_ focus: LiveScoreFocus) {
    showingAbout = false
    liveSelection = nil
    visibleLiveAlertID = nil
    alertFocus = focus
  }
}

private struct LiveWatchBanner: View {
  let alert: LiveWatchAlert
  let onOpen: () -> Void
  let onDismiss: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      Button(action: onOpen) {
        HStack(spacing: 10) {
          Image(systemName: "bell.badge.fill").foregroundStyle(.yellow).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 3) {
            Text(alert.title).font(.subheadline.bold()).foregroundStyle(.yellow)
            Text(alert.detail).font(.footnote).foregroundStyle(.white)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .contentShape(Rectangle())
      }
      .accessibilityHint("Zooms in on the target score")
      Button(action: onDismiss) {
        Image(systemName: "xmark").foregroundStyle(.white)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .accessibilityLabel("Dismiss Scorigami alert")
    }
    .buttonStyle(.plain)
    .background(scorigamiSheetCharcoal, in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.yellow.opacity(0.65), lineWidth: 1)
      .allowsHitTesting(false))
  }
}

struct NavOptions: View {
  let isDemo: Bool
  let liveCount: Int
  let onLive: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      Image("scorigami_title")
        .resizable()
        .scaledToFit()
        .frame(height: 42)
      Spacer(minLength: 0)
      LiveScoreboardButton(isDemo: isDemo, liveCount: liveCount, onTap: onLive)
    }
    .padding(.horizontal, 12)
    .padding(.top, 4)
    .padding(.bottom, 4)
    .background(.black)
  }
}

private struct LiveScoreboardButton: View {
  let isDemo: Bool
  let liveCount: Int
  let onTap: () -> Void

  var body: some View {
    let fill = isDemo ? Color(red: 0.08, green: 0.29, blue: 0.33) : Color(red: 0.72, green: 0.08, blue: 0.18)
    Button(action: onTap) {
      HStack(spacing: 5) {
        Circle()
          .fill(.white.opacity(liveCount > 0 ? 1 : 0.65))
          .frame(width: 6, height: 6)
        Text(isDemo ? "SIM" : "LIVE")
          .font(.system(size: 13, weight: .heavy))
        if liveCount > 0 {
          Text(liveCount.formatted())
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(fill)
            .frame(minWidth: 18, minHeight: 18)
            .padding(.horizontal, 2)
            .background(.white, in: Capsule())
        }
      }
      .foregroundStyle(.white)
      .padding(.horizontal, 8)
      .frame(height: 32)
      .background(fill, in: Capsule())
      .frame(height: 44)
      .contentShape(Rectangle())
      .fixedSize(horizontal: true, vertical: false)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Live games")
    .accessibilityValue(isDemo ? "Simulation, \(liveCount) in progress" : "\(liveCount) games in progress")
    .accessibilityHint("Opens the NFL scoreboard")
  }
}

struct UIOptions: View {
  let onAbout: () -> Void

  var body: some View {
    VStack(spacing: 4) {
      Spacer().frame(height: 8)
      Text("Zoom in, then tap for score info")
        .bold()
        .foregroundColor(.white)
      // Grow the toolbar's tap targets into the existing gap without taking space from the grid.
      Spacer().frame(height: 70 - mapToolbarHeight)
      MapToolbar(onAbout: onAbout)
      Spacer().frame(height: 7)
      VStack(spacing: 2) {
        GradientLegend()
        LegendCaption()
          .padding(.leading, legendBarLeading)
          .padding(.trailing, rightControlTrailing)
      }
      Spacer().frame(height: 7)
    }
    .background(.black)
    .frame(maxWidth: .infinity, alignment: .trailing)
  }
}

private struct MapToolbar: View {
  @EnvironmentObject private var viewModel: ScorigamiViewModel
  let onAbout: () -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      controls(showOptionsTitle: true)
      controls(showOptionsTitle: false)
    }
    .padding(.leading, legendBarLeading)
    .padding(.trailing, rightControlTrailing)
    .frame(height: mapToolbarHeight)
  }

  private func controls(showOptionsTitle: Bool) -> some View {
    HStack(spacing: 12) {
      modeMenu
      Spacer(minLength: 0)
      MapOptionsMenu(showTitle: showOptionsTitle, onAbout: onAbout)
      Button {
        triggerLightHaptic()
        viewModel.requestResetAndRefresh()
      } label: {
        MapToolbarLabel(title: "Reset", icon: "scope")
      }
    }
    .buttonStyle(.plain)
  }

  private var modeMenu: some View {
    let currentMode = viewModel.gradientType == .frequency ? "Frequency" : "Recency"
    let selection = Binding(
      get: { viewModel.gradientType },
      set: { mode in
        guard mode != viewModel.gradientType else { return }
        triggerLightHaptic()
        viewModel.gradientType = mode
      }
    )
    return Menu {
      Picker("Heatmap mode", selection: selection) {
        Text("Frequency").tag(ScorigamiViewModel.GradientType.frequency)
        Text("Recency").tag(ScorigamiViewModel.GradientType.recency)
      }
    } label: {
      HStack(spacing: 6) {
        Text(currentMode).font(bottomControlFont)
        Image(systemName: "chevron.down")
          .font(.system(size: 9, weight: .semibold))
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 10)
      .frame(height: 28)
      .background(Color(white: 0.14), in: Capsule())
      .foregroundStyle(.white)
      .fixedSize()
      .frame(height: mapToolbarHeight)
      .contentShape(Rectangle())
    }
    .accessibilityLabel("Heatmap mode")
    .accessibilityValue(currentMode)
    .environment(\.colorScheme, .dark)
  }
}

private struct MapToolbarLabel: View {
  let title: String
  let icon: String
  var showTitle = true

  var body: some View {
    HStack(spacing: 6) {
      if showTitle {
        Text(title).font(bottomControlFont)
      }
      Image(systemName: icon)
        .font(.system(size: bottomControlIconSize, weight: bottomControlFontWeight))
        .frame(width: rightIconBox, alignment: .trailing)
        .accessibilityHidden(true)
    }
    .foregroundStyle(.white)
    .fixedSize()
    .frame(minWidth: 44, minHeight: mapToolbarHeight)
    .contentShape(Rectangle())
  }
}

struct GradientLegend: View {
  @EnvironmentObject var viewModel: ScorigamiViewModel
  @State private var activeFrequencyHandle: FrequencyHandle?

  private enum FrequencyHandle {
    case lower, upper
  }
  
  // the legend reflects frequency or recency and includes min/max values;
  // it also has two different color ramp options
  //
  var body: some View {
    let minMaxes = viewModel.getMinMaxes()
    GeometryReader { geometry in
      let maxLabelWidth: CGFloat = 40
      let reservedWidth = legendBarLeading + maxLabelWidth + rightControlTrailing + legendItemSpacing
      let barWidth = max(1, geometry.size.width - reservedWidth)

      HStack(spacing: legendItemSpacing) {
        Text(minMaxes[0])
          .font(bottomControlFont)
          .foregroundColor(.white)
          .frame(width: legendMinLabelWidth - 4, alignment: .trailing)
          .lineLimit(1)
          .padding(.trailing, 4)
        legendBar(colorSlices: 42, barWidth: barWidth)
        Text(minMaxes[1])
          .font(bottomControlFont)
          .foregroundColor(.white)
          .frame(width: maxLabelWidth)
          .lineLimit(1)
      }
      .padding(.leading, legendLeadingPadding)
      .padding(.trailing, rightControlTrailing)
    }
    .frame(height: 30)
  }
}

private struct MapOptionsMenu: View {
  @EnvironmentObject private var viewModel: ScorigamiViewModel
  @State private var showingOptions = false
  let showTitle: Bool
  let onAbout: () -> Void

  var body: some View {
    Button {
      showingOptions = true
    } label: {
      MapToolbarLabel(title: "Options", icon: "slider.horizontal.3", showTitle: showTitle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Options")
    .popover(isPresented: $showingOptions, arrowEdge: .bottom) {
      if #available(iOS 16.4, *) {
        optionsPanel
          .presentationCompactAdaptation(.popover)
          .presentationBackground(Color(white: 0.12))
      } else {
        optionsPanel
          .presentationDetents([.medium, .large])
      }
    }
  }

  private var optionsPanel: some View {
    VStack(alignment: .leading, spacing: 12) {
      Toggle("Full Color", isOn: Binding(
        get: { viewModel.colorMapType == .fullSpectrum },
        set: { isFullColor in
          triggerLightHaptic()
          viewModel.colorMapType = isFullColor ? .fullSpectrum : .redSpecturm
        }
      ))
      Toggle("Auto Map", isOn: Binding(
        get: { viewModel.isAutoMapEnabled },
        set: { enabled in
          triggerLightHaptic()
          viewModel.isAutoMapEnabled = enabled
        }
      ))
      Divider()
      VStack(alignment: .leading, spacing: 0) {
        Text("Frequency Scale")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)
          .accessibilityAddTraits(.isHeader)
        scaleChoice("Linear", logarithmic: false)
        scaleChoice("Logarithmic", logarithmic: true)
      }
      Divider()
      Button {
        triggerLightHaptic()
        showingOptions = false
        onAbout()
      } label: {
        HStack {
          Text("About Scorigami")
          Spacer()
          Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
    .toggleStyle(.switch)
    .frame(width: 246)
    .padding(16)
    .background(Color(white: 0.12))
    .environment(\.colorScheme, .dark)
  }

  private func scaleChoice(_ title: String, logarithmic: Bool) -> some View {
    let isSelected = viewModel.isLogarithmicFrequency == logarithmic
    return Button {
      guard !isSelected else { return }
      triggerLightHaptic()
      viewModel.isLogarithmicFrequency = logarithmic
    } label: {
      HStack(spacing: 12) {
        Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
          .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
          .frame(width: 24)
          .accessibilityHidden(true)
        Text(title)
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

struct LegendCaption: View {
  @EnvironmentObject var viewModel: ScorigamiViewModel

  var body: some View {
    let captions = [
      "Colors follow the scores in view",
      "Move the sliders to show specific frequencies",
      "Move the slider to show scores since the selected year"
    ]
    let activeCaption = viewModel.isAutoMapEnabled ? 0 : (viewModel.gradientType == .frequency ? 1 : 2)
    ZStack(alignment: .topLeading) {
      ForEach(captions.indices, id: \.self) { index in
        Text(captions[index])
          .opacity(index == activeCaption ? 1 : 0)
          .accessibilityHidden(index != activeCaption)
      }
    }
    .font(legendCaptionFont)
    .foregroundColor(.white.opacity(0.78))
    .multilineTextAlignment(.leading)
    .frame(maxWidth: .infinity, minHeight: 14, alignment: .topLeading)
  }
}

extension GradientLegend {
  @ViewBuilder
  fileprivate func legendBar(colorSlices: Int, barWidth: CGFloat) -> some View {
    ZStack(alignment: .topLeading) {
      if viewModel.isAutoMapEnabled {
        autoMappedLegend(barWidth: barWidth)
      } else if viewModel.gradientType == .frequency {
        frequencyFilteredLegend(totalWidth: barWidth)
      } else if viewModel.colorMapType == .redSpecturm {
        if viewModel.isRecencyFilterActive() {
          recencyFilteredLegend(totalWidth: barWidth,
                                colorSlices: colorSlices,
                                useRedSpectrum: true)
        } else {
          HStack(spacing: 0) {
            ForEach(1...colorSlices, id: \.self) { box in
              Color.red
                .frame(width: barWidth / CGFloat(colorSlices), height: 20)
                .padding(0)
                .saturation(Double(box) * 2.5 / 100.0)
            }
          }
          .border(.white)
        }
      } else {
        if viewModel.isRecencyFilterActive() {
          recencyFilteredLegend(totalWidth: barWidth,
                                colorSlices: colorSlices,
                                useRedSpectrum: false)
        } else {
          HStack {
            let grad = Gradient(colors: [.blue, .cyan, .green, .yellow, .red])
            LinearGradient(gradient: grad, startPoint: .leading, endPoint: .trailing)
              .frame(width: barWidth, height: 20)
          }
        }
      }

      if !viewModel.isAutoMapEnabled {
        if viewModel.gradientType == .frequency {
          frequencyRangeMarkers(totalWidth: barWidth)
        } else {
          recencyCutoffMarker(totalWidth: barWidth)
        }
      }
    }
    .frame(width: barWidth, height: 30, alignment: .topLeading)
  }

  @ViewBuilder
  private func autoMappedLegend(barWidth: CGFloat) -> some View {
    let domainStart = viewModel.gradientType == .frequency ? 1 : viewModel.model.earliestGameYear
    let domainEnd = viewModel.gradientType == .frequency ? viewModel.model.highestCounter : viewModel.getCurrentYear()
    let buckets = CGFloat(max(1, domainEnd - domainStart + 1))
    let gray = Color(white: 0.38)
    let fullColor = viewModel.colorMapType == .fullSpectrum

    ScorigamiViewModel.filteredOutRangeColor
      .frame(width: barWidth, height: 20)
    if let range = viewModel.autoMapRange {
      let lower = min(1, max(0, CGFloat(range.lowerBound - domainStart) / buckets))
      let upper = min(1, max(lower, CGFloat(range.upperBound - domainStart + 1) / buckets))
      let colors: [Color] = fullColor ? [.blue, .cyan, .green, .yellow, .red] : [gray, .red]
      if viewModel.gradientType == .frequency {
        frequencyLegendFill(range: range)
          .frame(width: (upper - lower) * barWidth, height: 20)
          .offset(x: lower * barWidth)
      } else if range.lowerBound == range.upperBound {
        (fullColor ? Color.green : Color(red: 0.69, green: 0.19, blue: 0.19))
          .frame(width: (upper - lower) * barWidth, height: 20)
          .offset(x: lower * barWidth)
      } else {
        LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
          .frame(width: (upper - lower) * barWidth, height: 20)
          .offset(x: lower * barWidth)
      }
      let isFrequency = viewModel.gradientType == .frequency
      frequencyMarker(at: lower * barWidth, totalWidth: barWidth, showsHandle: false,
                      lineSide: isFrequency ? .leading : nil)
      frequencyMarker(at: upper * barWidth, totalWidth: barWidth, showsHandle: false,
                      lineSide: isFrequency ? .trailing : nil)
    }
    if viewModel.gradientType == .frequency {
      frequencyLegendBorder(width: barWidth)
    } else {
      Rectangle()
        .strokeBorder(.white)
        .frame(width: barWidth, height: 20)
    }
  }

  private func frequencyFilteredLegend(totalWidth: CGFloat) -> some View {
    let totalBuckets = max(1, viewModel.model.highestCounter)
    let lowerFraction = CGFloat(viewModel.selectedFrequencyStartCount - 1) / CGFloat(totalBuckets)
    let upperFraction = CGFloat(viewModel.selectedFrequencyEndCount) / CGFloat(totalBuckets)
    let clampedLower = min(max(lowerFraction, 0.0), 1.0)
    let clampedUpper = min(max(upperFraction, clampedLower), 1.0)
    let lowerWidth = totalWidth * clampedLower
    let activeWidth = totalWidth * (clampedUpper - clampedLower)
    let upperWidth = max(0.0, totalWidth - lowerWidth - activeWidth)

    return HStack(spacing: 0) {
      ScorigamiViewModel.filteredOutRangeColor
        .frame(width: lowerWidth, height: 20)
      frequencyLegendFill(range: viewModel.selectedFrequencyStartCount...max(
        viewModel.selectedFrequencyStartCount, viewModel.selectedFrequencyEndCount
      ))
      .frame(width: activeWidth, height: 20)
      ScorigamiViewModel.filteredOutRangeColor
        .frame(width: upperWidth, height: 20)
    }
    .frame(width: totalWidth, height: 20, alignment: .leading)
    .overlay { frequencyLegendBorder(width: totalWidth) }
  }

  private func frequencyLegendBorder(width: CGFloat) -> some View {
    Rectangle()
      .strokeBorder(.white)
      .frame(width: width + 2, height: 20)
      .frame(width: width)
  }

  private func frequencyLegendFill(range: ClosedRange<Int>) -> some View {
    Canvas { context, size in
      let bucketWidth = size.width / CGFloat(range.count)
      for (index, count) in range.enumerated() {
        let rect = CGRect(x: CGFloat(index) * bucketWidth, y: 0, width: bucketWidth, height: size.height)
        context.fill(Path(rect), with: .color(viewModel.frequencyColor(count: count, range: range)),
                     style: FillStyle(antialiased: false))
      }
    }
  }

  @ViewBuilder
  fileprivate func recencyFilteredLegend(totalWidth: CGFloat,
                                         colorSlices: Int,
                                         useRedSpectrum: Bool) -> some View {
    let currentYear = Double(viewModel.getCurrentYear())
    let earliestYear = Double(viewModel.model.earliestGameYear)
    let selectedYear = Double(viewModel.selectedRecencyStartYear)
    let totalRange = max(1.0, currentYear - earliestYear)
    let excludedFraction = min(max((selectedYear - earliestYear) / totalRange, 0.0), 1.0)
    let excludedWidth = totalWidth * excludedFraction
    let activeWidth = max(0.0, totalWidth - excludedWidth)

    HStack(spacing: 0) {
      ScorigamiViewModel.filteredOutRangeColor
        .frame(width: excludedWidth, height: 20)
      if useRedSpectrum {
        HStack(spacing: 0) {
          ForEach(1...colorSlices, id: \.self) { box in
            Color.red
              .frame(width: activeWidth / CGFloat(colorSlices), height: 20)
              .padding(0)
              .saturation(Double(box) * 2.5 / 100.0)
          }
        }
      } else {
        let grad = Gradient(colors: [.blue, .cyan, .green, .yellow, .red])
        LinearGradient(gradient: grad, startPoint: .leading, endPoint: .trailing)
          .frame(width: activeWidth, height: 20)
      }
    }
    .frame(width: totalWidth, height: 20, alignment: .leading)
    .border(.white)
  }

  @ViewBuilder
  fileprivate func recencyCutoffMarker(totalWidth: CGFloat) -> some View {
    let earliestYear = viewModel.model.earliestGameYear
    let currentYear = viewModel.getCurrentYear()
    let range = max(1, currentYear - earliestYear)
    let fraction = CGFloat(viewModel.selectedRecencyStartYear - earliestYear) / CGFloat(range)
    let clampedFraction = min(max(fraction, 0), 1)
    let x = min(max(clampedFraction * totalWidth, 0), totalWidth)
    let lineWidth: CGFloat = 2
    let knobSize: CGFloat = 8
    let lineOffsetX = min(max(x - (lineWidth / 2.0), 0), max(totalWidth - lineWidth, 0))
    let knobCenterX = lineOffsetX + (lineWidth / 2.0)
    let knobOffsetX = min(max(knobCenterX - (knobSize / 2.0), 0), max(totalWidth - knobSize, 0))

    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(.clear)
        .frame(width: totalWidth, height: 30)
        .contentShape(Rectangle())

      Rectangle()
        .fill(.white)
        .frame(width: lineWidth, height: 20)
        .offset(x: lineOffsetX,
                y: 0)

      Circle()
        .fill(.white)
        .frame(width: knobSize, height: knobSize)
        .offset(x: knobOffsetX,
                y: 20)
    }
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { value in
          let location = min(max(value.location.x, 0), totalWidth)
          let newFraction = totalWidth > 0 ? location / totalWidth : 0
          let year = earliestYear + Int(CGFloat(range) * newFraction)
          viewModel.updateRecencyStartYear(year)
        }
        .onEnded { _ in
          triggerLightHaptic()
        }
    )
  }

  @ViewBuilder
  fileprivate func frequencyRangeMarkers(totalWidth: CGFloat) -> some View {
    let totalBuckets = max(1, viewModel.model.highestCounter)
    let lowerFraction = CGFloat(viewModel.selectedFrequencyStartCount - 1) / CGFloat(totalBuckets)
    let upperFraction = CGFloat(viewModel.selectedFrequencyEndCount) / CGFloat(totalBuckets)
    let lowerX = min(max(lowerFraction * totalWidth, 0), totalWidth)
    let upperX = min(max(upperFraction * totalWidth, 0), totalWidth)

    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(.clear)
        .frame(width: totalWidth, height: 30)
        .contentShape(Rectangle())

      frequencyMarker(at: lowerX, totalWidth: totalWidth, lineSide: .leading)
      frequencyMarker(at: upperX, totalWidth: totalWidth, lineSide: .trailing)
    }
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { value in
          let location = min(max(value.location.x, 0), totalWidth)
          if activeFrequencyHandle == nil {
            activeFrequencyHandle = abs(location - lowerX) <= abs(location - upperX) ? .lower : .upper
          }
          switch activeFrequencyHandle {
          case .lower:
            let lowerCount = min(max(frequencyLowerCount(for: location,
                                                         totalWidth: totalWidth,
                                                         totalBuckets: totalBuckets), 1),
                                 viewModel.selectedFrequencyEndCount)
            viewModel.updateFrequencyRange(startCount: lowerCount,
                                           endCount: viewModel.selectedFrequencyEndCount)
          case .upper:
            let upperCount = max(min(frequencyUpperCount(for: location,
                                                         totalWidth: totalWidth,
                                                         totalBuckets: totalBuckets),
                                     viewModel.model.highestCounter),
                                 viewModel.selectedFrequencyStartCount)
            viewModel.updateFrequencyRange(startCount: viewModel.selectedFrequencyStartCount,
                                           endCount: upperCount)
          case .none:
            break
          }
        }
        .onEnded { _ in
          activeFrequencyHandle = nil
          triggerLightHaptic()
        }
    )
  }

  private func frequencyMarker(at x: CGFloat, totalWidth: CGFloat, showsHandle: Bool = true,
                               lineSide: HorizontalAlignment? = nil) -> some View {
    let lineWidth: CGFloat = 2
    let knobSize: CGFloat = 8
    let lineOffsetX = min(max(x - (lineWidth / 2.0), 0), max(totalWidth - lineWidth, 0))
    let knobCenterX = lineOffsetX + (lineWidth / 2.0)
    let knobOffsetX = min(max(knobCenterX - (knobSize / 2.0), 0), max(totalWidth - knobSize, 0))

    return ZStack(alignment: .topLeading) {
      if lineSide == nil || (x > 0 && x < totalWidth) {
        let markerX = lineSide == .leading ? x - lineWidth : (lineSide == .trailing ? x : lineOffsetX)
        Rectangle()
          .fill(.white)
          .frame(width: lineWidth, height: 20)
          .offset(x: markerX)
      }

      if showsHandle {
        Circle()
          .fill(.white)
          .frame(width: knobSize, height: knobSize)
          .offset(x: knobOffsetX,
                  y: 20)
      }
    }
  }

  private func frequencyLowerCount(for location: CGFloat,
                                   totalWidth: CGFloat,
                                   totalBuckets: Int) -> Int {
    guard totalWidth > 0 else { return 1 }
    let fraction = min(max(location / totalWidth, 0), 1)
    return Int(floor(fraction * CGFloat(totalBuckets))) + 1
  }

  private func frequencyUpperCount(for location: CGFloat,
                                   totalWidth: CGFloat,
                                   totalBuckets: Int) -> Int {
    guard totalWidth > 0 else { return totalBuckets }
    let fraction = min(max(location / totalWidth, 0), 1)
    return max(1, Int(ceil(fraction * CGFloat(totalBuckets))))
  }
}

private func triggerLightHaptic() {
  let generator = UIImpactFeedbackGenerator(style: .light)
  generator.prepare()
  generator.impactOccurred()
}
