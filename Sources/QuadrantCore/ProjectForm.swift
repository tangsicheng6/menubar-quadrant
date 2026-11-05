import Foundation

// MARK: - 新建 / 转为长期项目的表单
//
// 表单的校验、数字解析和「已完成」起始值都放在 Core，界面只收集字符串、显示错误。
// 提交是原子的：任何一步失败，`db` 一个字节都不变（包括转项目时改名）。

/// 表单里用户能看到的错误。`message` 是直接显示在表单里的中文提示。
public enum ProjectFormError: Error, Equatable, Sendable {
    case emptyTitle
    case firstStepRequired
    case invalidTarget          // 总数不是正整数
    case invalidStep            // 每次 +N 不是正整数
    case invalidDone            // 已完成不是非负整数
    case stepNeedsTarget        // 填了「每次 +N」却没填总数
    case doneNeedsTarget        // 填了「已完成」却没填总数
    case doneReachesTarget      // 已完成 >= 总数（新建时：一建就达标没意义）
    case doneExceedsTarget      // 已完成 > 总数（编辑时：等于总数合法，= 达标）
    case taskNotFound
    case projectNotFound        // 编辑时找不到这个项目

    public var message: String {
        switch self {
        case .emptyTitle:        return "请先给项目起个名字"
        case .firstStepRequired: return "「不定」节奏需要先写一个第一步——没有下一步的项目只会躺在清单上"
        case .invalidTarget:     return "总数要填大于 0 的整数，或者留空（留空就用百分比）"
        case .invalidStep:       return "「每次 +N」要填大于 0 的整数，或者留空（留空按 1 算）"
        case .invalidDone:       return "「已完成」要填 0 或更大的整数，或者留空"
        case .stepNeedsTarget:   return "填了「每次 +N」，还需要填总数"
        case .doneNeedsTarget:   return "填了「已完成」，还需要填总数"
        case .doneReachesTarget: return "「已完成」要小于总数，否则这个项目一建就达标了"
        case .doneExceedsTarget: return "「已完成」不能大于总数"
        case .taskNotFound:      return "找不到这条任务，可能已被删除"
        case .projectNotFound:   return "找不到这个项目"
        }
    }

    init(_ e: ProjectCreationError) {
        switch e {
        case .emptyTitle:        self = .emptyTitle
        case .firstStepRequired: self = .firstStepRequired
        case .invalidCount:      self = .invalidTarget
        case .taskNotFound:      self = .taskNotFound
        }
    }
}

public struct ProjectFormInput: Equatable, Sendable {
    public var title: String
    public var cadence: Cadence
    public var targetText: String
    public var stepText: String
    public var doneText: String
    public var firstStep: String

    public init(title: String = "", cadence: Cadence = .daily,
                targetText: String = "", stepText: String = "",
                doneText: String = "", firstStep: String = "") {
        self.title = title; self.cadence = cadence
        self.targetText = targetText; self.stepText = stepText
        self.doneText = doneText; self.firstStep = firstStep
    }
}

/// 空白 → nil（没填）；整数 → 值；其他 → 抛 `bad`。
private func parseOptionalInt(_ s: String, bad: ProjectFormError) throws -> Int? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return nil }
    guard let n = Int(t) else { throw bad }
    return n
}

/// 数量三件套的解析与校验，新建和编辑共用（顺序即报错优先级）。
/// 「已完成」与总数的大小关系两边不同，由调用方各自检查。
private func parseCounts(_ input: ProjectFormInput)
    -> Result<(target: Int?, step: Int?, done: Int?), ProjectFormError> {
    let target: Int?, step: Int?, done: Int?
    do {
        target = try parseOptionalInt(input.targetText, bad: .invalidTarget)
        step = try parseOptionalInt(input.stepText, bad: .invalidStep)
        done = try parseOptionalInt(input.doneText, bad: .invalidDone)
    } catch let e as ProjectFormError {
        return .failure(e)
    } catch { return .failure(.invalidTarget) }

    if let t = target, t <= 0 { return .failure(.invalidTarget) }
    if let s = step, s <= 0 { return .failure(.invalidStep) }
    if let n = done, n < 0 { return .failure(.invalidDone) }
    if target == nil {
        if step != nil { return .failure(.stepNeedsTarget) }
        if done != nil { return .failure(.doneNeedsTarget) }
    }
    return .success((target, step, done))
}

