import SwiftUI

enum PlaybackQualityFocus: Hashable {
    case trigger, heading
}

@MainActor
struct PlaybackQualityButton: View {
    let title: String
    let focus: AccessibilityFocusState<PlaybackQualityFocus?>.Binding
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.35))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel("画质")
        .accessibilityValue(title)
        .accessibilityFocused(focus, equals: .trigger)
    }
}

@MainActor
struct PlaybackQualityOverlay: View {
    @ObservedObject var session: PlaybackSession
    let focus: AccessibilityFocusState<PlaybackQualityFocus?>.Binding
    let close: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let sidePanel = size.width >= 540 && size.width > size.height
            let width = sidePanel ? min(320, max(248, size.width * 0.36)) : min(440, max(0, size.width - 28))
            let height = sidePanel ? max(0, size.height - 82) : min(460, size.height * 0.72)

            ZStack {
                backdrop
                PlaybackQualityPanel(session: session, focus: focus, close: close, maxHeight: height)
                    .frame(width: width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: sidePanel ? .topTrailing : .bottom)
                    .padding(.horizontal, 14)
                    .padding(sidePanel ? .top : .bottom, 8)
            }
        }
        .onAppear { session.checkOtherVersions() }
    }

    private var backdrop: some View {
        Color.black.opacity(0.22)
            .ignoresSafeArea()
            .onTapGesture(perform: close)
            .accessibilityHidden(true)
    }
}

@MainActor
private struct PlaybackQualityPanel: View {
    @ObservedObject var session: PlaybackSession
    let focus: AccessibilityFocusState<PlaybackQualityFocus?>.Binding
    let close: () -> Void
    let maxHeight: CGFloat

    private let shape = RoundedRectangle(cornerRadius: 20)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            fittedChoices
        }
        .frame(maxHeight: maxHeight, alignment: .top)
        .background(Color(red: 0.04, green: 0.06, blue: 0.09).opacity(0.93), in: shape)
        .background(.regularMaterial, in: shape)
        .overlay { shape.strokeBorder(.white.opacity(0.08)).allowsHitTesting(false) }
        .clipShape(shape)
        .contentShape(shape)
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { close() }
        .onAppear { focus.wrappedValue = .heading }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("画质")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(focus, equals: .heading)
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭画质面板")
        }
        .padding(.leading, 18)
        .padding(.trailing, 5)
        .padding(.top, 4)
        .layoutPriority(1)
    }

    private var fittedChoices: some View {
        ViewThatFits(in: .vertical) {
            choices
            ScrollView {
                choices
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !session.versions.isEmpty {
                versions
                Divider().overlay(.white.opacity(0.1))
            }
            modes
            feedback
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }

    private var versions: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeading("片源版本")
            ForEach(session.versions) { version in
                PlaybackQualityRow(title: version.title, selected: session.activeVersionID == version.id,
                                   enabled: session.canSwitchVersion) {
                    session.switchVersion(to: version.id)
                }
            }
            if session.versionStatus == .checking {
                ProgressView("正在查找同片版本…")
                    .font(.caption)
                    .tint(.white)
                    .padding(.vertical, 5)
            } else if session.versionStatus == .failed {
                Button("重试查找版本", action: session.checkOtherVersions)
                    .font(.caption)
                    .padding(.vertical, 5)
            }
        }
    }

    private var modes: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeading("播放模式")
            if session.availableModes.isEmpty {
                let title = session.qualityTitle == "画质" ? "待识别" : session.qualityTitle
                PlaybackQualityRow(title: title, selected: title != "待识别", enabled: true, action: nil)
            } else {
                ForEach(session.availableModes, id: \.self) { mode in
                    PlaybackQualityRow(title: mode.title, selected: session.currentMode == mode,
                                       enabled: session.canSwitchMode) {
                        session.switchMode(to: mode)
                    }
                }
                if session.currentMode == nil, session.qualityTitle != "画质" {
                    Text("当前输出 · \(session.qualityTitle)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
        }
    }

    @ViewBuilder
    private var feedback: some View {
        if let activity = session.activity {
            ProgressView(activity)
                .font(.caption)
                .tint(.white)
        } else if let message = session.notice ?? session.problem ?? session.report.fallback?.rawValue {
            Text(message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(0.68))
            .accessibilityAddTraits(.isHeader)
    }
}

@MainActor
private struct PlaybackQualityRow: View {
    let title: String
    let selected: Bool
    let enabled: Bool
    let action: (() -> Void)?

    var body: some View {
        if let action, !selected {
            Button(action: action) { label }
                .buttonStyle(.plain)
                .disabled(!enabled)
        } else {
            label
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private var label: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.body)
                .lineLimit(2)
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.white.opacity(selected || enabled ? 1 : 0.63))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
