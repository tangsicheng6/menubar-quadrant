import QuadrantCore
import Foundation

T.expect(Quadrant.urgentImportant.rank,    0, "紧急重要 排第 0")
T.expect(Quadrant.urgentNotImportant.rank, 1, "紧急不重要 排第 1")
T.expect(Quadrant.importantNotUrgent.rank, 2, "重要不紧急 排第 2")
T.expect(Quadrant.neither.rank,            3, "都不 排第 3")

// —— 存储：存进去再读出来，内容必须一致 ——
let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("quadrant-test-\(UUID().uuidString).json")

let store = Store(fileURL: tmp)
let pid = UUID()
store.db.projects = [Project(id: pid, title: "读完一本书", progress: 40,
                             lastProgressedAt: nil, isActive: true)]
store.db.tasks = [TaskItem(id: UUID(), title: "回客户邮件",
                           quadrant: .urgentImportant, plannedDate: nil,
                           timeSlot: nil, projectID: pid, completedAt: nil)]
try store.save()

let reloaded = Store(fileURL: tmp)
try reloaded.load()
T.expect(reloaded.db.tasks.count,          1,                  "任务数量存取一致")
T.expect(reloaded.db.tasks[0].title,       "回客户邮件",   "任务标题存取一致")
T.expect(reloaded.db.tasks[0].quadrant,    .urgentImportant,   "象限存取一致")
T.expect(reloaded.db.projects[0].progress, 40,                 "项目进度存取一致")
T.expect(reloaded.db.projects[0].id,       pid,                "项目 id 存取一致")
try FileManager.default.removeItem(at: tmp)

// —— 文件不存在时 load 应得到空库，而不是抛错 ——
let missing = Store(fileURL: URL(fileURLWithPath: "/tmp/definitely-not-here-\(UUID().uuidString).json"))
try missing.load()
T.expect(missing.db.tasks.count,    0, "文件不存在时任务为空")
T.expect(missing.db.projects.count, 0, "文件不存在时项目为空")

