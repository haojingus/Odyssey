import XCTest
import Foundation
@testable import OdysseyCore

/// M0-2 世界与坐标。用真实的 troy_night 关卡与真实常量。
final class WorldTests: XCTestCase {

    var data: GameDataSnapshot!
    var stage: StageData!
    var c: Constants!

    override func setUpWithError() throws {
        data = try GameData(root: DataTests.repoRoot).snapshot
        stage = try XCTUnwrap(data.stage("troy_night"))
        c = data.constants
    }

    func makeWorld(view: Viewport = Viewport(left: 0, width: 1170),
                   _ es: [Entity] = []) -> World {
        World(stage: stage, constants: c, viewport: view, entities: es)
    }

    func entity(_ id: Int, x: Double, y: Double = 60, team: Team = .enemy) -> Entity {
        Entity(id: id, team: team, x: x, y: y, depthRadius: 14)
    }

    // MARK: - 重力与跳跃

    /// §3.4 声称 jumpV0=9.5 / GRAVITY=0.55 → 峰高约 82px、滞空约 35 帧。
    func testJumpArcMatchesSpecDerivation() throws {
        let k = try XCTUnwrap(data.character("odysseus"))
        var e = entity(1, x: 500); e.vz = k.jumpV0
        let w = makeWorld([e])

        var peak = 0.0, frames = 0
        while frames < 200 {
            w.step(); frames += 1
            peak = max(peak, w[1]!.z)
            if w[1]!.isGrounded && frames > 1 { break }
        }
        // 采用速度 Verlet 后，离散结果与 §3.4 的解析解一致到 0.1px 以内。
        // 若有人把积分改回前向欧拉，这条会立刻失败（峰高会变成 86.8）。
        XCTAssertEqual(peak, 82, accuracy: 0.5, "峰高须与 §3.4 的 82px 一致")
        XCTAssertEqual(Double(frames), 35, accuracy: 0.5, "滞空须与 §3.4 的 35 帧一致")
        let analytic = k.jumpV0 * k.jumpV0 / (2 * c.GRAVITY)
        XCTAssertEqual(peak, analytic, accuracy: 0.2, "离散积分不得偏离解析解")
        XCTAssertEqual(w[1]!.z, 0, "必须落回地面")
        XCTAssertEqual(w[1]!.vz, 0, "落地后垂直速度归零")
    }

    func testGroundedEntityIsNotAffectedByGravity() {
        let w = makeWorld([entity(1, x: 500)])
        for _ in 0..<60 { w.step() }
        XCTAssertEqual(w[1]!.z, 0)
        XCTAssertEqual(w[1]!.vz, 0)
    }

    // MARK: - 击退

    func testKnockbackDecaysExponentiallyAndStops() {
        var e = entity(1, x: 500); e.knockVX = 3.2
        let w = makeWorld([e])
        var travelled = 0.0
        let start = w[1]!.x
        var frames = 0
        while w[1]!.knockVX != 0 && frames < 200 { w.step(); frames += 1 }
        travelled = w[1]!.x - start

        XCTAssertLessThan(frames, 20, "轻击的击退应在 20 帧内停下")
        XCTAssertEqual(travelled, 15.5, accuracy: 3, "3.2 初速 / 0.82 衰减的总位移")
        XCTAssertEqual(w[1]!.knockVX, 0, "低于 KNOCK_STOP 后必须归零，不能留残值")
    }

    func testKnockbackDirectionIsPreserved() {
        var a = entity(1, x: 400); a.knockVX = -3.2
        let w = makeWorld([a])
        w.step()
        XCTAssertLessThan(w[1]!.x, 400, "负向击退应向左")
    }

    // MARK: - 顿帧

    /// §2.3：顿帧中的实体不位移、不受重力。
    func testHitstopFreezesMotion() {
        var e = entity(1, x: 500); e.moveX = 5; e.vz = 9.5; e.hitstop = 3
        let w = makeWorld([e])
        w.applyMotion()
        XCTAssertEqual(w[1]!.x, 500, "顿帧中不得位移")
        XCTAssertEqual(w[1]!.z, 0, "顿帧中不受重力")
        XCTAssertEqual(w[1]!.vz, 9.5, "顿帧中垂直速度不变")
    }

