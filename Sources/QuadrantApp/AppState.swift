import Foundation
import QuadrantCore

@MainActor
final class AppState: ObservableObject {
    @Published var db = Database()
    @Published var tab: Tab = .schedule
    /// 加载失败时的用户可见提示（nil = 无异常）。文件不存在属于首次启动的正常情况，不会写入这里；
    /// 只有「文件存在但解码失败」才会有值。由界面层决定如何展示。
    @Published var loadError: String?
    /// 最近一次 persist() 的结果（nil = 保存成功或还没保存过）。直接转发
    /// `Store.lastSaveError`——设置/清空的状态机收在 QuadrantCore 里，这里只做镜像，
    /// 好处是那部分逻辑能被 QuadrantTests 测到，这里不需要重复一遍。
    /// 需要暴露给界面；否则 persist() 失败会在没有
    /// 终端可看的 .app 里彻底无声，用户会以为录入的任务保存成功了，其实什么都没存。
    @Published var saveError: String?
    /// 日程页「已完成」折叠区是否展开。日程页按象限分组 + 时间筛选，已完成项收成
    /// "整页一个折叠区"（五个分组各留一个折叠行会把界面撑爆），所以只有一个开关。
    @Published var completedExpanded = false
    /// 日程页的时间筛选：「今天」还是「本周」。默认「今天」。**不持久化**——
    /// 每次打开面板都从「今天」开始，不记忆上次选的是哪个。放在 `AppState`
    /// 而不是 `Database`/`Store`：这是纯粹的显示筛选状态，不是要保存的数据。
    @Published var scheduleScope: ScheduleScope = .today
    /// 快速录入框该不该重新拿到键盘焦点——每次自增一次，`RootView`（整页焦点的唯一管理者）用
    /// `.onChange` 监听这个值。面板是常驻的，`onAppear` 只在第一次出现时触发，
    /// 快捷键第二次、第三次唤出面板不会再跑 `onAppear`；用一个每次唤出都变化的
    /// 计数器让 `.onChange` 每次都能重新触发，才能保证"每次打开都能直接打字"，
    /// 不是只有第一次。见 `AppDelegate.openPanel()`。
    @Published var focusEntryToken = 0
    /// 每次 `persist()` 之后调用——目前唯一的用途是让 `AppDelegate` 刷新菜单栏
    /// 上的未完成任务数（`◱ N`）。放在这里而不是让 AppDelegate 订阅 `$db`，
    /// 是为了避开 `@Published` 的 Combine 发布时机坑：`$db` 在 `willSet` 阶段
    /// 就把新值推给订阅者，这时 `state.db` 这个存储属性实际上还是旧值，
    /// `AppDelegate` 如果在 sink 里读 `state.todayCount` 会读到刷新前的旧数字。
    /// `persist()` 里调用这个闭包时，`db` 早已完成赋值，读到的必然是最新值。
    var onPersist: (() -> Void)?
    /// 长期层里的内联表单：nil = 收起。**刻意用面板内的内联表单，不用 sheet / 新窗口**——
    /// 面板是 `behavior = .transient` 的 NSPopover，弹 sheet 或开新窗口会让 popover 失焦、
    /// 自动关闭，或者 sheet 跑到错误的位置。
    /// 不持久化；面板关闭时由 `AppDelegate.popoverDidClose` 清掉（见 `closeProjectForm()`）。
    @Published var projectForm: ProjectFormRequest?
    /// 长期层里「已归档」列表是否展开（展开时替换在跑的项目列表）。不持久化。
    @Published var archivedExpanded = false
    /// 「取消 / 提交成功」之后、表单真正移除之前的那一小段：已经请求把焦点交给快速录入框，
    /// 等它真的拿到焦点（`quickEntryDidTakeFocus()`）才把 `projectForm` 置 nil。见 `closeProjectForm`。
    private(set) var formCloseAwaitingFocus = false

