import AppKit

/// 看不见的主菜单。
///
/// 菜单栏 app 是 `.accessory`（`LSUIElement`），没有 Dock 图标、没有菜单栏，用户永远看不到主菜单——
/// 但 macOS 的 ⌘X / ⌘C / ⌘V / ⌘A / ⌘Z / ⇧⌘Z **不是文本框自己处理的**：按键先问 key window，
/// 然后问 `NSApp.mainMenu` 里登记的 key equivalent，匹配到的菜单项再把 `cut:` / `copy:` / `paste:` /
/// `selectAll:` / `undo:` / `redo:` 沿第一响应者链发给正在编辑的文本框（字段编辑器）。
/// 没有主菜单，这些快捷键就无处可匹配，文本框里能打字、却粘贴不了（表现为只能打字、不能粘贴）。
/// accessory app 的主菜单不会显示，但快捷键照样生效——所以必须建一个。
///
/// 约束：
/// - 「编辑」菜单里的项目 target 一律 nil，走第一响应者链：顶部快速录入、各分组输入框、项目表单、
///   行内编辑框都是文本框，自动都能用，不需要逐个处理。
/// - **不放带快捷键的「退出」/「关闭窗口」/「隐藏」。** 用户在别处按 ⌘Q 时面板可能恰好是 key window，
///   绑了就会把常驻 app 退掉。app 菜单留空即可（按惯例主菜单第一项是 app 菜单）。
@MainActor
enum MainMenu {
    static func install() {
        let main = NSMenu(title: "")

        // 第一项：app 菜单。留空、不放任何带快捷键的项。
        let appItem = NSMenuItem(title: "四象限", action: nil, keyEquivalent: "")
        appItem.submenu = NSMenu(title: "四象限")
        main.addItem(appItem)

        // 编辑菜单：标准项 + 标准快捷键。
        let edit = NSMenu(title: "编辑")
        edit.addItem(item("撤销", Selector(("undo:")), "z"))
        let redo = item("重做", Selector(("redo:")), "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(item("剪切", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("拷贝", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("粘贴", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("全选", #selector(NSText.selectAll(_:)), "a"))
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    /// target 为 nil → 走第一响应者链。默认修饰键就是 ⌘。
    private static func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = nil
        return i
    }
}
