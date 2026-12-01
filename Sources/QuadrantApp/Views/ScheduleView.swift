import AppKit
import SwiftUI
import QuadrantCore

/// **`reduce` 必须取 `max`，不能写 `value = nextValue()`**：后者会拿到
/// 一个 0（疑似别的兄弟节点贡献了默认值，"后来者覆盖"就把真实高度盖成 0），
/// 于是长期层的滚动容器被算成 1pt 高、项目列表和表单整个看不见。改成 `max` 后高度正确。两个 key 同理。
///
/// 测量「长期层」内容本身的自然高度（不受外层 ScrollView 视口大小影响——
/// ScrollView 沿滚动轴会给子视图 nil/infinity 的建议尺寸，子视图按自己内容多长
/// 就报多长），用来判断要不要在这一层内部滚动、以及滚动容器该定多高。
private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// 测量「长期层」整个区块（含 Divider、上下 padding、背景）实际占用的总高度，
/// 用来算「上面几组的 ScrollView 该给多高」= 面板总上限 − 这个实际高度。
private struct SectionHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// 日程页：按象限分组 + 时间筛选开关，
/// 把"归类"和"切换视图"分开。结构是：
///
///   [今天 | 本周]  ← 时间筛选，不持久化，默认「今天」
///   四象限分组（各自带一个"加一件事"输入框）+ 未归类分组
///   已完成 N 项（整页一个折叠区，不是每组一个）
///   在跑的长期事（钉底，不参与滚动——这一层的实现完全没有改动）
struct ScheduleView: View {
    @ObservedObject var state: AppState
    /// 整页唯一的焦点状态，由 `RootView` 持有（见 `EntryField`）
    var focus: FocusState<EntryField?>.Binding

    /// 长期层内容的自然高度（未封顶）。初始给一个不为 0 的估计值，
    /// 避免首帧还没测量出真实高度时，容器先被挤成 1pt 再"弹"回来。
    @State private var longTermContentHeight: CGFloat = 200
    /// 长期层整个区块（含 padding/Divider）实际占用的高度。projects 为空时这个
    /// 区块现在始终渲染（没项目时只有标题行 + 新建入口），所以始终有测量值。
    @State private var longTermSectionHeight: CGFloat = 0

    /// 拖拽排序时当前高亮的落点（显示插入线）。`nil` = 没有在拖。
    /// 靠 `dropDestination` 的 `isTargeted` 回调维护：进入置位，离开清掉
    /// （只在自己还是当前落点时才清，避免两行交替进出时互相抹掉对方）。
    @State private var dropTarget: DropTarget?

    private enum DropTarget: Equatable {
        case row(UUID)                       // 任务行顶部 = 插到它之前
        case groupEnd(Quadrant?)             // 组输入框那一行顶部 = 放到该组末尾
    }

    /// 五个分组的显示顺序：跟 `QuadrantGridView.cells` 的 2×2 排布顺序一致
    /// （紧急重要 → 重要不紧急 → 紧急不重要 → 都不），未归类固定放最后。
    /// 顺序在两个页面之间保持一致，用户在象限页认的"格子顺序"搬到日程页
    /// 不用重新学一遍。
    private let groups: [(Quadrant?, String)] = [
        (.urgentImportant,    "紧 急 · 重 要"),
        (.importantNotUrgent, "重 要 · 不 紧 急"),
        (.urgentNotImportant, "紧 急 · 不 重 要"),
        (.neither,            "都 不"),
        (nil,                 "未 归 类"),
    ]

