import SwiftUI

struct SettingsView: View {
    @ObservedObject var log: PlaybackLog

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    List(log.entries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.date, format: .dateTime.month().day().hour().minute().second())
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(entry.message)
                                .textSelection(.enabled)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .overlay {
                        if log.entries.isEmpty {
                            ContentUnavailableView("暂无播放日志", systemImage: "list.bullet.rectangle")
                        }
                    }
                    .navigationTitle("日志")
                } label: {
                    Label("日志", systemImage: "list.bullet.rectangle")
                }
            }
            .navigationTitle("设置")
        }
    }
}
