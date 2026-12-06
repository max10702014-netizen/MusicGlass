import Foundation
import AVFoundation
import MediaPlayer
import Observation
import UIKit

@MainActor @Observable
final class Player {
    static let shared = Player()

    var queue: [Track] = []
    var index = 0
    var isPlaying = false
    var isLoading = false
    var currentTime: Double = 0
    var duration: Double = 0
    var error: String?
    var lyrics: LyricsResult?
    var lyricsLoading = false
    var translation: [Int: String] = [:]
    /// 어디서 재생 중인지 ("좋아요 표시한 곡" 등)
    var contextName = ""
    var shuffle = false { didSet { UserDefaults.standard.set(shuffle, forKey: "shuffle") } }
    /// 0 끔 · 1 전체 반복 · 2 한 곡 반복
    var repeatMode = 0 { didSet { UserDefaults.standard.set(repeatMode, forKey: "repeatMode") } }
    @ObservationIgnored private var original: [Track]?

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }

    @ObservationIgnored let av = AVPlayer()
    @ObservationIgnored private var loadToken = 0
    @ObservationIgnored private var urlCache: [String: (URL, Date)] = [:]
    @ObservationIgnored private var resumeTime: Double?
    @ObservationIgnored private var loadedID: String?
    @ObservationIgnored private var lastSave = Date.distantPast

    /// 화면용 정밀 시각 (관찰 안 함 — 가사 빛 효과가 매 프레임 읽는다)
    var preciseTime: Double {
        let t = av.currentTime().seconds
        return t.isFinite ? t : currentTime
    }

    private struct Session: Codable { var queue: [Track]; var index: Int; var time: Double; var context: String? }
    private var sessionFile: URL { AppPaths.support.appendingPathComponent("session.json") }

    init() {
        av.automaticallyWaitsToMinimizeStalling = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        av.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.loadedID != nil else { return }
                self.currentTime = t.seconds.isFinite ? t.seconds : 0
                if let d = self.av.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                self.isPlaying = self.av.timeControlStatus != .paused
                if Date().timeIntervalSince(self.lastSave) > 5 { self.saveSession() }
            }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, (n.object as? AVPlayerItem) === self.av.currentItem else { return }
                self.next(auto: true)
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSession() }
        }
        shuffle = UserDefaults.standard.bool(forKey: "shuffle")
        repeatMode = UserDefaults.standard.integer(forKey: "repeatMode")
        setupRemote()
        InnerTube.prewarm()
        restoreSession()
    }

    // MARK: 세션 이어 듣기

    func saveSession() {
        lastSave = Date()
        guard !queue.isEmpty else { return }
        let s = Session(queue: queue, index: index, time: loadedID == nil ? (resumeTime ?? currentTime) : currentTime, context: contextName)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: sessionFile, options: .atomic) }
    }

    private func restoreSession() {
        guard let d = try? Data(contentsOf: sessionFile), let s = try? JSONDecoder().decode(Session.self, from: d),
              s.queue.indices.contains(s.index) else { return }
        queue = s.queue; index = s.index; contextName = s.context ?? ""
        resumeTime = s.time; currentTime = s.time
        duration = current?.duration ?? 0
        fetchLyrics()
        updateNowPlaying()
    }

    // MARK: 재생 조작

    func play(_ tracks: [Track], at i: Int, context: String = "") {
        guard tracks.indices.contains(i) else { return }
        contextName = context
        if shuffle {
            original = tracks
            var rest = tracks; let first = rest.remove(at: i)
            queue = [first] + rest.shuffled(); index = 0
        } else {
            original = nil
            queue = tracks; index = i
        }
        resumeTime = nil
        load()
    }
    /// 처음부터 섞어서
    func playShuffled(_ tracks: [Track], context: String = "") {
        guard !tracks.isEmpty else { return }
        shuffle = true
        play(tracks, at: Int.random(in: 0..<tracks.count), context: context)
    }
    func toggleShuffle() {
        shuffle.toggle()
        guard let cur = current else { return }
        if shuffle {
            original = queue
            var rest = queue; rest.remove(at: index)
            queue = [cur] + rest.shuffled(); index = 0
        } else if let o = original {
            queue = o; index = o.firstIndex { $0.id == cur.id || ($0.title == cur.title && $0.artist == cur.artist) } ?? 0
            original = nil
        }
    }
    func cycleRepeat() { repeatMode = (repeatMode + 1) % 3 }
    func playNext(_ t: Track) {
        if queue.isEmpty { play([t], at: 0); return }
        queue.insert(t, at: min(index + 1, queue.count))
    }
    func addToQueue(_ t: Track) {
        if queue.isEmpty { play([t], at: 0); return }
        queue.append(t)
    }
    func move(from: IndexSet, to: Int) {
        guard let cur = current else { return }
        queue.move(fromOffsets: from, toOffset: to)
        index = queue.firstIndex(of: cur) ?? index
    }
    func remove(at i: Int) {
        guard queue.indices.contains(i), i != index else { return }
        queue.remove(at: i)
        if i < index { index -= 1 }
    }
    func jump(to i: Int) { guard queue.indices.contains(i) else { return }; index = i; resumeTime = nil; load() }

    func togglePlay() {
        if loadedID == nil, current != nil { load(); return }
        if av.timeControlStatus == .paused {
            if WatchState.shared.item != nil { WatchState.shared.close() }
            av.play(); isPlaying = true
        } else { av.pause(); isPlaying = false; saveSession() }
        updateNowPlaying()
    }
    func next(auto: Bool = false) {
        guard !queue.isEmpty else { return }
        if auto, repeatMode == 2 { seek(0); av.play(); return }
        if index + 1 < queue.count { index += 1 }
        else if !auto || repeatMode == 1 { index = 0 }
        else { av.pause(); isPlaying = false; seek(0); return }
        resumeTime = nil
        load()
    }
    func previous() {
        if currentTime > 4 { seek(0); return }
        guard index > 0 else { seek(0); return }
        index -= 1; resumeTime = nil
        load()
    }
    func seek(_ t: Double) {
        currentTime = t
        if loadedID == nil { resumeTime = t; return }
        av.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    // MARK: 불러오기

    private func load() {
        guard let t = current else { return }
        if WatchState.shared.item != nil { WatchState.shared.close() }   // 노래를 틀면 영상 창은 닫는다
        loadToken += 1
        let token = loadToken
        av.pause()
        av.replaceCurrentItem(with: nil)
        loadedID = nil
        isLoading = true; error = nil
        currentTime = resumeTime ?? 0
        duration = t.duration ?? 0
        lyrics = nil; translation = [:]
        updateNowPlaying()
        Task {
            // 받아 둔 곡이면 인터넷 없이 바로
            if let local = Downloads.shared.localURL(t.id, .audio) {
                fetchLyrics()
                try? AVAudioSession.sharedInstance().setActive(true)
                av.replaceCurrentItem(with: AVPlayerItem(url: local))
                loadedID = t.id
                if let r = resumeTime, r > 1 { await av.seek(to: CMTime(seconds: r, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
                resumeTime = nil
                guard token == loadToken else { return }
                av.play()
                isPlaying = true; isLoading = false
                Store.shared.didPlay(queue[index]); updateNowPlaying(); saveSession(); prefetchNext()
                return
            }
            guard var real = await Store.shared.resolve(t) else { return fail(token, L("이 곡의 음원을 찾지 못했어요", "Couldn't find audio for this song")) }
            if !real.isArtTrack, Store.shared.swaps[real.id] == nil {
                // 뮤비·무대 영상이면 공식 음원으로 (최대 3초만 기다림)
                if let s = await withTimeout(3, { await Store.shared.officialSwap(for: real) }) ?? nil { real = s }
            }
            guard token == loadToken else { return }
            if real.id != t.id || real.title != t.title {
                queue[index] = Track(id: real.id, title: t.id.hasPrefix("sp:") ? t.title : real.title,
                                     artist: t.id.hasPrefix("sp:") ? t.artist : real.artist,
                                     duration: real.duration ?? t.duration, channel: real.channel)
            }
            fetchLyrics()
            var url = Downloads.shared.localURL(real.id, .audio)
            if url == nil { url = await streamURL(real.id) }
            guard let url else { return fail(token, L("재생할 수 없는 곡이에요", "This song can't be played")) }
            guard token == loadToken else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            let item = AVPlayerItem(url: url)
            av.replaceCurrentItem(with: item)
            loadedID = real.id
            if let r = resumeTime, r > 1 {
                await av.seek(to: CMTime(seconds: r, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            resumeTime = nil
            guard token == loadToken else { return }
            av.play()
            isPlaying = true; isLoading = false
            Store.shared.didPlay(queue[index])
            updateNowPlaying()
            saveSession()
            prefetchNext()
        }
    }

    private func fail(_ token: Int, _ msg: String) {
        guard token == loadToken else { return }
        isLoading = false; error = msg
        // 못 찾은 곡은 건너뛴다
        Task { try? await Task.sleep(for: .seconds(1.5)); if token == loadToken, queue.count > 1 { next() } }
    }

    private func streamURL(_ id: String) async -> URL? {
        if let (u, d) = urlCache[id], Date().timeIntervalSince(d) < 3 * 3600 { return u }
        guard let u = await InnerTube.audioURL(videoID: id) else { return nil }
        urlCache[id] = (u, Date())
        return u
    }

    private func prefetchNext() {
        guard index + 1 < queue.count else { return }
        let n = queue[index + 1]
        Task {
            guard let r = await Store.shared.resolve(n) else { return }
            _ = await streamURL(r.id)
        }
    }

    private func withTimeout<T: Sendable>(_ s: Double, _ op: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { g in
            g.addTask { await op() }
            g.addTask { try? await Task.sleep(for: .seconds(s)); return nil }
            let r = await g.next() ?? nil
            g.cancelAll()
            return r
        }
    }

    // MARK: 가사

    private func fetchLyrics() {
        guard let t = current, !t.id.hasPrefix("sp:") else { return }
        let token = loadToken
        lyricsLoading = true
        Task {
            let r = await Lyrics.fetch(for: t)
            guard token == loadToken, current?.id == t.id else { return }
            lyrics = r; lyricsLoading = false
            guard !r.synced.isEmpty else { return }
            let tr = await LyricsTranslator.translate(trackID: t.id, lines: r.synced)
            guard token == loadToken else { return }
            translation = tr.lines
        }
    }

    // MARK: 잠금 화면 · 제어 센터

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        defer { VideoRemote.install() }
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { if VideoRemote.handle(.play) { return }; if self?.av.timeControlStatus == .paused { self?.togglePlay() } }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { if VideoRemote.handle(.pause) { return }; if self?.av.timeControlStatus != .paused { self?.togglePlay() } }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { if VideoRemote.handle(.toggle) { return }; self?.togglePlay() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            if let e = e as? MPChangePlaybackPositionCommandEvent { MainActor.assumeIsolated { if !VideoRemote.handle(.seek(e.positionTime)) { self?.seek(e.positionTime) } } }
            return .success
        }
    }

    @ObservationIgnored private var artworkID: String?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?

    func refreshNowPlaying() { updateNowPlaying() }

    private func updateNowPlaying() {
        if VideoRemote.active { return }
        guard let t = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if artworkID == t.id, let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        guard artworkID != t.id else { return }
        artworkID = t.id; artwork = nil
        let url = Store.shared.artURL(t, large: true)
        Task.detached {
            guard let (d, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: d) else { return }
            let aw = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            await MainActor.run {
                guard self.artworkID == t.id else { return }
                self.artwork = aw
                var i = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                i[MPMediaItemPropertyArtwork] = aw
                MPNowPlayingInfoCenter.default().nowPlayingInfo = i
            }
        }
    }
}
