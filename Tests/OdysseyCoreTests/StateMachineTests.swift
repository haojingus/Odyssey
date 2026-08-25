import XCTest
@testable import OdysseyCore

/// M0-4 状态机。逐条覆盖 §4.1 的转换表、§4.2 的优先级、§4.3 的取消与预输入。
final class StateMachineTests: XCTestCase {

    var snap: GameDataSnapshot!
    var ody: CharacterMeta!
    var c: Constants!

    override func setUpWithError() throws {
        snap = try GameData(root: DataTests.repoRoot).snapshot
        ody = try XCTUnwrap(snap.character("odysseus"))
        c = snap.constants
    }

    func sm(_ s: CharacterState) -> StateMachine { StateMachine(state: s) }

    /// 推进 n 帧（默认站在地面）
    func run(_ m: inout StateMachine, _ n: Int,
             grounded: Bool = true, vz: Double = 0) {
        for _ in 0..<n {
            m.tick(meta: ody, constants: c, context: StateContext(isGrounded: grounded, vz: vz))
        }
    }

    // MARK: - §4.1 / §4.2 表的一致性

    /// 每个「有动画」的状态都必须在 meta.json 里找得到对应动作组。
    func testEveryAnimatedStateHasAnAction() {
        var missing: [String] = []
        for s in CharacterState.allCases where s.hasAnimation {
            if ody.action(s.rawValue) == nil { missing.append(s.rawValue) }
        }
        // 已知缺口（规格问题 #7）：parrySuccess 在 §4.1 有状态，
        // 但美术规格 §3.3 的 actionId 枚举里没有它，占位素材也未产出。
        XCTAssertEqual(missing.sorted(), ["parrysuccess", "victory"],
                       "除已知缺口外，所有状态都应有动画组；实际缺少 \(missing)")
    }

    func testPriorityOrderingMatchesSpec() {
        XCTAssertLessThan(CharacterState.idle.priority,   CharacterState.dash.priority)
        XCTAssertLessThan(CharacterState.dash.priority,   CharacterState.atk1.priority)
        XCTAssertLessThan(CharacterState.atk1.priority,   CharacterState.grab.priority)
        XCTAssertLessThan(CharacterState.grab.priority,   CharacterState.hurt.priority)
        XCTAssertLessThan(CharacterState.hurt.priority,   CharacterState.standup.priority)
        XCTAssertLessThan(CharacterState.standup.priority, CharacterState.special.priority)
        XCTAssertLessThan(CharacterState.special.priority, CharacterState.death.priority)
    }

    // MARK: - 可打断性（§4.1）

    func testIdleIsInterruptibleByAnything() {
        for target in [CharacterState.walk, .dash, .atk1, .grab, .special, .parry] {
            var m = sm(.idle)
            XCTAssertTrue(m.request(target, meta: ody, constants: c),
                          "idle 应可被 \(target.rawValue) 打断")
            XCTAssertEqual(m.state, target)
            XCTAssertEqual(m.frame, 1, "进入新状态后帧号须重置为 1")
        }
    }

    func testAttackIsNotInterruptibleByMovement() {
        var m = sm(.atk1)
        XCTAssertFalse(m.request(.walk, meta: ody, constants: c), "攻击中不得被移动打断")
        XCTAssertEqual(m.state, .atk1)
    }

    func testAttackIsInterruptibleByHurt() {
        var m = sm(.atk1)
        XCTAssertTrue(m.request(.hurt, meta: ody, constants: c), "「仅受击」意味着受击必须能打断")
        XCTAssertEqual(m.state, .hurt)
    }

    func testStandupIsInvincibleEvenAgainstHurt() {
        var m = sm(.standup)
        XCTAssertFalse(m.request(.hurt, meta: ody, constants: c),
                       "起身带无敌帧，受击不得打断（§4.1「不可」）")
        XCTAssertEqual(m.state, .standup)
    }

    func testSpecialCannotBeInterruptedEvenByHurt() {
        var m = sm(.special)
        XCTAssertFalse(m.request(.hurt, meta: ody, constants: c),
                       "必杀全程无敌，连受击也不打断")
    }

