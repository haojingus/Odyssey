import XCTest
@testable import OdysseyCore

/// M0-1 固定步长循环。核心断言：**逻辑帧数只由真实经过的时间决定**，
/// 与渲染帧率、delta 是否均匀、是否掉帧全都无关。
final class FixedTimestepTests: XCTestCase {

    /// 确定性伪随机（LCG），保证「不均匀 delta」的测试可复现
    struct LCG {
        var s: UInt64 = 0x2545F4914F6CDD1D
        mutating func next() -> Double {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Double(s >> 11) / Double(UInt64(1) << 53)
        }
    }

    func testUniform60fpsGivesExactly60Steps() {
        var ts = FixedTimestep()
        var total = 0
        for _ in 0..<60 { total += ts.advance(deltaTime: 1.0 / 60) }
        XCTAssertEqual(total, 60)
        XCTAssertEqual(ts.frameCount, 60)
        XCTAssertEqual(ts.droppedTime, 0)
    }

    /// 渲染 30fps：每次渲染帧应推进 2 个逻辑帧，一秒仍是 60。
    func testRenderingAt30fpsStillGives60LogicFrames() {
        var ts = FixedTimestep()
        var total = 0
        for _ in 0..<30 { total += ts.advance(deltaTime: 1.0 / 30) }
        XCTAssertEqual(total, 60, "渲染掉到 30fps，逻辑帧数不得跟着掉")
    }

    /// 渲染 144fps：多数帧推进 0 步，偶尔 1 步，一秒仍是 60。
    func testRenderingAt144fpsStillGives60LogicFrames() {
        var ts = FixedTimestep()
        var total = 0
        for _ in 0..<144 { total += ts.advance(deltaTime: 1.0 / 144) }
        XCTAssertEqual(Double(total), 60, accuracy: 1, "高刷屏不得让逻辑跑快")
    }

    /// 验收标准：喂入不均匀的 delta，一秒仍为 60 逻辑帧（±1）。
    func testUnevenDeltasStillGive60PerSecond() {
        var ts = FixedTimestep()
        var rng = LCG()
        var elapsed = 0.0, total = 0
        while elapsed < 1.0 {
            let d = min(0.001 + rng.next() * 0.05, 1.0 - elapsed)   // 1ms ~ 51ms 抖动
            elapsed += d
            total += ts.advance(deltaTime: d)
        }
        XCTAssertEqual(Double(total), 60, accuracy: 1,
                       "不均匀 delta 下一秒仍应是 60 逻辑帧，实际 \(total)")
    }

    /// 最关键的一条：长时间运行**不得累积漂移**。
    /// 若实现用「每次 advance 推一步」或浮点累加有偏，60 秒后会明显偏离 3600。
    func testNoDriftOverSixtySeconds() {
        var ts = FixedTimestep()
        var rng = LCG()
        var elapsed = 0.0
        while elapsed < 60.0 {
            let d = min(0.004 + rng.next() * 0.028, 60.0 - elapsed)
            elapsed += d
            ts.advance(deltaTime: d)
        }
        XCTAssertEqual(Double(ts.frameCount), 3600, accuracy: 2,
                       "60 秒应推进 3600 逻辑帧，实际 \(ts.frameCount)")
        XCTAssertEqual(ts.droppedTime, 0, "正常负载下不应丢帧")
    }

    // MARK: - 死亡螺旋防护

    func testHugeDeltaIsClampedAndReported() {
        var ts = FixedTimestep(maxStepsPerUpdate: 5)
        let steps = ts.advance(deltaTime: 10.0)      // 应用被挂起 10 秒
        XCTAssertEqual(steps, 5, "单次追赶不得超过 maxStepsPerUpdate")
        // 丢弃量 = 总时长 − 已追赶的 5 帧，容差一帧（fmod 的浮点边界会差一帧）
        XCTAssertEqual(ts.droppedTime, 10.0 - 5 * ts.dt, accuracy: ts.dt,
                       "丢弃的时间须如实计入")
        XCTAssertLessThan(ts.alpha, 1.0, "丢弃后累加器必须回到不足一帧")
        // 时间守恒：推进的 + 丢弃的 + 留存的 = 喂进去的
        XCTAssertEqual(Double(steps) * ts.dt + ts.droppedTime + ts.alpha * ts.dt, 10.0,
                       accuracy: 1e-9, "时间不得凭空消失或多出")
    }

