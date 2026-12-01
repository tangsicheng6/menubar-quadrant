import SwiftUI
import UniformTypeIdentifiers
import QuadrantCore

/// 日程页拖拽排序用的拖拽载荷。
///
/// 刻意**不**沿用象限页的 `String`（`t.id.uuidString`）：日程页每个分组底部
/// 有一个 `TextField`（"加一件事…"），而 AppKit 的文本框会接收纯文本拖放——
/// 用 String 当载荷的话，任务被拖到输入框那一行上，UUID 字符串有可能直接被
/// 文本框吃掉、插进输入框里，而不是触发"放到该组末尾"。用 `.json` 类型的
/// Codable 载荷，文本框不认，拖放会落到外层的 `dropDestination` 上。
/// 象限页那边的拖拽（String 载荷）原样不动。
struct TaskDragItem: Codable, Transferable, Equatable {
    let id: UUID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

func dotColor(_ q: Quadrant?) -> Color? {
    switch q {
    case .urgentImportant:    return .red
    case .urgentNotImportant: return .orange
    case .importantNotUrgent: return .blue
    case .neither:            return .gray
    case nil:                 return nil          // 未归类：不画圆点
    }
}

func progressText(_ s: ProgressState) -> (String, Color) {
    switch s {
    case .neverStarted:      return ("尚未开始", .secondary)
    case .normal(let d):     return (d == 0 ? "今天推进过" : "上次推进 \(d) 天前", .secondary)
    case .stale(let d):      return ("上次推进 \(d) 天前", .orange)
    }
}

struct TaskRow: View {
    let task: TaskItem
    let subtitle: String?
    let subtitleColor: Color
    /// 非 nil 时，标题区（不含圆点）可以被按住拖动——日程页未完成任务用它做拖拽
    /// 排序；已完成折叠区的行不传，不可拖。
    ///
    /// **拖拽源只挂在标题区，刻意不盖住圆点。** 圆点是 26×26pt 的点击热区
    /// （`onTapGesture`），如果整行（含圆点）都是拖拽源，"单击圆点打勾"和
    /// "按住拖动"两种手势会落在同一块区域上竞争；把圆点排除在拖拽源之外，
    /// 两者在结构上就不可能互相误触——点圆点只会打勾，拖标题区不会碰到圆点。
    /// 代价：每行最左边那 26pt 不能用来起拖，要抓标题文字那一片。
    var dragItem: TaskDragItem? = nil
    /// 非 nil 时，双击标题区进入行内编辑。和拖拽源挂在同一块区域上——右键菜单的「编辑…」是
    /// 保证可用的入口，双击与拖拽共用同一块区域。
    var onDoubleTap: (() -> Void)? = nil
    let onToggle: () -> Void