    // MARK: - 视口钳制

    func testViewportClamp() {
        let m = Double(c.VIEW_MARGIN)
        let w = makeWorld(view: Viewport(left: 1000, width: 1170),
                          [entity(1, x: 0), entity(2, x: 99999)])
        w.clampAll()
        XCTAssertEqual(w[1]!.x, 1000 + m, "越过左沿须钳到 left + VIEW_MARGIN")
        XCTAssertEqual(w[2]!.x, 1000 + 1170 - m, "越过右沿须钳到 right - VIEW_MARGIN")
    }

    // MARK: - 纵深带

    func testDepthClampUsesBandAtEntityX() {
        // x=0 段是 depth 20..100
        let w = makeWorld([entity(1, x: 300, y: -50), entity(2, x: 300, y: 999)])
        w.clampAll()
        XCTAssertEqual(w[1]!.y, 20)
        XCTAssertEqual(w[2]!.y, 100)
    }

    /// §7.3：纵深带切换时线性插值 30 帧，不得瞬间弹开角色。
    func testBandTransitionIsInterpolatedNotInstant() {
        // 起点 x=300（band 20..100），角色贴在下界 y=20
        var e = entity(1, x: 300, y: 20)
        e.moveX = 0
        let w = makeWorld([e])
        w.clampAll()
        XCTAssertEqual(w[1]!.y, 20)

        // 瞬移到 x=1000（band 0..120）。下界应从 20 平滑走到 0，而不是立刻放开。
        w.entities[0].x = 1000
        w.entities[0].y = 20

        w.clampAll()
        let after1 = w[1]!.band.current!
        XCTAssertGreaterThan(after1.min, 0, "第 1 帧不应直接跳到新下界 0")
        XCTAssertLessThan(after1.min, 20, "但必须已经开始移动")
        XCTAssertEqual(after1.min, 20 - 20.0 / 30.0, accuracy: 0.01, "应为 1/30 的线性进度")

        for _ in 0..<29 { w.clampAll() }
        XCTAssertEqual(w[1]!.band.current!.min, 0, accuracy: 0.001, "30 帧后应完全就位")
        XCTAssertEqual(w[1]!.band.current!.max, 120, accuracy: 0.001)
    }

    func testFirstBandAssignmentIsImmediate() {
        let w = makeWorld([entity(1, x: 300, y: 60)])
        w.clampAll()
        XCTAssertEqual(w[1]!.band.current, DepthRange(min: 20, max: 100),
                       "首次进场直接就位，不插值")
    }

    // MARK: - 卷轴门

    func testScrollGateBlocksPlayerOnly() {
        let w = makeWorld([entity(1, x: 900, y: 60, team: .player),
                           entity(2, x: 900, y: 60, team: .enemy)])
        w.scrollGateX = 600
        w.clampAll()
        XCTAssertEqual(w[1]!.x, 600, "门未清空时玩家不得越过")
        XCTAssertGreaterThan(w[2]!.x, 600, "敌人不受卷轴门限制")
    }

    // MARK: - 互推

    func testPushIsSymmetric() {
        let w = makeWorld([entity(1, x: 500), entity(2, x: 520)])
        let mid = (w[1]!.x + w[2]!.x) / 2
        w.clampAll()
        let a = w[1]!.x, b = w[2]!.x
        XCTAssertEqual((a + b) / 2, mid, accuracy: 1e-9, "互推必须对称，质心不动")
        XCTAssertEqual(b - a, Double(c.PUSH_WIDTH), accuracy: 1e-9, "推开后间距应恰为 PUSH_WIDTH")
    }

    func testPushIsDeterministicWhenExactlyOverlapping() {
        let w1 = makeWorld([entity(1, x: 500), entity(2, x: 500)])
        let w2 = makeWorld([entity(2, x: 500), entity(1, x: 500)])   // 数组顺序颠倒
        w1.clampAll(); w2.clampAll()
        XCTAssertEqual(w1[1]!.x, w2[1]!.x, "完全重叠时的推开方向不得依赖数组顺序")
        XCTAssertEqual(w1[2]!.x, w2[2]!.x)
        XCTAssertNotEqual(w1[1]!.x, w1[2]!.x, "完全重叠必须被分开")
    }

