import WidgetKit
import SwiftUI
import AppIntents

struct QuadrantWidgetView: View {
    let entry: QuadrantEntry

    var body: some View {
        if let s = entry.snapshot {
            // 行数不写死：从多到少逐档试，取放得下的第一档
            ViewThatFits(in: .vertical) {
                ForEach(Self.levels(for: s), id: \.self) { l in
                    SnapshotView(snapshot: s.trimmed(rows: l.rows, projects: l.projects))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(spacing: 6) {
                Text("读不到数据").font(.system(size: 14, weight: .semibold))
                Text("点一下打开四象限").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    struct Level: Hashable { let rows: Int; let projects: Int }
    /// 先减行数到 6，再减长期项目到 2，最后才继续减行数。
    static func levels(for s: WidgetSnapshot) -> [Level] {
        let p = min(s.projects.count, 4)
        let top = min(max(s.rowCount, 1), 16)
        var out: [Level] = []
        for r in stride(from: top, through: min(6, top), by: -1) { out.append(Level(rows: r, projects: p)) }
        for q in stride(from: p - 1, through: 2, by: -1) { out.append(Level(rows: min(6, top), projects: q)) }
        for r in stride(from: min(5, top - 1), through: 1, by: -1) { out.append(Level(rows: r, projects: min(p, 2))) }
        return out
    }
}

private struct SnapshotView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("今天").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(snapshot.unfinishedCount)")
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if snapshot.groups.isEmpty {
                Text("今天没有待办").font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
            ForEach(snapshot.groups, id: \.title) { g in
                GroupView(group: g).padding(.top, 6)
            }
            Spacer(minLength: 6)
            if !snapshot.projects.isEmpty {
                Divider().padding(.bottom, 5)
                VStack(spacing: 4) {
                    ForEach(snapshot.projects) { ProjectLine(project: $0) }
                }
                if snapshot.hiddenProjectCount > 0 {
                    Text("还有 \(snapshot.hiddenProjectCount) 个").font(.system(size: 10))
                        .foregroundStyle(.secondary).padding(.top, 2)
                }
            }
        }
    }
}

private func color(_ q: Quadrant?) -> Color {
    switch q {
    case .urgentImportant:    return .red
    case .urgentNotImportant: return .orange
    case .importantNotUrgent: return .blue
    case .neither:            return .gray
    case nil:                 return .secondary
    }
}

private struct GroupView: View {
    let group: WidgetGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(group.title).font(.system(size: 10, weight: .medium)).foregroundStyle(color(group.quadrant))
                Text("\(group.count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if group.hiddenCount > 0 {
                    Text("还有 \(group.hiddenCount) 条").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            ForEach(group.rows) { RowView(row: $0, tint: color(group.quadrant)) }
        }
    }
}

private struct RowView: View {
    let row: WidgetRow
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Button(intent: ToggleTaskIntent(row.id, done: !row.isDone)) {
                Image(systemName: row.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(row.isDone ? Color.secondary : tint)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, -3)          // 圆圈左缘与分组标题对齐
            Text(row.title).font(.system(size: 13)).lineLimit(1)
                .strikethrough(row.isDone)
                .foregroundStyle(row.isDone ? .secondary : .primary)
                .layoutPriority(1)
            if let sub = row.subtitle, !row.isDone {
                Text(sub).font(.system(size: 10)).lineLimit(1)
                    .foregroundStyle(row.isOverdue ? Color.orange : .secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 20)
    }
}

private struct ProjectLine: View {
    let project: WidgetProject

    private var tint: Color { project.isReached ? .green : (project.isStale ? .orange : .blue) }

    var body: some View {
        HStack(spacing: 8) {
            Text(project.title).font(.system(size: 11)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let fraction = project.fraction {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(tint).frame(width: g.size.width * fraction)
                    }
                }
                .frame(width: 90, height: 5)
            }
            Text(project.label).font(.system(size: 10).monospacedDigit())
                .foregroundStyle(project.isReached ? Color.green
                    // 没有进度条时，停滞的橙色落在文字上
                    : (project.fraction == nil && project.isStale ? .orange : .secondary))
                .frame(width: 48, alignment: .trailing)
        }
        .frame(height: 15)
    }
}

extension WidgetSnapshot {
    /// 小组件库里的预览
    static let sample: WidgetSnapshot = {
        let now = Date()
        var db = Database(tasks: [
            TaskItem(title: "回客户邮件", quadrant: .urgentImportant, plannedDate: now, timeSlot: "9:00–10:00"),
            TaskItem(title: "交设计初稿", quadrant: .urgentImportant, plannedDate: now),
            TaskItem(title: "整理参考资料", quadrant: .importantNotUrgent, plannedDate: now),
            TaskItem(title: "取快递", quadrant: .urgentNotImportant, plannedDate: now),
        ])
        db.projects = [Project(title: "学音标", lastProgressedAt: now, targetCount: 48, doneCount: 12),
                       Project(title: "读书", progress: 40, lastProgressedAt: now)]
        return widgetSnapshot(of: db, now: now, calendar: WidgetData.calendar)
    }()
}
