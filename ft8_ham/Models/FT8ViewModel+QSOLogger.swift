//
//  QSOLogExtension.swift
//  ft_ham
//
//  Created by Pablo Turrion on 9/1/26.
//

import UserNotifications

extension FT8ViewModel  {
    
    func confirmLogging() {
        guard let qso = pendingQSOToLog else { return }
        logQSO(qso: qso)
    }

    func cancelLogging() {
        pendingQSOToLog = nil
        pendingLogReason = .completed
        logAction = nil
        showConfirmQSOAlert = false
    }

    /// Manually logs the QSO currently in progress, for when the operator is
    /// confident it completed but the other station never sent the closing
    /// RR73/73 (so auto-sequencing is still retrying or waiting). Builds the
    /// entry from the live QSO state (a missing signal report is left empty),
    /// routes it through the confirmation prompt, then ends the QSO.
    @MainActor
    func forceLogCurrentQSO() {
        guard !qsoManager.lockedDXCallsign.isEmpty else {
            appLogger.warning("forceLogCurrentQSO: no QSO in progress")
            return
        }

        let entry = qsoManager.createLogEntry(
            dxCallsign: qsoManager.lockedDXCallsign,
            dxLocator: qsoManager.lockedDXLocator,
            qsoDate: AppClock.now(),
            band: qsoManager.qsoStartBand ?? effectiveBand,
            isFT4: qsoManager.qsoStartedAsFT4,
            rstSent: qsoManager.lastSentSNR,
            rstRcvd: qsoManager.lastReceivedSNR,
            customFrequencyHz: qsoManager.qsoStartBand != nil
                ? qsoManager.qsoStartCustomFrequencyHz
                : (selectedBand == .custom ? customDialFrequencyHz : nil),
            isManualLog: true
        )

        // Stop auto-sequencing from also logging/continuing this QSO, then end it.
        qsoManager.qsoAlreadyLogged = true
        // A repeat of this station's report must not start the QSO (and the log) again.
        qsoManager.rememberEndedQSO(
            dxCallsign: qsoManager.lockedDXCallsign,
            dxLocator: qsoManager.lockedDXLocator,
            reason: .completed
        )
        invalidatePendingTX(reason: "manual force-log")
        dxCallsign = ""
        dxLocator = ""
        selectedMessageIndex = 0
        resetQSOState()

        // Always confirm a manually forced log (it is, by definition, incomplete).
        // The alert says which report, if any, is missing.
        offerLogging(qso: entry, reason: .manual)
    }

    func handleQSOLogging(qso: LogEntry) {
        if autoQSOLogging {
             appLogger.info("Automatic log for \(dxCallsign)")
            logQSO(qso: qso)
        } else {
            pendingLogReason = .completed
            pendingQSOToLog = qso
            logAction = logQSO
            showConfirmQSOAlert = true
            appLogger.info("Awaiting manual log confirmation for \(qso.callsign)")
        }
    }

    /// Always prompts the operator to confirm logging, regardless of the
    /// autoQSOLogging setting. Used for QSOs that timed out before the final
    /// handshake and for the manual "Log QSO" button. Both are unconfirmed
    /// contacts, so they should never be logged silently.
    func offerLogging(qso: LogEntry, reason: QSOLogPromptReason) {
        pendingLogReason = reason
        pendingQSOToLog = qso
        logAction = logQSO
        showConfirmQSOAlert = true
        appLogger.info("Offering manual log for \(qso.callsign) (reason: \(reason))")
    }
    
    private func finalizeLogging() {
        pendingQSOToLog = nil
        logAction = nil
        showConfirmQSOAlert = false
    }


    /// Notifications the user turned off are an expected choice, so they only
    /// leave a breadcrumb. iOS 27 reports them with a different error ("Source
    /// is not authorized"), so the current permission counts too: when it no
    /// longer allows notifications, the failure is a warning whatever the error.
    /// Anything else is a non-fatal. Exposed as `internal` for deterministic
    /// unit testing.
    nonisolated static func notificationErrorLevel(
        for error: Error,
        authorizationStatus: UNAuthorizationStatus = .authorized
    ) -> LogLevel {
        if let notificationError = error as? UNError, notificationError.code == .notificationsNotAllowed {
            return .warning
        }
        if !NotificationHelper.canPostNotifications(authorizationStatus) {
            return .warning
        }
        return .error
    }

    /// Adds the error domain and code, so a new system error can be told apart
    /// in Crashlytics. Exposed as `internal` for deterministic unit testing.
    nonisolated static func notificationErrorDescription(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(error.localizedDescription) [\(nsError.domain) \(nsError.code)]"
    }

    private func logQSO(qso: LogEntry) {
        appLogger.log(.info, "QSO with \(qso.callsign) successfully completed.")
        qsoList.append(qso)
        AnalyticsManager.shared.addQSOs()
        Task { @MainActor in
            InAppPrompts.shared.recordQSOLogged()
            UsageAnalytics.shared.recordActivation(.firstQSO)
        }

        // Trigger log sync (QRZ / LoTW upload if enabled)
        LogSyncManager.shared.syncNewQSO(qso)
        CloudLogbookSyncManager.shared.syncNewQSO(qso)
        sendWSJTXLoggedQSO(qso)

        // Show persistent local notification
        let content = UNMutableNotificationContent()
        content.title = "QSO Completed ✅"
        content.body = "QSO with \(qso.callsign) has been logged successfully."
        content.sound = .default
        content.categoryIdentifier = NotificationHelper.qsoLoggedCategoryID

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)

        let request = UNNotificationRequest(
            identifier: UUID().uuidString, // unique identifier
            content: content,
            trigger: trigger
        )

        postQSOLoggedNotification(request)

        qsoManager.qsoAlreadyLogged = true // TODO - Review if needed
        finalizeQSOAfterLogging()
    }

    /// Posts the "QSO Completed" banner only when the user allows notifications.
    /// Without permission iOS rejects it, which is the user's choice, not a fault.
    private func postQSOLoggedNotification(_ request: UNNotificationRequest) {
        let center = UNUserNotificationCenter.current()
        let logger = appLogger
        Task {
            let status = await center.notificationSettings().authorizationStatus
            guard NotificationHelper.canPostNotifications(status) else { return }
            do {
                try await center.add(request)
            } catch {
                // The permission can change between the check and the add.
                let currentStatus = await center.notificationSettings().authorizationStatus
                logger.log(
                    Self.notificationErrorLevel(for: error, authorizationStatus: currentStatus),
                    "Error showing notification: \(Self.notificationErrorDescription(error))"
                )
            }
        }
    }

    
    internal func finalizeQSOAfterLogging() {
        appLogger.info("Finalizing QSO after logging")

        pendingQSOToLog = nil
        pendingLogReason = .completed
        logAction = nil
        showConfirmQSOAlert = false
    }

}
