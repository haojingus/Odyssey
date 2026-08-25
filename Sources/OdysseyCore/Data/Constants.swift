// 全局常量。对应 docs/02-实现规格书.md §3.3 / §3.4。
// 标记「零自由度」的项不得改；数值项可调，改后须回写文档。

public struct Constants: Codable, Equatable, Sendable {
    // 零自由度
    public var LOGIC_FPS: Int
    public var DESIGN_HEIGHT: Int
    public var DESIGN_WIDTH_MIN: Int
    public var DESIGN_WIDTH_MAX: Int
    public var GROUND_BASE_Y: Int
    public var WALK_BAND_H: Int
    public var BODY_UNIT: Int
    public var PUSH_WIDTH: Int
    // 可调
    public var GRAVITY: Double
    public var DEPTH_SPEED_RATIO: Double
    public var KNOCK_DECAY: Double
    public var KNOCK_STOP: Double
    public var CAM_DEADZONE_W: Int
    public var CAM_ANCHOR_X: Double
    public var CAM_LERP: Double
    public var VIEW_MARGIN: Int
    public var SPAWN_OFFSET: Int
    public var INPUT_BUFFER_LEN: Int
    public var DOUBLE_TAP_WINDOW: Int
    public var MOVE_BUFFER_WINDOW: Int
    public var CHARGE_T1: Int
    public var CHARGE_T2: Int
    public var CHARGE_T3: Int
    public var PARRY_WINDOW_BASE: Int
    public var PARRY_PER_METIS: Int
    public var PARRY_MAX_BONUS: Int
    public var TOKEN_FREEZE: Int
    public var HITSTOP_L: Int
    public var HITSTOP_M: Int
    public var HITSTOP_H: Int
    public var FLASH_FRAMES: Int
    /// 倒地停留帧数。§4.1 只说「停留 N 帧」未给 N，此为 M0-4 新增初值（规格问题 #8）
    public var DOWN_FRAMES: Int
    /// 抓取后无输入的自动投技超时（§4.1：3 秒）
    public var GRAB_TIMEOUT: Int

    // 裁决（2026-08-25）：角色运动学（hp / walkSpeed / dashSpeed / jumpV0 / specialCost /
    // arrowMax）**只存在于 meta.json**，本表不再重复承载，避免双真相源。
    // 规格 §3.4 那张表已降格为「初值参考」。

    private enum CodingKeys: String, CodingKey {
        case LOGIC_FPS, DESIGN_HEIGHT, DESIGN_WIDTH_MIN, DESIGN_WIDTH_MAX, GROUND_BASE_Y,
             WALK_BAND_H, BODY_UNIT, PUSH_WIDTH, GRAVITY, DEPTH_SPEED_RATIO, KNOCK_DECAY,
             KNOCK_STOP, CAM_DEADZONE_W, CAM_ANCHOR_X, CAM_LERP, VIEW_MARGIN, SPAWN_OFFSET,
             INPUT_BUFFER_LEN, DOUBLE_TAP_WINDOW, MOVE_BUFFER_WINDOW, CHARGE_T1, CHARGE_T2,
             CHARGE_T3, PARRY_WINDOW_BASE, PARRY_PER_METIS, PARRY_MAX_BONUS, TOKEN_FREEZE,
             HITSTOP_L, HITSTOP_M, HITSTOP_H, FLASH_FRAMES, DOWN_FRAMES, GRAB_TIMEOUT
        // "_doc" 是给人看的注释字段，刻意不解码
    }

    /// 防反窗口 = 基础 + 谋加成，上限 PARRY_MAX_BONUS（§3.3）
    public func parryWindow(metis: Int) -> Int {
        PARRY_WINDOW_BASE + min(PARRY_MAX_BONUS, metis / 10 * PARRY_PER_METIS)
    }
}
