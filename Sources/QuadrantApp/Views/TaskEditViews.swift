import SwiftUI
import QuadrantCore

/// 任务行的行内编辑状态：标题、日期、时间段、[保存] [取消]。
/// 入口：双击标题 / 右键「编辑…」/ 右键「改日期 → 选择日期…」。习惯实例只显示标题
/// （它的日期就是它所属的周期，改了会和生成游标打架；见 Core `TaskEditing.swift`）。
///
/// **焦点**：整页唯一的 `@FocusState<EntryField?>`，标题框 `.taskTitle(id)`、时间段框 `.taskSlot(id)`
/// 都绑在上面。保存 / 取消 / Esc 一律交给 `AppState.saveTaskEdit` / `cancelTaskEdit`：它们先请求把焦点
/// 交给快速录入框，焦点真的到了才应用草稿并移除本视图。这里**不**写任何补聚焦的代码
/// （不用 `DispatchQueue.main.async` 补、不用 `onDisappear` 补）——那两种做法都无法避免第一响应者
/// 经过"窗口本身"的悬空状态。
///
/// 唯一的 `DispatchQueue.main.async` 在 `onAppear`，且只用于**展开时**把焦点给标题框，
/// 跟 `ProjectFormView` 展开时给名称框是同一个做法（等视图挂到窗口上再置位）。
struct TaskEditRow: View {
    @ObservedObject var state: AppState
    let task: TaskItem
    var focus: FocusState<EntryField?>.Binding

    @State private var title: String
    @State private var date: Date
    @State private var slot: String

    init(state: AppState, task: TaskItem, focus: FocusState<EntryField?>.Binding) {
        self.state = state
        self.task = task
        self.focus = focus
        _title = State(initialValue: task.title)
        _date = State(initialValue: task.plannedDate ?? Date())
        _slot = State(initialValue: task.timeSlot ?? "")
    }

    private var isHabit: Bool { task.isHabitInstance == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("标题", text: $title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: Typography.title))
                .focused(focus, equals: .taskTitle(task.id))
                .onSubmit(save)
                .onExitCommand(perform: cancel)

            if isHabit {
                Text("习惯提醒只能改这一条的标题；日期就是它所属的周期")
                    .font(.system(size: Typography.sectionHeader)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 6) {
                    caption("日期")
                    // 刻意用文本+步进的样式：不弹出第二个日历窗口，popover 里不会失焦关闭
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.stepperField)
                        .labelsHidden()
                        .environment(\.calendar, state.calendar)
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    caption("时间段")
                    TextField("如 9:00–11:00，留空 = 不设", text: $slot)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: Typography.subtitle))
                        .focused(focus, equals: .taskSlot(task.id))
                        .onSubmit(save)
                        .onExitCommand(perform: cancel)
                }
            }

            HStack {
                Spacer()
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                Button("保存", action: save)
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(Color.gray.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
        .onAppear {
            // 展开时才用：等视图挂到窗口上再置焦点（同 ProjectFormView）。收起不走这里。
            DispatchQueue.main.async { focus.wrappedValue = .taskTitle(task.id) }
        }
    }

    private func save() {
        state.saveTaskEdit(AppState.TaskEditDraft(title: title, date: date, timeSlot: slot))
    }
    private func cancel() { state.cancelTaskEdit() }

    private func caption(_ s: String) -> some View {
        Text(s).font(.system(size: Typography.subtitle)).foregroundStyle(.secondary).fixedSize()
    }
}

/// 右键「删除」后，那一行就地变成这一行；再点一次「删除」才真删。不弹确认框（popover 里弹框不可靠）。
struct TaskDeleteConfirmRow: View {
    @ObservedObject var state: AppState
    let task: TaskItem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("删除「\(task.title)」？")
                .font(.system(size: Typography.title))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("删除") { state.confirmDelete(task) }
                .foregroundStyle(.red)
            Button("取消") { state.cancelDelete() }
        }
        .controlSize(.small)
        .padding(8)
        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
    }
}
