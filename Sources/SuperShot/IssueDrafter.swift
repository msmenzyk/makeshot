import Foundation
import Security

/// Drafts a GitHub issue from a screenshot with Claude (Messages API over raw HTTP; Swift has no official SDK).
struct IssueDrafter {
    struct Draft: Equatable {
        var title: String
        var body: String
    }

    enum DraftError: Error, LocalizedError, Equatable {
        case noKey
        case http(Int, String)
        case refused
        case cutOff
        case badResponse
        case network

        var errorDescription: String? {
            switch self {
            case .noKey: "Add your Anthropic API key in Settings → AI."
            case .http(401, _): "The Anthropic API key is not valid."
            case .http(429, _): "Too many requests right now. Try again in a minute."
            case let .http(code, msg): "Claude API error \(code): \(msg)"
            case .refused: "Claude declined to describe this screenshot."
            case .cutOff: "The draft was cut off. Try again."
            case .badResponse: "Claude sent an unexpected answer."
            case .network: "Can't reach the Claude API. Check the internet connection."
            }
        }
    }

    static let models: [(id: String, name: String)] = [
        ("claude-haiku-5-5", "Claude Haiku 5.5 (fast, cheapest)"),
        ("claude-sonnet-5-5", "Claude Sonnet 5.5"),
        ("claude-opus-5-5", "Claude Opus 5.5 (best)"),
    ]

    /// House style for issues: short, plain B2 English, problem plus what "done" means.
    static let system = """
    You write GitHub issues from a screenshot. Write in plain English at B2 level: everyday words, short \
    sentences, one idea per sentence. The title is under 70 characters and names the problem, not the fix. \
    The body is two to four sentences: what is wrong or missing (as seen in the screenshot and the note), \
    and what "done" looks like. No headings, no lists, no checklists, no greeting. Never use a dash as \
    punctuation; use a full stop, comma, colon or brackets instead. Do not invent details that are not \
    visible or given. Do not copy personal data, emails, keys or tokens from the screenshot into the issue.
    """

    let apiKey: String
    var model = "claude-haiku-5-5"
    var session: URLSession = .shared
    var endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    func requestBody(png: Data, note: String, repo: String) -> [String: Any] {
        var text = "Repository: \(repo)."
        if !note.isEmpty { text += "\nNote from the reporter: \(note)" }
        text += "\nWrite the issue for this screenshot."
        return [
            "model": model,
            "max_tokens": 4000,
            "system": IssueDrafter.system,
            "output_config": [
                "effort": "low",
                "format": [
                    "type": "json_schema",
                    "schema": [
                        "type": "object",
                        "properties": ["title": ["type": "string"], "body": ["type": "string"]],
                        "required": ["title", "body"],
                        "additionalProperties": false,
                    ],
                ],
            ],
            "messages": [[
                "role": "user",
                "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": png.base64EncodedString()]],
                    ["type": "text", "text": text],
                ],
            ]],
        ]
    }

    /// Reads the draft from a Messages API response, checking why the model stopped first.
    static func parse(_ data: Data) throws(DraftError) -> Draft {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .badResponse }
        switch json["stop_reason"] as? String {
        case "refusal": throw .refused
        case "max_tokens": throw .cutOff
        default: break
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        // Thinking blocks may come first; the JSON answer is in the text block.
        guard let text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
              let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let title = obj["title"] as? String, let body = obj["body"] as? String, !title.isEmpty
        else { throw .badResponse }
        return Draft(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                     body: body.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func draft(png: Data, note: String, repo: String) async throws(DraftError) -> Draft {
        guard !apiKey.isEmpty else { throw .noKey }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        guard let body = try? JSONSerialization.data(withJSONObject: requestBody(png: png, note: note, repo: repo)) else {
            throw .badResponse
        }
        req.httpBody = body
        guard let (data, resp) = try? await session.data(for: req) else { throw .network }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let msg = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String } ?? "unknown error"
            throw .http(status, msg)
        }
        return try IssueDrafter.parse(data)
    }

    /// GitHub's new-issue form with title and body filled in.
    static func newIssueURL(repo: String, draft: Draft) -> URL? {
        // GitHub's rules: owner is letters, digits and hyphens (no dots); repo may add "." and "_" but is never "." or "..".
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2,
              parts[0].range(of: #"^[A-Za-z0-9][A-Za-z0-9-]{0,38}$"#, options: .regularExpression) != nil,
              parts[1].range(of: #"^[A-Za-z0-9._-]{1,100}$"#, options: .regularExpression) != nil,
              parts[1] != ".", parts[1] != ".."
        else { return nil }
        var c = URLComponents(string: "https://github.com/\(repo)/issues/new")!
        c.queryItems = [URLQueryItem(name: "title", value: draft.title),
                        URLQueryItem(name: "body", value: draft.body + "\n\n")]
        return c.url
    }
}

/// The Anthropic API key, kept in the Keychain.
enum AnthropicKey {
    private static let service = "dev.mtl.supershot.anthropic"

    static func load() -> String {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                  kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func save(_ key: String) {
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service]
        SecItemDelete(base as CFDictionary)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var add = base
        add[kSecValueData] = Data(trimmed.utf8)
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
