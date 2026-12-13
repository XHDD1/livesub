import SwiftUI

// MARK: - 主界面（实时字幕）

struct SubtitleView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var engine: SubtitleEngine

    @ObservedObject private var pip = PiPSubtitleController.shared

    @State private var showLanguagePicker = false
    @State private var showClearConfirm = false
    @State private var toast: String?
    @State private var didAutoStart = false

    private var translationSize: CGFloat { min(max(CGFloat(settings.fontSize), 18), 28) }

    var body: some View {
        ZStack {
            Theme.backdrop

            VStack(spacing: 0) {
                header
                modeRow

                if let message = engine.errorMessage {
                    errorBanner(message)
                }

                captionArea
                bottomBar
            }

            // 画中画的源视图必须真的在窗口里且可见（全透明但 alpha=1），
            // 所以放在左上角做成 8×8，绝不能再用 opacity 藏起来
            PiPPreviewView(view: pip.hostView)
                .frame(width: 8, height: 8)
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if settings.floatingEnabled, !engine.lines.isEmpty {
                FloatingSubtitleWindow()
            }

            if let toast {
                toastView(toast)
            }
        }
        .sheet(isPresented: $showLanguagePicker) {
            LanguagePickerSheet()
        }
        .onAppear {
            // 打开 App 就自动开始听，用户只需要点开迅雷放片子
            guard !didAutoStart else { return }
            didAutoStart = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard !engine.isRunning else { return }
                startListening()
            }
        }
        .onChange(of: engine.pipContent) { _, content in
            PiPSubtitleController.shared.update(original: content.original,
                                                translation: content.translation)
        }
        .onChange(of: settings.floatingLines) { _, _ in applyPiPStyle() }
        .onChange(of: settings.floatingFontSize) { _, _ in applyPiPStyle() }
        .onChange(of: settings.floatingBilingual) { _, _ in applyPiPStyle() }
        .confirmationDialog("清空当前字幕？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空", role: .destructive) { engine.clear() }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                showLanguagePicker = true
            } label: {
                HStack(spacing: 8) {
                    Text(settings.sourceLanguage.title)
                        .foregroundStyle(.white)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.accent)
                    Text(settings.targetLanguage.title)
                        .foregroundStyle(Theme.accent)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                }
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Capsule().fill(Theme.card))
                .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            if !engine.lines.isEmpty {
                ShareLink(item: engine.plainTranscript) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Theme.card))
                        .overlay(Circle().stroke(Theme.stroke, lineWidth: 1))
                }
            }
            iconButton(pip.isActive ? "pip.fill" : "pip") { togglePiP() }
            iconButton("trash") { showClearConfirm = true }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    private func iconButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Theme.card))
                .overlay(Circle().stroke(Theme.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: 音源与状态

    private var modeRow: some View {
        HStack(spacing: 8) {
            ForEach(AudioSourceKind.allCases) { kind in
                let selected = settings.audioSource == kind
                Button {
                    settings.audioSource = kind
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: kind == .system ? "rectangle.on.rectangle" : "mic.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(kind.title)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(selected ? Theme.accent : Color.white.opacity(0.62))
                    .background(Capsule().fill(selected ? Theme.accent.opacity(0.18) : Color.white.opacity(0.05)))
                    .overlay(Capsule().stroke(selected ? Theme.accent.opacity(0.55) : Theme.stroke, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Circle()
                    .fill(engine.isRunning ? Color.green : Color.white.opacity(0.28))
                    .frame(width: 6, height: 6)
                Text(engine.isRunning ? "正在听译" : "未开始")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.orange)
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.28), lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    // MARK: 字幕区

    private var captionArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if engine.lines.isEmpty, engine.partialOriginal.isEmpty, engine.partialTranslation.isEmpty {
                        placeholder
                    }

                    ForEach(engine.lines.indices, id: \.self) { index in
                        CaptionCard(line: engine.lines[index],
                                    isLatest: index == engine.lines.count - 1,
                                    showOriginal: settings.showOriginal,
                                    size: translationSize)
                            .id(engine.lines[index].id)
                    }

                    if !engine.partialOriginal.isEmpty || !engine.partialTranslation.isEmpty {
                        PartialCard(original: engine.partialOriginal,
                                    translation: engine.partialTranslation,
                                    showOriginal: settings.showOriginal,
                                    size: translationSize)
                            .id("partial")
                    }

                    Color.clear.frame(height: 6).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 6)
            }
            .scrollIndicators(.hidden)
            .onChange(of: engine.lines.count) { _, _ in
                withAnimation(.easeOut(duration: 0.22)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: engine.partialOriginal) { old, new in
                guard old.isEmpty, !new.isEmpty else { return }
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "captions.bubble")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Theme.accent)
                Text(settings.sourceLanguage.title + " → " + settings.targetLanguage.title + " · 双语实时字幕")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }

            VStack(alignment: .leading, spacing: 12) {
                step(1, "点下方圆形按钮，开始听译")
                step(2, "下拉控制中心，长按「录屏」，选 LiveSub 开始广播")
                step(3, "回到迅雷或任意视频 App 播放，字幕会自动出现")
            }

            Text("抓系统声音不会打断视频播放，戴耳机也能用；不想开广播就切到「麦克风」，把手机放近外放。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.accent)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.accent.opacity(0.16)))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 底部控制

    private var bottomBar: some View {
        VStack(spacing: 10) {
            levelBar
            statusLine

            Button {
                toggle()
            } label: {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: engine.isRunning ? [Color(red: 0.95, green: 0.35, blue: 0.35), Color(red: 0.78, green: 0.16, blue: 0.24)] : [Theme.accent, Theme.accentDeep],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 74, height: 74)
                        .shadow(color: (engine.isRunning ? Color.red : Theme.accent).opacity(0.35), radius: 16, y: 6)
                    Image(systemName: engine.isRunning ? "stop.fill" : "waveform")
                        .font(.system(size: 27, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.82))
                }
            }
            .buttonStyle(.plain)
            .scaleEffect(engine.isRunning && engine.level > 0.55 ? 1.04 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: engine.level)

            Text(hint)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
                .frame(height: 32, alignment: .top)
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var statusLine: some View {
        Text(engine.statusText.isEmpty ? " " : engine.statusText)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(engine.statusText.contains("报错") || engine.statusText.contains("没装")
                             ? Color.orange.opacity(0.9) : Color.white.opacity(0.42))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 24)
    }

    private var levelBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule()
                    .fill(LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, geo.size.width * CGFloat(min(max(engine.level, 0), 1))))
                    .animation(.easeOut(duration: 0.1), value: engine.level)
            }
        }
        .frame(height: 5)
        .padding(.horizontal, 70)
    }

    private var hint: String {
        if !engine.isRunning {
            return settings.audioSource == .system
                ? "开始后在控制中心长按录屏，选 LiveSub 广播，再回来放视频"
                : "麦克风模式：手机靠近声源，外放音量调大一些"
        }
        if settings.audioSource == .system, !AudioPipe.isBroadcastActive {
            return "还没接到系统声音，请到控制中心开始广播"
        }
        return "在听，字幕会一句一句落下来"
    }

    // MARK: 行为

    private func toggle() {
        if engine.isRunning {
            engine.stop()
            if pip.isActive { pip.stop() }
        } else {
            startListening()
        }
    }

    /// 开始听 + 自动把画中画字幕条浮出来（跨 App 只能靠画中画）
    private func startListening() {
        engine.start()
        guard settings.pipEnabled, pip.supported else { return }
        applyPiPStyle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard settings.pipEnabled else { return }
            PiPSubtitleController.shared.update(original: engine.pipContent.original,
                                                translation: engine.pipContent.translation)
            PiPSubtitleController.shared.start()
        }
    }

    /// 字号 / 行数 / 双语 → 画中画画面尺寸
    private func applyPiPStyle() {
        let scale = CGFloat(settings.floatingFontSize / 24)
        PiPSubtitleController.shared.configure(lines: settings.floatingLines,
                                               fontScale: scale,
                                               bilingual: settings.floatingBilingual)
        PiPSubtitleController.shared.update(original: engine.pipContent.original,
                                            translation: engine.pipContent.translation)
    }

    private func togglePiP() {
        guard pip.supported else {
            show("这台设备不支持画中画")
            return
        }
        if pip.isActive {
            pip.stop()
            settings.pipEnabled = false
            show("已关闭画中画")
        } else {
            PiPSubtitleController.shared.update(original: engine.pipContent.original,
                                                translation: engine.pipContent.translation)
            pip.start()
            settings.pipEnabled = true
            show("画中画已开启，可切到别的 App 叠加字幕")
        }
    }

    private func show(_ message: String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if toast == message { toast = nil }
        }
    }

    private func toastView(_ message: String) -> some View {
        VStack {
            Spacer()
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.black.opacity(0.75)))
                .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
                .padding(.bottom, 190)
        }
        .transition(.opacity)
    }
}

