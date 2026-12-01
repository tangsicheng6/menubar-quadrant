import SwiftUI
import QuadrantCore

/// 日程页（含顶部快速录入框）里所有可输入的框。整页只有一个 `@FocusState<EntryField?>`
/// （在 `RootView`），各输入框用 `.focused($focus, equals:)` 绑定——焦点去哪只有这一个来源。
/// 表单里的数字框 / 「第一步」框不在这里：它们拿焦点时这个值是 nil。
enum EntryField: Hashable {
    case quickEntry
    case group(Quadrant?)       // 日程页某个分组底部的「＋ 加一件事…」（未归类为 nil）
    case projectName            // 内联表单的名称框
    case taskTitle(UUID)        // 任务行内编辑的标题框
    case taskSlot(UUID)         // 任务行内编辑的时间段框
}

struct RootView: View {
    @ObservedObject var state: AppState
    @FocusState private var focus: EntryField?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                tabButton("日程", .schedule)
                tabButton("象限", .quadrant)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            Divider()

            QuickEntryView(state: state, focus: $focus)
            Divider()

            // 提示条（改日期落到筛选之外 / 删除 / 跳过后可撤销），几秒后自动消失。
            // 不是输入框：不加 FocusState，出现、消失、点「撤销」都不动焦点。
            // 「撤销」是普通按钮，刻意不绑 ⌘Z（⌘Z 已经通过主菜单留给输入框的文字撤销）。
            if let notice = state.notice {
                HStack(spacing: 8) {
                    Text(notice)
                        .font(.system(size: Typography.subtitle))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if state.noticeUndo != nil {
                        Button("撤销") { state.undoRemoval() }
                            .buttonStyle(.plain)
                            .font(.system(size: Typography.subtitle, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.12))
                .onHover { state.setNoticeHovering($0) }
                Divider()
            }

            Group {
                switch state.tab {
                case .schedule: ScheduleView(state: state, focus: $focus)
                case .quadrant: QuadrantGridView(state: state)
                }
            }
        }
        .frame(width: 380)
        // 唤出面板（⌥Space / 点图标）、收起内联表单，都通过 `focusEntryToken` 请求聚焦快速录入框。
        // 面板常驻，`onAppear` 只跑一次，所以靠计数器的变化来触发。
        .onChange(of: state.focusEntryToken) { _, _ in
            if focus == .quickEntry {
                state.quickEntryDidTakeFocus()      // 本来就在：值不变就不会触发下面的 onChange
            } else {
                focus = .quickEntry
            }
        }
        // 焦点真正落到快速录入框之后才通知 AppState——等着收起的表单这时才移除（见 closeProjectForm）
        .onChange(of: focus) { _, new in
            if new == .quickEntry { state.quickEntryDidTakeFocus() }
        }
    }

    func tabButton(_ title: String, _ t: Tab) -> some View {
        Text(title)
            .font(.system(size: Typography.tab, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(state.tab == t ? Color.gray.opacity(0.3) : .clear)
            .cornerRadius(5)
            .onTapGesture { state.requestTab(t) }
    }
}
