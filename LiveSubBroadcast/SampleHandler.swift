import ReplayKit
import AVFoundation
import CoreMedia

/// 屏幕广播扩展：负责把「其他 App 正在播放的声音」抓下来。
///
/// iOS 不允许第三方 App 内录系统音频，唯一合法通道就是 ReplayKit 的广播上传扩展。
/// 这里只做最轻量的事：把拿到的 CMSampleBuffer 统一重采样到 16kHz 单声道，
/// 攒够 100ms 就交给 AudioPipe 写进 App Group，识别和翻译都在主 App 里跑。
final class SampleHandler: RPBroadcastSampleHandler {

    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                             sampleRate: AudioPipe.sampleRate,
                                             channels: 1,
                                             interleaved: false)!

    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private var pending: [Int16] = []
    /// 100ms 一片：延迟和 IO 次数的折中
    private let chunkLength = Int(AudioPipe.sampleRate / 10)

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        AudioPipe.purge()
        AudioPipe.markActive(true)
    }

    override func broadcastPaused() {
        flush()
    }

    override func broadcastResumed() {
        // 恢复时清掉可能积压的旧分片，避免主 App 拿到过期音频
        AudioPipe.purge()
    }

    override func broadcastFinished() {
        flush()
        AudioPipe.markActive(false)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .audioApp || sampleBufferType == .audioMic else { return }
        guard let pcm = makePCMBuffer(from: sampleBuffer) else { return }
        guard let samples = convert(pcm) else { return }

        pending.append(contentsOf: samples)
        if pending.count >= chunkLength { flush() }
    }

    // MARK: - 内部

    private func flush() {
        guard !pending.isEmpty else { return }
        AudioPipe.write(samples: pending)
        pending.removeAll(keepingCapacity: true)
    }

    /// CMSampleBuffer → AVAudioPCMBuffer（保证内存对齐，拷贝出独立缓冲）
    private func makePCMBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription),
              let format = AVAudioFormat(streamDescription: streamDescription) else { return nil }

        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)

        // 关键：立体声是两条 buffer，尺寸必须按声道数算，否则这一步永远失败
        let channels = max(1, Int(streamDescription.pointee.mChannelsPerFrame))
        let listSize = MemoryLayout<AudioBufferList>.size
            + (channels - 1) * MemoryLayout<AudioBuffer>.size
        let rawList = UnsafeMutableRawPointer.allocate(byteCount: listSize, alignment: 16)
        defer { rawList.deallocate() }
        let audioBufferList = rawList.assumingMemoryBound(to: AudioBufferList.self)

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: audioBufferList,
            bufferListSize: listSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return nil }

        let source = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let destination = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard source.count == destination.count, source.count > 0 else { return nil }

        for index in 0..<source.count {
            guard let from = source[index].mData, let to = destination[index].mData else { return nil }
            let size = Int(min(source[index].mDataByteSize, destination[index].mDataByteSize))
            memcpy(to, from, size)
            destination[index].mDataByteSize = UInt32(size)
        }
        return buffer
    }

    /// 重采样到 16kHz 单声道，再转成 Int16
    private func convert(_ buffer: AVAudioPCMBuffer) -> [Int16]? {
        let inputFormat = buffer.format
        if converter == nil || converterInputFormat != inputFormat {
            converter = AVAudioConverter(from: inputFormat, to: targetFormat)
            converterInputFormat = inputFormat
        }
        guard let converter else { return nil }

        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return nil }

        var error: NSError?
        var supplied = false
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0, let channel = output.floatChannelData?[0] else { return nil }

        let count = Int(output.frameLength)
        var samples = [Int16](repeating: 0, count: count)
        for index in 0..<count {
            let value = max(-1, min(1, channel[index]))
            samples[index] = Int16(value * 32_767)
        }
        return samples
    }
}
