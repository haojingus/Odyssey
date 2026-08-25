// 固定步长循环。对应 docs/02-实现规格书.md §2.1 与 §3.3 LOGIC_FPS。
//
// 逻辑固定 60Hz，与渲染帧率解耦。渲染可以是 30 / 60 / 120fps 或忽快忽慢，
// 逻辑帧数只由**真实经过的时间**决定 —— 这是格斗游戏帧数据能成立的前提：
// 「起手 6 帧」必须在任何设备上都是 6/60 秒。

public struct FixedTimestep: Equatable, Sendable {

    /// 逻辑帧率（§3.3 LOGIC_FPS，零自由度）
    public let fps: Int
    /// 单个逻辑帧的时长，秒
    public let dt: Double

    /// 单次 advance 允许追赶的最大逻辑帧数。
    /// 防「死亡螺旋」：一旦模拟比实时慢，追赶会让下一帧更慢，如此正反馈直到卡死。
    /// 超出部分**主动丢弃**并计入 droppedTime —— 宁可掉时间，不可卡死。
    public var maxStepsPerUpdate: Int

    private(set) var accumulator: Double = 0
    /// 自创建以来累计推进的逻辑帧数
    public private(set) var frameCount: Int = 0
    /// 因防死亡螺旋而被丢弃的时间总量，秒。持续 > 0 说明设备扛不住，应当降配。
    public private(set) var droppedTime: Double = 0

    public init(fps: Int = 60, maxStepsPerUpdate: Int = 5) {
        precondition(fps > 0, "fps 必须为正")
        precondition(maxStepsPerUpdate > 0, "maxStepsPerUpdate 必须为正")
        self.fps = fps
        self.dt = 1.0 / Double(fps)
        self.maxStepsPerUpdate = maxStepsPerUpdate
    }

    /// 喂入距上次调用经过的真实时间，返回本次应执行的逻辑帧数。
    /// 非正的 deltaTime 一律忽略（时钟回拨、首帧、暂停恢复）。
    @discardableResult
    public mutating func advance(deltaTime: Double) -> Int {
        guard deltaTime.isFinite, deltaTime > 0 else { return 0 }
        accumulator += deltaTime

        var steps = 0
        while accumulator >= dt && steps < maxStepsPerUpdate {
            accumulator -= dt
            steps += 1
        }
        if accumulator >= dt {                       // 仍然落后：丢弃整帧的余量
            let excess = accumulator - accumulator.truncatingRemainder(dividingBy: dt)
            droppedTime += excess
            accumulator -= excess
        }
        frameCount += steps
        return steps
    }

    /// 渲染插值系数，[0, 1)。渲染层用它在「上一逻辑帧」与「当前逻辑帧」之间插值，
    /// 避免逻辑 60Hz、画面 120Hz 时出现阶梯感。
    public var alpha: Double { accumulator / dt }

    public mutating func reset() {
        accumulator = 0; frameCount = 0; droppedTime = 0
    }
}
