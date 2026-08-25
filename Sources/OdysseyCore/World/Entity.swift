// 世界实体与三轴坐标。对应 docs/02-实现规格书.md §3.1。
//
//   x  世界横坐标，向右为正
//   y  地面纵深，向屏幕内为正 —— 参与渲染排序与命中判定
//   z  离地高度，向上为正 —— **不**参与排序与纵深判定
//
// 只做 x/y 的实现会在加入跳跃时渲染层级与命中判定全线崩塌，故三轴从一开始就分开。

public enum Team: String, Codable, Sendable { case player, enemy, neutral }

/// 纵深带的一个瞬时取值（band 切换过程中会是插值结果）
public struct DepthRange: Equatable, Sendable {
    public var min: Double
    public var max: Double
    public init(min: Double, max: Double) { self.min = min; self.max = max }
    public init(_ b: DepthBand) { self.min = Double(b.depthMin); self.max = Double(b.depthMax) }
    public func lerp(to o: DepthRange, _ t: Double) -> DepthRange {
        DepthRange(min: min + (o.min - min) * t, max: max + (o.max - max) * t)
    }
}

/// 纵深带切换的线性插值器（§7.3：切换时插值 30 帧，避免角色被瞬间弹开）
public struct BandLerp: Equatable, Sendable {
    public private(set) var current: DepthRange?
    private var from = DepthRange(min: 0, max: 0)
    private var to   = DepthRange(min: 0, max: 0)
    private var remaining = 0
    private var total = 0

    /// 推进一帧并返回本帧生效的纵深范围
    public mutating func step(target: DepthRange, frames: Int) -> DepthRange {
        guard let cur = current else {              // 首次：直接就位，不插值
            current = target; from = target; to = target; return target
        }
        if target != to {                           // 目标变了：从当前实际值开始新一段插值
            from = cur; to = target; remaining = frames; total = frames
        }
        if remaining > 0 {
            remaining -= 1
            let t = total == 0 ? 1 : Double(total - remaining) / Double(total)
            current = from.lerp(to: to, t)
        } else {
            current = to
        }
        return current!
    }
}

public struct Entity: Identifiable, Equatable, Sendable {
    public var id: Int
    public var team: Team = .enemy

    public var x: Double = 0
    public var y: Double = 0
    public var z: Double = 0
    public var vz: Double = 0

    /// 本帧的自主位移（由状态机的 move 字段与移动指令产生），单位 px/帧
    public var moveX: Double = 0
    public var moveY: Double = 0
    /// 击退速度，每帧乘算衰减（§3.3 KNOCK_DECAY）
    public var knockVX: Double = 0

    public var facing: Int = 1
    public var depthRadius: Double = 14
    /// 倒地与被抓状态不参与互推（§9.2）
    public var pushable: Bool = true
    /// 顿帧中的实体跳过位移与状态推进（§2.1 步骤 3）
    public var hitstop: Int = 0

    public var band = BandLerp()

    // ── 战斗状态（§6）──
    public var hp: Int = 100
    public var maxHP: Int = 100
    /// 受击白闪剩余帧（§2.3：与顿帧等长但独立计时，不被顿帧冻结）
    public var flash: Int = 0
    /// BOSS 默认开启，不能被 grab 成立（§6.4）
    public var unthrowable: Bool = false

    /// §6.2 命中去重：每次进入连续 active 帧序列分配一个新 id
    public var attackInstanceID: Int = 0
    /// 本次攻击已命中过的目标
    public var hitTargets: Set<Int> = []
    /// 上一帧是否处于 active（用于检测 active 序列的进入沿）
    public var wasActive: Bool = false

    public var isAlive: Bool { hp > 0 }

    public init(id: Int, team: Team = .enemy, x: Double = 0, y: Double = 0,
                depthRadius: Double = 14, facing: Int = 1, hp: Int = 100,
                unthrowable: Bool = false) {
        self.id = id; self.team = team; self.x = x; self.y = y
        self.depthRadius = depthRadius; self.facing = facing
        self.hp = hp; self.maxHP = hp; self.unthrowable = unthrowable
    }

    /// 按角色数据建实体，运动学与 HP 都取自 meta.json（唯一真相源）
    public init(id: Int, team: Team, meta: CharacterMeta, x: Double, y: Double, facing: Int = 1) {
        self.init(id: id, team: team, x: x, y: y,
                  depthRadius: Double(meta.depthRadius), facing: facing,
                  hp: meta.hp, unthrowable: meta.unthrowable)
    }

    public var isGrounded: Bool { z <= 0 }
    /// 渲染排序键：y 越大越靠后越先绘制（§3.1）
    public var renderOrder: Double { -y }
    /// 屏幕纵坐标（§3.1）。groundBaseY 来自常量表。
    public func screenY(groundBaseY: Double) -> Double { groundBaseY + y + z }
}
