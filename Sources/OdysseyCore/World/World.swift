// 世界推进：位移与边界钳制。对应 docs/02-实现规格书.md §2.1 步骤 5–6 与 §9.2。
//
// 钳制顺序在 §2.1 中被明确固定为：视口边界 → 纵深带 → 卷轴门 → 角色互推。
// 本实现严格照此执行，未作任何"优化"。由此暴露的问题见文件末尾「规格问题 #4」。

public struct Viewport: Equatable, Sendable {
    /// 视口左沿的世界坐标
    public var left: Double
    public var width: Double
    public init(left: Double, width: Double) { self.left = left; self.width = width }
    public var right: Double { left + width }
}

public final class World {
    public var entities: [Entity]
    public let stage: StageData
    public let constants: Constants
    public var viewport: Viewport
    /// 卷轴门锁定时的世界右边界；nil = 未锁定
    public var scrollGateX: Double?
    /// 纵深带切换的插值帧数（§7.3）
    public var bandLerpFrames: Int = 30

    public init(stage: StageData, constants: Constants, viewport: Viewport, entities: [Entity] = []) {
        self.stage = stage; self.constants = constants
        self.viewport = viewport; self.entities = entities
    }

    public func index(of id: Int) -> Int? { entities.firstIndex { $0.id == id } }
    public subscript(id: Int) -> Entity? {
        get { index(of: id).map { entities[$0] } }
        set { if let i = index(of: id), let v = newValue { entities[i] = v } }
    }

    // MARK: - 每帧推进

    /// §2.1 步骤 5：应用位移（自主位移 + 击退衰减 + 重力）
    public func applyMotion() {
        let g = constants.GRAVITY
        let decay = constants.KNOCK_DECAY, stop = constants.KNOCK_STOP
        for i in entities.indices {
            guard entities[i].hitstop == 0 else { continue }   // 顿帧中不移动（§2.3）
            var e = entities[i]

            e.x += e.moveX + e.knockVX
            e.y += e.moveY

            if e.knockVX != 0 {
                e.knockVX *= decay
                if abs(e.knockVX) < stop { e.knockVX = 0 }
            }
            if e.z > 0 || e.vz != 0 {
                // 速度 Verlet：z += v - g/2，对匀加速是**精确**的。
                // 前向欧拉（z += v; v -= g）会系统性高估约 6%——实测峰高 86.8 而非
                // §3.4 推导的 82，策划照文档数字调参会对不上。§2.1 未规定积分格式，
                // 故此处选取能让离散结果与文档解析解一致的那一种。
                e.z += e.vz - g / 2
                e.vz -= g
                if e.z <= 0 { e.z = 0; e.vz = 0 }              // 落地
            }
            entities[i] = e
        }
    }

    /// §2.1 步骤 6：边界钳制。顺序固定，不得调换。
    ///
    /// 裁决（2026-08-25）：互推排在最后会把角色推出视口且本帧不再钳回，
    /// 故在互推后**补一次**视口与纵深钳制。补钳不再触发互推，因此不会递归。
    public func clampAll() {
        clampToViewport()
        clampToDepthBand()
        clampToScrollGate()
        resolvePush()
        // 补钳：只重新钳制，**不推进纵深插值器**——否则插值每帧走两步，
        // 30 帧的过渡会在 15 帧内走完。
        clampToViewport()
        clampToDepthBand(advance: false)
        clampToScrollGate()
    }

    public func step() { applyMotion(); clampAll() }

    // MARK: - 钳制（顺序即 §2.1 步骤 6 的顺序）

    private func clampToViewport() {
        let m = Double(constants.VIEW_MARGIN)
        let lo = viewport.left + m, hi = viewport.right - m
        for i in entities.indices {
            entities[i].x = Swift.min(Swift.max(entities[i].x, lo), hi)
        }
    }

    /// advance = false 时复用插值器的当前值，不推进它（供互推后的补钳使用）
    private func clampToDepthBand(advance: Bool = true) {
        for i in entities.indices {
            let r: DepthRange
            if advance {
                r = entities[i].band.step(target: DepthRange(stage.band(atX: entities[i].x)),
                                          frames: bandLerpFrames)
            } else {
                guard let cur = entities[i].band.current else { continue }
                r = cur
            }
            entities[i].y = Swift.min(Swift.max(entities[i].y, r.min), r.max)
        }
    }

    private func clampToScrollGate() {
        guard let gx = scrollGateX else { return }
        for i in entities.indices where entities[i].team == .player {
            entities[i].x = Swift.min(entities[i].x, gx)
        }
    }

    /// §9.2 互推：|Δx| < PUSH_WIDTH 且 |Δy| < 两者 depthRadius 之和时，
    /// 各自沿 x 反向推开一半重叠量。倒地与被抓状态不参与。
    private func resolvePush() {
        let pw = Double(constants.PUSH_WIDTH)
        let n = entities.count
        guard n > 1 else { return }
        for a in 0..<(n - 1) {
            guard entities[a].pushable else { continue }
            for b in (a + 1)..<n {
                guard entities[b].pushable else { continue }
                // 裁决（2026-08-25）：允许跳过敌人 —— 任一方离地则不互推。
                guard entities[a].isGrounded, entities[b].isGrounded else { continue }
                let dx = entities[b].x - entities[a].x
                let dy = entities[b].y - entities[a].y
                guard abs(dx) < pw,
                      abs(dy) < entities[a].depthRadius + entities[b].depthRadius else { continue }
                let overlap = pw - abs(dx)
                // dx == 0 时方向未定义：按 id 大小取确定性方向，避免依赖数组顺序
                let dir: Double = dx != 0 ? (dx > 0 ? 1 : -1)
                                          : (entities[a].id < entities[b].id ? 1 : -1)
                entities[a].x -= dir * overlap / 2
                entities[b].x += dir * overlap / 2
            }
        }
    }

    // MARK: - 渲染顺序

    /// 按 y 降序（远的先画）。§3.1：zPosition = -y
    public func drawOrder() -> [Entity] {
        entities.sorted { $0.renderOrder < $1.renderOrder }
    }
}

// MARK: - 规格问题（M0-2 发现）
//
// #4  已裁决（2026-08-25）：互推后补一次视口/纵深/门钳制。已实现，见 clampAll()。
//     规格 §2.1 步骤 6 与 §9.2 已同步更新。
//
// #5  已裁决（2026-08-25）：允许跳过敌人 —— 任一方 z > 0 则不参与互推。已实现。
//     规格 §9.2 已同步更新。
