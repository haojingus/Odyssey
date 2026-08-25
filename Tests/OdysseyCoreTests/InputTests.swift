import XCTest
@testable import OdysseyCore

/// M0-5 输入层。全部用构造的输入序列断言解析结果，不依赖任何设备。
final class InputTests: XCTestCase {

    var c: Constants!
    override func setUpWithError() throws {
        c = try GameData(root: DataTests.repoRoot).snapshot.constants
    }

    /// 依次喂入序列，返回每帧解析出的指令
    func feed(_ seq: [InputState], ctx: InputContext = InputContext()) -> [[Command]] {
        var p = InputParser(capacity: c.INPUT_BUFFER_LEN)
        return seq.map { p.feed($0, constants: c, context: ctx) }
    }
    func dir(_ x: Double) -> InputState { InputState(dirX: x) }
    let atk = InputState(attack: true)
    let none = InputState.neutral

    // MARK: - 环形缓冲

    func testRingBufferReadsBackInOrder() {
        var b = InputBuffer(capacity: 4)
        for i in 1...3 { b.push(dir(Double(i))) }
        XCTAssertEqual(b[ago: 0]?.dirX, 3)
        XCTAssertEqual(b[ago: 1]?.dirX, 2)
        XCTAssertEqual(b[ago: 2]?.dirX, 1)
        XCTAssertNil(b[ago: 3], "超出已写入范围应返回 nil")
    }

    func testRingBufferWrapsAndDropsOldest() {
        var b = InputBuffer(capacity: 3)
        for i in 1...5 { b.push(dir(Double(i))) }
        XCTAssertEqual(b[ago: 0]?.dirX, 5)
        XCTAssertEqual(b[ago: 2]?.dirX, 3)
        XCTAssertNil(b[ago: 3], "超出容量应返回 nil，不得读到脏数据")
        XCTAssertEqual(b.written, 5)
    }

    func testBufferCapacityMatchesSpec() {
        XCTAssertEqual(c.INPUT_BUFFER_LEN, 20, "§3.3 规定 20 帧")
        XCTAssertGreaterThan(c.INPUT_BUFFER_LEN, c.DOUBLE_TAP_WINDOW,
                             "缓冲必须装得下双击窗口")
        XCTAssertGreaterThan(c.INPUT_BUFFER_LEN, c.MOVE_BUFFER_WINDOW,
                             "缓冲必须装得下预输入窗口")
    }

    // MARK: - 移动与死区

    func testDeadzoneSuppressesTinyStickDrift() {
        let out = feed([dir(0.2), dir(0.19), dir(-0.2), dir(0.21)])
        XCTAssertTrue(out[0].isEmpty, "恰好 0.2 不算移动（死区是 > 0.2）")
        XCTAssertTrue(out[1].isEmpty)
        XCTAssertTrue(out[2].isEmpty)
        XCTAssertEqual(out[3], [.move(x: 0.21, y: 0)], "越过死区才算移动")
    }

    func testDepthMovementIsReported() {
        let out = feed([InputState(dirX: 0, dirY: -0.8)])
        XCTAssertEqual(out[0], [.move(x: 0, y: -0.8)])
    }

    // MARK: - 冲刺双击 —— 验收标准

    /// 构造「点 → 回中 gap 帧 → 再点」，两次点击相距 gap+1 帧。
    func dashSeq(gap: Int) -> [InputState] {
        [none, dir(1)] + Array(repeating: none, count: gap) + [dir(1)]
    }
    func dashDetected(gap: Int) -> Bool {
        feed(dashSeq(gap: gap)).last!.contains(.dash(direction: 1))
    }

    /// 验收：双击在 12 帧内识别、13 帧不识别。
    func testDoubleTapWindowBoundary() {
        XCTAssertEqual(c.DOUBLE_TAP_WINDOW, 12)
        XCTAssertTrue(dashDetected(gap: 11),  "两次点击相距 12 帧，必须识别")
        XCTAssertFalse(dashDetected(gap: 12), "相距 13 帧，必须不识别")
    }

    func testDoubleTapRecognisedThroughoutWindow() {
        // gap 至少为 1：中间没有回中帧就不是双击，是「按住」
        XCTAssertFalse(dashDetected(gap: 0), "两帧连续推到底是按住，不是双击")
        for gap in 1...11 {
            XCTAssertTrue(dashDetected(gap: gap), "相距 \(gap + 1) 帧应识别")
        }
        for gap in 12...16 {
            XCTAssertFalse(dashDetected(gap: gap), "相距 \(gap + 1) 帧不应识别")
        }
    }

    func testHoldingDirectionIsNotADash() {
        let out = feed([none] + Array(repeating: dir(1), count: 15))
        XCTAssertFalse(out.contains { $0.contains(.dash(direction: 1)) },
                       "一直推着摇杆不是双击")
    }

    func testTapsMustReturnToCentreBetween() {
        // 中间只回到 0.5（未低于死区 0.2），不算两次独立点击
        let seq: [InputState] = [none, dir(1), dir(0.5), dir(0.5), dir(1)]
        XCTAssertFalse(feed(seq).last!.contains(.dash(direction: 1)),
                       "没回中就不构成双击")
    }

    func testOppositeDirectionTapsDoNotDash() {
        let seq: [InputState] = [none, dir(-1), none, none, dir(1)]
        let out = feed(seq).last!
        XCTAssertFalse(out.contains(.dash(direction: 1)))
        XCTAssertFalse(out.contains(.dash(direction: -1)))
    }

    func testDashDirectionFollowsStick() {
        XCTAssertTrue(feed([none, dir(-1), none, none, dir(-1)]).last!
                        .contains(.dash(direction: -1)))
    }

    // MARK: - 普攻与蓄力

