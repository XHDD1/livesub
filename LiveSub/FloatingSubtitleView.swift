import SwiftUI
import UIKit

/// 悬浮字幕窗：可拖动、双指缩放、调透明度 / 字号 / 行数，位置和大小都会记住
struct FloatingSubtitleWindow: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var engine: SubtitleEngine

    @State private var center: CGPoint?
    @State private var dragStart: CGPoint?
    @State private var containerSize: CGSize = .zero
    @State private var scale: CGFloat = 1
    @State private var controlsVisible = false

    private var width: CGFloat { CGFloat(settings.floatingWidth) * scale }
    private var fontSize: CGFloat { CGFloat(settings.floatingFontSize) * scale }

    var body: some View {
        GeometryReader { proxy in
            card
                .frame(width: width)
                .position(resolvedCenter(in: proxy.size))
                .gesture(magnify)
                .onAppear { containerSize = proxy.size }
                .onChange(of: proxy.size) { _, newValue in containerSize = newValue }
        }
    }

    // MARK: - 卡片

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            subtitleContent
                .contentShape(Rectangle())
                .gesture(dragGesture)
                .onTapGesture(count: 2) {
                    // 双击：原文 / 纯译文之间切换，看片时随手就能藏原文
                    withAnimation(.easeOut(duration: 0.15)) {
                        settings.floatingBilingual.toggle()
                    }
                }
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.15)) { controlsVisible.toggle() }
                }

            if controlsVisible {
                controlBar
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(settings.floatingOpacity))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 14, y: 5)
        .opacity(engine.dimmed ? (settings.autoFadeHides ? 0 : 0.18) : 1)
        .animation(.easeInOut(duration: 0.7), value: engine.dimmed)
    }

    private var subtitleContent: some View {
        VStack(alignment: .leading, spacing: 5) {
            // 之前几句：小字、暗色，各留一行
            ForEach(historyLines) { line in
                VStack(alignment: .leading, spacing: 1) {
                    if settings.floatingBilingual {
                        Text(line.original)
                            .font(.system(size: fontSize * 0.55))
                            .foregroundStyle(.white.opacity(0.38))
                            .lineLimit(1)
                    }
                    Text(line.translation.isEmpty ? line.original : line.translation)
                        .font(.system(size: fontSize * 0.72, weight: .regular))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            // 当前这句：大字号、高亮
            if !engine.partialOriginal.isEmpty {
                liveBlock(original: engine.partialOriginal,
                          translation: engine.partialTranslation,
                          isDraft: true)
            } else if let last = engine.lines.last {
                liveBlock(original: last.original,
                          translation: last.translation.isEmpty ? (last.isTranslating ? "…" : "") : last.translation,
                          isDraft: last.isTranslating)
            } else {
                Text("等待字幕…")
                    .font(.system(size: fontSize * 0.8))
                    .foregroundStyle(.white.opacity(0.3))
                    .padding(.vertical, 4)
            }
        }
    }

    private func liveBlock(original: String, translation: String, isDraft: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if settings.floatingBilingual {
                Text(original)
                    .font(.system(size: fontSize * 0.62, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isDraft || !settings.typewriterEffect {
                Text(liveText(original: original, translation: translation))
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(settings.floatingBilingual ? Theme.accent : .white)
                    .lineLimit(3)
                    .opacity(isDraft ? 0.75 : 1)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // 定稿那句用电影字幕式扫出，正在说的那句保持跟手、不做动画（否则每 0.2 秒重播会闪）
                RevealingText(text: liveText(original: original, translation: translation),
                              font: .system(size: fontSize, weight: .semibold),
                              color: settings.floatingBilingual ? Theme.accent : .white,
                              lineLimit: 3)
                    .id(liveText(original: original, translation: translation))
            }
        }
    }

    private func liveText(original: String, translation: String) -> String {
        translation.isEmpty ? original : translation
    }

    private var historyLines: [SubtitleLine] {
        let count = max(0, settings.floatingLines - 1)
        guard count > 0 else { return [] }
        var pool = engine.lines
        // 当前没有半句在说的时候，最后整句已经在「当前」位置显示，历史里就不重复
        if engine.partialOriginal.isEmpty, !pool.isEmpty { pool.removeLast() }
        return Array(pool.suffix(count))
    }

    // MARK: - 控制条

    private var controlBar: some View {
        VStack(spacing: 6) {
            Divider().overlay(Color.white.opacity(0.12))

            HStack(spacing: 6) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.55))
                Slider(value: $settings.floatingOpacity, in: 0.2...1.0)
                    .controlSize(.mini)
                    .frame(maxWidth: .infinity)
            }

            HStack(spacing: 8) {
                compactButton("textformat.size.smaller") { bumpFont(-2) }
                compactButton("textformat.size.larger") { bumpFont(2) }
                compactButton(settings.floatingBilingual ? "character.book.closed.fill" : "textformat") {
                    settings.floatingBilingual.toggle()
                }
                compactButton("line.3.horizontal.decrease") { cycleLines() }
                compactButton("arrow.counterclockwise") { settings.resetFloatingFrame() }
                Spacer(minLength: 0)
                compactButton("xmark") {
                    withAnimation { settings.floatingEnabled = false }
                }
            }
        }
    }

    private func compactButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    private func bumpFont(_ delta: Double) {
        settings.floatingFontSize = min(48, max(14, settings.floatingFontSize + delta))
    }

    private func cycleLines() {
        let next = settings.floatingLines == 1 ? 2 : (settings.floatingLines == 2 ? 3 : 1)
        settings.floatingLines = next
    }

    // MARK: - 位置与手势

    private func resolvedCenter(in size: CGSize) -> CGPoint {
        if let center { return clamped(center, in: size) }
        let stored = CGPoint(x: settings.floatingX, y: settings.floatingY)
        if stored.x > 1, stored.y > 1 {
            return clamped(stored, in: size)
        }
        return CGPoint(x: size.width * 0.5, y: size.height * 0.26)
    }

    private func clamped(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let halfWidth = max(width, 120) / 2 + 6
        let x = min(max(point.x, halfWidth), max(halfWidth, size.width - halfWidth))
        let y = min(max(point.y, 92), max(92, size.height - 150))
        return CGPoint(x: x, y: y)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let start = dragStart ?? resolvedCenter(in: containerSize)
                if dragStart == nil { dragStart = start }
                center = CGPoint(x: start.x + value.translation.width,
                                 y: start.y + value.translation.height)
            }
            .onEnded { _ in
                dragStart = nil
                if let center {
                    settings.floatingX = Double(center.x)
                    settings.floatingY = Double(center.y)
                }
            }
    }

    private var magnify: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                scale = min(max(value, 0.65), 2.6)
            }
            .onEnded { value in
                let factor = min(max(value, 0.65), 2.6)
                settings.floatingWidth = min(520, max(170, settings.floatingWidth * Double(factor)))
                settings.floatingFontSize = min(48, max(14, settings.floatingFontSize * Double(factor)))
                scale = 1
            }
    }
}
