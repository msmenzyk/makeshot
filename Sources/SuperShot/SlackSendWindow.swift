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
        w.styleMask = [.titled, .closable]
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
    @FocusState private var searchFocused: Bool

    private var workspace: SlackWorkspace? { accounts.workspaces.first { $0.teamID == teamID } }

    private var shown: [SlackChannel] {
        let recent = accounts.recentChannels(teamID)
        let filtered = query.isEmpty ? channels : channels.filter { $0.name.localizedCaseInsensitiveContains(query) }
        // Recently used channels first, in the order they were used.
        return filtered.sorted {
            let a = recent.firstIndex(of: $0.id) ?? Int.max, b = recent.firstIndex(of: $1.id) ?? Int.max
            return a < b
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let img = NSImage(contentsOf: file), file.pathExtension.lowercased() != "mp4" {
                    Image(nsImage: img).resizable().scaledToFit().frame(width: 72, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: "film").font(.system(size: 28)).frame(width: 72, height: 48)
                }
                Text(file.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }

            HStack {
                if let ws = workspace { WorkspaceIcon(workspace: ws, size: 22) }
                Picker("Workspace", selection: $teamID) {
                    ForEach(accounts.workspaces) { Text($0.name).tag($0.teamID) }
                }
            }
            .onChange(of: teamID) { _, _ in Task { await load() } }

            TextField("Search channels and people", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onSubmit { if selected == nil { selected = shown.first?.id } }

            Group {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(shown, selection: $selected) { c in
                        Text(c.label).tag(c.id)
                    }
                    .listStyle(.bordered)
                }
            }
            .frame(height: 240)

            TextField("Message (optional)", text: $message, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await send() } }

            if !error.isEmpty {
                Text(error).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(sending ? "Sending…" : "Send") { Task { await send() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected == nil || sending)
            }
        }
        .padding(18)
        .frame(width: 420)
        .task {
            teamID = accounts.lastTeamID.flatMap { id in accounts.workspaces.first { $0.teamID == id }?.teamID }
                ?? accounts.workspaces.first?.teamID ?? ""
            searchFocused = true
        }
    }

    private func load() async {
        guard let ws = workspace, let client = accounts.client(for: ws) else { return }
        loading = true
        error = ""
        selected = nil
        defer { loading = false }
        do throws(SlackError) {
            channels = try await client.conversations()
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
        let name = channels.first { $0.id == channelID }?.label ?? "Slack"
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
