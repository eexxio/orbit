import SwiftUI
import Foundation

/// One chat on the wrist: the last few turns, a streamed reply, and the input line. The message
/// model, the streaming and the approval state are the phone's own `LiveChat`; only the drawing is
/// different, so a chat opened here is the same chat the phone has.
struct WatchChatView: View {
    let key: String?

    @State private var live: LiveChat?
    @State private var draft = ""
    @State private var showApproval = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let live {
                transcript(live)
                input(live)
            } else {
                ProgressView().frame(maxHeight: .infinity)
            }
        }
        .navigationTitle("chat")
        .task { await open() }
        .onChange(of: live?.approval) { _, approval in
            guard approval != nil else { return }
            showApproval = true
            WatchHaptics.notify()
        }
        .onChange(of: live?.isGenerating) { was, isGenerating in
            if was == true, isGenerating == false { WatchHaptics.tap() }
        }
        .sheet(isPresented: $showApproval) {
            if let chat = live, let approval = chat.approval {
                WatchApprovalView(live: chat, approval: approval)
            }
        }
    }

    // MARK: Transcript

    private func transcript(_ live: LiveChat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(live.messages) { message in
                        WatchBubble(message: message).id(message.id)
                    }
                    if live.isGenerating { ThinkingRow() .id("thinking") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
            }
            .onChange(of: live.messages.count) { _, _ in scrollToEnd(proxy, live) }
            .onChange(of: live.messages.last?.text) { _, _ in scrollToEnd(proxy, live) }
            .onAppear { scrollToEnd(proxy, live) }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy, _ live: LiveChat) {
        withAnimation(.easeOut(duration: 0.15)) {
            if live.isGenerating { proxy.scrollTo("thinking", anchor: .bottom) }
            else if let last = live.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
        }
    }

    // MARK: Input

    private func input(_ live: LiveChat) -> some View {
        HStack(spacing: 4) {
            if live.approval != nil {
                Button {
                    showApproval = true
                } label: {
                    Label("Approval", systemImage: "lock.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
            if live.isGenerating {
                Button {
                    live.stop()
                } label: {
                    Label("Stop", systemImage: "stop.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                Spacer()
            } else {
                TextField("Ask", text: $draft)
                    .focused($typing)
                    .font(.footnote)
                    .onSubmit { send(live) }
                Button {
                    send(live)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                        .foregroundStyle(canSend ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }
        }
        .padding(.top, 2)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send(_ live: LiveChat) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        typing = false
        live.send(text)
    }

    private func open() async {
        guard live == nil else { return }
        let chat = HermesClient.shared.liveChat(for: key)
        live = chat
        await chat.loadHistory()
        // A pending approval only shows up once the socket is attached, and the whole point of the
        // watch is seeing it without typing anything first.
        await chat.attachIfNeeded()
    }
}

/// The markdown-free bubble: a wrist shows words, not layout.
struct WatchBubble: View {
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case "user":
            Text(message.text)
                .font(.footnote)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.28), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case "tool":
            Label(message.tool?.name ?? "tool", systemImage: message.tool?.isDone == true ? "checkmark.circle" : "gearshape")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case "reasoning":
            EmptyView()
        default:
            Text(message.text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The pause before the first word, and the gap while a tool runs.
struct ThinkingRow: View {
    var body: some View {
        HStack(spacing: 5) {
            ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
            Text("working").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}
