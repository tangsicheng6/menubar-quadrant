import Foundation

// MARK: - 编辑普通任务：标题 / 删除 / 计划日期 / 时间段
//
// 界面（双击标题、右键菜单、行内编辑）只转发到这里；规则都在 Core，测试才够得着。
// 返回 Bool 的函数：true = `db` 真的变了；找不到 / 被拒绝 / 没变化 = false 且 `db` 不变。
//
// ## 习惯实例（`isHabitInstance == true`）只能改标题
//
// 习惯实例的 `plannedDate` **就是它所属的周期起点**（daily = 当天 0 点，weekly = 周一 0 点），
// 生成游标（`Project.habitGeneratedThrough`）记的也是周期。改它的日期会让"这条属于哪个周期"和
// 游标、欠账判断（`isHabitInstanceOverdue`）、取消归档的"本周期有没有实例"检查互相打架，
// 所以日期（和时间段）一律拒绝。删除同理：它已经有语义更准确的「跳过（不算完成）」
// （`skipHabitInstance`）。标题只是显示文字，改了只影响这一条（比如「学音标 · 第 3 课」），
// 不碰项目、计数、游标。

private func task(_ id: UUID, in db: Database) -> Int? {
    db.tasks.firstIndex(where: { $0.id == id })
}

/// 改标题：去首尾空白，空 → 拒绝（保留原标题）；id 不存在 / 标题没变 → false。习惯实例也可以改。
@discardableResult
public func renameTask(_ taskID: UUID, to title: String, in db: inout Database) -> Bool {
    guard let name = clean(title), let i = task(taskID, in: db),
          db.tasks[i].title != name else { return false }
    db.tasks[i].title = name
    return true
}

/// 删除一条任务。id 不存在 → false；习惯实例 → false（请用 `skipHabitInstance`）。
///
/// **删除已完成且关联了项目的任务时，不动项目的 `doneCount`，也不动 `lastProgressedAt`。**
/// 删记录不等于"没做过"：那次打勾确实发生了，进度是真的。用户若觉得数字多了，
/// 用项目的「−1」或编辑项目改「已完成」去校准——那是他显式的意思，删任务不该隐式地扣。
/// （对比取消打勾：那是"这次其实没做"，所以回滚计数。）
@discardableResult
public func deleteTask(_ taskID: UUID, in db: inout Database) -> Bool {
    guard let i = task(taskID, in: db), db.tasks[i].isHabitInstance != true else { return false }
    db.tasks.remove(at: i)
    return true
}

/// 改计划日期（归一到当天 0 点，跟习惯实例、日程分层同一口径）。习惯实例 → false。
/// 新日期与原日期是同一天 → false（保留原来的具体时刻，不白白改数据）。
@discardableResult
public func setTaskPlannedDate(_ taskID: UUID, to date: Date, calendar: Calendar,
                               in db: inout Database) -> Bool {
    guard let i = task(taskID, in: db), db.tasks[i].isHabitInstance != true else { return false }
    let day = calendar.startOfDay(for: date)
    if let old = db.tasks[i].plannedDate, calendar.startOfDay(for: old) == day { return false }
    db.tasks[i].plannedDate = day
    return true
}

/// 改时间段（自由文本，如「9:00–11:00」）。去首尾空白；**空字符串 = 清空**（置 nil）。
/// 习惯实例 → false；没变化 → false。
@discardableResult
public func setTaskTimeSlot(_ taskID: UUID, to slot: String, in db: inout Database) -> Bool {
    guard let i = task(taskID, in: db), db.tasks[i].isHabitInstance != true else { return false }
    let new = clean(slot)
    guard db.tasks[i].timeSlot != new else { return false }
    db.tasks[i].timeSlot = new
    return true
}

/// 行内编辑「保存」：标题 + 日期 + 时间段一起应用，在副本上做、真的变了才写回。
/// - 标题去空白后为空 → 这一项不保存（保留原标题），其余照常；
/// - 习惯实例只处理标题，传进来的日期 / 时间段忽略。
/// 返回是否真的改了；`dateChanged` 供界面决定要不要提示"改到筛选范围外"。
public struct TaskEditResult: Equatable, Sendable {
    public var changed: Bool
    public var dateChanged: Bool
    public init(changed: Bool, dateChanged: Bool) { self.changed = changed; self.dateChanged = dateChanged }
}

