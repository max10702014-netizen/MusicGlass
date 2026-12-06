import SwiftUI
import AppKit

// MARK: 재생 화면 (Convx 스타일: 아트워크 색 배경 · 왼쪽 커버와 컨트롤 · 오른쪽 큰 가사)

struct NowPlayingView: View {
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.navigate) private var navigate
    @Binding var isPresented: Bool
    @State private var theater = false
    @State private var uploadText: String?
    @State private var panelHidden = false
    @AppStorage("lyricsShowTranslation") private var showTranslation = true
    @AppStorage("lyricsShowRoman2") private var showRoman = false

    private var showPanel: Bool { !panelHidden && !theater }

    @State private var fullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) ?? false

    var body: some View {
        // 창 전체(제목 막대 자리까지)를 직접 쓰고 위쪽 여백은 고정값으로 준다.
        // (배경만 안전 영역을 무시하게 하면 ZStack 전체가 커져서 내용이 위로 밀려 잘렸다)
        GeometryReader { root in
            VStack(spacing: 0) {
                topBar
                GeometryReader { geo in
                    content(geo.size)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .frame(width: root.size.width, height: root.size.height)
            .background { NowPlayingBackground() }
        }
        .ignoresSafeArea()
        .onChange(of: player.queueToggleRequest) { _, _ in
            withAnimation(.snappy) {
                if showPanel && player.sidePanel == .upNext { panelHidden = true }
                else { player.sidePanel = .upNext; panelHidden = false; theater = false }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in fullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in fullScreen = false }
        .foregroundStyle(.primary)
        .animation(.spring(duration: 0.45), value: showPanel)
        .animation(.spring(duration: 0.45), value: player.sidePanel)
    }

    // MARK: 위쪽 줄

    private var topBar: some View {
        ZStack {
            // 빈 곳을 두 번 누르면 닫힘
            Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) { isPresented = false }
            HStack(spacing: 10) {
                circleButton("chevron.down", help: "닫기 (Esc)") { isPresented = false }
                    .keyboardShortcut(.escape, modifiers: [])
                Spacer()
                circleButton(player.mode == .video ? "music.note" : "play.rectangle", help: player.mode == .video ? "노래로" : "동영상으로") {
                    player.setMode(player.mode == .video ? .audio : .video)
                }
                circleButton("arrow.up.left.and.arrow.down.right", help: "전체 화면") {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                }
                if let t = player.current {
                    Menu {
                        TrackMenu(track: t, play: nil)
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38)
                            .background(.primary.opacity(0.12), in: Circle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                }
                if showPanel && player.sidePanel == .lyrics {
                    Menu {
                        Toggle("번역 보기 (T)", isOn: $showTranslation)
                        Toggle("발음(로마자) 보기", isOn: $showRoman)
                    } label: {
                        Image(systemName: "character.bubble").font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38)
                            .background(.primary.opacity(showTranslation || showRoman ? 0.22 : 0.12), in: Circle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("번역·발음")
                }
                panelButton(.lyrics, "quote.bubble.fill", help: "가사")
                panelButton(.comments, "bubble.left.and.text.bubble.right.fill", help: "댓글")
                panelButton(.upNext, "list.bullet", help: "다음 트랙")
            }
            VStack(spacing: 1) {
                Text("PLAYING FROM").font(.system(size: 10, weight: .semibold)).opacity(0.75)
                Text(playingFrom).font(.system(size: 13, weight: .bold)).lineLimit(1)
            }
            .frame(maxWidth: 420)
            .allowsHitTesting(false)
        }
        .frame(height: 50)
        .padding(.leading, fullScreen ? 26 : 86)   // 창 모드: 왼쪽 위 신호등 버튼 자리
        .padding(.trailing, 26)
        .padding(.top, fullScreen ? 14 : 6)
    }

    private var playingFrom: String {
        guard let t = player.current else { return "" }
        return ArtworkLoader.shared.albumName[t.id] ?? (t.artist.isEmpty ? t.title : t.artist)
    }

    private func circleButton(_ symbol: String, active: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold))
                .foregroundStyle(active ? Color(nsColor: .windowBackgroundColor) : Color.primary)
                .frame(width: 38, height: 38)
                .background(active ? Color.primary : Color.primary.opacity(0.12), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func panelButton(_ p: SidePanel, _ symbol: String, help: String) -> some View {
        let on = showPanel && player.sidePanel == p
        return circleButton(symbol, active: on, help: help) {
            if on { panelHidden = true } else { player.sidePanel = p; panelHidden = false; theater = false }
        }
    }

    // MARK: 본문

    @ViewBuilder private func content(_ size: CGSize) -> some View {
        // 창이 좁아지면 여백도 같이 줄인다 (고정 여백이면 내용이 창 밖으로 밀려 잘린다)
        let hPad: CGFloat = min(56, max(16, size.width * 0.04))
        if player.mode == .video {
            let gap: CGFloat = min(40, max(16, size.width * 0.025))
            let panelW: CGFloat = showPanel ? min(440, max(240, size.width * 0.30)) : 0
            // 왼쪽 열이 실제로 쓸 수 있는 가로 폭 (이걸 넘는 폭을 주면 왼쪽이 잘린다)
            let colW = max(260, size.width - 2 * hPad - (showPanel ? gap + panelW : 0))
            HStack(spacing: gap) {
                VStack(spacing: 18) {
                    VideoStage(theater: $theater)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .background { AmbilightGlow(player: player.avPlayer) }
                        .frame(maxWidth: colW, maxHeight: .infinity)
                    controls(width: min(colW, 720))
                }
                .frame(width: colW)
                if showPanel {
                    panel.frame(width: panelW).transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, hPad)
            .padding(.bottom, 30)
        } else {
            // 커버 크기: 컨트롤(약 240pt)이 아래에 들어가도록
            let side = max(180, min(size.height - 250, showPanel ? (size.width - 2 * hPad) * 0.42 : 540, 600))
            HStack(alignment: .center, spacing: showPanel ? 72 : 0) {
                if !showPanel { Spacer(minLength: 0) }
                leftColumn(side: side)
                if showPanel {
                    panel.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else { Spacer(minLength: 0) }
            }
            .padding(.horizontal, hPad)
            .padding(.bottom, 26)
        }
    }

    private func leftColumn(side: CGFloat) -> some View {
        // 컨트롤 줄(셔플·반복·이전·재생·다음 …)은 최소 약 400pt 가 필요하다. 커버가 그보다 작아도 컨트롤은 잘리지 않게 한다.
        let cw = max(side, 400)
        return VStack(alignment: .leading, spacing: 0) {
            if let t = player.current {
                Artwork(track: t, size: side, large: true, corner: 12)
                    .shadow(color: .black.opacity(0.35), radius: 28, y: 14)
                    .scaleEffect(player.isPlaying ? 1 : 0.95)
                    .animation(.spring(duration: 0.5, bounce: 0.25), value: player.isPlaying)
                    .padding(.bottom, 30)
                    .frame(maxWidth: .infinity)
            }
            controls(width: cw)
        }
        .frame(width: cw)
        .frame(maxHeight: .infinity)
    }

    /// 제목·하트·더보기 / 진행 바 / 재생 버튼 / 음량
    private func controls(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let t = player.current {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title).font(.system(size: 24, weight: .bold)).lineLimit(1)
                        if player.mode == .video, let u = uploadText { Text(u).font(.system(size: 12)).foregroundStyle(.secondary) }
                        if t.artist.isEmpty {
                            Text(" ").font(.system(size: 21))
                        } else {
                            ArtistLinks(artist: t.artist, font: .system(size: 21)) { name in
                                isPresented = false
                                navigate(.artistName(name))
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    Button { library.toggleFavorite(t) } label: {
                        Image(systemName: library.isFavorite(t) ? "heart.fill" : "heart")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(library.isFavorite(t) ? Color.pink : Color.primary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 34, height: 34).background(.primary.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    Menu { TrackMenu(track: t, play: nil) } label: {
                        Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
                            .frame(width: 34, height: 34).background(.primary.opacity(0.12), in: Circle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                }
                .padding(.bottom, 18)
            }
            NPProgress()
                .padding(.bottom, 14)
            NPTransport()
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14)
            NPVolume()
                .frame(width: min(width * 0.45, 280))
                .frame(maxWidth: .infinity)
        }
        .frame(width: width)
        .task(id: "\(player.current?.id ?? "")\(player.mode == .video)") {
            uploadText = nil
            guard player.mode == .video, let id = player.current?.id, id.count == 11 else { return }
            uploadText = await InnerTube.uploadText(videoID: id)
        }
    }

    @ViewBuilder private var panel: some View {
        switch player.sidePanel {
        case .lyrics: LyricsView(large: true)
        case .comments:
            if let t = player.current { CommentsPanel(videoID: t.id) }
        case .upNext:
            VStack(alignment: .leading, spacing: 6) {
                Text("다음 트랙").font(.system(size: 26, weight: .bold)).padding(.horizontal, 16).padding(.top, 20)
                UpNextList()
            }
        }
    }
}

// MARK: 진행 바

struct NPProgress: View {
    @Environment(Player.self) private var player
    @State private var drag: Double?
    @State private var hover = false

    var body: some View {
        let d = max(player.duration, 1)
        let now = drag ?? min(player.currentTime, d)
        VStack(spacing: 6) {
            GeometryReader { g in
                let f = CGFloat(min(max(now / d, 0), 1))
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22))
                    Capsule().fill(Color.primary).frame(width: max(g.size.width * f, 6))
                }
                .frame(height: hover || drag != nil ? 8 : 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag = Double(min(max(0, $0.location.x / g.size.width), 1)) * d }
                    .onEnded { _ in if let x = drag { player.seek(to: x) }; drag = nil })
            }
            .frame(height: 16)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.15), value: hover)
            .disabled(player.current == nil || player.isLoading)

            ZStack {
                HStack {
                    Text(formatTime(now))
                    Spacer()
                    Text("-" + formatTime(max(0, player.duration - now)))
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .opacity(0.75)
                if let info = player.streamInfo, player.mode == .audio {
                    Text(info).font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(.primary.opacity(0.14), in: Capsule())
                }
            }
        }
    }
}

// MARK: 재생 버튼 (테두리 없이 큼직하게)

struct NPTransport: View {
    @Environment(Player.self) private var player

    var body: some View {
        HStack(spacing: 40) {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(player.shuffleOn ? Color.green : Color.primary)
                    .opacity(player.shuffleOn ? 1 : 0.55)
            }
            .help(player.shuffleOn ? "셔플 끄기" : "셔플")
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode.symbol).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? Color.primary : .green)
                    .opacity(player.repeatMode == .off ? 0.55 : 1)
            }
            .help("반복")
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 34))
            }
            Button { player.togglePlay() } label: {
                ZStack {
                    if player.isLoading {
                        ProgressView().controlSize(.large)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 50))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 60, height: 60)
                .contentShape(Rectangle())
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 34))
            }
            Button { player.setMode(player.mode == .video ? .audio : .video) } label: {
                Image(systemName: player.mode == .video ? "music.note" : "play.rectangle").font(.system(size: 17, weight: .semibold))
                    .opacity(0.55)
            }
            .help(player.mode == .video ? "노래로" : "동영상으로")
        }
        .buttonStyle(.plain)
        .disabled(player.current == nil)
    }
}

