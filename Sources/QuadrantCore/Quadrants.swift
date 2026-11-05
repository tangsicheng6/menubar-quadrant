import Foundation

/// 象限页的取数与归类规则，从 `AppState`（QuadrantApp target）下沉到这里——理由跟
/// `QuickEntry.swift` 一样：只有 Command Line Tools 时没有 XCTest，`QuadrantTests` 够不着 `QuadrantApp`
/// target，这几条"谁该出现在哪个格子里"的规则需要断言覆盖，只能放在测试能看见
/// 的地方。`AppState` 只做转发 + 落盘，不重复这些判断。

public extension Database {
    /// 象限页显示所有未完成任务（含未排日期的）——跟日程页不同，日程页只关心
    /// 「今天」「本周」这两层，象限页是纯粹按"该怎么处理"分类，跟排没排日期无关。
    var unfinishedTasks: [TaskItem] { tasks.filter { !$0.isDone } }

    /// 某个象限格子里该显示的任务：未完成 + 归到这个象限。
    /// 已完成的任务即使当初归了类，也不再出现在格子里——它已经"处理完"了，
    /// 继续占着格子只会让人误以为还没做。
    func tasksInQuadrant(_ quadrant: Quadrant) -> [TaskItem] {
        unfinishedTasks.filter { $0.quadrant == quadrant }
    }

    /// 待归类条带：未完成 + 尚未归类（`quadrant == nil`）。
    var unclassifiedTasks: [TaskItem] { unfinishedTasks.filter { $0.quadrant == nil } }
}

/// 把某个任务归到指定象限（或清空归类，传 `nil`）。找不到该 id 时静默忽略——
/// 拖拽回调理论上可能因为竞态（比如任务在拖拽过程中被别处删除）传入一个已经
/// 不存在的 id，不应该因此崩溃，也不该产生任何副作用。
public func assignQuadrant(taskID: UUID, to quadrant: Quadrant?, in db: inout Database) {
    guard let i = db.tasks.firstIndex(where: { $0.id == taskID }) else { return }
    db.tasks[i].quadrant = quadrant
}
