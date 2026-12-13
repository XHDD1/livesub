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
    private let canvas = CGSize(width: 960, height: 540)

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
        controller?.stopPictureInPicture()
    }

    // MARK: - 内容更新

    func update(original: String, translation: String) {
        render(original: original, translation: translation)
    }

    private func render(original: String, translation: String) {
        let signature = original + "\u{1}" + translation
        guard signature != lastSignature else { return }
        lastSignature = signature
        guard let buffer = makeSampleBuffer(original: original, translation: translation) else { return }

        let layer = hostView.displayLayer
        if layer.status == .failed { layer.flush() }
        layer.enqueue(buffer)
    }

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
        let main = translation.isEmpty ? original : translation

        let mainFont = UIFont.systemFont(ofSize: height * 0.17, weight: .bold)
        let subFont = UIFont.systemFont(ofSize: height * 0.10, weight: .regular)

        if !original.isEmpty, !translation.isEmpty {
            let subStyle = NSMutableParagraphStyle()
            subStyle.alignment = .center
            subStyle.lineBreakMode = .byTruncatingTail

            let sub = NSAttributedString(string: original, attributes: [
                .font: subFont,
                .foregroundColor: UIColor.white.withAlphaComponent(0.72),
                .paragraphStyle: subStyle
            ])
            sub.draw(with: CGRect(x: 48, y: height * 0.10, width: width - 96, height: height * 0.22),
                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                     context: nil)
        }

        let mainStyle = NSMutableParagraphStyle()
        mainStyle.alignment = .center
        mainStyle.lineBreakMode = .byWordWrapping

        let mainText = NSAttributedString(string: main, attributes: [
            .font: mainFont,
            .foregroundColor: UIColor(red: 0.36, green: 0.82, blue: 1.0, alpha: 1),
            .paragraphStyle: mainStyle
        ])
        mainText.draw(with: CGRect(x: 48, y: height * 0.36, width: width - 96, height: height * 0.50),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                      context: nil)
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
