import Foundation
import Security

/// A connected Slack workspace. The token itself lives in the Keychain.
struct SlackWorkspace: Codable, Equatable, Identifiable {
    var id: String { teamID }
    let teamID: String
    let name: String
    let url: String
    let user: String
    /// Workspace icon from team.info; nil when the app lacks the team:read scope.
    var iconURL: String?

    var initials: String {
        String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }
}

struct SlackChannel: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: Kind
    enum Kind { case channel, privateChannel, groupDM, dm }

    var label: String {
        switch kind {
        case .channel: "#\(name)"
        case .privateChannel: "🔒 \(name)"
        case .groupDM, .dm: "@\(name)"
        }
    }
}

enum SlackError: Error, LocalizedError, Equatable {
    case api(String)
    case badResponse
    case network
    case file

    var errorDescription: String? {
        switch self {
        case let .api(code): SlackError.message(for: code)
        case .badResponse: "Slack sent an unexpected answer."
        case .network: "Can't reach Slack. Check the internet connection."
        case .file: "Can't read the file to send."
        }
    }

    static func message(for code: String) -> String {
        switch code {
        case "invalid_auth", "not_authed", "token_revoked": "The Slack token is not valid. Add the workspace again."
        case "missing_scope": "The Slack app is missing a permission. Use the manifest from Settings → Slack."
        case "not_in_channel", "channel_not_found": "You are not a member of that channel."
        case "ratelimited": "Slack asks to slow down. Try again in a minute."
        case "not_a_token": "That is not a Slack token. Copy the whole User OAuth Token, it starts with xoxp-."
        default: "Slack error: \(code)"
        }
    }
}

/// Minimal Slack Web API client: auth, the user's conversations and the files v2 upload.
struct SlackClient {
    let token: String
    var session: URLSession = .shared
    var base = URL(string: "https://slack.com/api/")!

    /// POSTs form fields and returns the decoded JSON when Slack says ok.
    func call(_ method: String, _ params: [String: String] = [:]) async throws(SlackError) -> [String: Any] {
        var req = URLRequest(url: base.appendingPathComponent(method))
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents leaves "+" alone, but form encoding reads it as a space.
        req.httpBody = (c.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        // try? turns transport and parse failures into our own error type, so callers catch one specific type.
        guard let (data, _) = try? await session.data(for: req) else { throw .network }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .badResponse }
        guard json["ok"] as? Bool == true else { throw SlackError.api(json["error"] as? String ?? "unknown_error") }
        return json
    }

    func authTest() async throws(SlackError) -> SlackWorkspace {
        let j = try await call("auth.test")
        guard let team = j["team"] as? String, let teamID = j["team_id"] as? String else { throw SlackError.badResponse }
        return SlackWorkspace(teamID: teamID, name: team, url: j["url"] as? String ?? "", user: j["user"] as? String ?? "")
    }

    /// Icon URL of the token's workspace, or nil when Slack refuses (older apps without team:read).
    func teamIcon() async -> String? {
        guard let j = try? await call("team.info"),
              let icon = (j["team"] as? [String: Any])?["icon"] as? [String: Any] else { return nil }
        if icon["image_default"] as? Bool == true { return nil }
        return (icon["image_132"] ?? icon["image_88"] ?? icon["image_68"]) as? String
    }

    /// Channels, private channels and DMs the user is a member of, sorted by kind and name.
    func conversations() async throws(SlackError) -> [SlackChannel] {
        var raw: [[String: Any]] = []
        var cursor = ""
        repeat {
            var p = ["types": "public_channel,private_channel,mpim,im", "exclude_archived": "true", "limit": "200"]
            if !cursor.isEmpty { p["cursor"] = cursor }
            let j = try await call("users.conversations", p)
            raw += j["channels"] as? [[String: Any]] ?? []
            cursor = (j["response_metadata"] as? [String: Any])?["next_cursor"] as? String ?? ""
        } while !cursor.isEmpty

        let dmUserIDs = raw.compactMap { $0["is_im"] as? Bool == true ? $0["user"] as? String : nil }
        let names = dmUserIDs.isEmpty ? [:] : try await userNames()
        let channels: [SlackChannel] = raw.compactMap { c in
            guard let id = c["id"] as? String else { return nil }
            if c["is_im"] as? Bool == true {
                guard let uid = c["user"] as? String, uid != "USLACKBOT", let name = names[uid] else { return nil }
                return SlackChannel(id: id, name: name, kind: .dm)
            }
            let name = c["name"] as? String ?? id
            if c["is_mpim"] as? Bool == true {
                // "mpdm-anna--jan--ola-1" becomes "anna, jan, ola".
                let people = name.dropFirst(5).split(separator: "-").filter { !$0.isEmpty && Int($0) == nil }
                return SlackChannel(id: id, name: people.joined(separator: ", "), kind: .groupDM)
            }
            return SlackChannel(id: id, name: name, kind: c["is_private"] as? Bool == true ? .privateChannel : .channel)
        }
        let order: [SlackChannel.Kind: Int] = [.channel: 0, .privateChannel: 1, .dm: 2, .groupDM: 3]
        return channels.sorted { (order[$0.kind]!, $0.name.lowercased()) < (order[$1.kind]!, $1.name.lowercased()) }
    }

