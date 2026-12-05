import AppKit
import AVFoundation
import SwiftUI

/// 영상 화면을 벗어나도 영상이 계속 보이는 떠 있는 작은 창 (웨일 PIP처럼 원하는 곳에 두고 크기 조절)
@MainActor
final class PiPWindow {
    static let shared = PiPWindow()
    private var panel: NSPanel?
    /// "앱으로 돌아가기"
    var onReturn: (() -> Void)?
    /// 닫기 버튼
    var onClose: (() -> Void)?
    var isShown: Bool { panel?.isVisible ?? false }

    func show(_ player: Player) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 270),
                            styleMask: [.borderless, .resizable, .nonactivatingPanel, .utilityWindow],
                            backing: .buffered, defer: false)
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.isFloatingPanel = true
            p.hidesOnDeactivate = false
            p.isMovableByWindowBackground = true
            p.hasShadow = true
            p.backgroundColor = .clear
            p.isOpaque = false
            p.minSize = NSSize(width: 240, height: 135)
            p.contentAspectRatio = NSSize(width: 16, height: 9)
            let host = NSHostingView(rootView: PiPContent().environment(player))
            host.wantsLayer = true
            host.layer?.cornerRadius = 12
            host.layer?.masksToBounds = true
            p.contentView = host
            // 처음엔 화면 오른쪽 아래, 그다음부턴 마지막 위치
            if !p.setFrameUsingName("MusicGlassPiP"), let vf = NSScreen.main?.visibleFrame {
                p.setFrame(NSRect(x: vf.maxX - 500, y: vf.minY + 20, width: 480, height: 270), display: false)
            }
            p.setFrameAutosaveName("MusicGlassPiP")
            panel = p
        }
        if let s = player.avPlayer.currentItem?.presentationSize, s.width > 0, s.height > 0 {
            panel?.contentAspectRatio = s
        }
        panel?.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }
}

struct PiPContent: View {
    @Environment(Player.self) private var player
    @State private var hover = false

    var body: some View {
        ZStack {
            PlayerLayerView(player: player.avPlayer)
                .gesture(WindowDragGesture())
            if hover {
                Color.black.opacity(0.35).allowsHitTesting(false)
                VStack {
                    HStack {
                        Button { PiPWindow.shared.onReturn?() } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 28, height: 28)
                        }
                        .help("앱에서 보기")
                        Spacer()
                        Button { PiPWindow.shared.onClose?() } label: {
                            Image(systemName: "xmark").frame(width: 28, height: 28)
                        }
                        .help("PIP 닫기")
                    }
                    Spacer()
                    if let t = player.current {
                        Text(t.title).font(.caption.weight(.semibold)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(8)
                HStack(spacing: 28) {
                    Button { player.seek(to: max(0, player.currentTime - 10)) } label: { Image(systemName: "gobackward.10").font(.title2) }
                    Button { player.togglePlay() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 30))
                    }
                    Button { player.seek(to: min(player.duration, player.currentTime + 10)) } label: { Image(systemName: "goforward.10").font(.title2) }
                }
            }
            // 아래 얇은 진행선
            GeometryReader { g in
                Rectangle().fill(.red)
                    .frame(width: g.size.width * min(1, player.currentTime / max(player.duration, 1)), height: 3)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .allowsHitTesting(false)
            .opacity(hover ? 1 : 0)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(.black)
        .onHover { h in withAnimation(.easeInOut(duration: 0.15)) { hover = h } }
    }
}
