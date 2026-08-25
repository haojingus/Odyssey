// 角色状态机。对应 docs/02-实现规格书.md §4。
//
// 转换判定的优先次序（见文件末尾「规格问题 #6」对 §4.1 与 §4.2 冲突的处理）：
//   1. forced 且目标优先级不低于当前 —— 受击、剧情锁定、死亡
//   2. 当前状态「任意可打断」
//   3. 取消窗口已开启且目标在 cancelInto 白名单内
//   4. 当前状态「仅受击可打断」且目标确实是受击类
// 其余一律拒绝；被拒的请求进入预输入缓冲（§4.3）。

public struct StateContext: Equatable, Sendable {
    public var isGrounded: Bool
    public var vz: Double
    public init(isGrounded: Bool = true, vz: Double = 0) {
        self.isGrounded = isGrounded; self.vz = vz
    }
}

public struct StateMachine: Equatable, Sendable {

    public private(set) var state: CharacterState
    /// 当前状态内的逻辑帧号，1-based（进入状态的那一帧即为 1）
    public private(set) var frame: Int = 1
    /// 预输入槽。只存**一个**意图，新输入覆盖旧的（§4.3）
    public private(set) var buffered: CharacterState?
    public private(set) var bufferAge: Int = 0
    /// 上一次 tick 是否发生了状态迁移（供渲染层判断是否需要重置动画）
    public private(set) var justChanged: Bool = false

    public init(state: CharacterState = .idle) { self.state = state }

    // MARK: - 查询

    public func action(in meta: CharacterMeta) -> ActionData? {
        meta.action(state.rawValue)
    }

    /// 当前状态的总逻辑帧数；无动画的纯逻辑状态返回 nil（不会自动结束）
    public func duration(in meta: CharacterMeta) -> Int? {
        guard state.hasAnimation, let a = action(in: meta) else { return nil }
        return a.loop ? nil : a.totalLogicFrames
    }

    /// 取消窗口是否对 target 开启（§4.3）
    public func cancelOpen(into target: CharacterState, meta: CharacterMeta) -> Bool {
        guard let a = action(in: meta) else { return false }
        return a.canCancel(atLogicFrame: frame, into: target.rawValue)
    }

    public func canTransition(to target: CharacterState,
                              meta: CharacterMeta, forced: Bool) -> Bool {
        guard target != state else { return false }
        if forced { return target.priority >= state.priority }
        // 状态自身的出口不受可打断性约束（chargeHold 松手、parry 成功）
        if state.naturalExit == target { return true }
        switch state.interruptibility {
        case .any:   return true
        case .hitOnly:
            if cancelOpen(into: target, meta: meta) { return true }
            return target.isHurtState
        case .none:  return cancelOpen(into: target, meta: meta)
        }
    }

    // MARK: - 迁移

    private mutating func enter(_ s: CharacterState) {
        state = s; frame = 1; justChanged = true
        buffered = nil; bufferAge = 0
    }

    /// 请求切换状态。成功返回 true；被拒时按 §4.3 存入预输入缓冲并返回 false。
    /// forced 用于受击结算、剧情锁定与死亡 —— 它绕过可打断性，但仍受优先级约束。
    @discardableResult
    public mutating func request(_ target: CharacterState, meta: CharacterMeta,
                                 constants: Constants, forced: Bool = false) -> Bool {
        if canTransition(to: target, meta: meta, forced: forced) {
            enter(target); return true
        }
        if !forced && target != state {
            buffered = target; bufferAge = 0      // 新输入覆盖旧的
        }
        return false
    }

    /// 强制迁移，不做任何检查。仅供剧情演出与调试使用。
    public mutating func force(_ target: CharacterState) { enter(target) }

    // MARK: - 每帧推进（§2.1 步骤 4）

    public mutating func tick(meta: CharacterMeta, constants: Constants, context: StateContext) {
        justChanged = false
        frame += 1

        // 1) 预输入老化与兑现
        if buffered != nil {
            bufferAge += 1
            if bufferAge > constants.MOVE_BUFFER_WINDOW {
                buffered = nil; bufferAge = 0
            } else if let b = buffered, canTransition(to: b, meta: meta, forced: false) {
                enter(b); return
            }
        }

        // 2) 跳跃链由 z / vz 驱动（§4.1）
        //
        // 「落地」必须同时满足 z<=0 **且 vz<=0**：起跳的那一帧 z 还是 0 但 vz 向上，
        // 只看 z 会把起跳误判成落地，角色刚跳就被打回 jumpLand。
        let landed = context.isGrounded && context.vz <= 0
        if state.isAirborneChain {
            if landed { enter(.jumpLand); return }               // 落地优先于一切链内迁移
            if state == .jumpUp,  context.vz <= 0 { enter(.jumpTop);  return }
            if state == .jumpTop, context.vz <  0 { enter(.jumpFall); return }
        }

        // 2b) 受击浮空链同样由落地驱动（§4.1：launch → air → bounce → down；
        //     thrown 落地 → bounce）。缺这一条会让角色被击飞后永久卡在 air。
        if state == .air || state == .thrown, landed { enter(.bounce); return }

        // 3) 计时驱动的状态
        if state == .down, frame > constants.DOWN_FRAMES { enter(.standup); return }
        if state == .grab, frame > constants.GRAB_TIMEOUT { enter(.throwD); return }

        // 4) 动作播完 → onEnd
        //
        // 注意：**不钳制 frame**。frame 是状态帧，必须单调递增，否则
        // grab 的 3 秒超时、down 的停留计时这类「动画早已播完、逻辑仍在计数」
        // 的状态会永久卡死。画面停在末帧由 ActionData.imageIndex 负责
        //（非循环动作超出末尾自动钳到末帧），两者职责分离。
        if let dur = duration(in: meta), frame > dur, let next = state.onEnd {
            enter(next)
        }
    }
}

// MARK: - 规格问题（M0-4 发现）
//
// #6  §4.1 的「可被打断」列与 §4.2 的优先级表会互相矛盾。
//     例：atk1 标注「仅受击」可打断，但 special 的优先级 6 高于 atk1 的 2。
//     按 §4.2 字面读，special 能打断 atk1；按 §4.1 读则不能。
//     本实现取 **§4.1 为准**（可打断性是主闸门，优先级只在 forced 路径上生效），
//     理由是格斗游戏惯例：普攻不能凭空取消成必杀，必须走取消窗口。
//     若判定有误，改动点只在 canTransition 一处。**需要裁决。**
//
// #7  §4.1 列出 parrySuccess 状态，但美术规格 §3.3 的 actionId 枚举里没有它，
//     占位素材也没产出该动作组。目前它会退化为「无动画状态」而永不自动结束。
//     解法二选一：给 parrySuccess 单独出动画组，或让它复用 parry 的末几帧。
//
// #8  §4.1 说 down「停留 N 帧 → standup」，但 N 没有定义。
//     暂取 DOWN_FRAMES = 40（0.67 秒），已加入 constants.json 并标注为新增。
//     这个值直接影响被击倒后的节奏感，须在 M1 调手感时确定。
