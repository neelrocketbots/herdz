import SwiftUI
import HerdieCore

struct ChatView: View {
    @Bindable var model: ChatModel
    @State private var showApprove = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if model.hasEarlier {
                        Button("Load earlier") { Task { await model.loadEarlier() } }.frame(maxWidth: .infinity)
                    }
                    ForEach(model.transcript.items) { ChatItemRow(item: $0).id($0.id) }
                    ForEach(model.pendingItems, id: \.id) { pending in let text = pending.text
                        HStack { Spacer(); Text(text).padding(10).background(.blue.opacity(0.2), in: .rect(cornerRadius: 16)).overlay(alignment: .bottomTrailing) { Text("Sending…").font(.caption2).foregroundStyle(.secondary).offset(y: 14) } }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
            }
            .background(AppBackground())
            .defaultScrollAnchor(.bottom)
            .onChange(of: model.transcript.items.last?.id) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: model.pendingItems.count) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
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
        .onChange(of: model.isBlocked) { _, blocked in showApprove = blocked }
        .sheet(isPresented: $showApprove) { ApproveSheet(model: model) }
    }
}
