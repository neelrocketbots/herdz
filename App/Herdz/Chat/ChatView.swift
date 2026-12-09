import SwiftUI
import HerdzCore

struct ChatView: View {
    @State private var copied = CopiedFlash()
    @Bindable var model: ChatModel
    /// The screen just below this chat in the stack. When it is this chat's own space, the link is hidden:
    /// it would only deepen the stack.
    var routeBelow: Route?
    @Environment(AppModel.self) private var app
    @Environment(Preferences.self) private var prefs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showApprove = false
    /// Pushed once the approve sheet is gone (its Terminal button).
    @State private var routeAfterApprove: Route?
    /// The prompt whose sheet Terminal closed: coming Back to it opens the sheet again.
    @State private var reopenApproveFor: PromptStamp?
    @State private var openFile: FileRef?
    @State private var showFooter = false
    /// The sheet for a dialog open on the Mac (`/model`, `/config`, …).
    @State private var showDialog = false
    @State private var openSubagentID: String?
    /// Subagents and background commands; a subagent picked there opens once the sheet is gone.
    @State private var showActivity = false
    @State private var subagentAfterActivity: String?
    /// The delayed approve-sheet presentation after a file preview is closed for an approval.
    @State private var handoff: Task<Void, Never>?
    /// The top-most visible row. Tracking it makes the scroll view keep that row in place when
    /// earlier rows are inserted above it, so paging back doesn't jump. Used only while scrolled away:
    /// at the end it is cleared, or it would hold that row in place and pull the list off the bottom.
    @State private var topRowID: String?
    /// The rows on screen. Filled once the screen is up, not while it is built for the push (a scroll
    /// view built with its rows mid-push keeps stale safe-area insets and stops short of the bottom), and
    /// not changed while the list is dragged or decelerating: a scroll view in motion doesn't keep its
    /// rows in place when a page is inserted above, so the screen jumped ~140 messages back.
    @State private var rows: [ChatItem] = []
    @State private var showRows = false
    @State private var isScrolling = false
    /// The first row's onAppear also fires during the first layout (from the top, before the scroll to
    /// the bottom). Paging back waits until the user has scrolled.
    @State private var userScrolled = false
    /// The end of the list is on screen.
    @State private var atBottom = true
    /// The user scrolled up and left it there. Until then size changes keep the bottom in place and new
    /// messages scroll into view; after, the top row stays put and the jump button counts new messages.
    /// (Not `!atBottom`: a reply growing the list leaves the bottom for a moment without the user moving.)
    @State private var scrolledAway = false
    /// The user touched the list since it was last still. Only then does stopping off the end count as
    /// scrolling away: a scroll to the end can stop short (a new row measured taller than estimated).
    @State private var userMoved = false
    /// The last geometry had the viewport past the end of the content.
    @State private var pastEnd = false
    /// Open disclosure rows by item id, and whether the bottom anchor is suspended while one resizes.
    @State private var expandedRows: Set<String> = []
    @State private var holdAnchor = false
    @State private var holdTask: Task<Void, Never>?
    /// A re-pin to the end that had to wait (the keyboard hid during a drag; a reply came during the expand hold).
    @State private var repinPending = false
    @State private var repinTick = 0
    @FocusState private var composerFocused: Bool
    /// When the composer last lost focus: blocking disables it, which drops focus in the same update.
    @State private var focusLostAt: ContinuousClock.Instant?
    /// The last message seen at the bottom; messages after it are counted on the jump button.
    @State private var lastSeenID: String?
    /// On-device dictation into the draft (the composer's mic).
    @State private var dictation = Dictation()
    /// When Claude last started working: Stop ignores taps for a moment after it appears (`StopGuard`).
    @State private var workingSince: Date?
    @State private var stops = 0

