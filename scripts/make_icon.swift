// 앱 아이콘 생성: 흰 리퀴드 글래스 판 + 검은 음표
// 사용: swift scripts/make_icon.swift <출력.png>
import AppKit

let S: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS 아이콘 그리드: 824pt 판, 둥근 모서리
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: S - inset * 2, height: S - inset * 2)
let radius: CGFloat = 185
let plate = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// 1) 바닥 그림자
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: NSColor.black.withAlphaComponent(0.28).cgColor)
ctx.addPath(plate)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillPath()
ctx.restoreGState()

// 2) 유리 판: 위는 순백, 아래로 갈수록 살짝 차가운 회색
ctx.saveGState()
ctx.addPath(plate)
ctx.clip()
let cs = CGColorSpaceCreateDeviceRGB()
let base = CGGradient(colorsSpace: cs, colors: [
    NSColor(white: 1.0, alpha: 1).cgColor,
    NSColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1).cgColor,
    NSColor(red: 0.86, green: 0.88, blue: 0.91, alpha: 1).cgColor,
] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(base, start: CGPoint(x: S / 2, y: rect.maxY), end: CGPoint(x: S / 2, y: rect.minY), options: [])

// 굴절된 빛: 아래쪽 부드러운 반사광
let glow = CGGradient(colorsSpace: cs, colors: [
    NSColor.white.withAlphaComponent(0.9).cgColor,
    NSColor.white.withAlphaComponent(0).cgColor,
] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: S * 0.5, y: rect.minY + 40), startRadius: 0,
                       endCenter: CGPoint(x: S * 0.5, y: rect.minY + 40), endRadius: 360, options: [])

// 위쪽 광택 (유리 하이라이트)
let shine = CGMutablePath()
shine.addEllipse(in: CGRect(x: rect.minX - 120, y: rect.midY + 60, width: rect.width + 240, height: rect.height * 0.95))
ctx.addPath(shine)
ctx.clip()
let shineGrad = CGGradient(colorsSpace: cs, colors: [
    NSColor.white.withAlphaComponent(0.85).cgColor,
    NSColor.white.withAlphaComponent(0.0).cgColor,
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(shineGrad, start: CGPoint(x: S / 2, y: rect.maxY), end: CGPoint(x: S / 2, y: rect.midY + 60), options: [])
ctx.restoreGState()

// 3) 유리 테두리: 안쪽 밝은 림 + 바깥 은은한 선
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 5, dy: 5), cornerWidth: radius - 5, cornerHeight: radius - 5, transform: nil))
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
ctx.setLineWidth(8)
ctx.strokePath()
ctx.addPath(plate)
ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.10).cgColor)
ctx.setLineWidth(2)
ctx.strokePath()
ctx.restoreGState()

// 4) 검은 음표 (SF Symbol) + 부드러운 그림자, 살짝 광택 있는 검정
let config = NSImage.SymbolConfiguration(pointSize: 470, weight: .semibold)
if let sym = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
    let sz = sym.size
    let noteRect = CGRect(x: (S - sz.width) / 2 - 8, y: (S - sz.height) / 2 + 4, width: sz.width, height: sz.height)

    // 마스크로 쓸 음표 비트맵
    let mask = NSImage(size: sz, flipped: false) { r in
        sym.draw(in: r)
        NSColor.black.set()
        r.fill(using: .sourceAtop)
        return true
    }
    guard let maskCG = mask.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError() }

    // 그림자
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.draw(maskCG, in: noteRect)
    ctx.restoreGState()

    // 음표 안쪽: 위는 짙은 회흑, 아래는 순흑 + 위쪽 광택
    ctx.saveGState()
    ctx.clip(to: noteRect, mask: maskCG)
    let ink = CGGradient(colorsSpace: cs, colors: [
        NSColor(white: 0.24, alpha: 1).cgColor,
        NSColor(white: 0.04, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(ink, start: CGPoint(x: S / 2, y: noteRect.maxY), end: CGPoint(x: S / 2, y: noteRect.minY), options: [])
    let gloss = CGGradient(colorsSpace: cs, colors: [
        NSColor.white.withAlphaComponent(0.35).cgColor,
        NSColor.white.withAlphaComponent(0).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: noteRect.minX, y: noteRect.maxY), end: CGPoint(x: noteRect.midX, y: noteRect.midY), options: [])
    ctx.restoreGState()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
