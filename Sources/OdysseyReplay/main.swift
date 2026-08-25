import Foundation
import OdysseyCore

// 离屏回放：用真实的 StateMachine + World 跑一段脚本化场景，dump 每逻辑帧的状态。
// 这不是游戏代码，是验证脚手架 —— 让没有 Mac 的环境也能肉眼看到引擎在做什么。

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1
               ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let snap = try GameData(root: root).snapshot
let stage = snap.stage("troy_night")!
let c     = snap.constants
let metas: [Int: CharacterMeta] = [1: snap.character("odysseus")!,
                                   2: snap.character("trojan")!,
                                   3: snap.character("trojan")!]

let viewW = 1170.0
let world = World(stage: stage, constants: c, viewport: Viewport(left: 0, width: viewW))
var sms: [Int: StateMachine] = [1: StateMachine(), 2: StateMachine(), 3: StateMachine()]

var p = Entity(id: 1, team: .player, x: 200, y: 60, depthRadius: Double(metas[1]!.depthRadius))
var e1 = Entity(id: 2, team: .enemy, x: 760, y: 40, depthRadius: 14, facing: -1)
var e2 = Entity(id: 3, team: .enemy, x: 860, y: 95, depthRadius: 14, facing: -1)
world.entities = [p, e1, e2]

// MARK: - 脚本

/// (帧号, 目标状态, 是否 forced) —— forced 用来模拟受击，因为命中结算是 M1-1
let script: [(Int, CharacterState, Bool)] = [
    (60,  .atk1, false),                 // ② 三段连段：卡在取消窗口内按键
    (75,  .atk2, false),
    (91,  .atk3, false),
    (150, .atk1, false),                 // ③ 预输入过早 → 过期，连段断掉
    (152, .atk2, false),                 //    （cancelFrom=16，此处才第 3 帧）
    (215, .atk1, false),                 // ④ 攻击中被打断
    (220, .hurt, true),
    (270, .launch, true),                // ⑤ 击飞 → 浮空 → 弹地 → 倒地 → 起身
    (380, .jumpUp, false),               // ⑥ 跳跃 + 空中攻击
    (392, .jumpAtk, false),
    (450, .chargeHold, false),           // ⑦ 蓄力
    (485, .chargeRel, false),
    (540, .special, false),              // ⑧ 必杀，四段判定
]
let scenes: [(Int, String)] = [
    (1,   "① 行走"),
    (58,  "② 三段连段 · 取消窗口内衔接"),
    (148, "③ 预输入过早 · 6 帧外自动过期"),
    (212, "④ 攻击中受击 · 「仅受击可打断」"),
    (268, "⑤ 击飞链 · launch→air→bounce→down→standup"),
    (378, "⑥ 跳跃链 · 空中攻击"),
    (448, "⑦ 蓄力释放"),
    (536, "⑧ 必杀「诱」· 4 段判定"),
]
func sceneLabel(_ f: Int) -> String {
    var s = scenes[0].1
    for (from, l) in scenes where from <= f { s = l }
    return s
}

// MARK: - 输出模型

struct OutBox: Encodable { let x, y, w, h: Int }
struct OutEnt: Encodable {
    let id: Int, team: String, x, y, z: Double, facing: Int
    let state: String, frame: Int, total: Int, img: String, active: Bool
    let cancelOpen: Bool, buffered: String?
    let hurt: [OutBox], hit: [OutBox]
}
struct OutFrame: Encodable {
    let f: Int, camLeft: Double, gate: Double?, scene: String
    let bandMin: Double, bandMax: Double, ents: [OutEnt]
}
func box(_ b: Box, _ facing: Int) -> OutBox {
    let m = b.mirrored(facing: facing); return OutBox(x: m.x, y: m.y, w: m.w, h: m.h)
}

// MARK: - 主循环

var frames: [OutFrame] = []
let TOTAL = 600

