import AppKit
import QuadrantCore

/// 菜单栏「四点呼吸」图标——把 `QuadrantCore.quadrantDotDiameters` 算出来的
/// 四个比例值，画成一枚 18×18pt 的模板图像。
///
/// 这层只做「怎么画」，不做「算多大」——数字换算的规则（0 走常量分支、
/// 非零按最大值线性插值……）全在 `QuadrantCore/MenuBarIcon.swift` 里，
/// 已经被 `QuadrantTests` 覆盖。这里唯一自己决定的事是**四个点摆在
/// 2×2 网格的哪个格子**：
///
///   左上 = 紧急·重要      右上 = 重要·不紧急
///   左下 = 紧急·不重要    右下 = 都不
///
/// 这个摆法故意跟数学意义上的「象限」（紧急在上排、重要在左列那种布局）
/// 不一样，而是照抄面板里两处已有的展示顺序——`QuadrantGridView.cells`
/// 的 2×2 排布、`ScheduleView.groups` 的分组顺序——都是「紧急重要 →
/// 重要不紧急 → 紧急不重要 → 都不」。图标跟应用其它地方用同一套「格子
/// 顺序」，用户不用为了菜单栏图标单独学一套新的空间记忆。
enum MenuBarIconRenderer {
    /// 图标画布边长。18pt 是 macOS 菜单栏的标准内容高度，图标铺满整个高度，
    /// 不留额外的画布留白（跟按钮之间的间距是另一码事，见 AppDelegate.refreshIcon）。
    static let canvasSize: CGFloat = 18

    /// 计数为 0 的象限，点还在（骨架不能因为清零就缺一角），但要降到这个不
    /// 透明度，跟非零的点区分开——一眼能看出「这格是空的」。
    static let emptyOpacity: CGFloat = 0.25

    /// 四个点的固定圆心位置（画布坐标，原点在左下，未翻转的 AppKit 默认坐标系）。
    /// 位置永远不变，只有半径随计数变化——这样图标在计数变化时是「呼吸」
    /// （大小起伏），不是「跳动」（位置也跟着变）。
    ///
    /// inset 的取值要同时满足两条：
    /// 1. 不裁边：`inset >= maxDiameter/2`，否则计数拉满时点会被画布边缘切掉。
    ///    `maxDiameter` 默认 0.44（见 QuadrantCore），换算成像素是
    ///    `0.44 * 18 = 7.92pt`，半径 3.96pt。
    /// 2. 不重叠：同一行/列两个都拉满时，圆心间距要大于 `maxDiameter` 本身，
    ///    否则两个最大号的点会咬到一起。圆心间距 = `canvas - 2*inset`。
    ///
    /// 取 `inset = canvas * 0.25`（18pt 画布下是 4.5pt）：裁边余量
    /// `4.5 - 3.96 = 0.54pt`，重叠余量 `(18 - 9) - 7.92 = 1.08pt`，两条都有
    /// 正的安全边界。这两个数字是按画布尺寸推出来的，不是随手取的。
    private static let insetRatio: CGFloat = 0.25

    private static func center(for quadrant: Quadrant, canvas: CGFloat) -> CGPoint {
        let inset = canvas * insetRatio
        let near = inset
        let far = canvas - inset
        switch quadrant {
        case .urgentImportant:    return CGPoint(x: near, y: far)   // 左上
        case .importantNotUrgent: return CGPoint(x: far,  y: far)   // 右上
        case .urgentNotImportant: return CGPoint(x: near, y: near)  // 左下
        case .neither:            return CGPoint(x: far,  y: near)  // 右下
        }
    }

    /// 渲染入口。`counts` 直接吃 `Database.unfinishedTodayCounts(now:calendar:)`
    /// 的返回值——四个 key 齐全，缺失的按 0 处理（`quadrantDotDiameters(counts:)`
    /// 已经这么约定了）。
    ///
    /// **未归类任务不出现在这个函数的输入里，这是刻意的。**`unfinishedTodayCounts`
    /// 从 Core 层就把 `quadrant == nil` 的任务排除在四个象限计数之外（见
    /// `Scheduling.swift` 里那条函数的注释），未归类任务只计入菜单栏数字 N，
    /// 不会让任何一个点变大。调用方（`AppDelegate.refreshIcon`）不需要、也不应该
    /// 再额外传未归类的数量进来——以后如果有人想「顺手」把未归类也塞进某个点的
    /// 计数里，请先去看 Scheduling.swift 里那条注释，这不是遗漏。
    static func image(counts: [Quadrant: Int]) -> NSImage {
        let diameters = quadrantDotDiameters(counts: counts)
        let size = NSSize(width: canvasSize, height: canvasSize)

        let image = NSImage(size: size, flipped: false) { rect in
            for quadrant in Quadrant.allCases {
                let count = counts[quadrant] ?? 0
                let diameter = diameters.value(for: quadrant) * rect.width
                let c = center(for: quadrant, canvas: rect.width)
                let dotRect = CGRect(x: c.x - diameter / 2, y: c.y - diameter / 2,
                                      width: diameter, height: diameter)
                // 模板图像只看 alpha 通道，颜色本身（黑/白）无所谓——系统会按
                // 深浅色菜单栏、以及被点击时的高亮状态自动重新着色。
                NSColor.black.withAlphaComponent(count > 0 ? 1.0 : emptyOpacity).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }
            return true
        }
        // 必须设成模板图像：纯文本标题做不到「浅色/深色菜单栏自动适配」和
        // 「菜单栏项被点击时高亮反色」，这正是换成自绘图标的理由之一。
        // NSImage(size:flipped:drawingHandler:) 画的是矢量路径，系统按需要的
        // backing scale 重新调用 drawingHandler，Retina 下不会糊。
        image.isTemplate = true
        return image
    }
}
