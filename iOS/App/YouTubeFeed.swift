import SwiftUI
import AVKit
import MediaPlayer

extension Color {
    static let ytBG = Color(red: 0.06, green: 0.06, blue: 0.06)
    static let ytChip = Color(white: 0.15)
    static let ytGray = Color(white: 0.67)
    static let ytRed = Color(red: 1, green: 0, blue: 0)
}

func koreanCount(_ n: Int) -> String {
    if uiEnglish {
        func f(_ v: Double, _ u: String) -> String { String(format: "%.1f", v).replacingOccurrences(of: ".0", with: "") + u }
        switch n {
        case 1_000_000_000...: return f(Double(n) / 1e9, "B")
        case 1_000_000...: return f(Double(n) / 1e6, "M")
        case 1_000...: return f(Double(n) / 1e3, "K")
        default: return "\(n)"
        }
    }
    switch n {
    case 100_000_000...: return String(format: "%.1f억", Double(n) / 1e8).replacingOccurrences(of: ".0억", with: "억")
    case 10_000...: return n >= 100_000 ? "\(n / 10_000)만" : String(format: "%.1f만", Double(n) / 1e4).replacingOccurrences(of: ".0만", with: "만")
    case 1_000...: return String(format: "%.1f천", Double(n) / 1e3).replacingOccurrences(of: ".0천", with: "천")
    default: return "\(n)"
    }
}

/// 화면 방향 고정 (영상 전체화면 때만 가로)
enum Orientation {
    @MainActor static var mask: UIInterfaceOrientationMask = .portrait
    @MainActor static func set(landscape: Bool) {
        mask = landscape ? .landscape : .portrait
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .landscapeRight : .portrait)) { _ in }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { Orientation.mask }
    }
}

/// 채널 동그라미: 사진이 있으면 사진, 없으면 첫 글자
struct ChannelAvatar: View {
    let name: String
    var url: URL? = nil
    var size: CGFloat = 36
    var body: some View {
        let h = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 360) / 360
        Circle().fill(Color(hue: h, saturation: 0.55, brightness: 0.7))
            .overlay(Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                .font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white))
            .overlay {
                if let url { AsyncImage(url: url) { i in i.resizable().scaledToFill() } placeholder: { Color.clear } }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}

/// 16:9 썸네일 + 길이 배지
struct VideoThumb: View {
    let track: Track
    var radius: CGFloat = 0
    var body: some View {
        Color.ytChip
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: track.fallbackThumbnailURL, transaction: Transaction(animation: .easeOut(duration: 0.2))) { ph in
                    if let i = ph.image { i.resizable().scaledToFill() }
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if let p = VideoResume.progress(track.id) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.35))
                            Rectangle().fill(Color.ytRed).frame(width: g.size.width * p)
                        }
                        .frame(height: 3).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !track.durationText.isEmpty {
                    Text(track.durationText).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}

/// 피드 한 칸 (유튜브 홈처럼). 채널 사진을 누르면 채널로.
struct VideoCard: View {
    let track: Track
    var showAvatar = true
    let onTap: () -> Void
    var onChannel: (() -> Void)? = nil
    var body: some View {
        let ch = track.channel ?? track.artist
        let meta = YTMeta.line[track.id]
        VStack(alignment: .leading, spacing: 0) {
            VideoThumb(track: track).contentShape(Rectangle()).onTapGesture(perform: onTap)
            HStack(alignment: .top, spacing: 12) {
                if showAvatar {
                    Button { onChannel?() } label: { ChannelAvatar(name: ch, url: YTMeta.avatar[track.id]) }.buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title).font(.system(size: 15, weight: .medium)).lineLimit(2).foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                    Text([ch, meta].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(Color.ytGray).lineLimit(2)
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)
                Spacer(minLength: 0)
                Image(systemName: "ellipsis").rotationEffect(.degrees(90)).font(.system(size: 14)).foregroundStyle(.white).padding(.top, 2)
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 22)
        }
    }
}

struct WatchItem: Identifiable { let id = UUID(); let track: Track; let list: [Track] }

/// 유튜브 탭
struct YouTubeHome: View {
    @State private var watching: WatchItem?
    @State private var channel: String?
    var body: some View {
        ScrollView {
            YouTubeFeed(onWatch: { t, l in watching = WatchItem(track: t, list: l) }, onChannel: openChannel)
                .padding(.top, 4)
        }
        .refreshable { await Store.shared.refreshFresh(force: true) }
        .task { await Store.shared.refreshFresh() }
        .background(Color.ytBG.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 4) {
                    Image(systemName: "play.rectangle.fill").foregroundStyle(Color.ytRed).font(.system(size: 22))
                    Text("YouTube").font(.system(size: 20, weight: .bold)).foregroundStyle(.white).kerning(-0.8)
                }
                .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { YTSearchView() } label: { Image(systemName: "magnifyingglass") }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $channel) { ChannelView(channelID: $0) }
        .watchOverlay($watching)
    }

    private func openChannel(_ t: Track) {
        Task { if let c = await YTAPI.channelID(forVideo: t.id) { channel = c } }
    }
}

