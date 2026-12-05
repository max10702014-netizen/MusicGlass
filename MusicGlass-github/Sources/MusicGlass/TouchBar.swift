import AppKit
import SwiftUI

/// MusicGlass 전용 터치바.
/// 기본: [앨범아트·제목·이퀄라이저] [⏮ ⏯ ⏭] [진행 바] [♡] [가사] [🔊]
/// 재생 화면에서 가사를 보고 있으면 지금 부르는 가사 한 줄, 영상이면 10초 이동·자막·전체 화면·화질,
/// 아티스트·앨범 페이지면 재생·셔플 버튼이 붙는다.
@MainActor
final class TouchBarController: NSObject, NSTouchBarDelegate {
    static let shared = TouchBarController()

    private var player: Player!
    private var library: Library!
    private let bar = NSTouchBar()

    // 메인 창(ContentView)이 알려 주는 상태
    var nowPlayingShown = false { didSet { refreshLayout() } }
    var openNowPlaying: () -> Void = {}
    var toggleLyrics: () -> Void = {}
    /// 아티스트·앨범 페이지에 들어가 있으면 그 곡들 (재생·셔플 버튼용)
    var pageTracks: [Track]? { didSet { refreshLayout() } }

    private enum ID {
        static let page = NSTouchBarItem.Identifier("mg.page")
        static let nowPlaying = NSTouchBarItem.Identifier("mg.nowPlaying")
        static let artOnly = NSTouchBarItem.Identifier("mg.artOnly")
        static let transport = NSTouchBarItem.Identifier("mg.transport")
        static let back10 = NSTouchBarItem.Identifier("mg.back10")
        static let fwd10 = NSTouchBarItem.Identifier("mg.fwd10")
        static let scrubber = NSTouchBarItem.Identifier("mg.scrubber")
        static let lyricLine = NSTouchBarItem.Identifier("mg.lyricLine")
        static let heart = NSTouchBarItem.Identifier("mg.heart")
        static let lyrics = NSTouchBarItem.Identifier("mg.lyrics")
        static let captions = NSTouchBarItem.Identifier("mg.captions")
        static let fullscreen = NSTouchBarItem.Identifier("mg.fullscreen")
        static let quality = NSTouchBarItem.Identifier("mg.quality")
        static let volume = NSTouchBarItem.Identifier("mg.volume")
        static let volumeSlider = NSTouchBarItem.Identifier("mg.volumeSlider")
        static let closePanel = NSTouchBarItem.Identifier("mg.closePanel")
        static let qualityChoices = NSTouchBarItem.Identifier("mg.qualityChoicesInline")
        static let miniNow = NSTouchBarItem.Identifier("mg.miniNow")
        static let miniLyric = NSTouchBarItem.Identifier("mg.miniLyric")
    }

    // 계속 갱신하는 뷰들
    private let artButton = NSButton()
    /// 가사 모드용: 제목 없이 앨범아트 + 이퀄라이저만
    private let artOnlyButton = NSButton()
    private let eqSmall = TouchBarEqualizer()
    private let eq = TouchBarEqualizer()
    private let playButton = NSButton()
    private let heartButton = NSButton()
    private let lyricTicker = LyricTicker()
    private let captionButton = NSButton()
    private var scrubberItem: NSSliderTouchBarItem?
    private var volumeSliderItem: NSSliderTouchBarItem?
    private var dragUntil = Date.distantPast
    private var lyricTime: Double?
    private var trackID: String?
    private var accent = NSColor.white
    private var timer: Timer?
    private var eqTimer: Timer?

    // 다른 앱을 쓰는 동안 보이는 작은 터치바: [앨범아트·제목] [가사 한 줄] + 오른쪽 시스템 버튼(밝기·음량 등)은 그대로
    private let miniBar = NSTouchBar()
    private let miniArt = NSButton()
    private let miniTitle = NSTextField(labelWithString: "")
    private let miniTicker = LyricTicker()
    private var miniShown = false
    private var pausedSince: Date?