// —— 文件存在但解码失败：load() 必须抛错，不能悄悄吞掉 ——
let corruptedDir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("quadrant-corrupt-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: corruptedDir, withIntermediateDirectories: true)
let corruptedFile = corruptedDir.appendingPathComponent("db.json")
try Data("{\"tasks\": \"这不是数组\"}".utf8).write(to: corruptedFile)

let corruptStore = Store(fileURL: corruptedFile)
var threwOnLoad = false
do { try corruptStore.load() } catch { threwOnLoad = true }
T.expect(threwOnLoad, true, "损坏的 JSON 文件应让 load() 抛错")

// —— loadOrRecover()：备份损坏文件（不直接覆盖），以空库继续，把错误报给调用方 ——
let recoverStore = Store(fileURL: corruptedFile)
let recoverError = recoverStore.loadOrRecover()
T.expect(recoverError != nil, true, "loadOrRecover() 应把解码错误返回给调用方")
T.expect(recoverStore.db.tasks.count, 0, "恢复后以空库继续，不阻塞启动")
T.expect(FileManager.default.fileExists(atPath: corruptedFile.path), false,
         "损坏的原文件应被移走，不能被直接覆盖")
T.expect(recoverStore.lastBackupURL != nil, true, "应记录备份文件路径，供人工抢救")
if let backupURL = recoverStore.lastBackupURL {
    T.expect(FileManager.default.fileExists(atPath: backupURL.path), true,
             "备份文件应真实存在，内容原样保留")
    T.expect(backupURL.lastPathComponent.hasPrefix("db.corrupted-"), true,
             "备份文件名应带 corrupted 标记，便于识别")
}
try? FileManager.default.removeItem(at: corruptedDir)

// —— loadOrRecover() 遇到「文件不存在」不应报错：首次启动是正常情况，不是异常 ——
let missingRecover = Store(fileURL: URL(fileURLWithPath: "/tmp/definitely-not-here-\(UUID().uuidString).json"))
T.expect(missingRecover.loadOrRecover() == nil, true, "文件不存在时 loadOrRecover() 不应报错")

// —— 分档：周三这天 ——
var cal = Calendar(identifier: .gregorian)
cal.firstWeekday = 2                                  // 周一为一周之始
cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
func d(_ s: String) -> Date {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
    f.timeZone = cal.timeZone; return f.date(from: s)!
}
let wed = d("2026-08-26")                             // 周三

func mk(_ date: Date?) -> TaskItem { TaskItem(title: "x", plannedDate: date) }

T.expect(layer(for: mk(wed),            now: wed, calendar: cal), .today,
         "今天的任务进「今天」")
T.expect(layer(for: mk(d("2026-08-27")), now: wed, calendar: cal), .thisWeek,
         "周四的任务进「本周推进」")
T.expect(layer(for: mk(d("2026-08-30")), now: wed, calendar: cal), .thisWeek,
         "周日的任务进「本周推进」")
T.expect(layer(for: mk(d("2026-08-24")), now: wed, calendar: cal), .today,
         "本周一的逾期任务并入「今天」，不消失")
T.expect(layer(for: mk(d("2026-08-20")), now: wed, calendar: cal), .today,
         "上周的逾期任务同样并入「今天」")
T.expect(layer(for: mk(d("2026-09-03")), now: wed, calendar: cal), Layer?.none,
         "下周的任务两层都不进")
T.expect(layer(for: mk(nil),             now: wed, calendar: cal), Layer?.none,
         "没排日期的任务两层都不进")

// —— 排序：红 → 橙 → 蓝 → 灰 → 未归类 ——
let unsorted = [
    TaskItem(title: "未归类的",   quadrant: nil),
    TaskItem(title: "都不",       quadrant: .neither),
    TaskItem(title: "重要不紧急", quadrant: .importantNotUrgent),
    TaskItem(title: "紧急重要",   quadrant: .urgentImportant),
    TaskItem(title: "紧急不重要", quadrant: .urgentNotImportant),
]
T.expect(sortedForToday(unsorted).map(\.title),
         ["紧急重要", "紧急不重要", "重要不紧急", "都不", "未归类的"],
         "今天层按象限排序")

// 同象限内保持录入先后
let sameQ = [
    TaskItem(title: "先录的", quadrant: .urgentImportant),
    TaskItem(title: "后录的", quadrant: .urgentImportant),
]
T.expect(sortedForToday(sameQ).map(\.title), ["先录的", "后录的"],
         "同象限内保持录入顺序")

// —— 已完成任务不应出现在任何层（这是 layer(for:) 的行为，未完成/已完成两层判定
//    共用的原函数，本轮改动没有碰它）——
T.expect(layer(for: TaskItem(title: "x", plannedDate: wed, completedAt: wed),
               now: wed, calendar: cal), Layer?.none,
         "已完成且计划在今天的任务不属于任何层")
T.expect(layer(for: TaskItem(title: "x", plannedDate: d("2026-08-20"), completedAt: wed),
               now: wed, calendar: cal), Layer?.none,
         "已完成且计划在逾期的任务也不属于任何层")

// —— 回归：layer(for:) 对未完成任务的行为不受 completedLayer(for:) 新增影响，
//    逾期仍并入今天 ——
T.expect(layer(for: mk(d("2026-08-24")), now: wed, calendar: cal), .today,
         "回归：本周一的逾期未完成任务仍并入「今天」")
T.expect(layer(for: mk(d("2026-08-20")), now: wed, calendar: cal), .today,
         "回归：上周的逾期未完成任务仍并入「今天」")

// —— completedAtLayer(for:)：已完成任务归哪一层，判据是 completedAt（完成时间），
//    不是 plannedDate（计划日期）。若按 plannedDate 判，在"今天/本周"筛选结构下
//    会导致"计划昨天、今天做完"的任务打勾瞬间从「今天」筛选里消失。
//    原因见 Scheduling.swift 里 completedAtLayer 上方的注释。 ——
T.expect(completedAtLayer(for: TaskItem(title: "x", plannedDate: wed, completedAt: wed),
                          now: wed, calendar: cal), .today,
         "今天完成、计划也在今天 → 今天区")

T.expect(completedAtLayer(for: TaskItem(title: "x", plannedDate: d("2026-08-25"), completedAt: wed),
                          now: wed, calendar: cal), .today,
         "今天完成、计划在昨天（逾期后才做完）→ 今天区——" +
         "换成按 plannedDate 判就会失败")

T.expect(completedAtLayer(for: TaskItem(title: "x", plannedDate: d("2026-09-03"), completedAt: wed),
                          now: wed, calendar: cal), .today,
         "今天完成、计划在下周 → 今天区，完成时间说了算，跟计划日期无关")

T.expect(completedAtLayer(for: TaskItem(title: "x", plannedDate: nil, completedAt: d("2026-08-24")),
                          now: wed, calendar: cal), .thisWeek,
         "本周一（本周内、比今天早）完成 → 本周区，但不是今天区")

T.expect(completedAtLayer(for: TaskItem(title: "x", plannedDate: nil, completedAt: d("2026-08-20")),
                          now: wed, calendar: cal), Layer?.none,
         "上周完成 → 今天区、本周区都不显示")

T.expect(completedAtLayer(for: TaskItem(title: "x", plannedDate: wed, completedAt: nil),
                          now: wed, calendar: cal), Layer?.none,
         "未完成任务（completedAt 为 nil）→ 今天区、本周区都不显示")

// —— 上次推进的三档 ——
func proj(_ last: Date?) -> Project { Project(title: "p", lastProgressedAt: last) }

T.expect(progressState(for: proj(nil), now: wed, calendar: cal),
         .neverStarted,                 "从未推进过")
T.expect(progressState(for: proj(d("2026-08-26")), now: wed, calendar: cal),
         .normal(days: 0),              "今天推进过 = 0 天")
T.expect(progressState(for: proj(d("2026-08-20")), now: wed, calendar: cal),
         .normal(days: 6),              "6 天前 = 正常档")
T.expect(progressState(for: proj(d("2026-08-13")), now: wed, calendar: cal),
         .normal(days: 13),             "13 天前 = 仍是正常档")
T.expect(progressState(for: proj(d("2026-08-12")), now: wed, calendar: cal),
         .stale(days: 14),              "14 天前 = 橙色告警档")
T.expect(progressState(for: proj(d("2026-08-03")), now: wed, calendar: cal),
         .stale(days: 23),              "23 天前 = 橙色告警档")

// —— 打勾任务会刷新所属项目的上次推进时间 ——
let projID = UUID()
var db2 = Database(
    tasks: [TaskItem(id: UUID(), title: "整理会议纪要", projectID: projID)],
    projects: [Project(id: projID, title: "读完一本书", lastProgressedAt: d("2026-08-01"))]
)
markProgressed(projectID: projID, in: &db2, at: wed)
T.expect(db2.projects[0].lastProgressedAt, wed, "打勾后刷新为当天")

// 无关项目不受影响
let otherID = UUID()
var db3 = Database(tasks: [],
    projects: [Project(id: otherID, title: "别的项目", lastProgressedAt: d("2026-08-01"))])
markProgressed(projectID: UUID(), in: &db3, at: wed)
T.expect(db3.projects[0].lastProgressedAt, d("2026-08-01"), "无关项目不受影响")

// —— 备份文件名唯一化：同一秒内连续两次触发恢复，不能撞名丢掉第二份 ——
let raceDir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("quadrant-race-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: raceDir, withIntermediateDirectories: true)
let raceFile = raceDir.appendingPathComponent("db.json")

try Data("{\"tasks\": \"损坏文件A\"}".utf8).write(to: raceFile)
let raceStore1 = Store(fileURL: raceFile)
_ = raceStore1.loadOrRecover()
let backup1 = raceStore1.lastBackupURL

// 原路径重新出现一份新的损坏文件（同一秒内），再触发一次恢复
try Data("{\"tasks\": \"损坏文件B\"}".utf8).write(to: raceFile)
let raceStore2 = Store(fileURL: raceFile)
_ = raceStore2.loadOrRecover()
let backup2 = raceStore2.lastBackupURL

T.expect(backup1 != nil, true, "第一次恢复应产生备份")
T.expect(backup2 != nil, true, "第二次恢复（同一秒内）也应产生备份，不能因为重名被吞掉")
if let b1 = backup1, let b2 = backup2 {
    T.expect(b1 != b2, true, "两次备份必须落在不同文件上，不能互相覆盖")
    let content1 = try? String(contentsOf: b1, encoding: .utf8)
    let content2 = try? String(contentsOf: b2, encoding: .utf8)
    T.expect(content1?.contains("损坏文件A") ?? false, true, "第一份备份内容应对应第一次的损坏原文")
    T.expect(content2?.contains("损坏文件B") ?? false, true, "第二份备份内容应对应第二次的损坏原文，不是同一份拷贝")
}
try? FileManager.default.removeItem(at: raceDir)

// —— 备份本身也失败时：不能吞掉，不能覆盖原文件，且状态要如实反映 ——
let lockedDir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("quadrant-locked-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
let lockedFile = lockedDir.appendingPathComponent("db.json")
try Data("{\"tasks\": \"锁定目录里的损坏文件\"}".utf8).write(to: lockedFile)
// 把目录改成只读（无写权限），让 moveItem 必然因为权限问题失败——
// 这模拟的是"重名已经被排除、但真实环境故障（权限/磁盘满）导致备份失败"这种情况
try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedDir.path)

let lockedStore = Store(fileURL: lockedFile)
let lockedError = lockedStore.loadOrRecover()
T.expect(lockedError != nil, true, "备份失败也应该把原始解码错误如实返回，不能假装成功")
T.expect(lockedStore.lastBackupURL == nil, true, "备份失败时不应该有 lastBackupURL")

var saveThrew = false
do { try lockedStore.save() } catch { saveThrew = true }
T.expect(saveThrew, true, "备份失败后 save() 必须拒绝写入，不能用 .atomic 把还没抢救出来的原文件覆盖掉")
T.expect(lockedStore.lastSaveError != nil, true, "save() 失败后必须留下可展示给用户的错误文案，不能只是 print 到虚空里")
T.expect(lockedStore.lastSaveError?.contains("重启") ?? false, true,
         "拒绝写盘的文案必须交代『需要重启才能恢复』，否则用户修好权限也不知道还得重启")

// 恢复权限，模拟“用户当场把权限修好了”
try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedDir.path)
T.expect(FileManager.default.fileExists(atPath: lockedFile.path), true,
         "备份失败时原损坏文件必须原地保留，既没被移走也没被覆盖")

// —— lastBackupFailed 在同一个 Store 实例生命周期内不会自动解除：
//    权限修好了，save() 在本次运行期间仍应继续拒绝，唯一出路是重启 ——
var saveThrewAgainAfterFix = false
do { try lockedStore.save() } catch { saveThrewAgainAfterFix = true }
T.expect(saveThrewAgainAfterFix, true,
         "权限修好之后，同一个 Store 实例仍应继续拒绝写入——这个限制只有重启才能解除")
try? FileManager.default.removeItem(at: lockedDir)

// —— save() 失败要有出口：lastSaveError 被置位；条件修好、保存成功后必须清空 ——
let saveFailDir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("quadrant-save-fail-test-\(UUID().uuidString)")
let saveFailFile = saveFailDir.appendingPathComponent("db.json")   // 父目录尚不存在，write 会抛错
let saveFailStore = Store(fileURL: saveFailFile)
var saveThrew2 = false
do { try saveFailStore.save() } catch { saveThrew2 = true }
T.expect(saveThrew2, true, "父目录不存在时 save() 应该抛错")
T.expect(saveFailStore.lastSaveError != nil, true, "save() 失败后应记录可展示的错误文案")

// 补上目录再存一次：应该成功，且旧的错误文案必须被清空，不能一直挂着
try FileManager.default.createDirectory(at: saveFailDir, withIntermediateDirectories: true)
try saveFailStore.save()
T.expect(saveFailStore.lastSaveError == nil, true, "save() 成功后 lastSaveError 必须清空，不能沿用上一次的失败文案")
try? FileManager.default.removeItem(at: saveFailDir)

// —— 快速录入：makeQuickEntryTask(title:now:) ——
// 新任务默认落在传入的 now、象限留空、未完成；纯空白标题拒绝；首尾空格裁剪。
let entryNow = d("2026-08-26")

if let t = makeQuickEntryTask(title: "买螺栓", now: entryNow) {
    T.expect(t.plannedDate, entryNow, "新任务的 plannedDate 是传入的\"今天\"")
    T.expect(t.quadrant, Quadrant?.none, "新任务象限留空")
    T.expect(t.completedAt, Date?.none, "新任务未完成")
    T.expect(t.title, "买螺栓", "标题原样保留")
} else {
    T.expect(true, false, "非空标题应该成功创建任务")
}

T.expect(makeQuickEntryTask(title: "", now: entryNow) == nil, true,
         "空字符串标题不产生任务")
T.expect(makeQuickEntryTask(title: "   ", now: entryNow) == nil, true,
         "纯空格标题不产生任务")
T.expect(makeQuickEntryTask(title: "\n\t \n", now: entryNow) == nil, true,
         "纯换行/制表符标题不产生任务")

if let t = makeQuickEntryTask(title: "  两头带空格的标题  ", now: entryNow) {
    T.expect(t.title, "两头带空格的标题", "标题首尾空格被裁掉")
} else {
    T.expect(true, false, "两头带空格但中间有内容的标题应该成功创建任务")
}

// 中间的空格/换行不应被裁掉，只裁两端——避免裁剪逻辑用了过猛的写法
// （比如按空白拆分再 join，会把"今天 下午"误改成"今天下午"）
if let t = makeQuickEntryTask(title: "  今天 下午 交货  ", now: entryNow) {
    T.expect(t.title, "今天 下午 交货", "只裁两端空白，中间的空格原样保留")
} else {
    T.expect(true, false, "带中间空格的标题应该成功创建任务")
}

// —— 象限归类：assignQuadrant / tasksInQuadrant / unclassifiedTasks / unfinishedTasks ——
// 覆盖任务：
//   1. 归类后任务的 quadrant 被正确设置（含改归类、清空归类两种情况）
//   2. tasksInQuadrant(_:) 只返回未完成且属于该象限的
//   3. unclassifiedTasks 只返回未完成且 quadrant == nil 的
//   4. 已完成的任务不出现在任何格子和待归类里
//   5. assignQuadrant 对不存在的 id 静默忽略，不崩溃、不产生副作用

let idUrgentImportant = UUID()
let idImportantNotUrgent = UUID()
let idDoneButClassified = UUID()   // 已完成、但归了类——不该出现在格子里
let idDoneUnclassified = UUID()    // 已完成、且没归类——不该出现在待归类条带里
let idToReclassify = UUID()        // 待归类，测试拖拽归类改变 quadrant

var quadrantDB = Database(tasks: [
    TaskItem(id: idUrgentImportant, title: "回客户邮件", quadrant: .urgentImportant),
    TaskItem(id: idImportantNotUrgent, title: "整理会议纪要找重复项", quadrant: .importantNotUrgent),
    TaskItem(id: idDoneButClassified, title: "已交月度报表", quadrant: .importantNotUrgent,
             completedAt: entryNow),
    TaskItem(id: idDoneUnclassified, title: "回复上一批客户邮件", quadrant: nil, completedAt: entryNow),
    TaskItem(id: idToReclassify, title: "临时想到的事", quadrant: nil),
])

// 1. unfinishedTasks：只数未完成的，含未排日期的（这几条任务都没设 plannedDate）
T.expect(quadrantDB.unfinishedTasks.count, 3, "unfinishedTasks 只包含 3 条未完成任务")
T.expect(Set(quadrantDB.unfinishedTasks.map(\.id)),
         Set([idUrgentImportant, idImportantNotUrgent, idToReclassify]),
         "unfinishedTasks 恰好是那 3 条未完成任务，不多不少")

// 2. tasksInQuadrant(_:)：只返回未完成 + 属于该象限的——已完成的 idDoneButClassified
//    虽然也是 .importantNotUrgent，但不该出现在这个格子里
let importantNotUrgentCell = quadrantDB.tasksInQuadrant(.importantNotUrgent)
T.expect(importantNotUrgentCell.count, 1, "重要不紧急格子只有 1 条未完成任务")
T.expect(importantNotUrgentCell.first?.id, idImportantNotUrgent,
         "重要不紧急格子里是那条未完成的任务，已完成的同象限任务被排除")
T.expect(quadrantDB.tasksInQuadrant(.urgentImportant).map(\.id), [idUrgentImportant],
         "紧急重要格子只有对应的那条")
T.expect(quadrantDB.tasksInQuadrant(.urgentNotImportant).isEmpty, true,
         "紧急不重要格子为空——没有任务归到这个象限")
T.expect(quadrantDB.tasksInQuadrant(.neither).isEmpty, true,
         "都不格子为空——没有任务归到这个象限")

// 3. unclassifiedTasks：只返回未完成 + quadrant == nil 的——已完成的
//    idDoneUnclassified 虽然也没归类，但不该出现在待归类条带里
T.expect(quadrantDB.unclassifiedTasks.map(\.id), [idToReclassify],
         "待归类条带只有那条未完成且未归类的任务，已完成的未归类任务被排除")

// 4. 已完成的任务不出现在任何格子和待归类里——上面几条断言已经分别验证过，
//    这里再从"全局"角度确认一次：把所有格子 + 待归类拼起来，两条已完成任务
//    (idDoneButClassified / idDoneUnclassified) 都不应该出现在这个并集里。
let allVisibleIDs = Set(Quadrant.allCases.flatMap { quadrantDB.tasksInQuadrant($0).map(\.id) })
    .union(quadrantDB.unclassifiedTasks.map(\.id))
T.expect(allVisibleIDs.contains(idDoneButClassified), false,
         "已完成且归类的任务不出现在任何格子里")
T.expect(allVisibleIDs.contains(idDoneUnclassified), false,
         "已完成且未归类的任务不出现在待归类条带里")

// 5. assignQuadrant：拖进某个格子即改变 quadrant
assignQuadrant(taskID: idToReclassify, to: .importantNotUrgent, in: &quadrantDB)
T.expect(quadrantDB.tasks.first(where: { $0.id == idToReclassify })?.quadrant,
         Quadrant?.some(.importantNotUrgent), "归类后任务的 quadrant 被正确设置")
T.expect(quadrantDB.unclassifiedTasks.isEmpty, true,
         "归类后待归类条带里不再有这条任务")
T.expect(quadrantDB.tasksInQuadrant(.importantNotUrgent).map(\.id).sorted(),
         [idImportantNotUrgent, idToReclassify].sorted(),
         "归类后新格子里能看到这条任务，跟原有的任务并存")

// 再拖一次，改归到另一个格子——验证"改归类"（从一个非 nil 象限换到另一个），
// 不只是"从 nil 归类"这一种路径
assignQuadrant(taskID: idToReclassify, to: .urgentNotImportant, in: &quadrantDB)
T.expect(quadrantDB.tasks.first(where: { $0.id == idToReclassify })?.quadrant,
         Quadrant?.some(.urgentNotImportant), "再次归类后 quadrant 换成新的象限")
T.expect(quadrantDB.tasksInQuadrant(.importantNotUrgent).map(\.id), [idImportantNotUrgent],
         "旧格子里不再有这条任务")
T.expect(quadrantDB.tasksInQuadrant(.urgentNotImportant).map(\.id), [idToReclassify],
         "新格子里出现了这条任务")

// 拖出格子清空归类（传 nil）——验证反方向
assignQuadrant(taskID: idToReclassify, to: nil, in: &quadrantDB)
T.expect(quadrantDB.tasks.first(where: { $0.id == idToReclassify })?.quadrant,
         Quadrant?.none, "传 nil 清空归类")
T.expect(quadrantDB.unclassifiedTasks.map(\.id), [idToReclassify],
         "清空归类后重新出现在待归类条带里")

// 6. 找不到的 id：静默忽略，不崩溃、不改变任何现有任务的 quadrant
let dbSnapshotBeforeMissing = quadrantDB
assignQuadrant(taskID: UUID(), to: .urgentImportant, in: &quadrantDB)
T.expect(quadrantDB, dbSnapshotBeforeMissing, "不存在的 id 不产生任何副作用")

// ============================================================================
// —— 日程页结构：象限分组 + 时间筛选 ——
// 覆盖 `Database.unfinishedTasks(quadrant:scope:now:calendar:)`、
// `Database.completedTasks(scope:now:calendar:)`、
// `Database.unfinishedTodayCount(now:calendar:)`、
// 以及 `makeQuickEntryTask(title:now:quadrant:)` 的分组录入路径。
//
// 复用文件顶部已定义的 `wed`（2026-08-26，周三）和 `cal`（周一为一周之始，
// 本周区间是 08-24 周一 ～ 08-30 周日）。
// ============================================================================

let idOverdueUrgentImportant  = UUID()   // 上周一，逾期未完成，紧急重要
let idTodayImportantNotUrgent = UUID()   // 今天，未完成，重要不紧急
let idFridayUrgentNotImportant = UUID()  // 本周五，未完成，紧急不重要——今天筛选看不到，本周筛选能看到
let idNextWeekNeither         = UUID()   // 下周，未完成，都不——两种筛选都看不到
let idTodayUnclassified       = UUID()   // 今天，未完成，未归类
let idDoneTodayUrgentImportant = UUID()  // 今天已完成，计划也在今天，紧急重要——不该出现在未完成组里
let idDoneOverdueCompletedToday = UUID() // 计划在本周一（逾期到今天），今天才做完，重要不紧急——
                                          // 换成按 plannedDate 判就会把它漏出「今天」已完成区，
                                          // 见 completedAtLayer(for:) 上方注释
let idDoneEarlierThisWeekCompleted = UUID() // 本周一就做完了，紧急不重要——完成时间不是今天，
                                             // 「今天」筛选看不到，「本周」筛选能看到

let scopeTestDB = Database(tasks: [
    TaskItem(id: idOverdueUrgentImportant, title: "逾期的紧急重要事",
             quadrant: .urgentImportant, plannedDate: d("2026-08-24")),
    TaskItem(id: idTodayImportantNotUrgent, title: "今天的重要不紧急事",
             quadrant: .importantNotUrgent, plannedDate: wed),
    TaskItem(id: idFridayUrgentNotImportant, title: "周五的紧急不重要事",
             quadrant: .urgentNotImportant, plannedDate: d("2026-08-28")),
    TaskItem(id: idNextWeekNeither, title: "下周的都不事",
             quadrant: .neither, plannedDate: d("2026-09-03")),
    TaskItem(id: idTodayUnclassified, title: "今天的未归类事",
             quadrant: nil, plannedDate: wed),
    TaskItem(id: idDoneTodayUrgentImportant, title: "今天已完成的紧急重要事",
             quadrant: .urgentImportant, plannedDate: wed, completedAt: wed),
    TaskItem(id: idDoneOverdueCompletedToday, title: "计划本周一、逾期后今天才做完的重要不紧急事",
             quadrant: .importantNotUrgent, plannedDate: d("2026-08-24"), completedAt: wed),
    TaskItem(id: idDoneEarlierThisWeekCompleted, title: "本周一就做完的紧急不重要事",
             quadrant: .urgentNotImportant, plannedDate: d("2026-08-20"), completedAt: d("2026-08-24")),
])

// —— 「今天」筛选：逾期任务并入，已完成任务不在未完成组里 ——
T.expect(scopeTestDB.unfinishedTasks(quadrant: .urgentImportant, scope: .today, now: wed, calendar: cal).map(\.id),
         [idOverdueUrgentImportant],
         "今天筛选下，紧急重要组只有那条逾期未完成任务——同象限的已完成任务被排除")
T.expect(scopeTestDB.unfinishedTasks(quadrant: .importantNotUrgent, scope: .today, now: wed, calendar: cal).map(\.id),
         [idTodayImportantNotUrgent],
         "今天筛选下，重要不紧急组只有今天的未完成任务——周一已完成的同象限任务被排除")
T.expect(scopeTestDB.unfinishedTasks(quadrant: .urgentNotImportant, scope: .today, now: wed, calendar: cal).isEmpty, true,
         "今天筛选下，周五的紧急不重要任务还没到，不出现在今天筛选里")
T.expect(scopeTestDB.unfinishedTasks(quadrant: nil, scope: .today, now: wed, calendar: cal).map(\.id),
         [idTodayUnclassified],
         "今天筛选下，未归类组只有今天的未归类任务")

// —— 「本周」筛选：是「今天」的超集，包含今天（含逾期并入）的任务 ——
T.expect(scopeTestDB.unfinishedTasks(quadrant: .urgentImportant, scope: .thisWeek, now: wed, calendar: cal).map(\.id),
         [idOverdueUrgentImportant],
         "本周筛选下，紧急重要组仍然包含逾期任务——本周是今天的超集，不是排除今天")
T.expect(scopeTestDB.unfinishedTasks(quadrant: .urgentNotImportant, scope: .thisWeek, now: wed, calendar: cal).map(\.id),
         [idFridayUrgentNotImportant],
         "本周筛选下，紧急不重要组能看到周五的任务——今天筛选看不到的这条，本周筛选能看到")
T.expect(scopeTestDB.unfinishedTasks(quadrant: .neither, scope: .thisWeek, now: wed, calendar: cal).isEmpty, true,
         "本周筛选下，下周的任务仍然两种筛选都看不到")

// —— 按象限分组：每组只含该象限的、未归类组只含 quadrant == nil 的 ——
T.expect(scopeTestDB.unfinishedTasks(quadrant: .importantNotUrgent, scope: .thisWeek, now: wed, calendar: cal)
            .allSatisfy { $0.quadrant == .importantNotUrgent }, true,
         "重要不紧急组里的任务全部属于该象限，不会混进别的象限")
T.expect(scopeTestDB.unfinishedTasks(quadrant: nil, scope: .thisWeek, now: wed, calendar: cal)
            .allSatisfy { $0.quadrant == nil }, true,
         "未归类组里的任务全部是 quadrant == nil 的，不会混进已归类的任务")

// —— 已完成项按当前 scope 正确返回：判据是 completedAt（完成时间），不是
//    plannedDate（计划日期）。idDoneOverdueCompletedToday 计划在本周一（逾期），
//    但今天才做完，所以「今天」筛选下也要看到它——
//    换成按 plannedDate 判就会漏掉它 ——
T.expect(scopeTestDB.completedTasks(scope: .today, now: wed, calendar: cal).map(\.id).sorted(),
         [idDoneTodayUrgentImportant, idDoneOverdueCompletedToday].sorted(),
         "今天筛选下，已完成区是「今天完成」的两条——不管它们原计划哪天，" +
         "包括逾期后今天才做完的那条")
T.expect(scopeTestDB.completedTasks(scope: .thisWeek, now: wed, calendar: cal).map(\.id).sorted(),
         [idDoneTodayUrgentImportant, idDoneOverdueCompletedToday, idDoneEarlierThisWeekCompleted].sorted(),
         "本周筛选是今天的超集，已完成区还包含本周一就完成的那条")

// —— 菜单栏 `◱ N`：全象限合并、忽略分组，永远按「今天」算 ——
T.expect(scopeTestDB.unfinishedTodayCount(now: wed, calendar: cal), 3,
         "今天未完成条数 = 逾期的紧急重要 + 今天的重要不紧急 + 今天的未归类，跟用户在日程页选的筛选无关")

// —— 在某组录入 → 新任务确实带上了该组的象限（分组输入框走的路径）——
if let t = makeQuickEntryTask(title: "在紧急重要组里加的事", now: wed, quadrant: .urgentImportant) {
    T.expect(t.quadrant, Quadrant?.some(.urgentImportant), "分组输入框录入的新任务带上该组的象限")
    T.expect(t.plannedDate, wed, "分组输入框录入的新任务 plannedDate 是当前的\"今天\"，不跟着 scope 变")
} else {
    T.expect(true, false, "非空标题应该成功创建任务")
}

// 在「未归类」组录入 → quadrant 为 nil，跟顶部常驻框默认行为一致
if let t = makeQuickEntryTask(title: "在未归类组里加的事", now: wed, quadrant: nil) {
    T.expect(t.quadrant, Quadrant?.none, "未归类组录入的新任务 quadrant 为 nil")
} else {
    T.expect(true, false, "非空标题应该成功创建任务")
}

// ============================================================================
// MARK: - 菜单栏「四点呼吸」图标
//
// 分两块：
// 1. `Database.unfinishedTodayCounts(now:calendar:)`——按象限拆开的「今天」
//    未完成条数，统计口径必须跟 `unfinishedTodayCount`（上面那条"= 3"的测试）
//    完全一致，且未归类不计入任何象限。
// 2. `quadrantDotDiameters(...)`——纯数学的"数字 → 直径"换算，不碰 Database。
// ============================================================================

// —— 按象限拆开的今天未完成数，复用上面的 scopeTestDB ——
// wed 当天：紧急重要=1（逾期的那条并入今天）、重要不紧急=1（今天那条）、
// 紧急不重要=0（周五那条今天筛选看不到）、都不=0（下周那条两种筛选都看不到）。
// 未归类那条（idTodayUnclassified）虽然计入 unfinishedTodayCount 的 3 里，
// 但不该出现在下面任何一个象限的计数里。
let todayCounts = scopeTestDB.unfinishedTodayCounts(now: wed, calendar: cal)
T.expect(todayCounts[.urgentImportant],    1, "今天未完成按象限拆分：紧急重要 = 1（逾期的那条并入今天）")
T.expect(todayCounts[.importantNotUrgent], 1, "今天未完成按象限拆分：重要不紧急 = 1")
T.expect(todayCounts[.urgentNotImportant], 0, "今天未完成按象限拆分：紧急不重要 = 0（周五的那条今天筛选看不到）")
T.expect(todayCounts[.neither],            0, "今天未完成按象限拆分：都不 = 0（下周的那条两种筛选都看不到）")
T.expect(todayCounts.values.reduce(0, +) + 1, scopeTestDB.unfinishedTodayCount(now: wed, calendar: cal),
         "四个象限的计数之和 + 1 条未归类 应该正好等于 unfinishedTodayCount 的口径——" +
         "证明按象限拆分跟菜单栏数字 N 用的是同一套统计范围，只是未归类被有意排除在四个点之外")

// 全空库：所有象限都应该是 0，不会抛错或返回 nil
let emptyCounts = Database().unfinishedTodayCounts(now: wed, calendar: cal)
T.expect(Set(emptyCounts.keys), Set(Quadrant.allCases), "unfinishedTodayCounts 总是四个 key 齐全，即使库是空的")
T.expect(emptyCounts.values.allSatisfy { $0 == 0 }, true, "空库时四个象限的计数都是 0")

// —— quadrantDotDiameters：纯数学的"数字 → 直径"换算 ——

// 1. 四个数都是 0 → 四个直径都等于 minDiameter（默认 0.13），不是"接近 0"
let allZero = quadrantDotDiameters(urgentImportant: 0, importantNotUrgent: 0,
                                   urgentNotImportant: 0, neither: 0)
T.expect(allZero, QuadrantDotDiameters(urgentImportant: 0.13, importantNotUrgent: 0.13,
                                       urgentNotImportant: 0.13, neither: 0.13),
         "四个象限都为 0 时，四个直径都精确等于 minDiameter")

// 2. 某象限最大 → 它的直径精确等于 maxDiameter（默认 0.44）
let oneMax = quadrantDotDiameters(urgentImportant: 7, importantNotUrgent: 2,
                                  urgentNotImportant: 1, neither: 0)
T.expect(oneMax.urgentImportant, 0.44, "计数最大的象限（7，四个里最大）直径精确等于 maxDiameter")

// 3. 计数为 0 的象限，直径必须是精确的 minDiameter，不是"按比例算出来的接近 0 的值"——
//    如果实现改成对 0 也走 ratio = 0/maxCount 那条公式路径，算出来的仍然是
//    minDiameter + 0*(max-min) = minDiameter，数值上凑巧一样；这里要验证的
//    是"0 走的是常量分支，不是掉进了公式"，而不只是数值。
T.expect(oneMax.neither, 0.13, "计数为 0 的象限（neither），直径是精确的 minDiameter")

// 4. 相对比例：(4, 2, 0, 0) 时，第二个点应该严格介于 min 和 max 之间，
//    且明显大于 minDiameter（不是贴着下限的一个数）
let ratioCase = quadrantDotDiameters(urgentImportant: 4, importantNotUrgent: 2,
                                     urgentNotImportant: 0, neither: 0)
T.expect(ratioCase.urgentImportant, 0.44, "(4,2,0,0) 里 4 是最大值，直径精确等于 maxDiameter")
T.expect(ratioCase.importantNotUrgent > 0.13, true, "(4,2,0,0) 里的 2 应该明显大于 minDiameter，不是贴着下限")
T.expect(ratioCase.importantNotUrgent < 0.44, true, "(4,2,0,0) 里的 2 没到最大值，直径应该严格小于 maxDiameter")
// 2/4 = 0.5，插值应该落在 min 和 max 的中点附近（0.13 + 0.5*0.31 = 0.285）
T.expect(abs(ratioCase.importantNotUrgent - 0.285) < 0.001, true,
         "(4,2,0,0) 里 2 是最大值 4 的一半，直径应该落在 min-max 区间的中点附近")

// 5. 只有一个象限非 0 时不应该除零崩溃——此时 maxCount 就是那唯一的非零值，
//    该象限直径精确等于 maxDiameter，其余三个都是 minDiameter
let singleNonZero = quadrantDotDiameters(urgentImportant: 0, importantNotUrgent: 5,
                                         urgentNotImportant: 0, neither: 0)
T.expect(singleNonZero, QuadrantDotDiameters(urgentImportant: 0.13, importantNotUrgent: 0.44,
                                             urgentNotImportant: 0.13, neither: 0.13),
         "只有一个象限非 0 时不除零崩溃，该象限直接是 maxDiameter，其余是 minDiameter")

// 并列最大：两个象限同为最大值，两个都应该精确等于 maxDiameter（都不经过除法）
let tiedMax = quadrantDotDiameters(urgentImportant: 3, importantNotUrgent: 3,
                                   urgentNotImportant: 1, neither: 0)
T.expect(tiedMax.urgentImportant, 0.44, "并列最大的两个象限之一，直径精确等于 maxDiameter")
T.expect(tiedMax.importantNotUrgent, 0.44, "并列最大的两个象限之二，直径精确等于 maxDiameter")

// value(for:) 按象限取值，跟对应字段一致
T.expect(ratioCase.value(for: .urgentImportant), ratioCase.urgentImportant, "value(for:) 取 urgentImportant 字段")
T.expect(ratioCase.value(for: .neither), ratioCase.neither, "value(for:) 取 neither 字段")

// [Quadrant: Int] 便利重载跟四参数版本结果一致，且缺失的 key 按 0 处理
let dictForm = quadrantDotDiameters(counts: [.urgentImportant: 4, .importantNotUrgent: 2])
T.expect(dictForm, ratioCase, "[Quadrant: Int] 便利重载跟四参数版本结果一致，缺失的 key（紧急不重要、都不）按 0 处理")

// ============================================================================
// —— 日程页调整任务顺序：Reordering.swift ——
// 顺序存在 db.tasks 数组的先后里，不加字段。覆盖：
//   - 移到某任务之前（含跨组改象限、移进未归类 → nil、其他组相对顺序不变）
//   - 移到组末尾（含目标组为空）、移到最前 / 最后
//   - 上移 / 下移以「当前筛选下可见的邻居」为准（跳过不可见任务）——最容易做错的一条
//   - 边界：首个上移、末个下移、拖到自己、不存在的 id、已完成的任务 → 无变化
//   - 每个操作后总数不变、无重复、无丢失
// 复用文件顶部的 `wed`（2026-08-26 周三）和 `cal`。
// ============================================================================

func roTask(_ title: String, _ q: Quadrant?, _ date: String? = "2026-08-26",
            done: Bool = false) -> TaskItem {
    TaskItem(title: title, quadrant: q, plannedDate: date.map(d),
             completedAt: done ? wed : nil)
}
/// 某组在筛选下的可见标题列表——测试断言都用标题，比 UUID 好读。
func roTitles(_ db: Database, _ q: Quadrant?, _ scope: ScheduleScope = .today) -> [String] {
    db.unfinishedTasks(quadrant: q, scope: scope, now: wed, calendar: cal).map(\.title)
}
/// 不变量：任务总数不变、没有重复 id、没有丢失（id 集合相同）。
func roIntegrity(_ before: Database, _ after: Database, _ what: String) {
    T.expect(after.tasks.count, before.tasks.count, "\(what)：任务总数不变")
    T.expect(Set(after.tasks.map(\.id)).count, after.tasks.count, "\(what)：没有重复 id")
    T.expect(Set(after.tasks.map(\.id)), Set(before.tasks.map(\.id)), "\(what)：没有任务丢失")
}

// 数组里故意把各组交错摆放，才能证明"其他组相对顺序不受影响"
let roUI1 = roTask("UI1", .urgentImportant), roIN1 = roTask("IN1", .importantNotUrgent)
let roUI2 = roTask("UI2", .urgentImportant), roN1  = roTask("N1", nil)
let roIN2 = roTask("IN2", .importantNotUrgent), roUI3 = roTask("UI3", .urgentImportant)
let roDone = roTask("DONE", .urgentImportant, done: true)
let roBase = Database(tasks: [roUI1, roIN1, roUI2, roN1, roIN2, roUI3, roDone])
func roTitleOrder(_ db: Database) -> [String] { db.tasks.map(\.title) }

T.expect(roTitleOrder(roBase), ["UI1", "IN1", "UI2", "N1", "IN2", "UI3", "DONE"], "测试夹具的数组顺序")
T.expect(roTitles(roBase, .urgentImportant), ["UI1", "UI2", "UI3"], "夹具：紧急重要组可见顺序")

// 1. 移到某任务之前——同组，往前
do {
    var db = roBase
    let changed = db.moveTask(roUI3.id, before: roUI1.id)
    T.expect(changed, true, "UI3 移到 UI1 之前：返回 true")
    T.expect(roTitles(db, .urgentImportant), ["UI3", "UI1", "UI2"], "UI3 移到 UI1 之前：本组顺序正确")
    T.expect(roTitles(db, .importantNotUrgent), ["IN1", "IN2"], "同组往前移：其他组（重要不紧急）相对顺序不变")
    T.expect(roTitles(db, nil), ["N1"], "同组往前移：未归类组不变")
    T.expect(roTitleOrder(db), ["UI3", "UI1", "IN1", "UI2", "N1", "IN2", "DONE"], "同组往前移：数组整体顺序")
    roIntegrity(roBase, db, "同组往前移")
}
// 1b. 同组，往后（目标在被挪动者之后，移除后下标会前移，容易错一位）
do {
    var db = roBase
    db.moveTask(roUI1.id, before: roUI3.id)
    T.expect(roTitles(db, .urgentImportant), ["UI2", "UI1", "UI3"], "UI1 移到 UI3 之前（往后）：本组顺序正确")
    T.expect(roTitles(db, .importantNotUrgent), ["IN1", "IN2"], "同组往后移：其他组相对顺序不变")
    roIntegrity(roBase, db, "同组往后移")
}
// 1c. 本来就紧挨在目标之前、且同象限 → 数据没有变化，返回 false
do {
    let a = roTask("A", .neither), b = roTask("B", .neither), c = roTask("C", .neither)
    var db = Database(tasks: [a, b, c])
    T.expect(db.moveTask(b.id, before: c.id), false, "B 本来就紧挨在 C 之前：返回 false")
    T.expect(roTitleOrder(db), ["A", "B", "C"], "B 本来就紧挨在 C 之前：顺序不变")
}

// 2. 跨组移动：象限被改成目标组的
do {
    var db = roBase
    db.moveTask(roIN2.id, before: roUI2.id)
    let moved = db.tasks.first { $0.id == roIN2.id }!
    T.expect(moved.quadrant, .urgentImportant, "IN2 拖到 UI2 之前：象限变成目标组（紧急重要）")
    T.expect(roTitles(db, .urgentImportant), ["UI1", "IN2", "UI2", "UI3"], "跨组：目标组里插在目标之前")
    T.expect(roTitles(db, .importantNotUrgent), ["IN1"], "跨组：原组不再含它，剩余相对顺序不变")
    T.expect(roTitles(db, nil), ["N1"], "跨组：未归类组不受影响")
    roIntegrity(roBase, db, "跨组移动")
}
// 2b. 移进「未归类」→ quadrant 为 nil
do {
    var db = roBase
    db.moveTask(roUI1.id, before: roN1.id)
    T.expect(db.tasks.first { $0.id == roUI1.id }!.quadrant, Quadrant?.none, "UI1 拖到未归类的 N1 之前：象限变 nil")
    T.expect(roTitles(db, nil), ["UI1", "N1"], "移进未归类：插在目标之前")
    T.expect(roTitles(db, .urgentImportant), ["UI2", "UI3"], "移进未归类：原组剩余顺序不变")
    roIntegrity(roBase, db, "移进未归类")
}
// 2c. 从「未归类」拖进某象限
do {
    var db = roBase
    db.moveTask(roN1.id, before: roIN1.id)
    T.expect(db.tasks.first { $0.id == roN1.id }!.quadrant, .importantNotUrgent, "N1 拖到 IN1 之前：象限从 nil 变成重要不紧急")
    T.expect(roTitles(db, .importantNotUrgent), ["N1", "IN1", "IN2"], "未归类拖进象限：插在目标之前")
    T.expect(roTitles(db, nil), [], "未归类组清空")
    roIntegrity(roBase, db, "未归类拖进象限")
}

// 3. 移到某组末尾
do {
    var db = roBase
    db.moveTaskToEnd(roIN1.id, ofGroup: .urgentImportant)
    T.expect(db.tasks.first { $0.id == roIN1.id }!.quadrant, .urgentImportant, "IN1 移到紧急重要组末尾：象限被改")
    T.expect(roTitles(db, .urgentImportant), ["UI1", "UI2", "UI3", "IN1"], "移到非空组末尾：排在最后")
    T.expect(roTitles(db, .importantNotUrgent), ["IN2"], "原组剩余不变")
    roIntegrity(roBase, db, "移到非空组末尾")
}
// 3b. 目标组为空
do {
    var db = roBase
    T.expect(roTitles(db, .neither), [], "夹具：「都不」组原本是空的")
    let changed = db.moveTaskToEnd(roUI2.id, ofGroup: .neither)
    T.expect(changed, true, "拖进空组：返回 true")
    T.expect(db.tasks.first { $0.id == roUI2.id }!.quadrant, .neither, "拖进空组：象限被改成该组")
    T.expect(roTitles(db, .neither), ["UI2"], "拖进空组：它成为该组唯一一条")
    T.expect(roTitles(db, .urgentImportant), ["UI1", "UI3"], "拖进空组：原组剩余顺序不变")
    roIntegrity(roBase, db, "拖进空组")
}
// 3c. 拖进空的「未归类」组 → nil
do {
    var db = Database(tasks: [roTask("A", .urgentImportant), roTask("B", .neither)])
    db.moveTaskToEnd(db.tasks[0].id, ofGroup: nil)
    T.expect(roTitles(db, nil), ["A"], "拖进空的未归类组")
    T.expect(db.tasks.first { $0.title == "A" }!.quadrant, Quadrant?.none, "拖进未归类组：象限为 nil")
}
// 3d. 组末尾含不可见的同组任务：排在所有同组任务之后，切换筛选后仍是最后一个
do {
    let a = roTask("A", .urgentImportant), h = roTask("H", .urgentImportant, "2026-09-03")   // 下周，两个筛选都看不见
    let b = roTask("B", .importantNotUrgent)
    var db = Database(tasks: [a, h, b])
    db.moveTaskToEnd(b.id, ofGroup: .urgentImportant)
    T.expect(roTitleOrder(db), ["A", "H", "B"], "组末尾：排在不可见的同组任务之后")
    T.expect(roTitles(db, .urgentImportant), ["A", "B"], "组末尾：可见列表里是最后一个")
}

// 4. 移到最前 / 最后
do {
    var db = roBase
    db.moveTaskToFront(roUI3.id)
    T.expect(roTitles(db, .urgentImportant), ["UI3", "UI1", "UI2"], "UI3 移到最前")
    T.expect(roTitles(db, .importantNotUrgent), ["IN1", "IN2"], "移到最前：其他组不变")
    roIntegrity(roBase, db, "移到最前")

    var db2 = roBase
    db2.moveTaskToBack(roUI1.id)
    T.expect(roTitles(db2, .urgentImportant), ["UI2", "UI3", "UI1"], "UI1 移到最后")
    T.expect(roTitles(db2, .importantNotUrgent), ["IN1", "IN2"], "移到最后：其他组不变")
    T.expect(db2.tasks.first { $0.id == roUI1.id }!.quadrant, .urgentImportant, "移到最后：象限不变")
    roIntegrity(roBase, db2, "移到最后")

    // 未归类组里的最前 / 最后（quadrant == nil 也要成立）
    let n1 = roTask("N1", nil), n2 = roTask("N2", nil), n3 = roTask("N3", nil)
    var db3 = Database(tasks: [n1, n2, n3])
    db3.moveTaskToFront(n3.id)
    T.expect(roTitles(db3, nil), ["N3", "N1", "N2"], "未归类组：移到最前")
    db3.moveTaskToBack(n3.id)
    T.expect(roTitles(db3, nil), ["N1", "N2", "N3"], "未归类组：移到最后")
}
// 4b. 已经是最前 / 最后 → 无变化
do {
    var db = roBase
    T.expect(db.moveTaskToFront(roUI1.id), false, "本来就是最前：移到最前返回 false")
    T.expect(db, roBase, "本来就是最前：数据不变")
    let a = roTask("A", .neither), b = roTask("B", .neither)
    var single = Database(tasks: [a, b])
    T.expect(single.moveTaskToBack(b.id), false, "本来就是最后：移到最后返回 false")
    T.expect(roTitleOrder(single), ["A", "B"], "本来就是最后：数据不变")
}

// 5. 上移 / 下移——以「当前筛选下可见的邻居」为准，不是数组里的前一个元素
//    数组 [A(今天), X(别组), H(下周·同组·不可见), B(今天)]：
//    B 在数组里的前一格是 H（不可见），再前面是 X（别组）。如果直接和数组前一格交换，
//    B 与 H 互换，可见列表仍是 [A, B]——界面上"什么都没变"。正确结果 B 要跑到 A 前面。
do {
    let a = roTask("A", .urgentImportant), x = roTask("X", .importantNotUrgent)
    let h = roTask("H", .urgentImportant, "2026-09-03")
    let b = roTask("B", .urgentImportant)
    let db0 = Database(tasks: [a, x, h, b])
    T.expect(roTitles(db0, .urgentImportant, .today), ["A", "B"], "夹具：「今天」筛选下 H 看不见，可见 [A, B]")
    T.expect(roTitles(db0, .urgentImportant, .thisWeek), ["A", "B"], "夹具：「本周」筛选下 H（下周）也看不见")

    var db = db0
    let changed = db.moveTaskUp(b.id, scope: .today, now: wed, calendar: cal)
    T.expect(changed, true, "上移跳过不可见任务：返回 true")
    T.expect(roTitles(db, .urgentImportant, .today), ["B", "A"], "上移跳过不可见任务：可见列表里 B 确实上移了一位")
    T.expect(roTitles(db, .importantNotUrgent, .today), ["X"], "上移：别组不受影响")
    roIntegrity(db0, db, "上移跳过不可见任务")

    // 对称：下移
    var db2 = db0
    let changed2 = db2.moveTaskDown(a.id, scope: .today, now: wed, calendar: cal)
    T.expect(changed2, true, "下移跳过不可见任务：返回 true")
    T.expect(roTitles(db2, .urgentImportant, .today), ["B", "A"], "下移跳过不可见任务：可见列表里 A 确实下移了一位")
    T.expect(roTitles(db2, .importantNotUrgent, .today), ["X"], "下移：别组不受影响")
    roIntegrity(db0, db2, "下移跳过不可见任务")
}
// 5b. 筛选决定谁是邻居：周五的任务在「今天」下不可见、在「本周」下可见
do {
    let a = roTask("A", .urgentImportant), fri = roTask("FRI", .urgentImportant, "2026-08-28")
    let b = roTask("B", .urgentImportant)
    let db0 = Database(tasks: [a, fri, b])
    T.expect(roTitles(db0, .urgentImportant, .today), ["A", "B"], "夹具：今天筛选看不见周五的 FRI")
    T.expect(roTitles(db0, .urgentImportant, .thisWeek), ["A", "FRI", "B"], "夹具：本周筛选看得见 FRI")

    var db = db0
    db.moveTaskUp(b.id, scope: .thisWeek, now: wed, calendar: cal)
    T.expect(roTitles(db, .urgentImportant, .thisWeek), ["A", "B", "FRI"], "本周筛选下 B 上移一位：越过的是可见的 FRI，不是 A")

    var db2 = db0
    db2.moveTaskUp(b.id, scope: .today, now: wed, calendar: cal)
    T.expect(roTitles(db2, .urgentImportant, .today), ["B", "A"], "今天筛选下 B 上移一位：越过的是 A")
}
// 5c. 普通上移 / 下移（无隐藏任务）
do {
    var db = roBase
    db.moveTaskUp(roUI3.id, scope: .today, now: wed, calendar: cal)
    T.expect(roTitles(db, .urgentImportant), ["UI1", "UI3", "UI2"], "UI3 上移一位")
    roIntegrity(roBase, db, "普通上移")
    var db2 = roBase
    db2.moveTaskDown(roUI1.id, scope: .today, now: wed, calendar: cal)
    T.expect(roTitles(db2, .urgentImportant), ["UI2", "UI1", "UI3"], "UI1 下移一位")
    T.expect(roTitles(db2, .importantNotUrgent), ["IN1", "IN2"], "下移：其他组不变")
    roIntegrity(roBase, db2, "普通下移")
}

// 6. 边界：什么都不做、不崩溃
do {
    var db = roBase
    T.expect(db.moveTaskUp(roUI1.id, scope: .today, now: wed, calendar: cal), false, "首个上移：返回 false")
    T.expect(db, roBase, "首个上移：无变化")
    T.expect(db.moveTaskDown(roUI3.id, scope: .today, now: wed, calendar: cal), false, "末个下移：返回 false")
    T.expect(db, roBase, "末个下移：无变化")
    T.expect(db.moveTask(roUI2.id, before: roUI2.id), false, "拖到自己身上：返回 false")
    T.expect(db, roBase, "拖到自己身上：无变化")
    T.expect(db.moveTask(UUID(), before: roUI1.id), false, "被拖的 id 不存在：返回 false")
    T.expect(db, roBase, "被拖的 id 不存在：无变化")
    T.expect(db.moveTask(roUI1.id, before: UUID()), false, "目标 id 不存在：返回 false")
    T.expect(db, roBase, "目标 id 不存在：无变化（也不会被改象限）")
    T.expect(db.moveTaskToEnd(UUID(), ofGroup: .neither), false, "移到组末尾：id 不存在返回 false")
    T.expect(db.moveTaskToFront(UUID()), false, "移到最前：id 不存在返回 false")
    T.expect(db.moveTaskToBack(UUID()), false, "移到最后：id 不存在返回 false")
    T.expect(db.moveTaskUp(UUID(), scope: .today, now: wed, calendar: cal), false, "上移：id 不存在返回 false")
    T.expect(db.moveTaskDown(UUID(), scope: .today, now: wed, calendar: cal), false, "下移：id 不存在返回 false")
    T.expect(db, roBase, "各种不存在的 id：整体无变化")

}
// 6b. 已完成的任务不参与排序：既不能被挪，也不能当落点
do {
    var db = roBase
    T.expect(db.moveTask(roDone.id, before: roUI1.id), false, "已完成任务不能被挪动")
    T.expect(db.moveTask(roUI1.id, before: roDone.id), false, "已完成任务不能当落点")
    T.expect(db.moveTaskToEnd(roDone.id, ofGroup: .neither), false, "已完成任务不能被移到组末尾")
    T.expect(db.moveTaskToFront(roDone.id), false, "已完成任务不能移到最前")
    T.expect(db.moveTaskToBack(roDone.id), false, "已完成任务不能移到最后")
    T.expect(db.moveTaskUp(roDone.id, scope: .today, now: wed, calendar: cal), false, "已完成任务不能上移")
    T.expect(db, roBase, "已完成任务相关操作：整体无变化（象限也没被改）")
}
// 6c. 当前筛选下不可见的任务调用上移 / 下移 → 无变化
do {
    let a = roTask("A", .urgentImportant), h = roTask("H", .urgentImportant, "2026-09-03")
    let db0 = Database(tasks: [a, h])
    var db = db0
    T.expect(db.moveTaskUp(h.id, scope: .today, now: wed, calendar: cal), false, "不可见任务上移：无变化")
    T.expect(db.moveTaskDown(h.id, scope: .today, now: wed, calendar: cal), false, "不可见任务下移：无变化")
    T.expect(db, db0, "不可见任务上移 / 下移：数据不变")
}

// 7. 排序后经过存取一遍，顺序和象限原样保留（存储格式没动，顺序就是数组顺序）
do {
    var db = roBase
    db.moveTask(roUI3.id, before: roN1.id)
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("quadrant-reorder-\(UUID().uuidString).json")
    let s = Store(fileURL: url); s.db = db; try s.save()
    let r = Store(fileURL: url); try r.load()
    T.expect(r.db.tasks.map(\.title), db.tasks.map(\.title), "顺序存盘再读回：数组顺序不变")
    T.expect(r.db.tasks.map(\.quadrant), db.tasks.map(\.quadrant), "顺序存盘再读回：象限不变")
    try? FileManager.default.removeItem(at: url)
}


// =====================================================================
// 长期项目：节奏 / 数量制 / 习惯实例自动生成 / 建项目与转项目
// =====================================================================

func idsUnique(_ db: Database) -> Bool {
    Set(db.tasks.map(\.id)).count == db.tasks.count
        && Set(db.projects.map(\.id)).count == db.projects.count
}

// —— 1. 旧格式 JSON 必须原样能读（最重要）——
//
// 下面这段是升级前 Store 实际会写出的格式：Project 只有 id/title/progress/
// lastProgressedAt/isActive，TaskItem 只有旧字段，日期 ISO8601，prettyPrinted + sortedKeys。
// 解码一旦失败，App 会走损坏恢复：把用户的 db.json 改名备份、以空库启动。
do {
    let legacyJSON = """
    {
      "projects" : [
        {
          "id" : "11111111-1111-1111-1111-111111111111",
          "isActive" : true,
          "lastProgressedAt" : "2026-08-20T04:00:00Z",
          "progress" : 40,
          "title" : "读完一本书"
        },
        {
          "id" : "22222222-2222-2222-2222-222222222222",
          "isActive" : false,
          "progress" : 0,
          "title" : "旧归档项目"
        }
      ],
      "tasks" : [
        {
          "completedAt" : "2026-08-25T08:30:00Z",
          "id" : "33333333-3333-3333-3333-333333333333",
          "plannedDate" : "2026-08-25T00:00:00Z",
          "projectID" : "11111111-1111-1111-1111-111111111111",
          "quadrant" : "importantNotUrgent",
          "timeSlot" : "9:00–11:00",
          "title" : "整理会议纪要"
        },
        {
          "id" : "44444444-4444-4444-4444-444444444444",
          "title" : "只有 id 和标题的最简任务"
        }
      ]
    }
    """
    let legacyDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("quadrant-legacy-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
    let legacyFile = legacyDir.appendingPathComponent("db.json")
    try Data(legacyJSON.utf8).write(to: legacyFile)

    // 走 Store 实际用的路径（Store.load 里的 JSONDecoder + .iso8601），不是自己另配一个
    let legacyStore = Store(fileURL: legacyFile)
    let recoverErr = legacyStore.loadOrRecover()
    T.expect(recoverErr == nil, true, "旧格式 JSON：loadOrRecover 不报错（不触发损坏恢复）")
    T.expect(legacyStore.lastBackupURL == nil, true, "旧格式 JSON：没有生成 corrupted 备份")
    T.expect(FileManager.default.fileExists(atPath: legacyFile.path), true, "旧格式 JSON：原文件没被改名")
    T.expect(legacyStore.db.projects.count, 2, "旧格式：项目数正确")
    T.expect(legacyStore.db.tasks.count, 2, "旧格式：任务数正确（没被空库顶掉）")

    // 解码失败时库被清空；先判长度再取下标，保证失败表现为断言失败而不是越界崩溃
    if legacyStore.db.projects.count == 2 && legacyStore.db.tasks.count == 2 {
        let p0 = legacyStore.db.projects[0]
        T.expect(p0.title, "读完一本书", "旧格式：项目标题")
        T.expect(p0.progress, 40, "旧格式：项目进度")
        T.expect(p0.isActive, true, "旧格式：isActive")
        T.expect(p0.lastProgressedAt != nil, true, "旧格式：lastProgressedAt 保留")
        T.expect(p0.cadence, Cadence?.none, "旧格式：cadence 为 nil")
        T.expect(p0.targetCount, Int?.none, "旧格式：targetCount 为 nil")
        T.expect(p0.doneCount, Int?.none, "旧格式：doneCount 为 nil")
        T.expect(p0.stepSize, Int?.none, "旧格式：stepSize 为 nil")
        T.expect(p0.createdAt, Date?.none, "旧格式：createdAt 为 nil")
        T.expect(p0.habitGeneratedThrough, Date?.none, "旧格式：habitGeneratedThrough 为 nil")
        T.expect(p0.effectiveCadence, .irregular, "旧格式：节奏视为 irregular")
        T.expect(p0.staleThresholdDays, 14, "旧格式：阈值 14 天")
        T.expect(legacyStore.db.projects[1].isActive, false, "旧格式：归档项目 isActive=false")
        T.expect(legacyStore.db.projects[1].lastProgressedAt, Date?.none, "旧格式：缺省的 lastProgressedAt 仍为 nil")

        let t0 = legacyStore.db.tasks[0]
        T.expect(t0.title, "整理会议纪要", "旧格式：任务标题")
        T.expect(t0.quadrant, .importantNotUrgent, "旧格式：任务象限")
        T.expect(t0.timeSlot, "9:00–11:00", "旧格式：时间段")
        T.expect(t0.projectID?.uuidString, "11111111-1111-1111-1111-111111111111", "旧格式：projectID")
        T.expect(t0.isDone, true, "旧格式：completedAt 保留")
        T.expect(t0.isHabitInstance, Bool?.none, "旧格式：isHabitInstance 为 nil")
        T.expect(legacyStore.db.tasks[1].isHabitInstance, Bool?.none, "旧格式：最简任务也能读")

    }

    // 读完再存一遍：旧项目不应凭空多出新键（可选字段 nil → 不编码）
    try legacyStore.save()
    let resaved = try String(contentsOf: legacyFile, encoding: .utf8)
    for key in ["cadence", "targetCount", "doneCount", "stepSize", "createdAt",
                "habitGeneratedThrough", "isHabitInstance"] {
        T.expect(resaved.contains("\"\(key)\""), false, "旧数据重存后不出现新键 \(key)")
    }
    try? FileManager.default.removeItem(at: legacyDir)
}

// 反过来：新格式编码再解码，新字段一个不丢
do {
    let created = d("2026-08-20"), through = d("2026-08-25")
    let pid = UUID()
    let db0 = Database(
        tasks: [TaskItem(title: "学音标", quadrant: .importantNotUrgent,
                         plannedDate: d("2026-08-25"), projectID: pid, isHabitInstance: true)],
        projects: [Project(id: pid, title: "学音标", isActive: true,
                           cadence: .daily, targetCount: 48, doneCount: 5, stepSize: 3,
                           createdAt: created, habitGeneratedThrough: through)])
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("quadrant-newfmt-\(UUID().uuidString).json")
    let s1 = Store(fileURL: url); s1.db = db0; try s1.save()
    let s2 = Store(fileURL: url); try s2.load()
    T.expect(s2.db, db0, "新格式存取：整库相等")
    let np = s2.db.projects[0]
    T.expect(np.cadence, Cadence?.some(.daily), "新格式存取：cadence")
    T.expect(np.targetCount, Int?.some(48), "新格式存取：targetCount")
    T.expect(np.doneCount, Int?.some(5), "新格式存取：doneCount")
    T.expect(np.stepSize, Int?.some(3), "新格式存取：stepSize")
    T.expect(np.createdAt, Date?.some(created), "新格式存取：createdAt")
    T.expect(np.habitGeneratedThrough, Date?.some(through), "新格式存取：habitGeneratedThrough")
    T.expect(s2.db.tasks[0].isHabitInstance, Bool?.some(true), "新格式存取：isHabitInstance")
    try? FileManager.default.removeItem(at: url)
}

// —— 2. 阈值随节奏变 ——
do {
    func pj(_ c: Cadence?, daysAgo n: Int) -> ProgressState {
        let last = cal.date(byAdding: .day, value: -n, to: wed)!
        return progressState(for: Project(title: "p", lastProgressedAt: last, cadence: c),
                             now: wed, calendar: cal)
    }
    T.expect(pj(.daily, daysAgo: 1), .normal(days: 1), "daily 1 天 = 正常")
    T.expect(pj(.daily, daysAgo: 2), .stale(days: 2),  "daily 2 天 = 橙色")
    T.expect(pj(.weekly, daysAgo: 7), .normal(days: 7), "weekly 7 天 = 正常")
    T.expect(pj(.weekly, daysAgo: 8), .stale(days: 8),  "weekly 8 天 = 橙色")
    T.expect(pj(.irregular, daysAgo: 13), .normal(days: 13), "irregular 13 天 = 正常")
    T.expect(pj(.irregular, daysAgo: 14), .stale(days: 14),  "irregular 14 天 = 橙色")
    T.expect(pj(nil, daysAgo: 13), .normal(days: 13), "无节奏（旧数据）13 天 = 正常")
    T.expect(pj(nil, daysAgo: 14), .stale(days: 14),  "无节奏（旧数据）14 天 = 橙色")
    T.expect(progressState(for: Project(title: "p", cadence: .daily), now: wed, calendar: cal),
             .neverStarted, "daily 从未推进 = neverStarted")
}

// —— 3. 打勾 / 取消打勾：计数与上次推进 ——
do {
    let pid = UUID()
    func setup(target: Int?, done: Int?, step: Int?, last: Date? = d("2026-08-01"))
        -> (Database, UUID, UUID) {
        let t1 = TaskItem(title: "a", projectID: pid), t2 = TaskItem(title: "b", projectID: pid)
        let db = Database(tasks: [t1, t2],
                          projects: [Project(id: pid, title: "P", lastProgressedAt: last,
                                             targetCount: target, doneCount: done, stepSize: step)])
        return (db, t1.id, t2.id)
    }

    // 打勾 +stepSize
    var (db, a, b) = setup(target: 48, done: 0, step: 3)
    T.expect(toggleTaskCompletion(a, in: &db, at: wed, calendar: cal), true, "打勾返回 true")
    T.expect(db.projects[0].doneCount, 3, "打勾 +stepSize(3)")
    T.expect(db.tasks[0].completedAt, Date?.some(wed), "打勾写入 completedAt")
    T.expect(db.projects[0].lastProgressedAt, Date?.some(wed), "打勾仍刷新上次推进")
    // 取消 −stepSize，且不回滚上次推进
    let later = d("2026-08-27")
    toggleTaskCompletion(a, in: &db, at: later, calendar: cal)
    T.expect(db.projects[0].doneCount, 0, "取消打勾 −stepSize 回到 0")
    T.expect(db.tasks[0].completedAt, Date?.none, "取消打勾清空 completedAt")
    T.expect(db.projects[0].lastProgressedAt, Date?.some(wed), "取消打勾不回滚上次推进（已知局限）")
    T.expect(db.tasks.count, 2, "打勾/取消：任务总数不变")
    T.expect(idsUnique(db), true, "打勾/取消：id 仍唯一")

    // 不低于 0
    (db, a, b) = setup(target: 48, done: 1, step: 3)
    toggleTaskCompletion(b, in: &db, at: wed, calendar: cal)       // 先 +3 → 4
    db.projects[0].doneCount = 1                    // 模拟手动改成 1
    toggleTaskCompletion(b, in: &db, at: wed, calendar: cal)       // 取消 −3 → 夹到 0
    T.expect(db.projects[0].doneCount, 0, "取消打勾不低于 0")

    // 封顶
    (db, a, b) = setup(target: 10, done: 8, step: 3)
    toggleTaskCompletion(a, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, 10, "打勾封顶 targetCount")

    // stepSize 缺省 = 1
    (db, a, b) = setup(target: 12, done: nil, step: nil)
    toggleTaskCompletion(a, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, 1, "stepSize 缺省为 1，doneCount 缺省为 0")
    toggleTaskCompletion(b, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, 2, "再勾一条 +1")

    // 无 targetCount：完全不碰计数
    (db, a, b) = setup(target: nil, done: nil, step: 5)
    toggleTaskCompletion(a, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, Int?.none, "无 targetCount：打勾不碰 doneCount")
    T.expect(db.projects[0].lastProgressedAt, Date?.some(wed), "无 targetCount：照样刷新上次推进")
    toggleTaskCompletion(a, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, Int?.none, "无 targetCount：取消打勾也不碰 doneCount")

    // 手动加的步骤（非习惯实例）同样 +1；无关联项目的任务不影响任何项目
    (db, a, b) = setup(target: 12, done: 0, step: nil)
    let loose = TaskItem(title: "没有项目")
    db.tasks.append(loose)
    toggleTaskCompletion(loose.id, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, 0, "无项目任务打勾：不影响项目计数")
    T.expect(db.projects[0].lastProgressedAt, Date?.some(d("2026-08-01")), "无项目任务打勾：不动上次推进")
    T.expect(db.tasks[2].isDone, true, "无项目任务照常打勾")

    // 找不到任务：返回 false，库不变
    let before = db
    T.expect(toggleTaskCompletion(UUID(), in: &db, at: wed, calendar: cal), false, "找不到任务返回 false")
    T.expect(db, before, "找不到任务：库不变")
}

// —— 4. 习惯实例自动生成 ——
do {
    func habit(_ c: Cadence, created: Date? = nil, through: Date? = nil,
               target: Int? = nil, done: Int? = nil, active: Bool = true) -> Project {
        Project(title: "学音标", isActive: active, cadence: c, targetCount: target,
                doneCount: done, createdAt: created, habitGeneratedThrough: through)
    }

    // daily：当天生成一条，字段齐全
    var db = Database(projects: [habit(.daily)])
    let pid = db.projects[0].id
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 1, "daily 当天生成 1 条")
    T.expect(db.tasks.count, 1, "daily：任务总数 1")
    let t = db.tasks[0]
    T.expect(t.title, "学音标", "实例标题 = 项目名")
    T.expect(t.plannedDate, Date?.some(wed), "实例 plannedDate = 当天 0 点")
    T.expect(t.projectID, UUID?.some(pid), "实例关联项目")
    T.expect(t.quadrant, Quadrant?.some(.importantNotUrgent), "实例象限 = 重要不紧急")
    T.expect(t.isHabitInstance, Bool?.some(true), "实例带习惯标记")
    T.expect(t.isDone, false, "实例未完成")
    T.expect(db.projects[0].habitGeneratedThrough, Date?.some(wed), "游标记到当天")

    // 幂等：同一天（含不同时刻）调多次只有一条
    for _ in 0..<9 { generateHabitInstances(in: &db, now: wed, calendar: cal) }
    let wedNoon = cal.date(byAdding: .hour, value: 12, to: wed)!
    T.expect(generateHabitInstances(in: &db, now: wedNoon, calendar: cal), 0, "同一天再跑：生成 0 条")
    T.expect(db.tasks.count, 1, "同一天调十一次，任务仍只有 1 条（幂等）")

    // 第二天：再生成一条，昨天那条（未打勾）原样留着
    let thu = d("2026-08-27")
    T.expect(generateHabitInstances(in: &db, now: thu, calendar: cal), 1, "第二天生成新的一条")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(wed), Date?.some(thu)], "逾期那条留着，新增当天一条")
    T.expect(idsUnique(db), true, "daily 两天：id 唯一")

    // 三天没运行：游标在三天前 → 补三条
    db = Database(projects: [habit(.daily, through: d("2026-08-23"))])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 3, "三天没运行：补 3 条")
    T.expect(db.tasks.map(\.plannedDate),
             [Date?.some(d("2026-08-24")), Date?.some(d("2026-08-25")), Date?.some(d("2026-08-26"))],
             "补出的三条 plannedDate 分别是 24/25/26 号")
    T.expect(Set(db.tasks.map(\.id)).count, 3, "三条 id 互不相同")
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "补完再跑：0 条")
    T.expect(db.tasks.count, 3, "补完再跑：仍是 3 条")

    // 删掉一条实例后再跑，不会复活
    let victim = db.tasks[1].id
    db.tasks.removeAll { $0.id == victim }
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "删掉一条后再跑：不重新生成")
    T.expect(db.tasks.count, 2, "删掉的实例没有复活")
    // 删掉当天那条也一样
    db.tasks.removeAll { $0.plannedDate == wed }
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(d("2026-08-24"))], "删掉当天实例后同一天再跑：不复活")

    // weekly：只在每周一个周期生成一条，plannedDate = 周一
    db = Database(projects: [habit(.weekly)])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 1, "weekly 周三首次生成 1 条")
    T.expect(db.tasks[0].plannedDate, Date?.some(d("2026-08-24")), "weekly plannedDate = 本周一")
    generateHabitInstances(in: &db, now: d("2026-08-28"), calendar: cal)
    generateHabitInstances(in: &db, now: d("2026-08-30"), calendar: cal)   // 周日，仍是同一周
    T.expect(db.tasks.count, 1, "weekly 同一周内（周三/周五/周日）只有 1 条")
    T.expect(generateHabitInstances(in: &db, now: d("2026-08-31"), calendar: cal), 1, "下周一生成新的一条")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(d("2026-08-24")), Date?.some(d("2026-08-31"))],
             "weekly 两周：周一、下周一")
    // weekly 三周没运行 → 补三条
    db = Database(projects: [habit(.weekly, through: d("2026-08-03"))])    // 8/3 是周一
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 3, "weekly 缺三周（8/10 8/17 8/24）补 3 条")
    T.expect(db.tasks.map(\.plannedDate),
             [Date?.some(d("2026-08-10")), Date?.some(d("2026-08-17")), Date?.some(d("2026-08-24"))],
             "weekly 补账 plannedDate 都是周一")

    // 起点：不追溯到 createdAt 之前
    db = Database(projects: [habit(.daily, created: d("2026-08-25"), through: d("2026-08-20"))])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 2, "游标早于 createdAt：只从 createdAt 起补（25、26）")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(d("2026-08-25")), Date?.some(d("2026-08-26"))],
             "不生成 createdAt 之前的日子")
    db = Database(projects: [habit(.daily, created: d("2026-08-24"))])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 3, "只有 createdAt：从 createdAt 所在日补到今天")
    T.expect(db.tasks.first?.plannedDate, Date?.some(d("2026-08-24")), "createdAt 当天那条是第一条")
    db = Database(projects: [habit(.daily)])   // 旧项目刚被改成习惯型：既无游标也无 createdAt
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 1, "无游标无 createdAt：只生成当期")
    // weekly + createdAt 在周三：从该周周一起（所在周期）
    db = Database(projects: [habit(.weekly, created: wed)])
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(d("2026-08-24"))], "weekly createdAt 所在周期的周一")

    // 数量制达标后不再生成
    db = Database(projects: [habit(.daily, through: d("2026-08-24"), target: 48, done: 48)])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "doneCount >= targetCount 后不生成")
    T.expect(db.tasks.count, 0, "达标：没有任务")
    db = Database(projects: [habit(.daily, through: d("2026-08-24"), target: 48, done: 47)])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 1, "未达标（47/48）还差一次 → 只生成一条，不按缺的天数生成")
    // 达标暂停期间不算欠账：调高目标后不补暂停期间的周期
    db = Database(projects: [habit(.daily, through: d("2026-08-16"), target: 48, done: 48)])
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    db.projects[0].targetCount = 96
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(wed)], "调高目标后只生成当期，不补暂停期间")

    // 归档不生成；取消归档不补暂停期间
    db = Database(projects: [habit(.daily, through: d("2026-08-16"), active: false)])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "归档不生成")
    T.expect(db.tasks.count, 0, "归档：没有任务")
    let pidA = db.projects[0].id
    T.expect(setProjectArchived(false, projectID: pidA, now: wed, calendar: cal, in: &db), true, "取消归档返回 true")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(wed)], "取消归档：只生成当期，不补归档期间")
    T.expect(setProjectArchived(false, projectID: pidA, now: wed, calendar: cal, in: &db), false, "重复取消归档：无变化")
    T.expect(setProjectArchived(true, projectID: pidA, now: wed, calendar: cal, in: &db), true, "归档返回 true")
    T.expect(db.projects[0].isActive, false, "归档后 isActive=false")
    T.expect(db.tasks.count, 0, "归档清掉未完成的习惯实例（详见下面「归档的语义」一节）")

    // irregular（含旧数据 nil 节奏）不生成
    db = Database(projects: [habit(.irregular, through: d("2026-08-20")),
                             Project(title: "旧项目")])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "irregular / 无节奏不生成")
    T.expect(db.tasks.count, 0, "irregular：没有任务")

    // 多个项目互不干扰，现有任务原样保留且顺序在前
    let existing = TaskItem(title: "已有任务", plannedDate: wed)
    db = Database(tasks: [existing],
                  projects: [habit(.daily), Project(title: "喝水", cadence: .daily), habit(.irregular)])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 2, "两个 daily 项目各生成 1 条")
    T.expect(db.tasks.count, 3, "总数 = 已有 1 + 生成 2")
    T.expect(db.tasks[0], existing, "已有任务原样在前")
    T.expect(db.tasks.map(\.title), ["已有任务", "学音标", "喝水"], "生成的追加在末尾，按项目顺序")
    T.expect(idsUnique(db), true, "多项目生成：id 唯一")

    // 打勾习惯实例：计数 +1、上次推进刷新；生成不会因打勾而重复
    db = Database(projects: [Project(title: "学音标", cadence: .daily, targetCount: 48, doneCount: 0)])
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    toggleTaskCompletion(db.tasks[0].id, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, 1, "打勾习惯实例 doneCount +1")
    T.expect(db.projects[0].lastProgressedAt, Date?.some(wed), "打勾习惯实例刷新上次推进")
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    T.expect(db.tasks.count, 1, "打勾后同一天再跑：不重复生成")
}