// MARK: - 字幕卡片

struct CaptionCard: View {
    let line: SubtitleLine
    let isLatest: Bool
    let showOriginal: Bool
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if showOriginal, !line.original.isEmpty {
                Text(line.original)
                    .font(.system(size: max(12, size * 0.56)))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if line.isTranslating, line.translation.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.55).tint(Theme.accent)
                    Text("翻译中…")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(height: 22)
            } else {
                Text(line.translation.isEmpty ? line.original : line.translation)
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(line.failed ? Color.white.opacity(0.6) : .white)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(isLatest ? Color.white.opacity(0.085) : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(isLatest ? Theme.accent.opacity(0.32) : Theme.stroke, lineWidth: 1))
    }
}

struct PartialCard: View {
    let original: String
    let translation: String
    let showOriginal: Bool
    let size: CGFloat

    @State private var blink = true

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if showOriginal, !original.isEmpty {
                Text(original)
                    .font(.system(size: max(12, size * 0.56)))
                    .foregroundStyle(Theme.secondaryText.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 4) {
                Text(translation.isEmpty ? "…" : translation)
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(.white.opacity(translation.isEmpty ? 0.5 : 0.94))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if !translation.isEmpty {
                    Rectangle()
                        .fill(Theme.accent)
                        .frame(width: 2, height: size * 0.9)
                        .opacity(blink ? 1 : 0.15)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Theme.accent.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Theme.accent.opacity(0.3), lineWidth: 1))
        .onAppear {
            withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) { blink = false }
        }
    }
}

