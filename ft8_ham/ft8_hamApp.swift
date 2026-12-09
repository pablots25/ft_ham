//
//  ft8_hamApp.swift
//  ft_ham
//
//  Created by Pablo Turrion on 18/10/25.
//

import SwiftUI
import FirebaseCore
import FirebaseAnalytics
import FirebaseCrashlytics
import UserNotifications
#if canImport(TipKit)
import TipKit
#endif

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        guard AppEnvironment.current.isProduction else { return true }

        configureAnalytics()
        configureCrashlytics()
        configureRemoteConfig()
        configureNotifications()

        return true
    }
}

// MARK: - Configuration

private extension AppDelegate {

    func configureAnalytics() {
        let enabled = UserDefaults.standard.bool(forKey: "analyticsEnabled")
        Analytics.setAnalyticsCollectionEnabled(enabled)

        #if DEBUG
        // Keep Analytics alive for Remote Config, but avoid event noise
        FirebaseConfiguration.shared.setLoggerLevel(.min)

        // Mark this build as developer for Remote Config segmentation
        Analytics.setUserProperty("developer", forName: "app_role")
        #else
        Analytics.logEvent(AnalyticsEventAppOpen, parameters: nil)
        #endif
    }

    func configureCrashlytics() {
        #if DEBUG
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(false)
        #else
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"

        Crashlytics.crashlytics().setCustomValue("\(version) (\(build))", forKey: "app_version")
        Crashlytics.crashlytics().setCustomValue(UIDevice.current.systemVersion, forKey: "ios_version")
        #endif
    }

    func configureRemoteConfig() {
        // `FeatureFlagManager.shared` is created before `FirebaseApp.configure()`
        // runs (see `ft8_hamApp`), so its initial refresh is a no-op. Now that
        // Firebase is up, trigger the first real fetch through the manager itself
        // so the values land in the instance the UI observes.
        FeatureFlagManager.shared.refresh()
    }

    func configureNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        NotificationHelper.registerCategories()
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension AppDelegate {
    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(NotificationHelper.foregroundPresentationOptions(
            identifier: notification.request.identifier,
            categoryIdentifier: notification.request.content.categoryIdentifier
        ))
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let opensLogbook = NotificationHelper.opensLogbook(
            actionIdentifier: response.actionIdentifier,
            categoryIdentifier: response.notification.request.content.categoryIdentifier
        )
        Task { @MainActor in
            if opensLogbook { TabRouter.shared.open(.logbook) }
            completionHandler()
        }
    }
}

// MARK: - SwiftUI App

@main
struct ft8_hamApp: App {

    init() {
        // Decode the (large) CTY prefix table off the main thread before the
        // first decoded message or logbook record needs it.
        CountryResolver.preload()

        // Before anything can reach a milestone: an existing install must
        // not report its first listen, decode or QSO again after updating.
        ActivationMilestones.prepare()

        guard AppEnvironment.current.isProduction else { return }

        AnalyticsManager.applyConsentBeforeConfigure()

        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
    }

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var viewModel = FT8ViewModel()
    @StateObject private var radioCommands = RadioCommandsModel()
    // Injected as environment objects only; observing them here would
    // re-evaluate the whole WindowGroup on every publish.
    private let featureFlags = FeatureFlagManager.shared
    private let premiumManager = PremiumManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .environmentObject(viewModel)
                .environmentObject(featureFlags)
                .environmentObject(premiumManager)
                .modifier(QSOLogConfirmationModifier(manager: viewModel))
                .inAppPrompts()
                .macTextSize()
                .onAppear {
                    radioCommands.attach(to: viewModel)
                    MacWindowPolicy.apply()
                    MacWindowTitle.apply(viewModel.macWindowTitle)
                }
                // Published changes arrive before the value is stored, so the
                // title is read on the next run loop turn. Unchanged titles
                // are skipped, so a decode costs a string comparison.
                .onReceive(viewModel.objectWillChange.receive(on: RunLoop.main)) { _ in
                    guard RunningPlatform.isMac else { return }
                    MacWindowTitle.apply(viewModel.macWindowTitle)
                }
                .task {
                    // Statistics reads the operating history from memory.
                    OperatingHistory.shared.startIfNeeded()
#if canImport(TipKit)
                    if #available(iOS 17.0, *) {
                        try? Tips.configure()
                    }
#endif
                }
        }
        .commands {
            RadioCommands(model: radioCommands)
            MacTextSizeCommands(textSize: MacTextSize.shared)
            MacViewCommands(settings: MacViewSettings.shared)
        }
        .onChange(of: scenePhase) { newPhase in
            AnalyticsManager.shared.flushAllOnBackground(scenePhase: newPhase)
            UsageAnalytics.shared.scenePhaseChanged(newPhase)

            switch newPhase {
            case .background:
                // On a Mac the process keeps running while hidden or
                // minimized, so the policy can keep the radio going there.
                if viewModel.isSequencerRunning && !BackgroundOperationPolicy.current {
                    Task { @MainActor in
                        await viewModel.stopSequencer(rememberState: true)
                        NotificationHelper.sendSequencerPausedNotification()
                    }
                }
            case .active:
                NotificationHelper.cancelSequencerPausedNotification()
                NotificationHelper.clearBadge()
                Task { await ClockSyncManager.shared.syncNow() }
                Task {
                    await CloudLogbookSyncManager.shared.pull()
                    await CloudLogbookSyncManager.shared.pushPending()
                }
                Task { @MainActor in
                    if viewModel.wasSequencerRunningBeforeBackground {
                        if featureFlags.isEnabled(.backgroundToast) {
                            viewModel.toast = .warning(String(localized: "bg_toast_message"))
                            UsageAnalytics.shared.recordAction(.backgroundToast, .shown)
                        }
                        await viewModel.stopSequencer()
                        viewModel.wasSequencerRunningBeforeBackground = false
                        guard viewModel.settingsLoaded else { return }
                        viewModel.startSequencer()
                    }
                }
            default:
                break
            }
            
            if newPhase == .background || newPhase == .inactive {
                // The send is asynchronous: hold the app open for a few
                // seconds so iOS does not suspend it before the report leaves.
                BackgroundGrace.shared.run("PSKReporterFlush") {
                    PremiumFeatures.pskReporter.flushPendingReports()
                }
            }
        }
    }
}