    private func userNames() async throws(SlackError) -> [String: String] {
        var names: [String: String] = [:]
        var cursor = ""
        repeat {
            var p = ["limit": "500"]
            if !cursor.isEmpty { p["cursor"] = cursor }
            let j = try await call("users.list", p)
            for m in j["members"] as? [[String: Any]] ?? [] where m["deleted"] as? Bool != true {
                guard let id = m["id"] as? String else { continue }
                let profile = m["profile"] as? [String: Any]
                let display = profile?["display_name"] as? String ?? ""
                names[id] = display.isEmpty ? (m["real_name"] as? String ?? m["name"] as? String ?? id) : display
            }
            cursor = (j["response_metadata"] as? [String: Any])?["next_cursor"] as? String ?? ""
        } while !cursor.isEmpty
        return names
    }

    /// Files v2 upload: get an upload URL, send the bytes, then share the file in the channel.
    /// Returns the file's permalink when Slack gives one.
    @discardableResult
    func upload(file: URL, to channel: String, comment: String) async throws(SlackError) -> String? {
        guard let data = try? Data(contentsOf: file) else { throw .file }
        let name = file.lastPathComponent
        let step1 = try await call("files.getUploadURLExternal", ["filename": name, "length": String(data.count)])
        guard let uploadURL = (step1["upload_url"] as? String).flatMap(URL.init(string:)),
              let fileID = step1["file_id"] as? String else { throw SlackError.badResponse }

        var put = URLRequest(url: uploadURL)
        put.httpMethod = "POST"
        put.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        guard let (_, resp) = try? await session.upload(for: put, from: data) else { throw .network }
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw .api("upload_failed") }

        guard let filesData = try? JSONSerialization.data(withJSONObject: [["id": fileID, "title": name]]),
              let filesJSON = String(data: filesData, encoding: .utf8) else { throw .badResponse }
        var params = ["files": filesJSON, "channel_id": channel]
        if !comment.isEmpty { params["initial_comment"] = comment }
        let done = try await call("files.completeUploadExternal", params)
        return (done["files"] as? [[String: Any]])?.first?["permalink"] as? String
    }
}

/// Workspaces in UserDefaults, tokens in the Keychain.
@MainActor
final class SlackAccounts: ObservableObject {
    static let shared = SlackAccounts()
    private static let service = "dev.mtl.supershot.slack"
    private let d = UserDefaults.standard

    @Published private(set) var workspaces: [SlackWorkspace] = []

    private init() {
        if let data = d.data(forKey: "slackWorkspaces"),
           let list = try? JSONDecoder().decode([SlackWorkspace].self, from: data) { workspaces = list }
    }

    var lastTeamID: String? {
        get { d.string(forKey: "slackLastTeam") }
        set { d.set(newValue, forKey: "slackLastTeam") }
    }

    /// Channel IDs used last in a workspace, newest first, so they can be shown at the top.
    func recentChannels(_ teamID: String) -> [String] { d.stringArray(forKey: "slackRecent.\(teamID)") ?? [] }

    func noteRecent(_ channelID: String, team teamID: String) {
        var list = recentChannels(teamID).filter { $0 != channelID }
        list.insert(channelID, at: 0)
        d.set(Array(list.prefix(8)), forKey: "slackRecent.\(teamID)")
    }

    func client(for ws: SlackWorkspace) -> SlackClient? { token(ws.teamID).map { SlackClient(token: $0) } }

    /// Checks the token with Slack, then stores it. Returns the workspace it belongs to.
    func add(token raw: String) async throws(SlackError) -> SlackWorkspace {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.hasPrefix("xoxp-") || token.hasPrefix("xoxb-") else { throw .api("not_a_token") }
        let client = SlackClient(token: token)
        var ws = try await client.authTest()
        ws.iconURL = await client.teamIcon()
        saveToken(token, for: ws.teamID)
        workspaces.removeAll { $0.teamID == ws.teamID }
        workspaces.append(ws)
        persist()
        return ws
    }

    /// Fetches icons for workspaces added before icons existed (needs the team:read scope).
    func refreshIcons() async {
        for ws in workspaces where ws.iconURL == nil {
            guard let client = client(for: ws), let icon = await client.teamIcon(),
                  let i = workspaces.firstIndex(where: { $0.teamID == ws.teamID }) else { continue }
            workspaces[i].iconURL = icon
        }
        persist()
    }

    func remove(_ ws: SlackWorkspace) {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: ws.teamID]
        SecItemDelete(q as CFDictionary)
        workspaces.removeAll { $0.teamID == ws.teamID }
        persist()
    }

    private func persist() {
        d.set(try? JSONEncoder().encode(workspaces), forKey: "slackWorkspaces")
    }

    private func saveToken(_ token: String, for account: String) {
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: account]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData] = Data(token.utf8)
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private func token(_ account: String) -> String? {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: account,
                                  kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Slack app manifest with the user scopes SuperShot needs. Paste it at api.slack.com/apps → Create New App → From a manifest.
    static let manifest = """
    display_information:
      name: SuperShot
      description: Send screenshots and recordings from SuperShot
      background_color: "#0a0a0a"
    oauth_config:
      scopes:
        user:
          - channels:read
          - groups:read
          - im:read
          - mpim:read
          - users:read
          - files:write
          - team:read
    settings:
      org_deploy_enabled: false
      socket_mode_enabled: false
      token_rotation_enabled: false
    """
}