    var body: some View {
        // 只有 CompletionDot 内部的热区能触发
        // onToggle（整行都可点会导致误触打勾）；行的其余部分（文字、Spacer）不挂任何手势，纯粹用来看。
        //
        // 已完成的任务（task.isDone）标题加删除线、整行变淡——这是它单纯从
        // task.isDone 派生的展示状态，不需要额外参数：调用方只管把已完成的
        // TaskItem 传进来，样式自动跟着变。圆点还是可以点，再点一下就是取消完成
        // （见 AppState.complete 的注释）。
        //
        // 垂直对齐：用 HStack(alignment: .firstTextBaseline)，不用 .center。
        //
        // 背景：标题不做单行截断（`.lineLimit(1)`）——日程页整行有 380pt 宽，
        // 标题被切尾巴会砍掉句末的动词（比如"明天去办公室拿表格然后提交"
        // 被切成"明天去办公室拿表格…"），所以改为按需换行、完整显示。
        //
        // 换行之后 `.center` 就不再成立了：它会把圆点对齐到"标题+副行"整块的
        // 垂直中心，标题一旦换到两行、三行，圆点会被越推越往下，看起来像是
        // 飘在文字中间偏低的位置，而不是跟着第一行走。`.firstTextBaseline` 解决
        // 的正是这个问题——它以 HStack 里 Text 的"第一行实际文字基线"为准对齐，
        // 不管标题后面还换了几行、有没有副行，圆点永远只跟第一行对齐，行为一致。
        //
        // CompletionDot 本身不是 Text，没有天然的基线可用，所以显式用
        // `.alignmentGuide(.firstTextBaseline)` 声明它的对齐点。
        //
        // 圆点与文字的视觉居中：如果直接用 `d[VerticalAlignment.center]`，
        // 圆点的垂直中心会跟标题第一行的**基线**对齐，但基线不是视觉中线——
        // 它是字形下缘那条线（不含下伸部），文字的视觉重心在基线往上大约半个
        // cap height 的地方，圆点会因此看起来偏低。
        //
        // 做法：把圆点的对齐目标从"基线"再往上抬半个 cap height——
        // `Typography.capHeight(ofSize:)` 按 `Typography.title` 这个实际字号
        // 查系统字体度量，不用硬编码常数。
        //
        // 符号方向：`.alignmentGuide(.firstTextBaseline)` 的返回值是"从本视图
        // 顶部往下量的距离"，报告一个比 `d[.center]` 更大的值会让 SwiftUI 把这个
        // 视图相对公共基线往上推。所以要把圆点往上移，必须是 **加** 上
        // capHeight/2，不是减——减号会让偏差翻倍。
        //
        // HStack 用 `.firstTextBaseline`（而不是 `.center`）——`.center` 只在标题单行时凑巧看起来对，
        // 标题一旦换行到两行、三行，`.center` 会把圆点拖去跟"标题+副行"整块的
        // 几何中心对齐，圆点会越换行越往下掉，不再跟第一行走。
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            CompletionDot(quadrant: task.quadrant, onToggle: onToggle)
                .alignmentGuide(.firstTextBaseline) { d in
                    d[VerticalAlignment.center] + Typography.capHeight(ofSize: Typography.title) / 2
                }

            VStack(alignment: .leading, spacing: 1) {
                Text(task.title).font(.system(size: Typography.title)).strikethrough(task.isDone)
                if let s = subtitle {
                    // 副行（"项目名 · 时间段"/"上次推进 N 天前"）保留单行截断，
                    // 跟标题不同处理——副行是补充信息，不是任务本身要执行的动作，
                    // 截断丢的信息价值远低于标题被切掉动词。让它也换行的话，长标题
                    // 换行 + 长副行换行会让同一行任务的高度组合爆炸式变化（2、3、4
                    // 行都可能），破坏列表的可扫描性；单行截断能把"这行占多高"限制
                    // 在"标题的行数"这一个变量上，副行本身的形状是可预测的一行。
                    Text(s).font(.system(size: Typography.subtitle)).foregroundStyle(subtitleColor)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            // 用 frame(maxWidth: .infinity) 撑满剩余宽度，让整片空白也属于
            // 标题区，可以当拖拽起点（不用 VStack + Spacer，以免改变基线对齐）。
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .modifier(RowDoubleTap(action: onDoubleTap))
            .modifier(RowDragSource(item: dragItem, title: task.title))
        }
        .opacity(task.isDone ? 0.5 : 1)
    }
}

/// 有 `action` 时双击触发；没有就原样返回（已完成区的行不受影响，也不挂多余的手势）。
private struct RowDoubleTap: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.onTapGesture(count: 2, perform: action)
        } else {
            content
        }
    }
}

/// 有 `item` 时把内容变成拖拽源；没有就原样返回，已完成区的行不受影响。
private struct RowDragSource: ViewModifier {
    let item: TaskDragItem?
    let title: String

    func body(content: Content) -> some View {
        if let item {
            content.draggable(item) {
                Text(title)
                    .font(.system(size: Typography.title))
                    .lineLimit(2)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .frame(maxWidth: 260, alignment: .leading)
            }
        } else {
            content
        }
    }
}

/// 「已完成 N 项」折叠摘要行。点一下切换展开/收起。日程页整页只用一个
/// 实例、绑定 `AppState.completedExpanded`——已完成项收成整页一个折叠区，
/// 所以只有一个绑定。
struct CompletedSummaryRow: View {
    let count: Int
    @Binding var expanded: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                .font(.system(size: Typography.tiny, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .center)   // 跟 CompletionDot 的热区（26pt）对齐
            Text("已完成 \(count) 项")
                .font(.system(size: Typography.subtitle))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { expanded.toggle() }
    }
}