    var body: some View {
        let projects = state.activeProjects()          // 只算一次，下面守卫和 ForEach 共用
        let bottomOccupied = longTermSectionHeight
        let scrollCap = max(120, totalCap - bottomOccupied)

        return VStack(spacing: 0) {
            // 上面可滚动，长期层钉在下面
            ScrollView {
                VStack(spacing: 0) {
                    scopeToggle
                    Divider()

                    ForEach(groups, id: \.0) { quadrant, title in
                        group(quadrant, title)
                    }

                    completedSection()
                }
            }
            .frame(maxHeight: scrollCap)

            // 规则：长期层永远钉在底部，不参与滚动；但自身也不能无限长高，
            // 超过 longTermCap 就在这一层内部滚动，别把面板顶穿。
            // 没有项目时这一层也显示（紧凑标题行 + 「＋ 新建长期项目」），
            // 否则用户永远没地方建第一个项目。仍然钉底、不参与上面的滚动。
            bottomSection(projects)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: SectionHeightKey.self, value: geo.size.height)
                    }
                )
                .onPreferenceChange(SectionHeightKey.self) { longTermSectionHeight = $0 }
        }
    }

    // MARK: - 时间筛选开关

    /// 「今天 / 本周」筛选开关，样式跟 `RootView.tabButton` 同一套语言
    /// （选中态灰底圆角）。状态在 `state.scheduleScope` 里，不持久化。
    private var scopeToggle: some View {
        HStack(spacing: 6) {
            scopeButton("今天", .today)
            scopeButton("本周", .thisWeek)
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
    }

    private func scopeButton(_ title: String, _ scope: ScheduleScope) -> some View {
        Text(title)
            .font(.system(size: Typography.subtitle))
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(state.scheduleScope == scope ? Color.gray.opacity(0.3) : .clear)
            .cornerRadius(5)
            .onTapGesture { state.requestScope(scope) }
    }

    // MARK: - 象限分组

    /// 单个分组：色点 + 标题 + 未完成条数，然后是任务行，最后是这个组自带的
    /// "加一件事"输入框。空分组（`items.isEmpty`）标题弱化成半透明——分组本身
    /// 必须显示（否则用户没地方往空象限里加事），但不能让四个空框喧宾夺主。
    @ViewBuilder
    private func group(_ quadrant: Quadrant?, _ title: String) -> some View {
        let items = state.tasksInGroup(quadrant)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                GroupDot(quadrant: quadrant)
                Text(title)
                    .font(.system(size: Typography.sectionHeader, weight: .semibold))
                    .tracking(1)
                Spacer()
                Text("\(items.count)").font(.system(size: Typography.sectionHeader))
            }
            .foregroundStyle(items.isEmpty ? AnyShapeStyle(.secondary.opacity(0.5)) : AnyShapeStyle(.secondary))

            ForEach(Array(items.enumerated()), id: \.element.id) { i, t in
                reorderableRow(t, index: i, count: items.count)
            }

            // 拖到这一行 = 放到该组末尾（空组也能拖进来）
            GroupQuickEntryField(state: state, quadrant: quadrant, focus: focus)
                .contentShape(Rectangle())
                .insertionLine(dropTarget == .groupEnd(quadrant))
                .dropDestination(for: TaskDragItem.self) { dropped, _ in
                    guard let item = dropped.first else { return false }
                    state.moveTask(item.id, toEndOfGroup: quadrant)
                    return true
                } isTargeted: { setDropTarget(.groupEnd(quadrant), $0) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        Divider()
    }

    // MARK: - 已完成（整页一个折叠区）

    /// 整页只有一个已完成折叠区，范围跟随当前时间筛选——不是每组一个：
    /// 五个分组各留一个折叠行会把界面撑爆。为空时整块隐藏。
    @ViewBuilder
    private func completedSection() -> some View {
        let completed = state.scheduleCompletedTasks()
        if !completed.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                CompletedSummaryRow(count: completed.count, expanded: $state.completedExpanded)
                if state.completedExpanded {
                    ForEach(completed) { t in taskRow(t) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
        }
    }

    // MARK: - 任务行

    /// 分组里的未完成行和已完成折叠区里的行共用同一个构造逻辑——TaskRow 的
    /// 删除线/变淡样式直接从 `task.isDone` 派生，调用方不需要分别处理。
    @ViewBuilder
    private func taskRow(_ t: TaskItem) -> some View {
        let info = subtitleInfo(t)
        TaskRow(task: t, subtitle: info.text, subtitleColor: info.color) {
            state.complete(t)
        }
    }

    /// 分组里的未完成行：在 `taskRow` 基础上加拖拽排序（标题区可拖，圆点不是拖拽源，
    /// 见 `TaskRow.dragItem`）、落点插入线、右键菜单。
    ///
    /// 落点规则：拖到某行上 = 插到它**之前**，该行顶部显示插入线。不判断落在行的
    /// 上半还是下半，规则简单可预期。
    @ViewBuilder
    private func reorderableRow(_ t: TaskItem, index: Int, count: Int) -> some View {
        if state.taskEditing == t.id {
            // 行内编辑状态（标题 / 日期 / 时间段 / 保存 取消），焦点机制见 TaskEditRow
            TaskEditRow(state: state, task: t, focus: focus)
        } else if state.pendingDeleteID == t.id {
            // 就地确认删除，不弹框
            TaskDeleteConfirmRow(state: state, task: t)
        } else {
            normalRow(t, index: index, count: count)
        }
    }

    @ViewBuilder
    private func normalRow(_ t: TaskItem, index: Int, count: Int) -> some View {
        let info = subtitleInfo(t)
        let isHabit = t.isHabitInstance == true
        TaskRow(task: t, subtitle: info.text, subtitleColor: info.color,
                dragItem: TaskDragItem(id: t.id),
                onDoubleTap: { state.beginTaskEdit(t.id) }) {
            state.complete(t)
        }
        .contentShape(Rectangle())
        .insertionLine(dropTarget == .row(t.id))
        .dropDestination(for: TaskDragItem.self) { dropped, _ in
            guard let item = dropped.first else { return false }
            state.moveTask(item.id, before: t.id)
            return true
        } isTargeted: { setDropTarget(.row(t.id), $0) }
        .contextMenu {
            // 编辑入口。双击标题可能和拖拽手势冲突，右键这条路必须保证可用。
            // 习惯实例只能改标题（日期就是它所属的周期，见 Core TaskEditing.swift）。
            Button(isHabit ? "编辑标题…" : "编辑…") { state.beginTaskEdit(t.id) }
            if !isHabit {
                Menu("改日期") {
                    ForEach(dateChoices(now: Date(), calendar: state.calendar), id: \.date) { c in
                        Button(c.title) { state.setTaskDate(t, to: c.date) }
                    }
                    Divider()
                    // 进入行内编辑状态，用 DatePicker 选
                    Button("选择日期…") { state.beginTaskEdit(t.id) }
                }
            }
            Divider()
            // 不可用的项置灰：第一个没有「上移」「移到最前」，最后一个没有「下移」「移到最后」。
            // 首尾按当前筛选下可见的列表判断，跟「上移 / 下移」的语义一致。
            Button("移到最前") { state.moveTaskToFront(t.id) }.disabled(index == 0)
            Button("上移")     { state.moveTaskUp(t.id) }.disabled(index == 0)
            Button("下移")     { state.moveTaskDown(t.id) }.disabled(index == count - 1)
            Button("移到最后") { state.moveTaskToBack(t.id) }.disabled(index == count - 1)
            // 习惯实例：跳过 = 移除且不算完成（不加计数、不刷新上次推进）。只对未完成的实例显示，
            // 不弹确认框——右键再点一次已经够刻意。习惯实例不提供「删除」，「跳过」语义更准确。
            if isHabit && !t.isDone {
                Divider()
                Button("跳过（不算完成）") { state.skipHabitInstance(t) }
            }
            // 已经属于某个项目的任务（含习惯实例）不能再转
            if t.projectID == nil {
                Divider()
                Button("转为长期项目…") {
                    state.openProjectForm(.convert(taskID: t.id, title: t.title))
                }
            }
            if !isHabit {
                Divider()
                // 就地变成「删除「xxx」？[删除][取消]」，再点一次才真删
                Button("删除") { state.requestDelete(t) }
            }
        }
    }

    private func setDropTarget(_ target: DropTarget, _ targeted: Bool) {
        if targeted { dropTarget = target }
        else if dropTarget == target { dropTarget = nil }
    }

    /// 副行文案 + 颜色一次算好：优先「项目名 · 时间段」，无时间段则显示项目的
    /// 上次推进。五个象限分组统一用这套规则——
    /// 一个任务该不该显示项目信息，取决于它有没有关联项目，跟它排在哪个
    /// 象限分组、当前选的是「今天」还是「本周」筛选都无关。
    private func subtitleInfo(_ t: TaskItem) -> (text: String?, color: Color) {
        guard let pid = t.projectID,
              let p = state.db.projects.first(where: { $0.id == pid }) else {
            return (t.timeSlot, .secondary)
        }
        // 自动生成的习惯实例：标题就是项目名，副行显示节奏 + 进度；往期没勾的显示「欠 · 日期」，
        // 否则堆积的几条一模一样分不清。是否欠账按**周期是否结束**判（Core 的
        // `isHabitInstanceOverdue`），不是 plannedDate < 今天——weekly 的 plannedDate 是周一，
        // 周三建的每周项目当期那条也早于今天，但它没欠。
        if t.isHabitInstance == true {
            let l = habitInstanceLabel(task: t, project: p, now: Date(), calendar: state.calendar)
            if let text = l.text { return (text, l.isOverdue ? .orange : .secondary) }
        }
        if let slot = t.timeSlot { return ("\(p.title) · \(slot)", .secondary) }
        return progressText(progressState(for: p, now: Date(), calendar: state.calendar))
    }

    // MARK: - 长期层（钉底；含新建入口、内联表单、右键菜单）

    /// 结构：标题行（始终显示，含「＋ 新建长期项目」）+ 内容区。内容区是表单（展开时）
    /// 或项目列表；没项目也没表单时内容区整个不渲染。内容区超过高度上限就在内部滚动，
    /// 不会把上面的日程顶没（上限见 `longTermCap` / `formCap`）。
    @ViewBuilder
    private func bottomSection(_ projects: [Project]) -> some View {
        let formOpen = state.projectForm != nil
        let archived = state.archivedProjects()
        // 展开状态只在确有已归档项目时生效：最后一个被恢复后自动退回在跑的列表
        let showArchived = state.archivedExpanded && !archived.isEmpty && !formOpen
        let hasBody = formOpen || showArchived || !projects.isEmpty
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 6) {
                Text("在 跑 的 长 期 事")
                    .font(.system(size: Typography.sectionHeader, weight: .semibold))
                    .foregroundStyle(.secondary).tracking(1)
                Spacer()
                if !formOpen && !archived.isEmpty {
                    Button { state.archivedExpanded.toggle() } label: {
                        HStack(spacing: 3) {
                            Text("已归档（\(archived.count)）")
                            Image(systemName: showArchived ? "chevron.up" : "chevron.down")
                                .font(.system(size: Typography.tiny, weight: .semibold))
                        }
                        .font(.system(size: Typography.subtitle))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(showArchived ? Color.accentColor : .secondary)
                }
                if !formOpen {
                    Button { state.openProjectForm() } label: {
                        Text("＋ 新建长期项目").font(.system(size: Typography.subtitle))
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, hasBody ? 6 : 9)

            if hasBody {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let request = state.projectForm {
                            ProjectFormView(state: state, request: request, focus: focus)
                                .id(request)
                        } else if showArchived {
                            // 已归档列表：在面板内展开，替换在跑的列表（跟内联表单同一套做法，
                            // 不用 sheet / 新窗口）。高度受同一个上限约束，超出在这一层内部滚动。
                            VStack(alignment: .leading, spacing: 8) {
                                Text("恢复后从今天重新开始，只生成当期，不补停掉期间的账")
                                    .font(.system(size: Typography.sectionHeader))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                ForEach(archived) { p in
                                    archivedRow(p)
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 9) {
                                ForEach(projects) { p in
                                    if p.id != projects.first?.id { Divider() }
                                    ProjectRow(project: p,
                                               state: progressState(for: p, now: Date(),
                                                                    calendar: state.calendar)) {
                                        projectMenu(p)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 9)
                    .background(
                        // 必须放在 padding 之后测量：ScrollView 要装下的是「内容 + padding」
                        // 的整体高度，如果测量 padding 之前的 VStack，算出来的高度会少 9pt，
                        // 导致内容不需要滚动时，底部 padding 被悄悄裁掉一截。
                        GeometryReader { geo in
                            Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                        }
                    )
                }
                .frame(height: min(max(longTermContentHeight, 1), formOpen ? formCap : longTermCap))
                .onPreferenceChange(ContentHeightKey.self) { longTermContentHeight = $0 }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.12))
    }

    /// 项目行的菜单（右键整行，或点「管理」按钮）。数量制：+1 / −1 用来修正（不是"打勾"，打勾走日程里的实例）；
    /// 百分比制：几个档位；节奏；归档。规则都在 Core。
    @ViewBuilder
    private func projectMenu(_ p: Project) -> some View {
        // 打开和新建同一个内联表单，预填现有内容
        Button("编辑…") { state.openProjectForm(.edit(projectID: p.id)) }
        Divider()
        if p.isQuantified {
            Button("+1") { state.adjustDoneCount(p, by: 1) }.disabled(p.isTargetReached)
            // −1 = 撤销本期最近一次完成（文字写明），没有可撤销的才只减数字；都做不了就置灰
            let minus = state.minusOnePlan(for: p)
            Button(minus?.title ?? "−1") { state.decrementProject(p) }
                .disabled(!(minus?.isEnabled ?? false))
        } else {
            Menu("进度") {
                ForEach([0, 25, 50, 75, 100], id: \.self) { v in
                    Button {
                        state.setProgress(p, percent: v)
                    } label: {
                        if p.progress == v { Label("\(v)%", systemImage: "checkmark") }
                        else { Text("\(v)%") }
                    }
                }
            }
        }
        Menu("节奏") {
            ForEach(Cadence.allCases, id: \.self) { c in
                Button {
                    state.setCadence(p, c)
                } label: {
                    if p.effectiveCadence == c { Label(c.displayName, systemImage: "checkmark") }
                    else { Text(c.displayName) }
                }
            }
        }
        Divider()
        // 归档会把该项目所有未完成的习惯实例（欠账 + 当期）一起清掉；有的话在文字上写明，
        // 不弹确认框（popover 里弹框不可靠）。
        Button(state.archiveMenuTitle(for: p)) { state.archive(p) }
    }

    /// 已归档列表里的一行：项目名 + 数量（数量制）+ 「恢复」。
    private func archivedRow(_ p: Project) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(p.title)
                .font(.system(size: Typography.title))
                .foregroundStyle(.secondary)
            if let count = p.countLabel {
                Text(count).font(.system(size: Typography.subtitle).monospacedDigit())
                    .foregroundStyle(.secondary).fixedSize()
            }
            Spacer(minLength: 0)
            Button("恢复") { state.unarchive(p) }
                .buttonStyle(.plain)
                .font(.system(size: Typography.subtitle))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 4).padding(.vertical, 2)
                .contentShape(Rectangle())
        }
    }

    /// 长期层自身的高度上限：面板总上限的 45% 和 260pt 取更小者——260pt 大约能放下
    /// 3 条项目行（标题 + 进度条 + 推进文案，每行约 60–70pt），再多就该滚动了，
    /// 不能让项目一多就把整个面板顶得比 70% 上限还高。
    private var longTermCap: CGFloat { min(260, totalCap * 0.45) }

    /// 内联表单展开时内容区的上限：表单自然高度约 270–330pt（含错误提示），比项目列表的 260 高；
    /// 取面板总上限的 60% 和 380pt 较小者。超出照样在内部滚动，上面的日程至少还剩
    /// `max(120, totalCap − 实际占用)`。
    private var formCap: CGFloat { min(380, totalCap * 0.6) }

    /// 面板高度总上限 = 屏幕可用高度（`visibleFrame`，已经扣掉菜单栏和 Dock）× 70%。
    ///
    /// 理想上应该用面板实际所在的那块屏，不是无脑 `.main`：面板是 NSPopover，
    /// AppDelegate 里 `activate` 之后手动调用过 `makeKey()`，所以它打开时通常就是
    /// `NSApp.keyWindow`，优先用它的 `.screen`；取不到（比如极早的渲染时机）才退回
    /// `NSScreen.main`。多屏场景下，如果面板还没真正成为 keyWindow 就已经在算这个值，
    /// `.main` 未必是面板实际所在的那块屏——这是已知局限，但比原来硬编码 420 准确得多。
    private var totalCap: CGFloat {
        let screenHeight = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.height
            ?? Self.fallbackScreenHeight
        return screenHeight * 0.7
    }

    /// 完全拿不到屏幕信息时的兜底（正常不该发生，但不能让高度算成 0 或崩溃）。
    /// 800pt 是常见笔记本可用高度的保守估计，70% = 560pt。
    private static let fallbackScreenHeight: CGFloat = 800
}

private extension View {
    /// 落点插入线：叠在视图顶部、2pt 高、强调色，上移 4pt 落在行与行之间的空隙里。
    /// 用 overlay，不参与布局——出现/消失不会让列表跳动。
    func insertionLine(_ visible: Bool) -> some View {
        overlay(alignment: .top) {
            if visible {
                Rectangle().fill(Color.accentColor).frame(height: 2).offset(y: -4)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 分组标题左侧的色点，纯装饰、不可点——跟 `CompletionDot`（任务行左侧那个
/// 可点打勾的圆点）不是一回事，没有热区，不需要 26pt 命中区域那一套规则。
/// 颜色规则复用 `dotColor(_:)`，保证跟任务行圆点、象限页格子标题用的是
/// 同一套配色，不需要在这里重新定义一遍红橙蓝灰。
private struct GroupDot: View {
    let quadrant: Quadrant?

    var body: some View {
        Group {
            if let c = dotColor(quadrant) {
                Circle().fill(c)
            } else {
                Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.2)
            }
        }
        .frame(width: 8, height: 8)
    }
}

/// 分组自带的"加一件事"输入框——在这里输入并回车，新任务直接带上这个分组
/// 对应的象限（未归类分组传 `quadrant: nil`）。`plannedDate` 由
/// `AppState.addTask` 转发给 `makeQuickEntryTask` 时固定传 `Date()`（今天），
/// 不跟着 `scheduleScope` 变——"本周"筛选下没有具体哪一天可用，"今天"就是
/// 唯一合理的默认值。
///
/// 每个分组各自持有一份 `text`（`@State` 属于这个 View 的实例，五个分组各是
/// 独立实例，互不干扰）；提交成功才清空文本框，静默忽略空白输入，跟顶部
/// 常驻输入框（`QuickEntryView`）的处理方式一致。这个输入框不参与
/// `⌥Space`/点菜单栏图标的自动聚焦——那是顶部常驻框的职责，两条录入路径
/// 分工明确，见 `QuadrantCore.makeQuickEntryTask` 的注释。
private struct GroupQuickEntryField: View {
    @ObservedObject var state: AppState
    let quadrant: Quadrant?
    var focus: FocusState<EntryField?>.Binding
    @State private var text = ""

    var body: some View {
        HStack(spacing: 5) {
            Text("＋").font(.system(size: Typography.subtitle)).foregroundStyle(.secondary.opacity(0.6))
            TextField("加一件事…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: Typography.subtitle))
                .focused(focus, equals: .group(quadrant))
                .onSubmit {
                    if state.addTask(title: text, quadrant: quadrant) {
                        text = ""
                    }
                }
        }
    }
}
