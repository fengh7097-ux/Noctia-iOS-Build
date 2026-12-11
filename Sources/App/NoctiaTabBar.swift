import SwiftUI

enum NoctiaTab: CaseIterable, Identifiable {
    case home, sources, television, settings, search

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "首页"
        case .sources: "文件源"
        case .television: "TV"
        case .settings: "设置"
        case .search: "搜索"
        }
    }

    var icon: String {
        switch self {
        case .home: "play.rectangle.fill"
        case .sources: "folder.fill"
        case .television: "tv"
        case .settings: "gearshape.fill"
        case .search: "magnifyingglass"
        }
    }
}

struct NoctiaTabBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tab: NoctiaTab
    let collapsed: Bool
    let select: (NoctiaTab) -> Void

    var body: some View {
        Group {
            if collapsed {
                HStack {
                    circle(.home, accessibilityHint: "展开导航并留在首页")
                    Spacer()
                    circle(.search, accessibilityHint: "展开导航并进入搜索")
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                .transition(.scale(scale: 0.84).combined(with: .opacity))
            } else {
                HStack(spacing: 0) {
                    ForEach(NoctiaTab.allCases) { item in
                        tabButton(item)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 64)
                .modifier(DockGlass(shape: Capsule(), interactive: false))
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: collapsed)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
    }

    private func circle(_ item: NoctiaTab, accessibilityHint: String) -> some View {
        Button {
            select(item)
        } label: {
            Image(systemName: item.icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(DockGlass(shape: Circle(), interactive: true))
        .accessibilityLabel(item.title)
        .accessibilityHint(accessibilityHint)
    }

    private func tabButton(_ item: NoctiaTab) -> some View {
        Button {
            select(item)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .font(.system(size: 21, weight: .semibold))
                Text(item.title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(tab == item ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background {
                if tab == item {
                    Capsule().fill(Color.primary.opacity(0.09))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == item ? .isSelected : [])
    }
}

private struct DockGlass<Outline: InsettableShape>: ViewModifier {
    let shape: Outline
    let interactive: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.65).allowsHitTesting(false) }
        }
    }
}
