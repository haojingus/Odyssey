import XCTest
@testable import OdysseyCore

/// M1-1 判定与结算。覆盖 §6.1 五个相交条件、§6.2 去重、§6.3 九步顺序、§6.4 无敌与霸体。
final class CombatTests: XCTestCase {

    var snap: GameDataSnapshot!
    var stage: StageData!
    var c: Constants!
    var ody: CharacterMeta!
    var tro: CharacterMeta!

    override func setUpWithError() throws {
        snap = try GameData(root: DataTests.repoRoot).snapshot
        stage = try XCTUnwrap(snap.stage("troy_night"))
        c = snap.constants
        ody = try XCTUnwrap(snap.character("odysseus"))
        tro = try XCTUnwrap(snap.character("trojan"))
    }

    /// 一个最小对战场景：玩家在 x，敌人在 x+gap，同一纵深。
    /// gap 默认 80 —— atk1 的判定框 x∈[71,105]，敌人受击框 x∈[-8,18]，恰好相交。
    struct Bout {
        var world: World
        var sms: [Int: StateMachine]
        var metas: [Int: CharacterMeta]
    }

    func makeBout(gap: Double = 80, depthDelta: Double = 0,
                  enemyTeam: Team = .enemy) -> Bout {
        let p = Entity(id: 1, team: .player, meta: ody, x: 400, y: 60)
        let e = Entity(id: 2, team: enemyTeam, meta: tro, x: 400 + gap, y: 60 + depthDelta,
                       facing: -1)
        let w = World(stage: stage, constants: c,
                      viewport: Viewport(left: 0, width: 1170), entities: [p, e])
        return Bout(world: w, sms: [1: StateMachine(), 2: StateMachine()],
                    metas: [1: ody, 2: tro])
    }

    /// 走完 §2.1 的步骤 4 → 7 → 8：状态机推进后做判定。
    @discardableResult
    func step(_ b: inout Bout, ticks: Int = 1) -> [HitEvent] {
        var all: [HitEvent] = []
        for _ in 0..<ticks {
            Combat.updateAttackInstances(world: b.world, sms: b.sms, metas: b.metas)
            all += Combat.resolve(world: b.world, sms: &b.sms,
                                  metas: b.metas, constants: c)
            for id in b.sms.keys {
                guard let i = b.world.index(of: id) else { continue }
                let e = b.world.entities[i]
                b.sms[id]!.tick(meta: b.metas[id]!, constants: c,
                                context: StateContext(isGrounded: e.isGrounded, vz: e.vz))
            }
        }
        return all
    }

    /// 逐帧推进直到产生命中，返回命中当帧的事件。
    /// 结算效果（受击状态、白闪）是有时效的，必须在命中当帧断言，不能等动作播完。
    func stepUntilHit(_ b: inout Bout, limit: Int = 60) -> [HitEvent] {
        for _ in 0..<limit {
            let e = step(&b, ticks: 1)
            if !e.isEmpty { return e }
        }
        return []
    }

    func attack(_ b: inout Bout) {
        b.sms[1]!.request(.atk1, meta: ody, constants: c)
    }

    // MARK: - §6.2 命中去重（验收标准）

    /// atk1 的 active 窗口是 3 个逻辑帧，对同一目标只能结算一次。
    func testThreeFrameActiveWindowHitsOnlyOnce() throws {
        var b = makeBout()
        let hpBefore = b.world[2]!.hp
        attack(&b)
        let events = step(&b, ticks: try XCTUnwrap(ody.action("atk1")?.totalLogicFrames))
        XCTAssertEqual(events.count, 1, "3 帧 active 对同一目标只能结算一次")
        XCTAssertEqual(b.world[2]!.hp, hpBefore - events[0].damage)
    }

