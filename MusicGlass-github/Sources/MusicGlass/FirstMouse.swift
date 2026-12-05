import AppKit
import ObjectiveC

/// 다른 앱을 쓰다가 MusicGlass 창을 눌렀을 때, 첫 클릭이 창만 앞으로 가져오고 끝나지 않고
/// 누른 버튼·영상에도 바로 먹게 한다 (macOS "first mouse").
enum FirstMouse {
    static func enable() {
        let sel = #selector(NSView.acceptsFirstMouse(for:))
        let block: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
        let imp = imp_implementationWithBlock(block)
        // NSView 자체 + 이 메서드를 따로 덮어쓴 모든 화면 부품(SwiftUI 내부 뷰 포함)
        // 클래스 목록을 Swift 타입으로 바로 읽으면 일부 특수 클래스에서 앱이 죽는다 → 날 포인터로 읽는다
        var count: UInt32 = 0
        guard let list = objc_copyClassList(&count) else { return }
        let raw = UnsafeRawPointer(list).assumingMemoryBound(to: OpaquePointer.self)
        defer { free(UnsafeMutableRawPointer(mutating: raw)) }
        for i in 0..<Int(count) {
            let cls = unsafeBitCast(raw[i], to: AnyClass.self)
            guard isNSView(cls), let m = class_getInstanceMethod(cls, sel) else { continue }
            // 이 클래스가 직접 구현한 경우만 (상속받은 건 부모를 바꾸면 따라온다)
            if let sup = class_getSuperclass(cls), let sm = class_getInstanceMethod(sup, sel),
               method_getImplementation(sm) == method_getImplementation(m) { continue }
            method_setImplementation(m, imp)
        }
    }

    private static func isNSView(_ c: AnyClass) -> Bool {
        var k: AnyClass? = c
        while let cur = k {
            if ObjectIdentifier(cur) == ObjectIdentifier(NSView.self) { return true }
            k = class_getSuperclass(cur)
        }
        return false
    }
}