public func editTask(_ taskID: UUID, title: String, plannedDate: Date, timeSlot: String,
                     calendar: Calendar, in db: inout Database) -> TaskEditResult {
    guard let i = task(taskID, in: db) else { return TaskEditResult(changed: false, dateChanged: false) }
    var work = db
    renameTask(taskID, to: title, in: &work)
    var dateChanged = false
    if work.tasks[i].isHabitInstance != true {
        dateChanged = setTaskPlannedDate(taskID, to: plannedDate, calendar: calendar, in: &work)
        setTaskTimeSlot(taskID, to: timeSlot, in: &work)
    }
    let changed = work != db
    if changed { db = work }
    return TaskEditResult(changed: changed, dateChanged: dateChanged)
}

// MARK: - 「改日期」菜单的选项与"改到筛选范围外"的提示

public struct DateChoice: Equatable, Sendable {
    public var title: String
    public var date: Date
}

private let weekdayNames = ["日", "一", "二", "三", "四", "五", "六"]   // calendar.weekday 1 = 周日

private func weekdayName(_ date: Date, _ calendar: Calendar) -> String {
    "周" + weekdayNames[calendar.component(.weekday, from: date) - 1]
}

/// 右键「改日期」子菜单的选项：今天 / 明天 / 后天 / 本周剩下的几天（「周五 10/23」）/ 下周一。
/// 本周按 `calendar.firstWeekday`（周一）算；后天之后没有本周剩余天、或下周一已经出现过
/// （周六 / 周日时它就是明天 / 后天）时不重复列。「选择日期…」由界面自己追加。
public func dateChoices(now: Date, calendar: Calendar) -> [DateChoice] {
    let today = calendar.startOfDay(for: now)
    func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today) ?? today }
    func md(_ d: Date) -> String {
        let c = calendar.dateComponents([.month, .day], from: d)
        return "\(c.month ?? 0)/\(c.day ?? 0)"
    }
    var out = [DateChoice(title: "今天", date: today),
               DateChoice(title: "明天", date: day(1)),
               DateChoice(title: "后天", date: day(2))]
    let weekEnd = calendar.dateInterval(of: .weekOfYear, for: today)?.end ?? day(7)
    var n = 3
    while day(n) < weekEnd {
        out.append(DateChoice(title: "\(weekdayName(day(n), calendar)) \(md(day(n)))", date: day(n)))
        n += 1
    }
    // 下周一 = 本周的结束；周六 / 周日时它已经是"后天" / "明天"
    if weekEnd > day(2) {
        out.append(DateChoice(title: "下周一 \(md(weekEnd))", date: weekEnd))
    }
    return out
}

/// 把未完成任务改到 `newDate` 之后，如果它**不在当前筛选的显示范围内**（日程页只显示今天 / 本周，
/// 改到下周的任务会从界面上消失，用户会以为丢了），返回一行提示；在范围内返回 nil。
/// 象限页显示所有未完成任务，所以提示总是指向那里；日期落在本周但筛选是「今天」时，顺带说「本周」。
public func dateChangeNotice(newDate: Date, scope: ScheduleScope,
                             now: Date, calendar: Calendar) -> String? {
    let probe = TaskItem(title: "", plannedDate: newDate)
    guard let l = layer(for: probe, now: now, calendar: calendar) else {
        return "已改到 \(noticeDate(newDate, calendar))，可在「象限」页看到"
    }
    let visible = scope == .thisWeek || l == .today
    if visible { return nil }
    return "已改到 \(noticeDate(newDate, calendar))，可在「本周」或「象限」页看到"
}

private func noticeDate(_ date: Date, _ calendar: Calendar) -> String {
    let c = calendar.dateComponents([.month, .day], from: date)
    return "\(c.month ?? 0)月\(c.day ?? 0)日 \(weekdayName(date, calendar))"
}
