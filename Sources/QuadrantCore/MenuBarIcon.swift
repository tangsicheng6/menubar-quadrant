import Foundation

/// 菜单栏「四点呼吸」图标的纯数学部分：给定四个象限的任务数，算出四个点各自
/// 该画多大。下沉到这里（而不是留在 QuadrantApp 里跟 NSImage 绘制代码混在
/// 一起）的原因跟这个项目里其他"取数/判定规则" 一样——`QuadrantTests` 是不依赖 XCTest 的
/// SwiftPM 可执行文件，只够得着 `QuadrantCore`，这段"数字→尺寸"的换算需要断言
/// 覆盖，必须放在测试能看见的地方。真正的 `NSBezierPath` 画圆留在 App 层，
/// 那部分没有可测的逻辑，纯粹是照着这里算出来的直径描一个圆。
///
/// 四个字段名直接对应 `Quadrant` 的四个 case，不隐含任何"显示顺序"——
/// 图标在 2×2 网格里怎么摆（左上/右上/左下/右下）是 App 层画图时才决定的事，
/// 这里只管"这个象限该多大"，不管"这个象限画在哪个格子"。
public struct QuadrantDotDiameters: Equatable, Sendable {
    public let urgentImportant: Double
    public let importantNotUrgent: Double
    public let urgentNotImportant: Double
    public let neither: Double

    public init(urgentImportant: Double, importantNotUrgent: Double,
                urgentNotImportant: Double, neither: Double) {
        self.urgentImportant = urgentImportant
        self.importantNotUrgent = importantNotUrgent
        self.urgentNotImportant = urgentNotImportant
        self.neither = neither
    }

    /// 按 `Quadrant` 取对应的直径，供 App 层按象限枚举取值时用，不用在
    /// 调用点手写一遍 switch。
    public func value(for quadrant: Quadrant) -> Double {
        switch quadrant {
        case .urgentImportant:    return urgentImportant
        case .importantNotUrgent: return importantNotUrgent
        case .urgentNotImportant: return urgentNotImportant
        case .neither:            return neither
        }
    }
}

/// 四个象限的任务数 → 四个点各自的直径（单位：图标边长的比例，比如 0.44
/// 配 18pt 画布就是 7.92pt）。
///
/// 尺寸规则：
/// - 计数为 0 → 直径固定为 `minDiameter`，**不是**按比例算出来的接近 0 的值——
///   骨架（四个点的位置）必须一直在，图标形状不会因为某格清零就变得七零八落。
///   调用方（画图那一侧）应该额外把这种情况画得更透明，表示"这格是空的"，
///   这一层不归这个函数管，这里只给尺寸。
/// - 非 0 → 在 `minDiameter` 和 `maxDiameter` 之间线性插值，以四个数里的
///   **最大值**为满格基准——这是相对比例，不是写死的"多少条算爆表"。计数
///   等于最大值的那个（或并列最大的几个）直接给 `maxDiameter`，不经过除法，
///   避免浮点舍入让"最大值应该精确等于 maxDiameter"这条断言因为 ULP 误差
///   而失败。
///
/// 只要有一个计数 > 0，`maxCount` 就必然 > 0，除法分母不会是 0；四个计数
/// 全为 0 时走的是上面第一条分支，根本不会进入除法，所以不存在除零路径。
public func quadrantDotDiameters(
    urgentImportant: Int,
    importantNotUrgent: Int,
    urgentNotImportant: Int,
    neither: Int,
    minDiameter: Double = 0.13,
    maxDiameter: Double = 0.44
) -> QuadrantDotDiameters {
    let counts = [urgentImportant, importantNotUrgent, urgentNotImportant, neither]
    let maxCount = counts.max() ?? 0

    func diameter(_ n: Int) -> Double {
        guard n > 0 else { return minDiameter }
        if n == maxCount { return maxDiameter }
        let ratio = Double(n) / Double(maxCount)
        return minDiameter + ratio * (maxDiameter - minDiameter)
    }

    return QuadrantDotDiameters(
        urgentImportant: diameter(urgentImportant),
        importantNotUrgent: diameter(importantNotUrgent),
        urgentNotImportant: diameter(urgentNotImportant),
        neither: diameter(neither)
    )
}

/// 接受 `[Quadrant: Int]` 的便利重载，直接对接
/// `Database.unfinishedTodayCounts(now:calendar:)` 的返回值，调用点不用手动
/// 拆四个字段。缺失的 key 按 0 处理。
public func quadrantDotDiameters(
    counts: [Quadrant: Int],
    minDiameter: Double = 0.13,
    maxDiameter: Double = 0.44
) -> QuadrantDotDiameters {
    quadrantDotDiameters(
        urgentImportant: counts[.urgentImportant] ?? 0,
        importantNotUrgent: counts[.importantNotUrgent] ?? 0,
        urgentNotImportant: counts[.urgentNotImportant] ?? 0,
        neither: counts[.neither] ?? 0,
        minDiameter: minDiameter,
        maxDiameter: maxDiameter
    )
}
