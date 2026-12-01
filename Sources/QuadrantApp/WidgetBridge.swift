import Foundation
import WidgetKit
import QuadrantCore

/// app 这一侧跟桌面小组件打交道的全部内容：收打勾请求、库变了通知它刷新。
/// 没装小组件时（没有签名证书的构建）照样能跑：收件箱一直是空的，刷新是空操作。
@MainActor
final class WidgetBridge {
    private var inbox: WidgetInbox?
    private var source: DispatchSourceFileSystemObject?
    private var onRequests: (([WidgetToggleRequest]) -> Void)?
    private var reloadScheduled = false

    func start(onRequests: @escaping ([WidgetToggleRequest]) -> Void) {
        guard source == nil, let db = try? Store.defaultURL() else { return }
        self.onRequests = onRequests
        let box = WidgetInbox(dataDirectory: db.deletingLastPathComponent())
        do { try box.create() } catch { print("小组件收件箱建不了：\(error)"); return }
        inbox = box

        let fd = open(box.directory.path, O_EVTONLY)
        if fd >= 0 {
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.drain() } }
            s.setCancelHandler { close(fd) }
            s.resume()
            source = s
        }
        drain()          // 监听建好之后再扫一遍，两者之间落下的请求不会漏
    }

    /// 处理收件箱里的全部请求。先应用（落盘）再删文件：中途退出最多是重复应用一次，而请求是幂等的。
    func drain() {
        guard let inbox else { return }
        let items = inbox.pending()
        guard !items.isEmpty else { return }
        onRequests?(items.compactMap(\.request))
        inbox.remove(items.map(\.url))
        reloadSoon()
    }

    /// 合并短时间内的多次变化，只刷新一次。
    func reloadSoon() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                self?.reloadScheduled = false
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }
}
