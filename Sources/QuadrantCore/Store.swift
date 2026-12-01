import Foundation

/// 备份失败后，`save()` 会拒绝写入并抛出这个错误——
/// 见 `Store.backupCorruptedFile()` 里的详细理由。
public enum StoreError: Error, CustomStringConvertible {
    case cannotSaveAfterFailedBackup(originalPath: String)

    public var description: String {
        switch self {
        case .cannotSaveAfterFailedBackup(let path):
            return "本次会话已停止写盘：加载失败后备份损坏文件也失败了，" +
                   "为避免覆盖 \(path) 里可能还能人工抢救的数据，拒绝保存。" +
                   "这个限制在本次运行期间不会自动解除——即使之后手动修好了权限或腾出了磁盘空间，" +
                   "也需要重启 App 才能恢复正常保存。"
        }
    }
}

public final class Store {
    public var db = Database()
    private let fileURL: URL
    /// 最近一次因解码失败而生成的备份文件路径；备份成功时有值
    public private(set) var lastBackupURL: URL?
    /// 上一次尝试备份损坏文件是否失败（重名不算失败，见 `backupCorruptedFile()` 的唯一化逻辑；
    /// 这里记录的是重名之外的真实失败，比如磁盘满、权限不足）
    public private(set) var lastBackupFailed = false
    /// 最近一次 save() 的结果：成功为 nil，失败时是可以直接展示给用户的文案。
    /// 状态的"设置/清空"逻辑收在这里而不是调用方（AppState），这样 QuadrantTests
    /// 才测得到——调用方只需要转发这个值，不用自己维护一套该置位/该清空的状态机。
    public private(set) var lastSaveError: String?

    public init(fileURL: URL) { self.fileURL = fileURL }

    /// 默认位置：~/Library/Application Support/com.tsc.menubar-quadrant/db.json
    public static func defaultURL() throws -> URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(dataDirectoryName)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("db.json")
    }

    /// 数据目录名（`~/Library/Application Support/` 下）。桌面小组件在沙盒里，家目录要自己取，只共用这个名字。
    public static let dataDirectoryName = "com.tsc.menubar-quadrant"

    /// 文件不存在时得到空库，不抛错——首次启动是正常情况，不是错误
    public func load() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            db = Database(); return
        }
        let data = try Data(contentsOf: fileURL)
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        db = try dec.decode(Database.self, from: data)
    }

    /// 加载失败时不静默丢数据：
    /// - 文件不存在（首次启动）不算异常，`load()` 内部已经处理为空库
    /// - 文件存在但解码失败（手工改坏 / 跨版本字段不兼容 / 磁盘损坏），
    ///   把损坏的原文件改名备份（不直接覆盖，留一条人工抢救的路），
    ///   然后以空库继续运行，并把错误返回给调用方用于展示
    @discardableResult
    public func loadOrRecover() -> Error? {
        do {
            try load()
            return nil
        } catch {
            backupCorruptedFile()
            db = Database()
            return error
        }
    }

    /// 返回值：备份是否真正落地成功（文件本就不存在也算成功——没有东西需要备份）
    @discardableResult
    private func backupCorruptedFile() -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return true }

        let dir = fileURL.deletingLastPathComponent()
        let ts = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")

        // ISO8601DateFormatter 默认只精确到秒，同一秒内连续两次触发恢复会撞同一个
        // 文件名；如果撞名时不处理直接尝试 move，第二次会因目标已存在而失败，
        // 而失败一旦被吞掉，第二份损坏数据就永久丢了（吞掉失败会永久丢掉第二份损坏数据）。
        // 用递增序号兜底：只要还有序号可加，就总能找到一个没被占用的路径，
        // 保证“不会因为重名而备份失败”。
        var backupURL = dir.appendingPathComponent("db.corrupted-\(ts).json")
        var suffix = 2
        while FileManager.default.fileExists(atPath: backupURL.path) {
            backupURL = dir.appendingPathComponent("db.corrupted-\(ts)-\(suffix).json")
            suffix += 1
        }

        do {
            try FileManager.default.moveItem(at: fileURL, to: backupURL)
            lastBackupURL = backupURL
            return true
        } catch {
            // 走到这里说明重名已经被上面的循环排除掉了，move 依然失败——
            // 真实原因大概率是磁盘满、权限不足这类环境问题，不是我们能在这一层修的。
            // 这种情况下原损坏文件原封不动留在原地（我们从没动过它），
            // 同时置位 lastBackupFailed。调用方（AppState）会据此把「备份失败」如实
            // 写进 loadError 文案，而不是谎称「已备份」；save() 也会检查这个标记直接
            // 拒绝写入——宁可这次会话没法保存新数据，也不能让 .atomic 写入把这份
            // 唯一还留着、也许还能人工抢救的损坏文件冲掉。
            lastBackupFailed = true
            return false
        }
    }

    public func save() throws {
        if lastBackupFailed {
            let error = StoreError.cannotSaveAfterFailedBackup(originalPath: fileURL.path)
            lastSaveError = error.description
            throw error
        }
        do {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(db).write(to: fileURL, options: .atomic)
            lastSaveError = nil               // 成功了必须清掉，不能让旧错误一直挂着
        } catch {
            lastSaveError = "保存失败：\(error)"
            throw error
        }
    }
}