/// 유튜브 탭 피드 내용
struct YouTubeFeed: View {
    @Environment(Store.self) private var store
    let onWatch: (Track, [Track]) -> Void
    let onChannel: (Track) -> Void
    @State private var chip = 0
    @State private var shorts = false

    private let chips = [L("전체", "All"), "Shorts", L("음악", "Music"), L("시청 기록", "History"), L("좋아요 표시한 동영상", "Liked Videos"), L("재생목록", "Playlists"), L("오프라인 저장", "Downloads")]

    private var feed: [Track] {
        switch chip {
        case 2: return (store.ytRecommended + store.ytLiked + store.ytHistory).filter(store.isMusic).uniquedByID()
        case 3: return (store.videoRecent + store.ytHistory).uniquedByID()
        case 4: return store.ytLiked
        case 6: return Downloads.shared.videos
        default: return (store.ytFresh + store.ytRecommended + store.ytHistory.prefix(20)).uniquedByID()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { i, c in
                        Button { if i == 1 { shorts = true } else { withAnimation(.snappy) { chip = i } } } label: {
                            Text(c).font(.system(size: 14, weight: .medium))
                                .foregroundStyle(chip == i ? .black : .white)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(chip == i ? Color.white : Color.ytChip, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.bottom, 12)

            if chip == 5 {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(store.ytPlaylists) { p in
                        if let t = store.ytPlaylistTracks[p.id], let first = t.first {
                            Button { onWatch(first, t) } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    ZStack(alignment: .bottomTrailing) {
                                        VideoThumb(track: first, radius: 8).frame(width: 160)
                                        Label("\(t.count)", systemImage: "list.bullet").font(.system(size: 11, weight: .semibold))
                                            .padding(.horizontal, 5).padding(.vertical, 2)
                                            .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 4)).padding(6)
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(p.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                                        Text(L("재생목록 · 동영상 \(t.count)개", "Playlist · \(t.count) videos")).font(.system(size: 12)).foregroundStyle(Color.ytGray)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            } else {
                let f = feed
                LazyVStack(spacing: 0) {
                    ForEach(Array(f.enumerated()), id: \.element.id) { i, t in
                        VideoCard(track: t, onTap: { onWatch(t, f) }, onChannel: { onChannel(t) })
                        if i == 1, chip == 0 { ShortsShelf() }
                    }
                }
                if f.isEmpty { Text(chip == 6 ? L("받은 동영상이 없어요. 영상 화면에서 '동영상 저장'을 눌러 보세요", "No downloads yet. Tap 'Save Video' on a video") : L("동영상이 없어요", "No videos")).foregroundStyle(Color.ytGray).frame(maxWidth: .infinity).padding(40) }
            }
            Color.clear.frame(height: 80)
        }
        .fullScreenCover(isPresented: $shorts) { ShortsView() }
    }
}

extension Array where Element == Track {
    func uniquedByID() -> [Track] { var s = Set<String>(); return filter { s.insert($0.id).inserted } }
}

// MARK: 유튜브 검색

struct YTSearchView: View {
    @State private var query = ""
    @State private var channels: [YTChannelHit] = []
    @State private var videos: [Track] = []
    @State private var loading = false
    @State private var watching: WatchItem?
    @State private var channel: String?
    @State private var recent: [String] = UserDefaults.standard.stringArray(forKey: "ytRecentSearches") ?? []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if videos.isEmpty && channels.isEmpty && !loading {
                    ForEach(recent, id: \.self) { q in
                        HStack(spacing: 16) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.ytGray)
                            Text(q)
                            Spacer()
                            Image(systemName: "arrow.up.left").foregroundStyle(Color.ytGray)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .contentShape(Rectangle())
                        .onTapGesture { query = q; run() }
                    }
                }
                ForEach(channels) { c in
                    Button { channel = c.id } label: {
                        HStack(spacing: 16) {
                            ChannelAvatar(name: c.name, url: c.avatar, size: 80)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(c.name).font(.system(size: 16, weight: .semibold))
                                Text(c.subs).font(.system(size: 12)).foregroundStyle(Color.ytGray)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 24).padding(.vertical, 12)
                    }.buttonStyle(.plain)
                }
                ForEach(videos) { t in
                    VideoCard(track: t, onTap: { watching = WatchItem(track: t, list: videos) },
                              onChannel: { if let c = YTMeta.channelID[t.id] { channel = c } })
                }
                Color.clear.frame(height: 80)
            }
        }
        .overlay { if loading { ProgressView() } }
        .background(Color.ytBG.ignoresSafeArea())
        .navigationTitle(L("YouTube 검색", "Search YouTube"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(L("YouTube 검색", "Search YouTube")))
        .onSubmit(of: .search) { run() }
        .navigationDestination(item: $channel) { ChannelView(channelID: $0) }
        .watchOverlay($watching)
    }

    private func run() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        recent.removeAll { $0 == q }; recent.insert(q, at: 0)
        UserDefaults.standard.set(Array(recent.prefix(20)), forKey: "ytRecentSearches")
        loading = true
        Task {
            let r = await YTAPI.searchAll(q)
            channels = Array(r.channels.prefix(2)); videos = r.videos
            loading = false
        }
    }
}

