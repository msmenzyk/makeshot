import AppKit
import SwiftUI

/// Small window: pick a workspace, pick a channel, add a message, send the file.
@MainActor
enum SlackSendWindow {
    private static var window: NSWindow?

    static func show(file: URL, onSent: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        guard !SlackAccounts.shared.workspaces.isEmpty else {
            Toast.show("Connect a Slack workspace first (Settings → Slack)")
            SettingsWindow.show(tab: .slack)
            return
        }
        window?.close()
        let view = SlackSendView(file: file) {
            window?.close()
            onSent?()
        } cancel: {
            window?.close()
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: view.environmentObject(SlackAccounts.shared)))
        w.title = "Send to Slack"
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

private struct SlackSendView: View {
    let file: URL
    let done: () -> Void
    let cancel: () -> Void
    @EnvironmentObject var accounts: SlackAccounts

    @State private var teamID = ""
    @State private var channels: [SlackChannel] = []
    @State private var loading = false
    @State private var query = ""
    @State private var selected: String?
    @State private var message = ""
    @State private var sending = false
    @State private var error = ""
    @FocusState private var focus: Field?
    private enum Field { case search, message }

    private var workspace: SlackWorkspace? { accounts.workspaces.first { $0.teamID == teamID } }
    private var isVideo: Bool { ["mp4", "mov", "gif"].contains(file.pathExtension.lowercased()) }

    private var filtered: [SlackChannel] {
        query.isEmpty ? channels : channels.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
    private var recent: [SlackChannel] {
        let ids = accounts.recentChannels(teamID)
        return ids.compactMap { id in filtered.first { $0.id == id } }
    }
    private var others: [SlackChannel] {
        let ids = Set(recent.map(\.id))
        return filtered.filter { !ids.contains($0.id) }
    }
    /// Rows in display order, for arrow-key navigation.
    private var ordered: [SlackChannel] { recent + others }
    private var target: SlackChannel? { channels.first { $0.id == selected } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            preview
            if accounts.workspaces.count > 1 { workspaceChips }
            searchField
            channelList
            footer
        }
        .padding(.horizontal, 18)
        .padding(.top, 34)
        .padding(.bottom, 16)
        .frame(width: 460)
        .tint(Brand.pool)
        .task {
            teamID = accounts.lastTeamID.flatMap { id in accounts.workspaces.first { $0.teamID == id }?.teamID }
                ?? accounts.workspaces.first?.teamID ?? ""
            focus = .search
        }
        .onChange(of: teamID) { _, _ in Task { await load() } }
    }

    // MARK: Parts

    private var preview: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle().fill(Color.black.opacity(0.35))
            if !isVideo, let img = NSImage(contentsOf: file) {
                Image(nsImage: img).resizable().scaledToFit().padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: "film").font(.system(size: 40)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 6) {
                Image(systemName: isVideo ? "video.fill" : "photo")
                Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(fileSize)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.black.opacity(0.55))
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var fileSize: String {
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private var workspaceChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(accounts.workspaces) { ws in
                    let on = ws.teamID == teamID
                    Button { teamID = ws.teamID } label: {
                        HStack(spacing: 6) {
                            WorkspaceIcon(workspace: ws, size: 20)
                            Text(ws.name).font(.system(size: 12, weight: on ? .semibold : .regular))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(on ? Brand.pool.opacity(0.18) : Color.primary.opacity(0.05))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Brand.pool : .clear, lineWidth: 1.5))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(workspace.map { "Search in \($0.name)" } ?? "Search", text: $query)
                .textFieldStyle(.plain)
                .focused($focus, equals: .search)
                .onSubmit {
                    if selected == nil { selected = ordered.first?.id }
                    if selected != nil { focus = .message }
                }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onChange(of: query) { _, _ in selected = ordered.first?.id }
            if loading { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var channelList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !recent.isEmpty {
                        sectionHeader("Recent")
                        ForEach(recent) { row($0) }
                        sectionHeader("All")
                    }
                    ForEach(others) { row($0) }
                    if !loading && filtered.isEmpty {
                        Text(channels.isEmpty ? "No channels yet." : "Nothing matches “\(query)”.")
                            .foregroundStyle(.secondary).padding(12)
                    }
                }
                .padding(4)
            }
            .frame(height: 230)
            .background(Color.primary.opacity(0.03))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
            .onChange(of: selected) { _, id in if let id { withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(id) } } }
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
    }

    private func row(_ c: SlackChannel) -> some View {
        let on = c.id == selected
        return HStack(spacing: 8) {
            Image(systemName: symbol(c.kind))
                .frame(width: 18)
                .foregroundStyle(on ? .white : .secondary)
            Text(c.name).lineLimit(1)
            Spacer()
        }
        .font(.system(size: 13))
        .foregroundStyle(on ? .white : .primary)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(on ? Brand.pool.opacity(0.9) : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .id(c.id)
        .onTapGesture(count: 2) { selected = c.id; Task { await send() } }
        .onTapGesture { selected = c.id; focus = .message }
    }

    private func symbol(_ kind: SlackChannel.Kind) -> String {
        switch kind {
        case .channel: "number"
        case .privateChannel: "lock.fill"
        case .dm: "person.fill"
        case .groupDM: "person.2.fill"
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("To").foregroundStyle(.secondary)
                if let t = target {
                    Image(systemName: symbol(t.kind)).font(.system(size: 11))
                    Text(t.name).fontWeight(.semibold)
                } else {
                    Text("pick a channel or a person").foregroundStyle(.secondary)
                }
                if let ws = workspace {
                    Text("· \(ws.name)").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12))

            TextField("Add a message (optional)", text: $message, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .focused($focus, equals: .message)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onSubmit { Task { await send() } }

            if !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
            }

            HStack {
                Text("↑↓ pick · ↩ next · ⌘↩ send").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button { Task { await send() } } label: {
                    Label(sending ? "Sending…" : "Send", systemImage: "paperplane.fill")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(selected == nil || sending)
            }
        }
    }

    // MARK: Actions

    private func move(_ step: Int) {
        let list = ordered
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == selected } ?? (step > 0 ? -1 : list.count)
        selected = list[min(max(i + step, 0), list.count - 1)].id
    }

    private func load() async {
        guard let ws = workspace, let client = accounts.client(for: ws) else { return }
        loading = true
        error = ""
        selected = nil
        defer { loading = false }
        do throws(SlackError) {
            channels = try await client.conversations()
            selected = ordered.first?.id
        } catch {
            channels = []
            self.error = error.localizedDescription
        }
    }

    private func send() async {
        guard let ws = workspace, let client = accounts.client(for: ws), let channelID = selected, !sending else { return }
        sending = true
        error = ""
        defer { sending = false }
        let name = target?.label ?? "Slack"
        do throws(SlackError) {
            try await client.upload(file: file, to: channelID, comment: message)
            accounts.lastTeamID = ws.teamID
            accounts.noteRecent(channelID, team: ws.teamID)
            Toast.show("Sent to \(name)")
            done()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