    func testDeathForcedOverridesEverything() {
        for s in [CharacterState.idle, .atk1, .standup, .special, .grab] {
            var m = sm(s)
            XCTAssertTrue(m.request(.death, meta: ody, constants: c, forced: true),
                          "死亡应能强制打断 \(s.rawValue)")
            XCTAssertEqual(m.state, .death)
        }
    }

    func testForcedStillRespectsPriority() {
        var m = sm(.death)
        XCTAssertFalse(m.request(.hurt, meta: ody, constants: c, forced: true),
                       "强制也不能把死亡降级成受击")
    }

    // MARK: - 取消窗口（§4.3）

    func testCancelWindowIsClosedBeforeCancelFrom() throws {
        let a = try XCTUnwrap(ody.action("atk1"))
        let from = try XCTUnwrap(a.cancelFrom)
        var m = sm(.atk1)
        run(&m, from - 2)                       // 停在 cancelFrom - 1
        XCTAssertEqual(m.frame, from - 1)
        XCTAssertFalse(m.cancelOpen(into: .atk2, meta: ody), "cancelFrom 之前窗口须关闭")
    }

    func testCancelWindowOpensAtCancelFromForWhitelistedTargetsOnly() throws {
        let a = try XCTUnwrap(ody.action("atk1"))
        let from = try XCTUnwrap(a.cancelFrom)
        var m = sm(.atk1)
        run(&m, from - 1)
        XCTAssertEqual(m.frame, from)
        XCTAssertTrue(m.cancelOpen(into: .atk2, meta: ody), "atk2 在白名单内")
        XCTAssertFalse(m.cancelOpen(into: .atk3, meta: ody), "atk3 不在 atk1 的白名单内")
        XCTAssertTrue(m.request(.atk2, meta: ody, constants: c))
        XCTAssertEqual(m.state, .atk2)
    }

    // MARK: - 预输入（§4.3）—— 验收标准

    /// 验收：在 cancelFrom − MOVE_BUFFER_WINDOW 帧按下，必须在 cancelFrom 触发。
    func testPrebufferFiresExactlyAtCancelFrom() throws {
        let from = try XCTUnwrap(ody.action("atk1")?.cancelFrom)
        let w = c.MOVE_BUFFER_WINDOW
        var m = sm(.atk1)
        run(&m, from - w - 1)
        XCTAssertEqual(m.frame, from - w, "应停在 cancelFrom − \(w)")

        XCTAssertFalse(m.request(.atk2, meta: ody, constants: c), "此刻窗口未开，应被拒")
        XCTAssertEqual(m.buffered, .atk2, "被拒的请求须进入预输入槽")

        for i in 1..<w {                        // 推进到 cancelFrom − 1
            run(&m, 1)
            XCTAssertEqual(m.state, .atk1, "第 \(i) 帧还不该触发")
        }
        run(&m, 1)
        XCTAssertEqual(m.state, .atk2, "到达 cancelFrom 必须触发预输入")
        XCTAssertEqual(m.frame, 1)
        XCTAssertNil(m.buffered, "兑现后预输入槽须清空")
    }

    /// 早于窗口一帧按下的输入必须过期，不得触发。
    func testPrebufferExpiresIfPressedTooEarly() throws {
        let from = try XCTUnwrap(ody.action("atk1")?.cancelFrom)
        let w = c.MOVE_BUFFER_WINDOW
        var m = sm(.atk1)
        run(&m, from - w - 2)
        m.request(.atk2, meta: ody, constants: c)
        XCTAssertEqual(m.buffered, .atk2)
        run(&m, w + 1)
        XCTAssertNil(m.buffered, "超过 \(w) 帧的预输入必须过期")
        XCTAssertEqual(m.state, .atk1, "过期的预输入不得触发")
    }

    func testPrebufferHoldsOnlyOneIntentAndNewestWins() {
        var m = sm(.atk1)
        run(&m, 2)
        m.request(.atk2, meta: ody, constants: c)
        m.request(.dash, meta: ody, constants: c)
        XCTAssertEqual(m.buffered, .dash, "预输入槽只存一个，新输入覆盖旧的")
    }