    /// 两次独立的攻击应各命中一次 —— 去重是「每次攻击」而非「永久」。
    func testSeparateAttacksEachHitOnce() throws {
        var b = makeBout()
        attack(&b)
        let first = step(&b, ticks: try XCTUnwrap(ody.action("atk1")?.totalLogicFrames))
        // 让敌人从受击中恢复
        b.sms[2]!.force(.idle)
        attack(&b)
        let second = step(&b, ticks: try XCTUnwrap(ody.action("atk1")?.totalLogicFrames))
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.count, 1, "新的一次攻击应重新分配 attackInstanceID")
    }

    /// newHitId 让多段攻击的后续段能再次命中同一目标。
    func testNewHitIdAllowsMultiHit() {
        var b = makeBout()
        // 构造一个两段攻击：第 1、3 帧都是 active，第 3 帧标了 newHitId
        let box = Box(x: 71, y: 106, w: 34, h: 45)
        let multi = ActionData(
            loop: false,
            frames: [
                FrameData(img: "001", hold: 1, hit: [box], dmg: 5, hitstop: 3, hitstun: 8,
                          knock: Knock(x: 1, z: 0)),
                FrameData(img: "002", hold: 1),
                FrameData(img: "003", hold: 1, hit: [box], dmg: 5, hitstop: 3, hitstun: 8,
                          knock: Knock(x: 1, z: 0), newHitId: true),
            ],
            hurt: [Box(x: -8, y: 0, w: 26, h: 148)])
        var meta = ody!
        meta.actions["atk1"] = multi
        b.metas[1] = meta
        b.sms[1]!.request(.atk1, meta: meta, constants: c)

        var events: [HitEvent] = []
        for _ in 0..<3 {
            Combat.updateAttackInstances(world: b.world, sms: b.sms, metas: b.metas)
            events += Combat.resolve(world: b.world, sms: &b.sms, metas: b.metas, constants: c)
            b.sms[2]!.force(.idle)          // 让受击方保持可再次命中
            for id in b.sms.keys {
                b.sms[id]!.tick(meta: b.metas[id]!, constants: c, context: StateContext())
            }
        }
        XCTAssertEqual(events.count, 2, "标了 newHitId 的帧应能再次命中同一目标")
    }

    /// 没有去重会怎样 —— 固化这个反面事实，防止有人把去重删掉。
    func testWithoutDedupeThreeFramesWouldTripleDamage() throws {
        var b = makeBout()
        let dmg = try XCTUnwrap(ody.action("atk1")?.frame(atLogicFrame: 7).dmg)
        attack(&b)
        step(&b, ticks: try XCTUnwrap(ody.action("atk1")?.totalLogicFrames))
        XCTAssertEqual(b.world[2]!.hp, tro.hp - dmg,
                       "若去重失效，这里会是 −\(dmg * 3) 而不是 −\(dmg)")
    }

    // MARK: - §6.1 相交条件

    func testNoHitWhenOutOfRange() {
        var b = makeBout(gap: 400)
        attack(&b)
        XCTAssertTrue(step(&b, ticks: 22).isEmpty, "距离之外不应命中")
    }

    func testNoHitWhenTooClose() {
        // 判定框 x 从 +71 起，贴脸反而打不到
        var b = makeBout(gap: 10)
        attack(&b)
        XCTAssertTrue(step(&b, ticks: 22).isEmpty, "判定框起点之内不应命中")
    }

    /// 纵深是独立条件：横向对上了，但前后错开超过两者 depthRadius 之和就打不到。
    func testDepthSeparationPreventsHit() {
        var near = makeBout(depthDelta: 27)      // 14 + 14 = 28，27 仍在范围内
        attack(&near)
        XCTAssertEqual(step(&near, ticks: 22).count, 1, "纵深 27 < 28 应命中")

        var far = makeBout(depthDelta: 29)
        attack(&far)
        XCTAssertTrue(step(&far, ticks: 22).isEmpty, "纵深 29 > 28 不应命中")
    }

    func testFriendlyFireIsIgnored() {
        var b = makeBout(enemyTeam: .player)
        attack(&b)
        XCTAssertTrue(step(&b, ticks: 22).isEmpty, "同阵营不应互相命中")
    }

    func testDeadEntitiesAreNotHit() {
        var b = makeBout()
        b.world.entities[1].hp = 0
        attack(&b)
        XCTAssertTrue(step(&b, ticks: 22).isEmpty, "已死亡的目标不应再被命中")
    }

    // MARK: - §6.4 无敌与霸体

    func testInvincibleDefenderTakesNoHit() {
        var b = makeBout()
        b.sms[2]!.force(.standup)                // §4.1：起身含无敌帧
        attack(&b)
        XCTAssertTrue(step(&b, ticks: 22).isEmpty, "无敌状态不应产生命中")
        XCTAssertEqual(b.world[2]!.hp, tro.hp)
    }

    func testSuperArmorTakesDamageButNoStunOrKnockback() throws {
        var b = makeBout()
        var meta = tro!
        var idle = try XCTUnwrap(meta.action("idle"))
        idle.frames = idle.frames.map {
            FrameData(img: $0.img, hold: $0.hold, hurt: $0.hurt, superArmor: true)
        }
        meta.actions["idle"] = idle
        b.metas[2] = meta

        attack(&b)
        let events = step(&b, ticks: 22)
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(events[0].defenderArmored)
        XCTAssertLessThan(b.world[2]!.hp, tro.hp, "霸体照常扣血")
        XCTAssertEqual(b.sms[2]!.state, .idle, "霸体不进入受击状态")
        XCTAssertEqual(b.world[2]!.knockVX, 0, "霸体不被击退")
    }

    /// 霸体是抗硬直，不是免死。
    func testSuperArmorDoesNotPreventDeath() throws {
        var b = makeBout()
        var meta = tro!
        var idle = try XCTUnwrap(meta.action("idle"))
        idle.frames = idle.frames.map {
            FrameData(img: $0.img, hold: $0.hold, hurt: $0.hurt, superArmor: true)
        }
        meta.actions["idle"] = idle
        b.metas[2] = meta
        b.world.entities[1].hp = 1

        attack(&b)
        let events = step(&b, ticks: 22)
        XCTAssertTrue(events[0].lethal)
        XCTAssertEqual(b.sms[2]!.state, .death, "霸体不免死")
    }

    // MARK: - §6.3 九步结算

    func testSettlementAppliesAllEffects() throws {
        var b = makeBout()
        let frame = try XCTUnwrap(ody.action("atk1")?.frame(atLogicFrame: 7))
        attack(&b)
        let ev = try XCTUnwrap(stepUntilHit(&b).first)

        XCTAssertEqual(ev.damage, frame.dmg)                                  // 1
        XCTAssertEqual(b.world[1]!.hitstop, frame.hitstop)                    // 2 攻方
        XCTAssertEqual(b.world[2]!.hitstop, frame.hitstop)                    // 2 受方
        XCTAssertEqual(b.sms[2]!.state, .hurt)                                // 3
        XCTAssertGreaterThan(b.world[2]!.knockVX, 0, "击退方向须取攻方朝向")     // 4
        XCTAssertEqual(ev.fx, frame.fx)                                       // 5
        XCTAssertGreaterThan(ev.shakeAmplitude, 0)                            // 6
        XCTAssertEqual(b.world[2]!.flash, c.FLASH_FRAMES)                     // 7
        XCTAssertTrue(ev.releaseToken, "受击的敌人须释放令牌")                   // 8
        XCTAssertFalse(ev.freezeTokens)                                       // 9
    }

    /// 反过来：敌人打玩家。敌人在右侧、朝左，判定框翻转后正好覆盖玩家。
    func testPlayerBeingHitFreezesTokenAllocation() throws {
        var b = makeBout()                       // 敌人 x=480，facing=-1
        b.sms[2]!.request(.atk1, meta: tro, constants: c)
        let events = step(&b, ticks: 30)
        let ev = try XCTUnwrap(events.first { $0.defender == 1 }, "敌人应能命中玩家")
        XCTAssertTrue(ev.freezeTokens, "玩家受击须冻结全局令牌分配")
        XCTAssertFalse(ev.releaseToken)
    }

    func testKnockbackDirectionFollowsAttackerFacing() {
        var b = makeBout(gap: -80)
        b.world.entities[0].facing = -1
        b.world.entities[1].facing = 1
        attack(&b)
        let ev = step(&b, ticks: 22)
        XCTAssertEqual(ev.count, 1)
        XCTAssertLessThan(b.world[2]!.knockVX, 0, "攻方朝左，受方应被推向左")
    }

    /// §2.3：顿帧取 max，不叠加。
    func testHitstopTakesMaxNotSum() {
        var b = makeBout()
        b.world.entities[1].hitstop = 10
        attack(&b)
        let ev = step(&b, ticks: 22)
        XCTAssertEqual(ev.count, 1)
        XCTAssertEqual(b.world[2]!.hitstop, 10, "已有 10 帧顿帧时，命中 3 帧不得叠加成 13")
    }

    func testLethalHitEntersDeathState() {
        var b = makeBout()
        b.world.entities[1].hp = 1
        attack(&b)
        let ev = step(&b, ticks: 22)
        XCTAssertTrue(ev.first?.lethal ?? false)
        XCTAssertEqual(b.sms[2]!.state, .death)
    }

    func testContactPointLiesInsideBothBoxes() throws {
        var b = makeBout()
        attack(&b)
        let ev = try XCTUnwrap(step(&b, ticks: 22).first)
        let hit = try XCTUnwrap(ody.action("atk1")?.frame(atLogicFrame: 7).hit?.first)
        let a = b.world[1]!
        let hb = hit.mirrored(facing: a.facing).translated(ax: a.x, az: a.z)
        XCTAssertGreaterThanOrEqual(ev.contactX, hb.minX)
        XCTAssertLessThanOrEqual(ev.contactX, hb.maxX)
        XCTAssertGreaterThan(ev.contactZ, 0, "特效生成点应在空中而非地面")
    }

    // MARK: - 与顿帧的联动

    /// 顿帧期间双方都不移动（§2.3），但白闪是独立计时的。
    func testHitstopFreezesBothSidesButNotFlash() {
        var b = makeBout()
        attack(&b)
        step(&b, ticks: 22)
        let xA = b.world[1]!.x, xB = b.world[2]!.x
        b.world.entities[0].moveX = 5
        b.world.entities[1].moveX = 5
        b.world.applyMotion()
        XCTAssertEqual(b.world[1]!.x, xA, "顿帧中攻方不得移动")
        XCTAssertEqual(b.world[2]!.x, xB, "顿帧中受方不得移动")
        XCTAssertEqual(b.world[2]!.flash, c.FLASH_FRAMES, "白闪独立计时")
    }
}
