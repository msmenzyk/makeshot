import AppKit
import SwiftUI

/// Draft a GitHub issue from a capture with Claude, edit it, then open GitHub's form with the image on the clipboard.
@MainActor
enum IssueWindow {
    private static var window: NSWindow?

    static func show(shot: Shot) {
        NSApp.activate()
        window?.close()
        let view = IssueView(shot: shot) { window?.close() }
        let w = NSWindow(contentViewController: NSHostingController(rootView: view.environmentObject(Prefs.shared)))
        w.title = "New GitHub Issue"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

private struct IssueView: View {
    let shot: Shot
    let close: () -> Void
    @EnvironmentObject var prefs: Prefs
    @State private var repo = ""
    @State private var note = ""
    @State private var title = ""
    @State private var bodyText = ""
    @State private var busy = false
    @State private var error = ""

    private var repos: [String] { prefs.issueRepoList }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(nsImage: Output.nsImage(shot)).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 150)
                .background(Color.black.opacity(0.3))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("Repository").foregroundStyle(.secondary)
                TextField("owner/repo", text: $repo).textFieldStyle(.roundedBorder)
                if !repos.isEmpty {
                    Menu("Recent") { ForEach(repos, id: \.self) { r in Button(r) { repo = r } } }.fixedSize()
                }
            }
            TextField("Note for Claude (optional), e.g. what you expected", text: $note, axis: .vertical)
                .lineLimit(1...3).textFieldStyle(.roundedBorder)
            HStack {
                Button(busy ? "Drafting…" : (title.isEmpty ? "Draft with Claude" : "Draft again")) { Task { await draft() } }
                    .disabled(busy || repo.isEmpty)
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Text(IssueDrafter.models.first { $0.id == prefs.issueModel }?.name ?? prefs.issueModel)
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).font(.headline)
            TextEditor(text: $bodyText).font(.body).frame(height: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            if !error.isEmpty { Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red) }
            HStack {
                Text("Opens GitHub with this text; the screenshot is on the clipboard, press ⌘V there.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Open in GitHub") { open() }
                    .buttonStyle(.borderedProminent)
                    .disabled(title.isEmpty || IssueDrafter.newIssueURL(repo: repo, draft: .init(title: title, body: bodyText)) == nil)
            }
        }
        .padding(18)
        .frame(width: 520)
        .task {
            repo = prefs.lastIssueRepo.isEmpty ? (repos.first ?? "") : prefs.lastIssueRepo
            if !repo.isEmpty && !AnthropicKey.load().isEmpty { await draft() }
        }
    }

    private func draft() async {
        busy = true
        error = ""
        defer { busy = false }
        guard let png = AgentServer.preview(shot.image) else { error = "Could not prepare the image."; return }
        let drafter = IssueDrafter(apiKey: AnthropicKey.load(), model: prefs.issueModel)
        do throws(IssueDrafter.DraftError) {
            let d = try await drafter.draft(png: png, note: note, repo: repo)
            title = d.title
            bodyText = d.body
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func open() {
        guard let url = IssueDrafter.newIssueURL(repo: repo, draft: .init(title: title, body: bodyText)) else { return }
        prefs.rememberIssueRepo(repo)
        Output.copy(shot)
        NSWorkspace.shared.open(url)
        Toast.show("Screenshot copied. Paste it into the issue with ⌘V")
        close()
    }
}