    // MARK: - 自动结束（§4.1「结束后转向」）

    /// 状态帧必须单调递增：动画播完只是「画面停在末帧」，逻辑计时不能跟着停，
    /// 否则 grab 超时、down 计时这类状态会永久卡死。
    func testStateFrameKeepsCountingAfterAnimationEnds() throws {
        let a = try XCTUnwrap(ody.action("grab"))
        var m = sm(.grab)
        run(&m, a.totalLogicFrames + 30)
        XCTAssertEqual(m.frame, a.totalLogicFrames + 31, "grab 无 onEnd，状态帧须继续累加")
        XCTAssertEqual(a.imageIndex(atLogicFrame: m.frame), a.frames.count - 1,
                       "但动画须停在末帧")
    }

    func testNonLoopingActionEndsIntoOnEnd() throws {
        let total = try XCTUnwrap(ody.action("atk1")?.totalLogicFrames)
        var m = sm(.atk1)
        run(&m, total - 1)
        XCTAssertEqual(m.state, .atk1, "末帧仍应停留")
        run(&m, 1)
        XCTAssertEqual(m.state, .idle, "播完应转 idle")
    }

    func testLoopingActionNeverAutoEnds() {
        var m = sm(.idle)
        run(&m, 500)
        XCTAssertEqual(m.state, .idle, "循环动作不得自动结束")
    }

    func testLaunchChainFallsThroughToDown() throws {
        var m = sm(.launch)
        run(&m, try XCTUnwrap(ody.action("launch")?.totalLogicFrames))
        XCTAssertEqual(m.state, .air, "launch → air")

        m = sm(.bounce)
        run(&m, try XCTUnwrap(ody.action("bounce")?.totalLogicFrames))
        XCTAssertEqual(m.state, .down, "bounce → down")
    }

    /// §4.1 的受击链 launch → air → bounce → down 必须能走完。
    /// air 是循环状态且无 onEnd，若没有「落地 → bounce」这条，角色会被击飞后永久卡死。
    func testHurtAirborneChainCompletesOnLanding() throws {
        var m = sm(.launch)
        run(&m, try XCTUnwrap(ody.action("launch")?.totalLogicFrames), grounded: false, vz: -2)
        XCTAssertEqual(m.state, .air)

        run(&m, 30, grounded: false, vz: -4)
        XCTAssertEqual(m.state, .air, "还在空中时应停留 air")

        run(&m, 1, grounded: true, vz: 0)
        XCTAssertEqual(m.state, .bounce, "落地必须进入 bounce")

        run(&m, try XCTUnwrap(ody.action("bounce")?.totalLogicFrames))
        XCTAssertEqual(m.state, .down)
        run(&m, c.DOWN_FRAMES)
        XCTAssertEqual(m.state, .standup)
        run(&m, try XCTUnwrap(ody.action("standup")?.totalLogicFrames))
        XCTAssertEqual(m.state, .idle, "整条受击链必须能走回 idle")
    }

    func testThrownLandsIntoBounce() {
        var m = sm(.thrown)
        run(&m, 10, grounded: false, vz: -3)
        XCTAssertEqual(m.state, .thrown)
        run(&m, 1, grounded: true)
        XCTAssertEqual(m.state, .bounce, "§4.1：thrown 落地 → bounce")
    }

    func testDownStandsUpAfterDownFrames() {
        var m = sm(.down)
        run(&m, c.DOWN_FRAMES - 1)
        XCTAssertEqual(m.state, .down)
        run(&m, 1)
        XCTAssertEqual(m.state, .standup, "倒地满 DOWN_FRAMES 后起身")
    }

    func testGrabTimesOutIntoGroundThrow() {
        var m = sm(.grab)
        run(&m, c.GRAB_TIMEOUT - 1)
        XCTAssertEqual(m.state, .grab)
        run(&m, 1)
        XCTAssertEqual(m.state, .throwD, "抓住后无输入 3 秒自动砸地（§4.1）")
    }

    // MARK: - 跳跃链（由 z / vz 驱动）

