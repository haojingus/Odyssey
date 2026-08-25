// 判定与命中结算。对应 docs/02-实现规格书.md §6，以及 §2.1 的步骤 7–8。
//
// 判定是 **2D AABB（XZ 平面）+ 1D 纵深距离**，不是 3D AABB：
// 纵深用「半径相加」而非包围盒相交，好处是容差可按角色独立配置（大型 BOSS 的
// depthRadius 更大），且判定更宽松、手感更好。

/// 一次命中的完整结算结果。
/// 结算中「改状态」的部分已直接落到实体与状态机上；
/// 表现层（特效、震屏）与令牌系统（第 8、9 步）需要的信息以事件形式带出。
public struct HitEvent: Equatable, Sendable {
    public let attacker: Int
    public let defender: Int
    public let damage: Int
    public let hitstop: Int
    public let hitstun: Int
    public let launched: Bool
    public let knock: Knock
    /// 特效生成点 = 两框相交区域的中心（§6.3 第 5 步）
    public let contactX: Double
    public let contactZ: Double
    public let fx: String?
    public let sfx: [String]
    /// §6.3 第 6 步：振幅按 hitstop 档位，方向同击退
    public let shakeAmplitude: Double
    public let shakeDirection: Int
    /// 霸体命中：正常扣血与顿帧，但未进入受击状态、未被击退（§6.4）
    public let defenderArmored: Bool
    /// §6.3 第 8 步：受击的敌人须立即释放攻击令牌
    public let releaseToken: Bool
    /// §6.3 第 9 步：玩家受击须冻结全局令牌分配 TOKEN_FREEZE 帧
    public let freezeTokens: Bool
    public let lethal: Bool
}

public enum Combat {

    // MARK: - §6.2 命中去重

    /// 维护 attackInstanceID：每次进入连续 active 帧序列分配一个新 id，
    /// 或在标注了 newHitId 的帧重新分配（多段攻击）。
    /// **必须在判定之前调用**，否则 3 帧的 active 窗口会对同一目标结算 3 次。
    public static func updateAttackInstances(world: World,
                                            sms: [Int: StateMachine],
                                            metas: [Int: CharacterMeta]) {
        for i in world.entities.indices {
            let id = world.entities[i].id
            guard let sm = sms[id], let meta = metas[id],
                  let action = sm.action(in: meta) else {
                world.entities[i].wasActive = false; continue
            }
            let frame = action.frame(atLogicFrame: sm.frame)
            let active = frame.isActive
            if active && (!world.entities[i].wasActive || frame.newHitId == true) {
                world.entities[i].attackInstanceID &+= 1
                world.entities[i].hitTargets.removeAll(keepingCapacity: true)
            }
            world.entities[i].wasActive = active
        }
    }

    // MARK: - §6.1 相交 + §6.3 结算

    public static func resolve(world: World,
                               sms: inout [Int: StateMachine],
                               metas: [Int: CharacterMeta],
                               constants: Constants) -> [HitEvent] {
        var events: [HitEvent] = []

        for ai in world.entities.indices {
            let attacker = world.entities[ai]
            guard let asm = sms[attacker.id], let ameta = metas[attacker.id],
                  let aact = asm.action(in: ameta) else { continue }
            let aframe = aact.frame(atLogicFrame: asm.frame)
            guard let hitBoxes = aframe.hit, !hitBoxes.isEmpty else { continue }   // 条件 1

            for di in world.entities.indices where di != ai {
                let defender = world.entities[di]
                guard defender.isAlive else { continue }
                guard defender.team != attacker.team else { continue }             // 条件 5
                guard !world.entities[ai].hitTargets.contains(defender.id) else { continue } // 条件 4a

                guard let dsm = sms[defender.id], let dmeta = metas[defender.id],
                      let dact = dsm.action(in: dmeta) else { continue }
                let dframe = dact.frame(atLogicFrame: dsm.frame)
                if dframe.invincible == true || dsm.state.impliesInvincible { continue } // 条件 4b

                // 条件 3：纵深独立判定，用半径相加而非包围盒
                guard abs(attacker.y - defender.y) < attacker.depthRadius + defender.depthRadius
                else { continue }

                let hurtBoxes = dact.hurtBoxes(atLogicFrame: dsm.frame)
                guard let contact = firstOverlap(hitBoxes, attacker, hurtBoxes, defender)
                else { continue }                                                  // 条件 2

                events.append(settle(attackerIndex: ai, defenderIndex: di,
                                     frame: aframe, defenderFrame: dframe,
                                     defenderMeta: dmeta, contact: contact,
                                     world: world, sms: &sms, constants: constants))
            }
        }
        return events
    }

