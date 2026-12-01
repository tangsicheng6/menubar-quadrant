import Foundation

// MARK: - 删除 / 跳过可撤销
//
// 删除（`deleteTask`）和跳过（`skipHabitInstance`）都是把任务从 `db.tasks` 里 remove 掉。
// 想撤销，只需要记住「被删的整条任务 + 它原来的下标」，再原样放回去。界面只留**一个**槽位
// （最近一次），6 秒或面板关闭后清掉；槽位的存取在 AppState，规则在这里，测试才够得着。
//
// ## 为什么要记下标
// 组内顺序就是 `db.tasks` 的数组顺序（用户手动排过序）。恢复时若直接 append，
// 被删的那条会跑到组末尾，打乱用户排好的顺序。
//
// ## 为什么恢复不需要碰任何计数 / 游标
// - 删除本来就不动项目的 `doneCount` / `lastProgressedAt`（见 `deleteTask`），所以恢复也不动：
//   已完成的关联任务被删、再恢复，计数始终是原值，`completedAt` / `countedDelta` 随任务原样回来，
//   以后取消打勾仍按当初实际加的量回滚。
// - 跳过习惯实例同样不动计数，**也不动项目上的游标 `habitGeneratedThrough`**。习惯实例的
//   去重靠这个游标（"这个周期已经生成过了"），不靠扫描现有任务。所以：跳过后到撤销之间，
//   游标原封不动，`generateHabitInstances` 不会补出一条新的；撤销把原实例放回去，库里
//   这个周期仍然只有这一条，不会重复，也不需要还原游标。

/// 被移除的任务和它原来在 `db.tasks` 里的下标。
public struct RemovedTask: Equatable, Sendable {
    public var task: TaskItem
    public var index: Int
    public init(task: TaskItem, index: Int) { self.task = task; self.index = index }
}

/// 同 `deleteTask`（规则完全一样），但成功时返回被删的任务和原下标，供撤销。失败返回 nil 且 `db` 不变。
public func deleteTaskUndoable(_ taskID: UUID, in db: inout Database) -> RemovedTask? {
    guard let i = db.tasks.firstIndex(where: { $0.id == taskID }) else { return nil }
    let task = db.tasks[i]
    guard deleteTask(taskID, in: &db) else { return nil }
    return RemovedTask(task: task, index: i)
}

/// 同 `skipHabitInstance`（规则完全一样），但成功时返回被跳过的实例和原下标，供撤销。
public func skipHabitInstanceUndoable(_ taskID: UUID, in db: inout Database) -> RemovedTask? {
    guard let i = db.tasks.firstIndex(where: { $0.id == taskID }) else { return nil }
    let task = db.tasks[i]
    guard skipHabitInstance(taskID, in: &db) else { return nil }
    return RemovedTask(task: task, index: i)
}

/// 把被移除的任务原样放回原下标。
/// - 库里已有同 id 的任务 → 什么都不做，返回 false（防重复恢复，保证 id 唯一）；
/// - 原下标超出当前范围（期间删了别的任务）→ 放到末尾；
/// - 只放回任务本身：不改项目计数、不改「上次推进」、不改游标（理由见文件头注释）。
@discardableResult
public func restoreTask(_ removed: RemovedTask, in db: inout Database) -> Bool {
    guard !db.tasks.contains(where: { $0.id == removed.task.id }) else { return false }
    db.tasks.insert(removed.task, at: min(max(removed.index, 0), db.tasks.count))
    return true
}