    func setup(player: Player, library: Library) {
        guard self.player == nil else { return }
        self.player = player
        self.library = library
        bar.delegate = self
        refreshLayout()
        miniBar.delegate = self
        miniBar.defaultItemIdentifiers = [ID.miniNow, ID.miniLyric]

        // 메인 창이 생기거나 앞으로 오면 터치바를 붙인다 (아일랜드 패널은 제외)
        // 같은 터치바를 창과 전체 폭(시스템 모달) 두 곳에 붙이면 버튼 뷰가 한쪽에만 그려져 빈칸이 생긴다.
        // 전체 폭을 쓸 수 있으면 그쪽에만, 못 쓰면 창에 붙인다.
        if !Self.fullWidthSupported {
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { n in
                MainActor.assumeIsolated {
                    guard let w = n.object as? NSWindow, !(w is NSPanel) else { return }
                    if w.touchBar !== self.bar { w.touchBar = self.bar }
                }
            }
            for w in NSApp.windows where w.canBecomeMain && !(w is NSPanel) { w.touchBar = bar }
        }

        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.dismissMini(); self.presentFullWidth() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                self.dismissFullWidth()
                // 바로 띄우면 방금 내린 터치바와 겹쳐 무시될 때가 있어 잠깐 뒤에
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.updateMini() }
            }
        }
        if NSApp.isActive { presentFullWidth() }

        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { self.tick() }
        }
        eqTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { _ in
            MainActor.assumeIsolated { self.eqTick() }
        }
    }

    // MARK: 배치

    private var lyricsMode: Bool {
        // 곡마다 가사 유무로 바뀌면 들쭉날쭉해서, "재생 화면 + 가사 탭"이면 항상 가사 칸을 둔다 (없으면 안내 문구)
        // 노래를 듣는 중이면 홈·검색 등 일반 화면에서도 가사 한 줄을 띄운다.
        // 재생 화면에서 '다음 트랙' 탭을 볼 때와 아티스트·앨범 페이지(재생·셔플 버튼 자리 필요)에서는 진행 바.
        guard player.mode == .audio, player.current != nil else { return false }
        if nowPlayingShown { return player.sidePanel == .lyrics }
        return pageTracks == nil
    }

    private func layout() -> [NSTouchBarItem.Identifier] {
        guard let player else { return [] }
        // 팝오버는 터치바 전체 모드에서 안 열려서, 음량·화질은 터치바 자체를 잠깐 바꿔 보여 준다
        switch inline {
        case .volume: return [ID.closePanel, ID.volumeSlider]
        case .quality: return [ID.closePanel, ID.qualityChoices, .flexibleSpace]
        case .none: break
        }
        var ids: [NSTouchBarItem.Identifier] = []
        if let t = pageTracks, !t.isEmpty, !nowPlayingShown { ids.append(ID.page) }
        if player.current == nil {
            return ids + [ID.nowPlaying, .flexibleSpace, ID.volume]
        }
        if player.mode == .video {
            ids += [ID.nowPlaying, ID.back10, ID.transport, ID.fwd10, ID.scrubber, ID.captions, ID.fullscreen, ID.quality, ID.volume]
        } else if lyricsMode {
            ids += [ID.artOnly, ID.transport, ID.lyricLine, ID.heart, ID.lyrics, ID.volume]
        } else {
            ids += [ID.nowPlaying, ID.transport, ID.scrubber, ID.heart, ID.lyrics, ID.volume]
        }
        return ids
    }

    private func refreshLayout() {
        let ids = layout()
        if bar.defaultItemIdentifiers != ids { bar.defaultItemIdentifiers = ids }
    }

    // MARK: 항목 만들기

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch id {
        case ID.miniNow:
            miniArt.isBordered = false
            miniArt.imagePosition = .imageOnly
            miniArt.imageScaling = .scaleProportionallyDown
            miniArt.target = self
            miniArt.action = #selector(miniTapped)
            miniArt.widthAnchor.constraint(equalToConstant: 30).isActive = true
            miniTitle.font = .systemFont(ofSize: 12, weight: .semibold)
            miniTitle.textColor = .white
            miniTitle.lineBreakMode = .byTruncatingTail
            miniTitle.cell?.wraps = true
            miniTitle.cell?.truncatesLastVisibleLine = true
            miniTitle.usesSingleLineMode = false
            // 제목이 길어도 가사 자리를 밀어내지 않게 폭을 고정
            miniTitle.widthAnchor.constraint(equalToConstant: 150).isActive = true
            miniTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            miniTitle.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let click = NSClickGestureRecognizer(target: self, action: #selector(miniTapped))
            click.allowedTouchTypes = .direct
            miniTitle.addGestureRecognizer(click)
            let item = custom(id, stack([miniArt, miniTitle], spacing: 6))
            item.visibilityPriority = .normal
            return item

        case ID.miniLyric:
            miniTicker.onTap = { [weak self] in self?.player.togglePlay() }
            miniTicker.onSwipe = { [weak self] d in self?.skip5(d) }
            miniTicker.widthAnchor.constraint(equalToConstant: Self.miniLyricWidth).isActive = true
            miniTicker.heightAnchor.constraint(equalToConstant: 30).isActive = true
            let item = custom(id, miniTicker)
            item.visibilityPriority = .high   // 자리가 모자라면 제목보다 가사를 남긴다
            return item

        case ID.page:
            let play = symbolButton("play.fill", title: "재생", #selector(pagePlay))
            let shuffle = symbolButton("shuffle", title: "셔플", #selector(pageShuffle))
            return custom(id, stack([play, shuffle], spacing: 6))

        case ID.nowPlaying:
            artButton.isBordered = false
            artButton.imagePosition = .imageLeading
            artButton.imageScaling = .scaleProportionallyDown
            artButton.lineBreakMode = .byTruncatingTail
            artButton.target = self
            artButton.action = #selector(openNowPlayingTapped)
            artButton.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
            eq.widthAnchor.constraint(equalToConstant: 22).isActive = true
            eq.heightAnchor.constraint(equalToConstant: 22).isActive = true
            let item = custom(id, stack([artButton, eq], spacing: 6))
            item.visibilityPriority = .high
            return item

        case ID.artOnly:
            artOnlyButton.isBordered = false
            artOnlyButton.imagePosition = .imageOnly
            artOnlyButton.target = self
            artOnlyButton.action = #selector(openNowPlayingTapped)
            artOnlyButton.widthAnchor.constraint(equalToConstant: 30).isActive = true
            eqSmall.widthAnchor.constraint(equalToConstant: 20).isActive = true
            eqSmall.heightAnchor.constraint(equalToConstant: 22).isActive = true
            let item = custom(id, stack([artOnlyButton, eqSmall], spacing: 4))
            item.visibilityPriority = .high
            return item

        case ID.transport:
            playButton.image = sym("play.fill")
            playButton.target = self
            playButton.action = #selector(togglePlay)
            playButton.bezelStyle = .rounded
            playButton.widthAnchor.constraint(equalToConstant: 52).isActive = true
            let prev = symbolButton("backward.fill", title: nil, #selector(prev))
            let next = symbolButton("forward.fill", title: nil, #selector(next))
            let item = custom(id, stack([prev, playButton, next], spacing: 4))
            item.visibilityPriority = .high
            return item

        case ID.back10:
            return custom(id, symbolButton("gobackward.10", title: nil, #selector(back10)))
        case ID.fwd10:
            return custom(id, symbolButton("goforward.10", title: nil, #selector(fwd10)))

        case ID.scrubber:
            let item = NSSliderTouchBarItem(identifier: id)
            item.slider.minValue = 0
            item.slider.maxValue = 1
            item.slider.isContinuous = true
            item.slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
            item.target = self
            item.action = #selector(scrubbed(_:))
            item.visibilityPriority = .low
            scrubberItem = item
            return item

        case ID.lyricLine:
            lyricTicker.onTap = { [weak self] in self?.player.togglePlay() }
            lyricTicker.onSwipe = { [weak self] d in self?.skip5(d) }
            // 폭을 고정해서 가사가 길어도 하트·가사·음량 버튼이 밀려나지 않게 (대신 글자를 줄인다)
            lyricTicker.widthAnchor.constraint(equalToConstant: Self.lyricWidth).isActive = true
            lyricTicker.heightAnchor.constraint(equalToConstant: 30).isActive = true
            return custom(id, lyricTicker)

        case ID.heart:
            heartButton.target = self
            heartButton.action = #selector(toggleHeart)
            heartButton.image = sym("heart")
            heartButton.widthAnchor.constraint(equalToConstant: 46).isActive = true
            return custom(id, heartButton)

        case ID.lyrics:
            return custom(id, symbolButton("quote.bubble", title: nil, #selector(lyricsTapped)))

        case ID.captions:
            captionButton.image = sym("captions.bubble")
            captionButton.target = self
            captionButton.action = #selector(captionsTapped)
            captionButton.widthAnchor.constraint(equalToConstant: 46).isActive = true
            return custom(id, captionButton)

        case ID.fullscreen:
            return custom(id, symbolButton("arrow.up.left.and.arrow.down.right", title: nil, #selector(fullscreenTapped)))

        case ID.quality:
            return custom(id, symbolButton("slider.horizontal.3", title: nil, #selector(openQuality)))

        case ID.volume:
            // 톡 누르면 음량 막대가 열리고, 꾹 누른 채 좌우로 밀면 그 자리에서 바로 음량 조절 (시스템 터치바처럼)
            let v = TouchBarVolumeKnob()
            v.getVolume = { [weak self] in Double(self?.player.volume ?? 0) }
            v.setVolume = { [weak self] x in self?.player.muted = false; self?.player.volume = Float(x) }
            v.onTap = { [weak self] in self?.openVolume() }
            return custom(id, v)

        case ID.closePanel:
            return custom(id, symbolButton("xmark", title: nil, #selector(closeInline)))

        case ID.qualityChoices:
            let choices: [Int?] = [nil] + qualityChoices.map { Optional($0) }
            let labels = choices.map { $0.map { "\($0)p" } ?? "자동" }
            let seg = NSSegmentedControl(labels: labels, trackingMode: .selectOne, target: self, action: #selector(qualityPicked(_:)))
            seg.selectedSegment = choices.firstIndex(where: { $0 == currentQuality }) ?? 0
            return custom(id, seg)

        case ID.volumeSlider:
            let item = NSSliderTouchBarItem(identifier: id)
            item.slider.minValue = 0
            item.slider.maxValue = 1
            item.slider.doubleValue = Double(player.volume)
            item.slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 600).isActive = true
            item.minimumValueAccessory = NSSliderAccessory(image: sym("speaker.fill"))
            item.maximumValueAccessory = NSSliderAccessory(image: sym("speaker.wave.3.fill"))
            item.target = self
            item.action = #selector(volumeChanged(_:))
            volumeSliderItem = item
            return item

        default:
            return nil
        }
    }

    // MARK: 갱신

    private func tick() {
        guard let player else { return }
        // 앱 전환 알림이 빠지는 경우가 있어, 지금 앞에 있는 앱을 직접 보고 맞춘다
        if NSApp.isActive {
            if miniShown { dismissMini() }
            if !modalShown { presentFullWidth() }
        } else if modalShown {
            dismissFullWidth()
            return   // 작은 터치바는 다음 틱에 (바로 띄우면 방금 내린 것과 겹쳐 무시될 수 있다)
        }
        if inline != .none, Date() > inlineUntil { inline = .none }
        refreshLayout()
        guard let t = player.current else {
            artButton.image = sym("music.note")
            artButton.title = "재생 중인 곡 없음"
            return
        }
        if trackID != t.id {
            trackID = t.id
            artButton.title = t.artist.isEmpty ? t.title : "\(t.title) · \(t.artist)"
            artButton.image = sym("music.note")
            artOnlyButton.image = sym("music.note")
            miniArt.image = sym("music.note")
            // X 로 닫아 둔 경우에도 다음 곡이 나오면 다시 띄운다
            if miniShown { present(miniBar, placement: 0) }
            miniTitle.stringValue = t.artist.isEmpty ? t.title : "\(t.title)\n\(t.artist)"
            miniTitle.maximumNumberOfLines = 2
            miniTitle.font = .systemFont(ofSize: t.artist.isEmpty ? 12 : 10.5, weight: .semibold)
            Task { await loadArt(for: t) }
        }
        playButton.image = sym(player.isPlaying ? "pause.fill" : "play.fill")

        let fav = library.isFavorite(t)
        heartButton.image = sym(fav ? "heart.fill" : "heart")
        heartButton.bezelColor = fav ? .systemPink : nil

        captionButton.bezelColor = player.subtitle != nil ? accent.withAlphaComponent(0.8) : nil

        if let s = scrubberItem, Date() > dragUntil, player.duration > 0 {
            s.slider.doubleValue = min(1, player.currentTime / player.duration)
        }
        if let v = volumeSliderItem { v.slider.doubleValue = Double(player.volume) }

        if lyricsMode || miniShown {
            let (text, time) = currentLyric(player)
            lyricTime = time
            if lyricsMode, lyricTicker.text != text {
                lyricTicker.show(text, font: .systemFont(ofSize: Self.fittedSize(text, width: Self.lyricWidth - 16), weight: .semibold))
            }
            if miniShown, miniTicker.text != text {
                miniTicker.show(text, font: .systemFont(ofSize: Self.fittedSize(text, width: Self.miniLyricWidth - 16), weight: .semibold))
            }
        }
        updateMini()
    }

    /// 지금 부르는 줄 (조금 일찍 넘겨서 따라 부르기 쉽게)
    private func currentLyric(_ player: Player) -> (String, Double?) {
        if player.mode == .video { return (player.current?.title ?? "", nil) }
        let now = player.currentTime + 0.3
        let synced = player.lyrics.synced
        let line = synced.last { $0.time <= now } ?? synced.first
        if !synced.isEmpty { return ((line?.text.isEmpty ?? true) ? "♪" : line!.text, line?.time) }
        if player.lyricsLoading { return ("가사 불러오는 중…", nil) }
        if player.lyrics.plain != nil { return ("이 곡은 시간이 맞춰진 가사가 없어요", nil) }
        return ("가사를 찾지 못했어요", nil)
    }

    // MARK: 다른 앱을 쓸 때의 작은 터치바

    /// 앱이 뒤에 있고 노래가 나오는 중(또는 멈춘 지 1분 안)이면 띄우고, 아니면 내려서 그 앱의 터치바가 보이게
    private func updateMini() {
        guard let player else { return }
        if player.isPlaying { pausedSince = nil } else if pausedSince == nil { pausedSince = Date() }
        let recent = pausedSince.map { Date().timeIntervalSince($0) < 60 } ?? true
        let want = !NSApp.isActive && player.current != nil && recent
        if want, !miniShown {
            miniShown = true
            if let t = player.current {
                miniTitle.stringValue = t.artist.isEmpty ? t.title : "\(t.title)\n\(t.artist)"
                miniTitle.maximumNumberOfLines = 2
                miniTitle.font = .systemFont(ofSize: t.artist.isEmpty ? 12 : 10.5, weight: .semibold)
                miniArt.image = artOnlyButton.image ?? sym("music.note")
            }
            present(miniBar, placement: 0)
        } else if !want, miniShown {
            dismissMini()
        }
    }

    private func dismissMini() {
        guard miniShown else { return }
        miniShown = false
        dismiss(miniBar)
    }

    @objc private func miniTapped() {
        NSApp.activate(ignoringOtherApps: true)
        if player.current != nil { openNowPlaying() }
    }
    /// 가사를 좌우로 밀면 5초 앞/뒤로
    private func skip5(_ dir: Int) {
        guard player.current != nil else { return }
        player.seek(to: min(max(player.duration - 0.5, 0), max(0, player.currentTime + Double(dir) * 5)))
    }
    private func miniLyricTapped() { if let t = lyricTime { player.seek(to: t) } }

    private static let miniLyricWidth: CGFloat = 400

    private func eqTick() {
        eqLevelsTick()
        eqSmall.levels = eq.levels
    }

    private func eqLevelsTick() {
        guard let player, player.current != nil else { eq.levels = [0, 0, 0, 0, 0]; return }
        if let lv = AudioMeter.shared.levels, player.mode == .audio {
            eq.levels = lv.map(Double.init)
        } else if player.isPlaying {
            let t = Date().timeIntervalSinceReferenceDate
            eq.levels = (0..<5).map { i in 0.35 + 0.3 * sin(t * (5 + Double(i) * 1.7) + Double(i)) }
        } else {
            eq.levels = [0.1, 0.1, 0.1, 0.1, 0.1]
        }
    }

    private func loadArt(for t: Track) async {
        let img: NSImage?
        if let c = ArtworkLoader.shared.cached(for: t, large: false) { img = c }
        else { img = await ArtworkLoader.shared.image(for: t, large: false) }
        guard trackID == t.id, let img else { return }
        artButton.image = rounded(img, size: 26)
        artOnlyButton.image = artButton.image
        miniArt.image = artButton.image
        let palette = artworkPalette(img).map { NSColor($0) }
        accent = palette.first ?? .white
        eq.colors = palette.isEmpty ? [.white] : palette
        eqSmall.colors = eq.colors
        scrubberItem?.slider.trackFillColor = accent
    }

    private static let lyricWidth: CGFloat = 520

    /// 한 줄에 들어가도록 15pt에서 10pt까지 글자를 줄인다 (그래도 길면 끝을 …로)
    private static func fittedSize(_ text: String, width: CGFloat) -> CGFloat {
        var size: CGFloat = 15
        while size > 10 {
            let w = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width
            if w <= width { break }
            size -= 0.5
        }
        return size
    }

    // MARK: 터치바 전체 사용 (Control Strip 숨기기)
    // 앱이 앞에 있을 때는 Spotify처럼 시스템 버튼 영역(밝기·음량 등)까지 이 앱 터치바로 덮는다.
    // 공개 API가 없어서 시스템 모달 터치바(비공개)를 쓴다. 없으면 보통 터치바로 남는다.
    private var modalShown = false

    static var fullWidthSupported: Bool {
        let cls: AnyClass = NSTouchBar.self
        return class_getClassMethod(cls, NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")) != nil
            || class_getClassMethod(cls, NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")) != nil
    }

    private func presentFullWidth() {
        guard !modalShown else { return }
        modalShown = present(bar, placement: 1)
    }

    /// placement 1: 터치바 전체를 덮는다 / 0: 오른쪽 시스템 버튼(Control Strip)은 남긴다
    @discardableResult
    private func present(_ bar: NSTouchBar, placement: Int64) -> Bool {
        let cls: AnyClass = NSTouchBar.self
        let sel3 = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        let sel2 = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        if let m = class_getClassMethod(cls, sel3) {
            typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString?) -> Void
            unsafeBitCast(method_getImplementation(m), to: F.self)(cls, sel3, bar, placement, nil)
            return true
        } else if let m = class_getClassMethod(cls, sel2) {
            typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString?) -> Void
            unsafeBitCast(method_getImplementation(m), to: F.self)(cls, sel2, bar, nil)
            return true
        }
        return false
    }

    private func dismissFullWidth() {
        guard modalShown else { return }
        modalShown = false
        dismiss(bar)
    }

    private func dismiss(_ bar: NSTouchBar) {
        let cls: AnyClass = NSTouchBar.self
        for name in ["dismissSystemModalTouchBar:", "minimizeSystemModalTouchBar:"] {
            let sel = NSSelectorFromString(name)
            if let m = class_getClassMethod(cls, sel) {
                typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
                unsafeBitCast(method_getImplementation(m), to: F.self)(cls, sel, bar)
                return
            }
        }
    }

    // MARK: 동작

    @objc private func openNowPlayingTapped() { if player.current != nil { openNowPlaying() } }
    @objc private func togglePlay() { player.togglePlay() }
    @objc private func prev() { player.previous() }
    @objc private func next() { player.next() }
    @objc private func back10() { player.seek(to: max(0, player.currentTime - 10)) }
    @objc private func fwd10() { player.seek(to: min(max(player.duration - 0.5, 0), player.currentTime + 10)) }
    @objc private func scrubbed(_ item: NSSliderTouchBarItem) {
        dragUntil = Date().addingTimeInterval(0.6)
        guard player.duration > 0 else { return }
        player.seek(to: item.slider.doubleValue * player.duration)
    }
    @objc private func volumeChanged(_ item: NSSliderTouchBarItem) {
        player.volume = Float(item.slider.doubleValue)
        inlineUntil = Date().addingTimeInterval(4)
    }

    private enum Inline { case none, volume, quality }
    private var inline: Inline = .none
    /// 음량·화질 화면은 손을 떼고 4초 지나면 저절로 닫힌다
    private var inlineUntil = Date.distantPast
    @objc private func openVolume() { inline = .volume; inlineUntil = Date().addingTimeInterval(4); refreshLayout() }
    @objc private func openQuality() { inline = .quality; inlineUntil = Date().addingTimeInterval(6); refreshLayout() }
    @objc private func closeInline() { inline = .none; refreshLayout() }
    @objc private func qualityPicked(_ seg: NSSegmentedControl) {
        let choices: [Int?] = [nil] + qualityChoices.map { Optional($0) }
        if choices.indices.contains(seg.selectedSegment) { player.quality = choices[seg.selectedSegment] }
        inline = .none
        refreshLayout()
    }
    @objc private func toggleHeart() { if let t = player.current { library.toggleFavorite(t); tick() } }
    @objc private func lyricsTapped() { toggleLyrics() }
    private func lyricTapped() { if let t = lyricTime { player.seek(to: t) } }
    @objc private func captionsTapped() { player.toggleCaptions() }
    @objc private func fullscreenTapped() { player.toggleVideoFullscreen() }
    @objc private func pagePlay() { if let t = pageTracks, !t.isEmpty { player.play(t, startAt: 0) } }
    @objc private func pageShuffle() { if let t = pageTracks, !t.isEmpty { player.play(t.shuffled(), startAt: 0) } }

    fileprivate var qualityChoices: [Int] { player?.video?.heights.sorted(by: >) ?? [] }
    fileprivate var currentQuality: Int? { player?.quality }

    // MARK: 도우미

    private func sym(_ name: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
    }

    private func symbolButton(_ symbol: String, title: String?, _ action: Selector) -> NSButton {
        let b: NSButton
        if let title { b = NSButton(title: title, image: sym(symbol), target: self, action: action); b.imagePosition = .imageLeading }
        else {
            b = NSButton(image: sym(symbol), target: self, action: action)
            b.widthAnchor.constraint(equalToConstant: 46).isActive = true   // 기본 폭(72pt)이면 진행 바가 밀려난다
        }
        return b
    }

    private func stack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = spacing
        return s
    }

    private func custom(_ id: NSTouchBarItem.Identifier, _ view: NSView) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = view
        return item
    }

    private func rounded(_ img: NSImage, size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).addClip()
            img.draw(in: r)
            return true
        }
    }
}

/// 앨범아트 색으로 움직이는 작은 이퀄라이저 막대
final class TouchBarEqualizer: NSView {
    var levels: [Double] = [0, 0, 0, 0, 0] {
        didSet {
            shown = zip(shown, levels).map { cur, tgt in tgt > cur ? cur + (tgt - cur) * 0.6 : cur + (tgt - cur) * 0.2 }
            needsDisplay = true
        }
    }
    var colors: [NSColor] = [.white]
    private var shown: [Double] = [0, 0, 0, 0, 0]

    override func draw(_ dirtyRect: NSRect) {
        let n = shown.count
        let gap: CGFloat = 1.5
        let w = (bounds.width - gap * CGFloat(n - 1)) / CGFloat(n)
        for (i, v) in shown.enumerated() {
            let h = max(3, bounds.height * CGFloat(min(1, max(0, v))))
            let r = NSRect(x: CGFloat(i) * (w + gap), y: (bounds.height - h) / 2, width: w, height: h)
            colors[i % colors.count].setFill()
            NSBezierPath(roundedRect: r, xRadius: w / 2, yRadius: w / 2).fill()
        }
    }
}

/// 가사 한 줄: 줄이 바뀌면 이전 줄은 위로 밀려 올라가고 다음 줄이 아래에서 올라온다
final class LyricTicker: NSView {
    private(set) var text = ""
    var onTap: () -> Void = {}
    /// 좌우로 밀기: +1 오른쪽(앞으로), -1 왼쪽(뒤로)
    var onSwipe: (Int) -> Void = { _ in }
    private var label: NSTextField?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let pan = NSPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.allowedTouchTypes = .direct
        addGestureRecognizer(pan)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() { onTap() }
    @objc private func panned(_ g: NSPanGestureRecognizer) {
        guard g.state == .ended else { return }
        let dx = g.translation(in: self).x
        if dx > 25 { onSwipe(1) } else if dx < -25 { onSwipe(-1) }
    }

    private func makeLabel(_ s: String, font: NSFont) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = font
        l.textColor = .white
        l.lineBreakMode = .byTruncatingTail
        l.alignment = .left
        return l
    }

    /// 가운데 줄 자리
    private func restFrame(for l: NSTextField) -> NSRect {
        let h = l.intrinsicContentSize.height
        return NSRect(x: 8, y: (bounds.height - h) / 2, width: bounds.width - 16, height: h)
    }

    override func layout() {
        super.layout()
        if let label { label.frame = restFrame(for: label) }
        // 애니메이션 도중 다시 그려지면 빠져나가던 줄이 중간에 멈춰 남을 수 있다 → 지금 줄 말고는 치운다
        for v in subviews where v !== label { v.removeFromSuperview() }
    }

    func show(_ s: String, font: NSFont) {
        guard s != text else { return }
        text = s
        // 줄이 빠르게 연달아 바뀌면 아직 빠져나가던 예전 줄들이 남는다 → 바로 직전 줄만 남기고 치운다
        for v in subviews where v !== label { v.removeFromSuperview() }
        let new = makeLabel(s, font: font)
        addSubview(new)
        let rest = restFrame(for: new)
        guard let old = label, bounds.height > 0 else {
            new.frame = rest
            label = new
            return
        }
        label = new
        new.frame = rest.offsetBy(dx: 0, dy: -bounds.height)   // 아래에서 시작
        new.alphaValue = 0
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            new.animator().frame = rest
            new.animator().alphaValue = 1
            old.animator().frame = old.frame.offsetBy(dx: 0, dy: bounds.height)   // 위로 밀려 올라감
            old.animator().alphaValue = 0
        }, completionHandler: {
            old.removeFromSuperview()
        })
    }
}


/// 터치바 음량 버튼: 탭 → 음량 막대 열기 / 누른 채 좌우로 밀기 → 바로 음량 조절
final class TouchBarVolumeKnob: NSView {
    var getVolume: () -> Double = { 0 }
    var setVolume: (Double) -> Void = { _ in }
    var onTap: () -> Void = {}

    private var startX: CGFloat = 0
    private var startVolume: Double = 0
    private var startTime = Date()
    private var dragging = false
    private var touching = false
    private var holdTimer: Timer?
    /// 손가락을 이만큼(pt) 밀면 0 → 100%
    private let travel: CGFloat = 260

    override init(frame: NSRect) {
        super.init(frame: frame)
        allowedTouchTypes = [.direct]
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 64).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 64, height: 30) }

    override func touchesBegan(with event: NSEvent) {
        guard let t = event.touches(matching: .began, in: self).first else { return }
        startX = t.location(in: self).x
        startVolume = getVolume()
        startTime = Date()
        dragging = false
        touching = true
        // 꾹 누르고 있으면(0.25초) 움직이지 않아도 조절 모드로 들어가 막대를 보여 준다
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            guard let self, self.touching else { return }
            self.dragging = true
            self.needsDisplay = true
        }
        needsDisplay = true
    }

    override func touchesMoved(with event: NSEvent) {
        guard let t = event.touches(matching: .moved, in: self).first else { return }
        let dx = t.location(in: self).x - startX
        if !dragging, abs(dx) > 5 { dragging = true }
        guard dragging else { return }
        setVolume(min(1, max(0, startVolume + Double(dx / travel))))
        needsDisplay = true
    }

    override func touchesEnded(with event: NSEvent) {
        holdTimer?.invalidate()
        let wasTap = !dragging && Date().timeIntervalSince(startTime) < 0.25
        touching = false
        dragging = false
        needsDisplay = true
        if wasTap { onTap() }
    }

    override func touchesCancelled(with event: NSEvent) {
        holdTimer?.invalidate()
        touching = false
        dragging = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let bg = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        NSColor(white: touching ? 0.36 : 0.24, alpha: 1).setFill()
        bg.fill()
        let v = getVolume()
        if dragging {
            // 음량만큼 채운 막대
            NSGraphicsContext.saveGraphicsState()
            bg.addClip()
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSRect(x: r.minX, y: r.minY, width: r.width * CGFloat(v), height: r.height).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        let name = v == 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            let tint = NSImage(size: img.size, flipped: false) { rect in
                img.draw(in: rect)
                (self.dragging && v > 0.45 ? NSColor.black : NSColor.white).set()
                rect.fill(using: .sourceAtop)
                return true
            }
            let s = tint.size
            tint.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
        }
    }
}