// MARK: 채널

struct ChannelView: View {
    let channelID: String
    var onPlay: ((Track, [Track]) -> Void)? = nil
    @State private var ch: YTChannel?
    @State private var loadingMore = false
    @State private var watching: WatchItem?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let ch {
                    if let b = ch.banner {
                        Color.ytChip.aspectRatio(6.2, contentMode: .fit)
                            .overlay { AsyncImage(url: b) { i in i.resizable().scaledToFill() } placeholder: { Color.ytChip } }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal, 16).padding(.bottom, 16)
                    }
                    HStack(alignment: .center, spacing: 16) {
                        ChannelAvatar(name: ch.name, url: ch.avatar, size: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ch.name).font(.system(size: 22, weight: .bold)).lineLimit(2)
                            Text(ch.handle).font(.system(size: 13, weight: .medium))
                            Text([ch.subs, ch.videoCount].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 12)).foregroundStyle(Color.ytGray)
                        }
                    }
                    .padding(.horizontal, 16)
                    Text(L("구독", "Subscribe")).font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 9).background(.white, in: Capsule())
                        .padding(16)
                    Text(L("동영상", "Videos")).font(.system(size: 15, weight: .semibold)).padding(.horizontal, 16).padding(.bottom, 4)
                    Rectangle().fill(.white).frame(width: 60, height: 2).padding(.horizontal, 16).padding(.bottom, 12)
                    ForEach(ch.videos) { t in
                        VideoCard(track: t, showAvatar: false, onTap: {
                            if let onPlay { onPlay(t, ch.videos) } else { watching = WatchItem(track: t, list: ch.videos) }
                        })
                        .onAppear { if t == ch.videos.last { more() } }
                    }
                    if loadingMore { ProgressView().frame(maxWidth: .infinity).padding() }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
                Color.clear.frame(height: 80)
            }
        }
        .background(Color.ytBG.ignoresSafeArea())
        .navigationTitle(ch?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(.white)
        .task(id: channelID) { if ch == nil { ch = await YTAPI.channel(channelID) } }
        .watchOverlay($watching)
    }

    private func more() {
        guard let c = ch, let t = c.next, !loadingMore else { return }
        loadingMore = true
        Task {
            let (v, n) = await YTAPI.channelMore(t, channel: c.name)
            ch?.videos += v.filter { x in !(ch?.videos.contains(x) ?? false) }
            ch?.next = n
            loadingMore = false
        }
    }
}

// MARK: 영상 재생 모델

@MainActor @Observable
final class VideoModel {
    let av = AVPlayer()
    var views: Int?
    var uploaded: String?
    var description = ""
    var failed = false
    var loading = false
    var time: Double = 0
    var duration: Double = 0
    var playing = false
    /// HLS 에 들어 있는 화질들 (세로 픽셀)
    var qualities: [Int] = []
    /// nil = 자동
    var maxHeight: Int? = UserDefaults.standard.object(forKey: "ytMaxHeight") as? Int {
        didSet { UserDefaults.standard.set(maxHeight, forKey: "ytMaxHeight"); applyQuality() }
    }
    var speed: Float = 1 { didSet { av.defaultRate = speed; if playing { av.rate = speed } } }
    /// 지금 실제로 나오는 화질
    var currentHeight: Int?
    @ObservationIgnored private var obs: Any?
    @ObservationIgnored private var videoID: String?
    @ObservationIgnored private var lastSave = Date.distantPast

    /// 지금 위치를 이어 보기용으로 저장
    func saveResume() {
        guard let id = videoID, duration > 0 else { return }
        VideoResume.save(id, time: time, duration: duration)
    }