    // MARK: 任务行内编辑 / 就地删除确认 / 提示
    /// 正在行内编辑的任务（nil = 没有）。**同一时刻最多一条。** 编辑框收起走和项目表单同一套
    /// "先把焦点交给快速录入框、等焦点真的到了再移除"的机制（见 `finishTaskEdit` /
    /// `quickEntryDidTakeFocus`），不另写一套焦点逻辑。不持久化；面板关闭时丢弃草稿。
    @Published private(set) var taskEditing: UUID?
    /// 右键「删除」后，那一行就地变成「删除「xxx」？[删除][取消]」——这条的 id。再点「删除」才真删。
    /// 不弹确认框：popover 里弹框不可靠。
    @Published var pendingDeleteID: UUID?
    /// 一行几秒后自动消失的提示（改到当前筛选范围之外时用）。
    @Published var notice: String?
    /// 提示条上「撤销」按钮对应的那一条被删 / 被跳过的任务（nil = 这条提示不带撤销）。
    /// **只有一个槽位**：新的删除 / 跳过顶掉旧的；任何别的提示出现、6 秒到、面板关闭都清空。
    /// 与 `notice` 同生共死——提示条显示的就是当前可撤销的那一条。
    @Published private(set) var noticeUndo: RemovedTask?
    private var noticeToken = 0
    /// 鼠标悬停在提示条上时暂停自动消失。
    private var noticeHovering = false

