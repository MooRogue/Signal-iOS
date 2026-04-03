//
// Copyright 2026 Signal Messenger, LLC
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation
import SignalServiceKit
import SignalUI
import UIKit
import WatchConnectivity

final class SignalWatchConnectivityBridge: NSObject {
    private enum Keys {
        static let requestStatus = "signalRequestStatus"
        static let requestMessagesThreadId = "signalRequestMessagesThreadId"
        static let sendMessageThreadId = "signalSendMessageThreadId"
        static let sendMessageText = "signalSendMessageText"
        static let linkWatch = "signalLinkWatch"

        static let accountLinked = "signalAccountLinked"
        static let companionRegistered = "signalCompanionRegistered"
        static let companionDeviceRole = "signalCompanionDeviceRole"
        static let companionRegistrationState = "signalCompanionRegistrationState"
        static let canLinkWatch = "signalCanLinkWatch"
        static let threadsData = "signalThreadsData"
        static let messagesData = "signalMessagesData"
        static let messagesThreadId = "signalMessagesThreadId"
        static let errorMessage = "signalErrorMessage"
    }

    private enum Defaults {
        static let isWatchLinked = "SignalWatch.isLinked"
        static let legacyIsWatchLinked = "SignalWatch.prototypeLinked"
    }

    private struct ThreadPayload: Codable {
        let id: String
        let title: String
        let preview: String
        let timestamp: UInt64
        let unreadCount: Int
        let isGroup: Bool
    }

    private struct MessagePayload: Codable {
        let id: String
        let text: String
        let timestamp: UInt64
        let isOutgoing: Bool
        let author: String?
        let isSystem: Bool
    }

    private var session: WCSession?
    private var hasActivated = false

    func activate() {
        guard !hasActivated else {
            pushCurrentState()
            return
        }
        hasActivated = true

        guard WCSession.isSupported() else {
            return
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(registrationStateDidChange),
            name: .registrationStateDidChange,
            object: nil,
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(localNumberDidChange),
            name: .localNumberDidChange,
            object: nil,
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil,
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(databaseDidChange),
            name: SDSDatabaseStorage.didReceiveCrossProcessNotificationActiveAsync,
            object: nil,
        )

        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session

        ensureDefaultLinkStateIfNeeded()
    }

    @objc
    private func registrationStateDidChange() {
        ensureDefaultLinkStateIfNeeded()
        pushCurrentState()
    }

    @objc
    private func localNumberDidChange() {
        ensureDefaultLinkStateIfNeeded()
        pushCurrentState()
    }

    @objc
    private func applicationDidBecomeActive() {
        ensureDefaultLinkStateIfNeeded()
        pushCurrentState()
    }

    @objc
    private func databaseDidChange() {
        pushCurrentState()
    }

    private func ensureDefaultLinkStateIfNeeded() {
        let defaults = UserDefaults.standard

        if let legacyValue = defaults.object(forKey: Defaults.legacyIsWatchLinked) {
            defaults.set(legacyValue, forKey: Defaults.isWatchLinked)
            defaults.removeObject(forKey: Defaults.legacyIsWatchLinked)
        }

        guard defaults.object(forKey: Defaults.isWatchLinked) == nil else {
            return
        }

        let registrationState = DependenciesBridge.shared.tsAccountManager.registrationStateWithMaybeSneakyTransaction
        if registrationState.isRegisteredPrimaryDevice {
            defaults.set(true, forKey: Defaults.isWatchLinked)
        }

        #if targetEnvironment(simulator)
        if !registrationState.isRegistered {
            defaults.set(true, forKey: Defaults.isWatchLinked)
        }
        #endif
    }

    private func pushCurrentState() {
        guard let session else {
            return
        }

        let context = currentStateContext()

        do {
            try session.updateApplicationContext(context)
        } catch {
            Logger.warn("Could not update watch application context: \(error)")
        }

        guard session.isReachable else {
            return
        }

        session.sendMessage(context, replyHandler: nil) { error in
            Logger.info("Could not push live watch state: \(error)")
        }
    }