    init() {
        obs = av.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = t.seconds.isFinite ? t.seconds : 0
                if let d = self.av.currentItem?.duration.seconds, d.isFinite { self.duration = d }
                self.playing = self.av.timeControlStatus != .paused
                if let h = self.av.currentItem?.presentationSize.height, h > 0 { self.currentHeight = Int(h.rounded()) }
                if self.playing, Date().timeIntervalSince(self.lastSave) > 3 { self.lastSave = Date(); self.saveResume() }
                VideoRemote.update(self)
            }
        }
    }

    private func applyQuality() {
        guard let item = av.currentItem else { return }
        if let h = maxHeight {
            item.preferredMaximumResolution = CGSize(width: Double(h) * 16 / 9 + 2, height: Double(h) + 2)
        } else {
            item.preferredMaximumResolution = .zero
        }
    }

    /// 마스터 재생목록에서 화질 목록 읽기
    private func readQualities(_ url: URL) async {
        guard let (d, _) = try? await URLSession.shared.data(from: url), let txt = String(data: d, encoding: .utf8) else { return }
        var hs = Set<Int>()
        for m in txt.matches(of: /RESOLUTION=(\d+)x(\d+)/) {
            if let w = Int(m.1), let h = Int(m.2) { hs.insert(min(w, h)) }
        }
        qualities = hs.sorted(by: >)
    }

    func load(_ t: Track) {
        saveResume()
        videoID = t.id
        Store.shared.addVideoRecent(t)
        av.pause()
        av.replaceCurrentItem(with: nil)
        views = nil; description = ""; failed = false; loading = true; time = 0; duration = t.duration ?? 0
        Task {
            if let local = Downloads.shared.localURL(t.id, .video) {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                av.replaceCurrentItem(with: AVPlayerItem(url: local))
                if let p = VideoResume.position(t.id) { time = p; await av.seek(to: CMTime(seconds: p, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
                av.defaultRate = speed
                av.play()
                if speed != 1 { av.rate = speed }
                loading = false
                return
            }
            guard let root = await InnerTube.player(videoID: t.id),
                  let s = (root["streamingData"] as? [String: Any])?["hlsManifestUrl"] as? String,
                  let u = URL(string: s) else { failed = true; loading = false; return }
            let d = root["videoDetails"] as? [String: Any]
            views = (d?["viewCount"] as? String).flatMap(Int.init)
            uploaded = await InnerTube.uploadText(videoID: t.id)
            description = d?["shortDescription"] as? String ?? ""
            if let c = d?["channelId"] as? String { YTMeta.channelID[t.id] = c }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            av.replaceCurrentItem(with: AVPlayerItem(url: u))
            if let p = VideoResume.position(t.id) {
                time = p
                await av.seek(to: CMTime(seconds: p, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            applyQuality()
            av.defaultRate = speed
            av.play()
            if speed != 1 { av.rate = speed }
            loading = false
            await readQualities(u)
        }
    }

    func toggle() {
        if av.timeControlStatus == .paused { av.play(); if speed != 1 { av.rate = speed } } else { av.pause(); saveResume() }
        playing = av.timeControlStatus != .paused
    }
    func seek(_ t: Double) { time = t; av.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600)) }
}

// MARK: 영상 플레이어 (유튜브처럼: 위로 밀면 전체화면, 아래로 밀면 원래대로/닫기)

struct YTPlayer: View {
    @Bindable var model: VideoModel
    @Binding var fullscreen: Bool
    let onClose: () -> Void
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrub: Double?
    @State private var drag: CGFloat = 0
    @State private var skipFlash: (left: Bool, n: Int, id: UUID)?
    @State private var showSettings = false

    var body: some View {
        ZStack {
            Color.black
            VideoLayer(player: model.av, fill: false, autoPiP: !WatchState.shared.minimized)
            if model.loading { ProgressView().tint(.white).controlSize(.large) }
            if model.failed { Text(L("이 영상은 재생할 수 없어요", "This video can't be played")).font(.footnote).foregroundStyle(.white) }

            GeometryReader { g in
                Color.clear.contentShape(Rectangle())
                    // 두 번 탭: 왼쪽 반은 5초 뒤로, 오른쪽 반은 5초 앞으로
                    .onTapGesture(count: 2, coordinateSpace: .local) { loc in
                        let left = loc.x < g.size.width / 2
                        model.seek(model.time + (left ? -5 : 5))
                        let n = (skipFlash?.left == left ? skipFlash!.n : 0) + 5
                        let id = UUID()
                        withAnimation(.easeOut(duration: 0.15)) { skipFlash = (left, n, id) }
                        Task {
                            try? await Task.sleep(for: .seconds(0.8))
                            if skipFlash?.id == id { withAnimation(.easeIn(duration: 0.3)) { skipFlash = nil } }
                        }
                    }
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { controls.toggle() }; scheduleHide() }
            }

            if let f = skipFlash {
                GeometryReader { g in
                    ZStack {
                        Ellipse().fill(.white.opacity(0.15))
                            .frame(width: g.size.width * 0.9, height: g.size.height * 1.6)
                            .offset(x: f.left ? -g.size.width * 0.55 : g.size.width * 0.55)
                        VStack(spacing: 4) {
                            Image(systemName: f.left ? "backward.fill" : "forward.fill").font(.system(size: 18))
                            Text(L("\(f.n)초", "\(f.n) sec")).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .offset(x: f.left ? -g.size.width * 0.3 : g.size.width * 0.3)
                    }
                    .frame(width: g.size.width, height: g.size.height)
                    .clipped()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
            if controls { overlay.transition(.opacity) }
            else {
                // 컨트롤이 숨었을 때 아래 얇은 빨간 진행선
                GeometryReader { g in
                    Rectangle().fill(Color.ytRed).frame(width: g.size.width * progress, height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .allowsHitTesting(false)
            }
        }
        .offset(y: drag)
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { v in
                    guard abs(v.translation.height) > abs(v.translation.width) else { return }
                    drag = fullscreen ? max(0, v.translation.height) * 0.4 : (v.translation.height > 0 ? v.translation.height * 0.5 : 0)
                }
                .onEnded { v in
                    withAnimation(.spring(duration: 0.3)) { drag = 0 }
                    guard abs(v.translation.height) > abs(v.translation.width) else { return }
                    if v.translation.height < -50, !fullscreen { setFull(true) }
                    else if v.translation.height > 60 { if fullscreen { setFull(false) } else { onClose() } }
                }
        )
        .onAppear { scheduleHide() }
        .sheet(isPresented: $showSettings, onDismiss: scheduleHide) { QualitySheet(model: model).presentationDetents([.medium]) }
        .statusBarHidden(fullscreen)
        .persistentSystemOverlays(fullscreen ? .hidden : .automatic)
    }

    private var progress: Double { min(1, (scrub ?? model.time) / max(model.duration, 1)) }

    private var overlay: some View {
        ZStack {
            Color.black.opacity(0.4).allowsHitTesting(false)
            VStack {
                HStack {
                    Button { fullscreen ? setFull(false) : onClose() } label: {
                        Image(systemName: "chevron.down").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44)
                    }
                    Spacer()
                    Button { PiPHub.shared.start() } label: {
                        Image(systemName: "pip.enter").font(.system(size: 19, weight: .semibold)).frame(width: 44, height: 44)
                    }
                    Button { showSettings = true; hideTask?.cancel() } label: {
                        Image(systemName: "gearshape").font(.system(size: 19, weight: .semibold)).frame(width: 44, height: 44)
                    }
                }
                .padding(.horizontal, fullscreen ? 20 : 4)
                Spacer()
                HStack(alignment: .center, spacing: 8) {
                    Text("\(formatTime(scrub ?? model.time)) / \(formatTime(model.duration))")
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    Spacer()
                    Button { setFull(!fullscreen) } label: {
                        Image(systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 17, weight: .semibold)).frame(width: 40, height: 36)
                    }
                }
                .padding(.horizontal, fullscreen ? 24 : 12)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.3)).frame(height: 3)
                        Capsule().fill(Color.ytRed).frame(width: g.size.width * progress, height: 3)
                        Circle().fill(Color.ytRed).frame(width: 13, height: 13).offset(x: g.size.width * progress - 6.5)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        scrub = min(model.duration, max(0, Double(v.location.x / g.size.width) * model.duration)); hideTask?.cancel()
                    }.onEnded { _ in
                        if let s = scrub { model.seek(s) }
                        scrub = nil; scheduleHide()
                    })
                }
                .frame(height: 20)
                .padding(.horizontal, fullscreen ? 24 : 12)
                .padding(.bottom, fullscreen ? 18 : 2)
            }
            HStack(spacing: 56) {
                Button { model.seek(model.time - 5); scheduleHide() } label: { Image(systemName: "gobackward.5").font(.system(size: 26)) }
                Button { model.toggle(); scheduleHide() } label: {
                    Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.system(size: 40))
                        .frame(width: 64, height: 64).contentTransition(.symbolEffect(.replace))
                }
                Button { model.seek(model.time + 5); scheduleHide() } label: { Image(systemName: "goforward.5").font(.system(size: 26)) }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private func setFull(_ on: Bool) {
        withAnimation(.easeInOut(duration: 0.25)) { fullscreen = on }
        Orientation.set(landscape: on)
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled, model.playing, scrub == nil { withAnimation(.easeInOut(duration: 0.3)) { controls = false } }
        }
    }
}