    /// 行内编辑框的草稿，由「保存」带进来；「取消」没有草稿。
    struct TaskEditDraft: Equatable {
        var title: String
        var date: Date
        var timeSlot: String
    }
    /// 收起行内编辑的状态机（等焦点的中间态、保存草稿、后续动作队列）——纯逻辑在 Core 的
    /// `TaskEditCloser`，有测试。这里只把它的结果翻译成"请求焦点 / 写库 / 执行后续动作"。
    /// 「保存 / 取消」之后、编辑框真正移除之前有一小段等焦点的时间：已经请求把焦点交给快速录入框，
    /// 等它真的拿到焦点才应用草稿并移除编辑框。**保存要等焦点到了才写库**：写库可能让这一行
    /// 从当前筛选里消失（改到下周），那时标题框若还是第一响应者，就会被连根移除、焦点悬空。
    private var editCloser = TaskEditCloser<UUID, TaskEditDraft, () -> Void>()
    var taskEditAwaitingFocus: Bool { editCloser.awaitingFocus }
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2                 // 周一为一周之始
        return c
    }()
    private var store: Store?

    func bootstrap() {
        do {
            let s = Store(fileURL: try Store.defaultURL())
            // store 无论加载成功与否都要先赋值：即使解码失败，后续 persist() 也要能把
            // 用户当次新录入的内容写回磁盘，不能因为一次加载失败就让整个会话变成只读的无底洞。
            store = s
            if let error = s.loadOrRecover() {
                // 文案必须如实反映备份到底成没成——备份失败时绝不能说"已备份"，
                // 那会让用户误以为数据还在，其实原文件正岌岌可危地等着下一次 save() 覆盖。
                if let backupURL = s.lastBackupURL {
                    loadError = "读取数据失败，已备份到 \(backupURL.lastPathComponent) 并以空库继续：\(error)"
                } else {
                    loadError = "读取数据失败，且备份损坏文件也失败了，本次会话已停止写盘以避免覆盖原文件；" +
                        "即使之后手动修好权限或磁盘空间，也需要重启 App 才能恢复保存，请手动检查：\(error)"
                }
                print("加载失败：\(error)")
            }
            db = s.db
        } catch { print("加载失败：\(error)"); loadError = "加载失败：\(error)" }
    }

    func persist() {
        guard let s = store else { return }
        s.db = db
        do { try s.save() } catch { print("保存失败：\(error)") }
        saveError = s.lastSaveError
        onPersist?()
    }

    /// 快速录入。核心规则（默认落今天、空白标题拒绝、裁剪首尾空格）在
    /// `QuadrantCore.makeQuickEntryTask(title:now:quadrant:)` 里，这里只负责
    /// 转发和落盘，这样那条规则能被 `QuadrantTests` 测到。
    ///
    /// `quadrant` 默认 `nil`：面板顶部常驻的快速录入框（`⌥Space` 聚焦的那个）
    /// 不传这个参数，新任务落进「未归类」组。日程页每个象限分组自带的输入框
    /// 会传对应的 `quadrant`，新任务直接带上那个象限——两条录入路径共用同一个
    /// 函数，区别只在于要不要传 `quadrant`。
    ///
    /// 返回值供调用方（`QuickEntryView` / 分组输入框）判断要不要清空输入框——
    /// 空白输入应该静默忽略、不清空文本框，不能让用户以为自己刚打的字被吃掉了。
    @discardableResult
    func addTask(title: String, quadrant: Quadrant? = nil) -> Bool {
        guard let task = makeQuickEntryTask(title: title, now: Date(), quadrant: quadrant) else { return false }
        db.tasks.append(task)
        persist()
        return true
    }

    /// 让常驻的快速录入框重新拿到键盘焦点。快捷键唤出、点菜单栏图标唤出都会
    /// 调用这个（见 `AppDelegate.openPanel()`）——两个入口通向同一个输入框，
    /// 区别只在于唤出面板本身的方式，不在于要不要聚焦。收起内联表单时也走这里（`closeProjectForm`）。
    func focusQuickEntry() { focusEntryToken &+= 1 }

    /// 某个象限分组（未归类传 `nil`）在当前时间筛选（`scheduleScope`）下要
    /// 显示的未完成任务。日程页五个分组（四象限 + 未归类）都调这一个函数。
    func tasksInGroup(_ quadrant: Quadrant?) -> [TaskItem] {
        db.unfinishedTasks(quadrant: quadrant, scope: scheduleScope, now: Date(), calendar: calendar)
    }

    /// 当前时间筛选下的已完成任务——日程页整页一个折叠区，不分象限。
    func scheduleCompletedTasks() -> [TaskItem] {
        db.completedTasks(scope: scheduleScope, now: Date(), calendar: calendar)
    }

    func activeProjects() -> [Project] { db.projects.filter(\.isActive) }
    func archivedProjects() -> [Project] { db.projects.filter { !$0.isActive } }

    /// 菜单栏 `◱ N` 只数未完成的——已完成的任务不算进这个数字，即使它现在还
    /// 显示在折叠区里。刻意用 `unfinishedTodayCount`（永远按「今天」算），
    /// 不受 `scheduleScope`（用户在日程页选的「今天/本周」筛选）影响：
    /// 菜单栏图标的含义跟日程页内部的显示筛选是两件独立的事。
    var todayCount: Int { db.unfinishedTodayCount(now: Date(), calendar: calendar) }
}

enum Tab { case schedule, quadrant }

/// 内联表单的两种来源：直接新建，或把某条任务转成项目（名称预填任务标题）。
enum ProjectFormRequest: Hashable {
    case new
    case convert(taskID: UUID, title: String)
    /// 编辑已有项目：同一个表单，预填现有内容，按钮是「保存」
    case edit(projectID: UUID)
}

