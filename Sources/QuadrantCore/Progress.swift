import Foundation

public enum ProgressState: Equatable, Sendable {
    case neverStarted
    case normal(days: Int)
    case stale(days: Int)      // >= 该项目节奏的阈值（daily 2 / weekly 8 / irregular 14 天），界面显示橙色
}

public func progressState(for project: Project, now: Date,
                          calendar: Calendar) -> ProgressState {
    guard let last = project.lastProgressedAt else { return .neverStarted }
    let days = calendar.dateComponents([.day],
                                       from: calendar.startOfDay(for: last),
                                       to: calendar.startOfDay(for: now)).day ?? 0
    return days >= project.staleThresholdDays ? .stale(days: days) : .normal(days: days)
}

/// 任务被打勾时调用：把所属项目的「上次推进」刷新为当天。
/// 这是 lastProgressedAt 唯一的写入点——不要在别处赋值。
public func markProgressed(projectID: UUID, in db: inout Database, at date: Date) {
    guard let i = db.projects.firstIndex(where: { $0.id == projectID }) else { return }
    db.projects[i].lastProgressedAt = date
}

/// 打勾 / 取消打勾——同一个动作，按当前状态切换。从 `AppState.complete(_:)`
/// 下沉到 Core（App 层测不到）。返回是否找到了该任务；找不到静默返回 false。
///
/// 打勾：标记 `completedAt`；若关联了项目 → 刷新「上次推进」，并且数量制项目
/// `doneCount += stepSize`（封顶 `targetCount`）。规则适用于**任何**关联了该项目的
/// 任务，不只是自动生成的习惯实例。**实际加了多少记在任务的 `countedDelta` 上**
/// （封顶时是 `min(step, target − old)`，已达标后为 0）。
///
/// 取消打勾：清空 `completedAt`；数量制项目 `doneCount -= countedDelta`（最低 0），
/// 再把 `countedDelta` 清成 nil。所以计数永远等于「已勾任务 countedDelta 之和」，
/// 不会因为封顶截断而漂移。`countedDelta == nil`（旧数据 / 字段上线前勾掉的）→ **不减**：
/// 不知道当初加了多少，宁可少减，计数偏高时用户可手动 −1。
///
/// **已知局限（刻意保留）：不回滚「上次推进」时间**——打勾时旧值没存，无从恢复。
/// 计数不一样，是可以回滚的，所以要回滚。
///
/// 例外：已归档项目的习惯实例被取消打勾时，计数照常回滚，但这条会被移除而不是变回未完成
/// （维持"已归档项目没有未完成的习惯实例"，见 `setProjectArchived`）。
///
/// 无 `targetCount` 的项目完全不碰计数。
///
/// 取消打勾可能让项目从「已达标」退回「未达标」，从而恢复生成。恢复之前先把习惯游标
/// 推过暂停期（见 `advanceHabitCursorIfPaused`），否则会一次补出暂停期间的全部周期，
/// 所以需要 `calendar`。本函数不负责生成，生成仍由 `generateHabitInstances` 触发。
@discardableResult
public func toggleTaskCompletion(_ taskID: UUID, in db: inout Database, at date: Date,
                                 calendar: Calendar) -> Bool {
    guard let i = db.tasks.firstIndex(where: { $0.id == taskID }) else { return false }
    let pid = db.tasks[i].projectID
    if db.tasks[i].isDone {
        db.tasks[i].completedAt = nil
        let delta = db.tasks[i].countedDelta
        db.tasks[i].countedDelta = nil
        if let pid, let pi = db.projects.firstIndex(where: { $0.id == pid }) {
            advanceHabitCursorIfPaused(at: pi, in: &db, now: date, calendar: calendar)
            if db.projects[pi].targetCount != nil, let delta {
                db.projects[pi].doneCount = max(db.projects[pi].effectiveDoneCount - max(delta, 0), 0)
            }
        }
        // 已归档项目保留下来的「已完成实例」被取消打勾：计数照常回滚（用户在说"这次其实没做"），
        // 但这条不能变回未完成——归档的语义是"该项目没有未完成的习惯实例"，否则它会重新显示橙色
        // 「欠」并计入菜单栏数字，正是归档想消除的提醒。所以取消完成之后直接移除。
        // 不做成"拒绝取消"：点了没反应，用户会以为坏了。非归档项目不受影响。
        if db.tasks[i].isHabitInstance == true, let pid,
           let pi = db.projects.firstIndex(where: { $0.id == pid }), !db.projects[pi].isActive {
            db.tasks.remove(at: i)
        }
    } else {
        db.tasks[i].completedAt = date
        if let pid {
            markProgressed(projectID: pid, in: &db, at: date)
            if let pi = db.projects.firstIndex(where: { $0.id == pid }),
               let target = db.projects[pi].targetCount {
                let old = db.projects[pi].effectiveDoneCount
                let new = min(old + db.projects[pi].effectiveStepSize, max(target, 0))
                db.projects[pi].doneCount = max(new, old)   // 手动调过超过 target 的怪值也不倒退
                db.tasks[i].countedDelta = max(new - old, 0)
            }
        }
    }
    return true
}
