import Foundation

// MARK: - 建项目 / 转项目 / 项目设置
//
// 界面层（右键菜单、新建项目表单）只转发到这里；规则都在 Core，测试才够得着。
// 所有函数「先校验、后修改」：被拒绝时 `db` 一个字节都不变。

public enum ProjectCreationError: Error, Equatable, Sendable {
    case emptyTitle
    /// irregular 节奏必须同时给第一步——一个没有下一步的项目，就是躺在清单上让你心虚一年的东西。
    case firstStepRequired
    /// targetCount / stepSize 必须是正数
    case invalidCount
    /// 转项目时找不到原任务
    case taskNotFound
}

func clean(_ s: String?) -> String? {
    guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
}

/// 直接新建一个项目。成功返回新项目的 id。
///
/// - irregular：`firstStep` 必填（非空白），否则 `.firstStepRequired`；成功时同时生成
///   一条关联该项目、计划在今天的任务（`quadrant` 为 `firstStepQuadrant`，默认未归类）。
/// - daily / weekly：不需要第一步，建完立刻生成当期实例。若仍给了非空白的 `firstStep`，
///   也会照加（不丢用户输入）。
/// - `targetCount` 给了 → 数量制，`doneCount` 从 0 开始；`stepSize` 只在数量制下保存。
@discardableResult
public func createProject(title: String, cadence: Cadence,
                          targetCount: Int? = nil, stepSize: Int? = nil,
                          firstStep: String? = nil, firstStepQuadrant: Quadrant? = nil,
                          now: Date, calendar: Calendar,
                          in db: inout Database) -> Result<UUID, ProjectCreationError> {
    guard let name = clean(title) else { return .failure(.emptyTitle) }
    return insertProject(named: name, cadence: cadence, targetCount: targetCount,
                         stepSize: stepSize, firstStep: firstStep,
                         firstStepQuadrant: firstStepQuadrant,
                         removingTask: nil, now: now, calendar: calendar, in: &db)
}

/// 把一条任务转成项目：原任务从 `db.tasks` 移除，项目沿用它的标题，其余规则同 `createProject`。
/// 被拒绝（找不到任务 / irregular 缺第一步 / 数量非法）时原任务原样保留。
@discardableResult
public func convertTaskToProject(taskID: UUID, cadence: Cadence,
                                 targetCount: Int? = nil, stepSize: Int? = nil,
                                 firstStep: String? = nil, firstStepQuadrant: Quadrant? = nil,
                                 now: Date, calendar: Calendar,
                                 in db: inout Database) -> Result<UUID, ProjectCreationError> {
    guard let task = db.tasks.first(where: { $0.id == taskID }) else {
        return .failure(.taskNotFound)
    }
    guard let name = clean(task.title) else { return .failure(.emptyTitle) }
    return insertProject(named: name, cadence: cadence, targetCount: targetCount,
                         stepSize: stepSize, firstStep: firstStep,
                         firstStepQuadrant: firstStepQuadrant,
                         removingTask: taskID, now: now, calendar: calendar, in: &db)
}

private func insertProject(named name: String, cadence: Cadence,
                           targetCount: Int?, stepSize: Int?,
                           firstStep: String?, firstStepQuadrant: Quadrant?,
                           removingTask removedID: UUID?, now: Date, calendar: Calendar,
                           in db: inout Database) -> Result<UUID, ProjectCreationError> {
    // —— 校验（不改 db）——
    if let t = targetCount, t <= 0 { return .failure(.invalidCount) }
    if let s = stepSize, s <= 0 { return .failure(.invalidCount) }
    var stepTask: TaskItem?
    if let step = clean(firstStep) {
        stepTask = makeQuickEntryTask(title: step, now: now, quadrant: firstStepQuadrant)
    }
    if cadence == .irregular && stepTask == nil { return .failure(.firstStepRequired) }

    // —— 修改 ——
    let project = Project(title: name, cadence: cadence,
                          targetCount: targetCount,
                          doneCount: targetCount == nil ? nil : 0,
                          stepSize: targetCount == nil ? nil : stepSize,
                          createdAt: now)
    if let removedID { db.tasks.removeAll { $0.id == removedID } }
    db.projects.append(project)
    if var step = stepTask {
        step.projectID = project.id
        db.tasks.append(step)
    }
    if cadence.isHabit {
        generateHabitInstances(forProjectAt: db.projects.count - 1, in: &db,
                               now: now, calendar: calendar)
    }
    return .success(project.id)
}