extension AppState {
    /// 打勾 / 取消打勾——同一个动作，按当前状态切换，圆点被点第二下就是取消。
    ///
    /// 打勾：标记完成，并刷新所属项目的「上次推进」。
    ///
    /// 取消完成（已完成的任务再点一下圆点）：清空 `completedAt`，变回未完成。
    /// **已知局限：取消完成不会回滚项目的「上次推进」时间。** 打勾那一刻
    /// `lastProgressedAt` 就已经被覆盖成当时的日期，旧值没有保存下来，
    /// 没有办法恢复——所以哪怕这次打勾其实是误触、随后立刻撤销，项目的
    /// 「上次推进」看起来仍然像是刚刚被推进过。这是有意接受的局限，不是遗漏。
    ///
    /// 规则（含数量制项目的 doneCount 增减）全部在 QuadrantCore 的
    /// `toggleTaskCompletion` 里，这里只转发 + 落盘。
    ///
    /// 取消打勾后补跑一次 `generateHabits()`：项目已达标时当期实例没生成，取消一条让项目
    /// 退回未达标，用户正开着面板，应当场看到当期那条冒出来，而不是关掉面板再打开。
    func complete(_ task: TaskItem) {
        let wasDone = db.tasks.first(where: { $0.id == task.id })?.isDone ?? false
        guard toggleTaskCompletion(task.id, in: &db, at: Date(), calendar: calendar) else { return }
        persist()
        if wasDone { generateHabits() }
    }

    /// 桌面小组件打的勾：规则同 `complete(_:)`，只是时刻用点下去那一刻。返回是否真的改了什么。
    @discardableResult
    func applyWidgetToggles(_ requests: [WidgetToggleRequest]) -> Bool {
        var work = db
        guard applyWidgetRequests(requests, to: &work, now: Date(), calendar: calendar) > 0 else { return false }
        db = work
        persist()
        generateHabits()          // 取消打勾可能让项目恢复生成，同 complete(_:)
        return true
    }

    /// 跳过一条习惯实例（右键菜单）：移除、不算完成。规则在 Core 的
    /// `skipHabitInstance`；不弹确认框——右键再点一次已经够刻意。
    func skipHabitInstance(_ task: TaskItem) {
        guard let removed = skipHabitInstanceUndoable(task.id, in: &db) else { return }
        persist()
        showNotice("已跳过「\(removed.task.title)」", seconds: Self.undoSeconds, undo: removed)
    }
}

extension AppState {
    /// 象限页显示所有未完成任务（含未排日期的）——转发到 `Database.unfinishedTasks`，
    /// 判断逻辑本身在 QuadrantCore 里，能被 QuadrantTests 测到。
    var unfinished: [TaskItem] { db.unfinishedTasks }

    /// 某个象限格子里该显示的任务：未完成 + 归到这个象限。
    func tasks(in quadrant: Quadrant) -> [TaskItem] { db.tasksInQuadrant(quadrant) }

    /// 待归类条带：未完成 + 尚未归类。
    var unclassified: [TaskItem] { db.unclassifiedTasks }

    /// 把任务拖进某个格子（或拖出去清空归类，传 `nil`）即完成归类——
    /// 象限不是标签，是决定，拖动本身就是这个决定的落地动作。
    func assign(taskID: UUID, to quadrant: Quadrant?) {
        assignQuadrant(taskID: taskID, to: quadrant, in: &db)
        persist()
    }
}

extension AppState {
    // MARK: - 日程页调整任务顺序
    //
    // 规则全部在 QuadrantCore（`Reordering.swift`）里，这里只做转发 + 落盘。
    // 核心函数返回"数据是否真的变了"，没变（边界情况、拖到自己身上等）就不落盘、
    // 不刷新菜单栏图标。变了则 `persist()`，`onPersist` 钩子会刷新图标——
    // 跨组拖动会改象限，四个点的大小可能因此变化。

    /// 拖到某任务行上 = 插到它之前；目标在别的分组则同时改象限。
    func moveTask(_ id: UUID, before targetID: UUID) {
        if db.moveTask(id, before: targetID) { persist() }
    }

    /// 拖到某组的输入框那一行 = 放到该组末尾，并设为该组象限（未归类传 nil）。
    func moveTask(_ id: UUID, toEndOfGroup quadrant: Quadrant?) {
        if db.moveTaskToEnd(id, ofGroup: quadrant) { persist() }
    }

    func moveTaskToFront(_ id: UUID) { if db.moveTaskToFront(id) { persist() } }
    func moveTaskToBack(_ id: UUID) { if db.moveTaskToBack(id) { persist() } }