    func testDroppedTimeIsWholeFramesOnly() {
        var ts = FixedTimestep(maxStepsPerUpdate: 1)
        ts.advance(deltaTime: 1.0)
        // 丢弃量应是 dt 的整数倍，余下不足一帧的部分留在累加器里
        XCTAssertEqual(ts.droppedTime.truncatingRemainder(dividingBy: ts.dt), 0, accuracy: 1e-9)
        XCTAssertLessThan(ts.alpha, 1.0)
    }

    func testRecoversAfterStallWithoutSpiral() {
        var ts = FixedTimestep(maxStepsPerUpdate: 5)
        ts.advance(deltaTime: 3.0)                   // 一次长卡顿
        let dropped = ts.droppedTime
        var total = 0
        for _ in 0..<60 { total += ts.advance(deltaTime: 1.0 / 60) }
        XCTAssertEqual(total, 60, "卡顿之后必须立刻回到正常节奏")
        XCTAssertEqual(ts.droppedTime, dropped, "恢复期不应再丢帧")
    }

    // MARK: - 边界

    func testNonPositiveOrInvalidDeltaIsIgnored() {
        var ts = FixedTimestep()
        XCTAssertEqual(ts.advance(deltaTime: 0), 0)
        XCTAssertEqual(ts.advance(deltaTime: -1), 0, "时钟回拨不得倒推逻辑帧")
        XCTAssertEqual(ts.advance(deltaTime: .nan), 0)
        XCTAssertEqual(ts.advance(deltaTime: .infinity), 0)
        XCTAssertEqual(ts.frameCount, 0)
    }

    func testAlphaStaysInUnitRange() {
        var ts = FixedTimestep()
        var rng = LCG()
        for _ in 0..<500 {
            ts.advance(deltaTime: rng.next() * 0.04)
            XCTAssertGreaterThanOrEqual(ts.alpha, 0)
            XCTAssertLessThan(ts.alpha, 1.0, "插值系数必须落在 [0,1)")
        }
    }

    func testResetClearsEverything() {
        var ts = FixedTimestep()
        ts.advance(deltaTime: 5.0)
        ts.reset()
        XCTAssertEqual(ts.frameCount, 0)
        XCTAssertEqual(ts.droppedTime, 0)
        XCTAssertEqual(ts.alpha, 0)
    }

    // MARK: - 与世界联动（端到端）

    /// 渲染层再怎么抖，世界推进的物理结果都必须一致。
    /// 同一段跳跃：一次按均匀 60fps 驱动，一次按不均匀 delta 驱动，落点必须相同。
    func testWorldAdvancesIdenticallyRegardlessOfRenderCadence() throws {
        let snap = try GameData(root: DataTests.repoRoot).snapshot
        let stage = try XCTUnwrap(snap.stage("troy_night"))
        let ody = try XCTUnwrap(snap.character("odysseus"))

        func run(deltas: [Double]) -> (x: Double, z: Double, frames: Int) {
            var e = Entity(id: 1, team: .player, x: 400, y: 60,
                           depthRadius: Double(ody.depthRadius))
            e.vz = ody.jumpV0; e.moveX = ody.walkSpeed
            let w = World(stage: stage, constants: snap.constants,
                          viewport: Viewport(left: 0, width: 1170), entities: [e])
            var ts = FixedTimestep()
            for d in deltas {
                for _ in 0..<ts.advance(deltaTime: d) {
                    w.entities[0].moveX = ody.walkSpeed
                    w.step()
                }
            }
            return (w[1]!.x, w[1]!.z, ts.frameCount)
        }

        var rng = LCG()
        let uneven = (0..<200).map { _ in 0.002 + rng.next() * 0.03 }
        let smooth = [Double](repeating: 1.0 / 60, count: Int(uneven.reduce(0, +) * 60))

        let a = run(deltas: smooth), b = run(deltas: uneven)
        XCTAssertEqual(a.frames, b.frames, accuracy: 1)
        XCTAssertEqual(a.x, b.x, accuracy: ody.walkSpeed * 1.5,
                       "渲染节奏不得改变世界的推进结果")
        XCTAssertEqual(a.z, b.z, accuracy: 0.001)
    }
}
