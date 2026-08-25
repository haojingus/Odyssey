// 角色帧数据模型。对应 docs/02-实现规格书.md §7.1。
//
// 注意「动画帧 ≠ 逻辑帧」（§4.1）：一张图持续 hold 个逻辑帧。
// 本文件的 FrameData 描述"一张图"，ActionData.imageIndex(atLogicFrame:) 做两者的换算。

public struct FrameData: Codable, Equatable, Sendable {
    public var img: String
    public var hold: Int

    // 以下均可选；有 hit 的帧即 active 帧（§7.1）
    public var hit: [Box]?
    public var grabBox: Box?
    public var hurt: [Box]?          // 帧级覆盖动作级（倒地需改扁平框）
    public var dmg: Int?
    public var hitstop: Int?
    public var hitstun: Int?
    public var launch: Bool?
    public var knock: Knock?
    public var newHitId: Bool?
    public var invincible: Bool?
    public var superArmor: Bool?
    public var fx: String?
    public var sfx: [String]?

    public var isActive: Bool { !(hit?.isEmpty ?? true) }
}

public struct ActionData: Codable, Equatable, Sendable {
    public var loop: Bool
    public var frames: [FrameData]
    public var hurt: [Box]?
    public var cancelFrom: Int?
    public var cancelInto: [String]?
    /// 与 frames 等长；每张图期间**每逻辑帧**的横向位移（§7.1）
    public var move: [Double]?

    /// 本动作的总逻辑帧数 = Σ hold
    public var totalLogicFrames: Int { frames.reduce(0) { $0 + $1.hold } }

    /// 逻辑帧（1-based）→ 图序号（0-based）。超出末尾时：循环动作取模，非循环动作钳到末帧。
    public func imageIndex(atLogicFrame f: Int) -> Int {
        let total = totalLogicFrames
        guard total > 0, !frames.isEmpty else { return 0 }
        var t = max(1, f)
        if t > total {
            if loop { t = (t - 1) % total + 1 } else { return frames.count - 1 }
        }
        var acc = 0
        for (i, fr) in frames.enumerated() {
            acc += fr.hold
            if t <= acc { return i }
        }
        return frames.count - 1
    }

    public func frame(atLogicFrame f: Int) -> FrameData {
        frames[imageIndex(atLogicFrame: f)]
    }

    /// 该逻辑帧生效的受击框：帧级优先，否则动作级
    public func hurtBoxes(atLogicFrame f: Int) -> [Box] {
        frame(atLogicFrame: f).hurt ?? hurt ?? []
    }

    /// 该逻辑帧是否可被取消进入 target（§4.3）
    public func canCancel(atLogicFrame f: Int, into target: String) -> Bool {
        guard let from = cancelFrom, f >= from else { return false }
        return cancelInto?.contains(target) ?? false
    }
}

/// 敌人 AI 配置（§7.2）。可玩角色没有这一段。
public struct AIConfig: Codable, Equatable, Sendable {
    public var type: String
    /// 无令牌时保持的环绕距离区间（§8.2）
    public var orbitMin: Double
    public var orbitMax: Double
    public var approachSpeed: Double
    public var attackRange: Double
    /// 释放令牌后的随机冷却区间，逻辑帧（§8.1）
    public var cooldownMin: Int
    public var cooldownMax: Int
    /// 0…1，越高越主动申请令牌
    public var aggression: Double
    /// 佯攻概率（§8.2）——压迫感的重要来源，且不产生实际伤害
    public var feintChance: Double
    public var attacks: [AIAttack]

    public struct AIAttack: Codable, Equatable, Sendable {
        public var action: String
        public var weight: Double
        public var minRange: Double
        public var maxRange: Double
    }

    /// 在给定距离下可用的攻击（按权重）
    public func attacks(atRange r: Double) -> [AIAttack] {
        attacks.filter { r >= $0.minRange && r <= $0.maxRange }
    }
}

public struct CharacterMeta: Codable, Equatable, Sendable {
    public var id: String
    public var canvas: CanvasInfo
    public var height: Int
    public var depthRadius: Int
    public var actions: [String: ActionData]

    // 运动学：唯一真相源（裁决 2026-08-25）。**必填** —— 缺字段应在加载期失败，
    // 而不是悄悄用一个默认值，那样错误会拖到调手感时才暴露。
    public var hp: Int
    public var walkSpeed: Double
    public var dashSpeed: Double
    public var jumpV0: Double
    public var specialCost: Int
    public var arrowMax: Int
    public var unthrowable: Bool
    /// 仅敌人有；可玩角色为 nil
    public var ai: AIConfig?

    public var isEnemy: Bool { ai != nil }

    public func action(_ name: String) -> ActionData? { actions[name] }

    /// 跳跃峰高 = v0² / 2g（§3.4 的解析解，用于校验离散积分是否偏离）
    public func peakHeight(gravity g: Double) -> Double { jumpV0 * jumpV0 / (2 * g) }
    /// 总滞空逻辑帧数 ≈ 2 · v0 / g
    public func airborneFrames(gravity g: Double) -> Double { 2 * jumpV0 / g }
}