    /// 上移 / 下移按**当前时间筛选下可见**的邻居算，见 `Database.moveTaskUp`。
    func moveTaskUp(_ id: UUID) {
        if db.moveTaskUp(id, scope: scheduleScope, now: Date(), calendar: calendar) { persist() }
    }
    func moveTaskDown(_ id: UUID) {
        if db.moveTaskDown(id, scope: scheduleScope, now: Date(), calendar: calendar) { persist() }
    }
}

extension AppState {
    // MARK: - 长期项目
    //
    // 规则（校验、数字解析、建项目、转项目、改节奏、归档、习惯实例生成）全部在
    // QuadrantCore；这里只转发 + 落盘。统一在副本上改、真的变了才写回 `db`，
    // 失败 / 无变化时不触发 @Published，也不落盘。

    func openProjectForm(_ request: ProjectFormRequest = .new) {
        // 正在行内编辑任务时先收起编辑、焦点到位后再开表单：否则打开表单改了项目名，库里的习惯实例
        // 跟着改名，而编辑行里还捏着旧标题的快照，保存会把新名字覆盖回旧名。
        runAfterTaskEditClosed { [self] in openProjectFormNow(request) }
    }

    private func openProjectFormNow(_ request: ProjectFormRequest) {
        // 已归档列表展开时点「＋ 新建」：建完回来要能看到刚建的项目，所以先收起已归档列表
        archivedExpanded = false
        formCloseAwaitingFocus = false
        projectForm = request
    }

    /// 收起内联表单。
    ///
    /// - `refocus: true`（默认；「取消」和提交成功走这条）：**先把焦点交给顶部快速录入框，等它真的
    ///   拿到焦点，再移除表单**（`quickEntryDidTakeFocus()` 里置 nil）。顺序不能反：名称框是第一响应者
    ///   时把它从视图树里拿掉，AppKit 会在 `-[NSWindow endEditingFor:]` 里把第一响应者退成窗口本身，
    ///   焦点就悬空了。若"先移除、再补聚焦"，
    ///   第一响应者必然经过"窗口本身"这个悬空状态。
    ///   聚焦请求复用 ⌥Space 的 `focusQuickEntry()`；`RootView` 统一管焦点，焦点到位后回调这里。
    /// - `refocus: false`（`AppDelegate.popoverDidClose` 走这条）：面板已经关了，不聚焦，直接移除；
    ///   下次打开面板由 `openPanel()` 负责聚焦。
    func closeProjectForm(refocus: Bool = true) {
        guard projectForm != nil else { formCloseAwaitingFocus = false; return }
        if refocus {
            formCloseAwaitingFocus = true
            focusQuickEntry()
        } else {
            formCloseAwaitingFocus = false
            projectForm = nil
        }
    }

    /// `RootView` 在快速录入框真正拿到焦点时调用（`@FocusState` 变成 `.quickEntry`，或者它本来就是）。
    /// 如果正在等着收起表单，这时才移除——此刻名称框已经不是第一响应者，移除它不会再让焦点悬空。
    /// ⌥Space 在表单开着时按下也会走到这里，但那时没有在等收起，表单保留（既有约定）。
    func quickEntryDidTakeFocus() {
        if taskEditAwaitingFocus { completeTaskEditClose() }
        guard formCloseAwaitingFocus else { return }
        formCloseAwaitingFocus = false
        projectForm = nil
    }