    private func currentStateContext(
        messages: [MessagePayload]? = nil,
        messageThreadId: String? = nil,
        errorMessage: String? = nil,
    ) -> [String: Any] {
        let registrationState = DependenciesBridge.shared.tsAccountManager.registrationStateWithMaybeSneakyTransaction
        let isWatchLinked = currentWatchLinkState(registrationState: registrationState)
        let threads = threadPayloads(isWatchLinked: isWatchLinked)

        let deviceRole: String
        switch registrationState.isPrimaryDevice {
        case .some(true):
            deviceRole = "primary"
        case .some(false):
            deviceRole = "linked"
        case .none:
            deviceRole = "unknown"
        }

        var context: [String: Any] = [
            Keys.accountLinked: isWatchLinked,
            Keys.companionRegistered: registrationState.isRegistered,
            Keys.companionDeviceRole: deviceRole,
            Keys.companionRegistrationState: registrationState.logString,
            Keys.canLinkWatch: registrationState.isRegisteredPrimaryDevice || !registrationState.isRegistered,
        ]

        if let threadsData = encode(threads) {
            context[Keys.threadsData] = threadsData
        }
        if let messages, let messagesData = encode(messages) {
            context[Keys.messagesData] = messagesData
        }
        if let messageThreadId {
            context[Keys.messagesThreadId] = messageThreadId
        }
        if let errorMessage {
            context[Keys.errorMessage] = errorMessage
        }

        return context
    }

    private func currentWatchLinkState(registrationState: TSRegistrationState) -> Bool {
        let defaults = UserDefaults.standard
        let persistedLinkState = defaults.object(forKey: Defaults.isWatchLinked).map { _ in
            defaults.bool(forKey: Defaults.isWatchLinked)
        }

        if registrationState.isRegisteredPrimaryDevice {
            return persistedLinkState ?? true
        }

        if let persistedLinkState {
            return persistedLinkState
        }

        #if targetEnvironment(simulator)
        return !registrationState.isRegistered
        #else
        return false
        #endif
    }

    private func setWatchLinked(_ isLinked: Bool) {
        UserDefaults.standard.set(isLinked, forKey: Defaults.isWatchLinked)
    }

    private func threadPayloads(isWatchLinked: Bool) -> [ThreadPayload] {
        guard isWatchLinked else {
            return []
        }

        return SSKEnvironment.shared.databaseStorageRef.read { tx in
            self.liveThreadPayloads(limit: 12, tx: tx)
        }
    }

    private func liveThreadPayloads(limit: Int, tx: DBReadTransaction) -> [ThreadPayload] {
        let threadIds = (try? ThreadFinder().visibleInboxThreadIds(transaction: tx)) ?? []
        return threadIds.prefix(limit).compactMap { threadId in
            guard let thread = TSThread.fetchViaCache(uniqueId: threadId, transaction: tx) else {
                return nil
            }

            let interactionFinder = InteractionFinder(threadUniqueId: threadId)
            let mostRecentInteraction = interactionFinder.mostRecentInteractionForInbox(
                forChatListSorting: false,
                transaction: tx,
            )
            let unreadCount = Int(interactionFinder.unreadCount(transaction: tx))
            let isMarkedUnread = ThreadAssociatedData.fetchOrDefault(for: thread, transaction: tx).isMarkedUnread

            return ThreadPayload(
                id: thread.uniqueId,
                title: SSKEnvironment.shared.contactManagerRef.displayName(for: thread, transaction: tx),
                preview: previewText(for: mostRecentInteraction, tx: tx),
                timestamp: mostRecentInteraction?.timestamp ?? 0,
                unreadCount: max(unreadCount, isMarkedUnread ? 1 : 0),
                isGroup: thread is TSGroupThread,
            )
        }
    }

    private func conversationPayloads(for threadId: String) -> [MessagePayload] {
        return SSKEnvironment.shared.databaseStorageRef.read { tx in
            do {
                let interactionIds = try InteractionFinder(threadUniqueId: threadId).fetchUniqueIdsForConversationView(
                    rowIdFilter: .newest,
                    limit: 24,
                    tx: tx,
                )
                return interactionIds.compactMap { interactionId in
                    guard let interaction = TSInteraction.fetchViaCache(uniqueId: interactionId, transaction: tx) else {
                        return nil
                    }
                    return self.liveMessagePayload(interaction: interaction, tx: tx)
                }
            } catch {
                Logger.warn("Could not enumerate thread messages for watch bridge: \(error)")
                return []
            }
        }
    }

    private func liveMessagePayload(
        interaction: TSInteraction,
        tx: DBReadTransaction,
    ) -> MessagePayload? {
        let text = previewText(for: interaction, tx: tx).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return nil
        }

        let isSystem = interaction is TSInfoMessage || interaction is TSErrorMessage || interaction is TSCall
        let author: String?

        if
            let incomingMessage = interaction as? TSIncomingMessage,
            interaction.thread(tx: tx) is TSGroupThread
        {
            author = SSKEnvironment.shared.contactManagerRef.displayName(
                for: incomingMessage.authorAddress,
                tx: tx,
            ).resolvedValue(useShortNameIfAvailable: true)
        } else if isSystem {
            author = "System"
        } else {
            author = nil
        }

