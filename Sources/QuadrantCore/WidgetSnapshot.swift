import Foundation

// MARK: - 桌面小组件显示什么
//
// 纯函数：库 + 时刻 → 一份可直接画的快照。小组件不生成习惯实例（新任务的 id 是随机的，
// 它生成的跟 app 生成的对不上），跨天后由 app 生成并通知它刷新。

public struct WidgetRow: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var subtitle: String?
    /// 欠账——副行上橙色
    public var isOverdue: Bool
    public var isDone: Bool
}

public struct WidgetGroup: Equatable, Sendable {
    public var quadrant: Quadrant?
    public var title: String
    /// 今天未完成的总数，跟面板同口径（不是显示出来的行数）
    public var count: Int
    public var rows: [WidgetRow]
    /// 因为放不下而没显示的行数（未完成的）。习惯欠账的折叠不算在这里，写在那一行的「另欠 N 条」
    public var hiddenCount: Int
}

public struct WidgetProject: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    /// nil = 没有进度可言（没设总数的习惯），不画进度条——它永远是 0%，画出来像是没动过
    public var fraction: Double?
    /// 「12 / 48」「40%」，没设总数的习惯写节奏「每天」「每周」
    public var label: String
    public var isReached: Bool
    public var isStale: Bool
}

public struct WidgetSnapshot: Equatable, Sendable {
    /// 跟菜单栏数字同口径
    public var unfinishedCount: Int
    /// 只含有内容的分组，顺序同面板
    public var groups: [WidgetGroup]
    public var projects: [WidgetProject]
    public var hiddenProjectCount: Int
    /// 有刚完成、过一会儿就要收起的行时，收起的时刻；小组件据此排下一次刷新
    public var nextChange: Date?
}

/// 刚完成的行留多久：点错了来得及在原地再点一下取消。
public let widgetRecentDoneSeconds: TimeInterval = 60

/// 五个分组的顺序与名字，顺序跟日程页一致（日程页的标题是拉宽字距的写法，各自维护）。
public let scheduleGroupTitles: [(quadrant: Quadrant?, title: String)] = [
    (.urgentImportant, "紧急 · 重要"), (.importantNotUrgent, "重要 · 不紧急"),
    (.urgentNotImportant, "紧急 · 不重要"), (.neither, "都不"), (nil, "未归类"),
]

public func widgetSnapshot(of db: Database, now: Date, calendar: Calendar) -> WidgetSnapshot {
    let projects = Dictionary(db.projects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var nextChange: Date?

    /// 刚完成、且没完成的话本来就在「今天」里的
    func recentlyDone(_ t: TaskItem) -> Bool {
        guard let done = t.completedAt else { return false }
        let expires = done.addingTimeInterval(widgetRecentDoneSeconds)
        guard expires > now else { return false }
        var undone = t
        undone.completedAt = nil
        guard layer(for: undone, now: now, calendar: calendar) == .today else { return false }
        nextChange = min(nextChange ?? expires, expires)
        return true
    }

    func row(_ t: TaskItem, owed: Int) -> WidgetRow {
        var text: String?
        var overdue = false
        if let pid = t.projectID, let p = projects[pid] {
            if t.isHabitInstance == true {
                let l = habitInstanceLabel(task: t, project: p, now: now, calendar: calendar)
                text = l.text
                overdue = l.isOverdue
            } else {
                text = t.timeSlot.map { "\(p.title) · \($0)" } ?? p.title
            }
        } else {
            text = t.timeSlot
        }
        if owed > 0 { text = (text.map { "\($0) · " } ?? "") + "另欠 \(owed) 条"; overdue = true }
        return WidgetRow(id: t.id, title: t.title, subtitle: text, isOverdue: overdue, isDone: t.isDone)
    }

    var groups: [WidgetGroup] = []
    for (quadrant, title) in scheduleGroupTitles {
        let mine = db.tasks.filter { $0.quadrant == quadrant }
        let open = mine.filter { layer(for: $0, now: now, calendar: calendar) == .today }

        // 同一个习惯攒了很多条时只占一行（最近那一期），其余写成「另欠 N 条」——
        // 小组件就这么大，十几条一模一样的会把别的事全挤掉。打勾勾的是显示的这一条。
        var latest: [UUID: TaskItem] = [:]
        var total: [UUID: Int] = [:]
        for t in open where t.isHabitInstance == true {
            guard let pid = t.projectID else { continue }
            total[pid, default: 0] += 1
            if let cur = latest[pid],
               (cur.plannedDate ?? .distantPast) >= (t.plannedDate ?? .distantPast) { continue }
            latest[pid] = t
        }
        var rows: [WidgetRow] = []
        for t in mine {
            if t.isDone {
                if recentlyDone(t) { rows.append(row(t, owed: 0)) }
                continue
            }
            guard layer(for: t, now: now, calendar: calendar) == .today else { continue }
            if t.isHabitInstance == true, let pid = t.projectID {
                guard latest[pid]?.id == t.id else { continue }
                rows.append(row(t, owed: (total[pid] ?? 1) - 1))
            } else {
                rows.append(row(t, owed: 0))
            }
        }
        guard !rows.isEmpty else { continue }
        groups.append(WidgetGroup(quadrant: quadrant, title: title, count: open.count,
                                  rows: rows, hiddenCount: 0))
    }

    // 达标的排最后：版面不够时先让还在跑的露出来
    let active = db.projects.filter(\.isActive)
    let shown = (active.filter { !$0.isTargetReached } + active.filter(\.isTargetReached)).map { p -> WidgetProject in
        let stale: Bool
        if case .stale = progressState(for: p, now: now, calendar: calendar) { stale = true } else { stale = false }
        let noProgress = p.isHabit && !p.isQuantified
        let label = noProgress ? p.effectiveCadence.displayName
            : p.countLabel ?? "\(Int((p.progressFraction * 100).rounded()))%"
        return WidgetProject(id: p.id, title: p.title, fraction: noProgress ? nil : p.progressFraction, label: label,
                             isReached: p.isTargetReached, isStale: stale && !p.isTargetReached)
    }
    return WidgetSnapshot(unfinishedCount: db.unfinishedTodayCount(now: now, calendar: calendar),
                          groups: groups, projects: shown, hiddenProjectCount: 0, nextChange: nextChange)
}

public extension WidgetSnapshot {
    var rowCount: Int { groups.reduce(0) { $0 + $1.rows.count } }

    /// 裁到最多 `rows` 行、`projects` 个长期项目。每组先保一行（按分组顺序），剩下的轮流一组一行地加——
    /// 不让第一组把整块版面吃光。没显示的条数记在 `hiddenCount` 里。
    func trimmed(rows limit: Int, projects projectLimit: Int) -> WidgetSnapshot {
        var quota = [Int](repeating: 0, count: groups.count)
        var left = max(limit, 0)
        var progressed = true
        while left > 0 && progressed {
            progressed = false
            for i in groups.indices where left > 0 && quota[i] < groups[i].rows.count {
                quota[i] += 1; left -= 1; progressed = true
            }
        }
        var copy = self
        for i in groups.indices {
            copy.groups[i].rows = Array(groups[i].rows.prefix(quota[i]))
            copy.groups[i].hiddenCount += groups[i].rows.dropFirst(quota[i]).filter { !$0.isDone }.count
        }
        copy.projects = Array(projects.prefix(max(projectLimit, 0)))
        copy.hiddenProjectCount += projects.count - copy.projects.count
        return copy
    }
}
