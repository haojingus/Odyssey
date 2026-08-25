// OdysseyCore —— 战斗核心逻辑层
//
// 硬约束（docs/02-实现规格书.md §1.1）：
//   本 target 不得 import SpriteKit / UIKit / AppKit / CoreGraphics。
//   它必须在 Linux 上编译并通过 XCTest。
//
// 这里只留一个编译哨兵，真正的实现按 AGENTS.md 的任务卡逐张添加。

public enum Odyssey {
    /// 逻辑帧率，固定步长（§3.3 LOGIC_FPS，零自由度）
    public static let logicFPS: Int = 60
    /// 设计高度，竖向锁定（§3.3 DESIGN_HEIGHT，零自由度）
    public static let designHeight: Int = 540
}