// —— 5. 建项目 / 转项目 / 设置函数 ——
do {
    // irregular 无第一步被拒绝，库不变
    var db = Database(tasks: [TaskItem(title: "已有")])
    let db0 = db
    for bad: String? in [nil, "", "   \n"] {
        let r = createProject(title: "读完 12 本书", cadence: .irregular, firstStep: bad,
                              now: wed, calendar: cal, in: &db)
        T.expect(r, Result<UUID, ProjectCreationError>.failure(.firstStepRequired),
                 "irregular 第一步 \(String(describing: bad)) 被拒绝")
        T.expect(db, db0, "被拒绝后库不变")
    }
    T.expect(createProject(title: "  ", cadence: .daily, now: wed, calendar: cal, in: &db),
             Result<UUID, ProjectCreationError>.failure(.emptyTitle), "空标题被拒绝")
    T.expect(createProject(title: "x", cadence: .daily, targetCount: 0, now: wed, calendar: cal, in: &db),
             Result<UUID, ProjectCreationError>.failure(.invalidCount), "targetCount 0 被拒绝")
    T.expect(createProject(title: "x", cadence: .daily, targetCount: 5, stepSize: -1, now: wed, calendar: cal, in: &db),
             Result<UUID, ProjectCreationError>.failure(.invalidCount), "stepSize 负数被拒绝")
    T.expect(db, db0, "所有拒绝之后库不变")

    // irregular 有第一步：项目 + 一条今天的关联任务
    if case .success(let id) = createProject(title: " 读完 12 本书 ", cadence: .irregular,
                                             targetCount: 12, firstStep: " 选第一本 ",
                                             now: wed, calendar: cal, in: &db) {
        T.expect(db.projects.count, 1, "irregular 建成：1 个项目")
        T.expect(db.tasks.count, 2, "irregular 建成：多 1 条第一步任务")
        let p = db.projects[0]
        T.expect(p.id, id, "返回的 id 即新项目 id")
        T.expect(p.title, "读完 12 本书", "项目标题去首尾空白")
        T.expect(p.effectiveCadence, .irregular, "节奏 irregular")
        T.expect(p.targetCount, Int?.some(12), "targetCount 保存")
        T.expect(p.doneCount, Int?.some(0), "数量制 doneCount 从 0 起")
        T.expect(p.createdAt, Date?.some(wed), "createdAt = now")
        let step = db.tasks[1]
        T.expect(step.title, "选第一本", "第一步标题")
        T.expect(step.projectID, UUID?.some(id), "第一步关联项目")
        T.expect(step.plannedDate, Date?.some(wed), "第一步计划在今天")
        T.expect(step.isHabitInstance, Bool?.none, "第一步不是习惯实例")
        T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "irregular 项目后续不自动生成")
        // 手动加的步骤打勾也 +1
        toggleTaskCompletion(step.id, in: &db, at: wed, calendar: cal)
        T.expect(db.projects[0].doneCount, 1, "irregular 数量制：手动步骤打勾 +1")
    } else { T.expect(false, true, "irregular 带第一步应建成功") }
    T.expect(idsUnique(db), true, "irregular 建项目后 id 唯一")

    // daily 建完立刻有当天实例，不需要第一步
    db = Database(tasks: [TaskItem(title: "已有")])
    if case .success(let id) = createProject(title: "学音标", cadence: .daily, targetCount: 48,
                                             stepSize: 3, now: wed, calendar: cal, in: &db) {
        T.expect(db.tasks.count, 2, "daily 建完：已有 1 + 当天实例 1")
        T.expect(db.tasks[1].title, "学音标", "当天实例标题 = 项目名")
        T.expect(db.tasks[1].plannedDate, Date?.some(wed), "当天实例 plannedDate = 今天")
        T.expect(db.tasks[1].projectID, UUID?.some(id), "当天实例关联项目")
        T.expect(db.tasks[1].isHabitInstance, Bool?.some(true), "当天实例带标记")
        T.expect(db.projects[0].stepSize, Int?.some(3), "stepSize 保存")
        T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "建完同一天再跑：不重复")
        T.expect(db.tasks.count, 2, "建完同一天再跑：总数不变")
    } else { T.expect(false, true, "daily 无第一步应建成功") }
    T.expect(idsUnique(db), true, "daily 建项目后 id 唯一")

    // weekly 建完：当期（本周一）实例
    db = Database()
    _ = createProject(title: "周报", cadence: .weekly, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(d("2026-08-24"))], "weekly 建完：本周一那条")
    // 无数量制：stepSize 被忽略，doneCount 为 nil
    db = Database()
    _ = createProject(title: "跑步", cadence: .daily, stepSize: 4, now: wed, calendar: cal, in: &db)
    T.expect(db.projects[0].stepSize, Int?.none, "非数量制：stepSize 不保存")
    T.expect(db.projects[0].doneCount, Int?.none, "非数量制：doneCount 为 nil")

    // 转项目：原任务消失，项目沿用标题
    let orig = TaskItem(title: "学音标", quadrant: .neither, plannedDate: wed)
    let keep = TaskItem(title: "别的任务")
    db = Database(tasks: [keep, orig])
    if case .success(let id) = convertTaskToProject(taskID: orig.id, cadence: .daily, targetCount: 48,
                                                    now: wed, calendar: cal, in: &db) {
        T.expect(db.tasks.contains(where: { $0.id == orig.id }), false, "转项目后原任务消失")
        T.expect(db.tasks.first, keep, "其它任务原样保留")
        T.expect(db.projects[0].title, "学音标", "项目沿用原任务标题")
        T.expect(db.projects[0].id, id, "返回 id")
        T.expect(db.tasks.count, 2, "转项目 daily：移除 1 + 生成 1 = 总数不变（2）")
        T.expect(db.tasks[1].isHabitInstance, Bool?.some(true), "转项目后生成了当期实例")
        T.expect(db.tasks[1].id != orig.id, true, "实例是新任务，不是原任务")
    } else { T.expect(false, true, "转 daily 项目应成功") }
    T.expect(idsUnique(db), true, "转项目后 id 唯一")

    // 转 irregular：缺第一步被拒绝，原任务保留；给了第一步 → 原任务换成第一步
    db = Database(tasks: [keep, orig])
    let db1 = db
    T.expect(convertTaskToProject(taskID: orig.id, cadence: .irregular, now: wed, calendar: cal, in: &db),
             Result<UUID, ProjectCreationError>.failure(.firstStepRequired), "转 irregular 缺第一步被拒绝")
    T.expect(db, db1, "被拒绝：原任务仍在，库不变")
    T.expect(convertTaskToProject(taskID: UUID(), cadence: .daily, now: wed, calendar: cal, in: &db),
             Result<UUID, ProjectCreationError>.failure(.taskNotFound), "转不存在的任务被拒绝")
    T.expect(db, db1, "找不到任务：库不变")
    if case .success(let id) = convertTaskToProject(taskID: orig.id, cadence: .irregular,
                                                    firstStep: "列大纲", now: wed, calendar: cal, in: &db) {
        T.expect(db.tasks.map(\.title), ["别的任务", "列大纲"], "转 irregular：原任务消失，第一步在末尾")
        T.expect(db.tasks[1].projectID, UUID?.some(id), "第一步关联新项目")
        T.expect(db.tasks.count, 2, "转 irregular：移除 1 + 第一步 1 = 总数不变")
    } else { T.expect(false, true, "转 irregular 带第一步应成功") }
    T.expect(idsUnique(db), true, "转 irregular 后 id 唯一")

    // 设置函数
    let sp = Project(title: "P", progress: 10, targetCount: 10, doneCount: 3)
    db = Database(tasks: [TaskItem(title: "t")], projects: [sp])
    T.expect(setProjectDoneCount(7, projectID: sp.id, now: wed, calendar: cal, in: &db), true, "设数量")
    T.expect(db.projects[0].doneCount, Int?.some(7), "doneCount = 7")
    setProjectDoneCount(99, projectID: sp.id, now: wed, calendar: cal, in: &db)
    T.expect(db.projects[0].doneCount, Int?.some(10), "设数量封顶 target")
    setProjectDoneCount(-5, projectID: sp.id, now: wed, calendar: cal, in: &db)
    T.expect(db.projects[0].doneCount, Int?.some(0), "设数量不低于 0")
    T.expect(setProjectDoneCount(0, projectID: sp.id, now: wed, calendar: cal, in: &db), false, "数量没变返回 false")
    T.expect(setProjectDoneCount(1, projectID: UUID(), now: wed, calendar: cal, in: &db), false, "找不到项目返回 false")
    let nq = Project(title: "无数量", progress: 10)
    db.projects.append(nq)
    T.expect(setProjectDoneCount(3, projectID: nq.id, now: wed, calendar: cal, in: &db), false, "非数量制项目设数量被忽略")
    T.expect(setProjectProgress(65, projectID: nq.id, in: &db), true, "设百分比")
    T.expect(db.projects[1].progress, 65, "progress = 65")
    setProjectProgress(250, projectID: nq.id, in: &db)
    T.expect(db.projects[1].progress, 100, "百分比封顶 100")
    setProjectProgress(-3, projectID: nq.id, in: &db)
    T.expect(db.projects[1].progress, 0, "百分比不低于 0")
    T.expect(db.tasks.count, 1, "设置函数不改任务总数")

    // 改节奏
    db = Database(projects: [Project(title: "学音标", progress: 0)])    // 旧数据：irregular
    let cid = db.projects[0].id
    T.expect(setProjectCadence(.daily, projectID: cid, now: wed, calendar: cal, in: &db), true, "irregular → daily")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(wed)], "改成 daily：立刻生成当期，不追溯")
    T.expect(setProjectCadence(.daily, projectID: cid, now: wed, calendar: cal, in: &db), false, "节奏没变返回 false")
    T.expect(setProjectCadence(.weekly, projectID: cid, now: wed, calendar: cal, in: &db), true, "daily → weekly")
    T.expect(db.tasks.count, 1, "daily 当天改 weekly：本周视为已覆盖，不多出一条")
    generateHabitInstances(in: &db, now: d("2026-08-28"), calendar: cal)
    T.expect(db.tasks.count, 1, "改 weekly 后同周再跑：不生成")
    T.expect(setProjectCadence(.irregular, projectID: cid, now: wed, calendar: cal, in: &db), true, "→ irregular")
    generateHabitInstances(in: &db, now: d("2026-09-10"), calendar: cal)
    T.expect(db.tasks.count, 1, "改成 irregular 后不再生成，已有实例留着")
    // irregular 停摆很久后又改回 daily：不补停摆期间
    T.expect(setProjectCadence(.daily, projectID: cid, now: d("2026-09-10"), calendar: cal, in: &db), true, "irregular → daily（停摆很久后）")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(wed), Date?.some(d("2026-09-10"))], "改回 daily：只补当期，不补停摆期间")
    T.expect(idsUnique(db), true, "改节奏后 id 唯一")
}