    func testNoPushWhenDepthSeparated() {
        // depthRadius 各 14，阈值 28。y 相差 30 > 28，不应互推。
        let w = makeWorld([entity(1, x: 500, y: 30), entity(2, x: 510, y: 60)])
        w.clampAll()
        XCTAssertEqual(w[1]!.x, 500, "纵深分开时不应互推")
        XCTAssertEqual(w[2]!.x, 510)
    }

    func testDownedEntityDoesNotPush() {
        var down = entity(1, x: 500); down.pushable = false
        let w = makeWorld([down, entity(2, x: 510)])
        w.clampAll()
        XCTAssertEqual(w[1]!.x, 500, "倒地者不参与互推")
        XCTAssertEqual(w[2]!.x, 510)
    }

    // MARK: - 渲染顺序

    func testDrawOrderIsBackToFront() {
        let w = makeWorld([entity(1, x: 100, y: 20), entity(2, x: 300, y: 90), entity(3, x: 500, y: 55)])
        // y 越大越靠后，应先绘制
        XCTAssertEqual(w.drawOrder().map(\.id), [2, 3, 1])
        XCTAssertEqual(w[2]!.renderOrder, -90)
    }

    func testScreenYCombinesDepthAndHeight() {
        var e = entity(1, x: 0, y: 40); e.z = 25
        XCTAssertEqual(e.screenY(groundBaseY: Double(c.GROUND_BASE_Y)), 60 + 40 + 25)
    }

    // MARK: - 裁决后的行为（#4 / #5）

    /// #4 裁决：互推后补一次钳制，角色不得被推出视口。
    func testPushNeverViolatesViewportClamp() {
        let m = Double(c.VIEW_MARGIN)
        let left = 1000.0
        let w = makeWorld(view: Viewport(left: left, width: 1170),
                          [entity(1, x: left), entity(2, x: left + 10)])
        w.clampAll()
        XCTAssertGreaterThanOrEqual(w[1]!.x, left + m, "互推不得把角色推出视口左沿")
        XCTAssertLessThanOrEqual(w[2]!.x, left + 1170 - m)
    }

    /// #4：补钳同样要修正互推造成的纵深越界。
    func testPushNeverViolatesDepthBand() {
        // x=300 段 depth 20..100，两者都贴在下界
        let w = makeWorld([entity(1, x: 500, y: 20), entity(2, x: 510, y: 20)])
        w.clampAll()
        for e in w.entities {
            XCTAssertGreaterThanOrEqual(e.y, 20)
            XCTAssertLessThanOrEqual(e.y, 100)
        }
    }

    /// #4 的补钳不得推进纵深插值器 —— 否则 30 帧的过渡会在 15 帧内走完。
    func testReclampDoesNotDoubleAdvanceBandLerp() {
        let w = makeWorld([entity(1, x: 300, y: 20)])
        w.clampAll()
        w.entities[0].x = 1000
        for i in 1...30 {
            w.clampAll()
            let m = w[1]!.band.current!.min
            XCTAssertEqual(m, 20 - 20.0 * Double(i) / 30.0, accuracy: 0.01,
                           "第 \(i) 帧的插值进度应恰为 i/30")
        }
    }

    /// #5 裁决：允许跳过敌人 —— 离地者不参与互推。
    func testAirborneEntityIsNotPushed() {
        var jumper = entity(1, x: 500); jumper.z = 40
        let w = makeWorld([jumper, entity(2, x: 510)])
        w.clampAll()
        XCTAssertEqual(w[1]!.x, 500, "跳跃中的角色不应被推开")
        XCTAssertEqual(w[2]!.x, 510, "地面角色也不应被空中角色推开")
    }

    func testGroundedPairStillPushesWhileAnotherIsAirborne() {
        var flying = entity(3, x: 505); flying.z = 60
        let w = makeWorld([entity(1, x: 500), entity(2, x: 515), flying])
        w.clampAll()
        XCTAssertNotEqual(w[1]!.x, 500, "两个地面角色之间仍要互推")
        XCTAssertEqual(w[3]!.x, 505, "空中的第三者不受影响")
    }
}
