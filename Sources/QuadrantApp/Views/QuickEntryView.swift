import SwiftUI

/// 常驻的快速录入框——面板顶部、标签栏下方，跟 Reminders 一样点一下就能打字。
/// 两个入口（全局快捷键 `⌥Space` / 点菜单栏图标）都通向这一个输入框，区别只在于
/// 是否自动聚焦；这里两种入口都聚焦（见 `AppState.focusQuickEntry()` 的注释）。
struct QuickEntryView: View {
    @ObservedObject var state: AppState
    /// 整页唯一的焦点状态，由 `RootView` 持有（见 `EntryField`）
    var focus: FocusState<EntryField?>.Binding
    @State private var text = ""

    var body: some View {
        TextField("加一件事…", text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: Typography.title))
            .focused(focus, equals: .quickEntry)
            .onSubmit {
                // AppState.addTask 内部会裁剪首尾空白、拒绝纯空白标题；返回 false
                // 时说明标题是空白的——保持文本框原样、保持焦点，静默忽略，不报错。
                // 只有真正创建成功才清空文本框，这样"回车后清空"不会误伤本该被
                // 忽略的空白输入（用户会以为自己刚打的字被吃掉了）。
                if state.addTask(title: text) {
                    text = ""
                }
                // 回车后继续保持焦点，支持连续录入多条——不用每条都重新点一下。
                focus.wrappedValue = .quickEntry
            }
            .onAppear {
                // 面板首次出现时聚焦。面板是常驻的（NSPopover 的 contentViewController
                // 一直存在），`onAppear` 只在第一次真正出现时触发一次；之后每次唤出面板的聚焦
                // 由 `RootView` 监听 `focusEntryToken` 负责。
                focus.wrappedValue = .quickEntry
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
