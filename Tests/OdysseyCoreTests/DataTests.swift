import XCTest
import Foundation
@testable import OdysseyCore

/// M0-3 数据层。全部用 assets/config/ 下的**真实**数据，不构造玩具用例。
final class DataTests: XCTestCase {

    static var repoRoot: URL {
        // Tests/OdysseyCoreTests/DataTests.swift -> 上三级 = 仓库根
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func makeData() throws -> GameData { try GameData(root: Self.repoRoot) }

    // MARK: - 常量

    func testConstantsMatchSpec() throws {
        let c = try makeData().snapshot.constants
        // §3.3 零自由度项
        XCTAssertEqual(c.LOGIC_FPS, 60)
        XCTAssertEqual(c.DESIGN_HEIGHT, 540)
        XCTAssertEqual(c.WALK_BAND_H, 120)
        XCTAssertEqual(c.BODY_UNIT, 48)
        // §3.3 三段蓄力阈值
        XCTAssertEqual([c.CHARGE_T1, c.CHARGE_T2, c.CHARGE_T3], [18, 36, 60])
        // §2.3 顿帧三档
        XCTAssertEqual([c.HITSTOP_L, c.HITSTOP_M, c.HITSTOP_H], [3, 6, 12])
        XCTAssertEqual(c.TOKEN_FREEZE, 24)
    }

    func testParryWindowScalesWithMetis() throws {
        let c = try makeData().snapshot.constants
        XCTAssertEqual(c.parryWindow(metis: 0), 6)
        XCTAssertEqual(c.parryWindow(metis: 10), 7)
        XCTAssertEqual(c.parryWindow(metis: 45), 10)
        XCTAssertEqual(c.parryWindow(metis: 999), 10, "加成须封顶在 PARRY_MAX_BONUS")
    }

    /// §3.4 声明「跳跃初速 9.5 → 峰高 82px，滞空 35 帧」。验证这个推导自洽。
    func testJumpDerivationMatchesSpec() throws {
        let s = try makeData().snapshot
        let k = try XCTUnwrap(s.character("odysseus"))
        XCTAssertEqual(k.peakHeight(gravity: s.constants.GRAVITY), 82, accuracy: 1.0)
        XCTAssertEqual(k.airborneFrames(gravity: s.constants.GRAVITY), 35, accuracy: 1.0)
    }

    // MARK: - 角色

    func testCharactersLoad() throws {
        let s = try makeData().snapshot
        let o = try XCTUnwrap(s.character("odysseus"))
        XCTAssertEqual(o.height, 150)
        XCTAssertEqual(o.depthRadius, 14)
        // 裁决 #1：运动学的唯一真相源是 meta.json
        XCTAssertEqual(o.hp, 100)
        XCTAssertEqual(o.walkSpeed, 2.4)
        XCTAssertEqual(o.dashSpeed, 5.6)
        XCTAssertEqual(o.jumpV0, 9.5)
        XCTAssertEqual(o.specialCost, 12)
        XCTAssertEqual(o.canvas, CanvasInfo(w: 768, h: 768, scale: 3))
        XCTAssertEqual(o.actions.count, 30, "完整动作组，含受方的 grabbed / thrown")
        XCTAssertEqual(o.actions.values.reduce(0) { $0 + $1.frames.count }, 128)
        // 玩家同样会被抓被投，受方动作不可只给敌人
        XCTAssertNotNil(o.action("grabbed"))
        XCTAssertNotNil(o.action("thrown"))

        let t = try XCTUnwrap(s.character("trojan"))
        XCTAssertEqual(t.height, 140)
        XCTAssertEqual(t.actions.count, 12)
        // 每个可被抓投的敌人都必须有受方动作，否则被举起时保持 idle 姿势
        XCTAssertNotNil(t.action("grabbed"))
        XCTAssertNotNil(t.action("thrown"))

        // §7.2：敌人须有 ai 段，可玩角色不得有
        let ai = try XCTUnwrap(t.ai, "敌人缺 ai 段，M1-3 令牌 AI 无法开工")
        XCTAssertEqual(ai.orbitMin, 72)
        XCTAssertEqual(ai.orbitMax, 144)
        XCTAssertEqual(ai.cooldownMin, 36)
        XCTAssertEqual(ai.cooldownMax, 72)
        XCTAssertLessThan(ai.orbitMin, ai.orbitMax)
        XCTAssertLessThan(ai.cooldownMin, ai.cooldownMax)
        XCTAssertFalse(ai.attacks(atRange: 50).isEmpty, "近距离应有可用攻击")
        XCTAssertTrue(ai.attacks(atRange: 400).isEmpty, "超出射程不应有可用攻击")
        XCTAssertTrue(t.isEnemy)
        XCTAssertFalse(o.isEnemy, "可玩角色不该有 ai 段")
    }

    /// §4.1「动画帧 ≠ 逻辑帧」：atk1 的 5 张图占 22 个逻辑帧，判定在第 7–9 帧。
    func testLogicFrameToImageMapping() throws {
        let a = try XCTUnwrap(try makeData().snapshot.character("odysseus")?.action("atk1"))
        XCTAssertEqual(a.frames.count, 5)
        XCTAssertEqual(a.frames.map(\.hold), [4, 2, 3, 6, 7])
        XCTAssertEqual(a.totalLogicFrames, 22)

        let expected = [1: 0, 4: 0, 5: 1, 6: 1, 7: 2, 9: 2, 10: 3, 15: 3, 16: 4, 22: 4]
        for (logic, image) in expected.sorted(by: { $0.key < $1.key }) {
            XCTAssertEqual(a.imageIndex(atLogicFrame: logic), image,
                           "逻辑帧 \(logic) 应显示第 \(image) 张图")
        }
        // 非循环动作超出末尾钳到末帧
        XCTAssertEqual(a.imageIndex(atLogicFrame: 99), 4)
    }

    func testLoopingActionWrapsAround() throws {
        let idle = try XCTUnwrap(try makeData().snapshot.character("odysseus")?.action("idle"))
        XCTAssertTrue(idle.loop)
        XCTAssertEqual(idle.totalLogicFrames, 32)
        XCTAssertEqual(idle.imageIndex(atLogicFrame: 33), idle.imageIndex(atLogicFrame: 1),
                       "循环动作应回到首帧")
        XCTAssertEqual(idle.imageIndex(atLogicFrame: 65), 0)
    }

    /// active 帧 = 有 hit 框的帧（§7.1）。atk1 只有第 7–9 逻辑帧是 active。
    func testActiveFramesAreExactlyWhereHitboxesAre() throws {
        let a = try XCTUnwrap(try makeData().snapshot.character("odysseus")?.action("atk1"))
        for f in 1...a.totalLogicFrames {
            XCTAssertEqual(a.frame(atLogicFrame: f).isActive, (7...9).contains(f),
                           "逻辑帧 \(f) 的 active 状态不符")
        }
        let hit = try XCTUnwrap(a.frame(atLogicFrame: 7).hit?.first)
        XCTAssertGreaterThan(hit.x, 0, "朝右的攻击框应在锚点右侧")
        // 单位校验：判定框须是逻辑像素。角色逻辑身高 150，框若是 @3x 会大三倍。
        XCTAssertLessThan(hit.h, 150, "攻击框高度不应超过角色身高 —— 超了说明单位用了 @3x")
        XCTAssertLessThan(hit.x + hit.w, 150, "攻击范围不应超过一个身高")
        XCTAssertEqual(a.frame(atLogicFrame: 7).dmg, 8)
        XCTAssertEqual(a.frame(atLogicFrame: 7).hitstop, 3)
    }

    /// 只有攻击类动作该有判定框；防反是防御窗口，不该有。
    func testOnlyAttacksHaveHitboxes() throws {
        let o = try XCTUnwrap(try makeData().snapshot.character("odysseus"))
        let withHits = Set(o.actions.filter { $0.value.frames.contains(where: \.isActive) }.keys)
        XCTAssertEqual(withHits, ["atk1", "atk2", "atk3", "chargerel",
                                  "dashatk", "jumpatk", "ranged", "special"])
        XCTAssertFalse(withHits.contains("parry"), "防反不是攻击，不该有 hit 框")
        // special 是多段攻击
        let sp = try XCTUnwrap(o.action("special"))
        XCTAssertEqual(sp.frames.filter(\.isActive).count, 4)
    }

    /// 受击框应是「贴地的窄竖条」，不是整个剪影（否则打中飘起的披风也算命中）。
    func testHurtBoxesAreNarrowAndGrounded() throws {
        let o = try XCTUnwrap(try makeData().snapshot.character("odysseus"))
        // §7.1：判定框单位是**逻辑像素 @1x**，不是画布的 @3x
        let h = Double(o.height)
        for (name, act) in o.actions {
            let box = try XCTUnwrap(act.hurt?.first, "\(name) 缺 hurt 框")
            XCTAssertEqual(box.y, 0, "\(name) 的受击框须贴地")
            XCTAssertGreaterThan(box.w, 0)
            XCTAssertLessThan(Double(box.w) / h, 0.60, "\(name) 受击框过宽（\(box.w)），像是把四肢也算进去了")
            XCTAssertLessThanOrEqual(Double(box.h) / h, 1.05, "\(name) 受击框过高")
        }
    }

    func testBoxMirroringIsInvolutive() {
        let b = Box(x: 22, y: 60, w: 62, h: 40)
        XCTAssertEqual(b.mirrored(facing: 1), b)
        XCTAssertEqual(b.mirrored(facing: -1), Box(x: -84, y: 60, w: 62, h: 40))
        XCTAssertEqual(b.mirrored(facing: -1).mirrored(facing: -1), b, "翻转两次应还原")
    }

    // MARK: - 关卡

    func testStageLoadsAndValidates() throws {
        let st = try XCTUnwrap(try makeData().snapshot.stage("troy_night"))
        XCTAssertEqual(st.width, 3200)
        XCTAssertEqual(st.tokenBudget, 2)
        XCTAssertEqual(st.gates.count, 6, "第 1 章是三段六门")
        XCTAssertEqual(st.layers.count, 4, "远景/中景/地面/前景")
        XCTAssertEqual(st.validate(), [], "关卡数据自洽性校验")

        // A 门是单敌教学，令牌上限被压到 1
        XCTAssertEqual(st.gates[0].x, 300)
        XCTAssertEqual(st.gates[0].totalEnemies, 1)
        XCTAssertEqual(st.gates[0].tokenBudget, 1)
        XCTAssertEqual(st.gates[0].waves[0].spawn[0].aggression, 0.35)
        // F 门是 BOSS
        XCTAssertEqual(st.gates.last?.boss, true)
        XCTAssertEqual(st.gates.last?.waves[0].spawn[0].id, "deiphobus")
    }

    func testDepthBandSelection() throws {
        let st = try XCTUnwrap(try makeData().snapshot.stage("troy_night"))
        XCTAssertEqual(st.band(atX: 0).depthMax, 100)
        XCTAssertEqual(st.band(atX: 779).depthMax, 100, "边界前仍用上一段")
        XCTAssertEqual(st.band(atX: 780).depthMax, 120, "fromX 处切换")
        XCTAssertEqual(st.band(atX: 2299).depthMin, 0,   "780 段: 走廊最宽")
        XCTAssertEqual(st.band(atX: 2300).depthMin, 10,  "2300 段: 王宫台阶收窄")
        XCTAssertEqual(st.band(atX: 2500).depthMin, 10)
        XCTAssertEqual(st.band(atX: 2800).depthMin, 0,   "2800 段: BOSS 场地放宽")
        XCTAssertEqual(st.band(atX: 3199).depthMax, 120)
    }

    /// 生成敌人的 id 必须都能在角色表里找到，否则运行时才崩。
    func testStageReferencesResolve() throws {
        let s = try makeData().snapshot
        let st = try XCTUnwrap(s.stage("troy_night"))
        let known = Set(s.characters.keys)
        let referenced = Set(st.gates.flatMap { $0.waves.flatMap { $0.spawn.map(\.id) } })
        let missing = referenced.subtracting(known)
        XCTAssertEqual(missing, ["trojan_sword", "trojan_shield", "deiphobus"],
                       "当前占位素材只有 trojan，第 1 章引用的三种敌人尚未产出——这是已知缺口")
    }

    // MARK: - 热重载

    func testHotReloadDetectsChange() throws {
        let gd = try makeData()
        XCTAssertFalse(gd.reloadIfChanged(), "无改动时不应重载")

        var fired = false
        gd.onReload = { _ in fired = true }

        let f = Self.repoRoot.appendingPathComponent("assets/config/constants.json")
        let original = try Data(contentsOf: f)
        defer { try? original.write(to: f) }

        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)],
                                              ofItemAtPath: f.path)
        XCTAssertTrue(gd.reloadIfChanged(), "mtime 变化后应重载")
        XCTAssertTrue(fired, "应触发 onReload 回调")
        XCTAssertEqual(gd.snapshot.constants.LOGIC_FPS, 60)
    }

    /// 坏文件不该让运行中的战斗崩掉——旧快照必须保留。
    func testBadFileKeepsOldSnapshot() throws {
        let gd = try makeData()
        let before = gd.snapshot.constants
        let f = Self.repoRoot.appendingPathComponent("assets/config/constants.json")
        let original = try Data(contentsOf: f)
        defer {
            try? original.write(to: f)
            try? gd.reload()
        }
        try Data("{ 这不是合法 JSON".utf8).write(to: f)
        XCTAssertThrowsError(try gd.reload())
        XCTAssertEqual(gd.snapshot.constants, before, "解析失败后旧快照须原样保留")
    }
}
