import SwiftUI
import HerdieCore

struct ChatView: View {
    @Bindable var model: ChatModel
    @State private var showApprove = false
    @State private var openFile: FileRef?
    /// The top-most visible row. Tracking it makes the scroll view keep that row in place when
    /// earlier rows are inserted above it, so paging back doesn't jump.
    @State private var topRowID: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(model.transcript.items) { item in
                        ChatItemRow(item: item).id(item.id)
                            .onAppear { if item.id == model.transcript.items.first?.id { model.topReached() } }
                    }
                    ForEach(model.pendingItems, id: \.id) { pending in let text = pending.text
                        HStack { Spacer(); Text(text).padding(10).background(.blue.opacity(0.2), in: .rect(cornerRadius: 16)).overlay(alignment: .bottomTrailing) { Text("Sending…").font(.caption2).foregroundStyle(.secondary).offset(y: 14) } }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollPosition(id: $topRowID, anchor: .top)
            .background(AppBackground())
            .defaultScrollAnchor(.bottom)
            .overlay(alignment: .top) {
                if model.isLoadingEarlier {
                    ProgressView().controlSize(.small).padding(8).glassEffect(.regular, in: .circle).padding(.top, 8)
                        .accessibilityLabel("Loading earlier messages")
                }
            }
            .overlay { ChatPlaceholder(model: model) }
            .onChange(of: model.transcript.items.last?.id) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: model.pendingItems.count) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
        .environment(\.openFile, OpenFileAction { openFile = $0 })
        .sheet(item: $openFile) { ref in FilePreviewSheet(model: model.previewModel(for: ref)) }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if model.isBlocked {
                    Button { showApprove = true } label: {
                        Label("Needs your approval", systemImage: "hand.raised.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.orange).padding(.horizontal, 12)
                }
                Composer(model: model)
            }
        }
        .navigationTitle(model.terminal?.displayName ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        // Keyed on the instance: a different model for this screen restarts the loop.
        .task(id: ObjectIdentifier(model)) { await model.run { if model.isBlocked { showApprove = true } } }
        .onChange(of: model.isBlocked) { _, blocked in
            // An approval outranks a file preview: close the preview first, then present the sheet.
            if blocked, openFile != nil {
                openFile = nil
                Task { try? await Task.sleep(for: .milliseconds(600)); showApprove = model.isBlocked }
            } else {
                showApprove = blocked
            }
        }
        .sheet(isPresented: $showApprove) { ApproveSheet(model: model) }
    }
}

/// What the chat shows instead of an empty screen: loading, no session, a failed first read, or no messages.
struct ChatPlaceholder: View {
    let model: ChatModel

    var body: some View {
        if model.transcript.items.isEmpty && model.pendingItems.isEmpty {
            switch model.phase {
            case .loading:
                ProgressView("Loading conversation…")
            case .noSession:
                ContentUnavailableView {
                    Label("No Claude session found in this terminal", systemImage: "questionmark.bubble")
                } description: {
                    Text("Claude Code's session file for this terminal wasn't found on the Mac.")
                } actions: {
                    Button("Retry") { Task { await model.refresh() } }
                }
            case .loaded:
                if let error = model.error {
                    ContentUnavailableView {
                        Label("Couldn't load this conversation", systemImage: "exclamationmark.bubble")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Retry") { Task { await model.refresh() } }
                    }
                } else {
                    ContentUnavailableView("No messages yet", systemImage: "bubble.left.and.bubble.right")
                }
            }
        }
    }
}