// —— 5. 习惯实例是否欠账（按周期判断，不按 plannedDate < 今天）——
do {
    let mon = d("2026-08-24"), lastMon = d("2026-08-17"), tue = d("2026-08-25")
    let thu = d("2026-08-27")
    func over(_ p: Date, _ c: Cadence, _ now: Date) -> Bool {
        isHabitInstanceOverdue(plannedDate: p, cadence: c, now: now, calendar: cal)
    }
    T.expect(over(mon, .weekly, wed), false, "weekly：周三看本周一的实例 → 不欠（它属于本周）")
    T.expect(over(mon, .weekly, mon), false, "weekly：周一当天看本周一的实例 → 不欠")
    T.expect(over(lastMon, .weekly, wed), true, "weekly：看上周一的实例 → 欠")
    T.expect(over(lastMon, .weekly, d("2026-08-30")), true, "weekly：周日看上周一的实例 → 欠")
    T.expect(over(mon, .weekly, d("2026-08-31")), true, "weekly：下周一看本周一的实例 → 欠")
    T.expect(over(tue, .daily, wed), true, "daily：昨天 → 欠")
    T.expect(over(wed, .daily, wed), false, "daily：今天 → 不欠")
    T.expect(over(wed, .daily, cal.date(byAdding: .hour, value: 23, to: wed)!), false, "daily：今天 23 点看今天的 → 不欠")
    T.expect(over(thu, .daily, wed), false, "daily：未来的 → 不欠")

    // 副行文案
    let pd = Project(title: "学音标", cadence: .daily, targetCount: 48, doneCount: 12)
    let pw = Project(title: "复盘", cadence: .weekly)
    func inst(_ p: Project, _ planned: Date, done: Bool = false) -> TaskItem {
        TaskItem(title: p.title, quadrant: .importantNotUrgent, plannedDate: planned,
                 projectID: p.id, completedAt: done ? wed : nil, isHabitInstance: true)
    }
    let a = habitInstanceLabel(task: inst(pd, wed), project: pd, now: wed, calendar: cal)
    T.expect(a, HabitInstanceLabel(text: "每天 · 12/48", isOverdue: false), "当期 daily 数量制：每天 · 12/48")
    let b = habitInstanceLabel(task: inst(pw, mon), project: pw, now: wed, calendar: cal)
    T.expect(b, HabitInstanceLabel(text: "每周", isOverdue: false), "周三看本周的 weekly 实例：每周，不是「欠」")
    let c = habitInstanceLabel(task: inst(pd, d("2026-08-23")), project: pd, now: wed, calendar: cal)
    T.expect(c, HabitInstanceLabel(text: "欠 · 8月23日 周日", isOverdue: true), "欠账 daily：带日期和星期")
    let e = habitInstanceLabel(task: inst(pw, lastMon), project: pw, now: wed, calendar: cal)
    T.expect(e, HabitInstanceLabel(text: "欠 · 8月17日 周一那周", isOverdue: true), "欠账 weekly：周一那周")
    let f = habitInstanceLabel(task: inst(pd, d("2026-08-23"), done: true), project: pd, now: wed, calendar: cal)
    T.expect(f, HabitInstanceLabel(text: "8月23日 周日", isOverdue: false), "往期已完成：只写日期，不带「欠」")
    let g = habitInstanceLabel(task: inst(pw, wed), project: Project(title: "x"), now: wed, calendar: cal)
    T.expect(g.text, String?.none, "节奏被改成 irregular 的当期实例：交给通用副行")

    // 展示辅助
    T.expect(pd.countLabel, String?.some("12 / 48"), "数量制显示 12 / 48")
    T.expect(Project(title: "p", progress: 40).countLabel, String?.none, "百分比制没有数量标签")
    T.expect(pd.progressFraction, 0.25, "数量制进度 = 12/48")
    T.expect(Project(title: "p", progress: 40).progressFraction, 0.4, "百分比制进度 = 40%")
    T.expect(Project(title: "p", targetCount: 10, doneCount: 15).progressFraction, 1.0, "超量封顶 1")
}

// —— 6. 新建 / 转项目表单 ——
do {
    var db = Database()
    func submit(_ i: ProjectFormInput, _ conv: UUID? = nil) -> Result<UUID, ProjectFormError> {
        submitProjectForm(i, convertingTaskID: conv, now: wed, calendar: cal, in: &db)
    }
    func fails(_ i: ProjectFormInput, _ e: ProjectFormError, _ what: String, conv: UUID? = nil) {
        let before = db
        T.expect(submit(i, conv), Result<UUID, ProjectFormError>.failure(e), what)
        T.expect(db, before, "\(what)：库不变")
    }
    fails(ProjectFormInput(title: "  "), .emptyTitle, "空名称")
    fails(ProjectFormInput(title: "学", cadence: .irregular), .firstStepRequired, "不定节奏缺第一步")
    fails(ProjectFormInput(title: "学", cadence: .irregular, firstStep: "  "), .firstStepRequired, "不定节奏第一步纯空白")
    fails(ProjectFormInput(title: "学", targetText: "abc"), .invalidTarget, "总数不是数字")
    fails(ProjectFormInput(title: "学", targetText: "0"), .invalidTarget, "总数 0")
    fails(ProjectFormInput(title: "学", targetText: "48", stepText: "-1"), .invalidStep, "每次 -1")
    fails(ProjectFormInput(title: "学", targetText: "48", doneText: "x"), .invalidDone, "已完成不是数字")
    fails(ProjectFormInput(title: "学", stepText: "2"), .stepNeedsTarget, "有每次却没总数")
    fails(ProjectFormInput(title: "学", doneText: "2"), .doneNeedsTarget, "有已完成却没总数")
    fails(ProjectFormInput(title: "学", targetText: "48", doneText: "48"), .doneReachesTarget, "已完成 = 总数")
    fails(ProjectFormInput(title: "学", targetText: "48", doneText: "60"), .doneReachesTarget, "已完成 > 总数")
    fails(ProjectFormInput(title: "学"), .taskNotFound, "转不存在的任务", conv: UUID())
    T.expect(ProjectFormError.firstStepRequired.message.isEmpty, false, "错误有中文提示")

    // 成功：daily 数量制 + 已完成起始值 + 当期实例立刻出现在重要不紧急
    if case .success(let id) = submit(ProjectFormInput(title: " 学音标 ", cadence: .daily,
                                                       targetText: "48", stepText: "2", doneText: "12")) {
        let p = db.projects.first { $0.id == id }!
        T.expect(p.title, "学音标", "名称裁剪空白")
        T.expect(p.targetCount, Int?.some(48), "总数 48")
        T.expect(p.stepSize, Int?.some(2), "每次 +2")
        T.expect(p.effectiveDoneCount, 12, "起始已完成 12")
        T.expect(db.tasks.count, 1, "daily：当期实例立刻生成 1 条")
        T.expect(db.tasks[0].quadrant, Quadrant?.some(.importantNotUrgent), "实例在重要不紧急")
        T.expect(db.tasks[0].isHabitInstance, Bool?.some(true), "实例带标记")
        T.expect(db.tasks[0].plannedDate, Date?.some(wed), "实例计划日 = 今天")
    } else { T.expect(false, true, "daily 数量制应成功") }

    // 成功：irregular 带第一步；百分比制
    if case .success(let id) = submit(ProjectFormInput(title: "整理笔记", cadence: .irregular, firstStep: "列大纲")) {
        let p = db.projects.first { $0.id == id }!
        T.expect(p.targetCount, Int?.none, "不填总数 = 百分比制")
        T.expect(db.tasks.last?.title, String?.some("列大纲"), "第一步任务已加")
        T.expect(db.tasks.last?.projectID, UUID?.some(id), "第一步关联项目")
    } else { T.expect(false, true, "irregular 带第一步应成功") }

    // 转项目：可改名；失败时原任务（含原标题）原样保留
    let orig = TaskItem(title: "背单词", quadrant: .neither)
    db = Database(tasks: [orig])
    fails(ProjectFormInput(title: "背单词（改）", cadence: .irregular), .firstStepRequired,
          "转项目缺第一步", conv: orig.id)
    T.expect(db.tasks[0].title, "背单词", "转项目失败：原任务标题没被改")
    if case .success = submit(ProjectFormInput(title: "背单词 3000", cadence: .weekly), orig.id) {
        T.expect(db.projects.map(\.title), ["背单词 3000"], "转项目：用表单里的名称")
        T.expect(db.tasks.contains { $0.id == orig.id }, false, "原任务被移除")
        T.expect(db.tasks.count, 1, "weekly：只剩当期实例")
    } else { T.expect(false, true, "转 weekly 应成功") }
}


// =====================================================================
// 计数漂移（countedDelta）/ 暂停保护 / 游标单调 / 夏令时 / 周边界 / 补账上限
// =====================================================================

// —— 6. 计数不漂移：取消只减当初实际加的量 ——
do {
    let pid = UUID()
    // 场景：target 10, step 5。勾 2 条达标，再勾 4 条遗留实例（封顶，每条 +0）
    let tasks = (0..<6).map { TaskItem(title: "t\($0)", projectID: pid) }
    var db = Database(tasks: tasks,
                      projects: [Project(id: pid, title: "P", targetCount: 10, doneCount: 0, stepSize: 5)])
    for t in tasks { toggleTaskCompletion(t.id, in: &db, at: wed, calendar: cal) }
    T.expect(db.projects[0].doneCount, Int?.some(10), "漂移场景：勾 6 条后 10/10")
    T.expect(db.tasks.map(\.countedDelta), [5, 5, 0, 0, 0, 0].map { Int?.some($0) }, "countedDelta 记下实际加的量（封顶后为 0）")
    // 误取消封顶后勾的 4 条：计数不动、仍然达标
    for t in tasks[2...5] { toggleTaskCompletion(t.id, in: &db, at: wed, calendar: cal) }
    T.expect(db.projects[0].doneCount, Int?.some(10), "取消 4 条封顶后勾的：仍是 10/10（旧实现掉到 0）")
    T.expect(db.projects[0].isTargetReached, true, "仍然达标，不会重新开始生成")
    T.expect(db.tasks[2].countedDelta, Int?.none, "取消后 countedDelta 清回 nil")
    toggleTaskCompletion(tasks[0].id, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, Int?.some(5), "取消真正加过 5 的那条：10 → 5")
    T.expect(db.projects[0].isTargetReached, false, "此时才退回未达标")
    // 再勾回来：重新记录
    toggleTaskCompletion(tasks[0].id, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, Int?.some(10), "重新勾回：10/10")
    T.expect(db.tasks[0].countedDelta, Int?.some(5), "重新记录 countedDelta = 5")

    // 部分截断：target 10, step 4 → 4, 4, 2；取消第三条只减 2
    let t3 = (0..<3).map { TaskItem(title: "u\($0)", projectID: pid) }
    db = Database(tasks: t3, projects: [Project(id: pid, title: "P", targetCount: 10, doneCount: 0, stepSize: 4)])
    for t in t3 { toggleTaskCompletion(t.id, in: &db, at: wed, calendar: cal) }
    T.expect(db.tasks.map(\.countedDelta), [4, 4, 2].map { Int?.some($0) }, "部分截断：4, 4, 2")
    toggleTaskCompletion(t3[2].id, in: &db, at: wed, calendar: cal)
    T.expect(db.projects[0].doneCount, Int?.some(8), "取消被截断的那条只减 2：10 → 8")

    // 旧数据：已完成但 countedDelta 为 nil → 取消时不减（宁可少减）
    let legacy = TaskItem(title: "旧", projectID: pid, completedAt: wed)
    db = Database(tasks: [legacy], projects: [Project(id: pid, title: "P", targetCount: 10, doneCount: 6, stepSize: 2)])
    toggleTaskCompletion(legacy.id, in: &db, at: wed, calendar: cal)
    T.expect(db.tasks[0].isDone, false, "旧数据任务可以取消打勾")
    T.expect(db.projects[0].doneCount, Int?.some(6), "旧数据（countedDelta nil）取消不减计数")

    // 手动改过计数之后取消：只减当初加的量，最低 0
    let m = TaskItem(title: "m", projectID: pid)
    db = Database(tasks: [m], projects: [Project(id: pid, title: "P", targetCount: 10, doneCount: 0, stepSize: 3)])
    toggleTaskCompletion(m.id, in: &db, at: wed, calendar: cal)          // 3
    setProjectDoneCount(1, projectID: pid, now: wed, calendar: cal, in: &db)  // 手动改成 1
    toggleTaskCompletion(m.id, in: &db, at: wed, calendar: cal)          // −3 → 夹到 0
    T.expect(db.projects[0].doneCount, Int?.some(0), "手动改小后取消：不低于 0")

    // 无 targetCount 的项目：不记 countedDelta
    let n = TaskItem(title: "n", projectID: pid)
    db = Database(tasks: [n], projects: [Project(id: pid, title: "P", stepSize: 3)])
    toggleTaskCompletion(n.id, in: &db, at: wed, calendar: cal)
    T.expect(db.tasks[0].countedDelta, Int?.none, "无 targetCount：不记 countedDelta")

    // 随机：计数 == 已勾任务 countedDelta 之和 == min(target, 理论值)，且永不超过 target
    var seed: UInt64 = 0x9E3779B97F4A7C15
    func rnd(_ n: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 33) % UInt64(n))
    }
    var mismatches = 0, overTarget = 0, ops = 0
    for _ in 0..<200 {
        let target = 5 + rnd(30), step = 1 + rnd(7)
        let ts = (0..<(3 + rnd(10))).map { TaskItem(title: "r\($0)", projectID: pid) }
        var g = Database(tasks: ts, projects: [Project(id: pid, title: "P", targetCount: target,
                                                      doneCount: 0, stepSize: step)])
        for _ in 0..<300 {
            toggleTaskCompletion(ts[rnd(ts.count)].id, in: &g, at: wed, calendar: cal)
            ops += 1
            let sum = g.tasks.filter(\.isDone).reduce(0) { $0 + ($1.countedDelta ?? 0) }
            let c = g.projects[0].effectiveDoneCount
            if c != min(target, sum) { mismatches += 1 }
            if c > target || c < 0 { overTarget += 1 }
        }
    }
    T.expect(ops, 60000, "随机：共 6 万次勾/取消")
    T.expect(mismatches, 0, "随机勾/取消：计数恒等于 min(target, 已勾 countedDelta 之和)")
    T.expect(overTarget, 0, "随机勾/取消：计数始终在 0...target")
}

// countedDelta 存取往返；旧数据无此键
do {
    let t = TaskItem(title: "x", completedAt: wed, countedDelta: 3)
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("quadrant-delta-\(UUID().uuidString).json")
    let s1 = Store(fileURL: url); s1.db = Database(tasks: [t]); try s1.save()
    let s2 = Store(fileURL: url); try s2.load()
    T.expect(s2.db.tasks[0].countedDelta, Int?.some(3), "countedDelta 存取往返")
    try? FileManager.default.removeItem(at: url)
    let raw = #"{"projects":[],"tasks":[{"id":"55555555-5555-5555-5555-555555555555","title":"旧","completedAt":"2026-08-25T08:30:00Z"}]}"#
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    let old = try dec.decode(Database.self, from: Data(raw.utf8))
    T.expect(old.tasks[0].countedDelta, Int?.none, "旧格式任务：countedDelta 为 nil，解码成功")
}

// —— 7. 暂停保护：在每个"恢复生成"的入口之前先推游标，不依赖生成器跑过 ——
do {
    func reached(through: Date?) -> Database {
        // 4/4 已达标，游标停在 10-02，之后生成器一次都没跑
        Database(projects: [Project(title: "学音标", cadence: .daily, targetCount: 4, doneCount: 4,
                                    createdAt: d("2026-09-01"), habitGeneratedThrough: through)])
    }
    let t0 = d("2026-10-02"), t1 = d("2026-10-09")

    // 调高目标
    var db = reached(through: t0)
    let pid = db.projects[0].id
    T.expect(setProjectTargetCount(10, projectID: pid, now: t1, calendar: cal, in: &db), true, "调高目标")
    generateHabitInstances(in: &db, now: t1, calendar: cal)
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(t1)], "达标后一次没跑生成器就调高目标：只生成当期（不是 7 条）")
    generateHabitInstances(in: &db, now: t1, calendar: cal)
    T.expect(db.tasks.count, 1, "再跑仍 1 条")

    // 调低计数
    db = reached(through: t0)
    T.expect(setProjectDoneCount(0, projectID: db.projects[0].id,
                                 now: t1, calendar: cal, in: &db), true, "调低计数")
    generateHabitInstances(in: &db, now: t1, calendar: cal)
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(t1)], "一次没跑生成器就把计数调回 0：只生成当期（不是 8 条）")

    // 取消打勾退回未达标
    let done = TaskItem(title: "学音标", completedAt: t0, countedDelta: 1)
    db = reached(through: t0)
    db.tasks = [done]; db.tasks[0].projectID = db.projects[0].id
    toggleTaskCompletion(done.id, in: &db, at: t1, calendar: cal)
    T.expect(db.projects[0].doneCount, Int?.some(3), "取消打勾：4 → 3，退回未达标")
    generateHabitInstances(in: &db, now: t1, calendar: cal)
    T.expect(db.tasks.filter { $0.isHabitInstance == true }.map(\.plannedDate), [Date?.some(t1)],
             "取消打勾退回未达标：只生成当期（不是 7 条）")

    // 取消数量制：同样先推游标
    db = reached(through: t0)
    T.expect(setProjectTargetCount(nil, projectID: db.projects[0].id, now: t1, calendar: cal, in: &db), true, "取消数量制")
    T.expect(db.projects[0].targetCount, Int?.none, "targetCount = nil")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(t1)], "取消数量制：只生成当期")

    // 调低到低于已完成数：夹住，仍达标，不生成
    db = Database(projects: [Project(title: "P", cadence: .daily, targetCount: 10, doneCount: 7,
                                     createdAt: d("2026-09-01"), habitGeneratedThrough: t1)])
    setProjectTargetCount(5, projectID: db.projects[0].id, now: t1, calendar: cal, in: &db)
    T.expect(db.projects[0].doneCount, Int?.some(5), "目标调到 5：doneCount 夹到 5")
    T.expect(db.projects[0].isTargetReached, true, "夹住后达标")
    // 非法 / 无变化 / 找不到
    T.expect(setProjectTargetCount(0, projectID: db.projects[0].id, now: t1, calendar: cal, in: &db), false, "目标 0 被拒绝")
    T.expect(setProjectTargetCount(5, projectID: db.projects[0].id, now: t1, calendar: cal, in: &db), false, "目标没变返回 false")
    T.expect(setProjectTargetCount(5, projectID: UUID(), now: t1, calendar: cal, in: &db), false, "找不到项目返回 false")
    // 非习惯型项目改目标：不生成任何东西
    db = Database(projects: [Project(title: "读书", targetCount: 12, doneCount: 12)])
    setProjectTargetCount(20, projectID: db.projects[0].id, now: t1, calendar: cal, in: &db)
    T.expect(db.tasks.count, 0, "irregular 项目改目标：不生成")
    T.expect(db.projects[0].habitGeneratedThrough, Date?.none, "irregular 项目不动游标")
}

// —— 8. 游标单调：同日归档再取消归档，不重复 ——
do {
    var db = Database()
    guard case .success(let id) = createProject(title: "学音标", cadence: .daily, now: wed, calendar: cal, in: &db) else {
        fatalError("建项目失败")
    }
    T.expect(db.tasks.count, 1, "建完有当天实例")
    setProjectArchived(true, projectID: id, now: wed, calendar: cal, in: &db)
    setProjectArchived(false, projectID: id, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.count, 1, "同日归档再取消归档：不重复生成")
    T.expect(db.projects[0].habitGeneratedThrough, Date?.some(wed), "游标没有倒退")
    // 达标期间同一天恢复也一样
    db = Database()
    guard case .success(let id2) = createProject(title: "学音标", cadence: .daily, targetCount: 5,
                                                 now: wed, calendar: cal, in: &db) else { fatalError() }
    setProjectDoneCount(5, projectID: id2, now: wed, calendar: cal, in: &db)
    setProjectDoneCount(2, projectID: id2, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.count, 1, "同日达标后又调回：不重复生成")
}

