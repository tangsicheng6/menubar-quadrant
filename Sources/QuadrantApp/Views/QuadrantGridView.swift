import SwiftUI
import QuadrantCore

/// 象限页：2×2 网格 + 待归类条带 + 拖拽归类。
///
/// 显示范围是**所有未完成任务**（含未排日期的），跟日程页的"今天/本周"两层
/// 是两套完全独立的视角——同一件事可以既排了日期出现在日程页，又因为没归类
/// 出现在这里的「待归类」条带里，两边互不影响。
///
/// 每格角上标着这个象限该采取的处理动作——「象限不是标签，是决定」：
/// 紧急且重要 → 现在做；重要不紧急 → 排进日程；紧急不重要 → 交出去；
/// 都不是 → 记得做。这四句话是这个页面存在的意义，不能省略成纯颜色分类。
struct QuadrantGridView: View {
    @ObservedObject var state: AppState

    private let cells: [(Quadrant, String, String)] = [
        (.urgentImportant,    "紧急 · 重要",   "→ 现在做"),
        (.importantNotUrgent, "重要 · 不紧急", "→ 排进日程"),
        (.urgentNotImportant, "紧急 · 不重要", "→ 交出去"),
        (.neither,            "都 不",         "→ 记得做"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Text("拖动任务在格子间移动，重新归类")
                .font(.system(size: Typography.subtitle)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 3)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 1),
                                GridItem(.flexible(), spacing: 1)], spacing: 1) {
                ForEach(cells, id: \.0) { q, title, action in
                    cell(q, title, action)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            // 待归类为空时整条隐藏——用户把所有未完成任务都归了类之后，
            // 不该在网格下面继续留一条空空的横栏占地方。
            if !state.unclassified.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("待 归 类  \(state.unclassified.count)")
                        .font(.system(size: Typography.sectionHeader, weight: .semibold))
                        .foregroundStyle(.secondary).tracking(1)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(state.unclassified) { chip($0) }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
    }

    private func cell(_ q: Quadrant, _ title: String, _ action: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: Typography.sectionHeader, weight: .semibold))
                    .foregroundStyle(dotColor(q) ?? .secondary)
                Spacer()
                Text("\(state.tasks(in: q).count)").font(.system(size: Typography.sectionHeader))
                    .foregroundStyle(.secondary)
            }
            ForEach(state.tasks(in: q)) { t in
                Text(t.title).font(.system(size: Typography.subtitle))
                    .lineLimit(1).truncationMode(.tail)
                    .draggable(t.id.uuidString)
            }
            Spacer(minLength: 0)
            Text(action).font(.system(size: Typography.tiny)).foregroundStyle(.secondary.opacity(0.7))
        }
        .padding(9)
        // 字号放大后每格的内容自然占用更多高度，110pt 是按当前字号
        // 估算的下限。
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .background(Color.gray.opacity(0.08))
        .dropDestination(for: String.self) { ids, _ in
            for s in ids { if let id = UUID(uuidString: s) { state.assign(taskID: id, to: q) } }
            return true
        }
    }

    private func chip(_ t: TaskItem) -> some View {
        Text(t.title).font(.system(size: Typography.subtitle))
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(Color.gray.opacity(0.18)).cornerRadius(5)
            .draggable(t.id.uuidString)
    }
}
