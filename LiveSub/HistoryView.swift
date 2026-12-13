import SwiftUI
import UIKit

// MARK: - 记录数据

struct TranscriptSession: Identifiable, Codable {
    var id: UUID = UUID()
    var date: Date = Date()
    var sourceTitle: String
    var targetTitle: String
    var text: String

    var preview: String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > 46 ? String(flat.prefix(46)) + "…" : flat
    }

    var lineCount: Int {
        text.split(separator: "\n").filter { !$0.isEmpty }.count
    }

    var title: String { "\(sourceTitle) → \(targetTitle)" }
}

final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var sessions: [TranscriptSession] = []

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("livesub-history.json")
    }

    private init() { load() }

    /// 一场结束后调用：把这次的字幕整体存下来（读取的是主线程上的引擎状态）
    @MainActor
    func capture(from engine: SubtitleEngine, settings: AppSettings) {
        let text = engine.plainTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let session = TranscriptSession(sourceTitle: settings.sourceLanguage.title,
                                        targetTitle: settings.targetLanguage.title,
                                        text: text)
        sessions.insert(session, at: 0)
        if sessions.count > 200 { sessions.removeLast(sessions.count - 200) }
        save()
    }

    func delete(_ session: TranscriptSession) {
        sessions.removeAll { $0.id == session.id }
        save()
    }

    func clear() {
        sessions.removeAll()
        save()
    }

    /// 生成 SRT，供分享导出
    func srtURL(for session: TranscriptSession) -> URL? {
        let rows = session.text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        var output = ""
        for (index, row) in rows.enumerated() {
            let start = secondsToStamp(Double(index) * 3.0)
            let end = secondsToStamp(Double(index) * 3.0 + 2.8)
            output += "\(index + 1)\n\(start) --> \(end)\n\(row)\n\n"
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LiveSub-\(Int(session.date.timeIntervalSince1970)).srt")
        do {
            try output.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private func secondsToStamp(_ value: Double) -> String {
        let total = Int(value)
        return String(format: "%02d:%02d:%02d,000", total / 3600, (total % 3600) / 60, total % 60)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([TranscriptSession].self, from: data) else { return }
        sessions = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - 记录列表

struct HistoryView: View {
    @ObservedObject private var store = HistoryStore.shared
    @State private var detail: TranscriptSession?
    @State private var showClear = false

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.backdrop

                if store.sessions.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(store.sessions) { session in
                                Button {
                                    detail = session
                                } label: {
                                    card(session)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("字幕记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !store.sessions.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空") { showClear = true }
                            .foregroundStyle(.red)
                    }
                }
            }
            .confirmationDialog("清空全部记录？", isPresented: $showClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { store.clear() }
                Button("取消", role: .cancel) {}
            }
            .sheet(item: $detail) { session in
                SessionDetailView(session: session)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "text.bubble")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.accent.opacity(0.8))
            Text("还没有字幕记录")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Text("每次停止听译后，这一场的双语字幕会自动存到这里，可随时复制或导出 SRT。")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }

    private func card(_ session: TranscriptSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(session.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Spacer()
                Text(Self.formatter.string(from: session.date))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }

            Text(session.preview)
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(3)
                .multilineTextAlignment(.leading)

            Text("\(session.lineCount) 条")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }
}

// MARK: - 单场详情

struct SessionDetailView: View {
    let session: TranscriptSession

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = HistoryStore.shared
    @State private var copied = false
    @State private var showDelete = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.backdrop
                ScrollView {
                    Text(session.text)
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineSpacing(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                }
            }
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = session.text
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    if let url = store.srtURL(for: session) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                    Button {
                        showDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .foregroundStyle(.red)
                }
            }
            .confirmationDialog("删除这条记录？", isPresented: $showDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    store.delete(session)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }
}
