#if DEBUG
import Foundation

/// Fake Xtream Codes server for tests. Login: demo / demo. Enabled in the app with `-mockXtream`.
final class MockXtreamURLProtocol: URLProtocol {
    /// Tests can override responses; nil uses `fixtures`.
    static var handler: ((URLRequest) throws -> (Int, Data))?

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockXtreamURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let (status, data) = try (Self.handler ?? Self.fixtures)(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    static func fixtures(_ request: URLRequest) throws -> (Int, Data) {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        func query(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard query("username") == "demo", query("password") == "demo" else {
            return (200, Data(#"{"user_info":{"auth":0}}"#.utf8))
        }
        let body: String
        switch query("action") {
        case nil:
            body = #"{"user_info":{"auth":1,"status":"Active","username":"demo"},"server_info":{"url":"mock"}}"#
        case "get_live_categories":
            body = #"[{"category_id":"1","category_name":"News","parent_id":0},{"category_id":2,"category_name":"Sports","parent_id":0}]"#
        case "get_live_streams":
            let news = #"{"num":1,"name":"Demo News HD","stream_type":"live","stream_id":101,"stream_icon":"","category_id":"1"}"#
            let sports = #"{"num":2,"name":"Demo Sports","stream_type":"live","stream_id":"102","stream_icon":null,"category_id":"2"}"#
            switch query("category_id") {
            case "1": body = "[\(news)]"
            case "2": body = "[\(sports)]"
            default: body = "[\(news),\(sports)]"
            }
        case "get_vod_categories":
            body = #"[{"category_id":"10","category_name":"Movies"}]"#
        case "get_vod_streams":
            body = #"[{"stream_id":"201","name":"Demo Movie","container_extension":"mp4","stream_icon":null},{"stream_id":202,"name":"Demo MKV Movie","container_extension":"mkv"}]"#
        default:
            return (404, Data())
        }
        return (200, Data(body.utf8))
    }
}
#endif
