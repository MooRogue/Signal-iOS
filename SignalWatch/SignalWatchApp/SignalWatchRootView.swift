import SwiftUI

private enum WatchMessagesTheme {
    static let accent = Color(red: 0.06, green: 0.48, blue: 0.98)
    static let accentSoft = Color(red: 0.18, green: 0.57, blue: 1.0)
    static let incomingBubble = Color(red: 0.16, green: 0.16, blue: 0.19)
    static let rowFill = Color.white.opacity(0.06)
    static let rowBorder = Color.white.opacity(0.06)
    static let secondaryFill = Color.white.opacity(0.12)
    static let canvasTop = Color(red: 0.01, green: 0.03, blue: 0.08)
    static let canvasBottom = Color.black
}

struct SignalWatchRootView: View {
    @StateObject private var runtime = SignalWatchRuntimeState()

    var body: some View {
        NavigationStack {
            Group {
                if runtime.provisioningStatus == .linked {
                    inboxView
                } else {
                    onboardingView
                }
            }
            .navigationTitle("Messages")
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(.black.opacity(0.92), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .task {
                runtime.activate()
            }
        }
        .tint(WatchMessagesTheme.accent)
    }

    private var onboardingView: some View {
        List {
            Section {
                LinkStatusBanner(runtime: runtime)
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .listRowBackground(Color.clear)

            Section("Companion") {
                StatusRow(
                    title: "Paired iPhone",
                    value: runtime.pairingStatus.title,
                    detail: runtime.pairingStatus.detail
                )
                StatusRow(
                    title: "Signal on iPhone",
                    value: runtime.companionStatus.title,
                    detail: runtime.companionStatus.detail
                )
                StatusRow(
                    title: "Account on iPhone",
                    value: runtime.companionAccountStatus.title,
                    detail: runtime.companionAccountStatus.detail
                )
            }

            if let errorMessage = runtime.errorMessage {
                Section {
                    ErrorCard(message: errorMessage)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
            }

            Section {
                Button {
                    runtime.linkWatch()
                } label: {
                    HStack(spacing: 8) {
                        if runtime.isLinkingWatch {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "applewatch.radiowaves.left.and.right")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        Text(runtime.isLinkingWatch ? "Linking" : "Link with iPhone")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundStyle(.white)
                    .background(
                        Capsule()
                            .fill(WatchMessagesTheme.accent)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!runtime.canLinkWatch || runtime.isLinkingWatch)

                Button("Refresh status") {
                    runtime.refresh()
                }
                .foregroundStyle(WatchMessagesTheme.accentSoft)
            } header: {
                Text("Actions")
            } footer: {
                Text("This watch app uses the paired iPhone for Signal messaging. Sign into Signal on the phone to use the watch.")
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.carousel)
        .scrollContentBackground(.hidden)
        .background(messagesBackground)
    }

    private var inboxView: some View {
        List {
            if let errorMessage = runtime.errorMessage {
                Section {
                    ErrorCard(message: errorMessage)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
            }

            Section {
                if runtime.threads.isEmpty {
                    EmptyChatsCard()
                } else {
                    ForEach(runtime.threads) { thread in
                        NavigationLink {
                            SignalWatchConversationView(runtime: runtime, thread: thread)
                        } label: {
                            ThreadRow(thread: thread)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } footer: {
                Text("Linked to the paired iPhone. Pull new messages with refresh.")
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.carousel)
        .scrollContentBackground(.hidden)
        .background(messagesBackground)
        .refreshable {
            runtime.refresh()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    runtime.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(WatchMessagesTheme.accent)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var messagesBackground: some View {
        LinearGradient(
            colors: [WatchMessagesTheme.canvasTop, WatchMessagesTheme.canvasBottom],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

private struct SignalWatchConversationView: View {
    @ObservedObject var runtime: SignalWatchRuntimeState
    let thread: SignalWatchThread
    @State private var isPresentingComposer = false

    private var messages: [SignalWatchMessage] {
        runtime.messages(for: thread.id)
    }

    private var lastMessageID: String? {
        messages.last?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if messages.isEmpty {
                        EmptyConversationCard()
                    } else {
                        ForEach(messages) { message in
                            MessageRow(message: message)
                                .id(message.id)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(
                    colors: [WatchMessagesTheme.canvasTop, WatchMessagesTheme.canvasBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .safeAreaInset(edge: .bottom) {
                composerLauncher
            }
            .refreshable {
                runtime.refresh()
                runtime.loadMessages(for: thread.id)
            }
            .navigationTitle(thread.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        runtime.refresh()
                        runtime.loadMessages(for: thread.id)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(
                                Circle()
                                    .fill(WatchMessagesTheme.accent)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .task(id: thread.id) {
                runtime.loadMessages(for: thread.id)
                await Task.yield()
                scrollToBottom(using: proxy, animated: false)
            }
            .onChange(of: lastMessageID) { _, _ in
                scrollToBottom(using: proxy)
            }
            .sheet(isPresented: $isPresentingComposer) {
                SignalWatchComposeView(runtime: runtime, thread: thread)
            }
        }
    }

    private var composerLauncher: some View {
        Button {
            isPresentingComposer = true
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Text("Send")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                ZStack {
                    Circle()
                        .fill(
                            runtime.isSendingMessage(to: thread.id)
                                ? WatchMessagesTheme.secondaryFill
                                : WatchMessagesTheme.accent
                        )
                    if runtime.isSendingMessage(to: thread.id) {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 34, height: 34)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(WatchMessagesTheme.incomingBubble)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(WatchMessagesTheme.rowBorder, lineWidth: 1)
                )
            )
        }
        .buttonStyle(.plain)
        .disabled(runtime.isSendingMessage(to: thread.id))
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .background(.black.opacity(0.9))
    }

    private func scrollToBottom(using proxy: ScrollViewProxy, animated: Bool = true) {
        guard let lastMessageID else { return }

        let performScroll = {
            proxy.scrollTo(lastMessageID, anchor: .bottom)
        }

        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.18)) {
                    performScroll()
                }
            } else {
                performScroll()
            }
        }
    }
}

private struct SignalWatchComposeView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var runtime: SignalWatchRuntimeState
    let thread: SignalWatchThread
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                TextField("Signal message", text: $draft, axis: .vertical)
                    .font(.system(size: 15))
                    .lineLimit(4...)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(WatchMessagesTheme.incomingBubble)
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(WatchMessagesTheme.rowBorder, lineWidth: 1)
                            )
                    )
                    .submitLabel(.send)
                    .focused($isFocused)
                    .onSubmit {
                        send()
                    }

                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                LinearGradient(
                    colors: [WatchMessagesTheme.canvasTop, WatchMessagesTheme.canvasBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle(thread.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    if runtime.isSendingMessage(to: thread.id) {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Button("Send") {
                            send()
                        }
                        .disabled(trimmedDraft.isEmpty)
                    }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(.black.opacity(0.92), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .task {
                isFocused = true
            }
        }
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func send() {
        let text = trimmedDraft
        guard !text.isEmpty else { return }
        runtime.sendMessage(text, to: thread.id)
        dismiss()
    }
}

private struct LinkStatusBanner: View {
    @ObservedObject var runtime: SignalWatchRuntimeState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(runtime.provisioningStatus.tint)
                    .frame(width: 10, height: 10)
                Text(runtime.provisioningStatus.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text(runtime.provisioningStatus.detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(WatchMessagesTheme.rowBorder, lineWidth: 1)
                )
        )
    }
}

private struct ThreadRow: View {
    let thread: SignalWatchThread

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            AvatarView(title: thread.title, size: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(thread.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(timestampText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text(thread.preview.isEmpty ? "No messages yet" : thread.preview)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    if thread.unreadCount > 0 {
                        Text("\(thread.unreadCount)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(WatchMessagesTheme.accent)
                            )
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(WatchMessagesTheme.rowFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(WatchMessagesTheme.rowBorder, lineWidth: 1)
                )
        )
    }

    private var timestampText: String {
        guard thread.timestamp > 0 else { return "" }
        return Date(timeIntervalSince1970: TimeInterval(thread.timestamp) / 1000).formatted(
            .dateTime.hour(.defaultDigits(amPM: .omitted)).minute()
        )
    }
}

private struct MessageRow: View {
    let message: SignalWatchMessage

    var body: some View {
        VStack(
            alignment: message.isOutgoing ? .trailing : .leading,
            spacing: 4
        ) {
            if let author = message.author, !message.isOutgoing {
                Text(author)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }

            Text(message.text)
                .font(.system(size: 15))
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(bubbleShape.fill(bubbleColor))
                .frame(maxWidth: .infinity, alignment: message.isOutgoing ? .trailing : .leading)

            if message.timestamp > 0 {
                Text(timestampText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 1)
    }

    private var bubbleShape: UnevenRoundedRectangle {
        if message.isOutgoing {
            return UnevenRoundedRectangle(
                topLeadingRadius: 18,
                bottomLeadingRadius: 18,
                bottomTrailingRadius: 6,
                topTrailingRadius: 18,
                style: .continuous
            )
        } else {
            return UnevenRoundedRectangle(
                topLeadingRadius: 18,
                bottomLeadingRadius: 6,
                bottomTrailingRadius: 18,
                topTrailingRadius: 18,
                style: .continuous
            )
        }
    }

    private var bubbleColor: Color {
        if message.isSystem {
            return WatchMessagesTheme.secondaryFill
        }
        if message.isOutgoing {
            return WatchMessagesTheme.accent
        }
        return WatchMessagesTheme.incomingBubble
    }

    private var foregroundColor: Color {
        message.isOutgoing ? .white : .white
    }

    private var timestampText: String {
        Date(timeIntervalSince1970: TimeInterval(message.timestamp) / 1000).formatted(
            .dateTime.hour(.defaultDigits(amPM: .omitted)).minute()
        )
    }
}

private struct EmptyChatsCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("No conversations yet")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Text("Open Signal on the paired iPhone and refresh the watch.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(WatchMessagesTheme.rowFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(WatchMessagesTheme.rowBorder, lineWidth: 1)
                )
        )
    }
}

private struct EmptyConversationCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("No messages loaded")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Text("Refresh on the iPhone or reopen this conversation.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(WatchMessagesTheme.rowFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(WatchMessagesTheme.rowBorder, lineWidth: 1)
                )
        )
    }
}

private struct ErrorCard: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundStyle(.red.opacity(0.95))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.red.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color.red.opacity(0.2), lineWidth: 1)
                    )
            )
    }
}

private struct AvatarView: View {
    let title: String
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [WatchMessagesTheme.accentSoft, WatchMessagesTheme.accent],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
    }

    private var initials: String {
        let parts = title
            .split(separator: " ")
            .prefix(2)
            .compactMap { $0.first }
        let value = String(parts)
        return value.isEmpty ? "S" : value.uppercased()
    }
}

private struct StatusRow: View {
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    SignalWatchRootView()
}