// MARK: 음량

struct NPVolume: View {
    @Environment(Player.self) private var player
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Button { player.muted.toggle() } label: {
                Image(systemName: player.muted || player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .semibold)).frame(width: 20)
            }
            .buttonStyle(.plain)
            GeometryReader { g in
                let f = CGFloat(player.muted ? 0 : player.volume)
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22))
                    Capsule().fill(Color.primary).frame(width: g.size.width * f)
                }
                .frame(height: hover ? 6 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged {
                    player.muted = false
                    player.volume = Float(min(max(0, $0.location.x / g.size.width), 1))
                })
            }
            .frame(height: 14)
            .onHover { hover = $0 }
        }
        .opacity(0.9)
    }
}

// MARK: 배경 — 아트워크에서 뽑은 색으로 칠한다

struct NowPlayingBackground: View {
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme
    @State private var colors: [Color] = [Color(white: 0.18), Color(white: 0.08)]
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .opacity(0.28)
                    .blendMode(.softLight)
            }
            if scheme == .dark {
                LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.22)], startPoint: .top, endPoint: .bottom)
            } else {
                // 밝은 모드: 아트워크 색이 은은하게 비치는 밝은 배경
                Color.white.opacity(0.72)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .task(id: (player.current?.id ?? "") + (player.current?.artist ?? "")) {
            guard let t = player.current, let raw = await ArtworkLoader.shared.image(for: t, large: false) else { return }
            let (cs, blurred) = await Task.detached(priority: .utility) { (npPalette(raw), blurredBackdrop(raw)) }.value
            withAnimation(.easeInOut(duration: 0.9)) {
                if let cs { colors = cs.map { Color(nsColor: $0) } }
                image = blurred
            }
        }
    }
}

