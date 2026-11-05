import Foundation

// MARK: - 习惯实例 / 项目行的展示规则（界面只调用这里，不自己算）
//
// ## 「欠没欠」按周期判断，不按 plannedDate 判断
//
// 习惯实例的 `plannedDate` 是**周期起点**：daily = 当天 0 点，weekly = 当周周一 0 点。
// 直觉写法 `plannedDate < 今天` 对 daily 碰巧成立，对 weekly 是错的：用户周三建一个
// 每周项目，当期实例的 plannedDate 是本周一，早于「今天」，会被错标成「欠 · 周一」，
// 但它属于本周，根本没欠。
//
// 正确的问法是「这条实例**所在的周期**结束了没有」，等价于：
// plannedDate 早于**当前周期的起点**（daily = 今天 0 点；weekly = 本周一 0 点）。
// 复用 `habitPeriodStart`，保证"生成"和"判欠"用同一套周期口径。

/// 一条习惯实例所在的周期是否已经结束（= 欠账）。
/// - `cadence` 取项目**当前**的节奏。节奏被改过的旧实例按新节奏判，是已知的小误差
///   （实例上没存生成时的节奏；改成 irregular 后按 daily 口径兜底）。
public func isHabitInstanceOverdue(plannedDate: Date, cadence: Cadence,
                                   now: Date, calendar: Calendar) -> Bool {
    plannedDate < habitPeriodStart(of: now, cadence: cadence, calendar: calendar)
}

/// 习惯实例的副行内容。
public struct HabitInstanceLabel: Equatable, Sendable {
    public var text: String?
    /// 欠账（周期已结束且没打勾）——界面用来上橙色
    public var isOverdue: Bool
    public init(text: String?, isOverdue: Bool) { self.text = text; self.isOverdue = isOverdue }
}

public extension Cadence {
    /// 界面用的中文名
    var displayName: String {
        switch self {
        case .daily: return "每天"
        case .weekly: return "每周"
        case .irregular: return "不定"
        }
    }
}

public extension Project {
    /// 进度条的填充比例 0...1：数量制按 done/target，否则按手动百分比。
    var progressFraction: Double {
        if let t = targetCount, t > 0 {
            return min(max(Double(effectiveDoneCount) / Double(t), 0), 1)
        }
        return min(max(Double(progress) / 100.0, 0), 1)
    }

    /// 数量制才有：「12 / 48」
    var countLabel: String? {
        guard let t = targetCount else { return nil }
        return "\(min(effectiveDoneCount, t)) / \(t)"
    }
}

private func dateText(_ date: Date, calendar: Calendar) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.dateFormat = "M月d日 EEE"          // 10月16日 周四
    return f.string(from: date)
}

/// 习惯实例的副行：
/// - 当期、未完成：「每天 · 12/48」/「每周」（数量制才有进度）
/// - 周期已结束且未完成（欠账）：「欠 · 10月16日 周四」；weekly 是「欠 · 10月13日 周一那周」
/// - 已完成的往期实例：只写日期，不带「欠」（已经还清了）
/// 项目现在是 irregular（节奏被改过）且是当期时，`text` 为 nil，让调用方走通用的项目副行。
public func habitInstanceLabel(task: TaskItem, project: Project,
                               now: Date, calendar: Calendar) -> HabitInstanceLabel {
    let cadence = project.effectiveCadence
    let planned = task.plannedDate ?? now
    let past = isHabitInstanceOverdue(plannedDate: planned, cadence: cadence,
                                      now: now, calendar: calendar)
    if past {
        var day = dateText(planned, calendar: calendar)
        if cadence == .weekly { day += "那周" }
        if task.isDone { return HabitInstanceLabel(text: day, isOverdue: false) }
        return HabitInstanceLabel(text: "欠 · \(day)", isOverdue: true)
    }
    var parts: [String] = []
    if cadence.isHabit { parts.append(cadence.displayName) }
    if let t = project.targetCount {
        parts.append("\(min(project.effectiveDoneCount, t))/\(t)")
    }
    return HabitInstanceLabel(text: parts.isEmpty ? nil : parts.joined(separator: " · "),
                              isOverdue: false)
}
