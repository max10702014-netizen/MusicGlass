import AppKit
import SwiftUI
import ImageIO
import CoreImage

/// 유튜브 썸네일에서 앨범아트(정사각형)만 깔끔하게 잘라 캐시한다.
@MainActor
final class ArtworkLoader {
    static let shared = ArtworkLoader()
    private let cache = NSCache<NSString, NSImage>()
    private var inflight: [String: Task<NSImage?, Never>] = [:]
    /// 곡 id → 그 곡이 실린 앨범(재생목록)의 정사각 커버. 있으면 무엇보다 먼저 쓴다.
    private var albumArt: [String: URL] = [:]

    /// 앨범 수록곡에 앨범 커버를 묶는다. force 면 이미 묶인 것도 이 앨범으로 바꾼다(앨범 페이지를 연 경우).
    func register(_ album: Album, force: Bool = false) {
        guard let s = album.art, let u = URL(string: s) else { return }
        for t in album.tracks where force || albumArt[t.id] == nil { albumArt[t.id] = u; albumName[t.id] = album.title }
    }
    /// 곡 id → 실린 앨범 이름 (재생 화면 "PLAYING FROM")
    private(set) var albumName: [String: String] = [:]
    func hasAlbumArt(_ id: String) -> Bool { albumArt[id] != nil }
    /// 뮤비를 공식 음원으로 바꿔 틀 때 앨범 커버도 넘겨준다
    func carryAlbumArt(from a: String, to b: String) {
        if let u = albumArt[a], albumArt[b] == nil { albumArt[b] = u; albumName[b] = albumName[a] }
        AlbumArt.shared.carry(from: a, to: b)
    }

    func cached(for track: Track, large: Bool) -> NSImage? {
        cache.object(forKey: key(track, large) as NSString)
    }

    func image(for track: Track, large: Bool) async -> NSImage? {
        let k = key(track, large)
        if let img = cache.object(forKey: k as NSString) { return img }
        if let t = inflight[k] { return await t.value }
        let task = Task<NSImage?, Never> {
            var img: NSImage?
            // 0순위: 이 곡이 실린 앨범의 커버 (YouTube Music 재생목록 커버, 정사각)
            if let u = await MainActor.run(body: { self.albumArt[track.id] }) {
                // 큰 화면은 고해상도 주소로 먼저 (레티나에서 640px 커버를 늘리면 깨진다)
                if large, let hi = Self.hiRes(u), hi != u, let i = await Self.fetch(hi) { return i }
                if let i = await Self.fetch(u) { return i }
            }
            // 1순위: 스포티파이에서 온 곡이면 스포티파이 앨범아트 (애플 뮤직에 없는 국내 앨범도 있다)
            if let s = await MainActor.run(body: { SpotifyAccount.shared.spotifyImage(forYouTube: track.id) }) {
                // 300px → 큰 화면은 640px 주소로
                let hi = large ? s.replacingOccurrences(of: "ab67616d00001e02", with: "ab67616d0000b273") : s
                if let u = URL(string: hi), let i = await Self.fetch(u) { return i }
                if hi != s, let u = URL(string: s), let i = await Self.fetch(u) { return i }
            }
            // 2순위: Apple Music 카탈로그의 진짜 앨범아트
            if let art = await AlbumArt.shared.url(for: track, size: large ? 1600 : 300),
               let i = await Self.fetch(art) {
                return i
            }
            if large {
                // maxres(1280×720, 띠 없음) → 없으면 hq(480×360, 위아래 띠)
                if let i = await Self.fetch(track.largeThumbnailURL) { img = Self.cropSquare(i, fraction: 1) }
                else if let i = await Self.fetch(track.fallbackThumbnailURL) { img = Self.cropSquare(i, fraction: 0.75) }
            } else if let i = await Self.fetch(track.thumbnailURL) {
                img = Self.cropSquare(i, fraction: 1)
            }
            return img
        }
        inflight[k] = task
        let result = await task.value
        inflight[k] = nil
        if let result { cache.setObject(result, forKey: k as NSString) }
        return result
    }

    /// 유튜브 썸네일만 (빠름). Apple 앨범아트를 기다리는 동안 먼저 보여 준다.
    func quick(for track: Track, large: Bool) async -> NSImage? {
        if albumArt[track.id] != nil { return await image(for: track, large: large) }
        let k = track.id + (large ? "-QL" : "-QS")
        if let img = cache.object(forKey: k as NSString) { return img }
        var img: NSImage?
        if large, let i = await Self.fetch(track.largeThumbnailURL) { img = Self.cropSquare(i, fraction: 1) }
        else if let i = await Self.fetch(track.thumbnailURL) { img = Self.cropSquare(i, fraction: 1) }
        if let img { cache.setObject(img, forKey: k as NSString) }
        return img
    }

