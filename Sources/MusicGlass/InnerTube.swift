import Foundation

/// 유튜브 내부 API(InnerTube)로 음원 주소를 바로 받는다. yt-dlp(3~5초)보다 빠르다(1초 안팎).
/// visionOS 앱처럼 요청하고, 유튜브 첫 접속 때 주는 익명 방문자 토큰(visitorData)을 붙인다.
/// 막히거나 형식이 바뀌면 nil → 호출한 쪽이 yt-dlp 로 돌아간다.
enum InnerTube {
    private static let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 6
        c.timeoutIntervalForResource = 8
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    private actor Visitor {
        var value: String?
        var fetching: Task<String?, Never>?
        func get(refresh: Bool = false) async -> String? {
            if refresh { value = nil }
            if let value { return value }
            if let fetching { return await fetching.value }
            let t = Task<String?, Never> {
                var req = URLRequest(url: URL(string: "https://www.youtube.com/sw.js_data")!)
                req.setValue(InnerTube.ua, forHTTPHeaderField: "User-Agent")
                guard let (d, _) = try? await InnerTube.session.data(for: req),
                      let s = String(data: d, encoding: .utf8),
                      let r = s.range(of: #""(Cg[A-Za-z0-9_%\-]{20,})""#, options: .regularExpression) else { return nil }
                return String(s[r].dropFirst().dropLast())
            }
            fetching = t
            let v = await t.value
            fetching = nil
            value = v
            return v
        }
    }
    private static let visitor = Visitor()

    /// 앱 시작 때 미리 받아 두면 첫 곡도 빠르다
    static func prewarm() { Task { _ = await visitor.get() } }

    static func audioURL(videoID: String) async -> URL? {
        if let u = await attempt(videoID, refresh: false) { return u }
        // 토큰이 오래돼 막혔을 수 있으니 새로 받아 한 번 더
        return await attempt(videoID, refresh: true)
    }

    /// 플레이어 응답 전체 (자막 목록 등). 막히면 토큰을 새로 받아 한 번 더.
    static func player(videoID: String) async -> [String: Any]? {
        if let r = await playerJSON(videoID, refresh: false) { return r }
        return await playerJSON(videoID, refresh: true)
    }

    private static func attempt(_ id: String, refresh: Bool) async -> URL? {
        guard let root = await playerJSON(id, refresh: refresh),
              let sd = root["streamingData"] as? [String: Any],
              let fs = sd["adaptiveFormats"] as? [[String: Any]] else { return nil }
        // AVPlayer 가 틀 수 있는 m4a(AAC): 140(128k) > 141(256k) > 그 밖의 audio/mp4
        let audio = fs.filter { ($0["mimeType"] as? String ?? "").hasPrefix("audio/mp4") && $0["url"] is String }
        let pick = audio.first { ($0["itag"] as? Int) == 140 } ?? audio.first { ($0["itag"] as? Int) == 141 } ?? audio.first
        guard let s = pick?["url"] as? String,
              !s.contains("&n="), !s.contains("?n=") else { return nil }   // 풀어야 하는 값이 붙어 오면 yt-dlp 에 맡긴다
        return URL(string: s)
    }

    private static func playerJSON(_ id: String, refresh: Bool) async -> [String: Any]? {
        guard let vd = await visitor.get(refresh: refresh) else { return nil }
        let body: [String: Any] = [
            "context": ["client": [
                "clientName": "VISIONOS", "clientVersion": "1.02",
                "deviceMake": "Apple", "deviceModel": "RealityDevice17,1",
                "osName": "visionOS", "osVersion": "26.5.23O471",
                "hl": ytHL, "gl": "KR", "visitorData": vd,
            ]],
            "videoId": id, "contentCheckOk": true, "racyCheckOk": true,
        ]
        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("101", forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue("1.02", forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id")
        guard let (d, _) = try? await session.data(for: req),
              let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              (root["playabilityStatus"] as? [String: Any])?["status"] as? String == "OK" else { return nil }
        return root
    }
}

extension InnerTube {
    /// 업로드 날짜 ("2024년 3월 5일 · 8개월 전"). 못 찾으면 nil.
    static func uploadText(videoID: String) async -> String? {
        if let c = uploadCache[videoID] { return c }
        guard let root = await player(videoID: videoID),
              let mf = (root["microformat"] as? [String: Any])?["playerMicroformatRenderer"] as? [String: Any],
              let raw = (mf["publishDate"] ?? mf["uploadDate"]) as? String else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withFullDate, .withTime, .withDashSeparatorInDate, .withColonSeparatorInTime, .withTimeZone]
        let d = iso.date(from: raw) ?? { () -> Date? in let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.date(from: String(raw.prefix(10))) }()
        guard let d else { return nil }
        let f = DateFormatter(); f.dateStyle = .long; f.locale = Locale(identifier: ytHL == "en" ? "en_US" : "ko_KR")
        let r = RelativeDateTimeFormatter(); r.unitsStyle = .full; r.locale = f.locale
        let out = f.string(from: d) + " · " + r.localizedString(for: d, relativeTo: Date())
        uploadCache[videoID] = out
        return out
    }
    nonisolated(unsafe) private static var uploadCache: [String: String] = [:]
}

extension InnerTube {
    /// "조회수 12만회 · 3개월 전" 한 줄 (카드용). 못 찾으면 nil.
    static func metaLine(videoID: String) async -> String? {
        if let c = metaCache[videoID] { return c }
        await metaGate.enter(); defer { Task { await metaGate.leave() } }
        guard let root = await player(videoID: videoID) else { return nil }
        var parts: [String] = []
        if let v = ((root["videoDetails"] as? [String: Any])?["viewCount"] as? String).flatMap(Int.init) { parts.append(countText(v)) }
        if let u = await uploadText(videoID: videoID), let rel = u.components(separatedBy: " · ").last { parts.append(rel) }
        guard !parts.isEmpty else { return nil }
        let out = parts.joined(separator: " · ")
        metaCache[videoID] = out
        return out
    }
    private static func countText(_ n: Int) -> String {
        if ytHL == "en" {
            if n >= 1_000_000 { return String(format: "%.1fM views", Double(n) / 1e6) }
            if n >= 1000 { return String(format: "%.1fK views", Double(n) / 1e3) }
            return "\(n) views"
        }
        if n >= 100_000_000 { return String(format: "조회수 %.1f억회", Double(n) / 1e8) }
        if n >= 10_000 { return "조회수 \(n >= 1_000_000 ? "\(n / 10_000)" : String(format: "%.1f", Double(n) / 1e4))만회" }
        if n >= 1000 { return String(format: "조회수 %.1f천회", Double(n) / 1e3) }
        return "조회수 \(n)회"
    }
    nonisolated(unsafe) private static var metaCache: [String: String] = [:]
}

/// 카드 정보 요청이 한꺼번에 몰리지 않게 동시에 2개까지만
actor MetaGate {
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func enter() async {
        if running >= 2 { await withCheckedContinuation { waiters.append($0) } } else { running += 1 }
    }
    func leave() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }
}
let metaGate = MetaGate()

extension InnerTube {
    /// 분리형 HLS 목록에서 AVPlayer 가 틀 수 있는(H.264/HEVC) 화질 하나만 남긴 목록을 만들어 그 화질로 바로 튼다.
    /// maxHeight 가 없으면 가장 높은 화질, 있으면 그 이하 중 가장 높은 화질. 실패하면 원래 주소 그대로.
    static func bestHLS(_ url: URL, maxHeight: Int? = nil) async -> URL {
        guard let (d, _) = try? await URLSession.shared.data(from: url),
              let text = String(data: d, encoding: .utf8), text.hasPrefix("#EXTM3U") else { return url }
        let lines = text.components(separatedBy: "\n")
        struct V { var info: String; var uri: String; var h: Int; var bw: Int }
        var variants: [V] = [], head: [String] = []
        var i = 0
        while i < lines.count {
            let l = lines[i]
            if l.hasPrefix("#EXT-X-STREAM-INF"), i + 1 < lines.count {
                let c = l.lowercased()
                let ok = c.contains("avc1") || c.contains("hvc1") || c.contains("hev1")
                var h = 0, bw = 0
                if let r = l.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression) { h = Int(l[r].split(separator: "x").last ?? "") ?? 0 }
                if let r = l.range(of: #"[,:]BANDWIDTH=\d+"#, options: .regularExpression) { bw = Int(l[r].split(separator: "=").last ?? "") ?? 0 }
                if ok { variants.append(V(info: l, uri: lines[i + 1], h: h, bw: bw)) }
                i += 2; continue
            }
            if l.hasPrefix("#EXT-X-I-FRAME-STREAM-INF") { i += 1; continue }
            head.append(l); i += 1
        }
        let heights = variants.map(\.h).filter { $0 > 0 }
        guard !heights.isEmpty else { return url }
        let target: Int
        if let m = maxHeight { target = heights.filter { $0 <= m + 1 }.max() ?? heights.min()! } else { target = heights.max()! }
        guard let best = variants.filter({ $0.h == target }).max(by: { $0.bw < $1.bw }) else { return url }
        let out = (head.filter { !$0.isEmpty } + [best.info, best.uri]).joined(separator: "\n") + "\n"
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("mg-\(UUID().uuidString).m3u8")
        do { try out.write(to: f, atomically: true, encoding: .utf8); return f } catch { return url }
    }
    /// 이 영상에서 고를 수 있는 화질(세로 픽셀) 목록
    static func heights(of url: URL) async -> [Int] {
        guard let (d, _) = try? await URLSession.shared.data(from: url), let t = String(data: d, encoding: .utf8) else { return [] }
        var hs = Set<Int>()
        for l in t.components(separatedBy: "\n") where l.hasPrefix("#EXT-X-STREAM-INF") {
            let c = l.lowercased()
            guard c.contains("avc1") || c.contains("hvc1") || c.contains("hev1"),
                  let r = l.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression), let h = Int(l[r].split(separator: "x").last ?? "") else { continue }
            hs.insert(h)
        }
        return hs.sorted(by: >)
    }
}
