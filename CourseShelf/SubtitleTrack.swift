#if os(visionOS)
import AVFoundation
import ShelfCore

// Vision Pro 的系統播放器不畫 App 自己貼上去的字幕，全螢幕時更看不到。
// 把字幕寫成一支只有字幕軌的本機 .mov，再跟影片合成一個 AVComposition，系統播放器就會自己畫字幕，
// 全螢幕、系統字幕開關也都能用。做不出來就退回只播影片（App 自己畫的字幕還在視窗裡）。
enum SubtitleTrack {
    @MainActor static func item(url: URL, cues: [Cue]) async -> (AVPlayerItem, Bool) {
        guard !cues.isEmpty else { return (AVPlayerItem(url: url), false) }
        do {
            let movie = try await writeMovie(cues)
            let video = AVURLAsset(url: url)
            let duration = try await video.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration)
            let comp = AVMutableComposition()
            for track in try await video.load(.tracks) where track.mediaType == .video || track.mediaType == .audio {
                let copy = comp.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid)
                try copy?.insertTimeRange(range, of: track, at: .zero)
                if track.mediaType == .video { copy?.preferredTransform = try await track.load(.preferredTransform) }
            }
            let subs = AVURLAsset(url: movie)
            guard let source = try await subs.loadTracks(withMediaType: .subtitle).first else {
                return (AVPlayerItem(url: url), false)
            }
            let subRange = try await source.load(.timeRange)
            let copy = comp.addMutableTrack(withMediaType: .subtitle, preferredTrackID: kCMPersistentTrackID_Invalid)
            try copy?.insertTimeRange(CMTimeRange(start: .zero, duration: min(subRange.duration, duration)), of: source, at: .zero)
            copy?.languageCode = "zho"
            copy?.extendedLanguageTag = "zh-Hant"
            let item = AVPlayerItem(asset: comp)
            if let group = try await comp.loadMediaSelectionGroup(for: .legible), let option = group.options.first {
                item.select(option, in: group)
            }
            DebugLog.log("字幕軌已合成 \(cues.count) 句")
            return (item, true)
        } catch {
            DebugLog.log("字幕軌合成失敗 \(error.localizedDescription)")
            return (AVPlayerItem(url: url), false)
        }
    }

    private static func writeMovie(_ cues: [Cue]) async throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("subs-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
        // tx3g 的格式說明（3GPP 文字軌）：置中靠下、白字、透明底，照規格一個位元組一個位元組排
        let font = Array("Sans-Serif".utf8)
        var desc: [UInt8] = []
        func u32(_ v: Int) { desc += [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }
        func u16(_ v: Int) { desc += [UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }
        u32(0); desc += Array("tx3g".utf8); desc += [0, 0, 0, 0, 0, 0]; u16(1)  // 大小（最後補）、種類、保留、資料參照
        u32(0)                        // 顯示旗標
        desc += [1, 0xff]             // 水平置中、垂直靠下
        desc += [0, 0, 0, 0]          // 背景透明
        u16(0); u16(0); u16(0); u16(0)  // 預設文字框
        u16(0); u16(0); u16(1); desc += [0, 18, 255, 255, 255, 255]  // 預設樣式：字型 1、18 點、白色
        u32(4 + 4 + 2 + 2 + 1 + font.count); desc += Array("ftab".utf8); u16(1); u16(1)
        desc += [UInt8(font.count)] + font
        let size = desc.count
        desc[0] = UInt8(size >> 24 & 0xff); desc[1] = UInt8(size >> 16 & 0xff)
        desc[2] = UInt8(size >> 8 & 0xff); desc[3] = UInt8(size & 0xff)
        var format: CMFormatDescription?
        let status = CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(
            allocator: nil, bigEndianTextDescriptionData: desc, size: desc.count, flavor: nil,
            mediaType: kCMMediaType_Subtitle, formatDescriptionOut: &format)
        guard status == noErr, let format else { throw CocoaError(.fileWriteUnknown) }
        let input = AVAssetWriterInput(mediaType: .subtitle, outputSettings: nil, sourceFormatHint: format)
        input.languageCode = "zho"
        input.extendedLanguageTag = "zh-Hant"
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        // 字幕軌的每一段要接得起來：句子之間的空檔塞一段空字幕
        var at = 0.0
        for cue in cues.sorted(by: { $0.start < $1.start }) {
            let start = max(cue.start, at)
            guard cue.end > start else { continue }
            if start > at { try await append("", from: at, to: start, format: format, input: input) }
            try await append(cue.text, from: start, to: cue.end, format: format, input: input)
            at = cue.end
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return out
    }

    // tx3g 一筆字幕：兩個位元組的長度（大端序）＋ UTF-8 文字
    private static func append(_ text: String, from: Double, to: Double, format: CMFormatDescription,
                               input: AVAssetWriterInput) async throws {
        let utf8 = Array(text.utf8)
        var bytes = [UInt8(utf8.count >> 8 & 0xff), UInt8(utf8.count & 0xff)] + utf8
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes.count,
                                                 blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: bytes.count, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == noErr, let block,
              CMBlockBufferReplaceDataBytes(with: &bytes, blockBuffer: block, offsetIntoDestination: 0,
                                            dataLength: bytes.count) == noErr else { throw CocoaError(.fileWriteUnknown) }
        var timing = CMSampleTimingInfo(duration: CMTime(seconds: to - from, preferredTimescale: 1000),
                                        presentationTimeStamp: CMTime(seconds: from, preferredTimescale: 1000),
                                        decodeTimeStamp: .invalid)
        var size = bytes.count
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: nil, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil,
                                   refcon: nil, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                                   sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size,
                                   sampleBufferOut: &sample) == noErr, let sample else { throw CocoaError(.fileWriteUnknown) }
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        guard input.append(sample) else { throw CocoaError(.fileWriteUnknown) }
    }
}
#endif
