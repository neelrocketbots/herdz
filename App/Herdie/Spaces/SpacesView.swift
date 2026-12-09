import SwiftUI
import HerdieCore

/// The Mac's spaces: tile, name, one thumbnail per tab, a hand while an agent needs you, a spinner while anything works.
struct SpacesView: View {
    @Environment(AppModel.self) private var model
    @State private var showNewSpace = false
    @State private var spaces = SpacesModel()

    var body: some View {
        let rows = spaces.rows
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(model.configs.current?.name ?? "Mac").font(.headline)
                }
                .padding(.horizontal, 6)
                if !rows.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            NavigationLink(value: Route.space(row.id)) { SpaceRowView(row: row) }
                                .buttonStyle(.plain)
                            if row.id != rows.last?.id { Divider().opacity(0.3) }
                        }
                    }
                    .card()
                } else if case .failed(let error) = model.connectionState {
                    // A fatal error stops retrying: the same card and ways out as the Inbox.
                    ConnectionFailureCard(error: error)
                } else {
                    SpacesEmptyView(state: SpacesEmpty.kind(for: model.connectionState))
                }
            }
            .padding(.horizontal, 16)
        }
        .refreshable { await model.refresh() }
        .task { await spaces.run(store: model.store) }
        .background(AppBackground())
        .navigationTitle("Spaces")
        // Large on the tab root, always: `.automatic` flipped it to inline depending on the scroll state.
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if LayoutCapabilities.newSpace != .unsupported {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNewSpace = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New space")
                }
            }
            ToolbarItem(placement: .topBarTrailing) { SettingsButton() }
        }
        .sheet(isPresented: $showNewSpace) {
            NewSpaceSheet(suggested: NewSpaceFolder.suggestion(for: model.store.layout.spaces))
                .presentationDetents([.medium])
        }
    }
}

struct SpaceRowView: View {
    let row: SpaceRow
    static let maxThumbnails = 4
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At accessibility sizes the name wraps and the thumbnails and marks move under it (the chevron goes).
    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(alignment: large ? .top : .center, spacing: 12) {
            LetterTile(name: row.name, colorKey: row.id)
            VStack(alignment: .leading, spacing: large ? 6 : 1) {
                Text(row.name).font(.body.weight(.semibold)).lineLimit(large ? 3 : 1)
                if let detail = row.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(large ? 2 : 1).truncationMode(.head)
                }
                if large { HStack(spacing: 8) { thumbnails; marks } }
            }
            Spacer(minLength: large ? 0 : 8)
            if !large {
                thumbnails
                marks
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name)\(row.detail.map { ", \($0)" } ?? ""), \(row.tabs.count) tab\(row.tabs.count == 1 ? "" : "s")\(row.needsYou ? ", needs you" : "")\(row.isWorking ? ", working" : "")")
        .accessibilityAddTraits(.isButton)
    }

    private var thumbnails: some View {
        HStack(spacing: 4) {
            ForEach(row.tabs.prefix(Self.maxThumbnails)) { TabThumbnailView(thumbnail: $0, tint: .space(row.id)) }
            if row.tabs.count > Self.maxThumbnails {
                Text("+\(row.tabs.count - Self.maxThumbnails)").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var marks: some View {
        if row.needsYou {
            Image(systemName: "hand.raised.fill").font(.footnote).foregroundStyle(.orange).accessibilityHidden(true)
        }
        if row.isWorking { ProgressView().controlSize(.small).tint(.space(row.id)) }
    }
}

/// A tab drawn as its pane split; tinted in the space colour while an agent in it works.
struct TabThumbnailView: View {
    let thumbnail: TabThumbnail
    let tint: Color

    var body: some View {
        Canvas { context, size in
            for r in thumbnail.rects {
                let rect = CGRect(x: r.x * size.width, y: r.y * size.height, width: r.width * size.width, height: r.height * size.height)
                    .insetBy(dx: 0.75, dy: 0.75)
                context.fill(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(thumbnail.isWorking ? tint : Color.primary.opacity(0.28)))
            }
        }
        .frame(width: 30, height: 21)
        .padding(2.5)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// What the empty Spaces list shows, by link state.
enum SpacesEmpty: Equatable {
    case connecting, offline, none

    static func kind(for state: ConnectionState?) -> SpacesEmpty {
        switch state {
        case .connected: .none
        case .idle, .connecting, nil: .connecting
        case .reconnecting, .failed: .offline
        }
    }
}

struct SpacesEmptyView: View {
    let state: SpacesEmpty

    var body: some View {
        Group {
            switch state {
            case .connecting: ProgressView().accessibilityLabel("Connecting")
            case .offline: Image(systemName: "wifi.slash").font(.largeTitle).foregroundStyle(.secondary).accessibilityLabel("Offline")
            case .none: Image(systemName: "square.dashed").font(.largeTitle).foregroundStyle(.secondary).accessibilityLabel("No spaces")
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 40)
    }
}