    /// 返回第一对相交框的交集中心
    private static func firstOverlap(_ hits: [Box], _ a: Entity,
                                     _ hurts: [Box], _ d: Entity) -> (Double, Double)? {
        for h in hits {
            let hb = h.mirrored(facing: a.facing).translated(ax: a.x, az: a.z)
            for u in hurts {
                let ub = u.mirrored(facing: d.facing).translated(ax: d.x, az: d.z)
                let x0 = Swift.max(hb.minX, ub.minX), x1 = Swift.min(hb.maxX, ub.maxX)
                let z0 = Swift.max(hb.minZ, ub.minZ), z1 = Swift.min(hb.maxZ, ub.maxZ)
                if x0 < x1 && z0 < z1 { return ((x0 + x1) / 2, (z0 + z1) / 2) }
            }
        }
        return nil
    }

    /// §6.3 结算顺序 —— 九步，顺序固定不得调换。
    private static func settle(attackerIndex ai: Int, defenderIndex di: Int,
                               frame: FrameData, defenderFrame: FrameData,
                               defenderMeta: CharacterMeta, contact: (Double, Double),
                               world: World, sms: inout [Int: StateMachine],
                               constants: Constants) -> HitEvent {
        let dmg      = frame.dmg ?? 0
        let hitstop  = frame.hitstop  ?? constants.HITSTOP_L
        let hitstun  = frame.hitstun  ?? 8
        let launch   = frame.launch   ?? false
        let knock    = frame.knock    ?? Knock(x: 0, z: 0)
        let facing   = world.entities[ai].facing
        let defenderID = world.entities[di].id
        // 霸体是**受击方**当前帧的属性（§6.4）
        let armored  = defenderFrame.superArmor == true

        // 1) 扣除 HP
        world.entities[di].hp -= dmg
        let lethal = world.entities[di].hp <= 0

        // 2) 双方写入 hitstop，取 max（§2.3：不叠加）
        world.entities[ai].hitstop = Swift.max(world.entities[ai].hitstop, hitstop)
        world.entities[di].hitstop = Swift.max(world.entities[di].hitstop, hitstop)

        // 3) 进入受击状态。霸体只跳过「受击」，不跳过「死亡」——
        //    霸体是抗硬直，不是免死。
        if lethal {
            sms[defenderID]?.request(.death, meta: defenderMeta,
                                     constants: constants, forced: true)
        } else if !armored {
            sms[defenderID]?.request(launch ? .launch : .hurt,
                                     meta: defenderMeta, constants: constants, forced: true)
        }

        // 4) 写入击退速度（覆盖，不累加），方向取攻击方朝向
        if !armored {
            world.entities[di].knockVX = knock.x * Double(facing)
            if launch || knock.z != 0 { world.entities[di].vz = knock.z }
        }

        // 5) / 6) 特效与震屏 —— 以事件带给表现层
        let amp = Swift.min(8.0, Swift.max(2.0, 2 + Double(hitstop - 3) / 9 * 6))

        // 7) 白闪
        world.entities[di].flash = constants.FLASH_FRAMES

        // 8) / 9) 令牌系统 —— 以事件带给 AI 层（M1-3 消费）
        let releaseToken = world.entities[di].team == .enemy
        let freezeTokens = world.entities[di].team == .player

        // 记录去重
        world.entities[ai].hitTargets.insert(defenderID)

        return HitEvent(attacker: world.entities[ai].id, defender: defenderID,
                        damage: dmg, hitstop: hitstop, hitstun: hitstun,
                        launched: launch && !armored, knock: knock,
                        contactX: contact.0, contactZ: contact.1,
                        fx: frame.fx, sfx: frame.sfx ?? [],
                        shakeAmplitude: amp, shakeDirection: knock.x >= 0 ? facing : -facing,
                        defenderArmored: armored,
                        releaseToken: releaseToken, freezeTokens: freezeTokens,
                        lethal: lethal)
    }

    // MARK: - 小工具

    /// 命中的两框相交区域中心，供表现层生成特效
    public static func contactPoint(hit: Box, attacker: Entity,
                                    hurt: Box, defender: Entity) -> (Double, Double)? {
        let hb = hit.mirrored(facing: attacker.facing).translated(ax: attacker.x, az: attacker.z)
        let ub = hurt.mirrored(facing: defender.facing).translated(ax: defender.x, az: defender.z)
        let x0 = Swift.max(hb.minX, ub.minX), x1 = Swift.min(hb.maxX, ub.maxX)
        let z0 = Swift.max(hb.minZ, ub.minZ), z1 = Swift.min(hb.maxZ, ub.maxZ)
        guard x0 < x1, z0 < z1 else { return nil }
        return ((x0 + x1) / 2, (z0 + z1) / 2)
    }
}
