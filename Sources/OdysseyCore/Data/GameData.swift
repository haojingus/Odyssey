import Foundation

// 数据加载与热重载。对应 docs/02-实现规格书.md §7 与 M0-3。
//
// 硬约束：本文件只用 Foundation，不得引入任何 Apple 专有框架。
// 热重载用轮询 mtime 实现（跨平台），而非 DispatchSource——后者是 Apple 专有的。

public enum DataError: Error, CustomStringConvertible {
    case missing(String)
    case decode(String, Error)
    public var description: String {
        switch self {
        case .missing(let p):        return "找不到数据文件: \(p)"
        case .decode(let p, let e):  return "解析失败 \(p): \(e)"
        }
    }
}

/// 一次加载的全部战斗数据快照。值语义 —— 热重载时整体替换，不做原地修改。
public struct GameDataSnapshot: Sendable {
    public var constants: Constants
    public var characters: [String: CharacterMeta]
    public var stages: [String: StageData]

    public func character(_ id: String) -> CharacterMeta? { characters[id] }
    public func stage(_ id: String) -> StageData? { stages[id] }

    /// 角色运动学：唯一来源是 meta.json（裁决 2026-08-25）。
}

public final class GameData {
    public private(set) var snapshot: GameDataSnapshot
    public let root: URL
    private var stamps: [String: Date] = [:]
    /// 热重载成功后的回调（用于通知上层刷新引用，但不重置战斗状态）
    public var onReload: ((GameDataSnapshot) -> Void)?

    public init(root: URL) throws {
        self.root = root
        (self.snapshot, self.stamps) = try Self.loadAll(root: root)
    }

    /// 无条件重新加载。解析失败时**保留旧快照**并抛出——半个坏文件不该让运行中的战斗崩掉。
    @discardableResult
    public func reload() throws -> Bool {
        let (snap, st) = try Self.loadAll(root: root)
        snapshot = snap; stamps = st
        onReload?(snap)
        return true
    }

    /// 轮询：任一文件 mtime 变化则重载。返回是否真的重载了。
    @discardableResult
    public func reloadIfChanged() -> Bool {
        let now = Self.stampAll(root: root)
        guard now != stamps else { return false }
        do { return try reload() }
        catch {
            stamps = now          // 坏文件不重复报错，等下次改动
            return false
        }
    }

    // MARK: - 加载

    private static func configDir(_ root: URL) -> URL {
        root.appendingPathComponent("assets/config")
    }

    private static func jsonFiles(root: URL) -> [URL] {
        let cfg = configDir(root)
        let fm = FileManager.default
        var out: [URL] = []
        for name in ["constants.json"] { out.append(cfg.appendingPathComponent(name)) }
        for dir in [cfg, cfg.appendingPathComponent("stages")] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            out += items.filter { $0.pathExtension == "json" && $0.lastPathComponent != "constants.json" }
        }
        return out.sorted { $0.path < $1.path }
    }

    private static func stampAll(root: URL) -> [String: Date] {
        var s: [String: Date] = [:]
        for u in jsonFiles(root: root) {
            let attrs = try? FileManager.default.attributesOfItem(atPath: u.path)
            s[u.lastPathComponent] = (attrs?[.modificationDate] as? Date) ?? .distantPast
        }
        return s
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw DataError.missing(url.path)
        }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw DataError.decode(url.lastPathComponent, error) }
    }

    private static func loadAll(root: URL) throws -> (GameDataSnapshot, [String: Date]) {
        let cfg = configDir(root)
        let constants = try decode(Constants.self, cfg.appendingPathComponent("constants.json"))

        var chars: [String: CharacterMeta] = [:]
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: cfg, includingPropertiesForKeys: nil)) ?? [] {
            guard u.pathExtension == "json", u.lastPathComponent != "constants.json" else { continue }
            let m = try decode(CharacterMeta.self, u)
            chars[m.id] = m
        }

        var stages: [String: StageData] = [:]
        let stageDir = cfg.appendingPathComponent("stages")
        for u in (try? fm.contentsOfDirectory(at: stageDir, includingPropertiesForKeys: nil)) ?? [] {
            guard u.pathExtension == "json" else { continue }
            let s = try decode(StageData.self, u)
            stages[s.id] = s
        }

        return (GameDataSnapshot(constants: constants, characters: chars, stages: stages),
                stampAll(root: root))
    }
}

// MARK: - 规格问题
//
// #1  已裁决（2026-08-25）：角色运动学只留 meta.json，已从 constants.json 移除，
//     且在 CharacterMeta 中为必填字段。规格 §3.4 已降格为「初值参考」。
//
// #2  §7.2 的 enemy.json 尚无实例。占位素材产出的 trojan.json 只有 meta 部分，
//     没有 ai 段（orbitMin/orbitMax/cooldown/attacks 等）。M1-3 令牌 AI 开工前需要补。
