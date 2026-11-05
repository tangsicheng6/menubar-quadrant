import Foundation

public enum Layer: Equatable, Sendable { case today, thisWeek }

/// 判断一个任务落在哪一层。已完成的任务不属于任何层。
/// 规则：今天及更早（逾期）→ today；本周内晚于今天 → thisWeek；其余 → nil
public func layer(for task: TaskItem, now: Date, calendar: Calendar) -> Layer? {
    guard !task.isDone, let planned = task.plannedDate else { return nil }
    let day   = calendar.startOfDay(for: planned)
    let today = calendar.startOfDay(for: now)

    if day <= today { return .today }        // 逾期的必须继续挡在眼前

    guard let week = calendar.dateInterval(of: .weekOfYear, for: today) else { return nil }
    return day < week.end ? .thisWeek : nil
}

/// 已完成任务归哪一层，判据是**完成时间**（`completedAt`），不是计划日期
/// （`plannedDate`）——这一点是本函数存在的全部理由，务必别改回按计划日期判。
///
/// ## 为什么按完成时间而不是计划日期
///
/// 未完成任务用 `layer(for:)`，逾期的会并入「今天」。如果已完成任务改按
/// `plannedDate` 判，就不会套用"逾期并入今天"：一条计划在昨天、今天才做完的
/// 任务——打勾前它靠"逾期并入今天"规则显示在「今天」筛选里，打勾的瞬间
/// 判据换成 `plannedDate`（不再是"今天"）→ 直接从「今天」筛选里消失，
/// 连同它所在的「已完成 N 项」折叠区一起（该筛选下可能已经没有其它已完成项了）。
/// 用户找不到地方撤销完成，表现为"完成一条事，它就从当前视图里凭空消失"。
///
/// 根治办法不是给已完成路径也套上"逾期并入今天"（那是计划日期判据下的补丁，
/// 还会有别的日期错位组合），而是换掉判据本身：
/// **已完成任务该按"什么时候干完的"归类，跟它原计划哪天干无关。**
/// - 「今天」筛选的已完成区 = 今天完成的（`completedAt` 是今天）
/// - 「本周」筛选的已完成区 = 本周完成的（`completedAt` 在本周内），是「今天」
///   的超集
///
/// 换了判据之后，"今天完成的"这件事本身不可能因为打勾这个动作本身而改变，
/// 所以"完成即从当前视图消失"这类 bug 从根上不会再发生。"自然轮替"的性质也
/// 保留下来：今天完成的，到了明天就自然退出「今天」区（但本周内仍在「本周」
/// 区），不需要用户手动清理，只是现在退出的时间点由"完成时间"决定，不再由
/// "计划日期"决定。
///
/// 旧的 `completedLayer(for:)`（按 `plannedDate` 判）已删除——它换了判据之后
/// 在生产代码里已经没有调用方（唯一调用方 `Database.completedTasks(scope:...)`
/// 已经改调这个函数），留着就是死代码，所以连同它专属的那组测试一起删掉，
/// 不是"保留一份没人跑的旧逻辑当参考"。
public func completedAtLayer(for task: TaskItem, now: Date, calendar: Calendar) -> Layer? {
    guard let completedAt = task.completedAt else { return nil }
    let day   = calendar.startOfDay(for: completedAt)
    let today = calendar.startOfDay(for: now)

    if day == today { return .today }

    guard let week = calendar.dateInterval(of: .weekOfYear, for: today) else { return nil }
    return (day >= week.start && day < week.end) ? .thisWeek : nil
}

// MARK: - 日程页新结构：象限分组 + 时间筛选
//
// 日程页按象限分组 + 时间筛选开关。`layer(for:)` 的 `.today` / `.thisWeek`
// 是两个互斥的时间层；「今天」「本周」作为**筛选开关**，"本周"是"今天"的超集——
// `.thisWeek` 筛选只是多做一步"把 `.today` 的结果也并进来"。所以下面未完成任务这条路径直接复用 `layer(for:)` 的判定结果，
// 没有重新发明一套算法，也没有引入第二套"哪天算今天/本周"的规则——这是
// `layer(for:)` 原样保留、没有变成死代码的原因。
//
// 已完成任务这条路径不一样：它原来对应的 `completedLayer(for:)`（按
// `plannedDate` 判）在筛选结构下会造成"完成即从当前视图消失"的 bug，已经
// 删除，换成按 `completedAt` 判的 `completedAtLayer(for:)`。理由和历史见
// 该函数上方的注释。