// MARK: 右键菜单用的设置函数（返回 db 是否真的变了；找不到项目 / 无变化返回 false）

/// 设数量（`doneCount`）。仅数量制项目有效，夹在 0...targetCount。
/// 从「已达标」调回未达标会让习惯型项目恢复生成，所以改动**之前**先把游标推过暂停期，
/// 恢复后立刻生成当期（不补暂停期间）。
@discardableResult
public func setProjectDoneCount(_ count: Int, projectID: UUID, now: Date, calendar: Calendar,
                                in db: inout Database) -> Bool {
    guard let i = db.projects.firstIndex(where: { $0.id == projectID }),
          let target = db.projects[i].targetCount else { return false }
    let clamped = min(max(count, 0), target)
    guard db.projects[i].doneCount != clamped else { return false }
    advanceHabitCursorIfPaused(at: i, in: &db, now: now, calendar: calendar)
    applyDoneCount(clamped, at: i, in: &db)
    generateHabitInstances(forProjectAt: i, in: &db, now: now, calendar: calendar)
    return true
}

// 下面三个 `apply…` 只改字段：不守游标、不生成。公开的 setter 和 `editProject` 共用它们，
// 保证"总数改小时已完成被夹住"这类字段语义只有一份。守卫（`advanceHabitCursorIfPaused`）和
// 生成（`generateHabitInstances`）由调用方负责：setter 每次各做一遍，`editProject` 一次改多项，
// 守一次、最后生成一次（原因见 `editProject`）。
func applyDoneCount(_ count: Int, at i: Int, in db: inout Database) {
    db.projects[i].doneCount = count
}

func applyTargetCount(_ target: Int?, at i: Int, in db: inout Database) {
    db.projects[i].targetCount = target
    if let t = target {
        db.projects[i].doneCount = min(db.projects[i].effectiveDoneCount, t)
    }
}

func applyCadence(_ cadence: Cadence, at i: Int, in db: inout Database,
                  now: Date, calendar: Calendar) {
    db.projects[i].cadence = cadence
    guard cadence.isHabit else { return }
    // **游标只增不减。** 旧游标是按旧节奏记的绝对时刻（如 daily 周三 = 周三 0 点）。
    // 它已经 ≥ 新节奏的当期起点时，说明当期早被覆盖了——原样保留就行，千万别"规整"成
    // 新节奏的当期起点：那会把游标往回拨（周三 → 周一），再改回 daily 时就会认为周三
    // 还没生成、重复生成一条。（改节奏时的游标处理。）
    // 游标落后于新节奏的前一期时，才按"暂停期不算欠账"推到前一期。
    advanceHabitCursorPastPause(at: i, in: &db, now: now, calendar: calendar)
}

// MARK: 「−1」：撤销最近一次完成

/// 右键菜单「−1」要做什么。
public enum MinusOneKind: Equatable, Sendable {
    /// 撤销本期内最近的一次完成（对该任务执行取消打勾，走 `toggleTaskCompletion`）
    case undoLatest(taskID: UUID)
    /// 本期没有可撤销的完成：只把 `doneCount` 减 1
    case numberOnly
    /// 计数已是 0 且本期没有可撤销的完成：什么也做不了
    case unavailable
}

public struct MinusOnePlan: Equatable, Sendable {
    public var kind: MinusOneKind
    /// 菜单文字:能撤销时写明（「−1（撤销今天这次）」/ 每周「−1（撤销本周这次）」），否则就是「−1」
    public var title: String
    public var isEnabled: Bool { kind != .unavailable }
}

