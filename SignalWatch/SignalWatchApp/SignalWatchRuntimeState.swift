import Foundation
import Network
import SwiftUI
import WatchConnectivity

struct SignalWatchThread: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let title: String
    let preview: String
    let timestamp: UInt64
    let unreadCount: Int
    let isGroup: Bool
}

struct SignalWatchMessage: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let text: String
    let timestamp: UInt64
    let isOutgoing: Bool
    let author: String?
    let isSystem: Bool
}

@MainActor
final class SignalWatchRuntimeState: NSObject, ObservableObject {
    enum ProvisioningStatus: Equatable {
        case unlinked
        case linked

        var title: String {
            switch self {
            case .unlinked:
                return "Watch not linked"
            case .linked:
                return "Watch linked"
            }
        }

        var detail: String {
            switch self {
            case .unlinked:
                return "The watch has not established a paired Signal session with the iPhone yet."
            case .linked:
                return "This watch is linked to the paired iPhone and can use its Signal account."
            }
        }

        var tint: Color {
            switch self {
            case .unlinked:
                return .yellow
            case .linked:
                return .green
            }
        }
    }

    enum PairingStatus: Equatable {
        case checking
        case noCompanion
        case companionPresent

        var title: String {
            switch self {
            case .checking:
                return "Checking"
            case .noCompanion:
                return "No companion"
            case .companionPresent:
                return "Companion visible"
            }
        }

        var detail: String {
            switch self {
            case .checking:
                return "Waiting for Watch Connectivity."
            case .noCompanion:
                return "No paired Signal iPhone app is visible to the watch yet."
            case .companionPresent:
                return "A paired iPhone companion app is visible to the watch."
            }
        }
    }

    enum CompanionStatus: Equatable {
        case unavailable
        case notInstalled
        case installed
        case reachable

        var title: String {
            switch self {
            case .unavailable:
                return "Unavailable"
            case .notInstalled:
                return "Not installed"
            case .installed:
                return "Installed"
            case .reachable:
                return "Reachable"
            }
        }

        var detail: String {
            switch self {
            case .unavailable:
                return "Waiting for the paired iPhone app."
            case .notInstalled:
                return "Install Signal on the paired iPhone to use the watch app."
            case .installed:
                return "A companion app is installed, but it is not reachable right now."
            case .reachable:
                return "The paired iPhone app is reachable over Watch Connectivity."
            }
        }
    }

    enum CompanionAccountStatus: Equatable {
        case unknown
        case notRegistered
        case registeredPrimary
        case registeredLinked

        var title: String {
            switch self {
            case .unknown:
                return "Unknown"
            case .notRegistered:
                return "Not registered"
            case .registeredPrimary:
                return "Primary device"
            case .registeredLinked:
                return "Linked device"
            }
        }

        var detail: String {
            switch self {
            case .unknown:
                return "Waiting for Signal account state from the paired iPhone."
            case .notRegistered:
                return "Signal is installed on the paired iPhone, but there is no registered account yet."
            case .registeredPrimary:
                return "The paired iPhone is the registered primary Signal device for this watch."
            case .registeredLinked:
                return "Signal on the paired iPhone is itself linked, so watch messaging stays disabled."
            }
        }
    }

    enum NetworkStatus: Equatable {
        case checking
        case offline
        case wifi
        case cellular
        case wired
        case other

        var title: String {
            switch self {
            case .checking:
                return "Checking"
            case .offline:
                return "Offline"
            case .wifi:
                return "Wi-Fi"
            case .cellular:
                return "Cellular"
            case .wired:
                return "Wired"
            case .other:
                return "Other"
            }
        }

        var detail: String {
            switch self {
            case .checking:
                return "Waiting for path updates."
            case .offline:
                return "No active network path."
            case .wifi:
                return "The watch currently has Wi-Fi connectivity."
            case .cellular:
                return "The watch currently has a direct cellular path."
            case .wired:
                return "The watch reports a wired path."
            case .other:
                return "The watch reports a non-standard path type."
            }
        }
    }