    /// Opens or closes a disclosure row. The bottom anchor is suspended for the animation, so the header
    /// that was tapped stays put and the content opens or closes below it.
    private func setExpanded(_ id: String, _ open: Bool) {
        holdAnchor = true
        holdTask?.cancel()
        holdTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            holdAnchor = false
            if repinPending, !scrolledAway { repinTick += 1 }
            repinPending = false
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
            if open { expandedRows.insert(id) } else { expandedRows.remove(id) }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(rows) { item in
                        ChatItemRow(item: item).id(item.id)
                            .onAppear { if userScrolled, item.id == rows.first?.id { model.topReached() } }
                    }
                    let pendingItems = model.pendingItems
                    // Send now and Edit act on the whole queue: once, on the last queued bubble.
                    let lastQueued = pendingItems.last(where: \.queued)?.id
                    ForEach(pendingItems, id: \.id) { pending in PendingBubble(pending: pending, model: model, showsActions: pending.id == lastQueued) }
                    Color.clear.frame(height: 1).id("bottom")
                        // Checked over 32 pt reaching up into the last row, so a list a few points short of
                        // the end still counts as at the bottom.
                        .background(alignment: .bottom) {
                            Color.clear.frame(height: 32)
                                .onScrollVisibilityChange(threshold: 0.5) { visible in
                                    atBottom = visible
                                    if visible { scrolledAway = false; lastSeenID = rows.last?.id }
                                }
                        }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollPosition(id: $topRowID, anchor: .top)
            .accessibilityIdentifier("chatList")
            .background(ChatBackground())
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .alignment)
            .defaultScrollAnchor(scrolledAway || holdAnchor ? nil : .bottom, for: .sizeChanges)
            .scrollDismissesKeyboard(.interactively)
            // Simultaneous, so links, tool cards and buttons still get their taps.
            .simultaneousGesture(TapGesture().onEnded { composerFocused = false })
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { userScrolled = true }
                if phase == .tracking || phase == .interacting || phase == .decelerating { userMoved = true }
                isScrolling = phase != .idle
                if phase == .idle {
                    let settled = ChatScroll.settle(userMoved: userMoved, atBottom: atBottom, scrolledAway: scrolledAway)
                    userMoved = false
                    scrolledAway = settled.scrolledAway
                    if settled.repin { repinPending = true }
                    if pastEnd || (repinPending && !scrolledAway && !holdAnchor) { proxy.scrollTo("bottom", anchor: .bottom) }
                    if !holdAnchor { repinPending = false }
                }
                if !isScrolling, showRows { show(model.transcript.items, proxy: proxy) }
            }
            // A viewport past the end of the content is a blank screen: put it back on the end.
            .onScrollGeometryChange(for: Bool.self) { g in
                ChatScroll.isPastEnd(offsetY: g.contentOffset.y, contentHeight: g.contentSize.height,
                                     viewportHeight: g.containerSize.height, insetBottom: g.contentInsets.bottom)
            } action: { _, past in
                pastEnd = past
                // Only when still: a bounce at the end is past the end on purpose.
                if past, !isScrolling { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            // The keyboard showing or hiding resizes the viewport; at the end, stay on the end without animating.
            .onScrollGeometryChange(for: CGFloat.self) { g in g.containerSize.height + g.contentInsets.bottom } action: { old, new in
                guard old != new, !scrolledAway else { return }
                guard !isScrolling, !holdAnchor else { repinPending = true; return }
                var t = Transaction(animation: nil)
                t.disablesAnimations = true
                withTransaction(t) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .top) {
                if model.isLoadingEarlier {
                    ProgressView().controlSize(.small).padding(8).glassEffect(.regular, in: .circle).padding(.top, 8)
                        .accessibilityLabel("Loading earlier messages")
                }
            }
            // Only while the list is still: during a drag or fling it would move under the finger, and on the
            // way down after a tap it has nothing left to do.
            .overlay(alignment: .bottom) {
                let showJump = showRows && scrolledAway && !isScrolling
                ZStack {
                    if showJump {
                        JumpToLatestButton(unseen: unseenCount) { jumpToLatest(proxy) }
                        .padding(.bottom, 12)
                    }
                }
                .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0.25), value: showJump)
            }
            .overlay { ChatPlaceholder(model: model, showThinking: prefs.showThinking, showTools: prefs.showTools) }
            .task { if showRows { show(model.transcript.items, proxy: proxy) } else { rows = ChatRowFilter.visible(model.transcript.items, showThinking: prefs.showThinking, showTools: prefs.showTools, keepToolID: model.awaitingToolID); showRows = true } }
            .onChange(of: repinTick) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: prefs.showThinking) { _, _ in if showRows, !isScrolling { show(model.transcript.items, proxy: proxy) } }
            .onChange(of: prefs.showTools) { _, _ in if showRows, !isScrolling { show(model.transcript.items, proxy: proxy) } }
            .onChange(of: model.awaitingToolID) { _, _ in if showRows, !isScrolling { show(model.transcript.items, proxy: proxy) } }
            .onChange(of: model.transcript.items) { _, items in
                if holdAnchor, !scrolledAway { repinPending = true }
                if showRows, !isScrolling { show(items, proxy: proxy) } }
            .onChange(of: rows.first?.id) { old, _ in
                // A page landed above. Scrolled up, `scrollPosition` keeps the top row in place (rows only
                // change while the list is still). At the end, stay there: the bottom anchor lets go as soon
                // as the list is a point or two off the end, and the list then showed the page's oldest rows.
                // After this update's layout, so the end is where the new rows put it.
                if old != nil, !scrolledAway { Task { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            .onChange(of: rows.last?.id) { old, _ in
                if old == nil {
                    proxy.scrollTo("bottom", anchor: .bottom)       // first content: straight to the end
                } else if !scrolledAway {
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
                    lastSeenID = rows.last?.id
                }
            }
            .onChange(of: model.pendingItems.count) { old, new in
                // Your own send always goes to the end.
                if new > old { withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
        }
        .environment(\.copiedFlash, copied)
        .environment(\.openFile, OpenFileAction { openFile = $0 })
        .environment(\.subagents, model.subagents)
        .environment(\.openSubagent, OpenSubagentAction { openSubagentID = $0 })
        .navigationDestination(item: $openSubagentID) { id in
            if let sub = model.subagentChatModel(for: id) { SubagentChatView(model: sub, main: model) }
        }
        .sheet(isPresented: $showFooter) { TerminalFooterSheet(model: model) }
        .sheet(isPresented: $showActivity, onDismiss: {
            if let id = subagentAfterActivity { subagentAfterActivity = nil; openSubagentID = id }
        }) {
            ActivitySheet(model: model) { id in subagentAfterActivity = id; showActivity = false }
        }
        #if DEBUG
        .onAppear {
            // Screenshot hooks: `-herdzPreviewFooter` opens the footer, `-herdzPreviewSubagentChat` the first subagent.
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-herdzPreviewFooter") { showFooter = true }
            if args.contains("-herdzPreviewSubagentChat") { openSubagentID = PreviewScreen.argument(after: "-herdzPreviewSubagentID") ?? "a1" }
            if args.contains("-herdzPreviewActivity") { showActivity = true }
            // `-herdzPreviewDialog`: the preview screen shows /cost's dialog (the chip); `-herdzPreviewDialogSheet` opens it.
            if args.contains("-herdzPreviewDialog") {
                Task { await model.checkForDialog(); if args.contains("-herdzPreviewDialogSheet") { showDialog = true } }
            }
        }
        #endif
        .environment(\.githubRepo, model.githubRepo)
        .environment(\.agentWorking, model.isWorking)
        .environment(\.awaitingToolID, model.awaitingToolID)
        .environment(\.backgroundToolIDs, model.backgroundToolIDs)
        .environment(\.pastedImages, model.pastedImages)
        .environment(\.rowExpansion, RowExpansion(open: expandedRows, set: setExpanded))
        .herdzLinks(openFile: OpenFileAction { openFile = $0 })
        .task(id: model.previewCwd) { await model.loadGitHubRepo() }
        .task(id: model.previewCwd) { await model.loadCommands() }
        // Typing `/` refreshes a stale list in the background; the cached one shows meanwhile.
        .onChange(of: model.draft.hasPrefix("/")) { _, slash in if slash { Task { await model.loadCommands() } } }
        .sheet(item: $openFile) { ref in FilePreviewSheet(model: model.previewModel(for: ref)) }
        // A bar, like the top: the scroll edge effect fades text scrolling under the floating composer card.
        .safeAreaBar(edge: .bottom) {
            Composer(model: model, focused: $composerFocused, isOnline: online, dictation: dictation) {
                // Subagents and background commands still running: first in the card. Its -8 pt bottom
                // tuck was for the old bar; inside the card it sits in the stack's own spacing.
                if model.subagents.runningCount + model.backgroundTasks.count(where: \.isRunning) > 0 {
                    ActivityRunningLine(subagents: model.subagents, tasks: model.backgroundTasks) { showActivity = true }
                        .padding(.bottom, 8)
                }
                if let notice = ConnectionNotice.make(for: app.connectionState, includeConnecting: true, includeFailure: true) {
                    ConnectionNoticePanel(notice: notice) { Task { await app.restartConnection() } }
                }
                if let note = model.answerNote {
                    ComposerNotice(symbol: "checkmark.circle.fill") { Text(note.text) }
                        .task(id: note.id) { try? await Task.sleep(for: .seconds(4)); guard !Task.isCancelled else { return }; model.clearAnswerNote() }
                }
                if let note = model.queueNote {
                    ComposerNotice(symbol: "paperplane.fill") { Text(note) }
                        .task(id: note) { try? await Task.sleep(for: .seconds(3)); guard !Task.isCancelled else { return }; model.clearQueueNote() }
                }
                if model.dialog != nil, !model.isBlocked {
                    DialogChip(open: { showDialog = true }, escape: { Task { await model.pressDialogKey(.esc) } },
                               busy: model.isPressingDialogKey, command: model.dialogCommand)
                }
            } approve: {
                if model.isBlocked {
                    Button { showApprove = true } label: {
                        Label(model.prompts.bar.title, systemImage: model.prompts.bar.symbol).font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(Color(rgb: Palette.needsYouText))
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Color(rgb: Palette.needsYouFill))
                }
            }
            // Just above the inset, so it shows over the replies whichever part of a tall one was tapped.
            .overlay(alignment: .top) { CopiedCapsule(flash: copied).alignmentGuide(.top) { $0[.bottom] + 8 } }
        }
        // The back button's title on the next screen; the bar shows `ChatTitleCapsule` instead.
        .navigationTitle(model.name)
        .navigationBarTitleDisplayMode(.inline)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        // Back online: read again at once, which also clears the "Not connected" error.
        .onChange(of: app.connectionState?.isOnline, initial: true) { _, online in
            model.setOnline(online ?? false)
            if online == true { Task { await model.refresh() } }
            // A prompt that came while offline opens now (still once per prompt).
            if online == true, model.isBlocked { blockedChanged(true) }
        }
        .toolbar { chatToolbar }
        .onChange(of: model.isWorking, initial: true) { _, working in workingSince = working ? .now : nil }
        .haptic(.impact(weight: .medium), trigger: stops)
        // Keyed on the instance: a different model for this screen restarts the loop.
        .task(id: ObjectIdentifier(model)) {
            await model.run {
                if model.isBlocked, !otherSheetOpen, model.takeReviewRequest() || (typingAllowsPresent && claimAutoPresent()) { showApprove = true }
            }
        }
        .onChange(of: composerFocused) { _, focused in if !focused { focusLostAt = .now } }
        // Edit put the queued text in the draft: carry on typing.
        .onChange(of: model.focusTick) { _, _ in composerFocused = true }
        .haptic(.warning, trigger: model.isBlocked) { _, blocked in blocked }
        .haptic(.success, trigger: model.answerNote?.id) { _, id in id != nil }
        .onChange(of: model.isBlocked) { _, blocked in blockedChanged(blocked) }
        // Prompt B straight after A, with no unblock between: the same once-per-prompt path.
        .onChange(of: model.blockedPrompt) { old, new in
            if old != nil, new != nil, model.isBlocked { blockedChanged(true) }
        }
        // The model asks for the sheet when a send found a dialog, or a `/` command opened one.
        .onChange(of: model.dialogShown) { _, _ in if model.dialog != nil, !model.isBlocked, !showApprove { showDialog = true } }
        .sheet(isPresented: $showDialog) { DialogSheet(model: model) }
        .onDisappear { handoff?.cancel(); handoff = nil }
        .onAppear {
            app.banners.appeared(model.terminalID)
            if model.isBlocked, model.takeReviewRequest() { showApprove = true }
            if let p = reopenApproveFor, model.isBlocked, model.blockedPrompt == p, online, !otherSheetOpen { showApprove = true }
            reopenApproveFor = nil
        }
        .onDisappear { app.banners.disappeared(model.terminalID) }
        .sheet(isPresented: $showApprove, onDismiss: {
            if let route = routeAfterApprove { routeAfterApprove = nil; app.push(route) }
        }) {
            ApproveSheet(model: model, openTerminal: {
                routeAfterApprove = .terminal(model.terminalID)
                reopenApproveFor = model.blockedPrompt
                showApprove = false
            })
        }
    }

    /// The title capsule; then the context ring and More (Activity inside it, its running count as More's badge).
    @ToolbarContentBuilder private var chatToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // What Claude is doing, then where the chat is when the title is the session's name.
            ChatTitleCapsule(title: model.name, subtitle: [model.agent.statusText, model.subtitle].compactMap { $0 }.joined(separator: " · "))
        }
        .sharedBackgroundVisibility(.hidden)
        if let meter = model.contextMeter {
            ToolbarItem(placement: .topBarTrailing) {
                ContextRing(meter: meter, open: model.canReadFooter ? { showFooter = true } : nil)
            }
        }
        // Activity lives in More, with the running count as the button's badge: a third button in the
        // trailing capsule squeezed the title to "resp…". While anything runs the composer's line opens it too.
        let tasks = model.backgroundTasks
        let running = model.subagents.runningCount + tasks.count(where: \.isRunning)
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                // Model, context, branch and PR: what the status strip used to show.
                ChatInfoSection(meter: model.contextMeter, repo: model.repo)
                Section {
                    if !model.subagents.agents.isEmpty || !tasks.isEmpty {
                        Button(ActivityLabels.menuItem(running: running),
                               systemImage: model.subagents.agents.isEmpty ? "terminal" : "person.2.fill") { showActivity = true }
                    }
                    // The raw terminal, for anything the chat can't show.
                    Button("Terminal", systemImage: "apple.terminal") { app.push(.terminal(model.terminalID)) }
                    if let spaceID = model.spaceID, routeBelow != .space(spaceID) {
                        Button("Space", systemImage: "square.grid.2x2") { app.push(.space(spaceID)) }
                    }
                    if model.canReadFooter {
                        Button("Status line", systemImage: "rectangle.bottomhalf.inset.filled") { showFooter = true }
                    }
                }
                if model.isWorking {
                    Section {
                        Button("Stop Claude", systemImage: "stop.circle", role: .destructive) {
                            guard StopGuard.allows(now: .now, workingSince: workingSince) else { return }
                            stops += 1
                            Task { await model.stop() }
                        }
                        .disabled(!online || model.isStopping)
                    }
                }
            } label: {
                Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
                    .overlay(alignment: .topTrailing) { if running > 0 { RunningBadge(count: running) } }
            }
            .accessibilityLabel("More")
            .accessibilityValue(running > 0 ? ActivityLabels.button(subagents: model.subagents.runningCount, tasks: tasks.count(where: \.isRunning)) : "")
        }
    }

    /// Blocked (or a new prompt replaced the last) or unblocked: present, hand off or dismiss the approve sheet.
    private func blockedChanged(_ blocked: Bool) {
        // Every change supersedes a handoff still waiting.
        handoff?.cancel(); handoff = nil
        // Never pop the sheet under a typing thumb: the "Needs your approval" bar and the haptic say it instead.
        // A prompt means no dialog is open: that sheet goes either way.
        if blocked, !typingAllowsPresent { showDialog = false; return }
        // An approval outranks a file preview, the dialog and the footer sheet: close those first, then present.
        // Offline the answer couldn't go: the bar says it, and other sheets stay.
        if blocked, !online { return }
        switch ApproveHandoff.decide(blocked: blocked, previewOpen: otherSheetOpen, autoOpen: prefs.autoOpenApprove) {
        case .stay: break
        case .present: if claimAutoPresent() { showApprove = true }
        case .dismiss: showApprove = false
        case .closePreviewThenPresent:
            openFile = nil
            showDialog = false
            showFooter = false
            showActivity = false
            handoff = Task {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                // Only turns it on: the user may have opened the sheet themselves meanwhile.
                if ApproveHandoff.shouldPresentAfterDelay(blocked: model.isBlocked, previewOpen: otherSheetOpen), typingAllowsPresent,
                   claimAutoPresent() { showApprove = true }
            }
        }
    }

    private var online: Bool { app.connectionState?.isOnline ?? false }

    /// The sheet opens by itself once per prompt, only online, and only with Settings › Open Approve on (see `ChatModel.claimAutoPresent`).
    private func claimAutoPresent() -> Bool { prefs.autoOpenApprove && model.claimAutoPresent(online: online) }

    /// A sheet that would block the approve sheet's presentation.
    private var otherSheetOpen: Bool { openFile != nil || showDialog || showFooter || showActivity }

    private var typingAllowsPresent: Bool {
        ApprovalPresentation.autoPresents(composerFocused: composerFocused, focusLostAt: focusLostAt)
    }

    /// Puts new rows on screen (only while the list is still).
    private func show(_ items: [ChatItem], proxy: ScrollViewProxy) {
        let items = ChatRowFilter.visible(items, showThinking: prefs.showThinking, showTools: prefs.showTools, keepToolID: model.awaitingToolID)
        guard rows != items else { return }
        let replaced = ChatScroll.replacedWholesale(trackedTopID: topRowID, newIDs: items.map(\.id))
        if !scrolledAway || replaced { topRowID = nil }
        if replaced { scrolledAway = false }
        rows = items
        // The row we were holding is gone (cache dropped, restart, new process): nothing to hold, so go to the end.
        if replaced { Task { proxy.scrollTo("bottom", anchor: .bottom) } }
    }

    /// The jump button: back to following the end, then scroll there. Following, a scroll that stops short
    /// (rows below measured taller than estimated) re-pins when the list goes still (`ChatScroll.settle`),
    /// and a deferred re-pin covers a scroll that never moved the list (Reduce Motion: no animation, no idle).
    private func jumpToLatest(_ proxy: ScrollViewProxy) {
        let jump = ChatScroll.jumpToLatest()
        scrolledAway = jump.scrolledAway
        userMoved = false
        topRowID = nil
        withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 50 : 500))
            if ChatScroll.repinAfterJump(scrolledAway: scrolledAway, atBottom: atBottom, isScrolling: isScrolling) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    /// Messages after the last one seen at the bottom.
    private var unseenCount: Int {
        ChatScroll.unseenCount(items: rows, lastSeenID: lastSeenID)
    }
}

