import SwiftUI
import AppKit

/// 全局字号常量——集中管理，避免各视图散落 `.font(.system(size: 12))` 这样的魔法数字；
/// 要整体调字号，改这一个文件就够了。四档之间保持层次（标题明显大于副行、
/// 副行明显大于分区标题）。
///
/// 四档字号：
/// - `title`（正文标题：任务/项目标题、快速录入输入框）：13pt
/// - `subtitle`（副行：时间段/项目推进文案、tab 标签、chip、象限格里的任务行）：11pt
/// - `sectionHeader`（分区小标题：字距拉宽的分区标签、象限格标题与计数、"待归类"标题）：10pt
/// - `tiny`（最小号：折叠箭头图标、象限格角上的处理动作提示文案）：9pt
enum Typography {
    /// 顶层标签（「日程」/「象限」）。这两个字不能太小——
    /// 若跟副行共用 `subtitle`(11pt)，会比任务标题(13pt)还小，
    /// 而它们是整个面板的顶层导航，视觉层级就反了。单列一档，比 title 再大一号。
    static let tab: CGFloat = 15
    static let title: CGFloat = 13
    static let subtitle: CGFloat = 11
    static let sectionHeader: CGFloat = 10
    static let tiny: CGFloat = 9

    /// 给定字号的系统字体 cap height（大写字母/CJK 满格字符的顶部到基线的距离）。
    /// `TaskRow` 里圆点要和右边那行字的视觉中线对齐，而不是基线：
    /// `Components.swift` 里 `CompletionDot` 的
    /// `.alignmentGuide(.firstTextBaseline)` 若把圆点的垂直中心对齐到文字的
    /// **基线**，圆点会偏低，因为基线不是视觉中线：基线是字形下缘那条线，视觉重心在基线往上
    /// 大约半个 cap height 的地方。要让圆点跟文字视觉居中，需要把对齐目标从
    /// "基线" 再往上抬半个 cap height，这个函数就是那半个 cap height 的来源——
    /// 按实际字体度量算，不硬编码常数，字号变了这个值也跟着变。
    /// 用法见 `CompletionDot` 和它上面的注释。
    static func capHeight(ofSize size: CGFloat) -> CGFloat {
        NSFont.systemFont(ofSize: size).capHeight
    }
}
