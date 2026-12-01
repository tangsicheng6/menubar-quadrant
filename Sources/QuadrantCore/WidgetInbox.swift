import Foundation

// MARK: - 桌面小组件 → app 的打勾请求
//
// **app 是 db.json 唯一的写者。** 小组件跑在另一个进程里，如果它直接改 db.json，app 内存里的旧库
// 下一次 persist() 就会整份盖掉它的改动。所以小组件只往 `widget-inbox/` 里放一个请求文件，
// app 监听这个目录，收到后照常走 `toggleTaskCompletion`、落盘、删掉请求、通知小组件刷新。
// 小组件显示的是「已落盘的库 + 还没被处理的请求」，所以 app 没开时打的勾也立刻看得见，
// 等 app 下次启动时补上。

/// 一次打勾 / 取消打勾。记的是**目标状态**（done），不是"切换"：请求可能被看到两次
/// （小组件叠加一次、app 处理一次），也可能连点，目标状态天然幂等。
public struct WidgetToggleRequest: Codable, Equatable, Sendable {
    public var taskID: UUID
    public var done: Bool
    /// 用户点下去的时刻——app 晚些才处理时，完成时间也该是点下去那一刻
    public var at: Date
    public init(taskID: UUID, done: Bool, at: Date) {
        self.taskID = taskID; self.done = done; self.at = at
    }
}

public struct WidgetInbox: Sendable {
    public static let directoryName = "widget-inbox"
    public let directory: URL
    /// `dataDirectory`：db.json 所在的目录
    public init(dataDirectory: URL) {
        directory = dataDirectory.appendingPathComponent(Self.directoryName, isDirectory: true)
    }

    /// 目录由 app 建；小组件的沙盒权限只到这个目录本身。
    public func create() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 文件名以毫秒时间戳开头、补零等长，按文件名排序就是点击顺序。
    public func submit(_ r: WidgetToggleRequest) throws {
        let ms = Int64((r.at.timeIntervalSince1970 * 1000).rounded())
        let name = String(format: "%015lld-%@.json", ms, UUID().uuidString)
        try JSONEncoder().encode(r).write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    /// 还没处理的请求，按点击顺序。读不懂的文件 `request` 为 nil（app 会一并删掉，免得永远留在那里）。
    public func pending() -> [(url: URL, request: WidgetToggleRequest?)] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                (url, (try? Data(contentsOf: url))
                    .flatMap { try? JSONDecoder().decode(WidgetToggleRequest.self, from: $0) })
            }
    }

    public func remove(_ urls: [URL]) {
        for u in urls { try? FileManager.default.removeItem(at: u) }
    }
}

/// 把请求应用到库上，返回真的改了几条。已经是目标状态的、任务已不存在的都跳过。
/// 时刻晚于 `now`（系统时钟被拨回过）的按 `now` 算，免得出现"未来完成"的任务。
@discardableResult
public func applyWidgetRequests(_ requests: [WidgetToggleRequest], to db: inout Database,
                                now: Date, calendar: Calendar) -> Int {
    var changed = 0
    for r in requests {
        guard let t = db.tasks.first(where: { $0.id == r.taskID }), t.isDone != r.done else { continue }
        if toggleTaskCompletion(r.taskID, in: &db, at: min(r.at, now), calendar: calendar) { changed += 1 }
    }
    return changed
}

/// 点小组件打开面板用的链接；scheme 在 app 的 Info.plist 里登记。
public enum WidgetLink {
    public static let scheme = "menubar-quadrant"
    public static let openPanel = URL(string: "\(scheme)://open")!
}
