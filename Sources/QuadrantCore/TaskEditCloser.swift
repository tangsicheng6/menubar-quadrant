import Foundation

// MARK: - 行内编辑「收起」的状态机（纯逻辑，界面只负责把它翻译成"请求焦点 / 写库 / 执行后续动作"）
//
// 背景：行内编辑框收起时，
// 必须**先把焦点交给顶部快速录入框，等焦点真的到了（`focusArrived()`）再移除编辑框、写库**；
// 不能先移除再补聚焦。所以从"点了保存/取消"到"焦点到位"之间有一段**等待焦点的中间态**。
// 这段中间态里用户还会继续点：再点保存、编辑另一条、切标签、切筛选、归档、打开项目表单……
// 这个状态机规定这些点击怎么处理：
//
// 1. **每一次**收起类请求都返回 `requestFocus == true`，调用方每次都再请求一次焦点（幂等）。
//    否则一次焦点请求落空后，后面所有点击都只是排队、没人再请求，界面表现为"点了没反应"。
// 2. **保存不会被覆盖丢掉**：等待中若已经有一份草稿（用户明确点了保存），后来的"取消式"收起
//    （切标签、编辑别的、取消）不会清掉它；更新的保存草稿则取代旧的（用户可能又改了字）。
//    若等待是由"取消式"请求发起的、之后用户又点了保存，草稿升级为那份保存。
// 3. **后续动作按先后顺序排队**（不是只有一个槽）。"编辑另一条"是特殊的后续动作：它排在队列里，
//    但只有**最后一个**才真的打开——后面还有别的动作时，中途打开一个编辑框马上又得收起，没有意义。
// 4. **面板关闭**：已经点了保存的草稿要应用（面板关了就没有焦点悬空问题，丢了用户的保存才是错的）；
//    只是在编辑中、没点保存 → 丢弃；排队的后续动作一律丢弃（面板关了不该再去打开表单 / 切标签）。

public struct TaskEditCloser<ID: Hashable, Draft, Action> {
    public enum Follow {
        case open(ID)           // 编辑另一条
        case run(Action)        // 切标签 / 切筛选 / 归档 / 打开项目表单……
    }

    /// 正在编辑的那一条（nil = 没有）。
    public private(set) var editing: ID?
    /// 已经请求把焦点交给快速录入框、还在等它到位。
    public private(set) var awaitingFocus = false
    /// 等焦点期间带着的、用户明确点了「保存」的草稿。
    public private(set) var pendingDraft: Draft?
    public private(set) var queue: [Follow] = []

    public init() {}

    /// 焦点到位后要界面做的事。顺序：先写库（`apply`），再依次执行 `actions`，最后打开 `reopen`。
    public struct Completion {
        public var apply: (id: ID, draft: Draft)?
        public var actions: [Action]
        public var reopen: ID?
    }

    // MARK: 进入

    /// 进入编辑 `id`。返回值 = 是否需要（再）请求焦点。
    @discardableResult
    public mutating func begin(_ id: ID) -> Bool {
        if editing == id { return false }
        guard editing != nil else {
            editing = id
            awaitingFocus = false
            pendingDraft = nil
            queue = []
            return false
        }
        queue.append(.open(id))
        return requestClose(draft: nil)
    }

    // MARK: 收起

    /// 「保存」（带草稿）/「取消」（nil）。返回值 = 是否需要（再）请求焦点：编辑中一律 true。
    @discardableResult
    public mutating func requestClose(draft: Draft?) -> Bool {
        guard editing != nil else { return false }
        if let draft { pendingDraft = draft }
        awaitingFocus = true
        return true
    }

    /// 编辑中要做一件会把编辑行拿掉的事。没在编辑 → `.runNow`（调用方立刻做）；
    /// 否则排队并先收起（丢弃草稿，除非等待中已有保存草稿），`requestFocus` 同 `requestClose`。
    public enum Enqueue: Equatable { case runNow, queued }
    public mutating func enqueue(_ action: Action) -> (result: Enqueue, requestFocus: Bool) {
        guard editing != nil else { return (.runNow, false) }
        queue.append(.run(action))
        return (.queued, requestClose(draft: nil))
    }

    // MARK: 焦点到位 / 面板关闭

    /// 快速录入框真的拿到了焦点。不在等待 → nil（⌥Space 之类普通聚焦，什么也不做）。
    public mutating func focusArrived() -> Completion? {
        guard awaitingFocus, let id = editing else { awaitingFocus = false; return nil }
        let apply = pendingDraft.map { (id: id, draft: $0) }
        var actions: [Action] = []
        var reopen: ID?
        for (i, f) in queue.enumerated() {
            switch f {
            case .run(let a): actions.append(a)
            case .open(let o): if i == queue.count - 1 { reopen = o }   // 只有最后一个才真的打开
            }
        }
        editing = nil
        awaitingFocus = false
        pendingDraft = nil
        queue = []
        return Completion(apply: apply, actions: actions, reopen: reopen)
    }

    /// 面板关闭：返回要应用的草稿（仅当已点保存、还在等焦点），其余一律清空。
    public mutating func panelClosed() -> (id: ID, draft: Draft)? {
        var result: (id: ID, draft: Draft)?
        if awaitingFocus, let id = editing, let d = pendingDraft { result = (id, d) }
        editing = nil
        awaitingFocus = false
        pendingDraft = nil
        queue = []
        return result
    }

    /// 调用方在 `focusArrived()` 里把 `reopen` 真的打开时用（动作执行完之后）。
    public mutating func open(_ id: ID) {
        editing = id
        awaitingFocus = false
        pendingDraft = nil
        queue = []
    }
}
