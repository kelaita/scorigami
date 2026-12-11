//
//  ScorigamiApp.swift
//  Scorigami
//
//  Created by Paul Kelaita on 10/19/22.
//

import SwiftUI
import FirebaseCore
import FirebaseMessaging
import UserNotifications

@main
struct ScorigamiApp: App {
  @UIApplicationDelegateAdaptor(PushNotifications.self) private var push

  var body: some Scene {
    WindowGroup {
      NavigationStack {
        ContentView()
          .environmentObject(push)
      }
    }
  }
}

@MainActor
final class PushNotifications: NSObject, ObservableObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  @Published private(set) var isAvailable = false
  @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: "scorigamiPushEnabled")
  @Published private(set) var isUpdating = false
  @Published private(set) var message: String?
  @Published private(set) var scoreToOpen: LiveScoreFocus?

  private let topic = "scorigami-watch-v1"
  private var registrationID: UUID?
  private var registrationTimeout: Task<Void, Never>?

  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    guard let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
          let options = FirebaseOptions(contentsOfFile: path), options.bundleID == Bundle.main.bundleIdentifier else {
      return true
    }
    FirebaseApp.configure(options: options)
    UNUserNotificationCenter.current().delegate = self
    isAvailable = true
    if isEnabled {
      Task {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) {
          register()
        } else {
          message = "Notifications are off in Settings."
        }
      }
    }
    return true
  }

  func setEnabled(_ enabled: Bool) {
    guard isAvailable, !isUpdating, enabled != isEnabled else { return }
    message = nil
    isUpdating = true
    Task {
      do {
        if enabled {
          let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
          guard allowed else {
            message = "Allow notifications for Scorigami in Settings, then try again."
            isUpdating = false
            return
          }
          register()
        } else {
          try await Messaging.messaging().unsubscribe(fromTopic: topic)
          Messaging.messaging().isAutoInitEnabled = false
          UIApplication.shared.unregisterForRemoteNotifications()
          save(enabled: false)
          isUpdating = false
        }
      } catch {
        message = "Couldn't update push alerts. Try again."
        isUpdating = false
      }
    }
  }

  private func register() {
    isUpdating = true
    let id = UUID()
    registrationID = id
    registrationTimeout?.cancel()
    registrationTimeout = Task {
      try? await Task.sleep(nanoseconds: 25_000_000_000)
      guard !Task.isCancelled, registrationID == id else { return }
      finishRegistration(errorMessage: "Couldn't connect to push notifications. Try again.")
    }
    UIApplication.shared.registerForRemoteNotifications()
  }

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    guard let id = registrationID else { return }
    Messaging.messaging().apnsToken = deviceToken
    Task {
      do {
        try await Messaging.messaging().subscribe(toTopic: topic)
        guard registrationID == id else {
          if !isEnabled, registrationID == nil { try? await Messaging.messaging().unsubscribe(fromTopic: topic) }
          return
        }
        Messaging.messaging().isAutoInitEnabled = true
        save(enabled: true)
        finishRegistration(errorMessage: nil)
      } catch {
        guard registrationID == id else { return }
        finishRegistration(errorMessage: "Couldn't subscribe to push alerts. Try again.")
      }
    }
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    guard registrationID != nil else { return }
    finishRegistration(errorMessage: "Push notifications are unavailable on this build or device.")
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter,
                              willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
    []
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
    let data = response.notification.request.content.userInfo
    if let score = LiveScore(alertHigh: data["target_high"] as? String, alertLow: data["target_low"] as? String) {
      scoreToOpen = LiveScoreFocus(score: score)
    }
  }

  func consumeScoreToOpen() {
    scoreToOpen = nil
  }

  private func finishRegistration(errorMessage: String?) {
    registrationTimeout?.cancel()
    registrationTimeout = nil
    registrationID = nil
    isUpdating = false
    message = errorMessage
  }

  private func save(enabled: Bool) {
    isEnabled = enabled
    UserDefaults.standard.set(enabled, forKey: "scorigamiPushEnabled")
  }
}