// —— 9. 夏令时：America/New_York ——
do {
    var ny = Calendar(identifier: .gregorian)
    ny.firstWeekday = 2
    ny.timeZone = TimeZone(identifier: "America/New_York")!
    func dn(_ s: String, _ hour: Int = 0) -> Date {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = ny.timeZone
        return ny.date(byAdding: .hour, value: hour, to: f.date(from: s)!)!
    }
    func check(_ db: Database, _ days: [String], _ what: String) {
        T.expect(db.tasks.map(\.plannedDate), days.map { Date?.some(dn($0)) }, "\(what)：每天恰好一条，plannedDate = 当地 0 点")
        let comps = db.tasks.compactMap(\.plannedDate).map { ny.dateComponents([.hour, .minute, .second], from: $0) }
        T.expect(comps.allSatisfy { $0.hour == 0 && $0.minute == 0 && $0.second == 0 }, true, "\(what)：都是 0:00:00")
        T.expect(Set(db.tasks.compactMap(\.plannedDate).map { ny.startOfDay(for: $0) }).count, days.count, "\(what)：无同日重复")
    }
    // 2026-03-08 春季前移（当天只有 23 小时）
    var db = Database(projects: [Project(title: "P", cadence: .daily, habitGeneratedThrough: dn("2026-03-06"))])
    T.expect(generateHabitInstances(in: &db, now: dn("2026-03-10", 14), calendar: ny), 4, "跨春季 DST：补 4 条")
    check(db, ["2026-03-07", "2026-03-08", "2026-03-09", "2026-03-10"], "春季 DST daily")
    // 2026-11-01 秋季回拨（当天 25 小时）
    db = Database(projects: [Project(title: "P", cadence: .daily, habitGeneratedThrough: dn("2026-10-30"))])
    T.expect(generateHabitInstances(in: &db, now: dn("2026-11-03", 14), calendar: ny), 4, "跨秋季 DST：补 4 条")
    check(db, ["2026-10-31", "2026-11-01", "2026-11-02", "2026-11-03"], "秋季 DST daily")
    // weekly 跨 DST
    db = Database(projects: [Project(title: "P", cadence: .weekly, habitGeneratedThrough: dn("2026-03-02"))])
    T.expect(generateHabitInstances(in: &db, now: dn("2026-03-18", 9), calendar: ny), 2, "weekly 跨 DST：补 2 周")
    check(db, ["2026-03-09", "2026-03-16"], "春季 DST weekly")
    // DST 切换日当天重复跑：幂等
    generateHabitInstances(in: &db, now: dn("2026-03-18", 23), calendar: ny)
    T.expect(db.tasks.count, 2, "DST 后同周再跑：不重复")
}

// —— 10. weekly 周日 23:59 与周一 00:00 边界 ——
do {
    var db = Database(projects: [Project(title: "周报", cadence: .weekly)])
    let sunLate = cal.date(byAdding: .minute, value: 23 * 60 + 59, to: d("2026-08-30"))!   // 周日 23:59
    let monZero = d("2026-08-31")                                                          // 周一 00:00
    T.expect(generateHabitInstances(in: &db, now: sunLate, calendar: cal), 1, "周日 23:59：生成本周一条")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(d("2026-08-24"))], "周日 23:59 仍属周一 8/24 那周")
    T.expect(generateHabitInstances(in: &db, now: sunLate, calendar: cal), 0, "周日 23:59 再跑：0 条")
    T.expect(generateHabitInstances(in: &db, now: monZero, calendar: cal), 1, "周一 00:00：新的一周生成一条")
    T.expect(db.tasks.map(\.plannedDate), [Date?.some(d("2026-08-24")), Date?.some(d("2026-08-31"))], "两周两条")
    T.expect(generateHabitInstances(in: &db, now: monZero, calendar: cal), 0, "周一 00:00 再跑：0 条")
}

// —— 11. 单次补账上限（防系统时钟错乱）——
do {
    T.expect(habitMaxBackfillPeriods, 366, "补账上限 = 366 个周期")
    // 游标在两年多前：只补最近 366 天
    var db = Database(projects: [Project(title: "P", cadence: .daily, habitGeneratedThrough: d("2024-01-01"))])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 366, "积压远超上限：只补 366 条")
    T.expect(db.tasks.first?.plannedDate, Date?.some(cal.date(byAdding: .day, value: -365, to: wed)!), "最早一条 = 今天往前 365 天")
    T.expect(db.tasks.last?.plannedDate, Date?.some(wed), "最后一条 = 今天")
    T.expect(Set(db.tasks.map(\.id)).count, 366, "id 唯一")
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "补完再跑：0 条")
    // 恰好 366 欠 → 不截断；367 欠 → 截断到 366
    db = Database(projects: [Project(title: "P", cadence: .daily,
                                     habitGeneratedThrough: cal.date(byAdding: .day, value: -366, to: wed)!)])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 366, "欠 366 天：全补")
    db = Database(projects: [Project(title: "P", cadence: .daily,
                                     habitGeneratedThrough: cal.date(byAdding: .day, value: -367, to: wed)!)])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 366, "欠 367 天：仍只补 366")
    // 系统时钟被拨到 2030：一次最多 366 条，不是 1247 条
    db = Database(projects: [Project(title: "P", cadence: .daily, createdAt: wed, habitGeneratedThrough: wed)])
    T.expect(generateHabitInstances(in: &db, now: d("2030-01-25"), calendar: cal), 366, "时钟拨到 2030：最多 366 条")
    // weekly 同样按周期数封顶
    db = Database(projects: [Project(title: "P", cadence: .weekly, habitGeneratedThrough: d("2010-01-04"))])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 366, "weekly：最多补 366 周")
    T.expect(db.tasks.last?.plannedDate, Date?.some(d("2026-08-24")), "weekly 最后一条是本周一")
    // 正常的长假（两个月）不受影响
    db = Database(projects: [Project(title: "P", cadence: .daily,
                                     habitGeneratedThrough: cal.date(byAdding: .day, value: -60, to: wed)!)])
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 60, "正常的 60 天断档：全部照补（堆积不受影响）")
}


// —— 12. 跳过习惯实例：移除、不算完成 ——
do {
    let last = d("2026-08-20")
    let p0 = Project(title: "学音标", lastProgressedAt: last, cadence: .daily,
                     targetCount: 48, doneCount: 5, stepSize: 2,
                     createdAt: d("2026-08-20"), habitGeneratedThrough: d("2026-08-23"))
    var db = Database(tasks: [TaskItem(title: "别的任务")], projects: [p0])
    generateHabitInstances(in: &db, now: wed, calendar: cal)      // 补出 24 / 25 / 26 三条
    T.expect(db.tasks.count, 4, "准备：1 条普通 + 3 条实例")
    let before = db
    let overdue = db.tasks[1]                                      // 8/24，欠账

    // 跳过欠账实例
    T.expect(skipHabitInstance(overdue.id, in: &db), true, "跳过欠账实例返回 true")
    T.expect(db.tasks.count, 3, "任务总数 −1")
    T.expect(db.tasks.contains(where: { $0.id == overdue.id }), false, "那条消失了")
    T.expect(db.projects, before.projects, "项目整体不变：计数 / 上次推进 / 游标都不动")
    T.expect(db.projects[0].doneCount, Int?.some(5), "doneCount 不变")
    T.expect(db.projects[0].lastProgressedAt, Date?.some(last), "lastProgressedAt 不变")
    T.expect(db.projects[0].habitGeneratedThrough, Date?.some(wed), "游标不变")
    T.expect(db.tasks.map(\.title), ["别的任务", "学音标", "学音标"], "其余任务原样、顺序不变")
    T.expect(idsUnique(db), true, "id 仍唯一")
    // 跳过的不在已完成区、也不是未完成
    T.expect(db.completedTasks(scope: .thisWeek, now: wed, calendar: cal).contains(where: { $0.id == overdue.id }),
             false, "跳过的那条不出现在已完成区")
    T.expect(db.unfinishedTasks.contains(where: { $0.id == overdue.id }), false, "也不在未完成里")
    // 再跑生成器：不复活
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "跳过欠账后再跑生成器：不复活")
    T.expect(db.tasks.count, 3, "仍是 3 条")

    // 跳过当期实例：同一天跑多少次都不复活；第二天正常生成新的
    let today = db.tasks.last!
    T.expect(today.plannedDate, Date?.some(wed), "准备：最后一条是当期")
    T.expect(skipHabitInstance(today.id, in: &db), true, "跳过当期实例返回 true")
    for _ in 0..<5 { generateHabitInstances(in: &db, now: wed, calendar: cal) }
    let noon = cal.date(byAdding: .hour, value: 12, to: wed)!
    generateHabitInstances(in: &db, now: noon, calendar: cal)
    T.expect(db.tasks.filter { $0.plannedDate == wed }.count, 0, "跳过当期后同一天跑多次：不复活")
    T.expect(db.projects[0].habitGeneratedThrough, Date?.some(wed), "游标仍是当天")
    let thu = d("2026-08-27")
    T.expect(generateHabitInstances(in: &db, now: thu, calendar: cal), 1, "第二天正常生成新的一条")
    T.expect(db.tasks.last?.plannedDate, Date?.some(thu), "新的一条是第二天的")
    T.expect(idsUnique(db), true, "id 仍唯一")

    // 不该生效的情况：全部 false 且 db 不变
    let plain = TaskItem(title: "普通", plannedDate: wed)
    let doneInst = TaskItem(title: "学音标", plannedDate: wed, completedAt: wed, isHabitInstance: true)
    let notInst = TaskItem(title: "有项目的普通步骤", projectID: p0.id)
    var db2 = Database(tasks: [plain, doneInst, notInst], projects: [p0])
    let snapshot = db2
    T.expect(skipHabitInstance(plain.id, in: &db2), false, "普通任务：false")
    T.expect(skipHabitInstance(doneInst.id, in: &db2), false, "已完成的实例：false")
    T.expect(skipHabitInstance(notInst.id, in: &db2), false, "关联项目但非实例：false")
    T.expect(skipHabitInstance(UUID(), in: &db2), false, "不存在的 id：false")
    T.expect(db2, snapshot, "以上情况 db 一个字节都没变")
    // 实例被打勾后不能再跳过；取消打勾回到未完成后又可以
    var db3 = Database(projects: [Project(title: "P", cadence: .daily, targetCount: 10, doneCount: 0)])
    generateHabitInstances(in: &db3, now: wed, calendar: cal)
    let inst = db3.tasks[0]
    toggleTaskCompletion(inst.id, in: &db3, at: wed, calendar: cal)
    T.expect(skipHabitInstance(inst.id, in: &db3), false, "打勾后的实例不能跳过")
    toggleTaskCompletion(inst.id, in: &db3, at: wed, calendar: cal)
    T.expect(skipHabitInstance(inst.id, in: &db3), true, "取消打勾后又是未完成实例，可以跳过")
    T.expect(db3.projects[0].doneCount, Int?.some(0), "跳过不碰计数")
}


// =====================================================================
// 补充：未暂停项目的欠账不能被吞 / 来回改节奏不得重复
// =====================================================================

// —— 13. "欠的都留着"：未暂停的习惯项目，N 天没跑生成器，之后无论做什么操作，欠账都还在 ——
do {
    let N = 10
    let through = cal.date(byAdding: .day, value: -N, to: wed)!            // 8/16，N 天没跑
    let expected = (1...N).map { Date?.some(cal.date(byAdding: .day, value: -(N - $0), to: wed)!) } // 8/17 … 8/26
    func fresh() -> (Database, UUID) {
        let p = Project(title: "学音标", cadence: .daily, targetCount: 48, doneCount: 3,
                        createdAt: d("2026-08-01"), habitGeneratedThrough: through)
        let manual = TaskItem(title: "手动加的步骤", projectID: p.id)
        return (Database(tasks: [manual], projects: [p]), p.id)
    }
    func debts(_ db: Database) -> [Date?] {
        db.tasks.filter { $0.isHabitInstance == true }.map(\.plannedDate)
    }

    // 手动设数量之后再跑生成器：N 条全在
    var (db, pid) = fresh()
    setProjectDoneCount(7, projectID: pid, now: wed, calendar: cal, in: &db)
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    T.expect(debts(db), expected, "未暂停 + \(N) 天没跑 + 手动设数量：\(N) 条欠账全部还在")
    T.expect(db.tasks.count, N + 1, "总数 = 手动 1 + 欠账 N")

    // 改总数（调高）之后：同样
    (db, pid) = fresh()
    setProjectTargetCount(60, projectID: pid, now: wed, calendar: cal, in: &db)
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    T.expect(debts(db), expected, "未暂停 + 手动改总数：欠账全部还在")

    // 对那条手动任务打勾再取消，之后再跑：N 条全在
    (db, pid) = fresh()
    let manualID = db.tasks[0].id
    toggleTaskCompletion(manualID, in: &db, at: wed, calendar: cal)
    toggleTaskCompletion(manualID, in: &db, at: wed, calendar: cal)
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    T.expect(debts(db), expected, "未暂停 + 打勾再取消手动步骤：欠账全部还在")
    T.expect(db.projects[0].doneCount, Int?.some(3), "计数回到原值")

    // 先补出欠账，再对其中一条打勾 / 取消，再隔几天不跑：之前的欠账不丢
    (db, pid) = fresh()
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    let inst = db.tasks.first(where: { $0.isHabitInstance == true })!
    toggleTaskCompletion(inst.id, in: &db, at: wed, calendar: cal)
    toggleTaskCompletion(inst.id, in: &db, at: wed, calendar: cal)
    T.expect(debts(db), expected, "打勾再取消某条实例：欠账全部还在")
    // 又 3 天没跑，其间取消过一次打勾：再跑，3 天欠账也在
    let later = cal.date(byAdding: .day, value: 3, to: wed)!
    toggleTaskCompletion(inst.id, in: &db, at: wed, calendar: cal)
    toggleTaskCompletion(inst.id, in: &db, at: later, calendar: cal)
    generateHabitInstances(in: &db, now: later, calendar: cal)
    T.expect(debts(db).count, N + 3, "再隔 3 天、期间打勾又取消：再补 3 条，共 \(N + 3)")
    T.expect(idsUnique(db), true, "id 仍唯一")

    // 对照：同样的操作，若项目确实处于暂停（已达标），则只生成当期——两种情形必须区分开
    var p2 = Project(title: "学音标", cadence: .daily, targetCount: 5, doneCount: 5,
                     createdAt: d("2026-08-01"), habitGeneratedThrough: through)
    p2.id = UUID()
    var db2 = Database(projects: [p2])
    setProjectDoneCount(2, projectID: p2.id, now: wed, calendar: cal, in: &db2)
    generateHabitInstances(in: &db2, now: wed, calendar: cal)
    T.expect(debts(db2), [Date?.some(wed)], "对照：已达标（暂停）后调回：只生成当期")
}

// —— 14. 来回改节奏：同一周期不得出现两条实例 ——
//
// 根因（67bc322 起就有）：setProjectCadence 里"旧游标 ≥ 新节奏当期起点 → 游标 = 当期起点"
// 会把游标**往回拨**。daily 周三游标 = 周三；改 weekly，当期起点 = 周一，游标被拨回周一；
// 再改回 daily，游标周一 < 周三，判定周三没生成过 → 再生成一条周三。
do {
    func dates(_ db: Database) -> [Date?] { db.tasks.filter { $0.isHabitInstance == true }.map(\.plannedDate) }

    // 最短复现：周三 建 daily → weekly → daily
    var db = Database()
    guard case .success(let id) = createProject(title: "学音标", cadence: .daily, now: wed, calendar: cal, in: &db) else { fatalError() }
    T.expect(dates(db), [Date?.some(wed)], "准备：周三建 daily，有当天一条")
    setProjectCadence(.weekly, projectID: id, now: wed, calendar: cal, in: &db)
    T.expect(db.projects[0].habitGeneratedThrough, Date?.some(wed), "daily 改 weekly：游标不被拨回（仍是周三）")
    setProjectCadence(.daily, projectID: id, now: wed, calendar: cal, in: &db)
    T.expect(dates(db), [Date?.some(wed)], "weekly 改回 daily：周三仍只有一条")
    generateHabitInstances(in: &db, now: wed, calendar: cal)
    T.expect(dates(db), [Date?.some(wed)], "再跑生成器：仍只有一条")

    // 反方向：weekly → daily → weekly
    db = Database()
    guard case .success(let id2) = createProject(title: "周报", cadence: .weekly, now: wed, calendar: cal, in: &db) else { fatalError() }
    setProjectCadence(.daily, projectID: id2, now: wed, calendar: cal, in: &db)
    setProjectCadence(.weekly, projectID: id2, now: wed, calendar: cal, in: &db)
    setProjectCadence(.daily, projectID: id2, now: wed, calendar: cal, in: &db)
    setProjectCadence(.weekly, projectID: id2, now: wed, calendar: cal, in: &db)
    T.expect(Set(dates(db).compactMap { $0 }).count, dates(db).count, "weekly↔daily 反复横跳：无重复计划日期")
    T.expect(dates(db), [Date?.some(d("2026-08-24")), Date?.some(wed)], "weekly 周一那条 + daily 周三那条，各一条")

    // 经过 irregular 中转也不重复
    db = Database()
    guard case .success(let id3) = createProject(title: "x", cadence: .daily, now: wed, calendar: cal, in: &db) else { fatalError() }
    setProjectCadence(.irregular, projectID: id3, now: wed, calendar: cal, in: &db)
    setProjectCadence(.daily, projectID: id3, now: wed, calendar: cal, in: &db)
    setProjectCadence(.weekly, projectID: id3, now: wed, calendar: cal, in: &db)
    setProjectCadence(.daily, projectID: id3, now: wed, calendar: cal, in: &db)
    T.expect(dates(db), [Date?.some(wed)], "daily→irregular→daily→weekly→daily：仍只有周三一条")

    // 随机仿真：时间前进 + 随机操作（含改节奏）。不变量：同项目计划日期不重复；游标只增不减
    var seed: UInt64 = 0xC0FFEE1234567
    func rnd(_ n: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 33) % UInt64(n))
    }
    let cadences: [Cadence] = [.daily, .weekly, .irregular]
    var dupGames = 0, cursorRegress = 0, totalOps = 0
    for _ in 0..<300 {
        var g = Database()
        let startCadence = cadences[rnd(3)]
        let first = startCadence == .irregular ? "第一步" : nil
        guard case .success(let pid) = createProject(title: "P", cadence: startCadence, targetCount: rnd(2) == 0 ? nil : 6 + rnd(10),
                                                     firstStep: first, now: wed, calendar: cal, in: &g) else { continue }
        var now = wed
        var lastCursor = g.projects[0].habitGeneratedThrough
        var dup = false
        for _ in 0..<80 {
            totalOps += 1
            switch rnd(10) {
            case 0, 1, 2: setProjectCadence(cadences[rnd(3)], projectID: pid, now: now, calendar: cal, in: &g)
            case 3: now = cal.date(byAdding: .day, value: rnd(4), to: now)!
            case 4: now = cal.date(byAdding: .day, value: 7 + rnd(10), to: now)!
            case 5: generateHabitInstances(in: &g, now: now, calendar: cal)
            case 6: if !g.tasks.isEmpty { toggleTaskCompletion(g.tasks[rnd(g.tasks.count)].id, in: &g, at: now, calendar: cal) }
            case 7: if !g.tasks.isEmpty { skipHabitInstance(g.tasks[rnd(g.tasks.count)].id, in: &g) }
            case 8: setProjectDoneCount(rnd(12), projectID: pid, now: now, calendar: cal, in: &g)
            default: setProjectArchived(g.projects[0].isActive, projectID: pid, now: now, calendar: cal, in: &g)
            }
            let ds = g.tasks.filter { $0.isHabitInstance == true && $0.projectID == pid }.compactMap(\.plannedDate)
            if Set(ds).count != ds.count { dup = true }
            let cur = g.projects[0].habitGeneratedThrough
            if let l = lastCursor, let c = cur, c < l { cursorRegress += 1 }
            if lastCursor != nil && cur == nil { cursorRegress += 1 }
            lastCursor = cur
            if !idsUnique(g) { dup = true }
        }
        if dup { dupGames += 1 }
    }
    T.expect(totalOps > 20000, true, "随机仿真：操作数足够")
    T.expect(dupGames, 0, "随机仿真（含改节奏 / 归档 / 跳过 / 打勾）：无重复计划日期")
    T.expect(cursorRegress, 0, "随机仿真：游标从不倒退")
}

// =====================================================================
// 归档的语义：清掉未完成的习惯实例、保留已完成的和手写的、可取消归档
// =====================================================================
do {
    let thu = d("2026-08-27")
    // 准备：每天 + 数量制的项目，周三，欠 3 天（周日、周一、周二）+ 当期（周三），
    // 另有 2 条已完成实例（上周五、上周六）、1 条手写的关联任务。
    func scenario() -> (db: Database, pid: UUID) {
        let pid = UUID()
        var p = Project(id: pid, title: "学音标", cadence: .daily, targetCount: 48, doneCount: 2,
                        stepSize: 1, createdAt: d("2026-08-20"),
                        habitGeneratedThrough: d("2026-08-26"))
        p.lastProgressedAt = d("2026-08-22")
        var tasks: [TaskItem] = []
        for day in ["2026-08-21", "2026-08-22"] {
            tasks.append(TaskItem(title: "学音标", quadrant: .importantNotUrgent, plannedDate: d(day),
                                  projectID: pid, completedAt: d(day), isHabitInstance: true, countedDelta: 1))
        }
        for day in ["2026-08-23", "2026-08-24", "2026-08-25", "2026-08-26"] {
            tasks.append(TaskItem(title: "学音标", quadrant: .importantNotUrgent, plannedDate: d(day),
                                  projectID: pid, isHabitInstance: true))
        }
        tasks.append(TaskItem(title: "买本音标书", plannedDate: wed, projectID: pid))       // 手写的，不是实例
        tasks.append(TaskItem(title: "无关任务", plannedDate: wed))                         // 不属于该项目
        return (Database(tasks: tasks, projects: [p]), pid)
    }

    var (db, pid) = scenario()
    T.expect(unfinishedHabitInstanceCount(projectID: pid, in: db), 4, "准备：4 条未完成实例（3 欠 + 1 当期）")
    T.expect(db.tasks.count, 8, "准备：任务总数 8")
    let todayBefore = db.unfinishedTodayCount(now: wed, calendar: cal)
    T.expect(todayBefore, 6, "准备：菜单栏数字 = 4 条实例 + 手写 + 无关 = 6")

    T.expect(setProjectArchived(true, projectID: pid, now: wed, calendar: cal, in: &db), true, "归档返回 true")
    T.expect(db.projects[0].isActive, false, "归档后 isActive=false")
    T.expect(db.tasks.count, 4, "归档后任务总数 = 8 − 4 = 4")
    T.expect(unfinishedHabitInstanceCount(projectID: pid, in: db), 0, "归档后：该项目没有任何未完成实例（欠账和当期都清掉）")
    T.expect(db.tasks.filter { $0.projectID == pid && $0.isHabitInstance == true && $0.isDone }.count, 2,
             "已完成的实例保留（历史记录）")
    T.expect(db.tasks.contains { $0.title == "买本音标书" && $0.isHabitInstance == nil }, true,
             "手写的关联任务（非习惯实例）不动")
    T.expect(db.tasks.contains { $0.title == "无关任务" }, true, "其他项目 / 无项目的任务不动")
    T.expect(db.projects[0].doneCount, Int?.some(2), "归档不改 doneCount")
    T.expect(db.projects[0].lastProgressedAt, Date?.some(d("2026-08-22")), "归档不改「上次推进」")
    T.expect(idsUnique(db), true, "归档后 id 唯一")
    T.expect(db.unfinishedTodayCount(now: wed, calendar: cal), 2,
             "菜单栏今日未完成数：不再含这个项目的实例（只剩手写 + 无关）")
    T.expect(db.tasks.filter(\.isDone).count, 2, "已完成的 2 条都在")
    // 菜单项文字：写明后果
    T.expect(archiveMenuTitle(unfinishedInstances: 3), "归档（会清掉 3 条未完成）", "有 3 条未完成：菜单文字写明")
    T.expect(archiveMenuTitle(unfinishedInstances: 0), "归档", "没有未完成实例：就叫「归档」")

    // 归档后再跑生成器：不生成
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "归档后跑生成器：不生成")
    T.expect(generateHabitInstances(in: &db, now: thu, calendar: cal), 0, "归档后过一天再跑：仍不生成")
    T.expect(db.tasks.count, 4, "生成器没有往库里加东西")

    // 再归档：false，db 不变
    var snap = db
    T.expect(setProjectArchived(true, projectID: pid, now: wed, calendar: cal, in: &db), false, "对已归档的再归档：false")
    T.expect(db == snap, true, "再归档：db 不变")
    // 对未归档的取消归档：false，db 不变
    var (db2, pid2) = scenario()
    snap = db2
    T.expect(setProjectArchived(false, projectID: pid2, now: wed, calendar: cal, in: &db2), false, "对未归档的取消归档：false")
    T.expect(db2 == snap, true, "对未归档的取消归档：db 不变")
    snap = db
    T.expect(setProjectArchived(true, projectID: UUID(), now: wed, calendar: cal, in: &db), false, "找不到项目：false")
    T.expect(db == snap, true, "找不到项目：db 不变")

    // 取消归档（隔了几天，周四，欠账不补）：只生成当期 1 条
    T.expect(setProjectArchived(false, projectID: pid, now: thu, calendar: cal, in: &db), true, "取消归档返回 true")
    T.expect(db.projects[0].isActive, true, "取消归档后 isActive=true")
    let instances = db.tasks.filter { $0.projectID == pid && $0.isHabitInstance == true && !$0.isDone }
    T.expect(instances.map(\.plannedDate), [Date?.some(thu)], "取消归档：只生成当期 1 条，不补停掉期间的账")
    T.expect(db.tasks.count, 5, "取消归档后任务总数 = 4 + 1")
    T.expect(generateHabitInstances(in: &db, now: thu, calendar: cal), 0, "取消归档后再跑生成器：不再多生成")
    T.expect(db.tasks.filter { $0.projectID == pid && $0.isHabitInstance == true && !$0.isDone }.count, 1,
             "再跑生成器还是 1 条")
    T.expect(idsUnique(db), true, "取消归档后 id 唯一")
    T.expect(db.projects[0].doneCount, Int?.some(2), "取消归档不改 doneCount")

    // 同一天归档再取消：当期那条要回来，且只有一条
    (db, pid) = scenario()
    setProjectArchived(true, projectID: pid, now: wed, calendar: cal, in: &db)
    setProjectArchived(false, projectID: pid, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.filter { $0.projectID == pid && $0.isHabitInstance == true && !$0.isDone }.map(\.plannedDate),
             [Date?.some(wed)], "同日归档再取消：当期回来，只有 1 条（欠账不回来）")
    T.expect(generateHabitInstances(in: &db, now: wed, calendar: cal), 0, "同日归档再取消后再跑生成器：不重复")
    T.expect(db.projects[0].habitGeneratedThrough, Date?.some(wed), "游标没有倒退")

    // 同一周期里当期已经打勾 → 归档保留它 → 取消归档不再生成第二条
    (db, pid) = scenario()
    let todayInstance = db.tasks.first { $0.projectID == pid && $0.plannedDate == wed && $0.isHabitInstance == true }!
    toggleTaskCompletion(todayInstance.id, in: &db, at: wed, calendar: cal)
    setProjectArchived(true, projectID: pid, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.filter { $0.projectID == pid && $0.isHabitInstance == true && $0.isDone }.count, 3,
             "当期已打勾的也保留（共 3 条已完成）")
    setProjectArchived(false, projectID: pid, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.filter { $0.projectID == pid && $0.plannedDate == wed && $0.isHabitInstance == true }.count, 1,
             "当期已打勾：同日取消归档不再生成第二条")

    // 每周节奏：周四归档，同周周五取消 → 本周那条回来；下周一取消 → 只生成下周一那条
    func weekly() -> (Database, UUID) {
        var g = Database()
        guard case .success(let id) = createProject(title: "周报", cadence: .weekly, now: wed, calendar: cal, in: &g) else { fatalError() }
        return (g, id)
    }
    var (w, wid) = weekly()
    T.expect(w.tasks.count, 1, "准备：每周项目当周 1 条")
    setProjectArchived(true, projectID: wid, now: wed, calendar: cal, in: &w)
    T.expect(w.tasks.count, 0, "每周项目归档：当期那条也清掉")
    setProjectArchived(false, projectID: wid, now: thu, calendar: cal, in: &w)
    T.expect(w.tasks.map(\.plannedDate), [Date?.some(d("2026-08-24"))], "同周取消归档：本周那条回来（周一）")
    (w, wid) = weekly()
    setProjectArchived(true, projectID: wid, now: wed, calendar: cal, in: &w)
    let nextMon = d("2026-09-14")
    setProjectArchived(false, projectID: wid, now: nextMon, calendar: cal, in: &w)
    T.expect(w.tasks.map(\.plannedDate), [Date?.some(nextMon)], "隔数周取消归档：只生成当期，不补")

    // 「不定」节奏：手写的第一步不动
    var g = Database()
    guard case .success(let iid) = createProject(title: "读书", cadence: .irregular, firstStep: "借一本书",
                                                 now: wed, calendar: cal, in: &g) else { fatalError() }
    setProjectArchived(true, projectID: iid, now: wed, calendar: cal, in: &g)
    T.expect(g.tasks.map(\.title), ["借一本书"], "不定节奏项目归档：第一步（手写的）还在")
    T.expect(unfinishedHabitInstanceCount(projectID: iid, in: g), 0, "不定节奏：没有习惯实例")
    setProjectArchived(false, projectID: iid, now: wed, calendar: cal, in: &g)
    T.expect(g.tasks.count, 1, "不定节奏取消归档：不生成任何东西")

    // 数量制已达标的项目取消归档：不生成，游标不白白倒退
    var q = Database()
    guard case .success(let qid) = createProject(title: "背词", cadence: .daily, targetCount: 5, now: wed, calendar: cal, in: &q) else { fatalError() }
    setProjectDoneCount(5, projectID: qid, now: wed, calendar: cal, in: &q)
    setProjectArchived(true, projectID: qid, now: wed, calendar: cal, in: &q)
    let cursorBefore = q.projects[0].habitGeneratedThrough
    setProjectArchived(false, projectID: qid, now: wed, calendar: cal, in: &q)
    T.expect(q.tasks.filter { !$0.isDone }.count, 0, "已达标项目取消归档：不生成")
    T.expect(q.projects[0].habitGeneratedThrough == cursorBefore, true, "已达标项目取消归档：游标不动")
}

