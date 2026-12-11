import Foundation
import Testing
@testable import SuperShot

/// Separate fake from FakeSlack: test suites run in parallel and each needs its own handler.
final class FakeClaude: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest, Data) -> (Int, Data))?
    nonisolated(unsafe) static var log: [(path: String, body: String)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 65536)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                body.append(buf, count: n)
            }
            stream.close()
        }
        FakeClaude.log.append((request.url!.path, String(decoding: body, as: UTF8.self)))
        let (status, data) = FakeClaude.handler!(request, body)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func json(_ obj: Any) -> (Int, Data) { (200, try! JSONSerialization.data(withJSONObject: obj)) }
}

@Suite(.serialized)
struct IssueDrafterTests {
    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeClaude.self]
        FakeClaude.log = []
        return URLSession(configuration: config)
    }

    private static func reply(_ text: String, stop: String = "end_turn") -> (Int, Data) {
        FakeClaude.json(["stop_reason": stop, "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]]])
    }

    @Test func draftsFromTheModelsJSONAnswer() async throws {
        FakeClaude.handler = { req, _ in
            #expect(req.value(forHTTPHeaderField: "x-api-key") == "sk-test")
            #expect(req.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
            return Self.reply(#"{"title":"Save button does nothing on the settings page","body":"Clicking Save does not store the changes. Done when the settings stay after a reload."}"#)
        }
        let d = IssueDrafter(apiKey: "sk-test", session: session())
        let draft = try await d.draft(png: Data([0x89, 0x50]), note: "after update", repo: "acme/web")
        #expect(draft.title == "Save button does nothing on the settings page")
        let sent = try #require(try JSONSerialization.jsonObject(with: Data(FakeClaude.log[0].body.utf8)) as? [String: Any])
        #expect(sent["model"] as? String == "claude-haiku-5-5")
        let config = sent["output_config"] as? [String: Any]
        #expect(config?["effort"] as? String == "low")
        #expect((config?["format"] as? [String: Any])?["type"] as? String == "json_schema")
        let content = ((sent["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]) ?? []
        #expect(content.first?["type"] as? String == "image")
        #expect((content.last?["text"] as? String)?.contains("after update") == true)
    }

    @Test func refusalsCutOffsAndHTTPErrorsAreReported() async {
        let d = IssueDrafter(apiKey: "sk-test", session: session())
        for (handler, expected) in [
            ({ (_: URLRequest, _: Data) in Self.reply("", stop: "refusal") }, IssueDrafter.DraftError.refused),
            ({ (_: URLRequest, _: Data) in Self.reply(#"{"title":"x"#, stop: "max_tokens") }, .cutOff),
            ({ (_: URLRequest, _: Data) in FakeClaude.json(["error": ["message": "invalid x-api-key"]]) }, .badResponse),
        ] {
            FakeClaude.handler = handler
            do throws(IssueDrafter.DraftError) {
                _ = try await d.draft(png: Data([1]), note: "", repo: "a/b")
                Issue.record("expected \(expected)")
            } catch {
                #expect(error == expected)
            }
        }
        FakeClaude.handler = { _, _ in (401, try! JSONSerialization.data(withJSONObject: ["error": ["message": "invalid x-api-key"]])) }
        do throws(IssueDrafter.DraftError) {
            _ = try await d.draft(png: Data([1]), note: "", repo: "a/b")
        } catch {
            #expect(error == .http(401, "invalid x-api-key"))
            #expect(error.localizedDescription.contains("not valid"))
        }
        do throws(IssueDrafter.DraftError) {
            _ = try await IssueDrafter(apiKey: "").draft(png: Data([1]), note: "", repo: "a/b")
        } catch {
            #expect(error == .noKey)
        }
    }

    @Test func githubLinkOnlyForPlainOwnerSlashRepo() {
        let d = IssueDrafter.Draft(title: "Crash on save", body: "It crashes.")
        let url = IssueDrafter.newIssueURL(repo: "msmenzyk/supershot", draft: d)
        #expect(url?.absoluteString.hasPrefix("https://github.com/msmenzyk/supershot/issues/new?title=Crash%20on%20save") == true)
        #expect(IssueDrafter.newIssueURL(repo: "a/b/c", draft: d) == nil)
        #expect(IssueDrafter.newIssueURL(repo: "../evil", draft: d) == nil)
        #expect(IssueDrafter.newIssueURL(repo: "evil.com#/x", draft: d) == nil)
        #expect(IssueDrafter.newIssueURL(repo: "owner/..", draft: d) == nil)
        #expect(IssueDrafter.newIssueURL(repo: "owner/my.repo_v2", draft: d) != nil)
    }
}
