import Foundation

// MARK: - 习惯型项目：自动生成当期任务
//
// daily / weekly 节奏的项目，每个周期自动在日程里生成一条「只提醒、不管内容」
// 的任务：标题 = 项目名，打勾 = 推进一次。
//
// ## 三条关键决定（改动前请先读完）
//
// 1. **断档堆积，不替换。** app 几天没运行、或者某天没打勾，那一条就一直留着
//    （变逾期），之后每个周期照常再生成新的一条；缺三天就有三条。这是有意的
//    设计选择——不要"优化"成"只保留最新一条"。代价是缺很多天会看到很多条。
//
// 2. **去重靠 `Project.habitGeneratedThrough`，不靠扫描现有任务。** 用户以后
//    可能删掉某条实例；如果按"当期没有同名任务就补一条"去重，被删的实例会在
//    下次运行时复活。游标只记"生成到哪个周期"，删任务不会让它倒退。
//
// 3. **绝不追溯到项目建立之前。** 起点取 `habitGeneratedThrough` 的下一期；没有
//    就取 `createdAt` 所在周期；两者都没有（旧项目刚被改成习惯型）只从当前周期开始。
//    有 `createdAt` 时，无论游标指到哪，起点都不早于 `createdAt` 所在周期。
//
// 4. **数量制项目：已完成 + 未完成的实例够总数就停。** 「堆积」是欠多少留多少，但总共只要
//    21 次的事，欠满 21 条就没有第 22 次可欠了。不能只看 `doneCount`：一条没勾时它不会涨，
//    会一直堆下去。见 `habitSlotsRemaining`。没有总数的习惯不封顶。

/// 一个日期所属周期的起点：daily = 当天 0 点；weekly = 所在周的第一天 0 点
/// （跟 `calendar.firstWeekday` 一致，`AppState` 配的是周一，与 `Scheduling.swift` 同口径）。
/// irregular 没有周期，按当天 0 点返回，仅作兜底。
func habitPeriodStart(of date: Date, cadence: Cadence, calendar: Calendar) -> Date {
    if cadence == .weekly,
       let week = calendar.dateInterval(of: .weekOfYear, for: date) {
        return week.start
    }
    return calendar.startOfDay(for: date)
}

func shiftedPeriodStart(_ start: Date, by value: Int, cadence: Cadence,
                                calendar: Calendar) -> Date {
    let unit: Calendar.Component = cadence == .weekly ? .weekOfYear : .day
    let raw = calendar.date(byAdding: unit, value: value, to: start) ?? start
    let snapped = habitPeriodStart(of: raw, cadence: cadence, calendar: calendar)
    // 单调保证，防止极端日历（夏令时在午夜跳变等）让游标原地踏步造成死循环
    if value > 0 { return snapped > start ? snapped : raw }
    return snapped < start ? snapped : raw
}

/// 给所有「活跃 + daily/weekly + 还有名额」的项目补齐缺的周期实例，返回生成了几条。
/// 幂等：同一周期内跑任意多次，结果一样。调用时机（启动、唤出面板、跨天）由界面层决定。
@discardableResult
public func generateHabitInstances(in db: inout Database, now: Date,
                                   calendar: Calendar) -> Int {
    var total = 0
    for i in db.projects.indices {
        total += generateHabitInstances(forProjectAt: i, in: &db, now: now, calendar: calendar)
    }
    return total
}

/// 数量制项目还能再生成几条：还差几次（按 stepSize 进一）减去已经摆在那里没做的实例。
/// nil = 没有总数，不封顶。最小 0——已经超出的老数据不再加，但也**不删**用户已有的。
/// 每打一个勾，「还差」与「没做的」同时少一，名额不变，所以勾掉欠账不会引出新的。
/// 跳过 / 删除一条会腾出一个名额（那次没做，总数还没满），下次生成时补当期的。
func habitSlotsRemaining(at i: Int, in db: Database) -> Int? {
    let p = db.projects[i]
    guard let target = p.targetCount else { return nil }
    let missing = max(target - p.effectiveDoneCount, 0)
    let step = p.effectiveStepSize
    let needed = missing / step + (missing % step == 0 ? 0 : 1)
    return max(needed - unfinishedHabitInstanceCount(projectID: p.id, in: db), 0)
}

/// 此刻不该再生成：归档，或名额用完（已达标是它的特例：还差 0 次）。
func isHabitPaused(at i: Int, in db: Database) -> Bool {
    !db.projects[i].isActive || habitSlotsRemaining(at: i, in: db) == 0
}

/// 暂停（归档 / 名额用完 / 改节奏）期间不是欠账：把游标推到「当前周期的前一期」，
/// 只往前推、不倒退。停在前一期（而不是当前周期）是为了恢复当天仍会生成当期那条。
func advanceHabitCursorPastPause(at i: Int, in db: inout Database,
                                 now: Date, calendar: Calendar) {
    let cadence = db.projects[i].effectiveCadence
    guard cadence.isHabit else { return }
    let current = habitPeriodStart(of: now, cadence: cadence, calendar: calendar)
    let prev = shiftedPeriodStart(current, by: -1, cadence: cadence, calendar: calendar)
    if let t = db.projects[i].habitGeneratedThrough, t >= prev { return }
    db.projects[i].habitGeneratedThrough = prev
}

