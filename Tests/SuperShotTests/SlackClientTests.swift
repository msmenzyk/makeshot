import Foundation
import Testing
@testable import SuperShot

/// Answers requests with canned JSON and records what was sent. One handler per test (tests are serialized).
final class FakeSlack: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest, Data) -> (Int, Data))?
    nonisolated(unsafe) static var log: [(path: String, body: String)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = request.httpBody ?? request.httpBodyStream.map { stream in
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                data.append(buf, count: n)
            }
            return data
        } ?? Data()
        FakeSlack.log.append((request.url!.path, String(decoding: body, as: UTF8.self)))
        let (status, data) = FakeSlack.handler!(request, body)
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func client() -> SlackClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeSlack.self]
        log = []
        return SlackClient(token: "xoxp-test", session: URLSession(configuration: config))
    }

    static func json(_ obj: Any) -> (Int, Data) { (200, try! JSONSerialization.data(withJSONObject: obj)) }
}

@Suite(.serialized)
struct SlackClientTests {
    @Test func uploadRunsTheThreeStepsWithChannelAndComment() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("shot test.png")
        try Data([1, 2, 3, 4]).write(to: file)
        FakeSlack.handler = { req, _ in
            switch req.url!.path {
            case "/api/files.getUploadURLExternal": FakeSlack.json(["ok": true, "upload_url": "https://files.slack.com/upload/abc", "file_id": "F1"])
            case "/upload/abc": (200, Data("OK".utf8))
            case "/api/files.completeUploadExternal": FakeSlack.json(["ok": true, "files": [["id": "F1", "permalink": "https://x.slack.com/files/F1"]]])
            default: (404, Data())
            }
        }
        let link = try await FakeSlack.client().upload(file: file, to: "C123", comment: "Look at this + that")
        #expect(link == "https://x.slack.com/files/F1")
        #expect(FakeSlack.log.map(\.path) == ["/api/files.getUploadURLExternal", "/upload/abc", "/api/files.completeUploadExternal"])
        #expect(FakeSlack.log[0].body.contains("length=4"))
        #expect(FakeSlack.log[1].body.count == 4)
        let complete = FakeSlack.log[2].body
        #expect(complete.contains("channel_id=C123"))
        // "+" must arrive as a plus, not as a space.
        #expect(complete.contains("initial_comment=Look%20at%20this%20%2B%20that"))
        #expect(complete.contains("F1"))
    }

    @Test func conversationsFollowPagesAndNameDMs() async throws {
        FakeSlack.handler = { req, body in
            let text = String(decoding: body, as: UTF8.self)
            switch req.url!.path {
            case "/api/users.conversations" where !text.contains("cursor="):
                return FakeSlack.json(["ok": true, "channels": [
                    ["id": "C2", "name": "random", "is_private": false],
                    ["id": "D1", "is_im": true, "user": "U1"],
                ], "response_metadata": ["next_cursor": "page2"]])
            case "/api/users.conversations":
                return FakeSlack.json(["ok": true, "channels": [
                    ["id": "C1", "name": "general"],
                    ["id": "G1", "name": "secret", "is_private": true],
                    ["id": "M1", "name": "mpdm-anna--jan--ola-1", "is_mpim": true],
                    ["id": "D2", "is_im": true, "user": "USLACKBOT"],
                ], "response_metadata": ["next_cursor": ""]])
            case "/api/users.list":
                return FakeSlack.json(["ok": true, "members": [
                    ["id": "U1", "name": "jsmith", "real_name": "Jane Smith", "profile": ["display_name": "jane"]],
                ]])
            default:
                return (404, Data())
            }
        }
        let list = try await FakeSlack.client().conversations()
        #expect(list.map(\.label) == ["#general", "#random", "🔒 secret", "@jane", "@anna, jan, ola"])
    }

    @Test func slackErrorsBecomeReadableMessages() async {
        FakeSlack.handler = { _, _ in FakeSlack.json(["ok": false, "error": "invalid_auth"]) }
        do throws(SlackError) {
            _ = try await FakeSlack.client().authTest()
            Issue.record("expected an error")
        } catch {
            #expect(error.localizedDescription.contains("token is not valid"))
        }
    }

    @Test func networkFailureIsReported() async {
        FakeSlack.handler = { _, _ in (500, Data("<html>".utf8)) }
        do throws(SlackError) {
            _ = try await FakeSlack.client().authTest()
            Issue.record("expected an error")
        } catch {
            #expect(error == .badResponse || error == .network)
        }
    }
}