// —— 表单：节奏不是「不定」时，看不见的「第一步」不能被提交 ——
do {
    var db = Database()
    // 先选「不定」写了第一步，再切到「每天」点创建
    var input = ProjectFormInput(title: "学音标", cadence: .daily, firstStep: "买本音标书")
    if case .failure(let e) = submitProjectForm(input, now: wed, calendar: cal, in: &db) { fatalError("\(e)") }
    T.expect(db.tasks.filter { $0.isHabitInstance != true }.count, 0, "切到每天：隐藏的第一步不会被建成任务")
    T.expect(db.tasks.count, 1, "切到每天：只有当期实例")
    db = Database()
    input.cadence = .weekly
    submitProjectForm(input, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.contains { $0.title == "买本音标书" }, false, "切到每周：同样不提交第一步")
    // 「不定」仍然要第一步，且照常建
    db = Database()
    input.cadence = .irregular
    submitProjectForm(input, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.map(\.title), ["买本音标书"], "不定节奏：第一步照常建")
    db = Database()
    input.firstStep = ""
    if case .failure(let e) = submitProjectForm(input, now: wed, calendar: cal, in: &db) {
        T.expect(e, .firstStepRequired, "不定节奏缺第一步：仍被拒绝")
    } else { T.expect(true, false, "不定节奏缺第一步应被拒绝") }
    // 转为长期项目走同一个表单
    let task = TaskItem(title: "练音标", plannedDate: wed)
    db = Database(tasks: [task])
    let conv = ProjectFormInput(title: "练音标", cadence: .daily, firstStep: "买本音标书")
    submitProjectForm(conv, convertingTaskID: task.id, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.contains { $0.title == "买本音标书" }, false, "转为项目（每天）：隐藏的第一步同样不提交")
    T.expect(db.tasks.filter { $0.isHabitInstance == true }.count, 1, "转为项目：当期实例 1 条")
    T.expect(db.tasks.count, 1, "转为项目：原任务移除、只剩实例")
}

// —— 补充：删除范围只限该项目；已归档项目的已完成实例取消打勾不能"复活"成未完成 ——
do {
    func hab(_ title: String) -> Project {
        Project(title: title, cadence: .daily, targetCount: 10, doneCount: 0, stepSize: 1,
                createdAt: d("2026-08-24"), habitGeneratedThrough: d("2026-08-26"))
    }
    // M-1：两个项目，归档 A 后，B 的未完成实例和手写任务一条不少
    let a = hab("A"), b = hab("B")
    var db = Database(projects: [a, b])
    for day in ["2026-08-24", "2026-08-25", "2026-08-26"] {
        for p in [a, b] {
            db.tasks.append(TaskItem(title: p.title, plannedDate: d(day), projectID: p.id, isHabitInstance: true))
        }
    }
    db.tasks.append(TaskItem(title: "B 手写", plannedDate: wed, projectID: b.id))
    db.tasks.append(TaskItem(title: "A 手写", plannedDate: wed, projectID: a.id))
    let bBefore = db.tasks.filter { $0.projectID == b.id }
    setProjectArchived(true, projectID: a.id, now: wed, calendar: cal, in: &db)
    T.expect(db.tasks.filter { $0.projectID == b.id } == bBefore, true, "归档 A：B 的实例和手写任务一条不少、原样不变")
    T.expect(unfinishedHabitInstanceCount(projectID: b.id, in: db), 3, "归档 A：B 仍有 3 条未完成实例")
    T.expect(unfinishedHabitInstanceCount(projectID: a.id, in: db), 0, "归档 A：A 的实例清空")
    T.expect(db.tasks.contains { $0.title == "A 手写" }, true, "归档 A：A 的手写任务还在")

    // Important-1：今天打勾 → 归档 → 取消勾选
    func scene() -> (Database, UUID, UUID) {
        var g = Database()
        guard case .success(let id) = createProject(title: "学音标", cadence: .daily, targetCount: 10,
                                                    now: wed, calendar: cal, in: &g) else { fatalError() }
        return (g, id, g.tasks[0].id)
    }
    var (g, pid, tid) = scene()
    toggleTaskCompletion(tid, in: &g, at: wed, calendar: cal)
    T.expect(g.projects[0].doneCount, Int?.some(1), "准备：打勾后计数 1")
    setProjectArchived(true, projectID: pid, now: wed, calendar: cal, in: &g)
    T.expect(g.tasks.count, 1, "准备：归档后保留已完成的那条")
    T.expect(g.unfinishedTodayCount(now: wed, calendar: cal), 0, "准备：归档后菜单栏数字 0")
    T.expect(toggleTaskCompletion(tid, in: &g, at: wed, calendar: cal), true, "已归档项目取消勾选：操作成功")
    T.expect(g.tasks.count, 0, "已归档项目取消勾选：实例被移除，不变回未完成")
    T.expect(g.projects[0].doneCount, Int?.some(0), "已归档项目取消勾选：计数照常回滚")
    T.expect(g.unfinishedTodayCount(now: wed, calendar: cal), 0, "已归档项目取消勾选：菜单栏数字仍为 0")
    T.expect(g.projects[0].isActive, false, "已归档项目取消勾选：项目仍是已归档")
    T.expect(unfinishedHabitInstanceCount(projectID: pid, in: g), 0, "已归档项目取消勾选：仍没有未完成实例")

    // 非归档项目：取消勾选行为不变（回到未完成）
    (g, pid, tid) = scene()
    toggleTaskCompletion(tid, in: &g, at: wed, calendar: cal)
    toggleTaskCompletion(tid, in: &g, at: wed, calendar: cal)
    T.expect(g.tasks.count, 1, "非归档项目取消勾选：实例还在")
    T.expect(g.tasks[0].isDone, false, "非归档项目取消勾选：回到未完成")
    T.expect(g.projects[0].doneCount, Int?.some(0), "非归档项目取消勾选：计数回滚")
    T.expect(g.unfinishedTodayCount(now: wed, calendar: cal), 1, "非归档项目取消勾选：菜单栏数字 1")

    // 已归档项目里的非习惯实例（手写任务）取消勾选：照旧回到未完成，不被移除
    var h = Database(tasks: [TaskItem(title: "手写", plannedDate: wed, projectID: a.id, completedAt: wed)],
                     projects: [Project(id: a.id, title: "A", isActive: false)])
    toggleTaskCompletion(h.tasks[0].id, in: &h, at: wed, calendar: cal)
    T.expect(h.tasks.count == 1 && !h.tasks[0].isDone, true, "已归档项目的手写任务取消勾选：照旧回到未完成")
}

// =====================================================================
// 「−1」= 撤销本期最近一次完成（找不到才只减数字）
// =====================================================================
do {
    func at(_ day: Date, hour: Int) -> Date { cal.date(byAdding: .hour, value: hour, to: day)! }
    func make(_ c: Cadence, target: Int? = 7, step: Int? = nil, now: Date = wed) -> (Database, UUID) {
        var g = Database()
        guard case .success(let id) = createProject(title: "读书", cadence: c, targetCount: target, stepSize: step,
                                                    now: now, calendar: cal, in: &g) else { fatalError() }
        return (g, id)
    }

    // 每天项目今天打勾 → −1：回到未完成，计数按 delta 回滚，上次推进不回滚
    var (g, pid) = make(.daily)
    let inst = g.tasks[0].id
    toggleTaskCompletion(inst, in: &g, at: at(wed, hour: 9), calendar: cal)
    T.expect(g.projects[0].doneCount, Int?.some(1), "准备：今天打勾后计数 1")
    let progressed = g.projects[0].lastProgressedAt
    T.expect(planMinusOne(projectID: pid, in: g, now: at(wed, hour: 12), calendar: cal)?.title,
             "−1（撤销今天这次）", "菜单文字：每天、本期有完成 → 撤销今天这次")
    T.expect(decrementProject(projectID: pid, now: at(wed, hour: 12), calendar: cal, in: &g), true, "−1 撤销：返回 true")
    T.expect(g.tasks.first { $0.id == inst }?.isDone, Bool?.some(false), "今天打勾 → −1：这条回到未完成")
    T.expect(g.projects[0].doneCount, Int?.some(0), "−1 撤销：计数按 delta 回滚")
    T.expect(g.projects[0].lastProgressedAt == progressed, true, "−1 撤销：「上次推进」不回滚（已知局限）")
    T.expect(g.tasks.count, 1, "−1 撤销：没有多出或丢任务")
    T.expect(idsUnique(g), true, "−1 撤销：id 唯一")

    // 今天打了两条：撤销 completedAt 最近的；再 −1 撤销另一条
    (g, pid) = make(.daily)
    let hand = TaskItem(title: "手写步骤", plannedDate: wed, projectID: pid)
    g.tasks.append(hand)
    toggleTaskCompletion(hand.id, in: &g, at: at(wed, hour: 9), calendar: cal)      // 先勾手写
    toggleTaskCompletion(g.tasks[0].id, in: &g, at: at(wed, hour: 10), calendar: cal) // 后勾实例
    T.expect(g.projects[0].doneCount, Int?.some(2), "准备：两条都勾了，计数 2")
    decrementProject(projectID: pid, now: at(wed, hour: 12), calendar: cal, in: &g)
    T.expect(g.tasks[0].isDone, false, "两条：先撤销 completedAt 最近的（实例 10 点）")
    T.expect(g.tasks.first { $0.id == hand.id }?.isDone, Bool?.some(true), "两条：手写那条（9 点）还是已完成")
    decrementProject(projectID: pid, now: at(wed, hour: 12), calendar: cal, in: &g)
    T.expect(g.tasks.first { $0.id == hand.id }?.isDone, Bool?.some(false), "再 −1：撤销另一条")
    T.expect(g.projects[0].doneCount, Int?.some(0), "两次 −1 后计数 0")

    // 只有昨天打过勾、今天没有：只把计数减 1，昨天那条仍是已完成
    let tue = d("2026-08-25")
    (g, pid) = make(.daily, now: tue)
    let tueInst = g.tasks[0].id
    toggleTaskCompletion(tueInst, in: &g, at: at(tue, hour: 9), calendar: cal)
    generateHabitInstances(in: &g, now: wed, calendar: cal)
    T.expect(planMinusOne(projectID: pid, in: g, now: wed, calendar: cal)?.title, "−1", "菜单文字：本期没有可撤销的完成 → 就叫「−1」")
    T.expect(decrementProject(projectID: pid, now: wed, calendar: cal, in: &g), true, "只有昨天打勾：−1 返回 true")
    T.expect(g.projects[0].doneCount, Int?.some(0), "只有昨天打勾：计数减 1")
    T.expect(g.tasks.first { $0.id == tueInst }?.isDone, Bool?.some(true), "只有昨天打勾：昨天那条仍是已完成")

    // 每周项目：周一打勾，周三 −1 → 撤销周一那条
    let mon = d("2026-08-24")
    (g, pid) = make(.weekly, now: mon)
    toggleTaskCompletion(g.tasks[0].id, in: &g, at: at(mon, hour: 9), calendar: cal)
    T.expect(planMinusOne(projectID: pid, in: g, now: wed, calendar: cal)?.title, "−1（撤销本周这次）", "菜单文字：每周项目")
    decrementProject(projectID: pid, now: wed, calendar: cal, in: &g)
    T.expect(g.tasks[0].isDone, false, "每周项目周三 −1：撤销周一那条")
    T.expect(g.projects[0].doneCount, Int?.some(0), "每周项目 −1：计数回滚")
    // 每周：上周打的勾不在本期
    (g, pid) = make(.weekly, now: d("2026-08-17"))
    toggleTaskCompletion(g.tasks[0].id, in: &g, at: at(d("2026-08-17"), hour: 9), calendar: cal)
    T.expect(planMinusOne(projectID: pid, in: g, now: wed, calendar: cal)?.kind, .numberOnly, "每周：上周的勾不是本期，只改数字")

    // 封顶：最近一次 delta=0，更早一次 delta=3 → 撤销更早那次
    (g, pid) = make(.daily, target: 3, step: 3)
    let hand2 = TaskItem(title: "手写", plannedDate: wed, projectID: pid)
    g.tasks.append(hand2)
    toggleTaskCompletion(hand2.id, in: &g, at: at(wed, hour: 9), calendar: cal)      // delta 3，达标
    toggleTaskCompletion(g.tasks[0].id, in: &g, at: at(wed, hour: 10), calendar: cal) // delta 0
    T.expect(g.tasks[0].countedDelta, Int?.some(0), "准备：封顶后打的勾 delta 为 0")
    decrementProject(projectID: pid, now: at(wed, hour: 12), calendar: cal, in: &g)
    T.expect(g.tasks.first { $0.id == hand2.id }?.isDone, Bool?.some(false), "封顶：撤销的是 delta=3 的更早一次")
    T.expect(g.tasks[0].isDone, true, "封顶：delta=0 的最近一次不动")
    T.expect(g.projects[0].doneCount, Int?.some(0), "封顶：计数确实下降了")

    // 复现既有状态：计数 0，今天那条已完成且 countedDelta = 1
    let pidR = UUID()
    var real = Database(tasks: [TaskItem(title: "学音标", quadrant: .importantNotUrgent, plannedDate: wed,
                                         projectID: pidR, completedAt: at(wed, hour: 9), isHabitInstance: true, countedDelta: 1)],
                        projects: [Project(id: pidR, title: "学音标", lastProgressedAt: wed, cadence: .daily,
                                           targetCount: 7, doneCount: 0, createdAt: wed, habitGeneratedThrough: wed)])
    T.expect(planMinusOne(projectID: pidR, in: real, now: at(wed, hour: 12), calendar: cal)?.isEnabled, Bool?.some(true), "既有状态：−1 可用")
    T.expect(decrementProject(projectID: pidR, now: at(wed, hour: 12), calendar: cal, in: &real), true, "既有状态：−1 返回 true")
    T.expect(real.tasks[0].isDone, false, "既有状态：这条回到未完成")
    T.expect(real.projects[0].doneCount, Int?.some(0), "既有状态：计数仍是 0（夹到 0）")
    T.expect(real.tasks.count, 1, "既有状态：任务数不变")

    // 计数 0 且无可撤销 → false，db 不变，菜单置灰
    (g, pid) = make(.daily)
    let snap = g
    T.expect(planMinusOne(projectID: pid, in: g, now: wed, calendar: cal)?.isEnabled, Bool?.some(false), "计数 0 无可撤销：置灰")
    T.expect(planMinusOne(projectID: pid, in: g, now: wed, calendar: cal)?.title, "−1", "置灰时文字也是「−1」")
    T.expect(decrementProject(projectID: pid, now: wed, calendar: cal, in: &g), false, "计数 0 无可撤销：返回 false")
    T.expect(g == snap, true, "计数 0 无可撤销：db 不变")
    T.expect(decrementProject(projectID: UUID(), now: wed, calendar: cal, in: &g), false, "找不到项目：false")

    // 计数 > 0 但本期没有可撤销的完成（手动 +1 过）→ 只改数字
    setProjectDoneCount(3, projectID: pid, now: wed, calendar: cal, in: &g)
    T.expect(planMinusOne(projectID: pid, in: g, now: wed, calendar: cal)?.kind, .numberOnly, "手动改过的计数：只改数字")
    decrementProject(projectID: pid, now: wed, calendar: cal, in: &g)
    T.expect(g.projects[0].doneCount, Int?.some(2), "只改数字：3 → 2")

    // 已达标的项目撤销本期完成后，退回未达标：当期实例补出来
    (g, pid) = make(.daily, target: 1)
    toggleTaskCompletion(g.tasks[0].id, in: &g, at: at(wed, hour: 9), calendar: cal)
    T.expect(g.projects[0].isTargetReached, true, "准备：1/1 达标")
    decrementProject(projectID: pid, now: at(wed, hour: 12), calendar: cal, in: &g)
    T.expect(g.projects[0].isTargetReached, false, "达标项目撤销后退回未达标")
    T.expect(g.tasks.filter { !$0.isDone }.count, 1, "撤销后只有 1 条未完成（回到未完成的当期实例），没有重复")
    T.expect(Set(g.tasks.compactMap(\.plannedDate)).count, g.tasks.count, "撤销后同一天没有重复实例")
}

