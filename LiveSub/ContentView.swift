import SwiftUI
import UIKit

/// 全局配色：深色底 + 青蓝色强调，贴近实时字幕类 App 的观感
enum Theme {
    static let accent = Color(red: 0.24, green: 0.78, blue: 0.94)
    static let accentDeep = Color(red: 0.10, green: 0.52, blue: 0.72)
    static let bg = Color(red: 0.04, green: 0.05, blue: 0.07)
    static let card = Color.white.opacity(0.055)
    static let stroke = Color.white.opacity(0.08)
    static let secondaryText = Color.white.opacity(0.55)

    static var backdrop: some View {
        LinearGradient(colors: [Color(red: 0.06, green: 0.08, blue: 0.11), bg, .black],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

struct ContentView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var engine: SubtitleEngine

    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            SubtitleView()
                .tag(0)
                .tabItem { Label("实时字幕", systemImage: "waveform") }

            ImageTranslateView()
                .tag(1)
                .tabItem { Label("图片翻译", systemImage: "text.viewfinder") }

            HistoryView()
                .tag(2)
                .tabItem { Label("记录", systemImage: "clock.arrow.circlepath") }

            SettingsView()
                .tag(3)
                .tabItem { Label("设置", systemImage: "slider.horizontal.3") }
        }
        .tint(Theme.accent)
        // SwiftUI 只允许在这里拿到 TranslationSession，交给 TranslationCenter 复用
        .translationTask(engine.translator.configuration) { session in
            await MainActor.run {
                engine.translator.attach(session)
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .onAppear {
            engine.bind(settings)
            styleTabBar()
        }
        .onChange(of: settings.sourceLanguageID) { _, _ in engine.applyLanguageChange() }
        .onChange(of: settings.targetLanguageID) { _, _ in engine.applyLanguageChange() }
        .onChange(of: settings.audioSource) { _, _ in
            if engine.isRunning { engine.restart() }
        }
        .onChange(of: settings.contextPhrases) { _, _ in
            if engine.isRunning { engine.restart() }
        }
        .onChange(of: engine.isRunning) { wasRunning, running in
            // 停下来就把这一场存进记录
            if wasRunning, !running { HistoryStore.shared.capture(from: engine, settings: settings) }
        }
    }

    private func styleTabBar() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)
        appearance.shadowColor = UIColor.white.withAlphaComponent(0.08)
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }
}