/// 「−1」的决策。对习惯项目来说，"减一"最常见的意思是"今天那次不算"——只改数字、
/// 不碰任务，会留下"计数 0，但今天那条还在已完成区"的不一致。
///
/// 规则：先在**本期**内找这个项目已完成、且 `countedDelta > 0` 的关联任务，取 `completedAt` 最近的一条。
/// - **本期**：daily / irregular = 今天；weekly = 本周（周一起，跟生成周期同口径）。限定本期是因为：
///   今天没打勾就按 −1，不该把上周某天的勾取消掉——那条会变成「欠 · 10月10日」冒出来，完全不是用户的意思。
/// - **`countedDelta > 0`**：保证 −1 一定让计数下降（封顶时打的勾 delta 是 0，撤销它计数不变，
///   用户会以为没反应）。`countedDelta == nil` 的旧数据同理不选。
/// 找不到 → 只减数字；计数已是 0 → 做不了。
public func planMinusOne(projectID: UUID, in db: Database, now: Date,
                         calendar: Calendar) -> MinusOnePlan? {
    guard let p = db.projects.first(where: { $0.id == projectID }) else { return nil }
    let cadence = p.effectiveCadence
    let periodStart = cadence == .weekly
        ? habitPeriodStart(of: now, cadence: .weekly, calendar: calendar)
        : calendar.startOfDay(for: now)
    let latest = db.tasks
        .filter { t in
            guard t.projectID == projectID, let done = t.completedAt else { return false }
            return (t.countedDelta ?? 0) > 0 && done >= periodStart
        }
        .max { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
    if let latest {
        return MinusOnePlan(kind: .undoLatest(taskID: latest.id),
                            title: cadence == .weekly ? "−1（撤销本周这次）" : "−1（撤销今天这次）")
    }
    return MinusOnePlan(kind: p.effectiveDoneCount > 0 ? .numberOnly : .unavailable, title: "−1")
}

/// 右键「−1」。能撤销就对最近那条执行取消打勾（`toggleTaskCompletion`：计数按 `countedDelta` 回滚、
/// 暂停保护的游标守卫、"已归档项目的实例取消后移除"全部沿用；**不回滚「上次推进」**，取消打勾向来如此），
/// 并补跑该项目的习惯生成（达标后取消打勾退回未达标，当期应当场出现）；否则只把 `doneCount` 减 1
/// （`setProjectDoneCount`，带暂停守卫）；两者都做不了返回 false、`db` 不变。
@discardableResult
public func decrementProject(projectID: UUID, now: Date, calendar: Calendar,
                             in db: inout Database) -> Bool {
    guard let plan = planMinusOne(projectID: projectID, in: db, now: now, calendar: calendar) else { return false }
    switch plan.kind {
    case .unavailable:
        return false
    case .numberOnly:
        let count = db.projects.first(where: { $0.id == projectID })?.effectiveDoneCount ?? 0
        return setProjectDoneCount(count - 1, projectID: projectID, now: now, calendar: calendar, in: &db)
    case .undoLatest(let taskID):
        guard toggleTaskCompletion(taskID, in: &db, at: now, calendar: calendar) else { return false }
        if let i = db.projects.firstIndex(where: { $0.id == projectID }) {
            generateHabitInstances(forProjectAt: i, in: &db, now: now, calendar: calendar)
        }
        return true
    }
}

/// 设总数。`nil` = 取消数量制（回到手动百分比）；非 nil 必须 > 0，否则返回 false。
/// 调到低于已完成数时，`doneCount` 被夹到新总数（即刚好达标）。
/// 调高总数 / 取消总数会让已达标的习惯型项目恢复生成，所以同样先推游标再改，
/// 恢复后立刻生成当期（不补暂停期间）。
@discardableResult
public func setProjectTargetCount(_ target: Int?, projectID: UUID, now: Date, calendar: Calendar,
                                  in db: inout Database) -> Bool {
    guard let i = db.projects.firstIndex(where: { $0.id == projectID }) else { return false }
    if let t = target, t <= 0 { return false }
    guard db.projects[i].targetCount != target else { return false }
    advanceHabitCursorIfPaused(at: i, in: &db, now: now, calendar: calendar)
    applyTargetCount(target, at: i, in: &db)
    generateHabitInstances(forProjectAt: i, in: &db, now: now, calendar: calendar)
    return true
}

/// 设「每次 +N」。N 必须 > 0，否则返回 false；只有数量制项目有意义（`createProject` 也只在数量制下
/// 保存 `stepSize`），非数量制返回 false；与当前生效值相同返回 false（nil 与 1 等价）。
///
/// **只影响之后的打勾。** 已经打勾的任务各自在 `countedDelta` 上记着当初实际加了多少，取消打勾按那个值回滚
/// （`toggleTaskCompletion`），所以这里不需要、也不许去改任何已有任务；新的打勾读 `effectiveStepSize`。
/// 不涉及暂停与生成，所以没有游标守卫。
@discardableResult
public func setProjectStepSize(_ step: Int, projectID: UUID, in db: inout Database) -> Bool {
    guard step > 0,
          let i = db.projects.firstIndex(where: { $0.id == projectID }),
          db.projects[i].isQuantified,
          db.projects[i].effectiveStepSize != step else { return false }
    db.projects[i].stepSize = step
    return true
}

/// 改项目名。空白（去首尾空白后为空）/ 找不到项目 / 名字没变 → false，`db` 不变。
///
/// 习惯实例的标题 = 项目名（`generateHabitInstances` 生成时抄的），所以改名要连带处理已有实例：
/// - **未完成、且标题仍等于旧项目名**的习惯实例 → 跟着改成新名字（日程里不该留着一堆旧名字的提醒）；
/// - **已完成的**保留原名——它是"那天我做了『学音标』"的历史记录，事后改名不该改写历史；
/// - **用户单独改过标题的**（如「学音标 · 第 3 课」，已经不等于旧项目名）不动——那是用户亲手写的；
/// - 别的项目的实例、同名的非实例任务（手写的第一步）不动：必须同时是本项目的习惯实例。
/// 之后新生成的实例自然用新名字。
@discardableResult
public func renameProject(_ projectID: UUID, to title: String, in db: inout Database) -> Bool {
    guard let name = clean(title),
          let i = db.projects.firstIndex(where: { $0.id == projectID }),
          db.projects[i].title != name else { return false }
    let old = db.projects[i].title
    db.projects[i].title = name
    for t in db.tasks.indices {
        let task = db.tasks[t]
        if task.projectID == projectID, task.isHabitInstance == true,
           !task.isDone, task.title == old {
            db.tasks[t].title = name
        }
    }
    return true
}

/// 设百分比（`progress`，夹在 0...100）。数量制项目界面应显示数量而非百分比，
/// 但这里不拒绝——字段保留，切回非数量制时仍有意义。
@discardableResult
public func setProjectProgress(_ percent: Int, projectID: UUID, in db: inout Database) -> Bool {
    guard let i = db.projects.firstIndex(where: { $0.id == projectID }) else { return false }
    let clamped = min(max(percent, 0), 100)
    guard db.projects[i].progress != clamped else { return false }
    db.projects[i].progress = clamped
    return true
}

/// 改节奏。切到 daily/weekly 时**不补账、不重复当期**：
/// - 当期已经有过实例（旧游标 ≥ 新节奏下当期起点，比如 daily 改 weekly 当天）→ 视为已覆盖，
///   游标**原样保留**（游标只增不减，拨回去会在改回来时重复生成）；
/// - 否则游标推到前一期，使当期立刻生成一条，而不是追溯旧节奏停摆期间的所有周期。
/// 改成 irregular 后不再生成，已有实例原样留着。
@discardableResult
public func setProjectCadence(_ cadence: Cadence, projectID: UUID,
                              now: Date, calendar: Calendar,
                              in db: inout Database) -> Bool {
    guard let i = db.projects.firstIndex(where: { $0.id == projectID }),
          db.projects[i].effectiveCadence != cadence else { return false }
    applyCadence(cadence, at: i, in: &db, now: now, calendar: calendar)
    guard cadence.isHabit else { return true }
    generateHabitInstances(forProjectAt: i, in: &db, now: now, calendar: calendar)
    return true
}

/// 该项目当前还没完成的习惯实例条数（欠账 + 当期）。界面用它在「归档」菜单项上写明后果。
public func unfinishedHabitInstanceCount(projectID: UUID, in db: Database) -> Int {
    db.tasks.filter { $0.projectID == projectID && $0.isHabitInstance == true && !$0.isDone }.count
}

/// 右键菜单里「归档」那一项的文字：有未完成的习惯实例时把后果写在上面，
/// 让用户点之前就知道（不弹确认框——popover 里弹框不可靠）。
public func archiveMenuTitle(unfinishedInstances n: Int) -> String {
    n > 0 ? "归档（会清掉 \(n) 条未完成）" : "归档"
}

/// 归档 / 取消归档。
///
/// **归档**：项目 `isActive = false`，并且把它所有**未完成的习惯实例**一起移除——欠账和当期那条都算。
/// 设计决定：归档意味着「学完了」或「不学了」，不管哪种，剩下的欠账都没有意义，
/// 留着只会天天提醒一件已经决定不做的事。
/// - 已完成的实例保留（历史记录，留在已完成区）；
/// - 不是习惯实例的关联任务不动（比如「不定」节奏项目里用户亲手写的第一步）；
/// - `doneCount` 不变——未完成的实例本来就没加过计数；
/// - 游标不动：归档期间不生成，取消归档时再按"暂停期不算欠账"处理。
///
/// **取消归档**：从当天重新开始，只生成当期，不补停掉期间的账。同一周期内归档再取消时，
/// 当期那条已被归档删掉、而游标记着"本期生成过了"，光靠生成器补不回来——所以此处在
/// 本周期没有任何实例（含已完成的）时，把游标退回前一期，让生成器重新补出当期一条。
/// 只在项目会真的生成（习惯型、未达标）时才这样做；游标退过一步后由调用方保证净值不变小。
@discardableResult
public func setProjectArchived(_ archived: Bool, projectID: UUID, now: Date,
                               calendar: Calendar, in db: inout Database) -> Bool {
    guard let i = db.projects.firstIndex(where: { $0.id == projectID }),
          db.projects[i].isActive == archived else { return false }
    db.projects[i].isActive = !archived
    if archived {
        db.tasks.removeAll { $0.projectID == projectID && $0.isHabitInstance == true && !$0.isDone }
        return true
    }
    // 归档期间生成函数可能根本没跑过，游标会落后——先推到前一期，再生成当期
    advanceHabitCursorPastPause(at: i, in: &db, now: now, calendar: calendar)
    let cursorBefore = db.projects[i].habitGeneratedThrough
    reopenCurrentPeriodIfMissing(at: i, in: &db, now: now, calendar: calendar)
    generateHabitInstances(forProjectAt: i, in: &db, now: now, calendar: calendar)
    // 游标只增不减：重新补当期时临时退过一步，补完若比原来还小（改过节奏的旧游标，
    // 如 weekly 项目的游标是周三），就还原成原值。
    if let before = cursorBefore, (db.projects[i].habitGeneratedThrough ?? .distantPast) < before {
        db.projects[i].habitGeneratedThrough = before
    }
    return true
}

/// 取消归档用：游标已记到当期、但当期一条实例都没有了（被归档删掉）→ 游标退回前一期，
/// 好让生成器把当期补出来。已有当期（或更晚）的实例——哪怕是已完成的——就不动，避免同一周期重复。
/// 项目不会生成（非习惯型 / 已达标）时也不动，免得游标白白倒退。
private func reopenCurrentPeriodIfMissing(at i: Int, in db: inout Database,
                                          now: Date, calendar: Calendar) {
    let p = db.projects[i]
    let cadence = p.effectiveCadence
    guard cadence.isHabit, p.isActive, !p.isTargetReached,
          let through = p.habitGeneratedThrough else { return }
    let current = habitPeriodStart(of: now, cadence: cadence, calendar: calendar)
    guard habitPeriodStart(of: through, cadence: cadence, calendar: calendar) == current else { return }
    let covered = db.tasks.contains {
        $0.projectID == p.id && $0.isHabitInstance == true
            && ($0.plannedDate.map { $0 >= current } ?? false)
    }
    if covered { return }
    db.projects[i].habitGeneratedThrough =
        shiftedPeriodStart(current, by: -1, cadence: cadence, calendar: calendar)
}