// =====================================================================
// 编辑：普通任务（标题 / 删除 / 日期 / 时间段）、习惯实例限制、项目改名 / stepSize / editProject
// =====================================================================
do {
    func at(_ day: Date, hour: Int) -> Date { cal.date(byAdding: .hour, value: hour, to: day)! }
    let thu = d("2026-08-27"), fri = d("2026-08-28"), sat = d("2026-08-29"), sun = d("2026-08-30")
    let nextMon = d("2026-08-31")

    // —— 改标题 ——
    var db = Database(tasks: [TaskItem(title: "回客户邮件", quadrant: .urgentImportant, plannedDate: wed, timeSlot: "9:00"),
                              TaskItem(title: "别的")])
    let t0 = db.tasks[0].id
    T.expect(renameTask(t0, to: "  回复客户邮件\n", in: &db), true, "改标题：成功")
    T.expect(db.tasks[0].title, "回复客户邮件", "改标题：去首尾空白")
    T.expect(db.tasks[0].quadrant, Quadrant?.some(.urgentImportant), "改标题：象限不变")
    T.expect(db.tasks[0].plannedDate, Date?.some(wed), "改标题：日期不变")
    T.expect(db.tasks[0].timeSlot, String?.some("9:00"), "改标题：时间段不变")
    T.expect(db.tasks.count, 2, "改标题：任务总数不变")
    T.expect(idsUnique(db), true, "改标题：id 唯一")
    var snap = db
    T.expect(renameTask(t0, to: "   \n ", in: &db), false, "改标题：纯空白被拒")
    T.expect(renameTask(t0, to: "", in: &db), false, "改标题：空串被拒")
    T.expect(db == snap, true, "改标题：被拒后 db 不变（保留原标题）")
    T.expect(renameTask(UUID(), to: "x", in: &db), false, "改标题：id 不存在返回 false")
    T.expect(renameTask(t0, to: "回复客户邮件", in: &db), false, "改标题：没变化返回 false")
    T.expect(db == snap, true, "改标题：无变化 db 不变")

    // —— 删除 ——
    db = Database(tasks: [TaskItem(title: "a"), TaskItem(title: "b"), TaskItem(title: "c")])
    let bID = db.tasks[1].id
    T.expect(deleteTask(bID, in: &db), true, "删除：成功")
    T.expect(db.tasks.map(\.title), ["a", "c"], "删除：只删那一条，顺序不变")
    T.expect(idsUnique(db), true, "删除：id 唯一")
    snap = db
    T.expect(deleteTask(bID, in: &db), false, "删除：再删一次 false")
    T.expect(deleteTask(UUID(), in: &db), false, "删除：id 不存在 false")
    T.expect(db == snap, true, "删除：被拒 db 不变")

    // 删除已完成且关联项目的任务：计数和上次推进都不动
    var pdb = Database()
    guard case .success(let qid) = createProject(title: "读书", cadence: .irregular, targetCount: 10, stepSize: 2,
                                                 firstStep: "读摘要", now: wed, calendar: cal, in: &pdb) else { fatalError() }
    let step = pdb.tasks[0].id
    toggleTaskCompletion(step, in: &pdb, at: at(wed, hour: 9), calendar: cal)
    T.expect(pdb.projects[0].doneCount, Int?.some(2), "准备：打勾后计数 2")
    let progressedAt = pdb.projects[0].lastProgressedAt
    T.expect(progressedAt != nil, true, "准备：上次推进已刷新")
    T.expect(deleteTask(step, in: &pdb), true, "删除已完成的关联任务：成功")
    T.expect(pdb.tasks.count, 0, "删除已完成的关联任务：任务没了")
    T.expect(pdb.projects[0].doneCount, Int?.some(2), "删除已完成的关联任务：计数不动")
    T.expect(pdb.projects[0].lastProgressedAt == progressedAt, true, "删除已完成的关联任务：上次推进不动")
    T.expect(pdb.projects[0].id, qid, "删除已完成的关联任务：项目还在")
    T.expect(idsUnique(pdb), true, "删除已完成的关联任务：id 唯一")

    // —— 改计划日期 ——
    db = Database(tasks: [TaskItem(title: "a", plannedDate: at(wed, hour: 15)), TaskItem(title: "b")])
    let a = db.tasks[0].id, b = db.tasks[1].id
    T.expect(setTaskPlannedDate(a, to: at(fri, hour: 10), calendar: cal, in: &db), true, "改日期：成功")
    T.expect(db.tasks[0].plannedDate, Date?.some(fri), "改日期：归一到当天 0 点")
    T.expect(setTaskPlannedDate(a, to: at(fri, hour: 20), calendar: cal, in: &db), false, "改日期：同一天返回 false")
    T.expect(setTaskPlannedDate(b, to: thu, calendar: cal, in: &db), true, "改日期：原本没日期也能设")
    T.expect(db.tasks[1].plannedDate, Date?.some(thu), "改日期：没日期 → 设上")
    T.expect(setTaskPlannedDate(UUID(), to: thu, calendar: cal, in: &db), false, "改日期：id 不存在 false")
    T.expect(db.tasks.count, 2, "改日期：任务总数不变")
    T.expect(idsUnique(db), true, "改日期：id 唯一")

    // —— 改时间段 ——
    T.expect(setTaskTimeSlot(a, to: "  9:00–11:00 ", in: &db), true, "时间段：设置成功")
    T.expect(db.tasks[0].timeSlot, String?.some("9:00–11:00"), "时间段：去首尾空白")
    T.expect(setTaskTimeSlot(a, to: "9:00–11:00", in: &db), false, "时间段：没变化 false")
    T.expect(setTaskTimeSlot(a, to: "", in: &db), true, "时间段：空串 = 清空")
    T.expect(db.tasks[0].timeSlot, String?.none, "时间段：清空后是 nil")
    T.expect(setTaskTimeSlot(a, to: "   ", in: &db), false, "时间段：本来就空，空白串 false")
    T.expect(setTaskTimeSlot(UUID(), to: "x", in: &db), false, "时间段：id 不存在 false")

    // —— 习惯实例：只能改标题，不能改日期 / 时间段 / 删除 ——
    var hdb = Database()
    guard case .success(let hid) = createProject(title: "学音标", cadence: .daily, targetCount: 48,
                                                 now: wed, calendar: cal, in: &hdb) else { fatalError() }
    let inst = hdb.tasks[0].id
    T.expect(hdb.tasks[0].isHabitInstance, Bool?.some(true), "准备：有一条习惯实例")
    T.expect(renameTask(inst, to: "学音标 · 第 3 课", in: &hdb), true, "习惯实例：可以改标题")
    T.expect(hdb.tasks[0].title, "学音标 · 第 3 课", "习惯实例：标题改了")
    T.expect(hdb.projects[0].title, "学音标", "习惯实例改标题：项目名不变")
    T.expect(hdb.projects[0].habitGeneratedThrough, Date?.some(wed), "习惯实例改标题：游标不变")
    var hsnap = hdb
    T.expect(setTaskPlannedDate(inst, to: fri, calendar: cal, in: &hdb), false, "习惯实例：拒绝改日期")
    T.expect(setTaskTimeSlot(inst, to: "9:00", in: &hdb), false, "习惯实例：拒绝改时间段")
    T.expect(deleteTask(inst, in: &hdb), false, "习惯实例：拒绝删除（请用跳过）")
    T.expect(hdb == hsnap, true, "习惯实例：被拒后 db 不变")
    // 改过标题的实例仍然是实例，同一周期内生成器不会再补一条
    T.expect(generateHabitInstances(in: &hdb, now: wed, calendar: cal), 0, "习惯实例改标题后：不会复活 / 重复生成")
    T.expect(hdb.tasks.count, 1, "习惯实例改标题后：仍 1 条")
    _ = hid

    // —— editTask（行内编辑保存）——
    db = Database(tasks: [TaskItem(title: "a", plannedDate: wed, timeSlot: "9:00")])
    let e = db.tasks[0].id
    var r = editTask(e, title: "  新 ", plannedDate: fri, timeSlot: "", calendar: cal, in: &db)
    T.expect(r, TaskEditResult(changed: true, dateChanged: true), "行内保存：三项一起改")
    T.expect(db.tasks[0].title, "新", "行内保存：标题")
    T.expect(db.tasks[0].plannedDate, Date?.some(fri), "行内保存：日期")
    T.expect(db.tasks[0].timeSlot, String?.none, "行内保存：时间段清空")
    r = editTask(e, title: "   ", plannedDate: fri, timeSlot: "10:00", calendar: cal, in: &db)
    T.expect(r, TaskEditResult(changed: true, dateChanged: false), "行内保存：标题空白只跳过标题，其余照存")
    T.expect(db.tasks[0].title, "新", "行内保存：标题空白 → 保留原标题")
    T.expect(db.tasks[0].timeSlot, String?.some("10:00"), "行内保存：时间段仍保存")
    snap = db
    r = editTask(e, title: "新", plannedDate: fri, timeSlot: "10:00", calendar: cal, in: &db)
    T.expect(r, TaskEditResult(changed: false, dateChanged: false), "行内保存：什么都没变")
    T.expect(db == snap, true, "行内保存：无变化 db 不变")
    T.expect(editTask(UUID(), title: "x", plannedDate: fri, timeSlot: "", calendar: cal, in: &db).changed, false, "行内保存：id 不存在")
    hsnap = hdb
    r = editTask(inst, title: "学音标 · 第 4 课", plannedDate: sat, timeSlot: "9:00", calendar: cal, in: &hdb)
    T.expect(r, TaskEditResult(changed: true, dateChanged: false), "行内保存（习惯实例）：只改标题")
    T.expect(hdb.tasks[0].plannedDate, hsnap.tasks[0].plannedDate, "行内保存（习惯实例）：日期不变")
    T.expect(hdb.tasks[0].timeSlot, String?.none, "行内保存（习惯实例）：时间段不变")

    // —— 「改日期」菜单选项 ——
    func titles(_ now: Date) -> [String] { dateChoices(now: now, calendar: cal).map(\.title) }
    T.expect(titles(wed), ["今天", "明天", "后天", "周六 8/29", "周日 8/30", "下周一 8/31"], "选项：周三")
    T.expect(titles(d("2026-08-24")), ["今天", "明天", "后天", "周四 8/27", "周五 8/28", "周六 8/29", "周日 8/30", "下周一 8/31"], "选项：周一")
    T.expect(titles(sat), ["今天", "明天", "后天"], "选项：周六（下周一就是后天，不重复）")
    T.expect(titles(sun), ["今天", "明天", "后天"], "选项：周日（明天就是下周一，不重复）")
    T.expect(titles(fri), ["今天", "明天", "后天", "下周一 8/31"], "选项：周五（本周没剩余天）")
    let ch = dateChoices(now: at(wed, hour: 15), calendar: cal)
    T.expect(ch.first?.date, Date?.some(wed), "选项：今天是当天 0 点")
    T.expect(ch.last?.date, Date?.some(nextMon), "选项：下周一的日期")

    // —— 改到筛选范围外的提示 ——
    T.expect(dateChangeNotice(newDate: wed, scope: .today, now: wed, calendar: cal) == nil, true, "提示：改到今天 → 无")
    T.expect(dateChangeNotice(newDate: d("2026-08-20"), scope: .today, now: wed, calendar: cal) == nil, true, "提示：改到过去（逾期并入今天）→ 无")
    T.expect(dateChangeNotice(newDate: fri, scope: .thisWeek, now: wed, calendar: cal) == nil, true, "提示：本周筛选下改到周五 → 无")
    T.expect(dateChangeNotice(newDate: fri, scope: .today, now: wed, calendar: cal),
             String?.some("已改到 8月28日 周五，可在「本周」或「象限」页看到"), "提示：今天筛选下改到本周 → 提示本周")
    T.expect(dateChangeNotice(newDate: nextMon, scope: .thisWeek, now: wed, calendar: cal),
             String?.some("已改到 8月31日 周一，可在「象限」页看到"), "提示：改到下周 → 象限页")
    T.expect(dateChangeNotice(newDate: nextMon, scope: .today, now: wed, calendar: cal),
             String?.some("已改到 8月31日 周一，可在「象限」页看到"), "提示：今天筛选下改到下周 → 象限页")

    // —— setProjectStepSize ——
    var sdb = Database()
    guard case .success(let sid) = createProject(title: "背单词", cadence: .irregular, targetCount: 20, stepSize: 2,
                                                 firstStep: "第一组", now: wed, calendar: cal, in: &sdb) else { fatalError() }
    T.expect(setProjectStepSize(5, projectID: sid, in: &sdb), true, "stepSize：改成 5")
    T.expect(sdb.projects[0].stepSize, Int?.some(5), "stepSize：已存")
    T.expect(setProjectStepSize(5, projectID: sid, in: &sdb), false, "stepSize：没变化 false")
    var ssnap = sdb
    T.expect(setProjectStepSize(0, projectID: sid, in: &sdb), false, "stepSize：0 被拒")
    T.expect(setProjectStepSize(-3, projectID: sid, in: &sdb), false, "stepSize：负数被拒")
    T.expect(setProjectStepSize(3, projectID: UUID(), in: &sdb), false, "stepSize：找不到项目")
    T.expect(sdb == ssnap, true, "stepSize：被拒后 db 不变")
    var pct = Database(projects: [Project(title: "百分比项目")])
    T.expect(setProjectStepSize(2, projectID: pct.projects[0].id, in: &pct), false, "stepSize：百分比项目拒绝")

    // 改 stepSize 后：旧勾取消仍按旧 delta 回滚，新勾按新 step
    sdb = Database()
    guard case .success(let kid) = createProject(title: "背单词", cadence: .irregular, targetCount: 20, stepSize: 2,
                                                 firstStep: "第一组", now: wed, calendar: cal, in: &sdb) else { fatalError() }
    let old1 = sdb.tasks[0].id
    toggleTaskCompletion(old1, in: &sdb, at: at(wed, hour: 9), calendar: cal)       // +2
    let new1 = TaskItem(title: "第二组", plannedDate: wed, projectID: kid)
    sdb.tasks.append(new1)
    setProjectStepSize(5, projectID: kid, in: &sdb)
    T.expect(sdb.tasks[0].countedDelta, Int?.some(2), "改 stepSize：已打勾的 countedDelta 不变")
    T.expect(sdb.projects[0].doneCount, Int?.some(2), "改 stepSize：计数不变")
    toggleTaskCompletion(new1.id, in: &sdb, at: at(wed, hour: 10), calendar: cal)   // 新勾 +5
    T.expect(sdb.projects[0].doneCount, Int?.some(7), "改 stepSize：新勾按新 step（2 + 5）")
    T.expect(sdb.tasks[1].countedDelta, Int?.some(5), "改 stepSize：新勾 delta = 5")
    toggleTaskCompletion(old1, in: &sdb, at: at(wed, hour: 11), calendar: cal)      // 取消旧勾，应 −2
    T.expect(sdb.projects[0].doneCount, Int?.some(5), "改 stepSize：旧勾取消仍按旧 delta 回滚（7 − 2）")
    toggleTaskCompletion(new1.id, in: &sdb, at: at(wed, hour: 11), calendar: cal)   // 取消新勾，应 −5
    T.expect(sdb.projects[0].doneCount, Int?.some(0), "改 stepSize：新勾取消按新 delta 回滚（5 − 5）")
    T.expect(idsUnique(sdb), true, "改 stepSize：id 唯一")
    _ = ssnap; ssnap = sdb

    // —— 项目改名：三类实例各自的结果 ——
    func renameScene() -> (Database, UUID, UUID, UUID, UUID, UUID, UUID) {
        var g = Database()
        guard case .success(let p) = createProject(title: "学音标", cadence: .daily, targetCount: 48,
                                                   now: d("2026-08-24"), calendar: cal, in: &g) else { fatalError() }
        generateHabitInstances(in: &g, now: wed, calendar: cal)          // 24、25、26 三条
        // 24 号这条已完成（历史）、25 号这条用户改过标题、26 号是未完成同名
        let doneOne = g.tasks.first { $0.plannedDate == d("2026-08-24") }!.id
        let edited = g.tasks.first { $0.plannedDate == d("2026-08-25") }!.id
        let plain = g.tasks.first { $0.plannedDate == wed }!.id
        toggleTaskCompletion(doneOne, in: &g, at: at(d("2026-08-24"), hour: 9), calendar: cal)
        renameTask(edited, to: "学音标 · 第 3 课", in: &g)
        // 干扰项：另一个项目的同名实例、手写的同名关联任务
        let other = Project(title: "另一个")
        g.projects.append(other)
        let foreign = TaskItem(title: "学音标", plannedDate: wed, projectID: other.id, isHabitInstance: true)
        let manual = TaskItem(title: "学音标", plannedDate: wed, projectID: p)
        g.tasks.append(foreign); g.tasks.append(manual)
        return (g, p, doneOne, edited, plain, foreign.id, manual.id)
    }
    var (g, pid, doneOne, edited, plain, foreignID, manualID) = renameScene()
    T.expect(g.tasks.count, 5, "准备：3 条实例 + 2 个干扰项")
    let before = g
    T.expect(renameProject(pid, to: "  学英语音标 ", in: &g), true, "改名：成功")
    func title(_ id: UUID) -> String? { g.tasks.first { $0.id == id }?.title }
    T.expect(g.projects[0].title, "学英语音标", "改名：项目名改了（去空白）")
    T.expect(title(plain), String?.some("学英语音标"), "改名：未完成且同名的实例 → 跟着改")
    T.expect(title(doneOne), String?.some("学音标"), "改名：已完成的实例保留原名（历史记录）")
    T.expect(title(edited), String?.some("学音标 · 第 3 课"), "改名：用户单独改过标题的实例不动")
    T.expect(title(foreignID), String?.some("学音标"), "改名：别的项目的同名实例不动")
    T.expect(title(manualID), String?.some("学音标"), "改名：同名的手写任务（非实例）不动")
    T.expect(g.tasks.count, before.tasks.count, "改名：任务总数不变")
    T.expect(idsUnique(g), true, "改名：id 唯一")
    T.expect(g.projects[0].doneCount, before.projects[0].doneCount, "改名：计数不变")
    T.expect(g.projects[0].habitGeneratedThrough, before.projects[0].habitGeneratedThrough, "改名：游标不变")
    // 改名之后新生成的实例用新名字；已有的不重复
    T.expect(generateHabitInstances(in: &g, now: wed, calendar: cal), 0, "改名后同周期不重复生成")
    T.expect(generateHabitInstances(in: &g, now: d("2026-08-27"), calendar: cal), 1, "改名后第二天生成 1 条")
    T.expect(g.tasks.last?.title, "学英语音标", "改名后新生成的实例用新名字")
    // 拒绝路径
    var gsnap = g
    T.expect(renameProject(pid, to: "   ", in: &g), false, "改名：空白被拒")
    T.expect(renameProject(pid, to: "学英语音标", in: &g), false, "改名：没变化 false")
    T.expect(renameProject(UUID(), to: "x", in: &g), false, "改名：找不到项目 false")
    T.expect(g == gsnap, true, "改名：被拒后 db 不变")
    _ = gsnap; gsnap = g

    // —— editProject ——
    func proj(_ c: Cadence, target: Int? = 10, step: Int? = nil, done: Int = 0,
              now: Date = wed) -> (Database, UUID) {
        var g = Database()
        guard case .success(let id) = createProject(title: "学音标", cadence: c, targetCount: target, stepSize: step,
                                                    firstStep: c == .irregular ? "第一步" : nil,
                                                    now: now, calendar: cal, in: &g) else { fatalError() }
        if done > 0 { setProjectDoneCount(done, projectID: id, now: now, calendar: cal, in: &g) }
        return (g, id)
    }
    func form(_ p: Project, _ edit: (inout ProjectFormInput) -> Void) -> ProjectFormInput {
        var f = projectFormInput(for: p); edit(&f); return f
    }

    // 预填
    var (eg, eid) = proj(.weekly, target: 12, step: 3, done: 4)
    let pre = projectFormInput(for: eg.projects[0])
    T.expect(pre, ProjectFormInput(title: "学音标", cadence: .weekly, targetText: "12", stepText: "3", doneText: "4"), "预填：名称 / 节奏 / 总数 / 每次 / 已完成")
    let preP = projectFormInput(for: Project(title: "百分比", cadence: .daily))
    T.expect(preP, ProjectFormInput(title: "百分比", cadence: .daily), "预填：百分比项目数量框为空")

    // 一次改全部
    (eg, eid) = proj(.daily, target: 10, step: 1, done: 2)
    let einst = eg.tasks[0].id
    var res = editProject(projectID: eid, input: form(eg.projects[0]) { f in
        f.title = " 学英语音标 "; f.cadence = .weekly; f.targetText = "20"; f.stepText = "4"; f.doneText = "6" },
        now: wed, calendar: cal, in: &eg)
    T.expect(res, Result<Bool, ProjectFormError>.success(true), "editProject：全部改动成功")
    T.expect(eg.projects[0].title, "学英语音标", "editProject：名称")
    T.expect(eg.projects[0].effectiveCadence, .weekly, "editProject：节奏")
    T.expect(eg.projects[0].targetCount, Int?.some(20), "editProject：总数")
    T.expect(eg.projects[0].effectiveStepSize, 4, "editProject：每次 +N")
    T.expect(eg.projects[0].effectiveDoneCount, 6, "editProject：已完成")
    T.expect(eg.tasks.first { $0.id == einst }?.title, String?.some("学英语音标"), "editProject：未完成同名实例跟着改名")
    T.expect(eg.tasks.filter { $0.isHabitInstance == true && !$0.isDone }.count, 1,
             "editProject：daily 改 weekly 同一天：本周视为已覆盖，不多出一条")
    T.expect(idsUnique(eg), true, "editProject：id 唯一")

    // 无变化
    gsnap = eg
    res = editProject(projectID: eid, input: projectFormInput(for: eg.projects[0]), now: wed, calendar: cal, in: &eg)
    T.expect(res, Result<Bool, ProjectFormError>.success(false), "editProject：原样保存 = 无变化")
    T.expect(eg == gsnap, true, "editProject：无变化 db 不变")

    // 校验失败：db 一个字节都不变（每种都试，且都带着"会改名 / 改节奏"的其它改动）
    (eg, eid) = proj(.daily, target: 10, step: 2, done: 3)
    gsnap = eg
    func bad(_ what: String, _ err: ProjectFormError, _ edit: (inout ProjectFormInput) -> Void) {
        let f = form(eg.projects[0]) { f in
            f.title = "改了名"; f.cadence = .weekly       // 先放几个"本来会生效"的改动
            edit(&f)
        }
        let r = editProject(projectID: eid, input: f, now: wed, calendar: cal, in: &eg)
        T.expect(r, Result<Bool, ProjectFormError>.failure(err), "editProject 校验失败：\(what)")
        T.expect(eg == gsnap, true, "editProject 校验失败（\(what)）：db 一个字节都不变")
    }
    bad("已完成大于总数", .doneExceedsTarget) { $0.doneText = "11" }
    bad("总数为 0", .invalidTarget) { $0.targetText = "0" }
    bad("总数不是数字", .invalidTarget) { $0.targetText = "十" }
    bad("每次为 0", .invalidStep) { $0.stepText = "0" }
    bad("已完成为负", .invalidDone) { $0.doneText = "-1" }
    bad("清空总数但留着每次", .stepNeedsTarget) { $0.targetText = "" ; $0.doneText = "" }
    bad("清空总数但留着已完成", .doneNeedsTarget) { $0.targetText = ""; $0.stepText = "" }
    bad("名称为空", .emptyTitle) { $0.title = "  " }
    T.expect(editProject(projectID: UUID(), input: ProjectFormInput(title: "x"), now: wed, calendar: cal, in: &eg),
             Result<Bool, ProjectFormError>.failure(.projectNotFound), "editProject：找不到项目")
    T.expect(eg == gsnap, true, "editProject：找不到项目 db 不变")

    // 已完成 = 总数 → 达标，不再生成
    (eg, eid) = proj(.daily, target: 10, done: 3)
    gsnap = eg
    res = editProject(projectID: eid, input: form(eg.projects[0]) { $0.doneText = "10" }, now: wed, calendar: cal, in: &eg)
    T.expect(res, Result<Bool, ProjectFormError>.success(true), "编辑：已完成改成等于总数 → 合法")
    T.expect(eg.projects[0].isTargetReached, true, "编辑：等于总数 = 达标")
    eg.tasks.removeAll()                                   // 清掉当期那条，看明天会不会再生成
    T.expect(generateHabitInstances(in: &eg, now: d("2026-08-27"), calendar: cal), 0, "编辑：达标后不再生成")
    T.expect(generateHabitInstances(in: &eg, now: d("2026-09-10"), calendar: cal), 0, "编辑：达标后多天也不生成")

    // 清空总数 = 回到百分比
    (eg, eid) = proj(.daily, target: 10, step: 2, done: 3)
    res = editProject(projectID: eid, input: form(eg.projects[0]) { $0.targetText = ""; $0.stepText = ""; $0.doneText = "" },
                      now: wed, calendar: cal, in: &eg)
    T.expect(res, Result<Bool, ProjectFormError>.success(true), "编辑：清空总数成功")
    T.expect(eg.projects[0].isQuantified, false, "编辑：清空总数 → 回到百分比模式")
    T.expect(eg.projects[0].effectiveCadence, .daily, "编辑：清空总数不改节奏")

    // 编辑时选「不定」不需要第一步，项目里也不会凭空多任务
    (eg, eid) = proj(.daily, target: 10)
    let nBefore = eg.tasks.count
    res = editProject(projectID: eid, input: form(eg.projects[0]) { $0.cadence = .irregular; $0.firstStep = "" },
                      now: wed, calendar: cal, in: &eg)
    T.expect(res, Result<Bool, ProjectFormError>.success(true), "编辑：改成「不定」不需要第一步")
    T.expect(eg.projects[0].effectiveCadence, .irregular, "编辑：节奏变成不定")
    T.expect(eg.tasks.count, nBefore, "编辑：改成「不定」不增减任务")
    // 隐藏的第一步不会被提交
    res = editProject(projectID: eid, input: form(eg.projects[0]) { $0.firstStep = "偷偷的一步" },
                      now: wed, calendar: cal, in: &eg)
    T.expect(eg.tasks.contains { $0.title == "偷偷的一步" }, false, "编辑：第一步不会被建成任务")

    // 暂停保护：已达标 5/5 的项目，欠了很久没开 app（游标很旧），编辑成 8/5 恢复 → 只生成当期，不补暂停期
    func pausedScene() -> (Database, UUID) {
        var g = Database()
        guard case .success(let id) = createProject(title: "学音标", cadence: .daily, targetCount: 5,
                                                    now: d("2026-08-01"), calendar: cal, in: &g) else { fatalError() }
        setProjectDoneCount(5, projectID: id, now: d("2026-08-01"), calendar: cal, in: &g)   // 达标暂停
        g.tasks.removeAll()
        g.projects[0].habitGeneratedThrough = d("2026-08-02")      // 游标停在暂停之初，之后 24 天没跑过生成器
        return (g, id)
    }
    var (pg, ppid) = pausedScene()
    res = editProject(projectID: ppid, input: form(pg.projects[0]) { $0.targetText = "8" }, now: wed, calendar: cal, in: &pg)
    T.expect(res, Result<Bool, ProjectFormError>.success(true), "暂停保护：调高总数恢复成功")
    T.expect(pg.tasks.count, 1, "暂停保护：只生成当期 1 条，不补暂停期的 24 天")
    T.expect(pg.tasks.first?.plannedDate, Date?.some(wed), "暂停保护：生成的是今天这条")
    // 同样场景，用「调低已完成」恢复
    (pg, ppid) = pausedScene()
    res = editProject(projectID: ppid, input: form(pg.projects[0]) { $0.doneText = "2" }, now: wed, calendar: cal, in: &pg)
    T.expect(pg.tasks.count, 1, "暂停保护：调低已完成恢复，也只生成当期")
    // 暂停 → 暂停：5/5 改成 8/8，不能因为中间状态冒出一条实例
    (pg, ppid) = pausedScene()
    res = editProject(projectID: ppid, input: form(pg.projects[0]) { $0.targetText = "8"; $0.doneText = "8" },
                      now: wed, calendar: cal, in: &pg)
    T.expect(res, Result<Bool, ProjectFormError>.success(true), "暂停到暂停：5/5 改 8/8 成功")
    T.expect(pg.projects[0].isTargetReached, true, "暂停到暂停：仍是达标")
    T.expect(pg.tasks.count, 0, "暂停到暂停：不会因为中间状态白生出一条实例")
    // 之后调低已完成恢复：仍只补当期（游标守卫在编辑时已推过暂停期）
    res = editProject(projectID: ppid, input: form(pg.projects[0]) { $0.doneText = "1" }, now: wed, calendar: cal, in: &pg)
    T.expect(pg.tasks.count, 1, "暂停到暂停之后再恢复：只补当期")
    // 已归档项目编辑数量：不生成
    (pg, ppid) = pausedScene()
    setProjectArchived(true, projectID: ppid, now: wed, calendar: cal, in: &pg)
    res = editProject(projectID: ppid, input: form(pg.projects[0]) { $0.targetText = "9"; $0.title = "新名" }, now: wed, calendar: cal, in: &pg)
    T.expect(pg.tasks.count, 0, "已归档项目编辑总数：不生成实例")
    T.expect(pg.projects[0].title, "新名", "已归档项目编辑：名称照改")

    // 改每次 +N 经 editProject：已打勾的 delta 不变
    (eg, eid) = proj(.daily, target: 20, step: 2)
    toggleTaskCompletion(eg.tasks[0].id, in: &eg, at: at(wed, hour: 9), calendar: cal)
    T.expect(eg.projects[0].doneCount, Int?.some(2), "准备：打勾 +2")
    editProject(projectID: eid, input: form(eg.projects[0]) { $0.stepText = "5" }, now: wed, calendar: cal, in: &eg)
    T.expect(eg.projects[0].effectiveStepSize, 5, "editProject：每次 +N 改成 5")
    T.expect(eg.tasks[0].countedDelta, Int?.some(2), "editProject：已打勾的 countedDelta 不变")
    T.expect(eg.projects[0].doneCount, Int?.some(2), "editProject：只改 stepSize 不动计数")
    toggleTaskCompletion(eg.tasks[0].id, in: &eg, at: at(wed, hour: 10), calendar: cal)
    T.expect(eg.projects[0].doneCount, Int?.some(0), "editProject：取消旧勾按旧 delta 回滚")

    // 编辑只改名：已完成的保留原名 / 单独改过的不动（经 editProject 走同一条规则）
    (g, pid, doneOne, edited, plain, foreignID, manualID) = renameScene()
    editProject(projectID: pid, input: form(g.projects[0]) { $0.title = "学英语音标" }, now: wed, calendar: cal, in: &g)
    T.expect(g.tasks.first { $0.id == plain }?.title, String?.some("学英语音标"), "editProject 改名：未完成同名 → 跟着改")
    T.expect(g.tasks.first { $0.id == doneOne }?.title, String?.some("学音标"), "editProject 改名：已完成保留原名")
    T.expect(g.tasks.first { $0.id == edited }?.title, String?.some("学音标 · 第 3 课"), "editProject 改名：单独改过的不动")
    T.expect(g.tasks.count, before.tasks.count, "editProject 改名：任务总数不变")
    T.expect(idsUnique(g), true, "editProject 改名：id 唯一")
}

