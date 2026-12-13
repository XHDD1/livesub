import AVFoundation
import AVKit
import SwiftUI
import UIKit

/// 画中画用的显示视图（AVSampleBufferDisplayLayer 必须有真实视图在层级里才能起画中画）
final class SampleBufferDisplayView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer {
        // layerClass 已指定，保证类型安全
        layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

struct PiPPreviewView: UIViewRepresentable {
    let view: SampleBufferDisplayView

    func makeUIView(context: Context) -> SampleBufferDisplayView { view }
    func updateUIView(_ uiView: SampleBufferDisplayView, context: Context) {}
}

/// 跨 App 的悬浮字幕：把字幕画成视频帧，塞进系统画中画窗口。
/// 画中画窗口可以自由拖动、双指缩放，但**底色和透明度由系统控制**，App 改不了。
final class PiPSubtitleController: NSObject, ObservableObject {

    static let shared = PiPSubtitleController()

    @Published private(set) var isActive = false
    @Published private(set) var supported = AVPictureInPictureController.isPictureInPictureSupported()
    @Published var message: String?

    let hostView = SampleBufferDisplayView(frame: CGRect(x: 0, y: 0, width: 160, height: 90))

    private var controller: AVPictureInPictureController?
    private var lastSignature = ""
    private var startAttempts = 0
    // 字幕条：宽度固定，高度随「字号 × 行数」变化，实现用户要的「字多大窗就多大」
    var bannerLines: Int = 2
    var fontScale: CGFloat = 1
    var bilingual: Bool = true

    /// 没字幕时在条里显示的状态（麦克风音量 / 识别错误），方便直接定位问题
    private var statusText: String = ""
    private var lastOriginal: String = ""
    private var lastTranslation: String = ""
    private var heartbeat: Timer?
    private var lastContentAt: CFTimeInterval = 0

    private var canvas: CGSize {
        let mainSize = 62 * fontScale
        let subSize = 38 * fontScale
        let lines = CGFloat(max(1, min(bannerLines, 4)))
        let subBlock = bilingual ? subSize * 1.7 : 0
        let height = 44 + lines * mainSize * 1.35 + subBlock
        return CGSize(width: 960, height: max(190, height.rounded()))
    }

    // 只通过 shared 使用，避免多份画中画控制器互相抢显示层
    override init() {
        super.init()
    }

    // MARK: - 生命周期

    func prepare() {
        guard supported, controller == nil else { return }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: hostView.displayLayer,
            playbackDelegate: self
        )
        let pip = AVPictureInPictureController(contentSource: source)
        pip.delegate = self
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        controller = pip
        render(original: "", translation: "实时字幕就绪")
    }

