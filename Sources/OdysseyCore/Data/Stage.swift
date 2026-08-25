// 关卡定义。对应 docs/02-实现规格书.md §7.3 与 docs/03-第1章详细设计.md §2.2。

public struct DepthBand: Codable, Equatable, Sendable {
    public var fromX: Int
    public var depthMin: Int
    public var depthMax: Int
}

public struct SpawnEntry: Codable, Equatable, Sendable {
    public var id: String
    public var x: Int
    public var y: Int
    public var delay: Int
    /// 逐个体覆盖 enemy.json 的 ai.aggression（第 1 章新增字段）
    public var aggression: Double?
}

public struct Wave: Codable, Equatable, Sendable {
    public var spawn: [SpawnEntry]
}

public struct Pickup: Codable, Equatable, Sendable {
    public var id: String
    public var x: Int
    public var y: Int
}

public struct Gate: Codable, Equatable, Sendable {
    public var x: Int
    public var waves: [Wave]
    /// 逐门覆盖关卡级 tokenBudget（第 1 章新增字段）
    public var tokenBudget: Int?
    public var boss: Bool?
    public var pickups: [Pickup]?

    public var totalEnemies: Int { waves.reduce(0) { $0 + $1.spawn.count } }
}

public struct StageLayer: Codable, Equatable, Sendable {
    public var img: String
    public var parallax: Double
}

public struct StageData: Codable, Equatable, Sendable {
    public var id: String
    public var width: Int
    public var tokenBudget: Int
    public var bands: [DepthBand]
    public var gates: [Gate]
    public var layers: [StageLayer]

    /// 取最后一个 fromX ≤ x 的纵深带（§7.3）。bands 按 fromX 升序。
    public func band(atX x: Double) -> DepthBand {
        var result = bands[0]
        for b in bands where Double(b.fromX) <= x { result = b }
        return result
    }

    /// 玩家位于 x 时生效的令牌上限：门内用门的，否则用关卡级
    public func tokenBudget(atGate gate: Gate?) -> Int { gate?.tokenBudget ?? tokenBudget }

    /// 校验数据自洽性，返回问题列表（空 = 通过）
    public func validate() -> [String] {
        var errs: [String] = []
        if bands.isEmpty { errs.append("bands 为空") }
        if bands.first?.fromX != 0 { errs.append("bands 首段 fromX 必须为 0") }
        if bands != bands.sorted(by: { $0.fromX < $1.fromX }) { errs.append("bands 未按 fromX 升序") }
        if gates != gates.sorted(by: { $0.x < $1.x }) { errs.append("gates 未按 x 升序") }
        for b in bands where b.depthMin >= b.depthMax {
            errs.append("band@\(b.fromX) depthMin >= depthMax")
        }
        for g in gates {
            if g.x > width { errs.append("gate@\(g.x) 超出关卡宽度 \(width)") }
            if g.waves.isEmpty { errs.append("gate@\(g.x) 无波次") }
        }
        return errs
    }
}