// MARK: 영상 시청 화면

/// 유튜브처럼: 영상을 아래로 내리면 작은 창으로 계속 재생하면서 앱을 둘러볼 수 있다
@MainActor @Observable
final class WatchState {
    static let shared = WatchState()
    var item: WatchItem?
    var minimized = false
    var model = VideoModel()
    var title = ""
    var channel = ""
    func open(_ w: WatchItem) {
        if item != nil { model.saveResume(); model.av.pause() }
        model = VideoModel()
        title = w.track.title; channel = w.track.channel ?? w.track.artist
        withAnimation(.spring(duration: 0.35)) { item = w; minimized = false }
        VideoRemote.sync()
    }
    func minimize() { withAnimation(.spring(duration: 0.35)) { minimized = true } }
    func expand() { withAnimation(.spring(duration: 0.35)) { minimized = false } }
    func close() { withAnimation(.spring(duration: 0.3)) { item = nil; minimized = false }; VideoRemote.sync() }
}

extension View {
    /// 예전 fullScreenCover 자리: 영상 열기를 앱 전체 시청 화면에 넘긴다
    func watchOverlay(_ w: Binding<WatchItem?>) -> some View {
        onChange(of: w.wrappedValue?.id) { _, new in
            if new != nil, let item = w.wrappedValue { WatchState.shared.open(item); w.wrappedValue = nil }
        }
    }
}

