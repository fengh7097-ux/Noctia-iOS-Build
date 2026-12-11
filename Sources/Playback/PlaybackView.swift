import AetherEngine
import Foundation
import SwiftUI

@MainActor
struct PlaybackView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var session: PlaybackSession
    @State private var showsQuality = false
    @AccessibilityFocusState(for: .voiceOver) private var qualityFocus: PlaybackQualityFocus?

    private let title: String

    init(video: CloudVideo, log: PlaybackLog) {
        title = video.title
        _session = StateObject(wrappedValue: PlaybackSession(video: video, log: log))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let engine = session.engine {
                AetherPlayerSurface(engine: engine)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            chromeBackground
            chrome
                .accessibilityHidden(showsQuality)
                .allowsHitTesting(!showsQuality)
        }
        .overlay {
            if showsQuality {
                PlaybackQualityOverlay(session: session, focus: $qualityFocus, close: closeQuality)
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .tint(Color(red: 0.49, green: 0.91, blue: 0.46))
        .onAppear { session.start() }
        .onDisappear { session.close() }
    }

    private var chrome: some View {
        VStack(spacing: 10) {
            header
            Spacer(minLength: 0)
            status
            Spacer(minLength: 0)
            footer
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var footer: some View {
        if let engine = session.engine {
            PlaybackControls(engine: engine, session: session, qualityButton: qualityButton)
        } else {
            HStack {
                if let notice = session.notice {
                    Text(notice).font(.caption).foregroundStyle(.white)
                }
                Spacer(minLength: 8)
                qualityButton
            }
        }
    }

    private var qualityButton: PlaybackQualityButton {
        PlaybackQualityButton(title: session.qualityTitle, focus: $qualityFocus) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { showsQuality = true }
        }
    }

    private func closeQuality() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { showsQuality = false }
        qualityFocus = .trigger
    }

    private var chromeBackground: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 96)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                .frame(height: 144)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                session.close()
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.62), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭播放")

            Text(title)
                .font(.headline)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var status: some View {
        if let problem = session.problem {
            VStack(spacing: 12) {
                Text(problem)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                Button("重试") { session.retry() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(18)
            .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
        } else if let message = session.activity {
            loading(message)
        } else if session.report.frame == .waiting, session.report.route != .audio {
            loading("正在等待首帧")
        }
    }

    private func loading(_ message: String) -> some View {
        ProgressView(message)
            .foregroundStyle(.white)
            .padding(12)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
    }
}

@MainActor
private struct PlaybackControls: View {
    @ObservedObject var engine: AetherEngine
    @ObservedObject var session: PlaybackSession
    let qualityButton: PlaybackQualityButton

    private var controlsAvailable: Bool {
        session.activity == nil && session.problem == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let notice = session.notice {
                Text(notice).font(.caption).lineLimit(2)
            }
            PlaybackTimeline(clock: engine.clock, duration: engine.duration, canSeek: canSeek,
                             transportButton: transportButton, qualityButton: qualityButton, onSeek: session.seek(to:))
        }
        .foregroundStyle(.white)
    }

    private var canSeek: Bool {
        controlsAvailable && engine.canSeek && !engine.isSeeking && engine.state != .ended
    }

    private var transportButton: PlaybackTransportButton {
        PlaybackTransportButton(engine: engine, enabled: controlsAvailable) {
            session.togglePlayback()
        }
    }
}

@MainActor
private struct PlaybackTransportButton: View {
    @ObservedObject var engine: AetherEngine
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .disabled(!enabled || engine.state == .loading || engine.state == .idle)
    }

    private var title: String {
        switch engine.state {
        case .playing: "暂停"
        case .ended: "重新播放"
        default: "播放"
        }
    }

    private var icon: String {
        switch engine.state {
        case .playing: "pause.fill"
        case .ended: "arrow.counterclockwise"
        default: "play.fill"
        }
    }
}

@MainActor
private struct PlaybackTimeline: View {
    @ObservedObject var clock: PlaybackClock
    let duration: Double
    let canSeek: Bool
    let transportButton: PlaybackTransportButton
    let qualityButton: PlaybackQualityButton
    let onSeek: (Double) -> Void

    @State private var scrubbing = false
    @State private var scrubPosition = 0.0

    var body: some View {
        VStack(spacing: 0) {
            Slider(value: position, in: 0...upperLimit, onEditingChanged: editingChanged)
                .disabled(!canSeek || !hasDuration)
                .accessibilityLabel("播放进度")
            controlRow
        }
    }

    private var controlRow: some View {
        HStack(spacing: 10) {
            transportButton
            timestamps
            Spacer(minLength: 8)
            qualityButton
        }
    }

    private var timestamps: some View {
        let current = timestamp(displayedPosition)
        let total = hasDuration ? timestamp(duration) : "--:--"
        return Text("\(current) / \(total)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.88))
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }

    private var hasDuration: Bool { duration.isFinite && duration > 0 }
    private var upperLimit: Double { hasDuration ? duration : 1 }
    private var displayedPosition: Double { scrubbing ? scrubPosition : clock.currentTime }

    private var position: Binding<Double> {
        Binding {
            clamped(displayedPosition)
        } set: { value in
            scrubPosition = clamped(value)
            if !scrubbing, canSeek { onSeek(scrubPosition) }
        }
    }

    private func editingChanged(_ editing: Bool) {
        if editing {
            scrubPosition = clamped(clock.currentTime)
            scrubbing = true
        } else if scrubbing {
            scrubbing = false
            if canSeek { onSeek(scrubPosition) }
        }
    }

    private func clamped(_ value: Double) -> Double {
        value.isFinite ? min(max(0, value), upperLimit) : 0
    }

    private func timestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, (0..<Double(Int32.max)).contains(seconds) else { return "--:--" }
        let total = Int(seconds)
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