/// 提交表单。`convertingTaskID` 非 nil 时是「把任务转成项目」，名称可以改（改的是项目名，
/// 原任务本来就会被移除）；否则是直接新建。
/// 成功：返回新项目 id，`db` 已更新（含「已完成」起始值）；失败：`db` 不变。
@discardableResult
public func submitProjectForm(_ input: ProjectFormInput, convertingTaskID: UUID? = nil,
                              now: Date, calendar: Calendar,
                              in db: inout Database) -> Result<UUID, ProjectFormError> {
    let target: Int?, step: Int?, done: Int?
    switch parseCounts(input) {
    case .failure(let e): return .failure(e)
    case .success(let v): (target, step, done) = v
    }
    if let t = target, let n = done, n >= t { return .failure(.doneReachesTarget) }

    // 「第一步」只有「不定」节奏才有输入框。切到「每天 / 每周」后输入框从表单上消失，
    // 但 `input.firstStep` 里可能还留着切换前写的字——Core 的 `createProject` 会有意保留非空的
    // 第一步（不丢用户输入），于是用户看不见的字会被建成一条未归类任务。所以在这里（表单层）
    // 清掉；`createProject` / `convertTaskToProject` 不改。
    var input = input
    if input.cadence != .irregular { input.firstStep = "" }

    // 在副本上做：转项目时改名、建项目、设起始值，全部成功才写回
    var work = db
    let result: Result<UUID, ProjectCreationError>
    if let taskID = convertingTaskID {
        guard let i = work.tasks.firstIndex(where: { $0.id == taskID }) else {
            return .failure(.taskNotFound)
        }
        work.tasks[i].title = input.title
        result = convertTaskToProject(taskID: taskID, cadence: input.cadence,
                                      targetCount: target, stepSize: step,
                                      firstStep: input.firstStep, now: now,
                                      calendar: calendar, in: &work)
    } else {
        result = createProject(title: input.title, cadence: input.cadence,
                               targetCount: target, stepSize: step,
                               firstStep: input.firstStep, now: now,
                               calendar: calendar, in: &work)
    }
    switch result {
    case .failure(let e):
        return .failure(ProjectFormError(e))
    case .success(let id):
        if let n = done, n > 0 { setProjectDoneCount(n, projectID: id, now: now, calendar: calendar, in: &work) }
        db = work
        return .success(id)
    }
}

// MARK: - 编辑已有项目

/// 编辑表单的预填内容：名称、节奏、总数、每次 +N（数量制才有，显示生效值）、已完成。
public func projectFormInput(for project: Project) -> ProjectFormInput {
    var input = ProjectFormInput(title: project.title, cadence: project.effectiveCadence)
    if let t = project.targetCount {
        input.targetText = String(t)
        input.stepText = String(project.effectiveStepSize)
        input.doneText = String(project.effectiveDoneCount)
    }
    return input
}