for f in 1...TOTAL {
    // ── 脚本输入 ──
    for (at, target, forced) in script where at == f {
        sms[1]!.request(target, meta: metas[1]!, constants: c, forced: forced)
        if target == .jumpUp, let i = world.index(of: 1) { world.entities[i].vz = metas[1]!.jumpV0 }
    }

    // ── 状态机推进（§2.1 步骤 4）──
    for id in sms.keys {
        guard let i = world.index(of: id) else { continue }
        let e = world.entities[i]
        sms[id]!.tick(meta: metas[id]!, constants: c,
                      context: StateContext(isGrounded: e.isGrounded, vz: e.vz))
    }

    // 闲置时自动往前走，让镜头一直有推进感
    if sms[1]!.state == .idle && f < 560 {
        sms[1]!.request(.walk, meta: metas[1]!, constants: c)
    }

    // ── 由状态导出本帧位移（§7.1 的 move 字段）──
    for id in sms.keys {
        guard let i = world.index(of: id) else { continue }
        let m = metas[id]!, sm = sms[id]!
        var dx = 0.0
        if let a = sm.action(in: m) {
            switch sm.state {
            case .walk: dx = m.walkSpeed
            case .dash: dx = m.dashSpeed
            default:
                if let mv = a.move {
                    dx = mv[min(a.imageIndex(atLogicFrame: sm.frame), mv.count - 1)]
                }
            }
        }
        // 受击类向后退，而非向前
        if sm.state.isHurtState { dx = -abs(dx) - (sm.state == .hurt ? 0.8 : 0) }
        world.entities[i].moveX = dx * Double(world.entities[i].facing)
        world.entities[i].moveY = 0
    }
    // 击飞给一个初速，让浮空链看得出弧线
    if f == 270, let i = world.index(of: 1) {
        world.entities[i].vz = 7.0; world.entities[i].knockVX = -5.0
    }

    world.scrollGateX = nil
    world.step()

    let target = world[1]!.x - viewW * c.CAM_ANCHOR_X
    world.viewport.left = Swift.max(0, Swift.min(target, Double(stage.width) - viewW))

    // ── 快照 ──
    let band = stage.band(atX: world[1]!.x)
    let ents: [OutEnt] = world.drawOrder().map { e in
        let m = metas[e.id]!, sm = sms[e.id]!
        let a = sm.action(in: m) ?? m.action("idle")!
        let fr = a.frame(atLogicFrame: sm.frame)
        let nextCancel: CharacterState = sm.state == .atk1 ? .atk2
                                       : sm.state == .atk2 ? .atk3 : .dash
        return OutEnt(id: e.id, team: e.team.rawValue, x: e.x, y: e.y, z: e.z, facing: e.facing,
                      state: sm.state.rawValue, frame: sm.frame,
                      total: a.loop ? 0 : a.totalLogicFrames, img: fr.img, active: fr.isActive,
                      cancelOpen: sm.cancelOpen(into: nextCancel, meta: m),
                      buffered: sm.buffered?.rawValue,
                      hurt: a.hurtBoxes(atLogicFrame: sm.frame).map { box($0, e.facing) },
                      hit: (fr.hit ?? []).map { box($0, e.facing) })
    }
    frames.append(OutFrame(f: f, camLeft: world.viewport.left, gate: world.scrollGateX,
                           scene: sceneLabel(f),
                           bandMin: Double(band.depthMin), bandMax: Double(band.depthMax),
                           ents: ents))
}

struct Out: Encodable {
    let designHeight: Int, viewWidth: Double, groundBaseY: Int, canvasScale: Int
    let stageWidth: Int, logicFPS: Int, frames: [OutFrame]
}
let data = try JSONEncoder().encode(
    Out(designHeight: c.DESIGN_HEIGHT, viewWidth: viewW, groundBaseY: c.GROUND_BASE_Y,
        canvasScale: metas[1]!.canvas.scale, stageWidth: stage.width,
        logicFPS: c.LOGIC_FPS, frames: frames))
let dst = root.appendingPathComponent("build/replay.json")
try? FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
try data.write(to: dst)

// 控制台摘要：状态迁移轨迹，便于不看图也能核对
var last = ""
var log: [String] = []
for fr in frames {
    let p = fr.ents.first { $0.id == 1 }!
    if p.state != last { log.append("f\(fr.f):\(p.state)"); last = p.state }
}
FileHandle.standardError.write(
  "replay: \(frames.count) 帧 -> \(dst.path) (\(data.count / 1024) KB)\n玩家状态轨迹:\n  \(log.joined(separator: " → "))\n"
    .data(using: .utf8)!)