/// A send not yet in the transcript. Same bubble as the user row it turns into, so the swap doesn't flash.
/// The last queued one has Send now and Edit in the row under it, beside the clock.
struct PendingBubble: View {
    let pending: ChatModel.PendingItem
    @Bindable var model: ChatModel
    /// The last queued bubble carries Send now and Edit (they act on the whole queue).
    var showsActions = false

    var body: some View {
        HStack {
            Spacer(minLength: 40)
            VStack(alignment: .trailing, spacing: 2) {
                if !pending.text.isEmpty {
                    Group { if SubagentRelay.parse(pending.text) != nil { UserMessageText(text: pending.text) } else { Text(pending.text) } }
                        .foregroundStyle(Color.userBubbleText).padding(.vertical, 10).padding(.horizontal, 14)
                        .background(Color.userBubble, in: .rect(cornerRadius: 20, style: .continuous))
                        .messageActions(pending.text)
                }
                HStack(spacing: 4) {
                    if pending.stale { StaleActions(model: model, id: pending.id) }
                    if pending.queued && showsActions { QueuedActions(model: model) }
                    HStack(spacing: 4) {
                        if pending.images > 0 {
                            Image(systemName: "photo")
                            Text("\(pending.images)").accessibilityHidden(true)
                        }
                        if busy { ProgressView().controlSize(.mini) }
                        else if pending.stale { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
                        else { Image(systemName: "clock") }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(label)
                }
            }
        }
    }

    private var busy: Bool { pending.queued && model.isQueueActionBusy }

    private var label: String {
        let state = pending.stale ? "Not confirmed" : pending.queued ? (busy ? "Working" : "Queued") : "Sending"
        return pending.images > 0 ? "\(state), \(pending.images) \(pending.images == 1 ? "image" : "images")" : state
    }
}

/// Beside a bubble no record matched: send again (after checking it didn't arrive), or drop it.
struct StaleActions: View {
    @Bindable var model: ChatModel
    let id: UUID

    var body: some View {
        HStack(spacing: 0) {
            Button { Task { await model.retryPending(id) } } label: {
                Image(systemName: "arrow.clockwise").font(.body).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel("Retry")
            Button { model.removePending(id) } label: {
                Image(systemName: "xmark").font(.body).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel("Remove")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentInk)
        .disabled(!model.canActOnStale(id))
    }
}

/// Floating "jump to latest" while scrolled up, with a count of messages that arrived meanwhile.
struct JumpToLatestButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let unseen: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.down").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .overlay(alignment: .topTrailing) {
            if unseen > 0 {
                Text(unseen > 99 ? "99+" : "\(unseen)").font(.caption2.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.accentFill, in: .capsule).foregroundStyle(.white)
                    .offset(x: 6, y: -6)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(unseen > 0 ? "Jump to latest, \(unseen) new" : "Jump to latest")
        .transition(reduceMotion ? .opacity
                    : .asymmetric(insertion: .scale(scale: 0.6, anchor: .bottom).combined(with: .opacity),
                                  removal: .scale(scale: 0.85).combined(with: .opacity)))
    }
}

/// What the chat shows instead of an empty screen: loading, no session, a failed first read, or no messages.
struct ChatPlaceholder: View {
    let model: ChatModel
    var showThinking = true
    var showTools = true

    var body: some View {
        if ChatRowFilter.visible(model.transcript.items, showThinking: showThinking, showTools: showTools, keepToolID: model.awaitingToolID).isEmpty && model.pendingItems.isEmpty {
            switch model.phase {
            case .loading:
                DelayedProgress().accessibilityLabel("Loading conversation")
            case .noSession:
                ChatEmptyState(symbol: "questionmark.bubble", title: "No Claude session here",
                               detail: "Claude Code's session file for this terminal wasn't found on the Mac.") {
                    Task { await model.refresh() }
                }
            case .loaded:
                if let error = model.error {
                    ChatEmptyState(symbol: "exclamationmark.bubble", title: "Couldn't load this conversation", detail: error) {
                        Task { await model.refresh() }
                    }
                } else {
                    ChatEmptyState(title: "Nothing here yet")
                }
            }
        }
    }
}

/// The empty chat: the app's mark (or a symbol for a problem), one serif line, and a detail and Retry when needed.
struct ChatEmptyState: View {
    var symbol: String?
    let title: String
    var detail: String?
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.largeTitle).foregroundStyle(Color.accentInk)
                } else {
                    Image("Logo").resizable().scaledToFit().frame(width: 56, height: 56)
                        .clipShape(.rect(cornerRadius: 14, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator, lineWidth: 0.5) }
                }
            }
            .accessibilityHidden(true)
            Text(title).font(.system(.title2, design: .serif)).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if let retry {
                Button("Retry", action: retry).buttonStyle(.bordered).tint(Color.accentInk).controlSize(.large)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: 420)
    }
}

