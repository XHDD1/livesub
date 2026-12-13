import SwiftUI
import PhotosUI
import Vision
import UIKit

/// 图片里的一行字：原文 + 译文 + 在图片里的位置
struct OCRLine: Identifiable {
    let id = UUID()
    var original: String
    var translation: String = ""
    var box: CGRect
}

/// 图片翻译：相册选图 / 读剪贴板 → 端侧 OCR → 逐行翻译 → 图上覆盖 + 对照表
struct ImageTranslateView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var engine: SubtitleEngine

    @State private var pickerItem: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var lines: [OCRLine] = []
    @State private var busy = false
    @State private var status = "选一张截图或照片，自动识别并翻成中文"
    @State private var showBilingual = true

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.backdrop

                ScrollView {
                    VStack(spacing: 14) {
                        previewCard
                        actionRow
                        if !lines.isEmpty {
                            resultList
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("图片翻译")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !lines.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            UIPasteboard.general.string = lines
                                .map { $0.translation.isEmpty ? $0.original : $0.translation }
                                .joined(separator: "\n")
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                    }
                }
            }
            .onChange(of: pickerItem) { _, newValue in
                guard let newValue else { return }
                Task { await load(newValue) }
            }
        }
    }

    // MARK: 预览

    private var previewCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card)
            if let image {
                GeometryReader { geo in
                    let fitted = fit(image.size, in: geo.size)
                    ZStack(alignment: .topLeading) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)

                        let originX = (geo.size.width - fitted.width) / 2
                        let originY = (geo.size.height - fitted.height) / 2

                        ForEach(lines) { line in
                            if showBilingual || !line.translation.isEmpty {
                                overlayText(line, fitted: fitted, origin: CGPoint(x: originX, y: originY))
                            }
                        }
                    }
                }
                .padding(6)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Theme.accent.opacity(0.85))
                    Text("还没有选图")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text(status)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            }

            if busy {
                Color.black.opacity(0.35)
                ProgressView()
                    .tint(Theme.accent)
                    .scaleEffect(1.3)
            }
        }
        .frame(minHeight: 220)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }

    private func overlayText(_ line: OCRLine, fitted: CGSize, origin: CGPoint) -> some View {
        let rect = CGRect(x: origin.x + line.box.minX * fitted.width,
                          y: origin.y + line.box.minY * fitted.height,
                          width: line.box.width * fitted.width,
                          height: max(14, line.box.height * fitted.height))
        let text = line.translation.isEmpty ? line.original : line.translation
        return Text(text)
            .font(.system(size: max(8, min(15, rect.height * 0.78)), weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(2)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.72)))
            .frame(width: max(rect.width, 24), alignment: .leading)
            .offset(x: rect.minX, y: rect.minY)
    }

    // MARK: 按钮

    private var actionRow: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                Label("相册选图", systemImage: "photo.on.rectangle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Theme.accent))
            }

            Button {
                pasteFromClipboard()
            } label: {
                Label("读剪贴板", systemImage: "doc.on.clipboard")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Theme.accent.opacity(0.14)))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.accent.opacity(0.4), lineWidth: 1))
            }

            Button {
                showBilingual.toggle()
            } label: {
                Image(systemName: showBilingual ? "character.book.closed" : "character.book.closed.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 46, height: 44)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Theme.card))
            }
        }
    }

    // MARK: 对照表

    private var resultList: some View {
        VStack(spacing: 10) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 6) {
                    Text(line.original)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if line.translation.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView().scaleEffect(0.55).tint(Theme.accent)
                            Text("翻译中…").font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                        }
                    } else {
                        Text(line.translation)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.stroke, lineWidth: 1))
            }
        }
    }

    // MARK: 逻辑

    private func fit(_ size: CGSize, in container: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / size.width, container.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func load(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let ui = UIImage(data: data) else { return }
            await run(ui)
        } catch {
            status = "图片读取失败：\(error.localizedDescription)"
        }
    }

    private func pasteFromClipboard() {
        guard let ui = UIPasteboard.general.image else {
            status = "剪贴板里没有图片，先截个图再来"
            return
        }
        Task { await run(ui) }
    }

    @MainActor
    private func run(_ ui: UIImage) async {
        image = ui
        lines = []
        busy = true
        status = "正在识别文字…"

        let recognized = await recognizeText(in: ui)
        guard !recognized.isEmpty else {
            busy = false
            status = "这张图里没认出文字，换张清楚点的试试"
            return
        }

        lines = recognized
        status = "识别到 \(recognized.count) 行，正在翻译…"

        for index in lines.indices {
            let text = lines[index].original
            if let translated = await engine.translate(text) {
                let clean = translated.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { lines[index].translation = clean }
            }
        }

        busy = false
        status = "完成"
    }

    private func recognizeText(in ui: UIImage) async -> [OCRLine] {
        guard let cg = ui.cgImage else { return [] }

        return await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let observations = request.results as? [VNRecognizedTextObservation] ?? []

                let result: [OCRLine] = observations.compactMap { observation in
                    guard let candidate = observation.topCandidates(1).first else { return nil }
                    let box = observation.boundingBox
                    // Vision 的坐标原点在左下，翻成左上给 SwiftUI 用
                    let rect = CGRect(x: box.minX,
                                      y: 1 - box.maxY,
                                      width: box.width,
                                      height: box.height)
                    return OCRLine(original: candidate.string, box: rect)
                }
                continuation.resume(returning: result)
            }

            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ocrLanguages

            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    private var ocrLanguages: [String] {
        switch settings.sourceLanguageID {
        case "ja-JP": return ["ja-JP", "en-US"]
        case "zh-CN": return ["zh-Hans", "en-US"]
        case "zh-TW": return ["zh-Hant", "en-US"]
        case "ko-KR": return ["ko-KR", "en-US"]
        case "en-US": return ["en-US"]
        case "fr-FR": return ["fr-FR", "en-US"]
        case "de-DE": return ["de-DE", "en-US"]
        case "es-ES": return ["es-ES", "en-US"]
        case "ru-RU": return ["ru-RU", "en-US"]
        case "th-TH": return ["th-TH", "en-US"]
        case "vi-VN": return ["vi-VN", "en-US"]
        case "it-IT": return ["it-IT", "en-US"]
        case "pt-BR": return ["pt-BR", "en-US"]
        default: return ["en-US"]
        }
    }
}