// MARK: - 语言选择

struct LanguagePickerSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.backdrop
                List {
                    Section {
                        ForEach(SubtitleLanguage.all) { language in
                            row(language, selected: settings.sourceLanguageID == language.id) {
                                settings.sourceLanguageID = language.id
                            }
                        }
                    } header: {
                        Text("听什么语言")
                    }

                    Section {
                        ForEach(SubtitleLanguage.all) { language in
                            row(language, selected: settings.targetLanguageID == language.id) {
                                settings.targetLanguageID = language.id
                            }
                        }
                    } header: {
                        Text("翻成什么语言")
                    }

                    Section {
                        Button {
                            let source = settings.sourceLanguageID
                            settings.sourceLanguageID = settings.targetLanguageID
                            settings.targetLanguageID = source
                        } label: {
                            HStack {
                                Image(systemName: "arrow.left.arrow.right")
                                Text("对调语言")
                            }
                            .foregroundStyle(Theme.accent)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("语言")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func row(_ language: SubtitleLanguage, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(language.title)
                    .foregroundStyle(.white.opacity(0.9))
                Text(language.short)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        .listRowBackground(Color.white.opacity(0.05))
    }
}

// MARK: - 逐字扫出（悬浮窗用）

struct RevealingText: View {
    let text: String
    let font: Font
    let color: Color
    var lineLimit: Int = 3

    @State private var visible = 0
    @State private var task: Task<Void, Never>?

    var body: some View {
        Text(String(text.prefix(visible)))
            .font(font)
            .foregroundStyle(color)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .onAppear { start() }
            .onChange(of: text) { _, _ in start() }
            .onDisappear { task?.cancel() }
    }

    private func start() {
        task?.cancel()
        visible = 0
        let total = text.count
        guard total > 0 else { return }
        task = Task { @MainActor in
            var index = 0
            while index < total {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 16_000_000)
                index += 1
                visible = index
            }
        }
    }
}