/// 日程页的时间筛选范围。跟 `Layer` 不是一一对应：`.thisWeek` 在这里是
/// `.today` 的超集（含今天，含逾期并入今天的部分），不是"本周除了今天"那个
/// 互斥区间。
public enum ScheduleScope: Equatable, Sendable {
    case today, thisWeek
}

private func inScope(_ layer: Layer, _ scope: ScheduleScope) -> Bool {
    scope == .today ? layer == .today : (layer == .today || layer == .thisWeek)
}

public extension Database {
    /// 某个象限分组（未归类传 `nil`）在当前时间筛选下要显示的未完成任务。
    /// 日程页五个分组（四象限 + 未归类）都用这一个函数取数，只是 `quadrant`
    /// 参数不同——分组本身不做任何跨象限排序，同一分组里天然只有一个象限，
    /// **结果保持 `tasks` 数组的先后顺序（这里只 filter、不排序，别加排序）**。
    /// 数组顺序默认是录入顺序（append），用户在日程页拖动 / 右键调整顺序时
    /// 改的就是任务在数组里的位置，见 `Reordering.swift`——顺序靠这个性质存储，
    /// 如果这里加了任何排序，调整顺序的功能会整体失效。
    func unfinishedTasks(quadrant: Quadrant?, scope: ScheduleScope,
                         now: Date, calendar: Calendar) -> [TaskItem] {
        tasks.filter { task in
            guard task.quadrant == quadrant else { return false }
            guard let l = layer(for: task, now: now, calendar: calendar) else { return false }
            return inScope(l, scope)
        }
    }

    /// 全部象限合并、忽略分组的「今天」未完成任务数——菜单栏 `◱ N` 用这个口径。
    /// 刻意不接受 `scope` 参数、永远按 `.today` 算：菜单栏图标不该跟着用户在
    /// 日程页里选的"今天/本周"筛选开关变来变去，那是两个独立的东西。
    func unfinishedTodayCount(now: Date, calendar: Calendar) -> Int {
        tasks.filter { layer(for: $0, now: now, calendar: calendar) == .today }.count
    }

    /// 按象限拆开的「今天」未完成任务数——菜单栏图标的四个点用这个口径，
    /// 必须跟 `unfinishedTodayCount`（图标右边的数字 N）保持完全一致的统计
    /// 范围（同样是 `layer(for:) == .today`），否则图标和数字会互相矛盾：
    /// 数字说"今天有 7 条"，点却按别的口径画，用户会觉得两边对不上。
    ///
    /// **未归类（`quadrant == nil`）的任务不计入返回值里的任何一项。**
    /// 这些任务仍然会被 `unfinishedTodayCount` 数进 N 里，但不会让四个点
    /// 里的任何一个变大——这是刻意的产品决定：没归类的事在图标上不该占
    /// 分量，等用户把它拖进某个象限，对应的点才会鼓起来。**不是遗漏，
    /// 以后不要"顺手"把未归类也加进某个象限的计数里。**
    ///
    /// 返回值总是四个 key 齐全（`Quadrant.allCases` 各一条，缺的补 0），
    /// 调用方不用处理"某个象限没出现在字典里"的情况。
    func unfinishedTodayCounts(now: Date, calendar: Calendar) -> [Quadrant: Int] {
        var counts = Dictionary(uniqueKeysWithValues: Quadrant.allCases.map { ($0, 0) })
        for task in tasks {
            guard let q = task.quadrant else { continue }
            guard layer(for: task, now: now, calendar: calendar) == .today else { continue }
            counts[q, default: 0] += 1
        }
        return counts
    }

    /// 当前时间筛选下的已完成任务——日程页整页只有一个折叠区，不分象限，
    /// 所以这里不像 `unfinishedTasks(quadrant:scope:...)` 那样按象限过滤。
    ///
    /// 判据是 `completedAtLayer(for:)`（按 `completedAt` 完成时间），不是
    /// `layer(for:)`（按 `plannedDate` 计划日期）——已完成任务该按"什么时候
    /// 干完的"归类，不是按它原计划哪天干。见 `completedAtLayer(for:)` 上方
    /// 该注释对"完成即消失"问题的说明。
    func completedTasks(scope: ScheduleScope, now: Date, calendar: Calendar) -> [TaskItem] {
        tasks.filter { task in
            guard let l = completedAtLayer(for: task, now: now, calendar: calendar) else { return false }
            return inScope(l, scope)
        }
    }
}