    /// 提交内联表单。成功：收起表单、落盘，返回 nil；失败：返回要显示在表单里的中文提示。
    func submitProjectForm(_ input: ProjectFormInput) -> String? {
        // 已经提交成功、正在等焦点到位后收起：再点一次「创建」不能再建一个
        guard !formCloseAwaitingFocus else { return nil }
        var work = db
        var convertID: UUID?
        if case .convert(let id, _)? = projectForm { convertID = id }
        if case .edit(let id)? = projectForm {
            // 编辑已有项目：Core 的 `editProject` 原子应用所有改动，失败时 work 一个字节都没动
            switch QuadrantCore.editProject(projectID: id, input: input, now: Date(),
                                            calendar: calendar, in: &work) {
            case .failure(let e):
                return e.message
            case .success(let changed):
                if changed { db = work }
                closeProjectForm()
                if changed { persist() }
                return nil
            }
        }
        let result = QuadrantCore.submitProjectForm(input, convertingTaskID: convertID,
                                                    now: Date(), calendar: calendar, in: &work)
        switch result {
        case .failure(let e):
            return e.message
        case .success:
            db = work
            closeProjectForm()          // 焦点先回快速录入框，再收起（见 closeProjectForm）
            persist()
            return nil
        }
    }

    private func mutateProject(_ change: (inout Database) -> Bool) {
        var work = db
        if change(&work) { db = work; persist() }
    }

    /// 「−1」= 撤销本期最近一次完成（找不到才只减数字），规则在 Core 的 `decrementProject`；
    /// 同 `mutateProject`：真的变了才落盘。
    func decrementProject(_ project: Project) {
        mutateProject { QuadrantCore.decrementProject(projectID: project.id, now: Date(),
                                                      calendar: calendar, in: &$0) }
    }
    /// 「−1」的菜单文字与可用性（Core 的 `planMinusOne`）。
    func minusOnePlan(for project: Project) -> MinusOnePlan? {
        planMinusOne(projectID: project.id, in: db, now: Date(), calendar: calendar)
    }

    /// 只用于 +1（只加数字）。−1 走 `decrementProject`。
    func adjustDoneCount(_ project: Project, by delta: Int) {
        mutateProject { setProjectDoneCount(project.effectiveDoneCount + delta,
                                            projectID: project.id, now: Date(),
                                            calendar: calendar, in: &$0) }
    }
    func setProgress(_ project: Project, percent: Int) {
        mutateProject { setProjectProgress(percent, projectID: project.id, in: &$0) }
    }
    func setCadence(_ project: Project, _ cadence: Cadence) {
        mutateProject { setProjectCadence(cadence, projectID: project.id, now: Date(),
                                          calendar: calendar, in: &$0) }
    }
    /// 归档会同时清掉该项目所有未完成的习惯实例（欠账 + 当期），语义见 Core 的 `setProjectArchived`。
    func archive(_ project: Project) {
        // 归档会清掉该项目的未完成实例；正在编辑的恰好是其中一条时，编辑框会被连根移除。先收起编辑。
        if taskEditing != nil { runAfterTaskEditClosed { [self] in archive(project) }; return }
        mutateProject { setProjectArchived(true, projectID: project.id, now: Date(),
                                           calendar: calendar, in: &$0) }
    }
    /// 取消归档：从今天重新开始，只生成当期，不补停掉期间的账。
    func unarchive(_ project: Project) {
        mutateProject { setProjectArchived(false, projectID: project.id, now: Date(),
                                           calendar: calendar, in: &$0) }
    }
    /// 右键菜单里「归档」那一项的文字（有未完成实例时写明会清掉几条）。
    func archiveMenuTitle(for project: Project) -> String {
        QuadrantCore.archiveMenuTitle(unfinishedInstances:
            unfinishedHabitInstanceCount(projectID: project.id, in: db))
    }

    /// 补齐各习惯型项目缺的周期实例。触发时机（见 `AppDelegate`）：启动、每次打开面板、
    /// 跨天（`NSCalendarDayChanged`）、从睡眠唤醒（`NSWorkspace.didWakeNotification`）。
    /// 生成函数幂等，重复调用无害；生成了 >0 条才落盘（落盘会触发 `onPersist` 刷新菜单栏图标）。
    /// 没生成但游标被推过了暂停期，也要写回：暂停可能因为跳过 / 删除一条欠账而解除，那两个
    /// 入口不守游标，游标若还停在几周前，补出来的就会是几周前的日子，而不是当期。
    /// 每个暂停中的项目每个周期最多因此落盘一次。
    ///
    /// `objectWillChange.send()`：面板常驻，body 里的"今天"是渲染时的 `Date()`，
    /// 跨天后没有任何 @Published 变化就不会重算——这里顺手让界面刷新一次。
    @discardableResult
    func generateHabits(now: Date = Date()) -> Int {
        var work = db
        let made = generateHabitInstances(in: &work, now: now, calendar: calendar)
        if work != db {
            db = work
            persist()
        } else {
            objectWillChange.send()
        }
        return made
    }
}

