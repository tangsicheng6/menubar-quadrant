import WidgetKit
import SwiftUI
import AppIntents

// 桌面小组件：只读 db.json，打勾时往收件箱放一个请求，由 app 处理（见 QuadrantCore/WidgetInbox.swift）。
// QuadrantCore 的源码直接编在这个 target 里，所以不用 import。

enum WidgetData {
    /// 沙盒里 NSHomeDirectory() 是容器目录，这里要真实的家目录
    static let directory: URL = {
        let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
        return URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support")
            .appendingPathComponent(Store.dataDirectoryName)
    }()
    static let inbox = WidgetInbox(dataDirectory: directory)

    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2                 // 与 AppState 一致：周一为一周之始
        return c
    }()

    /// 已落盘的库 + 还没被 app 处理的请求。只用 `load()`，绝不用 `loadOrRecover()`（那会改名备份用户的文件）。
    static func load(now: Date) throws -> Database {
        let store = Store(fileURL: directory.appendingPathComponent("db.json"))
        try store.load()
        var db = store.db
        applyWidgetRequests(inbox.pending().compactMap(\.request), to: &db, now: now, calendar: calendar)
        return db
    }
}

struct ToggleTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "完成 / 取消完成"
    static let isDiscoverable = false
    @Parameter(title: "任务") var taskID: String
    @Parameter(title: "完成") var done: Bool
    init() {}
    init(_ id: UUID, done: Bool) { taskID = id.uuidString; self.done = done }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: taskID) {
            try WidgetData.inbox.submit(.init(taskID: id, done: done, at: Date()))
        }
        return .result()
    }
}

struct QuadrantEntry: TimelineEntry {
    let date: Date
    /// nil = 读不到数据
    let snapshot: WidgetSnapshot?
}

struct QuadrantProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuadrantEntry {
        QuadrantEntry(date: .now, snapshot: .sample)
    }
    func getSnapshot(in context: Context, completion: @escaping (QuadrantEntry) -> Void) {
        // 小组件库里的预览用示例内容
        if context.isPreview { completion(placeholder(in: context)); return }
        completion(timeline(now: .now).entries[0])
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuadrantEntry>) -> Void) {
        completion(timeline(now: .now))
    }

    /// 现在一张；有刚完成的行，逐个到点各一张把它收起；跨过午夜一张。
    private func timeline(now: Date) -> Timeline<QuadrantEntry> {
        let cal = WidgetData.calendar
        guard let db = try? WidgetData.load(now: now) else {
            return Timeline(entries: [QuadrantEntry(date: now, snapshot: nil)], policy: .after(now + 300))
        }
        var entries: [QuadrantEntry] = []
        var t = now
        while true {
            let s = widgetSnapshot(of: db, now: t, calendar: cal)
            entries.append(QuadrantEntry(date: t, snapshot: s))
            guard let next = s.nextChange, next > t, entries.count < 30 else { break }
            t = next
        }
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now + 86400
        if midnight > t {
            entries.append(QuadrantEntry(date: midnight, snapshot: widgetSnapshot(of: db, now: midnight, calendar: cal)))
        }
        return Timeline(entries: entries, policy: .after(midnight + 60))
    }
}

struct QuadrantWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuadrantToday", provider: QuadrantProvider()) { entry in
            QuadrantWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
                .widgetURL(WidgetLink.openPanel)
        }
        .configurationDisplayName("四象限")
        .description("今天的待办按象限分组，底部是长期项目进度。点圆圈直接打勾。")
        .supportedFamilies([.systemLarge])
    }
}

@main
struct QuadrantWidgetBundle: WidgetBundle {
    var body: some Widget { QuadrantWidget() }
}