    private func key(_ t: Track, _ large: Bool) -> String { t.id + (albumArt[t.id]?.absoluteString.suffix(12).description ?? "") + (large ? "-L" : "-S") + (t.artist.isEmpty ? "-noartist" : "") }

    /// 같은 그림의 큰 버전 주소: 스포티파이 300/640 → 2000px, 구글(유튜브 뮤직) =wN-hN / =sN → 1600px
    nonisolated static func hiRes(_ url: URL) -> URL? {
        var s = url.absoluteString
        if s.contains("i.scdn.co/image/") {
            s = s.replacingOccurrences(of: "ab67616d00001e02", with: "ab67616d000082c1")
                 .replacingOccurrences(of: "ab67616d0000b273", with: "ab67616d000082c1")
        } else if s.contains("googleusercontent.com") || s.contains("ggpht.com") {
            s = s.replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w1600-h1600", options: .regularExpression)
                 .replacingOccurrences(of: #"=s\d+"#, with: "=s1600", options: .regularExpression)
        }
        return URL(string: s)
    }

    nonisolated private static func fetch(_ url: URL) async -> NSImage? {
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return decodeImage(data)
    }

    /// 가운데 정사각형. fraction은 짧은 변 대비 크기 (hqdefault는 위아래 검은 띠 때문에 0.75).
    private static func cropSquare(_ image: NSImage, fraction: CGFloat) -> NSImage {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        let side = Int(CGFloat(min(cg.width, cg.height)) * fraction)
        let rect = CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)
        guard let c = cg.cropping(to: rect) else { return image }
        return NSImage(cgImage: c, size: NSSize(width: side, height: side))
    }
}

/// Apple Music(iTunes Search API, 키 불필요)에서 곡의 실제 앨범아트 주소를 찾는다. 결과는 디스크에 캐시.
@MainActor
final class AlbumArt {
    static let shared = AlbumArt()
    private var map: [String: String] = [:]   // id → artworkUrl100 ("" = 못 찾음)
    private var inflight: [String: Task<String, Never>] = [:]
    private let file = AppPaths.support.appendingPathComponent("albumart3.json")
    // iTunes 검색은 한꺼번에 많이 보내면 느려지거나 막혀서 동시에 2개까지만
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private func acquire() async {
        if running < 2 { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 6
        c.timeoutIntervalForResource = 10
        return URLSession(configuration: c)
    }()

    init() {
        if let d = try? Data(contentsOf: file), let m = try? JSONDecoder().decode([String: String].self, from: d) { map = m }
        else if let d = try? Data(contentsOf: AppPaths.support.appendingPathComponent("albumart.json")),
                let m = try? JSONDecoder().decode([String: String].self, from: d) {
            // 예전(iTunes 검색) 캐시: 찾은 것만 가져오고 "못 찾음"은 버려서 다시 찾게 한다
            map = m.filter { !$0.value.isEmpty }
        }
    }

    /// 원래 곡에서 찾은 앨범아트를 바꿔 트는 음원에도 쓴다 (바뀐 쪽 제목이 지저분해 못 찾을 때 대비)
    func carry(from a: String, to b: String) {
        guard let u = map[a], !u.isEmpty, (map[b] ?? "").isEmpty else { return }
        map[b] = u
        if let d = try? JSONEncoder().encode(map) { try? d.write(to: file, options: .atomic) }
    }

    func url(for track: Track, size: Int) async -> URL? {
        guard !track.artist.isEmpty else { return nil }
        let base: String
        if let cached = map[track.id] {
            base = cached
        } else if let t = inflight[track.id] {
            base = await t.value
        } else {
            let t = Task { () -> String in
                await acquire()
                defer { release() }
                return await Self.search(track) ?? "?"
            }
            inflight[track.id] = t
            let r = await t.value
            inflight[track.id] = nil
            guard r != "?" else { return nil }   // 네트워크 오류·제한: 저장하지 않고 다음에 다시 시도
            base = r
            map[track.id] = base
            if let d = try? JSONEncoder().encode(map) { try? d.write(to: file, options: .atomic) }
        }
        guard !base.isEmpty else { return nil }
        return URL(string: base.replacingOccurrences(of: "100x100bb", with: "\(size)x\(size)bb"))
    }

    private struct Response: Decodable { let results: [Item] }
    private struct Item: Decodable {
        let artistName: String
        let trackName: String?
        let collectionName: String?
        let artworkUrl100: String?
    }

    // iTunes 검색은 1분에 20번 정도만 허용하고 넘으면 403을 준다. 간격을 두고, 막히면 잠시 쉬었다 다시 시도한다.
    private static var nextSlot = Date.distantPast
    private static var blockedUntil = Date.distantPast
    private static func throttledGet(_ req: URLRequest) async -> Data? {
        for _ in 0..<4 {
            let now = Date()
            let start = max(now, nextSlot, blockedUntil)
            nextSlot = start.addingTimeInterval(0.6)
            let wait = start.timeIntervalSince(now)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if Task.isCancelled { return nil }
            guard let (data, resp) = try? await session.data(for: req) else { return nil }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return data }
            if code == 403 || code == 429 {
                blockedUntil = Date().addingTimeInterval(60)
                continue
            }
            return nil
        }
        return nil
    }

