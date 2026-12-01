import AppKit
import ServiceManagement

/// 开机自动启动。状态只问系统（`SMAppService`），app 自己不存一份：用户随时可能在
/// 「系统设置 → 通用 → 登录项」里改，自己存的会对不上；也因此**启动时不自动补登记**，
/// 免得用户在系统设置里关掉了、下次打开又被悄悄打开。
@MainActor
enum LoginItem {
    /// 登记了、且没在系统设置里被关着，才算开。被关着的（requiresApproval）只能用户自己去系统设置打开。
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func toggle() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                // 登记成功但系统要求用户点头（之前在系统设置里关过）
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            // 在系统设置里关过的，register() 会抛「不允许」，其实只差用户去打开
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
                return
            }
            // 菜单项点了没反应会让人以为坏了，必须说出来
            let alert = NSAlert()
            alert.messageText = "没能修改开机自动启动"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
