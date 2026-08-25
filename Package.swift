// swift-tools-version: 5.9
import PackageDescription

// OdysseyCore 刻意零 SpriteKit / UIKit / AppKit 依赖 —— 它必须能在 Linux 上
// swift build / swift test。渲染层（OdysseyRender）与 App 层另建 Xcode 工程，
// 不放进这个 SwiftPM package。理由见 docs/02-实现规格书.md §1.1。
let package = Package(
    name: "Odyssey",
    products: [
        .library(name: "OdysseyCore", targets: ["OdysseyCore"]),
        .executable(name: "odyssey-replay", targets: ["OdysseyReplay"]),
    ],
    targets: [
        .target(name: "OdysseyCore"),
        // 离屏回放：跑一段脚本化场景，把每帧状态 dump 成 JSON。
        // 配合 tools/render_replay.py 渲染成 GIF —— 无需 Mac 即可肉眼验证引擎。
        .executableTarget(name: "OdysseyReplay", dependencies: ["OdysseyCore"]),
        .testTarget(name: "OdysseyCoreTests", dependencies: ["OdysseyCore"]),
    ]
)
