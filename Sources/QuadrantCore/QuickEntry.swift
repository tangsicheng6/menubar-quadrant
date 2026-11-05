import Foundation

/// 快速录入的核心规则，从 `AppState`（QuadrantApp target）下沉到这里，
/// 因为 `QuadrantTests` 是纯 SwiftPM 可执行文件（不依赖 XCTest）、够不着
/// `QuadrantApp` target——这条"新建任务"的规则需要断言覆盖，只能放在
/// 测试能看见的地方。`AppState.addTask(title:quadrant:)` 只是转发调用 + 落盘。
///
/// 规则：
/// - 新任务默认落在「今天」（`plannedDate = now`）。
/// - 象限由调用方传入，默认 `nil`（未归类）——这是给面板顶部那个常驻快速录入框
///   用的默认值：`⌥Space` 从别的 app 唤出时用户正在想别的事，那条路径就该是
///   "两秒记下、不问归类"，创建的任务落进日程页的「未归类」组。
/// - 日程页的五个分组（四象限 + 未归类）各自也有一个输入框，
///   在某个象限组里输入就直接传对应的 `quadrant`——**这不是走了一条"录入时选
///   象限"的慢路径**。顾虑是"逼用户在录入那一刻先想清楚象限，会让记一件
///   事从 2 秒变成 10 秒"，但真正慢的是"录完
///   之后再切换到另一个视图去归类"，不是"归类"本身——如果输入框本来就在某个
///   象限下面，把字打进对的那个框不比打进顶部那个框慢。两条路径并存：想快速
///   记一笔不假思索，用顶部框；想直接把一件事放进正确的象限，在那个象限的框
///   里输入，一步到位。
/// - 标题首尾空白会被裁掉。
/// - 纯空白标题（空字符串、全是空格、只有换行符）视为没有输入，返回 `nil`，
///   调用方应静默忽略——不产生任务，也不报错。
public func makeQuickEntryTask(title: String, now: Date = Date(),
                               quadrant: Quadrant? = nil) -> TaskItem? {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    return TaskItem(title: trimmed, quadrant: quadrant, plannedDate: now)
}