/// A spinner that shows only if loading takes a moment, so a cached or quick open goes straight to the
/// messages instead of flashing "Loading…" for a frame or two.
struct DelayedProgress: View {
    @State private var visible = false

    var body: some View {
        ProgressView()
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                withAnimation(.easeIn(duration: 0.2)) { visible = true }
            }
    }
}

/// Pure scroll decisions, kept apart from the view so they can be tested.
enum ChatScroll {
    /// The rows were replaced and the row the scroll view was holding is not in the new ones.
    static func replacedWholesale(trackedTopID: String?, newIDs: [String]) -> Bool {
        guard let trackedTopID else { return false }
        return !newIDs.contains(trackedTopID)
    }

    /// Messages worth a badge after the last one seen: assistant text and user messages, not tool,
    /// thinking or notice rows.
    static func unseenCount(items: [ChatItem], lastSeenID: String?) -> Int {
        guard let lastSeenID, let i = items.lastIndex(where: { $0.id == lastSeenID }) else { return 0 }
        return items[(i + 1)...].filter {
            switch $0 { case .user, .assistant: true; default: false }
        }.count
    }

    struct Settled: Equatable {
        var scrolledAway: Bool
        /// Go the rest of the way to the end.
        var repin: Bool
    }

    /// Where the list stands once it is still. Only a scroll the user made can leave the end: a programmatic
    /// one (a new row, the keyboard) that stopped short keeps following and goes the rest of the way.
    /// Before, any stop off the end counted as scrolled away, so new rows piled up below the screen.
    static func settle(userMoved: Bool, atBottom: Bool, scrolledAway: Bool) -> Settled {
        if userMoved { return Settled(scrolledAway: !atBottom, repin: false) }
        return Settled(scrolledAway: scrolledAway, repin: !scrolledAway && !atBottom)
    }