/// 앱 맨 위에 얹는 시청 화면 (전체 · 작은 창)
struct WatchHost: View {
    var body: some View {
        let s = WatchState.shared
        if let item = s.item {
            ZStack(alignment: .bottom) {
                WatchContainer(start: item.track, list: item.list)
                    .id(item.id)
                    .opacity(s.minimized ? 0 : 1)
                    .offset(y: s.minimized ? 900 : 0)
                    .allowsHitTesting(!s.minimized)
                if s.minimized { MiniVideo().padding(.horizontal, 10).padding(.bottom, 128).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
        }
    }
}

/// 작은 창: 영상 + 제목 + 재생/닫기. 누르면 다시 크게, 아래로 밀면 닫기
struct MiniVideo: View {
    @State private var drag: CGFloat = 0
    var body: some View {
        let s = WatchState.shared
        HStack(spacing: 10) {
            VideoLayer(player: s.model.av, fill: false)
                .frame(width: 112, height: 63).background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(s.channel).font(.system(size: 12)).foregroundStyle(Color.ytGray).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { s.model.playing ? s.model.av.pause() : s.model.av.play() } label: {
                Image(systemName: s.model.playing ? "pause.fill" : "play.fill").font(.system(size: 20)).frame(width: 40, height: 44)
            }.buttonStyle(.plain)
            Button { s.close() } label: {
                Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).frame(width: 40, height: 44)
            }.buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(6)
        .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .bottom) {
            GeometryReader { g in
                Rectangle().fill(Color.ytRed).frame(width: g.size.width * (s.model.duration > 0 ? s.model.time / s.model.duration : 0), height: 2)
            }.frame(height: 2).padding(.horizontal, 10)
        }
        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
        .offset(y: drag)
        .contentShape(Rectangle())
        .onTapGesture { s.expand() }
        .gesture(DragGesture()
            .onChanged { v in drag = v.translation.height }
            .onEnded { v in
                if v.translation.height > 50 { s.close() } else if v.translation.height < -40 { s.expand() }
                withAnimation(.spring(duration: 0.3)) { drag = 0 }
            })
    }
}

/// 채널로 들어갈 수 있게 시청 화면을 내비게이션으로 감싼다
struct WatchContainer: View {
    let start: Track
    let list: [Track]
    var body: some View {
        NavigationStack { VideoWatchView(start: start, list: list).toolbar(.hidden, for: .navigationBar) }
    }
}

struct VideoWatchView: View {
    @Environment(Player.self) private var player
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let start: Track
    @State var list: [Track]
    @State private var current: Track?
    private let model: VideoModel
    @State private var showDesc = false
    @State private var info = YTWatchInfo()
    @State private var firstComment: YTComment?
    @State private var showComments = false
    @State private var fullscreen = false
    @State private var channel: String?

    init(start: Track, list: [Track]) {
        self.start = start
        self.model = WatchState.shared.model
        _list = State(initialValue: list)
    }

    var body: some View {
        let t = current ?? start
        Group {
            if fullscreen {
                GeometryReader { g in
                    YTPlayer(model: model, fullscreen: $fullscreen, onClose: close)
                        .frame(width: g.size.width, height: g.size.height)
                }
                .ignoresSafeArea(.all)
                .background(Color.black.ignoresSafeArea())
            } else {
                VStack(spacing: 0) {
                    YTPlayer(model: model, fullscreen: $fullscreen, onClose: close)
                        .aspectRatio(16 / 9, contentMode: .fit)
                    details(t)
                }
            }
        }
        .foregroundStyle(.white)
        .background((fullscreen ? Color.black : Color.ytBG).ignoresSafeArea())
        .statusBarHidden(fullscreen)
        .persistentSystemOverlays(fullscreen ? .hidden : .automatic)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $channel) { id in
            ChannelView(channelID: id, onPlay: { n, l in channel = nil; list = l; switchTo(n) })
        }
        .sheet(isPresented: $showComments) { CommentsSheet(videoID: t.id, countText: info.commentCount) }
        .task(id: t.id) {
            info = YTWatchInfo(); firstComment = nil
            let i = await YTAPI.watchInfo(t.id)
            info = i
            if let tok = i.commentsToken { firstComment = await YTAPI.comments(token: tok).0.first }
        }
        .onAppear {
            if player.isPlaying { player.togglePlay() }
            model.load(start)
            store.recordVideo(start)
        }
        .onDisappear {
            model.saveResume()
            model.av.pause()
            Orientation.set(landscape: false)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        }
    }

    private func close() {
        if fullscreen { fullscreen = false; Orientation.set(landscape: false) }
        WatchState.shared.minimize()
    }

