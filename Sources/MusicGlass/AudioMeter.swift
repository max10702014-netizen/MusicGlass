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

    private let waveState = OSAllocatedUnfairLock(initialState: (pts: [Float](repeating: 0, count: 64), at: Date.distantPast))
    /// 최근 소리의 실제 파형 64점 (-1...1). 0.4초 넘게 갱신 없으면 nil
    var wave: [Float]? {
        let s = waveState.withLock { $0 }
        return Date().timeIntervalSince(s.at) < 0.4 ? s.pts : nil
    }
    fileprivate func updateWave(_ p: [Float]) { waveState.withLock { $0 = (p, Date()) } }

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

nonisolated(unsafe) private var bandLP = [Float](repeating: 0, count: 4)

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
    // 소리를 저음→고음 5개 대역으로 나눠 대역마다 크기를 잰다 (노래의 킥·보컬·하이햇에 따라 막대가 따로 움직임)
    var out = [Float](repeating: 0, count: 5)
    let sr: Float = 44100
    let cuts: [Float] = [140, 450, 1400, 4000]
    let alphas = cuts.map { 1 - expf(-2 * .pi * $0 / sr) }
    var energy = [Float](repeating: 0, count: 5)
    for i in 0..<n {
        let x = samples[i]
        var prev: Float = 0
        for k in 0..<4 {
            bandLP[k] += alphas[k] * (x - bandLP[k])
            let b = bandLP[k] - prev      // 이 대역 = 이번 저역통과 - 이전 것
            energy[k] += b * b
            prev = bandLP[k]
        }
        let hi = x - prev
        energy[4] += hi * hi
    }
    let gain: [Float] = [0, 4, 9, 13, 17]   // 고음 대역은 원래 작아서 보정(dB)
    for b in 0..<5 {
        let rms = sqrtf(energy[b] / Float(n))
        let db = 20 * log10f(max(rms, 1e-6)) + gain[b]
        out[b] = min(1, max(0, (db + 50) / 40))
    }
    meter.update(out)
    // 실제 파형: 버퍼를 64칸으로 나눠 칸마다 평균(부드럽게)
    var pts = [Float](repeating: 0, count: 64)
    let chunk = max(1, n / 64)
    for k in 0..<64 {
        var sum: Float = 0
        let lo = k * chunk, hi = min(n, lo + chunk)
        if lo >= hi { break }
        for i in lo..<hi { sum += samples[i] }
        pts[k] = tanhf(sum / Float(hi - lo) * 3.5)
    }
    meter.updateWave(pts)
}
