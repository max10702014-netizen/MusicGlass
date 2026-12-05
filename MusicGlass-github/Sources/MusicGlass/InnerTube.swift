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
