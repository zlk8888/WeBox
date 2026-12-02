import Foundation

enum WebError: Error {
    case badURL
    case badStatus(Int)
    case empty
}

final class Web {
    static let shared = Web()

    let host = "https://www.pornhub.com"
    let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 45
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldSetCookies = true
        cfg.httpCookieAcceptPolicy = .always
        self.session = URLSession(configuration: cfg)
    }

    var requestHeaders: [String: String] {
        return [
            "User-Agent": ua,
            "Referer": host + "/",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"
        ]
    }

    func fetch(_ urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw WebError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        for (k, v) in requestHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw WebError.badStatus(http.statusCode)
        }
        if data.isEmpty { throw WebError.empty }
        return data
    }

    func html(_ urlString: String) async throws -> String {
        let data = try await fetch(urlString)
        if let s = String(data: data, encoding: .utf8), !s.isEmpty { return s }
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        return ""
    }

    func absolute(_ path: String) -> String {
        if path.hasPrefix("http") { return path }
        if path.hasPrefix("/") { return host + path }
        return host + "/" + path
    }

    func pageURL(_ path: String, page: Int) -> String {
        let base = absolute(path)
        if page <= 1 { return base }
        let sep = base.contains("?") ? "&" : "?"
        return base + sep + "page=" + String(page)
    }
}