/// 编辑一个已有项目：名称、节奏、总数、每次 +N、已完成，**原子**应用。
/// 成功返回 `.success(db 是否真的变了)`；校验失败返回错误，`db` 一个字节都不变（先校验、后修改，
/// 并且全部改动先在副本上做、成功才写回）。
///
/// 校验同新建（总数 > 0、每次 > 0、已完成 ≥ 0、清空总数 = 回到百分比，此时每次/已完成也必须清空），
/// 区别有三：已完成**可以等于**总数（项目已经存在，等于总数就是达标）、大于总数才报错；
/// 「不定」节奏不需要第一步；已完成留空按 0 算（占位符就是「默认 0」）。
///
/// ## 为什么不是依次调 `setProjectTargetCount` → `setProjectDoneCount` → `setProjectCadence`
///
/// 那三个 setter 各自"守游标 → 改字段 → 立刻生成"。依次调用，**中间状态**会触发生成：
/// 一个已达标暂停着的项目（5/5）改成 8/8 —— 先改总数（8，已完成还是 5，未达标，恢复生成，
/// 当期实例冒出来），再改已完成（8，又达标）—— 最终是达标，却白生出一条未完成实例。
/// 反过来先改已完成也不行（setter 把它夹在旧总数 5 以内，等于没改）。从暂停到暂停、总数调高时，
/// 单个 setter 的任何顺序都会漏出中间状态，所以这里把三步拆开：
///
/// 1. **改名**：最先做。之后（第 4 步）生成的新实例直接用新名字；已有实例的规则见 `renameProject`。
/// 2. **守卫（一次）**：改任何东西**之前**，对改动前的状态调 `advanceHabitCursorIfPaused`——
///    项目此刻暂停着（归档 / 已达标）就先把游标推过暂停期，这是各 setter 共有的守卫，
///    不依赖暂停期间生成器跑过没有，也不依赖后面改成什么样。只在节奏或数量有改动时才需要。
/// 3. **只改字段**：节奏（`applyCadence`，含它自带的"游标推过停摆期"）、总数、已完成
///    （`applyTargetCount` / `applyDoneCount`，与 setter 共用同一份字段语义），中间不生成。
/// 4. **生成（一次）**：全部字段落定后调一次 `generateHabitInstances`——最终是未达标就生成当期
///    （不补暂停期），最终是达标/归档，生成函数自己的守卫会拒绝并把游标推到前一期。
/// 5. **每次 +N**：不涉及暂停与生成，用 `setProjectStepSize`；放在总数之后，因为它要求项目已是数量制。
///
/// 守卫没有被绕开，只是从"每个 setter 各守一次"变成"改之前守一次"，生成从"每步一次"变成"最后一次"。
/// 已完成的数字不碰任何任务、不碰 `countedDelta`（跟 `setProjectDoneCount` 一样：数字是用户手动校准的）。
@discardableResult
public func editProject(projectID: UUID, input: ProjectFormInput, now: Date, calendar: Calendar,
                        in db: inout Database) -> Result<Bool, ProjectFormError> {
    // —— 校验（不碰 db）——
    guard let i = db.projects.firstIndex(where: { $0.id == projectID }) else {
        return .failure(.projectNotFound)
    }
    guard let name = clean(input.title) else { return .failure(.emptyTitle) }
    let target: Int?, step: Int?, done: Int?
    switch parseCounts(input) {
    case .failure(let e): return .failure(e)
    case .success(let v): (target, step, done) = v
    }
    if let t = target, let n = done, n > t { return .failure(.doneExceedsTarget) }

    // —— 修改（在副本上做，成功才写回）——
    var work = db
    let old = work.projects[i]
    let newDone = target == nil ? nil : (done ?? 0)

    renameProject(projectID, to: name, in: &work)

    let cadenceChanged = input.cadence != old.effectiveCadence
    let countsChanged = target != old.targetCount
        || (newDone != nil && newDone != old.effectiveDoneCount)
    if cadenceChanged || countsChanged {
        advanceHabitCursorIfPaused(at: i, in: &work, now: now, calendar: calendar)
        if cadenceChanged { applyCadence(input.cadence, at: i, in: &work, now: now, calendar: calendar) }
        if countsChanged {
            applyTargetCount(target, at: i, in: &work)
            if let n = newDone { applyDoneCount(n, at: i, in: &work) }
        }
        generateHabitInstances(forProjectAt: i, in: &work, now: now, calendar: calendar)
    }
    if target != nil {
        setProjectStepSize(step ?? 1, projectID: projectID, in: &work)
    }

    let changed = work != db
    if changed { db = work }
    return .success(changed)
}
