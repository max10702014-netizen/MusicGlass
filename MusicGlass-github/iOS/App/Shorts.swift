import SwiftUI
import AVKit

// MARK: 댓글

struct CommentsSheet: View {
    let videoID: String
    var countText: String? = nil
    @State private var items: [YTComment] = []
    @State private var next: String?
    @State private var loading = false
    @State private var started = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(items) { c in
                    CommentRow(c: c).listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .onAppear { if c == items.last { more() } }
                }
                if loading { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
                if started, !loading, items.isEmpty {
                    Text(L("댓글이 없거나 사용 중지된 영상이에요", "No comments, or comments are turned off")).foregroundStyle(Color.ytGray).listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle(L("댓글", "Comments") + (countText.map { " \($0)" } ?? ""))
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            guard !started else { return }
            started = true; loading = true
            let info = await YTAPI.watchInfo(videoID)
            if let t = info.commentsToken { let (c, n) = await YTAPI.comments(token: t); items = c; next = n }
            loading = false
        }
    }

    private func more() {
        guard let t = next, !loading else { return }
        loading = true
        Task {
            let (c, n) = await YTAPI.comments(token: t)
            items += c.filter { x in !items.contains { $0.id == x.id } }
            next = n; loading = false
        }
    }
}

struct CommentRow: View {
    let c: YTComment
    var lines: Int? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: c.avatar) { i in i.resizable().scaledToFill() } placeholder: { ChannelAvatar(name: c.author.replacingOccurrences(of: "@", with: ""), size: 32) }
                .frame(width: 32, height: 32).clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text("\(c.author) · \(c.time)").font(.system(size: 12)).foregroundStyle(Color.ytGray)
                Text(c.text).font(.system(size: 14)).lineLimit(lines)
                HStack(spacing: 18) {
                    Label(c.likes, systemImage: "hand.thumbsup")
                    Image(systemName: "hand.thumbsdown")
                    if !c.replies.isEmpty, c.replies != "0" { Text(L("답글 \(c.replies)개", "\(c.replies) replies")).foregroundStyle(Color(red: 0.24, green: 0.65, blue: 1)) }
                }
                .font(.system(size: 12)).foregroundStyle(Color.ytGray).padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: 쇼츠

/// 영상 화면을 꽉 채우는 레이어
struct VideoLayer: UIViewRepresentable {
    let player: AVPlayer
    var fill = true
    final class V: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var pl: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> V {
        let v = V(); v.pl.player = player; v.pl.videoGravity = fill ? .resizeAspectFill : .resizeAspect; v.backgroundColor = .black
        return v
    }
    func updateUIView(_ v: V, context: Context) { if v.pl.player !== player { v.pl.player = player } }
}

@MainActor @Observable
final class ShortsModel {
    var items: [YTShort] = []
    var loading = false
    let av = AVPlayer()
    var currentID: String?
    var paused = false
    @ObservationIgnored private var queries: [String] = []
    @ObservationIgnored private var loopObs: Any?
    @ObservationIgnored private var urls: [String: URL] = [:]

    init() {
        loopObs = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, (n.object as? AVPlayerItem) === self.av.currentItem else { return }
                self.av.seek(to: .zero); self.av.play()
            }
        }
    }

    func start(artists: [String]) {
        guard items.isEmpty else { return }
        queries = (artists.prefix(8).map { "\($0) shorts" } + ["kpop shorts", "힙합 shorts", "음악 shorts"]).shuffled()
        more()
    }

    func more() {
        guard !loading, !queries.isEmpty else { return }
        loading = true
        let qs = Array(queries.prefix(2)); queries.removeFirst(min(2, queries.count))
        Task {
            var got: [YTShort] = []
            for q in qs { got += await YTAPI.shorts(q) }
            let have = Set(items.map(\.id))
            items += got.filter { !have.contains($0.id) }.shuffled()
            loading = false
            if currentID == nil, let f = items.first { show(f.id) }
        }
    }

    func show(_ id: String) {
        guard currentID != id else { return }
        currentID = id; paused = false
        av.pause(); av.replaceCurrentItem(with: nil)
        Task {
            let u: URL?
            if let c = urls[id] { u = c } else {
                let root = await InnerTube.player(videoID: id)
                u = ((root?["streamingData"] as? [String: Any])?["hlsManifestUrl"] as? String).flatMap(URL.init(string:))
                urls[id] = u
            }
            guard currentID == id, let u else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            av.replaceCurrentItem(with: AVPlayerItem(url: u))
            av.play()
        }
        if let i = items.firstIndex(where: { $0.id == id }), i >= items.count - 4 { more() }
    }

    func togglePause() { paused.toggle(); paused ? av.pause() : av.play() }
    func stop() { av.pause(); try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default) }
}