    func testAttackFiresOnRisingEdgeOnly() {
        let out = feed([none, atk, atk, atk, none, atk])
        XCTAssertEqual(out[1].filter { $0 == .attack }.count, 1)
        XCTAssertFalse(out[2].contains(.attack), "按住不得连发")
        XCTAssertFalse(out[3].contains(.attack))
        XCTAssertTrue(out[5].contains(.attack), "松开再按是新的上升沿")
    }

    func testChargeStartsExactlyAtThresholdAndOnlyOnce() {
        let out = feed([none] + Array(repeating: atk, count: 30))
        let starts = out.enumerated().filter { $0.element.contains(.chargeStart) }
        XCTAssertEqual(starts.count, 1, "chargeStart 只能报一次")
        XCTAssertEqual(starts.first?.offset, c.CHARGE_T1, "第 \(c.CHARGE_T1) 帧进入蓄力")
    }

    func testChargeTiers() {
        func tierAfter(_ n: Int) -> Int? {
            let out = feed([none] + Array(repeating: atk, count: n) + [none])
            for cmd in out.last! { if case .chargeRelease(let t) = cmd { return t } }
            return nil
        }
        XCTAssertNil(tierAfter(c.CHARGE_T1 - 1), "不足 T1 只是普攻，无蓄力释放")
        XCTAssertEqual(tierAfter(c.CHARGE_T1), 1)
        XCTAssertEqual(tierAfter(c.CHARGE_T2 - 1), 1)
        XCTAssertEqual(tierAfter(c.CHARGE_T2), 2)
        XCTAssertEqual(tierAfter(c.CHARGE_T3 - 1), 2)
        XCTAssertEqual(tierAfter(c.CHARGE_T3), 3)
        XCTAssertEqual(tierAfter(c.CHARGE_T3 + 60), 3, "超过满蓄仍是 3 档")
    }

    /// 满蓄需要 60 帧历史，而缓冲只有 20 帧 —— 蓄力必须靠独立计数（规格问题 #10）。
    func testFullChargeExceedsBufferLength() {
        XCTAssertGreaterThan(c.CHARGE_T3, c.INPUT_BUFFER_LEN,
                             "满蓄阈值超出缓冲长度，故解析不可能完全无状态")
        var p = InputParser(capacity: c.INPUT_BUFFER_LEN)
        for _ in 0..<c.CHARGE_T3 { _ = p.feed(atk, constants: c) }
        XCTAssertEqual(p.chargeFrames, c.CHARGE_T3, "计数器须跨越缓冲长度继续累加")
    }

    func testChargeResetsAfterRelease() {
        var p = InputParser(capacity: c.INPUT_BUFFER_LEN)
        for _ in 0..<25 { _ = p.feed(atk, constants: c) }
        _ = p.feed(none, constants: c)
        XCTAssertEqual(p.chargeFrames, 0, "松手后计数须归零")
    }

    // MARK: - 抓取

    func testAttackBecomesGrabWhenTargetInReach() {
        let out = feed([none, atk], ctx: InputContext(hasGrabTarget: true))
        XCTAssertTrue(out[1].contains(.grab), "贴身普攻自动替换为抓取")
        XCTAssertFalse(out[1].contains(.attack), "不得同时产出普攻")
    }

    func testThrowDirectionFollowsStickRelativeToFacing() {
        XCTAssertEqual(InputParser.throwDirection(dirX:  1, facing:  1), .throwF)
        XCTAssertEqual(InputParser.throwDirection(dirX: -1, facing:  1), .throwB)
        XCTAssertEqual(InputParser.throwDirection(dirX: -1, facing: -1), .throwF, "朝左时向左即前投")
        XCTAssertEqual(InputParser.throwDirection(dirX:  1, facing: -1), .throwB)
        XCTAssertEqual(InputParser.throwDirection(dirX: 0.1, facing: 1), .throwD, "死区内视为无输入")
    }

    // MARK: - 其余按键

    func testJumpParryRangedFireOnRisingEdge() {
        let seq = [none,
                   InputState(jump: true), InputState(jump: true),
                   InputState(parry: true), InputState(parry: true),
                   InputState(ranged: true)]
        let out = feed(seq)
        XCTAssertEqual(out[1], [.jump])
        XCTAssertTrue(out[2].isEmpty, "按住不得连发")
        XCTAssertEqual(out[3], [.parry])
        XCTAssertTrue(out[4].isEmpty)
        XCTAssertEqual(out[5], [.ranged])
    }

    func testSpecialIsGatedByResource() {
        let blocked = feed([none, InputState(special: true)],
                           ctx: InputContext(canSpecial: false))
        XCTAssertFalse(blocked[1].contains(.special), "血量不足不得发必杀")
        let ok = feed([none, InputState(special: true)],
                      ctx: InputContext(canSpecial: true))
        XCTAssertTrue(ok[1].contains(.special))
    }

    // MARK: - 组合

    /// 同一帧可以同时产出多条指令（移动 + 攻击），互不吞没。
    func testSimultaneousCommandsCoexist() {
        let out = feed([none, InputState(dirX: 0.9, attack: true, jump: true)])
        XCTAssertTrue(out[1].contains(.move(x: 0.9, y: 0)))
        XCTAssertTrue(out[1].contains(.attack))
        XCTAssertTrue(out[1].contains(.jump))
    }

    func testResetClearsHistory() {
        var p = InputParser(capacity: c.INPUT_BUFFER_LEN)
        for _ in 0..<10 { _ = p.feed(atk, constants: c) }
        p.reset()
        XCTAssertEqual(p.chargeFrames, 0)
        XCTAssertEqual(p.buffer.written, 0)
        XCTAssertTrue(p.feed(atk, constants: c).contains(.attack),
                      "重置后第一次按键仍应是上升沿")
    }
}
