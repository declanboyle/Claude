import XCTest
@testable import DiaryCore

final class DiaryServiceTests: XCTestCase {
    final class Stub: URLProtocol {
        nonisolated(unsafe) static var respond: (URLRequest) -> (Int, [String: String], [Data], URLError?) = { _ in (200, [:], [], nil) }
        nonisolated(unsafe) static var seen: URLRequest?
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            Self.seen = request
            let (status, headers, chunks, error) = Self.respond(request)
            if status > 0 {
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
                for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
            }
            if let error { client?.urlProtocol(self, didFailWithError: error) } else { client?.urlProtocolDidFinishLoading(self) }
        }
    }
    var service: DiaryService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return DiaryService(connection: Connection(address: "https://diary.example", token: "t0ken")!, session: URLSession(configuration: configuration))
    }
    let request = ReplyRequest(requestId: UUID(), now: "now", personality: Personality(), turns: [Turn(.writer, "Hi")], memories: [], passages: [])

    func collect() async -> (String, ServiceError?) {
        var text = ""
        do { for try await piece in service.reply(to: request) { text += piece }; return (text, nil) }
        catch { return (text, error as? ServiceError) }
    }

    func testStreamsAReplySplitAnywhere() async {
        let raw = Data(": open\n\nevent: text\ndata: {\"text\":\"Ca\"}\n\nevent: text\r\ndata: {\"text\":\"fé—yes\"}\r\n\r\nevent: done\ndata: {}\n\n".utf8)
        Stub.respond = { _ in (200, [:], stride(from: 0, to: raw.count, by: 7).map { raw[$0..<min($0 + 7, raw.count)] }, nil) }
        let (text, error) = await collect()
        XCTAssertEqual(text, "Café—yes"); XCTAssertNil(error)
        XCTAssertEqual(Stub.seen?.value(forHTTPHeaderField: "Authorization"), "Bearer t0ken")
        XCTAssertEqual(Stub.seen?.url?.absoluteString, "https://diary.example/v1/reply")
    }
    func testKeepsWhatArrivedBeforeAnInterruption() async {
        Stub.respond = { _ in (200, [:], [Data("event: text\ndata: {\"text\":\"Half a\"}\n\n".utf8)], nil) }
        let (text, error) = await collect()
        XCTAssertEqual(text, "Half a"); XCTAssertEqual(error, .interrupted)
    }
    func testErrorsAreToldApart() async {
        func after(_ status: Int, _ body: String, _ headers: [String: String] = [:]) async -> ServiceError? {
            Stub.respond = { _ in (status, headers, [Data(body.utf8)], nil) }
            return await collect().1
        }
        let busy = await after(429, #"{"error":{"code":"rate_limited","message":""}}"#, ["Retry-After": "9"])
        XCTAssertEqual(busy, .busy(retryAfter: 9))
        let token = await after(401, #"{"error":{"code":"unauthorized","message":""}}"#)
        XCTAssertEqual(token, .wrongToken)
        let stranger = await after(404, "<html>")
        XCTAssertEqual(stranger, .serverUnreachable)
        let declined = await after(200, "event: error\ndata: {\"code\":\"declined\"}\n\n")
        XCTAssertEqual(declined, .declined)
        let provider = await after(200, "event: error\ndata: {\"code\":\"provider_busy\",\"retryAfter\":6.2}\n\n")
        XCTAssertEqual(provider, .busy(retryAfter: 7))
        for (code, expected) in [(URLError.Code.notConnectedToInternet, ServiceError.offline), (.cannotConnectToHost, .serverUnreachable), (.timedOut, .serverUnreachable)] {
            Stub.respond = { _ in (0, [:], [], URLError(code)) }
            let error = await collect().1
            XCTAssertEqual(error, expected)
        }
    }

    func testConnectionRefusesUnencryptedInternetAddresses() {
        func url(_ s: String) -> String? { Connection(address: s, token: "t")?.url.absoluteString }
        XCTAssertEqual(url("diary.example.com/"), "https://diary.example.com")
        XCTAssertEqual(url("https://diary.example.com/base"), "https://diary.example.com/base")
        XCTAssertNil(url("http://diary.example.com"))
        XCTAssertNil(url("http://10.evil.com"))
        XCTAssertNil(url("ftp://diary.example.com"))
        XCTAssertEqual(url("192.168.1.20:8787"), "http://192.168.1.20:8787")
        XCTAssertEqual(url("studio.local:8787"), "http://studio.local:8787")
        XCTAssertEqual(url("http://localhost:8787"), "http://localhost:8787")
        XCTAssertNil(url("http://172.32.0.1")); XCTAssertNotNil(url("http://172.31.0.1"))
        XCTAssertNil(url("")); XCTAssertNil(Connection(address: "a.example", token: " "))
    }

    func testRecentTurns() {
        let turns = [Turn(.writer, "a"), Turn(.writer, "b"), Turn(.diary, " "), Turn(.diary, "c"), Turn(.writer, "d")]
        XCTAssertEqual(Turn.recent(turns), [Turn(.writer, "a\nb"), Turn(.diary, "c"), Turn(.writer, "d")])
        let long = (0..<10).flatMap { [Turn(.writer, "\($0)" + String(repeating: "w", count: 99)), Turn(.diary, String(repeating: "d", count: 100))] } + [Turn(.writer, "last")]
        let kept = Turn.recent(long, characterBudget: 350)
        XCTAssertEqual(kept.first?.role, .writer); XCTAssertEqual(kept.last?.text, "last"); XCTAssertLessThan(kept.count, 6)
        XCTAssertEqual(Turn.recent([Turn(.writer, String(repeating: "x", count: 500))], characterBudget: 10).count, 1)
    }
}
