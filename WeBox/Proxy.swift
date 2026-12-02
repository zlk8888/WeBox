import Foundation
import Network

// 本地转发：把 m3u8 / 分片请求转到真正的 CDN，并带上 Referer
final class Proxy {
    static let shared = Proxy()

    private let queue = DispatchQueue(label: "webox.proxy")
    private var listener: NWListener?
    private(set) var port: UInt16 = 0

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 60
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: cfg)
    }()

    func start() {
        queue.async {
            if self.listener != nil { return }
            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                let l = try NWListener(using: params, on: .any)
                l.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if let p = l.port {
                            self.port = p.rawValue
                        }
                    case .failed:
                        self.listener = nil
                        self.port = 0
                    default:
                        break
                    }
                }
                l.newConnectionHandler = { conn in
                    self.accept(conn)
                }
                l.start(queue: self.queue)
                self.listener = l
            } catch {
                self.listener = nil
                self.port = 0
            }
        }
    }

    func waitReady() async -> UInt16 {
        for _ in 0..<40 {
            if port != 0 {
                return port
            }
            try? await Task.sleep(nanoseconds: 100000000)
        }
        return port
    }

    func localURL(_ remote: String) -> String? {
        let p = port
        if p == 0 { return nil }
        guard let enc = remote.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            return nil
        }
        return "http://127.0.0.1:" + String(p) + "/p?u=" + enc
    }

    // MARK: - 连接

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        readHead(conn, buffer: Data())
    }

    private func readHead(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, isComplete, error in
            var buf = buffer
            if let d = data {
                buf.append(d)
            }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                let headData = buf.subdata(in: 0..<r.lowerBound)
                let head = String(data: headData, encoding: .utf8) ?? ""
                self.serve(conn, head: head)
                return
            }
            if error != nil || isComplete || buf.count > 32768 {
                conn.cancel()
                return
            }
            self.readHead(conn, buffer: buf)
        }
    }

    private func serve(_ conn: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        guard let firstLine = lines.first, !firstLine.isEmpty else {
            conn.cancel()
            return
        }
        let parts = firstLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            conn.cancel()
            return
        }
        let target = parts[1]
        guard let r = target.range(of: "u=") else {
            respond(conn, 404, type: "text/plain", body: Data("not found".utf8))
            return
        }
        var enc = String(target[r.upperBound...])
        if let amp = enc.range(of: "&") {
            enc = String(enc[enc.startIndex..<amp.lowerBound])
        }
        guard let remote = enc.removingPercentEncoding, remote.hasPrefix("http") else {
            respond(conn, 404, type: "text/plain", body: Data("bad param".utf8))
            return
        }
        fetch(conn, remote: remote)
    }

    // MARK: - 上游取数

    private func fetch(_ conn: NWConnection, remote: String) {
        guard let url = URL(string: remote) else {
            respond(conn, 404, type: "text/plain", body: Data("bad url".utf8))
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(Web.shared.ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        session.dataTask(with: req) { data, resp, _ in
            guard let d = data, !d.isEmpty else {
                self.respond(conn, 502, type: "text/plain", body: Data("upstream failed".utf8))
                return
            }
            let http = resp as? HTTPURLResponse
            if let code = http?.statusCode, code >= 400 {
                let msg = "upstream " + String(code)
                self.respond(conn, 502, type: "text/plain", body: Data(msg.utf8))
                return
            }
            let ctype = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if self.isPlaylist(remote: remote, ctype: ctype, data: d) {
                let text = String(data: d, encoding: .utf8) ?? ""
                let base = http?.url ?? url
                let out = self.rewrite(text, base: base)
                self.respond(conn, 200, type: "application/vnd.apple.mpegurl", body: Data(out.utf8))
            } else {
                var mime = ctype
                if mime.isEmpty || mime.contains("text/plain") {
                    mime = self.mimeFor(remote)
                }
                self.respond(conn, 200, type: mime, body: d)
            }
        }.resume()
    }

    private func isPlaylist(remote: String, ctype: String, data: Data) -> Bool {
        if remote.contains(".m3u8") { return true }
        if ctype.contains("mpegurl") { return true }
        if let s = String(data: data.prefix(16), encoding: .utf8), s.hasPrefix("#EXTM3U") {
            return true
        }
        return false
    }

    // MARK: - 播放列表改写

    private func rewrite(_ text: String, base: URL) -> String {
        var lines: [String] = []
        let raw = text.components(separatedBy: "\n")
        for item in raw {
            let line = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                lines.append("")
                continue
            }
            if line.hasPrefix("#") {
                lines.append(rewriteTags(line, base: base))
            } else if let abs = URL(string: line, relativeTo: base)?.absoluteString {
                if let p = localURL(abs) {
                    lines.append(p)
                } else {
                    lines.append(line)
                }
            } else {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    // 处理 #EXT-X-KEY / #EXT-X-MAP 里的 URI="..."
    private func rewriteTags(_ line: String, base: URL) -> String {
        if !line.contains("URI=\"") { return line }
        var out = ""
        var rest = Substring(line)
        while let r = rest.range(of: "URI=\"") {
            out += String(rest[rest.startIndex..<r.upperBound])
            let after = rest[r.upperBound...]
            if let q = after.firstIndex(of: "\"") {
                let u = String(after[after.startIndex..<q])
                if let abs = URL(string: u, relativeTo: base)?.absoluteString, let p = localURL(abs) {
                    out += p
                } else {
                    out += u
                }
                out += "\""
                rest = after[after.index(after: q)...]
            } else {
                out += String(after)
                rest = Substring("")
            }
        }
        out += String(rest)
        return out
    }

    // MARK: - 响应

    private func respond(_ conn: NWConnection, _ code: Int, type: String, body: Data) {
        var reason = "OK"
        if code == 404 { reason = "Not Found" }
        if code == 502 { reason = "Bad Gateway" }
        if code == 400 { reason = "Bad Request" }

        var head = "HTTP/1.1 " + String(code) + " " + reason + "\r\n"
        head += "Content-Type: " + type + "\r\n"
        head += "Content-Length: " + String(body.count) + "\r\n"
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Cache-Control: no-cache\r\n"
        head += "Connection: close\r\n\r\n"

        if let hd = head.data(using: .utf8) {
            conn.send(content: hd, completion: .contentProcessed { _ in })
        }
        sendBody(conn, body: body, offset: 0)
    }

    private func sendBody(_ conn: NWConnection, body: Data, offset: Int) {
        let chunk = 262144
        if offset >= body.count {
            conn.cancel()
            return
        }
        let end = min(offset + chunk, body.count)
        let piece = body.subdata(in: offset..<end)
        conn.send(content: piece, completion: .contentProcessed { err in
            if err != nil {
                conn.cancel()
                return
            }
            self.sendBody(conn, body: body, offset: end)
        })
    }

    private func mimeFor(_ url: String) -> String {
        let u = url.lowercased()
        let path = u.components(separatedBy: "?").first ?? u
        if path.hasSuffix(".ts") { return "video/mp2t" }
        if path.hasSuffix(".m4s") { return "video/iso.segment" }
        if path.hasSuffix(".mp4") { return "video/mp4" }
        if path.hasSuffix(".aac") { return "audio/aac" }
        if path.hasSuffix(".m3u8") { return "application/vnd.apple.mpegurl" }
        if path.hasSuffix(".jpg") || path.hasSuffix(".jpeg") { return "image/jpeg" }
        if path.hasSuffix(".png") { return "image/png" }
        if path.hasSuffix(".webp") { return "image/webp" }
        return "application/octet-stream"
    }
}