        return MessagePayload(
            id: interaction.uniqueId,
            text: text,
            timestamp: interaction.timestamp,
            isOutgoing: (interaction as? TSMessage)?.isOutgoing ?? false,
            author: author,
            isSystem: isSystem,
        )
    }

    private func previewText(
        for interaction: TSInteraction?,
        tx: DBReadTransaction,
    ) -> String {
        guard let interaction else {
            return ""
        }

        if let message = interaction as? TSMessage {
            return message.conversationListPreviewText(tx).asPlaintext()
        }
        if let previewable = interaction as? OWSPreviewText {
            return previewable.previewText(transaction: tx)
        }
        return ""
    }

    private func handleLinkWatch(
        session: WCSession,
        replyHandler: @escaping ([String: Any]) -> Void,
    ) {
        setWatchLinked(true)
        let context = currentStateContext()
        replyHandler(context)

        do {
            try session.updateApplicationContext(context)
        } catch {
            Logger.warn("Could not refresh watch state after linking: \(error)")
        }
    }

    private func handleConversationRequest(
        threadId: String,
        session: WCSession,
        replyHandler: @escaping ([String: Any]) -> Void,
    ) {
        let messages = conversationPayloads(for: threadId)
        let context = currentStateContext(messages: messages, messageThreadId: threadId)
        replyHandler(context)

        do {
            try session.updateApplicationContext(currentStateContext())
        } catch {
            Logger.warn("Could not refresh watch application context: \(error)")
        }
    }

    private func handleSendMessage(
        threadId: String,
        text: String,
        replyHandler: @escaping ([String: Any]) -> Void,
    ) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            replyHandler(currentStateContext(errorMessage: "Message body is empty."))
            return
        }

        Task {
            do {
                let messageBody = try await DependenciesBridge.shared.attachmentContentValidator
                    .prepareOversizeTextIfNeeded(MessageBody(text: trimmedText, ranges: .empty))

                let sendPromise = try await SSKEnvironment.shared.databaseStorageRef.awaitableWrite { tx throws -> Promise<Void> in
                    guard let thread = TSThread.fetchViaCache(uniqueId: threadId, transaction: tx) else {
                        throw OWSAssertionError("Missing thread on iPhone.")
                    }

                    _ = ThreadUtil.addThreadToProfileWhitelistIfEmptyOrPendingRequest(
                        thread,
                        setDefaultTimerIfNecessary: true,
                        tx: tx,
                    )

                    let unpreparedMessage = UnpreparedOutgoingMessage.build(
                        thread: thread,
                        messageBody: messageBody,
                        quotedReplyDraft: nil,
                        linkPreviewDataSource: nil,
                        transaction: tx,
                    )
                    let preparedMessage = try unpreparedMessage.prepare(tx: tx)
                    return ThreadUtil.enqueueMessagePromise(message: preparedMessage, transaction: tx)
                }

                try await sendPromise.awaitableWithUncooperativeCancellationHandling()

                let messages = self.conversationPayloads(for: threadId)
                replyHandler(self.currentStateContext(messages: messages, messageThreadId: threadId))
                self.pushCurrentState()
            } catch {
                Logger.warn("Could not send message from watch bridge: \(error)")
                replyHandler(self.currentStateContext(errorMessage: "Could not send message from iPhone."))
            }
        }
    }

    private func encode<Value: Encodable>(_ value: Value) -> Data? {
        try? JSONEncoder().encode(value)
    }
}

extension SignalWatchConnectivityBridge: WCSessionDelegate {
    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        if let error {
            Logger.warn("Watch connectivity activation failed: \(error)")
        }
        pushCurrentState()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        if message[Keys.requestStatus] as? Bool == true {
            let context = currentStateContext()
            replyHandler(context)

            do {
                try session.updateApplicationContext(context)
            } catch {
                Logger.warn("Could not refresh watch application context: \(error)")
            }
            return
        }

        if message[Keys.linkWatch] as? Bool == true {
            handleLinkWatch(session: session, replyHandler: replyHandler)
            return
        }

        if let threadId = message[Keys.requestMessagesThreadId] as? String {
            handleConversationRequest(threadId: threadId, session: session, replyHandler: replyHandler)
            return
        }

        if
            let threadId = message[Keys.sendMessageThreadId] as? String,
            let text = message[Keys.sendMessageText] as? String
        {
            handleSendMessage(threadId: threadId, text: text, replyHandler: replyHandler)
            return
        }

        replyHandler(currentStateContext(errorMessage: "Unsupported watch request."))
    }
}
