import AVFoundation
import MediaToolbox
import os

// MARK: 실제 재생 소리 크기 측정 (다이내믹 아일랜드 막대용)
// AVPlayerItem 오디오에 탭을 걸어, 오디오 스레드에서 막대 5개 몫의 크기(RMS)를 계산해 둔다.
// (HLS 영상 스트림은 탭이 안 붙어서, 그때는 막대가 기본 애니메이션으로 움직인다)

final class AudioMeter: @unchecked Sendable {
    static let shared = AudioMeter()
    private let state = OSAllocatedUnfairLock(initialState: (levels: [Float](repeating: 0, count: 5), at: Date.distantPast))

    /// 최근 0.4초 안에 소리 데이터가 들어왔으면 그 값, 아니면 nil
    var levels: [Float]? {
        let s = state.withLock { $0 }
        return Date().timeIntervalSince(s.at) < 0.4 ? s.levels : nil
    }

    fileprivate func update(_ l: [Float]) { state.withLock { $0 = (l, Date()) } }

    @MainActor
    static func install(on item: AVPlayerItem) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passUnretained(AudioMeter.shared).toOpaque()),
            init: tapInit, finalize: nil, prepare: nil, unprepare: nil, process: tapProcess)
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
              let tap else { return }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
    }
}

private let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let tapProcess: MTAudioProcessingTapProcessCallback = { tap, frames, _, bufferList, framesOut, flagsOut in
    guard MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut) == noErr else { return }
    let meter = Unmanaged<AudioMeter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let abl = UnsafeMutableAudioBufferListPointer(bufferList)
    guard let first = abl.first, let data = first.mData else { return }
    let n = Int(first.mDataByteSize) / MemoryLayout<Float>.size
    guard n >= 10 else { return }
    let samples = data.assumingMemoryBound(to: Float.self)
    // 버퍼를 5조각으로 나눠 조각마다 크기를 잰다 (막대마다 조금씩 다르게 움직이게)
    var out = [Float](repeating: 0, count: 5)
    let seg = n / 5
    for b in 0..<5 {
        var sum: Float = 0
        for i in (b * seg)..<((b + 1) * seg) { let v = samples[i]; sum += v * v }
        let rms = sqrtf(sum / Float(max(seg, 1)))
        let db = 20 * log10f(max(rms, 1e-6))
        out[b] = min(1, max(0, (db + 48) / 42))
    }
    meter.update(out)
}
