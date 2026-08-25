// 指令解析。对应 docs/02-实现规格书.md §5.2。
//
// 解析每帧重新读取环形缓冲，不缓存解析结果 —— 这样阈值（死区、双击窗口、蓄力档位）
// 可以热调而不需要重放输入。唯一的例外是蓄力计数，见文件末尾「规格问题 #10」。

public enum Command: Equatable, Sendable {
    case move(x: Double, y: Double)
    case dash(direction: Int)
    case attack
    /// 贴身时普攻自动替换为抓取（§5.2：不需要独立输入）
    case grab
    case chargeStart
    /// tier 1/2/3 对应 CHARGE_T1/T2/T3
    case chargeRelease(tier: Int)
    case jump
    case parry
    case special
    case ranged
}

/// 解析所需的外部上下文。由战斗层每帧提供。
public struct InputContext: Equatable, Sendable {
    /// 身前一个身位内是否有可抓目标（且未处于霸体）
    public var hasGrabTarget: Bool
    /// HP 是否够发必杀
    public var canSpecial: Bool
    public var facing: Int

    public init(hasGrabTarget: Bool = false, canSpecial: Bool = true, facing: Int = 1) {
        self.hasGrabTarget = hasGrabTarget; self.canSpecial = canSpecial; self.facing = facing
    }
}

public struct InputParser: Equatable, Sendable {

    /// 摇杆死区（§5.2）
    public static let deadzone: Double = 0.2
    /// 冲刺双击的方向阈值（§5.2）
    public static let dashThreshold: Double = 0.6

    public private(set) var buffer: InputBuffer
    /// 攻击键已按住的逻辑帧数。CHARGE_T3=60 超出 20 帧缓冲，只能单独计数（规格问题 #10）
    public private(set) var chargeFrames: Int = 0
    private var chargeAnnounced = false

    public init(capacity: Int = 20) { buffer = InputBuffer(capacity: capacity) }

    /// 喂入一帧原始输入，返回本帧解析出的全部指令。
    public mutating func feed(_ s: InputState, constants: Constants,
                              context: InputContext = InputContext()) -> [Command] {
        buffer.push(s)
        let cur = s
        let prev = buffer[ago: 1] ?? .neutral
        var out: [Command] = []

        // 移动（死区 0.2）
        if abs(cur.dirX) > Self.deadzone || abs(cur.dirY) > Self.deadzone {
            out.append(.move(x: cur.dirX, y: cur.dirY))
        }

        // 冲刺：同方向双击，中间须回中
        if let dir = detectDash(window: constants.DOUBLE_TAP_WINDOW) {
            out.append(.dash(direction: dir))
        }

        // 普攻 / 抓取：贴身时自动替换，不要求额外输入
        if cur.attack && !prev.attack {
            out.append(context.hasGrabTarget ? .grab : .attack)
        }

        // 蓄力
        if cur.attack {
            chargeFrames += 1
            if chargeFrames >= constants.CHARGE_T1 && !chargeAnnounced {
                out.append(.chargeStart); chargeAnnounced = true
            }
        } else {
            if prev.attack && chargeFrames >= constants.CHARGE_T1 {
                out.append(.chargeRelease(tier: Self.tier(forHeldFrames: chargeFrames,
                                                          constants: constants)))
            }
            chargeFrames = 0; chargeAnnounced = false
        }

        if cur.jump    && !prev.jump                        { out.append(.jump) }
        if cur.parry   && !prev.parry                       { out.append(.parry) }
        if cur.special && !prev.special && context.canSpecial { out.append(.special) }
        if cur.ranged  && !prev.ranged                      { out.append(.ranged) }

        return out
    }

    public mutating func reset() {
        buffer.clear(); chargeFrames = 0; chargeAnnounced = false
    }

    // MARK: - 子解析

    /// 蓄力档位：>= T3 为 3 档，>= T2 为 2 档，否则 1 档
    public static func tier(forHeldFrames n: Int, constants: Constants) -> Int {
        if n >= constants.CHARGE_T3 { return 3 }
        if n >= constants.CHARGE_T2 { return 2 }
        return 1
    }

    /// 同方向双击检测：本帧刚越过阈值，且窗口内曾「回中 → 同向越过阈值」。
    /// 两次点击相距不得超过 window 帧。
    private func detectDash(window: Int) -> Int? {
        guard let cur = buffer[ago: 0], let prev = buffer[ago: 1] else { return nil }
        guard abs(cur.dirX) > Self.dashThreshold,
              abs(prev.dirX) <= Self.dashThreshold else { return nil }
        let dir = cur.dirX > 0 ? 1 : -1

        var sawCenter = false
        for n in 1...window {
            guard let s = buffer[ago: n] else { return nil }
            if !sawCenter {
                if abs(s.dirX) < Self.deadzone { sawCenter = true }
            } else if abs(s.dirX) > Self.dashThreshold,
                      (s.dirX > 0 ? 1 : -1) == dir {
                return dir
            }
        }
        return nil
    }

    /// 投技方向（§5.2）：grab 状态下按摇杆横向相对朝向决定。
    public static func throwDirection(dirX: Double, facing: Int) -> CharacterState {
        guard abs(dirX) > deadzone else { return .throwD }
        return (dirX > 0 ? 1 : -1) == facing ? .throwF : .throwB
    }
}

// MARK: - 规格问题（M0-5 发现）
//
// #10 §3.3 定 INPUT_BUFFER_LEN = 20，但 §5.2 的蓄力三档阈值是 18 / 36 / 60 帧。
//     满蓄需要 60 帧的按键历史，20 帧的缓冲根本装不下，
//     所以「解析完全无状态、只读缓冲」这条在蓄力上做不到。
//     本实现保留一个独立的 chargeFrames 计数器（唯一的解析期状态）。
//     两种解法二选一：把缓冲加长到 ≥ 61，或在规格里承认蓄力用独立计数。
//     建议后者 —— 为一个功能把缓冲放大三倍不划算，且双击/预输入只需 12 / 6 帧。
//
// #11 §5.2 的抓取规则依赖「身前一个身位内有可抓目标且未处于霸体」，
//     这要求输入层能查询世界状态。本实现把它抽成 InputContext.hasGrabTarget，
//     由战斗层每帧填入，输入层保持零世界依赖。若规格另有安排需调整。
