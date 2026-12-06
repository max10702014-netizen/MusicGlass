import Foundation

/// 유튜브 내부 API로 검색 (yt-dlp 없이)
enum YouTubeSearch {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 8
        return URLSession(configuration: c)
    }()

    static func search(_ q: String) async -> [Track] {
        let body: [String: Any] = [
            "context": ["client": ["clientName": "WEB", "clientVersion": "2.20251201.01.00", "hl": ytHL, "gl": "KR"]],
            "query": q,
        ]
        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 26_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (d, _) = try? await session.data(for: req),
              let root = try? JSONSerialization.jsonObject(with: d) else { return [] }
        var out: [Track] = []
        func text(_ o: Any?) -> String {
            guard let o = o as? [String: Any] else { return "" }
            if let s = o["simpleText"] as? String { return s }
            return (o["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        }
        func walk(_ o: Any) {
            if let dct = o as? [String: Any] {
                if let v = dct["videoRenderer"] as? [String: Any], let id = v["videoId"] as? String {
                    let ch = text(v["ownerText"])
                    let len = text(v["lengthText"])
                    guard !len.isEmpty else { return }   // 라이브 방송 제외
                    let artist = ch.hasSuffix(" - Topic") ? String(ch.dropLast(8)) : ch
                    out.append(Track(id: id, title: text(v["title"]), artist: artist, duration: parseLength(len), channel: ch))
                    return
                }
                dct.values.forEach(walk)
            } else if let arr = o as? [Any] { arr.forEach(walk) }
        }
        walk(root)
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    static func parseLength(_ s: String) -> Double? {
        let parts = s.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    /// 곡 이름·가수·길이로 공식 음원(가능하면 "- Topic") 찾기
    static func findOfficial(title: String, artist: String, duration: Double?) async -> Track? {
        let core = flatText(Lyrics.cleanTitle(title).replacingOccurrences(of: #"\s*[\(\[].*$"#, with: "", options: .regularExpression))
        let art = primaryArtist(artist)
        let found = await search("\(art) \(Lyrics.cleanTitle(title)) topic")
        func score(_ c: Track) -> Int {
            var s = 0
            let ft = flatText(c.title)
            if c.isArtTrack { s += 10 }
            if !core.isEmpty, ft.contains(core) { s += 5 } else { s -= 6 }
            if flatText(c.channel ?? "").contains(flatText(art)) || flatText(art).contains(flatText(c.artist)) { s += 2 }
            if let d = duration, let cd = c.duration {
                let diff = abs(d - cd)
                s += diff <= 4 ? 4 : diff <= 12 ? 1 : -6
            }
            if !c.isArtTrack, looksNonMusic(c.title) { s -= 8 }
            if (c.duration ?? 0) > 900 { s -= 10 }
            // 일본어 버전 음원 (원래 제목에 가나가 없으면)
            func kana(_ x: String) -> Bool { x.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) } }
            if kana(c.title), !kana(title) { s -= 5 }
            // 노래방·커버 음원 ("TAXI (By Jo Yuri)", "(Melody Karaoke Version)")
            let karaoke = #"(?i)\(by |\(originally|karaoke|originally perf|made famous|in the style of|tribute to|instrumental|\bmr\b|melody ver|반주|노래방|male key|female key"#
            if c.title.range(of: karaoke, options: .regularExpression) != nil, title.range(of: karaoke, options: .regularExpression) == nil { s -= 30 }   // 일본 노래면 후보가 다 가나라 순위가 안 바뀐다
            return s
        }
        let best = found.prefix(12).map { ($0, score($0)) }.max { $0.1 < $1.1 }
        guard let best, best.1 >= 6 else { return nil }
        return best.0
    }
}

/// 가사 DB에 없는 곡: 올린 사람이 직접 단 유튜브 자막만 쓴다 (자동 자막은 쓰지 않음)
enum CaptionLyrics {
    static func fetch(for track: Track) async -> LyricsResult? {
        guard track.id.count == 11, let root = await InnerTube.player(videoID: track.id),
              let caps = ((root["captions"] as? [String: Any])?["playerCaptionsTracklistRenderer"] as? [String: Any])?["captionTracks"] as? [[String: Any]]
        else { return nil }
        let manual = caps.filter { ($0["kind"] as? String) != "asr" }
        func lang(_ c: [String: Any]) -> String { c["languageCode"] as? String ?? "" }
        // 한국 노래에 달린 영어 자막은 번역이다 → 곡 언어(제목·가수의 한글/가나)를 알면 그 언어 자막만
        let s = track.title + track.artist
        let song: String? = s.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) ? "ko"
            : s.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) ? "ja" : nil
        let order = song.map { [$0] } ?? ["ko", "en", "ja"]
        var pick = order.compactMap { p in manual.first { lang($0) == p || lang($0).hasPrefix(p + "-") } }.first
        if pick == nil, song == nil { pick = manual.first }
        guard let base = pick?["baseUrl"] as? String, let url = URL(string: base + "&fmt=json3"),
              var r = await load(url), r.synced.count >= 4 else { return nil }
        if let song {
            let range: ClosedRange<UInt32> = song == "ko" ? 0xAC00...0xD7A3 : 0x3040...0x30FF
            let hit = r.synced.filter { $0.text.unicodeScalars.contains { range.contains($0.value) } }.count
            guard Double(hit) >= Double(r.synced.count) * 0.3 else { return nil }
        }
        r.source = L("YouTube 자막", "YouTube captions")
        return r
    }

    private static func load(_ url: URL) async -> LyricsResult? {
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = root["events"] as? [[String: Any]] else { return nil }
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: #"\[[^\]]*\]|♪|>>|&gt;&gt;"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func num(_ v: Any?) -> Double? { (v as? Double) ?? (v as? Int).map(Double.init) }
        var raw: [(start: Double, end: Double, text: String)] = []
        for e in events {
            guard let segs = e["segs"] as? [[String: Any]], let t0 = num(e["tStartMs"]) else { continue }
            let dur = num(e["dDurationMs"]) ?? 2000
            let txt = clean(segs.compactMap { $0["utf8"] as? String }.joined())
            guard !txt.isEmpty else { continue }
            raw.append((t0 / 1000, (t0 + dur) / 1000, txt))
        }
        guard !raw.isEmpty else { return nil }
        raw.sort { $0.start < $1.start }
        let lines = raw.enumerated().map { i, r in
            LyricLine(id: i, time: r.start, text: r.text, end: min(r.end, i + 1 < raw.count ? raw[i + 1].start : r.end))
        }
        return LyricsResult(synced: lines)
    }
}
