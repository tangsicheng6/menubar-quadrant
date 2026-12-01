import AppKit
import SwiftUI
import Carbon.HIToolbox
import QuadrantCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let state = AppState()
    private var hotKey: HotKey?
    /// 跨天 / 唤醒的监听 token。只在 applicationDidFinishLaunching 里注册一次；
    /// app 生命周期内不会注销（AppDelegate 与进程同寿），所以没有重复注册 / 泄漏问题。
    private var habitObservers: [NSObjectProtocol] = []
    private let widgetBridge = WidgetBridge()
    /// 点小组件把 app 拉起来时，打开面板的请求可能先于启动完成到达
    private var launched = false
    private var openPanelAfterLaunch = false

    func applicationDidFinishLaunching(_ n: Notification) {
        // 先建主菜单：没有它，输入框里 ⌘V / ⌘C / ⌘X / ⌘A / ⌘Z 全部失效（见 MainMenu.swift）
        MainMenu.install()
        state.bootstrap()
        // 新增/完成任务都会走 persist()；这里让菜单栏数字跟着立刻刷新，
        // 不用等下次打开面板。见 AppState.onPersist 的注释，说明了为什么
        // 用这个闭包而不是订阅 $db 的 Combine 发布。
        state.onPersist = { [weak self] in
            self?.refreshIcon()
            self?.widgetBridge.reloadSoon()
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        // 左键开/关面板，右键（或 Control+点击）弹出小菜单（开机自启、退出）——
        // 菜单栏 app 没有 Dock 图标，这是用户唯一能正常退出它的地方
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        refreshIcon()

        let host = NSHostingController(rootView: RootView(state: state))
        // 坑 1 的修法：不加这行面板永远卡在初始高度，第 5 条就看不见了
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self

        // 全局快捷键：⌥Space。⌘Space 是 Spotlight、⌃Space 是切换输入法，
        // 两者都不能占，所以选 ⌥Space。
        hotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) { [weak self] in
            Task { @MainActor in self?.openPanel() }
        }

        // 习惯型项目的当期实例：启动时补一次（必须在 statusItem 建好、onPersist 接上之后，
        // 生成了会 persist → 刷新菜单栏图标），之后靠跨天 / 唤醒 / 每次开面板三个时机补。
        state.generateHabits()
        observeHabitTriggers()

        // 桌面小组件：先补处理 app 没开期间打的勾，再开始监听
        widgetBridge.start { [weak self] requests in self?.state.applyWidgetToggles(requests) }
        widgetBridge.reloadSoon()

        launched = true
        if openPanelAfterLaunch { openPanelOnNextTurn() }
    }

    /// 点桌面小组件（打勾圆点以外的地方）→ 打开面板。
    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.scheme == WidgetLink.scheme }) else { return }
        if launched { openPanel() } else { openPanelAfterLaunch = true }
    }

    /// 刚启动时菜单栏图标还没排好位置，这时弹面板会弹到屏幕角上，等一小会儿。
    private func openPanelOnNextTurn() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.openPanel() }
    }

    /// 跨天（午夜）和从睡眠唤醒两个时机。Mac 合盖过夜很常见：睡眠期间不会发
    /// `NSCalendarDayChanged`（醒来时可能补发也可能不发），所以必须再听唤醒通知，
    /// 单靠跨天通知不保险。生成函数幂等，两个通知都触发也只生成一次。
    /// 唤醒通知在 `NSWorkspace.shared.notificationCenter` 上，不是默认中心。
    private func observeHabitTriggers() {
        guard habitObservers.isEmpty else { return }       // 防重复注册
        let handler: (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.state.generateHabits()
                self.refreshIcon()                          // 跨天后"今天"的口径变了
                self.widgetBridge.drain()
                self.widgetBridge.reloadSoon()
            }
        }
        habitObservers.append(NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main, using: handler))
        habitObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: handler))
    }

    /// 面板关闭（点外面、再按快捷键、Esc 都会走到这里）时丢弃没提交的内联表单：
    /// 这样每次重新打开面板都从干净状态开始，焦点只归快速录入框，不会出现
    /// "表单还开着、焦点却被 openPanel 抢回快速录入框"的拉扯。代价：写到一半点到外面，草稿丢了。
    func popoverDidClose(_ notification: Notification) {
        state.closeProjectForm(refocus: false)   // 面板已关，不聚焦
        state.discardTaskEdit()                  // 行内编辑草稿同理：丢弃、不聚焦
        state.discardUndo()                      // 撤销槽位作废
        state.archivedExpanded = false           // 下次打开从在跑的列表开始，别停在已归档列表
    }

    /// 刷新菜单栏图标：四个点（今天各象限未完成数，按比例呼吸）+ 右边的数字
    /// （今天未完成总数，含未归类）。两边统计口径不同——数字含未归类，四个点
    /// 不含——是刻意的，见 `MenuBarIconRenderer.image` 和
    /// `Database.unfinishedTodayCounts` 的注释，不要在这里"顺手"把两边对齐。
    ///
    /// 图标必须是模板图像（`MenuBarIconRenderer` 已经设了 `isTemplate`），
    /// 这样浅色/深色菜单栏、以及这个菜单栏项被点击时的高亮反色，系统会自动
    /// 处理——纯文本标题（改之前的 `"◱ \(count)"`）做不到这些，这正是换成
    /// 自绘图标的理由之一。
    func refreshIcon() {
        guard let button = statusItem.button else { return }
        let counts = state.db.unfinishedTodayCounts(now: Date(), calendar: state.calendar)
        button.image = MenuBarIconRenderer.image(counts: counts)
        button.imagePosition = .imageLeading
        // 图标和数字之间的间距：NSButton 在 `imagePosition = .imageLeading` 下
        // 自带大约 6pt 的默认间隙（不是 0，不会贴在一起），前面这一个空格是在
        // 那基础上留的一点余量。如果觉得图标和数字之间太挤或太松，
        // 这一个空格是唯一需要调整的地方。
        button.title = " \(state.todayCount)"
    }

    /// 打开面板并把焦点交给快速录入框。快捷键唤出、点菜单栏图标唤出都走这里——
    /// 两个入口的唯一区别就在于谁触发了 openPanel()，聚焦行为完全一致（点图标
    /// 也自动聚焦，反正不聚焦这个面板也没别的地方要输入；自动聚焦
    /// 不影响后面点任务圆点——SwiftUI 里谁持有键盘焦点跟鼠标点别的控件互不冲突）。
    ///
    /// **注意**：`!popover.isShown` 不能作为整个函数的 guard 条件，否则面板
    /// 已经打开时整段函数直接 return，`state.focusQuickEntry()` 根本不会执行。
    /// 真实场景：面板开着 → 用户点了任务圆点（焦点被挪走）→ 想按 ⌥Space 把光标
    /// 抢回输入框 → 按键完全落空，没有任何反馈。现在只让"弹出窗口"这几行受
    /// `!popover.isShown` 保护，聚焦无论面板开没开都要执行。
    ///
    /// `NSApp.activate` / `makeKey()` 也改成无条件执行，不再只在"从关到开"那一次
    /// 跑：面板已经开着时按 ⌥Space 的真实用途就是"把焦点抢回输入框"，如果这时
    /// app 因为某种原因不是前台（比如用户切到了别的 app、popover 处于非 key 窗口
    /// 状态），只做 SwiftUI 层面的 `focusQuickEntry()` 会导致 `@FocusState` 被
    /// 设成 true、但 AppKit 层面这个窗口根本不是 key window，键盘事件不会路由
    /// 过来——表现就是"看起来聚焦了，其实打不了字"，等于把同一个坑换个地方踩一遍。
    /// 这两步本身是幂等的：`NSApp.activate` 在已经是前台时是空操作，`makeKey()`
    /// 在已经是 key window 时同样是空操作，无条件调用没有副作用，不需要用
    /// `isShown` 去区分。`popover.show(...)` 则保留在条件分支里——它不是纯粹的
    /// "确保可见"动作，已经显示的面板没必要再 show 一次。
    ///
    /// `toggle()` 不受影响：它在调用 `openPanel()` 之前自己先判断了
    /// `popover.isShown`——已经打开就走 `performClose`，不会进到这里；只有面板
    /// 关闭时点图标才会触发 `openPanel()`，跟"面板开着时按快捷键找回焦点"是两条
    /// 不会互相干扰的路径。
    func openPanel() {
        guard let b = statusItem.button else { return }
        // 先补当期习惯实例再显示：打开时看到的就是最新的（幂等，已开着再按也无害）
        state.generateHabits()
        // 坑 2 的修法（先 activate，再 makeKey）保持原始顺序不变
        NSApp.activate(ignoringOtherApps: true)
        if !popover.isShown {
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        }
        popover.contentViewController?.view.window?.makeKey()
        // 面板是常驻的，QuickEntryView 的 onAppear 只在第一次出现时触发；
        // 这里让计数器自增一次，靠 QuickEntryView 里的 onChange 补上"每次
        // 唤出都要重新聚焦"，而不是只有第一次能直接打字——包括面板已经开着、
        // 焦点被挪到别处、用户想用快捷键抢回来的这种情况。
        state.focusQuickEntry()
    }

    @objc func toggle() {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu()
            return
        }
        if popover.isShown { popover.performClose(nil) } else { openPanel() }
    }

    /// 右键菜单：「开机自动启动」（打勾 = 已开）和「退出四象限」。不绑定 ⌘Q——用户在别的 app 里按 ⌘Q 时
    /// 如果面板恰好是 key window，不该把这个常驻 app 一起关掉。
    /// 显示方式：临时把菜单挂到 statusItem 上再模拟一次点击，系统会把菜单弹在图标下方；
    /// 弹完立刻摘掉，否则之后左键也会弹菜单、不再开面板。
    private func showStatusMenu() {
        if popover.isShown { popover.performClose(nil) }
        let menu = NSMenu()
        let login = NSMenuItem(title: "开机自动启动",
                               action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        login.state = LoginItem.isOn ? .on : .off       // 每次弹出都重新问系统
        menu.addItem(login)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出四象限",
                              action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleLoginItem() { LoginItem.toggle() }
}