extension AppState {
    // MARK: - 编辑 / 删除普通任务
    //
    // 规则（去空白、拒绝空标题、习惯实例只能改标题、删除不动计数……）全部在 QuadrantCore
    // （`TaskEditing.swift`）里，这里只转发 + 落盘 + 管编辑框的开关与焦点。

    /// 进入行内编辑（双击标题 / 右键「编辑…」/「选择日期…」）。已经在编辑别的任务：先收起那一条再开这一条。
    func beginTaskEdit(_ id: UUID) {
        pendingDeleteID = nil
        if editCloser.begin(id) { focusQuickEntry() }      // 等焦点期间再点也重新请求一次（幂等）
        taskEditing = editCloser.editing
    }

    /// 「保存」（回车 / 按钮）。**不立刻写库**：先把焦点交给快速录入框，焦点到位后应用草稿并移除编辑框。
    func saveTaskEdit(_ draft: TaskEditDraft) { finishTaskEdit(saving: draft) }

    /// 「取消」（Esc / 按钮）：丢弃草稿，同样先交焦点再移除。
    func cancelTaskEdit() { finishTaskEdit(saving: nil) }

    /// 收起行内编辑框——和 `closeProjectForm` 完全同一套机制：置等待标记、复用 ⌥Space 的
    /// `focusQuickEntry()`，`RootView` 看到焦点真的到了 `.quickEntry` 才回调
    /// `quickEntryDidTakeFocus()` → `completeTaskEditClose()`。
    /// 顺序不能反：标题框是第一响应者时把它从视图树里拿掉，AppKit 会把第一响应者退成窗口本身。
    /// 等待期间再次调用（再点保存 / 取消）：不丢已点的保存，并**再请求一次焦点**——上一次请求若落空，
    /// 否则再没人请求，界面就是"点了没反应"。
    private func finishTaskEdit(saving draft: TaskEditDraft?) {
        if editCloser.requestClose(draft: draft) { focusQuickEntry() }
    }

    /// 焦点已经在快速录入框上：现在才应用草稿、移除编辑框（此刻标题框已不是第一响应者），
    /// 然后按先后顺序执行等待期间排进来的动作（切标签 / 切筛选 / 归档 / 打开表单 / 编辑另一条）。
    fileprivate func completeTaskEditClose() {
        guard let done = editCloser.focusArrived() else { return }
        taskEditing = nil
        if let a = done.apply { applyTaskEdit(a.id, a.draft) }
        for action in done.actions { action() }
        if let next = done.reopen { editCloser.open(next); taskEditing = next }
    }

    /// 面板关闭（`popoverDidClose`），不聚焦，跟 `closeProjectForm(refocus: false)` 一样。
    /// 已经点了「保存」、还在等焦点的草稿**要应用**（面板关了就没有焦点悬空问题，丢了用户的保存是错的）；
    /// 只是在编辑中没点保存 → 丢弃；排队的后续动作一律丢弃。
    func discardTaskEdit() {
        let pending = editCloser.panelClosed()
        taskEditing = nil
        pendingDeleteID = nil
        if let p = pending { applyTaskEdit(p.id, p.draft) }
    }