    /// 찾으면 주소, 확실히 없으면 "", 네트워크 문제면 nil
    private static func search(_ track: Track) async -> String? {
        // iTunes 검색 API는 요청이 많으면 오래 막힌다(403). Apple Music 웹 검색 결과 페이지에 담긴 데이터를 쓴다.
        let firstArtist = track.artist.components(separatedBy: ",").first ?? track.artist
        let plainArtist = firstArtist.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let title = Lyrics.cleanTitle(track.title)
        // "체포하겠어 (You're Under Arrest)" → 전체 / 바깥 / 괄호 안 제목 모두 후보
        var wants = [normalizeForMatch(title)]
        let outside = title.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        wants.append(normalizeForMatch(outside))
        let parenRE = try! NSRegularExpression(pattern: #"[\(\[]([^\)\]]+)[\)\]]"#)
        for m in parenRE.matches(in: title, range: NSRange(title.startIndex..., in: title)) {
            guard let r = Range(m.range(at: 1), in: title) else { continue }
            let inner = String(title[r])
            let low = inner.lowercased()
            if !low.hasPrefix("feat"), !low.hasPrefix("prod"), !low.hasPrefix("with") { wants.append(normalizeForMatch(inner)) }
        }
        wants = wants.filter { $0.count >= 2 }
        guard !wants.isEmpty, !plainArtist.isEmpty else { return "" }

        let artistKeys = firstArtist.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: "()[]"))
            .map(normalizeForMatch).filter { !$0.isEmpty }
        let core = outside.isEmpty ? title : outside
        // 한국 스토어(한글 제목·한글 가수명) → 못 찾으면 미국 스토어(영문 제목·영문 가수명)
        for store in ["kr", "us"] {
            var c = URLComponents(string: "https://music.apple.com/\(store)/search")!
            c.queryItems = [.init(name: "term", value: "\(plainArtist) \(core)")]
            guard let url = c.url else { continue }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
            req.setValue(store == "kr" ? "ko-KR,ko;q=0.9" : "en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
            guard let data = await throttledGet(req) else { return nil }
            let page = await Task.detached { appleMusicSongs(data) }.value
            // 가수가 맞아야 한다: 영문 이름 그대로, 또는 검색 1위 아티스트(현지화된 이름, 예: AKMU → 악뮤)
            var okArtists = Set(artistKeys)
            // 단, 영문↔한글처럼 글자가 다를 때만 (같은 영문이면 "MilliMax Zombie" → 1위 The Cranberries 처럼 엉뚱한 가수가 된다)
            func hangul(_ x: String) -> Bool { x.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }
            if let top = page.artists.first.map(normalizeForMatch), !top.isEmpty, hangul(top) != hangul(plainArtist) { okArtists.insert(top) }
            func artistOK(_ a: String) -> Bool {
                let k = normalizeForMatch(a)
                guard !k.isEmpty else { return false }
                return okArtists.contains { $0 == k || ($0.count >= 3 && k.contains($0)) || (k.count >= 3 && $0.contains(k)) }
            }
            // 제목: 같거나, 한쪽이 다른 쪽의 대부분(70% 이상)을 차지할 때만
            func titleOK(_ t: String) -> Bool {
                let k = normalizeForMatch(t)
                guard !k.isEmpty else { return false }
                return wants.contains { w in
                    if w == k { return true }
                    let (short, long) = w.count < k.count ? (w, k) : (k, w)
                    return long.contains(short) && Double(short.count) >= Double(long.count) * 0.7
                }
            }
            let variant = #"(?i)(remix|sped|slowed|inst\b|instrumental|live|acoustic|karaoke)"#
            let wantsVariant = title.range(of: variant, options: .regularExpression) != nil
            let hit = page.songs.first { s in
                artistOK(s.artist) && titleOK(s.title) && (wantsVariant || s.title.range(of: variant, options: .regularExpression) == nil)
            }
            if let art = hit?.art {
                return art.replacingOccurrences(of: "{w}x{h}bb.{f}", with: "100x100bb.jpg")
                    .replacingOccurrences(of: "{w}x{h}cc.{f}", with: "100x100bb.jpg")
            }
        }
        return ""
    }