    func start() {
        prepare()
        startHeartbeat()
        guard let controller else {
            message = "这台设备不支持画中画"
            return
        }
        if controller.isPictureInPicturePossible {
            startAttempts = 0
            controller.startPictureInPicture()
        } else if startAttempts < 8 {
            startAttempts += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.start()
            }
        } else {
            startAttempts = 0
            message = "画中画没起来：请让本页面在屏幕上停留一两秒后再点一次"
        }
    }

    func stop() {
        heartbeat?.invalidate()
        heartbeat = nil
        controller?.stopPictureInPicture()
    }

    // MARK: - 内容更新

    /// 由界面把「字号 / 行数 / 是否双语」交给画中画，改完立刻重画
    func configure(lines: Int, fontScale: CGFloat, bilingual: Bool) {
        bannerLines = lines
        self.fontScale = min(max(fontScale, 0.65), 1.8)
        self.bilingual = bilingual
        lastSignature = ""
    }

    func update(original: String, translation: String) {
        let empty = original.isEmpty && translation.isEmpty
        if empty {
            // 空帧不许覆盖已有字幕：只有连续 8 秒没有新字，才允许清空
            let now = CACurrentMediaTime()
            if lastContentAt > 0, now - lastContentAt < 8 { return }
        } else {
            lastContentAt = CACurrentMediaTime()
        }
        lastOriginal = original
        lastTranslation = translation
        render(original: original, translation: translation)
    }

    /// 状态变化时立刻重画；同一秒内多次调用只画一次
    func setStatus(_ text: String) {
        guard text != statusText else { return }
        statusText = text
        lastSignature = ""
        render(original: lastOriginal, translation: lastTranslation)
    }

    private func startHeartbeat() {
        heartbeat?.invalidate()
        // 每秒无条件重画一次，确保万一是上层没触发更新，条里也能自己刷出状态
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.lastSignature = ""
            self.render(original: self.lastOriginal, translation: self.lastTranslation)
        }
    }

    private func render(original: String, translation: String) {
        let signature = "\(Int(canvas.width))x\(Int(canvas.height))|" + Self.clock.string(from: Date()) + "|" + statusText + "|" + original + "\u{1}" + translation
        guard signature != lastSignature else { return }
        lastSignature = signature
        guard let buffer = makeSampleBuffer(original: original, translation: translation) else { return }

        let layer = hostView.displayLayer
        if layer.status == .failed { layer.flush() }
        layer.enqueue(buffer)
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    // MARK: - 文字 → 视频帧

    private func makeSampleBuffer(original: String, translation: String) -> CMSampleBuffer? {
        let width = Int(canvas.width)
        let height = Int(canvas.height)

        var pixelBuffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let result = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                         kCVPixelFormatType_32BGRA,
                                         attributes as CFDictionary, &pixelBuffer)
        guard result == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(data: base,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }

        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        // 转成左上角原点，才能用 UIKit 的文字绘制
        context.translateBy(x: 0, y: canvas.height)
        context.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(context)
        drawText(original: original, translation: translation)
        UIGraphicsPopContext()

        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                           imageBuffer: buffer,
                                                           formatDescriptionOut: &format) == noErr,
              let formatDescription = format else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                       imageBuffer: buffer,
                                                       formatDescription: formatDescription,
                                                       sampleTiming: &timing,
                                                       sampleBufferOut: &sampleBuffer) == noErr,
              let sample = sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dictionary,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    private func drawText(original: String, translation: String) {
        let width = canvas.width
        let height = canvas.height
        let mainText = translation.isEmpty ? original : translation
        let subSize = 38 * fontScale

        // 右下角版本戳 + 走秒：只要这一帧是新的，就一定看得见它在动
        let stamp = "v8 · \(Self.clock.string(from: Date()))"
        let stampStyle = NSMutableParagraphStyle()
        stampStyle.alignment = .right
        NSAttributedString(string: stamp, attributes: [
            .font: UIFont.systemFont(ofSize: 26, weight: .medium),
            .foregroundColor: UIColor(white: 1, alpha: 0.35),
            .paragraphStyle: stampStyle
        ]).draw(with: CGRect(x: 20, y: height - 42, width: width - 40, height: 34),
                options: [.usesLineFragmentOrigin], context: nil)

        // 一个字的字幕都没有时，把内部状态画出来（麦克风音量、报错原因）
        if mainText.isEmpty {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byWordWrapping
            let status = NSAttributedString(string: statusText.isEmpty ? "正在准备麦克风…" : statusText, attributes: [
                .font: UIFont.systemFont(ofSize: 40, weight: .medium),
                .foregroundColor: UIColor(white: 0.72, alpha: 1),
                .paragraphStyle: style
            ])
            status.draw(with: CGRect(x: 28, y: height / 2 - 46, width: width - 56, height: 68),
                        options: [.usesLineFragmentOrigin],
                        context: nil)
            return
        }

        let mainStyle = NSMutableParagraphStyle()
        mainStyle.alignment = .center
        mainStyle.lineBreakMode = .byWordWrapping

        let main = NSAttributedString(string: mainText, attributes: [
            .font: UIFont.systemFont(ofSize: 62 * fontScale, weight: .bold),
            .foregroundColor: UIColor.white,
            .paragraphStyle: mainStyle
        ])
        let subBlock = (bilingual && !original.isEmpty && !translation.isEmpty) ? subSize * 1.6 : 0
        main.draw(with: CGRect(x: 32, y: 26, width: width - 64, height: max(40, height - 52 - subBlock)),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                  context: nil)

        if bilingual, !original.isEmpty, !translation.isEmpty {
            let subStyle = NSMutableParagraphStyle()
            subStyle.alignment = .center
            subStyle.lineBreakMode = .byTruncatingTail

            let sub = NSAttributedString(string: original, attributes: [
                .font: UIFont.systemFont(ofSize: subSize, weight: .regular),
                .foregroundColor: UIColor.white.withAlphaComponent(0.66),
                .paragraphStyle: subStyle
            ])
            sub.draw(with: CGRect(x: 32, y: height - 22 - subSize * 1.4, width: width - 64, height: subSize * 1.4),
                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                     context: nil)
        }
    }
}

extension PiPSubtitleController: AVPictureInPictureControllerDelegate {

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isActive = true
        message = nil
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        isActive = false
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        isActive = false
        message = "画中画启动失败：\(error.localizedDescription)"
    }
}

extension PiPSubtitleController: AVPictureInPictureSampleBufferPlaybackDelegate {

    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        // 字幕是静态帧流，不需要真的播放/暂停
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        false
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}