    func testJumpChainProgressesWithVelocity() {
        var m = sm(.jumpUp)
        run(&m, 1, grounded: false, vz: 5)
        XCTAssertEqual(m.state, .jumpUp, "上升中停留 jumpUp")
        run(&m, 1, grounded: false, vz: -0.1)
        XCTAssertEqual(m.state, .jumpTop, "速度转负进入顶点")
        run(&m, 1, grounded: false, vz: -3)
        XCTAssertEqual(m.state, .jumpFall, "继续下落进入 jumpFall")
        run(&m, 1, grounded: true, vz: 0)
        XCTAssertEqual(m.state, .jumpLand, "落地进入 jumpLand")
        run(&m, 20)
        XCTAssertEqual(m.state, .idle, "落地动作播完转 idle")
    }

    /// 起跳那一帧 z 还是 0 但 vz 向上，不得被误判成落地。
    func testTakeoffFrameIsNotMistakenForLanding() {
        for st in [CharacterState.jumpUp, .jumpAtk] {
            var m = sm(st)
            run(&m, 1, grounded: true, vz: 9.5)
            XCTAssertNotEqual(m.state, .jumpLand,
                              "\(st.rawValue) 起跳帧（z=0, vz>0）不得判为落地")
        }
    }

    /// chargeHold 松手进入 chargeRel 是状态自身的出口，不受「仅受击可打断」约束。
    func testChargeHoldExitsIntoReleaseOnDemand() {
        var m = sm(.chargeHold)
        run(&m, 40)
        XCTAssertEqual(m.state, .chargeHold, "蓄力应一直保持")
        XCTAssertTrue(m.request(.chargeRel, meta: ody, constants: c), "松手必须能释放")
        XCTAssertEqual(m.state, .chargeRel)
    }

    func testChargeHoldStillRejectsUnrelatedRequests() {
        var m = sm(.chargeHold)
        XCTAssertFalse(m.request(.walk, meta: ody, constants: c), "蓄力中不得直接走开")
        XCTAssertTrue(m.request(.hurt, meta: ody, constants: c), "但受击仍能打断")
    }

    func testLandingPreemptsAnyAirborneState() {
        for s in [CharacterState.jumpUp, .jumpTop, .jumpFall, .jumpAtk] {
            var m = sm(s)
            run(&m, 1, grounded: true, vz: -2)
            XCTAssertEqual(m.state, .jumpLand, "\(s.rawValue) 落地应直接进 jumpLand")
        }
    }

    func testJumpAttackDoesNotLeaveChainWhileAirborne() {
        var m = sm(.jumpAtk)
        run(&m, 3, grounded: false, vz: -2)
        XCTAssertTrue([.jumpAtk, .jumpFall].contains(m.state),
                      "空中攻击播完应回落到 jumpFall，实际 \(m.state.rawValue)")
    }

    /// 裁决 #9：跳跃链三态都必须能进入空中攻击。
    func testJumpChainCanEnterJumpAttack() {
        for st in [CharacterState.jumpUp, .jumpTop, .jumpFall] {
            var m = sm(st)
            run(&m, 1, grounded: false, vz: 2)
            XCTAssertTrue(m.request(.jumpAtk, meta: ody, constants: c),
                          "\(st.rawValue) 应可进入空中攻击")
            XCTAssertEqual(m.state, .jumpAtk)
        }
    }

    func testJumpAttackCannotBeRepeated() {
        var m = sm(.jumpAtk)
        run(&m, 2, grounded: false, vz: -1)
        XCTAssertFalse(m.request(.jumpAtk, meta: ody, constants: c),
                       "空中攻击不得连发（jumpatk 自身无取消窗口）")
    }

    // MARK: - 动画取帧

    /// 状态机的 frame 必须能正确映射到该动作的图序号。
    func testFrameMapsToCorrectImage() throws {
        let a = try XCTUnwrap(ody.action("atk1"))
        var m = sm(.atk1)
        XCTAssertEqual(a.imageIndex(atLogicFrame: m.frame), 0)
        run(&m, 6)                              // frame = 7，正是判定帧
        XCTAssertEqual(m.frame, 7)
        XCTAssertTrue(a.frame(atLogicFrame: m.frame).isActive, "第 7 逻辑帧应是判定帧")
    }
}
