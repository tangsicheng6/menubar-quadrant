import Foundation

// MARK: - 日程页「调整任务顺序」
//
// 用途：处理紧急重要事项时，可以把更紧急的事情往前排。
//
// ## 存储：不加字段，顺序就是 `db.tasks` 数组里的先后
//
// `Database.unfinishedTasks(quadrant:scope:now:calendar:)` 是 `tasks.filter`，
// 没有再排序，所以"组内显示顺序"本来就等于"该组任务在数组里的相对先后"。
// 调整顺序 = 挪动任务在数组里的位置。好处：`TaskItem` 的 JSON 格式一个字节
// 不变（已有数据零迁移风险）；「今天」「本周」两个筛选和象限页读的
// 是同一个数组，自动共享同一套顺序。
//
// ## 约定
// - 只有**未完成**的任务参与排序；已完成的任务（无论作为被挪动者还是目标）
//   一律当作不存在，原样不动。
// - 所有操作都是"从数组里拿出来、再插回去"，所以任何情况下任务总数不变、
//   不重复、不丢失，其余任务彼此之间的相对顺序（包括别的组的）原样保留。
// - 每个函数返回 `Bool`：数组或象限是否真的发生了变化。调用方据此决定要不要
//   落盘；"什么都没发生"（边界情况）返回 `false`，不崩溃。
// - 目标 id 不存在 / 拖到自己身上 / 已在目标位置 → 什么都不做。

public extension Database {
    /// 把任务 `taskID` 挪到任务 `targetID` **之前**，并把它的象限设为目标任务的
    /// 象限（跨组拖动 = 改象限就靠这一步；目标在「未归类」组则象限变 nil）。
    ///
    /// 数组里的"之前"是紧挨着目标的前一格，所以在目标所在分组的可见列表里，
    /// 它必然正好排在目标前面——不管数组里目标前面还夹着什么别组或不可见的任务。
    @discardableResult
    mutating func moveTask(_ taskID: UUID, before targetID: UUID) -> Bool {
        guard taskID != targetID,
              let from = tasks.firstIndex(where: { $0.id == taskID && !$0.isDone }),
              let target = tasks.firstIndex(where: { $0.id == targetID && !$0.isDone })
        else { return false }

        let before = tasks
        let targetQuadrant = tasks[target].quadrant      // 可能是 nil（未归类），所以不能用 if let 解包
        var moving = tasks.remove(at: from)
        moving.quadrant = targetQuadrant
        // 先移除再找目标下标——目标在被挪动者之后时，下标会前移一格，必须在移除后查。
        let to = tasks.firstIndex(where: { $0.id == targetID })!
        tasks.insert(moving, at: to)
        return tasks != before
    }

    /// 把任务 `taskID` 放到分组 `quadrant`（未归类传 nil）的**末尾**，并把它的
    /// 象限设为该组。拖到组的输入框那一行时用；目标组为空也能放进去。
    ///
    /// "末尾"指排在该组**所有**未完成任务之后（含当前筛选下看不见的），这样不管
    /// 之后切到「今天」还是「本周」，它都是这一组的最后一个。
    @discardableResult
    mutating func moveTaskToEnd(_ taskID: UUID, ofGroup quadrant: Quadrant?) -> Bool {
        guard let from = tasks.firstIndex(where: { $0.id == taskID && !$0.isDone }) else { return false }

        let before = tasks
        var moving = tasks.remove(at: from)
        moving.quadrant = quadrant
        if let last = tasks.lastIndex(where: { !$0.isDone && $0.quadrant == quadrant }) {
            tasks.insert(moving, at: last + 1)
        } else {
            tasks.append(moving)                 // 目标组是空的：放数组末尾即可
        }
        return tasks != before
    }

    /// 本组内移到最前：排到同组所有未完成任务（含不可见的）之前。
    @discardableResult
    mutating func moveTaskToFront(_ taskID: UUID) -> Bool {
        guard let task = tasks.first(where: { $0.id == taskID && !$0.isDone }),
              let first = tasks.first(where: { !$0.isDone && $0.quadrant == task.quadrant })
        else { return false }
        // `first` 可能就是它自己（已经是最前）——moveTask 会把这当作"拖到自己身上"，什么都不做
        return moveTask(taskID, before: first.id)
    }

    /// 本组内移到最后。
    @discardableResult
    mutating func moveTaskToBack(_ taskID: UUID) -> Bool {
        guard let task = tasks.first(where: { $0.id == taskID && !$0.isDone }) else { return false }
        return moveTaskToEnd(taskID, ofGroup: task.quadrant)
    }

    /// 上移一位——**以当前筛选下可见的列表为准**，不是数组里的前一个元素。
    ///
    /// 为什么不能直接和数组前一格交换：数组里它的前一个元素可能属于别的分组，
    /// 也可能是当前筛选下看不见的（比如「今天」筛选下，一条下周的同组任务夹在
    /// 两条今天的任务中间）。直接交换的话，用户点了「上移」，界面上看起来
    /// 什么都没变。所以这里取该组当前可见的列表，找到可见的上一个邻居，
    /// 挪到它前面。
    @discardableResult
    mutating func moveTaskUp(_ taskID: UUID, scope: ScheduleScope,
                             now: Date, calendar: Calendar) -> Bool {
        guard let (visible, i) = visibleGroup(of: taskID, scope: scope, now: now, calendar: calendar),
              i > 0 else { return false }
        return moveTask(taskID, before: visible[i - 1].id)
    }

    /// 下移一位——同样以当前筛选下可见的列表为准，见 `moveTaskUp`。
    ///
    /// 实现是把任务插到可见的下一个邻居**之后**（紧挨着它），而不是"把邻居挪到
    /// 前面"：这样中间夹着的不可见任务留在原来的一侧，不会被一并卷走。
    @discardableResult
    mutating func moveTaskDown(_ taskID: UUID, scope: ScheduleScope,
                               now: Date, calendar: Calendar) -> Bool {
        guard let (visible, i) = visibleGroup(of: taskID, scope: scope, now: now, calendar: calendar),
              i + 1 < visible.count else { return false }
        let neighborID = visible[i + 1].id

        let before = tasks
        let from = tasks.firstIndex(where: { $0.id == taskID })!
        let moving = tasks.remove(at: from)
        let n = tasks.firstIndex(where: { $0.id == neighborID })!
        tasks.insert(moving, at: n + 1)
        return tasks != before
    }

    /// 任务所在分组在当前筛选下的可见列表，及任务在其中的下标。
    /// 任务不存在、已完成、或当前筛选下不可见 → nil。
    private func visibleGroup(of taskID: UUID, scope: ScheduleScope,
                              now: Date, calendar: Calendar) -> ([TaskItem], Int)? {
        guard let task = tasks.first(where: { $0.id == taskID && !$0.isDone }) else { return nil }
        let visible = unfinishedTasks(quadrant: task.quadrant, scope: scope, now: now, calendar: calendar)
        guard let i = visible.firstIndex(where: { $0.id == taskID }) else { return nil }
        return (visible, i)
    }
}
