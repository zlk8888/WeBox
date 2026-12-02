import Foundation

enum Parser {

    // 简单的 HTML 实体还原
    static func decode(_ s: String) -> String {
        var r = s
        let map: [(String, String)] = [
            ("&amp;", "&"),
            ("&quot;", "\""),
            ("&#039;", "'"),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&nbsp;", " ")
        ]
        for (k, v) in map {
            r = r.replacingOccurrences(of: k, with: v)
        }
        return r
    }

    // 返回所有匹配，每组第一个元素是整体匹配
    static func all(_ pattern: String, in text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
        let ns = text as NSString
        let matches = re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        var out: [[String]] = []
        for m in matches {
            var row: [String] = []
            for i in 0..<m.numberOfRanges {
                let r = m.range(at: i)
                if r.location == NSNotFound {
                    row.append("")
                } else {
                    row.append(ns.substring(with: r))
                }
            }
            out.append(row)
        }
        return out
    }

    static func first(_ pattern: String, in text: String) -> String? {
        let rows = all(pattern, in: text)
        if let r = rows.first, r.count > 1 {
            return r[1]
        }
        return nil
    }

    // 列表页解析：分类页 / 搜索页 / 首页共用
    static func parseList(_ html: String) -> [VideoItem] {
        var items: [VideoItem] = []
        var seen = Set<String>()

        let blocks = all("<li[^>]*data-video-vkey=\"([a-z0-9]+)\"([\\s\\S]*?)</li>", in: html)
        for b in blocks {
            if b.count < 3 { continue }
            let key = b[1]
            if key.isEmpty || seen.contains(key) { continue }
            let body = b[2]

            // 标题优先取封面的 alt（卡片里 data-title 是别的标记文字）
            var title = ""
            if let t = first("<img[^>]*class=\"[^\"]*videoThumb[^\"]*\"[^>]*alt=\"([^\"]+)\"", in: body) {
                title = decode(t)
            } else if let t = first("<img[^>]*alt=\"([^\"]+)\"", in: body) {
                title = decode(t)
            } else if let t = first("data-title=\"([^\"]+)\"", in: body) {
                title = decode(t)
            }

            var thumb = ""
            if let s = first("class=\"[^\"]*videoThumb[^\"]*\"[^>]*?\\ssrc=\"(https?://[^\"]+)\"", in: body) {
                thumb = decode(s)
            } else if let s = first("<img[^>]*?\\ssrc=\"(https?://[^\"]+)\"", in: body) {
                thumb = decode(s)
            }

            if thumb.contains(".mp4") || thumb.contains("data:image") {
                thumb = ""
            }
            if title.isEmpty { title = key }

            items.append(VideoItem(id: key, title: title, thumb: thumb))
            seen.insert(key)
        }

        // 兜底：没有 li 容器时直接从链接里捞
        if items.isEmpty {
            let links = all("href=\"/view_video\\.php\\?viewkey=([a-z0-9]+)\"", in: html)
            for r in links {
                let key = r[1]
                if key.isEmpty || seen.contains(key) { continue }
                seen.insert(key)
                items.append(VideoItem(id: key, title: key, thumb: ""))
            }
        }

        return items
    }

    // 分类
    static func parseCategories(_ html: String) -> [CatItem] {
        var out: [CatItem] = []
        var seen = Set<String>()
        let rows = all("href=\"/video\\?c=(\\d+)\"[^>]*>([\\s\\S]{0,400}?)<span>\\s*([^<]{1,40}?)\\s*</span>", in: html)
        for r in rows {
            if r.count < 4 { continue }
            let cid = r[1]
            let name = decode(r[3])
            if cid.isEmpty || name.isEmpty || seen.contains(cid) { continue }
            if name.count > 24 { continue }
            seen.insert(cid)
            out.append(CatItem(id: cid, name: name))
        }
        return out
    }

    // 详情页清晰度
    static func parseQualities(_ html: String) -> [Quality] {
        guard let r = html.range(of: "\"mediaDefinitions\":") else { return [] }
        let tail = String(html[r.upperBound...])
        guard let arr = balancedArray(tail) else { return [] }
        guard let data = arr.data(using: .utf8) else { return [] }
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: []) else { return [] }
        guard let list = raw as? [Any] else { return [] }

        var out: [Quality] = []
        var seen = Set<String>()

        for e in list {
            guard let d = e as? [String: Any] else { continue }
            let fmt = (d["format"] as? String) ?? ""
            if fmt != "hls" { continue }
            guard let u = d["videoUrl"] as? String, !u.isEmpty else { continue }
            if seen.contains(u) { continue }
            seen.insert(u)

            var h = 0
            if let n = d["height"] as? Int {
                h = n
            } else if let n = d["height"] as? NSNumber {
                h = n.intValue
            } else if let s = d["height"] as? String, let n = Int(s) {
                h = n
            }

            var q = (d["quality"] as? String) ?? ""
            if q.isEmpty {
                q = (d["quality"] as? NSNumber)?.stringValue ?? ""
            }
            var label = q.isEmpty ? "\(h)P" : "\(q)P"
            if label == "0P" { label = "默认" }

            out.append(Quality(id: u, label: label, url: u, height: h))
        }

        return sortForDefault(out)
    }

    // 默认 720 排第一，其余按清晰度降序
    static func sortForDefault(_ list: [Quality]) -> [Quality] {
        if list.count <= 1 { return list }
        var rest = list
        var head: Quality? = nil

        for q in rest {
            if q.height == 720 {
                head = q
                break
            }
        }
        if head == nil {
            let higher = rest.filter { $0.height > 720 }.sorted { $0.height < $1.height }
            head = higher.first
        }
        if head == nil {
            let lower = rest.filter { $0.height < 720 && $0.height > 0 }.sorted { $0.height > $1.height }
            head = lower.first
        }

        guard let h = head else {
            return rest.sorted { $0.height > $1.height }
        }

        rest.removeAll { $0.url == h.url }
        rest.sort { $0.height > $1.height }
        return [h] + rest
    }

    // 从 "[" 开始做括号配平，跳过字符串里的括号
    static func balancedArray(_ s: String) -> String? {
        var depth = 0
        var started = false
        var inString = false
        var escaped = false
        var out = ""

        for ch in s {
            if !started {
                if ch == "[" {
                    started = true
                    depth = 1
                    out.append(ch)
                }
                continue
            }
            out.append(ch)
            if escaped {
                escaped = false
                continue
            }
            if inString && ch == "\\" {
                escaped = true
                continue
            }
            if ch == "\"" {
                inString = !inString
                continue
            }
            if inString { continue }
            if ch == "[" {
                depth += 1
            } else if ch == "]" {
                depth -= 1
                if depth == 0 {
                    return out
                }
            }
        }
        return nil
    }

    static func parseTitle(_ html: String) -> String {
        if let t = first("<meta property=\"og:title\" content=\"([^\"]+)\"", in: html) {
            return decode(t)
        }
        return ""
    }
}
