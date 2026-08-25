// 设备无关的输入状态与环形缓冲。对应 docs/02-实现规格书.md §5.1。
//
// 触屏、手柄、键盘三种输入在 App 层归一化成同一个 InputState，
// 战斗层只认这个结构 —— 这是「以后加手柄与双人不需要改动任何战斗逻辑」的前提。

public struct InputState: Equatable, Sendable {
    /// 横向，-1.0 … +1.0（模拟量）
    public var dirX: Double = 0
    /// 纵深，-1.0 … +1.0，向屏幕内为正
    public var dirY: Double = 0
    public var attack:  Bool = false
    public var jump:    Bool = false
    public var special: Bool = false
    /// 触屏为双指点击；手柄为 攻击+跳跃 同时
    public var parry:   Bool = false
    public var ranged:  Bool = false

    public init(dirX: Double = 0, dirY: Double = 0, attack: Bool = false, jump: Bool = false,
                special: Bool = false, parry: Bool = false, ranged: Bool = false) {
        self.dirX = dirX; self.dirY = dirY; self.attack = attack; self.jump = jump
        self.special = special; self.parry = parry; self.ranged = ranged
    }

    public static let neutral = InputState()
}

/// 定长环形缓冲。**存原始状态，不存解析结果**（§5.1）——
/// 指令解析每帧重新读取缓冲，这样阈值可以热调而不需要重放输入。
public struct InputBuffer: Equatable, Sendable {
    public let capacity: Int
    private var ring: [InputState]
    private var head: Int = 0
    /// 累计写入的帧数（可超过 capacity）
    public private(set) var written: Int = 0

    public init(capacity: Int = 20) {
        precondition(capacity > 1, "缓冲长度至少为 2")
        self.capacity = capacity
        self.ring = Array(repeating: .neutral, count: capacity)
    }

    public mutating func push(_ s: InputState) {
        ring[head] = s
        head = (head + 1) % capacity
        written += 1
    }

    /// 回看第 n 帧的输入。n = 0 是最新的一帧。超出已写入范围或容量时返回 nil。
    public subscript(ago n: Int) -> InputState? {
        guard n >= 0, n < capacity, n < written else { return nil }
        return ring[(head - 1 - n + capacity * 2) % capacity]
    }

    /// 最新一帧；缓冲为空时返回 neutral
    public var current: InputState { self[ago: 0] ?? .neutral }

    public mutating func clear() {
        ring = Array(repeating: .neutral, count: capacity)
        head = 0; written = 0
    }
}