struct ShortsView: View {
    @Environment(Player.self) private var player
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var model = ShortsModel()
    @State private var position: String?
    @State private var commentsFor: YTShort?
    @State private var liked = Set<String>()

    var body: some View {
        GeometryReader { g in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(model.items) { s in
                        page(s).frame(width: g.size.width, height: g.size.height).id(s.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .onChange(of: position) { _, id in if let id { model.show(id) } }
        }
        .ignoresSafeArea()
        .background(.black)
        .overlay(alignment: .topLeading) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44) }
                Text("Shorts").font(.system(size: 20, weight: .bold))
            }
            .foregroundStyle(.white).padding(.leading, 8)
        }
        .overlay { if model.items.isEmpty { ProgressView().tint(.white) } }
        .sheet(item: $commentsFor) { s in CommentsSheet(videoID: s.id) }
        .onAppear {
            if player.isPlaying { player.togglePlay() }
            model.start(artists: store.artists.map(\.name))
        }
        .onDisappear { model.stop() }
        .statusBarHidden()
    }

    private func page(_ s: YTShort) -> some View {
        ZStack(alignment: .bottom) {
            Color.black
            // 유튜브처럼 영상 비율 그대로 (잘라내지 않고, 남는 곳은 검은색)
            AsyncImage(url: s.thumb) { ph in
                if let i = ph.image { i.resizable().scaledToFit() }
                else if ph.error != nil { AsyncImage(url: s.fallbackThumb) { i in i.resizable().scaledToFit() } placeholder: { Color.black } }
                else { Color.black }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(model.currentID == s.id ? 0 : 1)
            if model.currentID == s.id { VideoLayer(player: model.av, fill: false) }
            Color.clear.contentShape(Rectangle()).onTapGesture { model.togglePause() }
            if model.paused, model.currentID == s.id {
                Image(systemName: "play.fill").font(.system(size: 56)).foregroundStyle(.white.opacity(0.8)).frame(maxHeight: .infinity)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom).allowsHitTesting(false)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.title).font(.system(size: 15, weight: .medium)).lineLimit(3)
                    Text(s.views).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 20)
                VStack(spacing: 22) {
                    side(liked.contains(s.id) ? "hand.thumbsup.fill" : "hand.thumbsup", L("좋아요", "Like")) {
                        if liked.contains(s.id) { liked.remove(s.id) } else { liked.insert(s.id) }
                    }
                    side("hand.thumbsdown", L("싫어요", "Dislike")) {}
                    side("text.bubble", L("댓글", "Comments")) { commentsFor = s }
                    ShareLink(item: URL(string: "https://youtube.com/shorts/\(s.id)")!) {
                        VStack(spacing: 4) { Image(systemName: "arrowshape.turn.up.right.fill").font(.system(size: 26)); Text(L("공유", "Share")).font(.system(size: 12, weight: .medium)) }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.bottom, 44)
        }
    }

    private func side(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) { Image(systemName: icon).font(.system(size: 26)); Text(title).font(.system(size: 12, weight: .medium)) }
        }.buttonStyle(.plain)
    }
}

/// 유튜브 피드 사이에 끼는 쇼츠 줄
struct ShortsShelf: View {
    @Environment(Store.self) private var store
    @State private var items: [YTShort] = []
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "play.rectangle.on.rectangle.fill").foregroundStyle(.red)
                Text("Shorts").font(.system(size: 18, weight: .bold))
            }
            .padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(items.prefix(12)) { s in
                        Button { open = true } label: {
                            ZStack(alignment: .bottomLeading) {
                                Color.ytChip
                                AsyncImage(url: s.fallbackThumb) { i in i.resizable().scaledToFill() } placeholder: { Color.ytChip }
                                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                                    Text(s.views).font(.system(size: 11)).opacity(0.8)
                                }
                                .padding(8)
                            }
                            .frame(width: 160, height: 284)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.bottom, 24)
        .task {
            guard items.isEmpty else { return }
            let a = store.artists.prefix(3).map(\.name)
            var got: [YTShort] = []
            for q in (a.isEmpty ? ["kpop"] : a) { got += await YTAPI.shorts("\(q) shorts") }
            items = got.shuffled()
        }
        .fullScreenCover(isPresented: $open) { ShortsView() }
    }
}