// MARK: - TaskEditCloser：行内编辑收起的状态机（等焦点的中间态）
do {
    typealias C = TaskEditCloser<Int, String, Int>
    // 基本：保存 → 等焦点 → 焦点到 → 应用草稿
    var c = C()
    T.expect(c.begin(1), false, "TaskEditCloser：没在编辑时进入编辑，不需要请求焦点")
    T.expect(c.editing, Int?.some(1), "TaskEditCloser：进入编辑")
    T.expect(c.requestClose(draft: "甲"), true, "TaskEditCloser：点保存 → 请求焦点")
    T.expect(c.awaitingFocus, true, "TaskEditCloser：点保存后进入等焦点")
    T.expect(c.editing, Int?.some(1), "TaskEditCloser：等焦点期间编辑行仍在")
    var done = c.focusArrived()
    T.expect(done?.apply?.id, Int?.some(1), "TaskEditCloser：焦点到位 → 应用草稿的 id")
    T.expect(done?.apply?.draft, String?.some("甲"), "TaskEditCloser：焦点到位 → 应用草稿的内容")
    T.expect(c.editing, Int?.none, "TaskEditCloser：焦点到位后编辑行移除")
    T.expect(c.awaitingFocus, false, "TaskEditCloser：焦点到位后不再等待")
    T.expect(c.focusArrived() == nil, true, "TaskEditCloser：没在等待时焦点到位（普通聚焦）→ 什么也不做")

    // M1：等焦点期间再点保存 / 取消 / 切标签 / 编辑别的，都要再请求一次焦点
    c = C(); c.begin(1)
    T.expect(c.requestClose(draft: nil), true, "M1：取消 → 请求焦点")
    T.expect(c.requestClose(draft: nil), true, "M1：等待中再点取消 → 再请求焦点")
    T.expect(c.begin(2), true, "M1：等待中编辑别的 → 再请求焦点")
    let eq = c.enqueue(10)
    T.expect(eq.result == .queued && eq.requestFocus, true, "M1：等待中切标签 → 排队并再请求焦点")
    var fresh = C()
    let en = fresh.enqueue(7)
    T.expect(en.result == .runNow && !en.requestFocus, true, "没在编辑时后续动作直接做、不请求焦点")

    // M1：保存不被后来的取消式请求覆盖；更新的保存取代旧的
    c = C(); c.begin(1)
    c.requestClose(draft: "存")
    c.requestClose(draft: nil)
    _ = c.enqueue(10)
    c.begin(2)
    done = c.focusArrived()
    T.expect(done?.apply?.draft, String?.some("存"), "M1：已点保存，等待中再点取消 / 切标签 / 编辑别的，保存不丢")
    c = C(); c.begin(1)
    c.requestClose(draft: "旧"); c.requestClose(draft: "新")
    T.expect(c.focusArrived()?.apply?.draft, String?.some("新"), "M1：等待中再点保存 → 用较新的草稿")
    // 等待是取消式发起的，之后用户明确点了保存 → 升级成保存
    c = C(); c.begin(1)
    _ = c.enqueue(10)
    c.requestClose(draft: "后点的保存")
    done = c.focusArrived()
    T.expect(done?.apply?.draft, String?.some("后点的保存"), "M1：先切标签（取消式）再点保存 → 保存生效")
    T.expect(done?.actions, [10], "M1：排队的动作仍然执行")

    // M1：后续动作队列保序，不止一个槽
    c = C(); c.begin(1)
    _ = c.enqueue(10); _ = c.enqueue(11); _ = c.enqueue(12)
    done = c.focusArrived()
    T.expect(done?.actions, [10, 11, 12], "M1：等待中排进多个动作 → 按先后顺序全部执行，不互相覆盖")
    T.expect(done?.reopen, Int?.none, "M1：没有排编辑别的 → 不重开")
    T.expect(done?.apply == nil, true, "M1：只有取消式收起 → 没有草稿可写")

    // 编辑别的：只有最后一个才真的打开；排在它之后的动作会让它被丢掉
    c = C(); c.begin(1)
    c.begin(2); c.begin(3)
    done = c.focusArrived()
    T.expect(done?.reopen, Int?.some(3), "编辑 A 时连点 B、C → 只打开最后的 C")
    c = C(); c.begin(1)
    c.begin(2); _ = c.enqueue(10)
    done = c.focusArrived()
    T.expect(done?.reopen, Int?.none, "编辑别的之后又切标签 → 不重开中途的编辑（马上又得收起）")
    T.expect(done?.actions, [10], "编辑别的之后又切标签 → 切标签照做")
    c = C(); c.begin(1)
    _ = c.enqueue(10); c.begin(2)
    done = c.focusArrived()
    T.expect(done?.actions, [10], "先切标签再编辑别的 → 动作先做")
    T.expect(done?.reopen, Int?.some(2), "先切标签再编辑别的 → 最后重开别的")
    if let r = done?.reopen { c.open(r) }
    T.expect(c.editing, Int?.some(2), "重开后 editing 是新的那条")
    T.expect(c.awaitingFocus, false, "重开后不处在等待")
    T.expect(c.queue.isEmpty, true, "重开后队列为空")
    T.expect(c.begin(2), false, "编辑同一条 → 无操作")

    // M2：面板关闭
    c = C(); c.begin(1)
    c.requestClose(draft: "已点保存")
    _ = c.enqueue(10)
    var closed = c.panelClosed()
    T.expect(closed?.id, Int?.some(1), "M2：已点保存、等焦点时面板关闭 → 应用草稿（id）")
    T.expect(closed?.draft, String?.some("已点保存"), "M2：已点保存、等焦点时面板关闭 → 应用草稿（内容）")
    T.expect(c.editing, Int?.none, "M2：面板关闭后编辑行清掉")
    T.expect(c.queue.isEmpty && !c.awaitingFocus, true, "M2：面板关闭后队列和等待标记清空（后续动作丢弃）")
    c = C(); c.begin(1)
    closed = c.panelClosed()
    T.expect(closed == nil, true, "M2：只是编辑中没点保存，关面板 → 丢弃")
    c = C(); c.begin(1)
    _ = c.enqueue(10)        // 取消式等待，没有草稿
    closed = c.panelClosed()
    T.expect(closed == nil, true, "M2：取消式等待中关面板 → 丢弃")
    T.expect(c.editing, Int?.none, "M2：取消式等待中关面板后编辑行清掉")

    // M3：打开项目表单走 enqueue——编辑中先收起（不存草稿）、焦点到了才执行
    c = C(); c.begin(1)
    let m3 = c.enqueue(99)
    T.expect(m3.result == .queued && m3.requestFocus, true, "M3：编辑中打开项目表单 → 先排队并请求焦点")
    done = c.focusArrived()
    T.expect(done?.actions, [99], "M3：焦点到位后才执行打开表单")
    T.expect(done?.apply == nil, true, "M3：编辑中的草稿不写库（不会用旧标题覆盖项目改名）")
}

// ===== 删除 / 跳过可撤销 =====
do {
    func mk() -> (Database, Project) {
        var d = Database()
        guard case .success = createProject(title: "读书", cadence: .irregular, targetCount: 10, stepSize: 2,
                                            firstStep: "读摘要", now: Date(timeIntervalSince1970: 1_700_000_000),
                                            calendar: Calendar(identifier: .gregorian), in: &d) else { fatalError() }
        return (d, d.projects[0])
    }
    let day = Date(timeIntervalSince1970: 1_700_000_000)
    func full(_ t: String) -> TaskItem {
        TaskItem(title: t, quadrant: .urgentImportant, plannedDate: day, timeSlot: "9:00–11:00",
                 projectID: nil, completedAt: nil, isHabitInstance: nil, countedDelta: nil)
    }
    // U1 删除后恢复 → 整库相等
    var db = Database(tasks: [full("a"), full("b"), full("c"), full("d")])
    var before = db
    let bid = db.tasks[1].id
    var rm = deleteTaskUndoable(bid, in: &db)
    T.expect(rm, RemovedTask?.some(RemovedTask(task: before.tasks[1], index: 1)), "U1：删除返回被删任务和原下标")
    T.expect(db.tasks.count, 3, "U1：删除后少一条")
    T.expect(restoreTask(rm!, in: &db), true, "U1：恢复成功")
    T.expect(db == before, true, "U1：删除后恢复，整库与删除前完全相等")
    T.expect(idsUnique(db), true, "U1：id 唯一")

    // U2 删到末位 / 首位
    db = before
    rm = deleteTaskUndoable(db.tasks[0].id, in: &db); restoreTask(rm!, in: &db)
    T.expect(db == before, true, "U2：删首位再恢复相等")
    rm = deleteTaskUndoable(db.tasks[3].id, in: &db); restoreTask(rm!, in: &db)
    T.expect(db == before, true, "U2：删末位再恢复相等")

    // U3 被拒的删除不给撤销
    var hdb = Database(tasks: [TaskItem(title: "h", isHabitInstance: true)])
    T.expect(deleteTaskUndoable(hdb.tasks[0].id, in: &hdb) == nil, true, "U3：习惯实例不能删，无撤销记录")
    T.expect(deleteTaskUndoable(UUID(), in: &db) == nil, true, "U3：id 不存在无撤销记录")
    T.expect(db == before, true, "U3：被拒后 db 不变")

    // U4 跳过后恢复（带项目与游标）整库相等，且游标没动
    var (pdb, proj) = mk()
    pdb.projects[0].habitGeneratedThrough = day
    pdb.tasks.insert(TaskItem(title: "x"), at: 0)
    pdb.tasks.append(TaskItem(title: "inst", plannedDate: day, projectID: proj.id, isHabitInstance: true))
    pdb.tasks.append(TaskItem(title: "y"))
    before = pdb
    let iid = pdb.tasks[2].id
    let sk = skipHabitInstanceUndoable(iid, in: &pdb)
    T.expect(sk?.index, Int?.some(2), "U4：跳过返回原下标")
    T.expect(pdb.projects == before.projects, true, "U4：跳过不动项目（含游标、计数）")
    restoreTask(sk!, in: &pdb)
    T.expect(pdb == before, true, "U4：跳过后恢复，整库相等")
    T.expect(pdb.projects[0].habitGeneratedThrough, Date?.some(day), "U4：游标仍是原值")
    T.expect(idsUnique(pdb), true, "U4：id 唯一")
    // 跳过之后"生成习惯实例"补不出重复（去重靠游标）
    var gen = Database()
    var cal = Calendar(identifier: .gregorian); cal.firstWeekday = 2
    guard case .success = createProject(title: "背单词", cadence: .daily, targetCount: nil, stepSize: 1, firstStep: nil,
                                        now: day, calendar: cal, in: &gen) else { fatalError() }
    generateHabitInstances(in: &gen, now: day, calendar: cal)
    let gBefore = gen
    if let inst = gen.tasks.first(where: { $0.isHabitInstance == true }) {
        let r = skipHabitInstanceUndoable(inst.id, in: &gen)
        generateHabitInstances(in: &gen, now: day, calendar: cal)
        T.expect(gen.tasks.count, gBefore.tasks.count - 1, "U4：跳过后同周期不会补出新实例")
        restoreTask(r!, in: &gen)
        T.expect(gen == gBefore, true, "U4：跳过 + 重新生成 + 恢复 = 原库，无重复")
    } else { T.expect(false, true, "U4：应有习惯实例") }

    // U5 下标越界 → 末尾
    db = Database(tasks: [full("a"), full("b")])
    let ghost = RemovedTask(task: full("z"), index: 99)
    T.expect(restoreTask(ghost, in: &db), true, "U5：越界恢复成功")
    T.expect(db.tasks.map(\.title), ["a", "b", "z"], "U5：越界放末尾")
    let neg = RemovedTask(task: full("n"), index: -3)
    restoreTask(neg, in: &db)
    T.expect(db.tasks.first?.title, String?.some("n"), "U5：负下标夹到 0")

    // U6 同 id 已存在 → 无效
    db = Database(tasks: [full("a"), full("b")])
    let again = RemovedTask(task: db.tasks[0], index: 1)
    let snap0 = db
    T.expect(restoreTask(again, in: &db), false, "U6：同 id 已在库里 → false")
    T.expect(db == snap0, true, "U6：db 不变")
    rm = deleteTaskUndoable(db.tasks[0].id, in: &db)
    restoreTask(rm!, in: &db)
    T.expect(restoreTask(rm!, in: &db), false, "U6：恢复两次，第二次无效")
    T.expect(db.tasks.count, 2, "U6：没有重复")
    T.expect(idsUnique(db), true, "U6：id 唯一")

    // U7 已完成的关联任务：删后恢复，计数 / 推进 / countedDelta 都不变
    var cdb = Database()
    guard case .success = createProject(title: "读书", cadence: .irregular, targetCount: 10, stepSize: 2,
                                        firstStep: "读摘要", now: day, calendar: cal, in: &cdb) else { fatalError() }
    let step = cdb.tasks[0].id
    toggleTaskCompletion(step, in: &cdb, at: day, calendar: cal)
    let done = cdb
    T.expect(done.projects[0].doneCount, Int?.some(2), "U7：准备：计数 2")
    let r7 = deleteTaskUndoable(step, in: &cdb)
    T.expect(cdb.projects[0].doneCount, Int?.some(2), "U7：删除后计数仍 2")
    restoreTask(r7!, in: &cdb)
    T.expect(cdb.projects[0].doneCount, Int?.some(2), "U7：恢复后计数不变")
    T.expect(cdb == done, true, "U7：整库相等（completedAt / countedDelta 回来了）")
    T.expect(cdb.tasks[0].countedDelta, Int?.some(2), "U7：countedDelta 回来")
    toggleTaskCompletion(step, in: &cdb, at: day, calendar: cal)   // 再取消打勾仍能按原量回滚
    T.expect(cdb.projects[0].doneCount, Int?.some(0), "U7：恢复后取消打勾，计数按原量回滚")

    // U8 中间穿插别的操作：删完又加了一条，恢复后回到原下标、新任务仍在
    db = Database(tasks: [full("a"), full("b"), full("c")])
    let r8 = deleteTaskUndoable(db.tasks[1].id, in: &db)
    db.tasks.append(full("new"))
    restoreTask(r8!, in: &db)
    T.expect(db.tasks.map(\.title), ["a", "b", "c", "new"], "U8：被删的回到原下标，新任务仍在")
    T.expect(idsUnique(db), true, "U8：id 唯一")
    // 穿插：又删了前面一条，原下标 +1 仍可用（放到当时下标处，不崩）
    db = Database(tasks: [full("a"), full("b"), full("c")])
    let r9 = deleteTaskUndoable(db.tasks[2].id, in: &db)
    _ = deleteTaskUndoable(db.tasks[0].id, in: &db)
    restoreTask(r9!, in: &db)
    T.expect(db.tasks.map(\.title), ["b", "c"], "U8：原下标越界（期间删了别的）→ 末尾")
    T.expect(idsUnique(db), true, "U8b：id 唯一")
}

// —— 数量制习惯：已完成 + 未完成的实例够总数就停——
do {
    var cal = Calendar(identifier: .gregorian)
    cal.firstWeekday = 2
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let d0 = cal.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 12))!
    func plus(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d0)! }
    func open(_ db: Database) -> [TaskItem] { db.tasks.filter { $0.isHabitInstance == true && !$0.isDone } }
    func make(target: Int?, step: Int? = nil, cadence: Cadence = .daily) -> Database {
        var db = Database()
        _ = createProject(title: "学音标", cadence: cadence, targetCount: target, stepSize: step,
                          now: d0, calendar: cal, in: &db)
        return db
    }

    // C1 逐日生成、一条不勾：到 21 条就停
    var db = make(target: 21)
    for n in 1...43 { generateHabitInstances(in: &db, now: plus(n), calendar: cal) }
    T.expect(open(db).count, 21, "C1：欠满 21 条就不再加")
    T.expect(open(db).last?.plannedDate, cal.startOfDay(for: plus(20)), "C1：最后一条是第 21 天")

    // C2 app 43 天没开、一次补：结果与逐日一致
    var once = make(target: 21)
    generateHabitInstances(in: &once, now: plus(43), calendar: cal)
    T.expect(open(once).map(\.plannedDate), open(db).map(\.plannedDate), "C2：一次补与逐日生成一致")
    T.expect(once.projects[0].habitGeneratedThrough, db.projects[0].habitGeneratedThrough, "C2：游标一致")

    // C3 封顶期间打勾：计数 +1、欠账 -1，合计不变，不补新的；全勾完正好达标、没有剩余
    for n in 0..<21 {
        toggleTaskCompletion(open(db)[0].id, in: &db, at: plus(43), calendar: cal)
        generateHabitInstances(in: &db, now: plus(44 + n), calendar: cal)
        T.expect(open(db).count, 20 - n, "C3：勾第 \(n + 1) 条后不补新的")
    }
    T.expect(db.projects[0].doneCount, Int?.some(21), "C3：勾完正好 21")

    // C4 达标后取消一条：它自己变回待办，不再另外冒一条
    let last = db.tasks.last(where: { $0.isDone })!
    toggleTaskCompletion(last.id, in: &db, at: plus(70), calendar: cal)
    generateHabitInstances(in: &db, now: plus(70), calendar: cal)
    T.expect(open(db).map(\.id), [last.id], "C4：取消打勾只回来它自己")

    // C5 封顶后跳过一条欠账：腾出一个名额，只补当期一条，不补封顶期间的
    skipHabitInstance(open(once)[0].id, in: &once)
    T.expect(generateHabitInstances(in: &once, now: plus(43), calendar: cal), 1, "C5：跳过后补一条")
    T.expect(open(once).last?.plannedDate, cal.startOfDay(for: plus(43)), "C5：补的是当天，不是封顶期间某天")
    T.expect(generateHabitInstances(in: &once, now: plus(44), calendar: cal), 0, "C5：又满了，第二天不加")

    // C6 每次 +N：按还差几次算（总数 10、每次 4 → 3 次）
    var st = make(target: 10, step: 4)
    generateHabitInstances(in: &st, now: plus(30), calendar: cal)
    T.expect(open(st).count, 3, "C6：10 / 每次 4 → 最多 3 条")

    // C7 调高总数：恢复生成，只从当期开始，不补封顶期间
    var up = make(target: 3)
    generateHabitInstances(in: &up, now: plus(5), calendar: cal)
    T.expect(open(up).count, 3, "C7：准备：欠满 3 条")
    setProjectTargetCount(10, projectID: up.projects[0].id, now: plus(20), calendar: cal, in: &up)
    T.expect(open(up).count, 4, "C7：调高后只多当期一条")
    T.expect(open(up).last?.plannedDate, cal.startOfDay(for: plus(20)), "C7：多的是当期")

    // C8 已经超出的老数据：不再加，也不删用户的
    var old = make(target: 2)
    for n in 1...5 {
        old.tasks.append(TaskItem(title: "学音标", quadrant: .importantNotUrgent,
                                  plannedDate: cal.startOfDay(for: plus(n)),
                                  projectID: old.projects[0].id, isHabitInstance: true))
    }
    T.expect(generateHabitInstances(in: &old, now: plus(9), calendar: cal), 0, "C8：超出的老数据不再加")
    T.expect(open(old).count, 6, "C8：已有的一条不删")

    // C9 没有总数的习惯不封顶；每周同样封顶
    var free = make(target: nil)
    generateHabitInstances(in: &free, now: plus(43), calendar: cal)
    T.expect(open(free).count, 44, "C9：没有总数 → 欠的都留着")
    var wk = make(target: 2, cadence: .weekly)
    generateHabitInstances(in: &wk, now: plus(43), calendar: cal)
    T.expect(open(wk).count, 2, "C9：每周也封顶")

    // C10 别的项目的实例、非实例任务不占名额
    var two = make(target: 2)
    _ = createProject(title: "读书", cadence: .daily, targetCount: 50, now: d0, calendar: cal, in: &two)
    two.tasks.append(TaskItem(title: "手写", plannedDate: d0, projectID: two.projects[0].id))
    generateHabitInstances(in: &two, now: plus(9), calendar: cal)
    T.expect(open(two).filter { $0.projectID == two.projects[0].id }.count, 2, "C10：各算各的")
    T.expect(open(two).filter { $0.projectID == two.projects[1].id }.count, 10, "C10：另一个项目不受影响")
}

// —— 桌面小组件：请求收件箱、应用、快照 ——
do {
    var cal = Calendar(identifier: .gregorian)
    cal.firstWeekday = 2
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))!
    let today = cal.startOfDay(for: now)
    func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
    func task(_ title: String, _ q: Quadrant?, _ planned: Int = 0, done: Date? = nil) -> TaskItem {
        TaskItem(title: title, quadrant: q, plannedDate: day(planned), completedAt: done)
    }

    // W1 收件箱：目录不存在 → 空；提交后按点击顺序读回；读不懂的也列出来；删除后清空
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("widget-\(UUID().uuidString)")
    let inbox = WidgetInbox(dataDirectory: dir)
    T.expect(inbox.pending().count, 0, "W1：目录还没建时为空，不崩")
    try inbox.create(); try inbox.create()
    let r2 = WidgetToggleRequest(taskID: UUID(), done: true, at: now.addingTimeInterval(0.25))
    let r1 = WidgetToggleRequest(taskID: UUID(), done: false, at: now)
    try inbox.submit(r2); try inbox.submit(r1)
    T.expect(inbox.pending().map(\.request), [r1, r2], "W1：按点击时刻排序，内容一致（毫秒不丢）")
    try Data("坏的".utf8).write(to: inbox.directory.appendingPathComponent("zzz.json"))
    try Data("x".utf8).write(to: inbox.directory.appendingPathComponent("note.txt"))
    T.expect(inbox.pending().map(\.request), [r1, r2, nil], "W1：读不懂的请求为 nil；非 json 不理会")
    inbox.remove(inbox.pending().map(\.url))
    T.expect(inbox.pending().count, 0, "W1：处理完删掉")
    try FileManager.default.removeItem(at: dir)

    // W2 应用：目标状态、幂等、时刻、未知任务
    var db = Database(tasks: [task("a", .urgentImportant), task("b", nil, 0, done: now)])
    let a = db.tasks[0].id, b = db.tasks[1].id
    let clicked = now.addingTimeInterval(-30)
    let on = WidgetToggleRequest(taskID: a, done: true, at: clicked)
    T.expect(applyWidgetRequests([on], to: &db, now: now, calendar: cal), 1, "W2：打勾生效")
    T.expect(db.tasks[0].completedAt, Date?.some(clicked), "W2：完成时间是点下去那一刻")
    let before = db
    T.expect(applyWidgetRequests([on], to: &db, now: now, calendar: cal), 0, "W2：同一请求再来一次无效")
    T.expect(db == before, true, "W2：库不变（没有被切换回去）")
    T.expect(applyWidgetRequests([.init(taskID: UUID(), done: true, at: now)], to: &db, now: now, calendar: cal), 0,
             "W2：任务已删 → 跳过")
    applyWidgetRequests([.init(taskID: b, done: false, at: now)], to: &db, now: now, calendar: cal)
    T.expect(db.tasks[1].isDone, false, "W2：取消打勾")
    applyWidgetRequests([.init(taskID: b, done: true, at: now.addingTimeInterval(9999))], to: &db, now: now, calendar: cal)
    T.expect(db.tasks[1].completedAt, Date?.some(now), "W2：未来时刻按现在算")
    T.expect(applyWidgetRequests([.init(taskID: a, done: false, at: now), .init(taskID: a, done: true, at: now)],
                                 to: &db, now: now, calendar: cal), 2, "W2：连点按顺序应用")

    // W3 数量制项目：小组件打勾照样计数，再取消照样回滚
    var pdb = Database()
    _ = createProject(title: "学音标", cadence: .daily, targetCount: 21, now: now, calendar: cal, in: &pdb)
    let inst = pdb.tasks[0].id
    applyWidgetRequests([.init(taskID: inst, done: true, at: now)], to: &pdb, now: now, calendar: cal)
    T.expect(pdb.projects[0].doneCount, Int?.some(1), "W3：计数 +1")
    applyWidgetRequests([.init(taskID: inst, done: false, at: now)], to: &pdb, now: now, calendar: cal)
    T.expect(pdb.projects[0].doneCount, Int?.some(0), "W3：取消回滚")

    // W4 分组：顺序同面板，空组不出现，只有今天（含逾期），数字与菜单栏一致
    db = Database(tasks: [task("未归类", nil), task("逾期", .neither, -3), task("明天", .urgentImportant, 1),
                          task("甲", .importantNotUrgent), task("乙", .urgentImportant), task("丙", .urgentImportant),
                          task("早完成", .urgentImportant, 0, done: now.addingTimeInterval(-3600))])
    var s = widgetSnapshot(of: db, now: now, calendar: cal)
    T.expect(s.groups.map(\.title), ["紧急 · 重要", "重要 · 不紧急", "都不", "未归类"], "W4：分组顺序，空组不出现")
    T.expect(s.groups[0].rows.map(\.title), ["乙", "丙"], "W4：组内保持用户排的顺序；明天的、早完成的不出现")
    T.expect(s.unfinishedCount, db.unfinishedTodayCount(now: now, calendar: cal), "W4：总数与菜单栏一致")
    T.expect(s.groups.map(\.count).reduce(0, +), s.unfinishedCount, "W4：各组之和 = 总数")
    T.expect(s.nextChange, Date?.none, "W4：没有刚完成的 → 不需要提前刷新")

    // W5 刚完成的留 60 秒可以反悔，不计入数量；到点消失
    let done = now.addingTimeInterval(-20)
    db.tasks[4].completedAt = done
    s = widgetSnapshot(of: db, now: now, calendar: cal)
    T.expect(s.groups[0].rows.map(\.isDone), [true, false], "W5：刚完成的留在原位")
    T.expect(s.groups[0].count, 1, "W5：不计入未完成")
    T.expect(s.nextChange, Date?.some(done.addingTimeInterval(60)), "W5：到点刷新")
    s = widgetSnapshot(of: db, now: done.addingTimeInterval(60), calendar: cal)
    T.expect(s.groups[0].rows.map(\.title), ["丙"], "W5：60 秒后收起")
    var only = Database(tasks: [task("唯一", .neither, 0, done: done)])
    T.expect(widgetSnapshot(of: only, now: now, calendar: cal).groups.map(\.count), [0], "W5：组里只剩刚完成的也先留着")
    only.tasks[0].plannedDate = day(3)
    T.expect(widgetSnapshot(of: only, now: now, calendar: cal).groups.count, 0, "W5：计划在以后的，完成了也不冒出来")

    // W6 习惯欠账只占一行：显示最近一期 +「另欠 N 条」，数量仍是全部
    var hdb = Database()
    _ = createProject(title: "学音标", cadence: .daily, targetCount: 21, now: day(-3), calendar: cal, in: &hdb)
    generateHabitInstances(in: &hdb, now: now, calendar: cal)
    s = widgetSnapshot(of: hdb, now: now, calendar: cal)
    T.expect(s.groups[0].rows.count, 1, "W6：四条折成一行")
    T.expect(s.groups[0].count, 4, "W6：数量仍是 4")
    T.expect(s.groups[0].rows[0].id, hdb.tasks.last!.id, "W6：显示的是当期那条")
    T.expect(s.groups[0].rows[0].subtitle, String?.some("每天 · 0/21 · 另欠 3 条"), "W6：副行")
    T.expect(s.groups[0].rows[0].isOverdue, true, "W6：有欠账 → 橙色")
    toggleTaskCompletion(hdb.tasks.last!.id, in: &hdb, at: now, calendar: cal)
    s = widgetSnapshot(of: hdb, now: now, calendar: cal)
    T.expect(s.groups[0].rows.map(\.isDone), [false, true], "W6：勾掉当期后，下一条欠账顶上来，刚完成的还在")

    // W7 长期项目：只有在跑的；数量制 / 百分比；达标不算停滞
    hdb.projects.append(Project(title: "百分比", progress: 40))
    hdb.projects.append(Project(title: "归档的", isActive: false))
    hdb.projects.append(Project(title: "达标", lastProgressedAt: day(-90), targetCount: 3, doneCount: 3))
    hdb.projects.append(Project(title: "停滞", lastProgressedAt: day(-90)))
    s = widgetSnapshot(of: hdb, now: now, calendar: cal)
    T.expect(s.projects.map(\.title), ["学音标", "百分比", "停滞", "达标"], "W7：归档的不出现，达标的排最后，其余保持原顺序")
    T.expect(s.projects.map(\.label), ["1 / 21", "40%", "0%", "3 / 3"], "W7：进度文字")
    T.expect(s.projects.map(\.isReached), [false, false, false, true], "W7：达标")
    T.expect(s.projects.map(\.isStale), [false, false, true, false], "W7：停滞")
    let noTotal = Database(projects: [Project(title: "健身", cadence: .weekly), Project(title: "读书", cadence: .daily),
                                      Project(title: "写书", progress: 30, cadence: .irregular)])
    let np = widgetSnapshot(of: noTotal, now: now, calendar: cal).projects
    T.expect(np.map(\.label), ["每周", "每天", "30%"], "W7：没有总数的习惯写节奏，不写 0%；不定节奏仍写百分比")
    T.expect(np.map(\.fraction), [nil, nil, 0.3], "W7：没有总数的习惯不画进度条")

    // W8 裁剪：每组先保一行，再轮流加；没显示的记数
    db = Database(tasks: (1...5).map { task("甲\($0)", .urgentImportant) }
                  + (1...3).map { task("乙\($0)", .importantNotUrgent) } + [task("丙", nil)])
    s = widgetSnapshot(of: db, now: now, calendar: cal)
    let t4 = s.trimmed(rows: 4, projects: 0)
    T.expect(t4.groups.map { $0.rows.count }, [2, 1, 1], "W8：4 行 → 2/1/1")
    T.expect(t4.groups.map(\.hiddenCount), [3, 2, 0], "W8：没显示的条数")
    T.expect(t4.groups.map(\.count), [5, 3, 1], "W8：总数不变")
    T.expect(s.trimmed(rows: 99, projects: 9), s, "W8：放得下就原样")
    T.expect(s.trimmed(rows: 0, projects: 0).rowCount, 0, "W8：0 行不崩")
    let tp = widgetSnapshot(of: hdb, now: now, calendar: cal).trimmed(rows: 9, projects: 3)
    T.expect(tp.projects.count, 3, "W8：项目裁到 3 个")
    T.expect(tp.hiddenProjectCount, 1, "W8：还有 1 个没显示")
}

T.report()