/// 项目此刻处于暂停（归档 / 名额用完）时，先把游标推过暂停期。
///
/// **必须在任何可能让项目恢复生成的修改之前调用**：取消归档、调高目标、清除目标、
/// 调低计数、取消打勾致退回未达标。游标原本只在生成器运行时推进；若暂停期间生成器一次
/// 都没跑（app 没开 / 界面层没触发），恢复时就会一次补出整个暂停期。在每个"恢复入口"
/// 都守一道，不依赖达标那一刻的状态，也不依赖生成器跑过没有。
func advanceHabitCursorIfPaused(at i: Int, in db: inout Database, now: Date, calendar: Calendar) {
    guard isHabitPaused(at: i, in: db) else { return }
    advanceHabitCursorPastPause(at: i, in: &db, now: now, calendar: calendar)
}

/// 单次补账的周期数上限。设计上选择「欠的都留着」，正常出差 / 假期远到不了这个数；
/// 上限只防系统时钟错乱（比如被拨到 2030 年一次生成上千条，而 app 没有删除任务的入口）。
/// 超出的部分只补最近的 `habitMaxBackfillPeriods` 个周期，更早的直接放弃。
public let habitMaxBackfillPeriods = 366

/// 只处理单个项目（建项目 / 转项目 / 改节奏 / 取消归档后立刻生成当期用）。
@discardableResult
func generateHabitInstances(forProjectAt i: Int, in db: inout Database,
                            now: Date, calendar: Calendar) -> Int {
    let p = db.projects[i]
    let cadence = p.effectiveCadence
    guard cadence.isHabit else { return 0 }

    let current = habitPeriodStart(of: now, cadence: cadence, calendar: calendar)

    // 归档 / 名额用完（已达标，或已完成 + 没做的够总数了）：不生成。同时把游标推到"当前周期的前一期"——
    // 暂停期间不是欠账，否则取消归档（或调高目标）时会一次性补出暂停期间的
    // 全部周期。游标只往前推，不倒退；停在前一期，保证恢复当天仍会生成当期。
    guard !isHabitPaused(at: i, in: db) else {
        advanceHabitCursorPastPause(at: i, in: &db, now: now, calendar: calendar)
        return 0
    }

    var cursor: Date
    if let through = p.habitGeneratedThrough {
        let t = habitPeriodStart(of: through, cadence: cadence, calendar: calendar)
        cursor = shiftedPeriodStart(t, by: 1, cadence: cadence, calendar: calendar)
    } else if let created = p.createdAt {
        cursor = habitPeriodStart(of: created, cadence: cadence, calendar: calendar)
    } else {
        cursor = current
    }
    if let created = p.createdAt {
        let floor = habitPeriodStart(of: created, cadence: cadence, calendar: calendar)
        if cursor < floor { cursor = floor }
    }

    // 安全上限：最多补最近 habitMaxBackfillPeriods 个周期（含当期）
    let windowStart = shiftedPeriodStart(current, by: -(habitMaxBackfillPeriods - 1),
                                         cadence: cadence, calendar: calendar)
    if cursor < windowStart { cursor = windowStart }

    // 名额不够补满时先补早的——跟"逐日生成、满了就停"的结果一致，不取决于 app 哪天开过
    let slots = habitSlotsRemaining(at: i, in: db) ?? Int.max
    var made = 0
    var last = current
    while cursor <= current, made < slots {
        last = cursor
        db.tasks.append(TaskItem(title: p.title, quadrant: .importantNotUrgent,
                                 plannedDate: cursor, projectID: p.id,
                                 isHabitInstance: true))
        made += 1
        cursor = shiftedPeriodStart(cursor, by: 1, cadence: cadence, calendar: calendar)
    }
    if made > 0 { db.projects[i].habitGeneratedThrough = last }
    // 补到一半名额用完：剩下的周期属于暂停期，不是欠账
    if last < current {
        advanceHabitCursorPastPause(at: i, in: &db, now: now, calendar: calendar)
    }
    return made
}

/// 跳过一条习惯实例：从 `db.tasks` 里移除，**不算完成**。
///
/// 为什么需要它：打勾 = 「我做了」，会让计数 +stepSize、「上次推进」刷成今天。
/// 出差两周回来有 14 条欠账，要清掉唯一的办法是打勾 14 次——进度凭空多出 14 次，
/// 账面像是一天没断。欠账本是用来诚实提醒的，清掉它却只能作假。跳过就是
/// 「这条我认了，不算我做过」。
///
/// 只对「`isHabitInstance == true` 且未完成」的任务有效；普通任务、已完成的实例、
/// id 不存在都返回 false 且 `db` 不变。有效时只做一件事：移除这条任务。
/// **不改计数、不改「上次推进」、不动游标**——当期实例被跳过后同一周期内不会复活，
/// 正是因为游标早已记着"这个周期生成过了"（去重靠游标，不靠扫描任务）。
/// 刻意只做单条、不做「一键清掉全部欠账」：每跳一条都要右键一次，这个摩擦是有意保留的。
@discardableResult
public func skipHabitInstance(_ taskID: UUID, in db: inout Database) -> Bool {
    guard let i = db.tasks.firstIndex(where: { $0.id == taskID }),
          db.tasks[i].isHabitInstance == true, !db.tasks[i].isDone else { return false }
    db.tasks.remove(at: i)
    return true
}