    /// Apple Music 검색 페이지의 serialized-server-data 에서 노래(제목·아트워크 주소)만 뽑는다
    nonisolated private static func appleMusicSongs(_ data: Data) -> (songs: [(title: String, artist: String, art: String)], artists: [String]) {
        guard let html = String(data: data, encoding: .utf8),
              let r1 = html.range(of: #"<script type="application/json" id="serialized-server-data">"#),
              let r2 = html.range(of: "</script>", range: r1.upperBound..<html.endIndex),
              let json = try? JSONSerialization.jsonObject(with: Data(html[r1.upperBound..<r2.lowerBound].utf8)) else { return ([], []) }
        var songs: [(title: String, artist: String, art: String)] = []
        var artists: [String] = []
        func walk(_ o: Any) {
            if let d = o as? [String: Any] {
                let kind = (d["contentDescriptor"] as? [String: Any])?["kind"] as? String
                if kind == "song", let t = d["title"] as? String,
                   let url = ((d["artwork"] as? [String: Any])?["dictionary"] as? [String: Any])?["url"] as? String {
                    // "노래 · 악뮤" 또는 subtitleLinks [{title: "악뮤"}]
                    var artist = ""
                    if let sub = d["subtitle"] as? String, let r = sub.range(of: "·") {
                        artist = sub[r.upperBound...].trimmingCharacters(in: .whitespaces)
                    } else if let links = d["subtitleLinks"] as? [[String: Any]] {
                        artist = links.compactMap { $0["title"] as? String }.joined(separator: ", ")
                    }
                    songs.append((t, artist, url))
                } else if kind == "artist", let t = d["title"] as? String, !artists.contains(t) {
                    artists.append(t)
                }
                for v in d.values { walk(v) }
            } else if let a = o as? [Any] {
                for v in a { walk(v) }
            }
        }
        walk(json)
        return (songs, artists)
    }
}

struct Artwork: View {
    let track: Track
    let size: CGFloat
    var large = false
    var corner: CGFloat? = nil
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.3)).foregroundStyle(.secondary))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner ?? size * 0.16, style: .continuous))
        .task(id: track.id + track.artist) {
            image = ArtworkLoader.shared.cached(for: track, large: large)
            guard image == nil else { return }
            image = await ArtworkLoader.shared.quick(for: track, large: large)
            if let better = await ArtworkLoader.shared.image(for: track, large: large) { image = better }
        }
    }
}

/// 현재 곡 아트워크를 크게 흐려 배경으로 깐다. 유리 질감이 이 색을 받아 보이게 한다.
struct ArtworkBackdrop: View {
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .opacity(scheme == .dark ? 0.7 : 0.55)
                        .clipped()
                        .transition(.opacity)
                }
                // 다크 모드는 아래로 어둡게, 라이트 모드는 밝게 덮어 글자가 잘 보이게
                if scheme == .dark {
                    LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                } else {
                    LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: (player.current?.id ?? "") + (player.current?.artist ?? "")) {
            guard let t = player.current else { image = nil; return }
            guard let raw = await ArtworkLoader.shared.image(for: t, large: false) else { return }
            let img = await Task.detached(priority: .utility) { blurredBackdrop(raw) }.value
            withAnimation(.easeInOut(duration: 0.8)) { image = img }
        }
    }
}


/// 이미지를 메인 스레드 밖에서 미리 풀어 둔다 (스크롤 중 화면에 처음 그릴 때 디코딩하느라 끊기지 않게).
nonisolated func decodeImage(_ data: Data, maxPixel: Int = 800) -> NSImage? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

/// 배경용: 작게 줄여 한 번만 흐리게 만든 이미지 (매 프레임 실시간 블러 대신)
nonisolated func blurredBackdrop(_ image: NSImage) -> NSImage? {
    guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let scale = 160.0 / Double(max(cg.width, cg.height))
    let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let ctx = CIContext()
    guard let blur = CIFilter(name: "CIGaussianBlur") else { return nil }
    blur.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
    blur.setValue(12, forKey: kCIInputRadiusKey)
    guard let out = blur.outputImage?.cropped(to: ci.extent),
          let sat = CIFilter(name: "CIColorControls") else { return nil }
    sat.setValue(out, forKey: kCIInputImageKey)
    sat.setValue(1.4, forKey: kCIInputSaturationKey)
    guard let o2 = sat.outputImage, let res = ctx.createCGImage(o2, from: ci.extent) else { return nil }
    return NSImage(cgImage: res, size: NSSize(width: res.width, height: res.height))
}