    private func details(_ t: Track) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(t.title).font(.system(size: 18, weight: .bold)).lineLimit(showDesc ? nil : 2)
                    HStack(spacing: 4) {
                        if let v = model.views { Text(L("조회수 \(koreanCount(v))회", "\(koreanCount(v)) views")) }
                        if let u = model.uploaded { Text(u.components(separatedBy: " · ").first ?? u) } else if let m = YTMeta.line[t.id], let time = m.components(separatedBy: " · ").last, !time.contains("조회수"), !time.contains("views") { Text(time) }
                        Text(L("...더보기", "...more")).fontWeight(.semibold).foregroundStyle(.white)
                    }
                    .font(.system(size: 12)).foregroundStyle(Color.ytGray)
                }
                .padding(12)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { showDesc.toggle() } }

                Button { openChannel(t) } label: {
                    HStack(spacing: 10) {
                        ChannelAvatar(name: t.channel ?? t.artist, url: info.ownerAvatar ?? YTMeta.avatar[t.id], size: 36)
                        Text(t.channel ?? t.artist).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        if let s = info.subscribers { Text(s).font(.system(size: 12)).foregroundStyle(Color.ytGray).lineLimit(1) }
                        Spacer()
                        Text(L("구독", "Subscribe")).font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 14).padding(.vertical, 8).background(.white, in: Capsule())
                    }
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        pill(store.isFavorite(t) ? "hand.thumbsup.fill" : "hand.thumbsup", L("좋아요", "Like")) { store.toggleFavorite(t) }
                        pill("music.note", L("음악으로 듣기", "Listen as Music")) {
                            model.av.pause()
                            player.play([t], at: 0, context: "YouTube")
                            WatchState.shared.close()
                        }
                        pill("text.badge.plus", L("대기열에 추가", "Add to Queue")) { player.addToQueue(t) }
                        DownloadPill(track: t, kind: .video)
                        DownloadPill(track: t, kind: .audio)
                        ShareLink(item: URL(string: t.watchURL)!) {
                            Label(L("공유", "Share"), systemImage: "arrowshape.turn.up.right").font(.system(size: 14, weight: .medium))
                                .padding(.horizontal, 12).padding(.vertical, 8).background(Color.ytChip, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.vertical, 12)

                Button { showComments = true } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(L("댓글", "Comments")).font(.system(size: 14, weight: .semibold))
                            if let c = info.commentCount { Text(c).font(.system(size: 13)).foregroundStyle(Color.ytGray) }
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)).foregroundStyle(Color.ytGray)
                        }
                        if let c = firstComment {
                            HStack(spacing: 8) {
                                AsyncImage(url: c.avatar) { i in i.resizable().scaledToFill() } placeholder: { Color.ytChip }
                                    .frame(width: 24, height: 24).clipShape(Circle())
                                Text(c.text).font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.leading)
                            }
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.ytChip, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12).padding(.bottom, 12)

                if showDesc, !model.description.isEmpty {
                    Text(model.description).font(.system(size: 13)).foregroundStyle(.white.opacity(0.9))
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.ytChip, in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 12).padding(.bottom, 12)
                }

                LazyVStack(spacing: 0) {
                    ForEach(list.filter { $0.id != t.id }) { n in
                        VideoCard(track: n, onTap: { switchTo(n) }, onChannel: { openChannel(n) })
                    }
                }
            }
        }
    }

    private func openChannel(_ t: Track) {
        Task { if let c = await YTAPI.channelID(forVideo: t.id) { channel = c } }
    }

    private func switchTo(_ n: Track) {
        current = n; showDesc = false
        model.load(n)
        store.recordVideo(n)
    }

    private func pill(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 8).background(Color.ytChip, in: Capsule())
        }.buttonStyle(.plain)
    }
}

/// 화질 · 재생 속도 (유튜브 설정 시트처럼)
struct QualitySheet: View {
    @Bindable var model: VideoModel
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0   // 0 메인 · 1 화질 · 2 속도

