import Foundation

public enum Quadrant: String, Codable, CaseIterable, Sendable {
    case urgentImportant, urgentNotImportant, importantNotUrgent, neither

    public var rank: Int {
        switch self {
        case .urgentImportant:    return 0
        case .urgentNotImportant: return 1
        case .importantNotUrgent: return 2
        case .neither:            return 3
        }
    }
}

public struct TaskItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var quadrant: Quadrant?        // nil = 未归类
    public var plannedDate: Date?         // nil = 尚未安排
    public var timeSlot: String?          // 如 "9:00–11:00"
    public var projectID: UUID?
    public var completedAt: Date?
    /// 是否由习惯型项目自动生成的当期实例（见 `Habits.swift`）。
    /// **必须是可选类型**：旧数据里没有这个键，Swift 合成的 Codable 对可选字段用
    /// `decodeIfPresent`，缺键得 nil；改成非可选，旧 db.json 会解码失败 →
    /// 走损坏恢复 → 用户的库被改名备份、以空库启动。界面层靠它给逾期实例显示日期。
    public var isHabitInstance: Bool?
    /// 这条任务打勾时**实际**给所属项目的 `doneCount` 加了多少（封顶后可能小于 stepSize，
    /// 甚至为 0）。取消打勾只减这个值，然后清回 nil——否则封顶截断过的打勾会在取消时被
    /// 全额扣减，计数无上界地漂移。同样必须是可选类型（旧数据没有此键）。
    /// nil + 已完成 = 旧数据或此字段上线前勾掉的任务：取消时**不减**（不知道当初加了
    /// 多少，宁可少减也不多减；计数偏高时用户可手动 −1 修正）。
    public var countedDelta: Int?

    public init(id: UUID = UUID(), title: String, quadrant: Quadrant? = nil,
                plannedDate: Date? = nil, timeSlot: String? = nil,
                projectID: UUID? = nil, completedAt: Date? = nil,
                isHabitInstance: Bool? = nil, countedDelta: Int? = nil) {
        self.id = id; self.title = title; self.quadrant = quadrant
        self.plannedDate = plannedDate; self.timeSlot = timeSlot
        self.projectID = projectID; self.completedAt = completedAt
        self.isHabitInstance = isHabitInstance; self.countedDelta = countedDelta
    }

    public var isDone: Bool { completedAt != nil }
}

/// 项目的节奏。`daily` / `weekly` 是习惯型项目（自动生成当期任务），
/// `irregular` 是原来那种项目（不自动生成）。
public enum Cadence: String, Codable, CaseIterable, Sendable {
    case daily, weekly, irregular

    public var isHabit: Bool { self != .irregular }

    /// 「上次推进」变橙的天数阈值：节奏越密，越早该出声。
    public var staleThresholdDays: Int {
        switch self {
        case .daily:     return 2
        case .weekly:    return 8
        case .irregular: return 14
        }
    }
}

public struct Project: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var progress: Int              // 0–100，手动设置（无 targetCount 时使用）
    public var lastProgressedAt: Date?    // 自动维护
    public var isActive: Bool

    // MARK: 长期项目扩展字段
    //
    // **以下全部必须是可选类型，不许改成非可选、不许给"默认值"代替可选。**
    // 旧 db.json 里的项目只有上面五个键。合成的 Codable 对可选字段用
    // `decodeIfPresent`：缺键 → nil，解码照常成功。字段一旦非可选，缺键就抛
    // keyNotFound → `Store.loadOrRecover()` 判定库损坏 → 把用户的 db.json 改名备份、
    // 以空库启动，所有任务从界面上消失。（属性默认值对解码没有帮助。）

    /// nil = 旧数据 = `irregular`。读取一律走 `effectiveCadence`。
    public var cadence: Cadence?
    /// 总数（如 48 个音标）。有值 → 数量制；nil → 沿用百分比 `progress`。
    public var targetCount: Int?
    /// 已完成数量。nil 视为 0。
    public var doneCount: Int?
    /// 每次打勾加多少。nil 视为 1。
    public var stepSize: Int?
    /// 建项目的时间。习惯型项目生成实例时据此保证绝不追溯到建立之前。
    public var createdAt: Date?
    /// 习惯实例「已生成到哪个周期」（该周期的起点）。幂等与补账都靠它，
    /// 不靠扫描现有任务——用户删掉的实例不该被复活。见 `Habits.swift`。
    public var habitGeneratedThrough: Date?

    public init(id: UUID = UUID(), title: String, progress: Int = 0,
                lastProgressedAt: Date? = nil, isActive: Bool = true,
                cadence: Cadence? = nil, targetCount: Int? = nil,
                doneCount: Int? = nil, stepSize: Int? = nil,
                createdAt: Date? = nil, habitGeneratedThrough: Date? = nil) {
        self.id = id; self.title = title; self.progress = progress
        self.lastProgressedAt = lastProgressedAt; self.isActive = isActive
        self.cadence = cadence; self.targetCount = targetCount
        self.doneCount = doneCount; self.stepSize = stepSize
        self.createdAt = createdAt; self.habitGeneratedThrough = habitGeneratedThrough
    }

    /// 旧数据没有节奏字段 → irregular。
    public var effectiveCadence: Cadence { cadence ?? .irregular }
    public var isHabit: Bool { effectiveCadence.isHabit }
    /// 缺省 1；非正数也按 1 处理（防止手改数据导致打勾不动或倒着走）。
    public var effectiveStepSize: Int { max(stepSize ?? 1, 1) }
    public var effectiveDoneCount: Int { max(doneCount ?? 0, 0) }
    /// 数量制：有 targetCount。
    public var isQuantified: Bool { targetCount != nil }
    /// 数量制且已达标。
    public var isTargetReached: Bool {
        guard let t = targetCount else { return false }
        return effectiveDoneCount >= t
    }
    /// 「上次推进」变橙的阈值，随节奏变。
    public var staleThresholdDays: Int { effectiveCadence.staleThresholdDays }
}

public struct Database: Codable, Equatable, Sendable {
    public var tasks: [TaskItem]
    public var projects: [Project]
    public init(tasks: [TaskItem] = [], projects: [Project] = []) {
        self.tasks = tasks; self.projects = projects
    }
}