/// 「打勾」唯一的触发区。视觉直径 10pt（6pt 太小，红橙难分辨；
/// 10pt 够大到颜色好认，又不会在 380pt 宽的紧凑行里
/// 显得突兀），套了一个 26×26pt 的透明热区——**修饰符顺序不能变**：
/// `.frame` 必须在 `.contentShape` 之前，顺序反了热区会退回到视觉大小，。热区比视觉大小
/// 每边多出 8pt（(26-10)/2）。
/// 鼠标悬停时圆点透明度变化，给出「这里能点」的反馈（选透明度而不是加描边，
/// 避免空心圆点悬停时看起来像多了一层边框）。
private struct CompletionDot: View {
    let quadrant: Quadrant?
    let onToggle: () -> Void
    @State private var hovering = false

    /// 视觉直径。
    private static let diameter: CGFloat = 10
    /// 空心圆点（未归类）的描边宽度：约为直径的 1/7；
    /// 描边围着圆走一整圈，太粗会显得笨重。
    private static let strokeWidth: CGFloat = 1.5
    /// 热区：26×26pt，让四周留白与圆点大小保持合适的比例。
    private static let hitArea: CGFloat = 26

    var body: some View {
        Group {
            if let c = dotColor(quadrant) {
                Circle().fill(c).frame(width: Self.diameter, height: Self.diameter)
            } else {
                Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: Self.strokeWidth)
                    .frame(width: Self.diameter, height: Self.diameter)
            }
        }
        .opacity(hovering ? 0.55 : 1)
        .frame(width: Self.hitArea, height: Self.hitArea)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .onHover { hovering = $0 }
    }
}

/// 长期项目的一行：左边名字 + 状态 + 进度条，右边固定一个上了色的「管理」按钮。
/// 按钮左键点、整行右键，弹出的是同一份菜单：只有右键的话，没有边界的一行字很难看出该点哪里。
/// **只有要点的地方上色**，行与行之间用细线分隔。
struct ProjectRow<MenuItems: View>: View {
    let project: Project
    /// 来自 `progressState(for:now:calendar:)`——阈值按项目自己的节奏取（daily 2 / weekly 8 / 不定 14），
    /// 界面不自己写死天数。
    let state: ProgressState
    @ViewBuilder let menu: () -> MenuItems

    @State private var hovering = false

    private var reached: Bool { project.isTargetReached }
    private var status: (String, Color) { reached ? ("已完成", .green) : progressText(state) }

    var body: some View {
        HStack(spacing: 12) {
            // 名字短：状态跟在名字后面，一行放下；名字长：名字按需换行完整显示
            // （截断掉的部分往往正是区分度所在），状态挪到进度条下面。
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 5) {
                    titleLine(wrapping: false)
                    bar
                }
                VStack(alignment: .leading, spacing: 5) {
                    titleLine(wrapping: true)
                    bar
                    statusText
                }
            }
            manageButton
        }
        .contentShape(Rectangle())
        .contextMenu(menuItems: menu)
    }

    private func titleLine(wrapping: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(project.title).font(.system(size: Typography.title))
                .lineLimit(wrapping ? nil : 1)
            if project.effectiveCadence.isHabit {
                Text(project.effectiveCadence.displayName)
                    .font(.system(size: Typography.tiny, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.gray.opacity(0.22), in: Capsule())
                    .fixedSize()
            }
            if !wrapping { statusText.fixedSize() }
            Spacer(minLength: 0)
            if let count = project.countLabel {
                Text(count).font(.system(size: Typography.subtitle).monospacedDigit())
                    .foregroundStyle(reached ? Color.green : .secondary)
                    .fixedSize()
            }
        }
    }

    private var statusText: some View {
        Text(status.0).font(.system(size: Typography.subtitle)).foregroundStyle(status.1)
    }

    private var bar: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(reached ? Color.green : (state.isStale ? .orange : .blue))
                    .frame(width: g.size.width * project.progressFraction)
            }
        }
        .frame(height: 4)
    }

    private var manageButton: some View {
        Menu(content: menu) {
            Text("管理")
                .font(.system(size: Typography.subtitle, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.accentColor.opacity(hovering ? 0.28 : 0.15),
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
    }
}

extension ProgressState {
    var isStale: Bool { if case .stale = self { return true }; return false }
}
