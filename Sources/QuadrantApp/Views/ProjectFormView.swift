import SwiftUI
import QuadrantCore

/// 长期层里的内联表单：新建长期项目 / 把任务转成长期项目。
///
/// **为什么是内联，不是 sheet / 新窗口**：面板是 `behavior = .transient` 的 NSPopover。
/// 在 popover 上弹 sheet 或开新窗口，popover 很容易因为失焦自动关闭，sheet 也可能跑到
/// 错误的位置。内联表单就在同一个 SwiftUI 视图树里，没有第二个窗口，也就没有这些问题。
///
/// **焦点**：展开时名称框拿焦点（`onAppear` 下一拍再置位，等视图挂到窗口上）。整页的焦点只有
/// `RootView` 里一个 `@FocusState<EntryField?>`，名称框是其中的 `.projectName`。快速录入框的
/// 聚焦请求（`focusEntryToken`）只在 `AppDelegate.openPanel()` 和收起本表单时触发；而面板一旦关闭，`popoverDidClose` 就会收起本表单，
/// 所以"重新打开面板时表单还开着、焦点被抢走"这种拉扯不会发生。面板开着时再按 ⌥Space，
/// 焦点会回到快速录入框——这是 ⌥Space 的既有约定，保留。
///
/// 所有校验与解析都在 Core 的 `submitProjectForm`，这里只收集字符串、显示它返回的中文错误。
struct ProjectFormView: View {
    @ObservedObject var state: AppState
    let request: ProjectFormRequest

    @State private var input: ProjectFormInput
    @State private var error: String?
    /// 整页唯一的焦点状态，由 `RootView` 持有（见 `EntryField`）
    var focus: FocusState<EntryField?>.Binding

    init(state: AppState, request: ProjectFormRequest, focus: FocusState<EntryField?>.Binding) {
        self.state = state
        self.request = request
        self.focus = focus
        var initial = ProjectFormInput()
        if case .convert(_, let title) = request { initial.title = title }
        if case .edit(let id) = request, let p = state.db.projects.first(where: { $0.id == id }) {
            initial = projectFormInput(for: p)
        }
        _input = State(initialValue: initial)
    }

    private var isConvert: Bool {
        if case .convert = request { return true }
        return false
    }

    private var isEdit: Bool {
        if case .edit = request { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isConvert ? "转为长期项目" : (isEdit ? "编辑长期项目" : "新建长期项目"))
                .font(.system(size: Typography.subtitle, weight: .semibold))

            TextField("名称，如：学音标", text: $input.title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: Typography.title))
                .focused(focus, equals: .projectName)
                .onSubmit(submit)

            HStack(spacing: 8) {
                caption("节奏")
                Picker("节奏", selection: $input.cadence) {
                    ForEach(Cadence.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            HStack(spacing: 6) {
                caption("总数")
                numberField("如 48", text: $input.targetText, width: 58)
                caption("每次 +")
                numberField("默认 1", text: $input.stepText, width: 58)
                caption("已完成")
                numberField("默认 0", text: $input.doneText, width: 58)
                Spacer(minLength: 0)
            }
            Text("不填总数 = 用百分比记录进度")
                .font(.system(size: Typography.sectionHeader)).foregroundStyle(.secondary)

            // 编辑已有项目不需要第一步（项目已经存在）
            if input.cadence == .irregular && !isEdit {
                TextField("第一步（必填）：接下来具体做什么？", text: $input.firstStep)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: Typography.subtitle))
                    .onSubmit(submit)
            }

            if let error {
                Text(error)
                    .font(.system(size: Typography.subtitle)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("取消") { state.closeProjectForm() }
                Button(isConvert ? "转为项目" : (isEdit ? "保存" : "创建"), action: submit)
            }
            .controlSize(.small)
        }
        .onAppear {
            // 等视图挂到窗口上再置焦点，同一拍里置位在 popover 里有时落空
            DispatchQueue.main.async { focus.wrappedValue = .projectName }
        }
        .onChange(of: input.cadence) { _, _ in error = nil }
        // 收起时的焦点交接不在这里做：「取消 / 提交成功」先把焦点交给快速录入框，焦点到位后
        // 才移除本表单（见 AppState.closeProjectForm）。
    }

    private func submit() {
        error = state.submitProjectForm(input)
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.system(size: Typography.subtitle)).foregroundStyle(.secondary)
            .fixedSize()
    }

    private func numberField(_ placeholder: String, text: Binding<String>, width: CGFloat) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: Typography.subtitle))
            .multilineTextAlignment(.trailing)
            .frame(width: width)
            .onSubmit(submit)
    }
}