/// 아트워크의 대표 색 두 개 (진하고 채도 있는 색 위주, 흰 글자가 잘 보이는 밝기로)
nonisolated func npPalette(_ image: NSImage) -> [NSColor]? {
    guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let n = 24
    var px = [UInt8](repeating: 0, count: n * n * 4)
    guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .medium
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))

    // 색상환을 24칸으로 나눠 채도·밝기 가중치로 표를 모은다
    var bins = [(w: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 24)
    var avg = (r: 0.0, g: 0.0, b: 0.0)
    for i in 0..<(n * n) {
        let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
        avg.r += r; avg.g += g; avg.b += b
        let c = NSColor(red: r, green: g, blue: b, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        let w = Double(s * s) * Double(min(v * 1.4, 1))
        guard w > 0.02 else { continue }
        let k = min(23, Int(h * 24))
        bins[k].w += w; bins[k].r += r * w; bins[k].g += g * w; bins[k].b += b * w
    }
    let total = Double(n * n)
    func tuned(_ r: Double, _ g: Double, _ b: Double, bright: CGFloat, minSat: CGFloat) -> NSColor {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        NSColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        return NSColor(hue: h, saturation: s < 0.08 ? s : max(s, minSat) * 0.95, brightness: min(max(v, bright * 0.8), bright), alpha: 1)
    }
    if let best = bins.indices.max(by: { bins[$0].w < bins[$1].w }), bins[best].w > total * 0.015 {
        let m = bins[best]
        let main = tuned(m.r / m.w, m.g / m.w, m.b / m.w, bright: 0.62, minSat: 0.55)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        main.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        let second = NSColor(hue: (h + 0.97).truncatingRemainder(dividingBy: 1), saturation: min(1, s * 1.05), brightness: v * 0.72, alpha: 1)
        return [main, second]
    }
    // 무채색 커버: 평균 밝기의 회색 톤
    let gray = tuned(avg.r / total, avg.g / total, avg.b / total, bright: 0.34, minSat: 0)
    return [gray, gray.blended(withFraction: 0.5, of: .black) ?? gray]
}
