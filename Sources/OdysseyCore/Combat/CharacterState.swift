// 角色状态集与打断优先级。对应 docs/02-实现规格书.md §4.1 / §4.2。
//
// rawValue 即美术规格 §3.3 的 actionId —— 状态与动画组一一对应，
// 少数纯逻辑状态没有动画，见 hasAnimation。

public enum CharacterState: String, CaseIterable, Sendable {
    case idle, walk, dash
    case atk1, atk2, atk3
    case chargeHold = "chargehold"
    case chargeRel  = "chargerel"
    case dashAtk    = "dashatk"
    case jumpAtk    = "jumpatk"
    case ranged
    case jumpUp     = "jumpup"
    case jumpTop    = "jumptop"
    case jumpFall   = "jumpfall"
    case jumpLand   = "jumpland"
    case hurt, launch, air, bounce, down, standup
    case grab
    case throwF = "throwf"
    case throwB = "throwb"
    case throwD = "throwd"
    case grabbed, thrown
    case parry
    case parrySuccess = "parrysuccess"
    case special, death, victory
    // 纯逻辑状态（§4.1 末三行），无动画
    case spawn, frozen, pigged

    /// 可打断性（§4.1「可被打断」列）
    public enum Interruptibility: Sendable {
        case any        // 任意状态都能打断
        case hitOnly    // 仅受击可打断
        case none       // 不可打断
    }

    public var interruptibility: Interruptibility {
        switch self {
        case .idle, .walk, .dash:                       return .any
        case .chargeHold:                               return .hitOnly
        case .atk1, .atk2, .atk3, .chargeRel,
             .dashAtk, .jumpAtk, .ranged,
             .jumpUp, .jumpTop, .jumpFall, .jumpLand,
             .grab, .hurt, .launch, .air, .bounce, .down,
             .pigged:                                   return .hitOnly
        case .throwF, .throwB, .throwD, .grabbed, .thrown,
             .parry, .parrySuccess, .standup,
             .special, .death, .spawn, .frozen, .victory: return .none
        }
    }

    /// 打断优先级（§4.2）。数值越大越高，低不得打断高。
    public var priority: Int {
        switch self {
        case .idle, .walk:                                          return 0
        case .dash, .chargeHold:                                    return 1
        case .atk1, .atk2, .atk3, .chargeRel, .dashAtk, .jumpAtk, .ranged,
             .jumpUp, .jumpTop, .jumpFall, .jumpLand:               return 2
        case .grab, .throwF, .throwB, .throwD, .grabbed, .thrown:   return 3
        case .hurt, .launch, .air, .bounce, .down, .pigged:         return 4
        case .standup, .parrySuccess, .parry:                       return 5
        case .special:                                              return 6
        case .death, .frozen, .spawn, .victory:                     return 7
        }
    }

    /// 动作播完后自动转向的状态（§4.1「结束后转向」列）。nil = 不自动结束。
    public var onEnd: CharacterState? {
        switch self {
        case .idle, .walk, .dash, .chargeHold, .air, .down,
             .grabbed, .thrown, .death, .frozen, .pigged:   return nil
        case .atk1, .atk2, .atk3, .chargeRel, .dashAtk, .ranged,
             .throwF, .throwB, .throwD, .parry, .parrySuccess,
             .special, .standup, .hurt, .jumpLand,
             .spawn, .victory:                              return .idle
        case .jumpAtk:                                      return .jumpFall
        case .launch:                                       return .air
        case .bounce:                                       return .down
        case .jumpUp, .jumpTop, .jumpFall:                  return nil   // 由 z/vz 驱动
        case .grab:                                         return nil   // 由超时驱动
        }
    }

    /// 受击类状态（用于判断「仅受击可打断」）
    public var isHurtState: Bool {
        switch self {
        case .hurt, .launch, .air, .bounce, .down, .grabbed, .thrown: return true
        default: return false
        }
    }

    /// 是否为跳跃链中的状态
    public var isAirborneChain: Bool {
        switch self {
        case .jumpUp, .jumpTop, .jumpFall, .jumpAtk: return true
        default: return false
        }
    }

    /// 状态自身的「出口」——不是被打断，而是该状态本来就该这样离开。
    /// 例：chargeHold 松手进入 chargeRel（§4.1「可被打断：受击 / **松手**」）。
    /// 出口转换不受可打断性约束。
    public var naturalExit: CharacterState? {
        switch self {
        case .chargeHold: return .chargeRel
        case .parry:      return .parrySuccess     // 防反成功（由判定层触发）
        default:          return nil
        }
    }

    /// 状态本身是否自带无敌帧。§4.1：standup「不可（含无敌帧）」。
    /// special 的无敌是「起手至判定结束」，属逐帧信息，须由 meta.json 的 invincible 标注。
    public var impliesInvincible: Bool { self == .standup }

    /// 是否有对应的动画组。纯逻辑状态没有。
    public var hasAnimation: Bool {
        switch self {
        case .spawn, .frozen, .pigged: return false
        default: return true
        }
    }
}
