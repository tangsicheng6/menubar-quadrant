import Foundation

/// 今天层排序：红 → 橙 → 蓝 → 灰 → 未归类；同档内保持原有先后（稳定排序）
///
/// 实现使用 enumerated() + offset tiebreak 来保证稳定排序。
/// Swift 标准库的 sorted() 未承诺稳定性，故保留 tiebreak 实现以避免依赖未承诺的行为。
/// 相关断言（"同象限内保持录入顺序"）记录这一设计意图；在当前标准库实现下
/// 即使去掉 tiebreak 用例也可能通过，别的 Swift 版本或平台则不一定。
public func sortedForToday(_ tasks: [TaskItem]) -> [TaskItem] {
    tasks.enumerated()
        .sorted { a, b in
            let ra = a.element.quadrant?.rank ?? 4
            let rb = b.element.quadrant?.rank ?? 4
            return ra == rb ? a.offset < b.offset : ra < rb
        }
        .map(\.element)
}