    /// 正在编辑时要做一件会把编辑行拿掉的事（切标签、切筛选、归档、打开项目表单）：
    /// 先收起编辑，焦点到位再做；等待期间排进来的动作按顺序都保留。
    func runAfterTaskEditClosed(_ action: @escaping () -> Void) {
        let r = editCloser.enqueue(action)
        if r.result == .runNow { action() }
        else if r.requestFocus { focusQuickEntry() }
    }

    func requestTab(_ t: Tab) {
        pendingDeleteID = nil
        runAfterTaskEditClosed { [self] in tab = t }
    }
    func requestScope(_ scope: ScheduleScope) {
        runAfterTaskEditClosed { [self] in scheduleScope = scope }
    }

    private func applyTaskEdit(_ id: UUID, _ draft: TaskEditDraft) {
        var work = db
        let r = editTask(id, title: draft.title, plannedDate: draft.date, timeSlot: draft.timeSlot,
                         calendar: calendar, in: &work)
        guard r.changed else { return }
        db = work
        persist()
        if r.dateChanged { noticeIfOutOfScope(draft.date) }
    }

    /// 右键「改日期」里的快捷选项：直接改，不进编辑状态。
    func setTaskDate(_ task: TaskItem, to date: Date) {
        var work = db
        guard setTaskPlannedDate(task.id, to: date, calendar: calendar, in: &work) else { return }
        db = work
        persist()
        noticeIfOutOfScope(date)
    }

    /// 改到当前筛选的显示范围外：显示一行几秒后自动消失的提示（规则在 Core 的 `dateChangeNotice`）。
    private func noticeIfOutOfScope(_ date: Date) {
        if let text = dateChangeNotice(newDate: date, scope: scheduleScope, now: Date(), calendar: calendar) {
            showNotice(text)
        }
    }

    /// 提示条的唯一入口（改日期提示和删除 / 跳过的撤销提示共用）。`undo` 非 nil → 条上多一个「撤销」。
    /// 每次调用都顶掉上一条（含它的撤销槽位）。
    func showNotice(_ text: String, seconds: Double = 4, undo: RemovedTask? = nil) {
        notice = text
        noticeUndo = undo
        noticeToken += 1
        let token = noticeToken
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            // 悬停中不清：离开时 setNoticeHovering(false) 会重新计时
            if let self, self.noticeToken == token, !self.noticeHovering { self.clearNotice() }
        }
    }

    private func clearNotice() {
        noticeToken += 1          // 作废还在睡的计时任务
        notice = nil
        noticeUndo = nil
        noticeHovering = false
    }

    /// 右键「删除」：那一行就地变成确认行，不改数据。
    func requestDelete(_ task: TaskItem) { pendingDeleteID = task.id }
    func cancelDelete() { pendingDeleteID = nil }
    /// 确认行上的「删除」：真正删除。规则（习惯实例不可删、不动项目计数）在 Core 的 `deleteTask`。
    func confirmDelete(_ task: TaskItem) {
        pendingDeleteID = nil
        guard let removed = deleteTaskUndoable(task.id, in: &db) else { return }
        persist()
        showNotice("已删除「\(removed.task.title)」", seconds: Self.undoSeconds, undo: removed)
    }

    /// 提示条上的「撤销」：把最近一次删除 / 跳过的任务原样放回原下标（规则在 Core 的 `restoreTask`）。
    /// 不碰焦点：提示条不是输入框，点按钮不该移动焦点，这里也不请求任何焦点。
    func undoRemoval() {
        guard let removed = noticeUndo else { return }
        clearNotice()
        if restoreTask(removed, in: &db) { persist() }
    }

    /// 面板关闭：撤销槽位作废（提示条一并收掉）。
    func discardUndo() {
        if noticeUndo != nil { clearNotice() }
    }

    static let undoSeconds = 6.0

    /// 悬停暂停：进入时暂停（到点也不清），离开时重新给 2 秒再消失。
    func setNoticeHovering(_ hovering: Bool) {
        noticeHovering = hovering
        if !hovering, let text = notice { showNotice(text, seconds: 2, undo: noticeUndo) }
    }
}
