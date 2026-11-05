import AppKit

// 文件名不能叫 main.swift，否则 @main 不可用；叫 App.swift 时 SwiftPM 按 library
// 模式解析，@main 可直接使用——隔离关系（AppDelegate 是 @MainActor 的）由编译器
// 静态检查，不需要 MainActor.assumeIsolated 这种运行时断言。
@main
struct QuadrantApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)     // 菜单栏常驻，无 Dock 图标
        app.run()
    }
}
