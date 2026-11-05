import Foundation

public enum T {
    nonisolated(unsafe) static var failures: [String] = []
    nonisolated(unsafe) static var passed = 0

    public static func expect<V: Equatable>(_ actual: V, _ expected: V, _ what: String,
                                            file: String = #fileID, line: Int = #line) {
        if actual == expected { passed += 1 }
        else { failures.append("  ✘ \(what)\n      期望 \(expected)，实际 \(actual)  (\(file):\(line))") }
    }

    public static func report() -> Never {
        if failures.isEmpty {
            print("✓ \(passed) 项断言全部通过"); exit(0)
        }
        print("✘ \(failures.count) 项失败 / \(passed + failures.count) 项：")
        failures.forEach { print($0) }
        exit(1)
    }
}