    var body: some View {
        NavigationStack {
            List {
                switch page {
                case 1:
                    row(L("자동", "Auto") + (model.currentHeight.map { " (\($0)p)" } ?? ""), selected: model.maxHeight == nil) { model.maxHeight = nil; dismiss() }
                    ForEach(model.qualities, id: \.self) { h in
                        row(label(h), selected: model.maxHeight == h) { model.maxHeight = h; dismiss() }
                    }
                    if model.qualities.isEmpty { Text(L("화질 정보를 불러오는 중…", "Loading quality options…")).foregroundStyle(Color.ytGray) }
                case 2:
                    ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2] as [Float], id: \.self) { r in
                        row(r == 1 ? L("보통", "Normal") : String(format: "%gx", r), selected: model.speed == r) { model.speed = r; dismiss() }
                    }
                default:
                    Button { page = 1 } label: {
                        HStack {
                            Label(L("화질", "Quality"), systemImage: "slider.horizontal.3")
                            Spacer()
                            Text(model.maxHeight.map(label) ?? (L("자동", "Auto") + (model.currentHeight.map { " (\($0)p)" } ?? "")))
                                .foregroundStyle(Color.ytGray)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.ytGray)
                        }
                    }
                    Button { page = 2 } label: {
                        HStack {
                            Label(L("재생 속도", "Playback Speed"), systemImage: "gauge.with.dots.needle.33percent")
                            Spacer()
                            Text(model.speed == 1 ? L("보통", "Normal") : String(format: "%gx", model.speed)).foregroundStyle(Color.ytGray)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.ytGray)
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .navigationTitle(page == 1 ? L("동영상 화질", "Video Quality") : page == 2 ? L("재생 속도", "Playback Speed") : L("설정", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if page != 0 {
                    ToolbarItem(placement: .topBarLeading) { Button { page = 0 } label: { Image(systemName: "chevron.left") } }
                }
            }
        }
    }

    private func label(_ h: Int) -> String {
        h >= 2160 ? "\(h)p 4K" : h >= 1440 ? "\(h)p HD" : h >= 720 ? "\(h)p HD" : "\(h)p"
    }

    private func row(_ title: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: "checkmark").opacity(selected ? 1 : 0).frame(width: 24)
                Text(title)
                Spacer()
            }
        }
    }
}


/// 유튜브 영상을 볼 때 잠금 화면·제어 센터가 음악이 아니라 그 영상(썸네일·제목·채널·타임라인·10초 이동)을 보여 주게 한다
@MainActor enum VideoRemote {
    /// 영상이 열려 있고, 음악이 따로 재생 중이 아닐 때만 영상이 잠금 화면을 차지한다
    static var active: Bool { WatchState.shared.item != nil && (WatchState.shared.model.playing || !Player.shared.isPlaying) }
    private static var model: VideoModel { WatchState.shared.model }
    private static var artID: String?
    private static var artwork: MPMediaItemArtwork?
    private static var lastUpdate = Date.distantPast
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let c = MPRemoteCommandCenter.shared()
        c.skipForwardCommand.preferredIntervals = [10]
        c.skipBackwardCommand.preferredIntervals = [10]
        c.skipForwardCommand.addTarget { _ in MainActor.assumeIsolated { handle(.skip(10)) ? .success : .commandFailed } }
        c.skipBackwardCommand.addTarget { _ in MainActor.assumeIsolated { handle(.skip(-10)) ? .success : .commandFailed } }
        // 여기서 sync() 를 부르면 아직 만들어지는 중인 Player.shared 를 다시 읽어 앱이 멈춘다
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
    }

    enum Cmd { case play, pause, toggle, skip(Double), seek(Double) }

    /// 영상이 열려 있으면 영상을 조작하고 true (음악 쪽은 건드리지 않는다)
    @discardableResult
    static func handle(_ cmd: Cmd) -> Bool {
        guard active else { return false }
        let av = model.av
        switch cmd {
        case .play: av.play(); if model.speed != 1 { av.rate = model.speed }
        case .pause: av.pause()
        case .toggle: if av.timeControlStatus == .paused { av.play(); if model.speed != 1 { av.rate = model.speed } } else { av.pause() }
        case .skip(let d):
            let t = max(0, min(max(model.duration - 0.5, 0), av.currentTime().seconds + d))
            av.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        case .seek(let t): av.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        lastUpdate = .distantPast
        return true
    }

    /// 영상이 열리고 닫힐 때 버튼 구성을 바꾸고, 닫히면 음악 정보로 되돌린다
    static func sync() {
        let c = MPRemoteCommandCenter.shared()
        c.skipForwardCommand.isEnabled = active
        c.skipBackwardCommand.isEnabled = active
        c.nextTrackCommand.isEnabled = !active
        c.previousTrackCommand.isEnabled = !active
        if active { artID = nil; artwork = nil; lastUpdate = .distantPast } else { Player.shared.refreshNowPlaying() }
    }

    static func update(_ m: VideoModel) {
        guard active, m === model, Date().timeIntervalSince(lastUpdate) > 1 else { return }
        lastUpdate = Date()
        let ws = WatchState.shared
        guard let id = ws.item?.track.id else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: ws.title,
            MPMediaItemPropertyArtist: ws.channel,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: m.time,
            MPNowPlayingInfoPropertyPlaybackRate: m.playing ? Double(m.speed) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(m.speed),
        ]
        if m.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = m.duration }
        if artID == id, let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        guard artID != id else { return }
        artID = id; artwork = nil
        Task.detached {
            // 유튜브 앱처럼 영상 썸네일 (큰 것부터)
            for name in ["maxresdefault", "hqdefault"] {
                guard let u = URL(string: "https://i.ytimg.com/vi/\(id)/\(name).jpg"),
                      let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
                      let img = UIImage(data: d) else { continue }
                let aw = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                await MainActor.run {
                    guard artID == id else { return }
                    artwork = aw
                    var i = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    i[MPMediaItemPropertyArtwork] = aw
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = i
                }
                return
            }
        }
    }
}