    /// The jump button is the user asking for the end: the chat follows again at once, so the scroll counts
    /// as a programmatic one and, if it stops short, `settle` re-pins it instead of leaving the button up.
    static func jumpToLatest() -> Settled { Settled(scrolledAway: false, repin: true) }

    /// After the jump's scroll: still following, not at the end, and the list is still (a moving list re-pins
    /// from the idle handler, and a touch since then is the user's call).
    static func repinAfterJump(scrolledAway: Bool, atBottom: Bool, isScrolling: Bool) -> Bool {
        !scrolledAway && !atBottom && !isScrolling
    }

    /// The viewport sits beyond the end of the content (blank screen). One point of slack for rounding.
    static func isPastEnd(offsetY: Double, contentHeight: Double, viewportHeight: Double, insetBottom: Double) -> Bool {
        guard contentHeight > 0 else { return false }
        return offsetY > max(0, contentHeight + insetBottom - viewportHeight) + 1
    }
}

/// The rows Settings lets through.
enum ChatRowFilter {
    /// Hidden tool calls keep those about you (questions, plans, denied calls), subagents (their cards open
    /// them), and `keepToolID`: the call waiting for your approval.
    static func visible(_ items: [ChatItem], showThinking: Bool, showTools: Bool = true, keepToolID: String? = nil) -> [ChatItem] {
        if showThinking && showTools { return items }
        return items.filter { item in
            switch item {
            case .thinking: showThinking
            case .tool(let call):
                showTools || call.id == keepToolID || Transcript.subagentTools.contains(call.name) || ToolSummary.involvesYou(call)
            default: true
            }
        }
    }
}

/// What to do with the approve sheet when the blocked state changes, given a file preview that may be open.
enum ApproveHandoff {
    enum Action: Equatable { case present, dismiss, closePreviewThenPresent, stay }

    /// `autoOpen` off (Settings): a block leaves the sheet shut; the bar and the haptic say it.
    static func decide(blocked: Bool, previewOpen: Bool, autoOpen: Bool = true) -> Action {
        guard blocked else { return .dismiss }
        guard autoOpen else { return .stay }
        return previewOpen ? .closePreviewThenPresent : .present
    }

    /// After the preview closed: present only if still blocked and no preview came back, so two sheets never overlap.
    static func shouldPresentAfterDelay(blocked: Bool, previewOpen: Bool) -> Bool { blocked && !previewOpen }
}