    @Published private(set) var provisioningStatus: ProvisioningStatus = .unlinked
    @Published private(set) var pairingStatus: PairingStatus = .checking
    @Published private(set) var companionStatus: CompanionStatus = .unavailable
    @Published private(set) var companionAccountStatus: CompanionAccountStatus = .unknown
    @Published private(set) var networkStatus: NetworkStatus = .checking
    @Published private(set) var threads = [SignalWatchThread]()
    @Published private(set) var lastUpdated = Date()
    @Published var errorMessage: String?
    @Published var canLinkWatch = false
    @Published var isLinkingWatch = false

    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "org.signal.watch.path-monitor")
    private var session: WCSession?
    private var hasActivated = false
    @Published private var messagesByThread = [String: [SignalWatchMessage]]()
    @Published private var sendingThreadIds = Set<String>()

    private enum Keys {
        static let isProvisioned = "SignalWatch.isProvisioned"
        static let requestStatus = "signalRequestStatus"
        static let requestMessagesThreadId = "signalRequestMessagesThreadId"
        static let sendMessageThreadId = "signalSendMessageThreadId"
        static let sendMessageText = "signalSendMessageText"
        static let linkWatch = "signalLinkWatch"

        static let accountLinked = "signalAccountLinked"
        static let companionRegistered = "signalCompanionRegistered"
        static let companionDeviceRole = "signalCompanionDeviceRole"
        static let canLinkWatch = "signalCanLinkWatch"
        static let threadsData = "signalThreadsData"
        static let messagesData = "signalMessagesData"
        static let messagesThreadId = "signalMessagesThreadId"
        static let errorMessage = "signalErrorMessage"
    }

    func activate() {
        guard !hasActivated else {
            refresh()
            return
        }
        hasActivated = true
        refreshProvisioningState()
        startPathMonitor()
        startWatchConnectivity()
        refresh()
    }

    func refresh() {
        refreshProvisioningState()
        refreshWatchConnectivityState()
        requestCompanionStateIfPossible()
        lastUpdated = Date()
    }

    func linkWatch() {
        guard let session, session.isReachable else {
            errorMessage = "Open Signal on the paired iPhone, then try linking again."
            return
        }

        isLinkingWatch = true
        errorMessage = nil
        session.sendMessage([Keys.linkWatch: true]) { [weak self] reply in
            Task { @MainActor in
                self?.isLinkingWatch = false
                self?.consumeSignalCompanionState(reply)
                self?.refreshWatchConnectivityState()
            }
        } errorHandler: { [weak self] error in
            Task { @MainActor in
                self?.isLinkingWatch = false
                self?.errorMessage = "Could not link watch: \(error.localizedDescription)"
            }
        }
    }

    func loadMessages(for threadId: String) {
        guard messagesByThread[threadId] == nil else {
            return
        }
        requestMessages(for: threadId)
    }

    func messages(for threadId: String) -> [SignalWatchMessage] {
        messagesByThread[threadId] ?? []
    }

    func isSendingMessage(to threadId: String) -> Bool {
        sendingThreadIds.contains(threadId)
    }

    func sendMessage(_ text: String, to threadId: String) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            return
        }
        guard let session, session.isReachable else {
            errorMessage = "Open Signal on the paired iPhone to send from the watch."
            return
        }

        sendingThreadIds.insert(threadId)
        errorMessage = nil
        session.sendMessage(
            [
                Keys.sendMessageThreadId: threadId,
                Keys.sendMessageText: trimmedText,
            ]
        ) { [weak self] reply in
            Task { @MainActor in
                self?.sendingThreadIds.remove(threadId)
                self?.consumeSignalCompanionState(reply)
                self?.refreshWatchConnectivityState()
            }
        } errorHandler: { [weak self] error in
            Task { @MainActor in
                self?.sendingThreadIds.remove(threadId)
                self?.errorMessage = "Could not send message: \(error.localizedDescription)"
            }
        }
    }

    private func requestMessages(for threadId: String) {
        guard let session, session.isReachable else {
            return
        }

        session.sendMessage([Keys.requestMessagesThreadId: threadId]) { [weak self] reply in
            Task { @MainActor in
                self?.consumeSignalCompanionState(reply)
                self?.refreshWatchConnectivityState()
            }
        } errorHandler: { [weak self] error in
            Task { @MainActor in
                self?.errorMessage = "Could not load messages: \(error.localizedDescription)"
            }
        }
    }

    private func refreshProvisioningState() {
        provisioningStatus = UserDefaults.standard.bool(forKey: Keys.isProvisioned) ? .linked : .unlinked
    }

    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.networkStatus = Self.networkStatus(for: path)
                self?.lastUpdated = Date()
            }
        }
        pathMonitor.start(queue: pathQueue)
    }

    private func startWatchConnectivity() {
        guard WCSession.isSupported() else {
            pairingStatus = .noCompanion
            companionStatus = .unavailable
            return
        }

        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session
        refreshWatchConnectivityState()
        requestCompanionStateIfPossible()
    }

    private func refreshWatchConnectivityState() {
        guard let session else {
            pairingStatus = .checking
            companionStatus = .unavailable
            return
        }

        if session.isReachable {
            pairingStatus = .companionPresent
            companionStatus = .reachable
        } else if session.isCompanionAppInstalled {
            pairingStatus = .companionPresent
            companionStatus = .installed
        } else {
            pairingStatus = .noCompanion
            companionStatus = .notInstalled
        }
    }

    private func consumeSignalCompanionState(_ context: [String: Any]) {
        if let isProvisioned = context[Keys.accountLinked] as? Bool {
            UserDefaults.standard.set(isProvisioned, forKey: Keys.isProvisioned)
            refreshProvisioningState()
        }

        if let isRegistered = context[Keys.companionRegistered] as? Bool {
            let deviceRole = (context[Keys.companionDeviceRole] as? String) ?? "unknown"

            if !isRegistered {
                companionAccountStatus = .notRegistered
            } else if deviceRole == "primary" {
                companionAccountStatus = .registeredPrimary
            } else if deviceRole == "linked" {
                companionAccountStatus = .registeredLinked
            } else {
                companionAccountStatus = .unknown
            }
        }

        if let canLinkWatch = context[Keys.canLinkWatch] as? Bool {
            self.canLinkWatch = canLinkWatch
        }
        self.errorMessage = context[Keys.errorMessage] as? String
        if let threads = decode([SignalWatchThread].self, from: context[Keys.threadsData]) {
            self.threads = threads
        } else if provisioningStatus == .unlinked {
            self.threads = []
            self.messagesByThread.removeAll()
        }
        if
            let threadId = context[Keys.messagesThreadId] as? String,
            let messages = decode([SignalWatchMessage].self, from: context[Keys.messagesData])
        {
            messagesByThread[threadId] = messages
        }
        lastUpdated = Date()
    }

    private func requestCompanionStateIfPossible() {
        guard let session, session.isReachable else {
            return
        }

        session.sendMessage([Keys.requestStatus: true]) { [weak self] reply in
            Task { @MainActor in
                self?.consumeSignalCompanionState(reply)
                self?.refreshWatchConnectivityState()
            }
        } errorHandler: { [weak self] error in
            Task { @MainActor in
                self?.errorMessage = "Could not request Signal state from the paired iPhone: \(error.localizedDescription)"
            }
        }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from rawValue: Any?) -> Value? {
        guard let data = rawValue as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func networkStatus(for path: NWPath) -> NetworkStatus {
        guard path.status == .satisfied else {
            return .offline
        }
        if path.usesInterfaceType(.cellular) {
            return .cellular
        }
        if path.usesInterfaceType(.wifi) {
            return .wifi
        }
        if path.usesInterfaceType(.wiredEthernet) {
            return .wired
        }
        return .other
    }
}

extension SignalWatchRuntimeState: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        Task { @MainActor in
            self.refreshWatchConnectivityState()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.refreshWatchConnectivityState()
            self.lastUpdated = Date()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            self.consumeSignalCompanionState(applicationContext)
            self.refreshWatchConnectivityState()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.consumeSignalCompanionState(message)
            self.refreshWatchConnectivityState()
        }
    }
}
