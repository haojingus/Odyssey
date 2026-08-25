# 素材生产 SD / COMFYUI PIPELINE

工作流、提示词模板与奥德修斯全套逐帧姿势

- SDXL + ComfyUI + ControlNet OpenPose
- 角色 LoRA + **脚本骨架** + 固定 seed
- 奥德修斯 124 帧全部
- 剑兵 42 · 盾兵 32 · BOSS 62 · 立绘 4
## 0 · 对既有文档的三处修正

> 《第 1 章详细设计》§4~§5 的提示词部分存在三处实操缺陷与一处数据错误，以本册为准。

### 0.1 透明背景写法不可行 已修正

原文写 `isolated on a fully transparent background`。**主流出图模型不输出 alpha 通道**，这句话不产生任何效果，实际输出会是白底或灰底。

**修正为：**生成在**纯品红背景**（`#FF00FF`）上，后处理用 BiRefNet / RMBG 抠图 + **despill**（消除边缘品红溢色）。选品红是因为人体肤色、青铜、深红布料的色域中都不含品红，抠图边界最干净。

### 0.2 「以黄金参考帧为参考」未落到实处 已修正

原文只说了策略，没说机制。在 ComfyUI 下的具体实现见 §2 —— **主手段是角色 LoRA，IP-Adapter 仅作辅助**。

### 0.3 纯文字描述姿势不足以支撑逐帧动画 关键修正

> 原文用 `weight shifted fully onto the BACK foot, torso coiled` 这类文字描述姿势。**这是帧间抖动的根源**——同一句话生成十次会得到十个不同的重心与角度，而抖动检测只能*发现*问题，不能*防止*问题。  
>   
>  **修正为：姿势由 ControlNet OpenPose 骨架图强制锁定，文字只负责骨架无法表达的内容**（武器位置与角度、披风飘向、材质与光照）。骨架图可跨角色复用——剑兵与盾兵共用同一套。  
>   
>  这一改动使 §6 的逐帧描述**大幅变短**：不再描述肢体，只描述骨架不含的东西。

### 0.4 帧数统计修正

| 项 | 原值 | 实际 |
|---|---|---|
| 奥德修斯全动作组 | 110 | **124** |
| 剑兵 / 杂兵 | 40 | **42** |
| 本册待补的主角帧数 | 65 | **79** |
| Demo 素材总量 | 272 | **286** |

美术规格 §5.2 / §5.3 与《第 1 章详细设计》§7.4 已同步更新。

## 1 · 为什么是这条工具链

逐帧动画对生成模型的要求，和单图生成完全不同——单图只要好看，逐帧要求**五张图之间的差异恰好等于动作的差异，不多一分**。

| 手段 | 控制的是 | 不可替代性 |
|---|---|---|
| **角色 LoRA** | 外观：脸、发、甲胄形制、配色、比例 | 把角色**内化进模型权重**。IP-Adapter 是「参考」，LoRA 是「记住」，一致性差一个量级 |
| **ControlNet OpenPose** | 姿势：每个关节的精确位置 | 把姿势从「AI 的解释」变成「输入的数据」。**这是逐帧动画能否成立的分水岭** |
| **固定 seed** | 随机性 | 同 seed + 同 prompt + 不同骨架 = 变量只剩姿势 |
| IP-Adapter | 整体风格倾向 | 辅助，权重不宜高（0.3~0.45），过高会压制骨架 |

> Midjourney 与对话式改图工具在**单张质量**上可能更好，但它们没有骨架级控制，也无法批量自动化。286 张图靠手工逐张调，是不可能完成的工作量。**选 ComfyUI 换来的是「一次搭建，之后跑批」**。

## 2 · 三阶段生产流程

### 2.1 阶段一 · 训练角色 LoRA（一次性，约半天）

1. 用任意手段（包括 Midjourney、手绘、拼贴）产出 **20~30 张**奥德修斯的设定图：各角度、各姿势、各景别，**但服装与配色必须完全一致**。这一步宁可慢，它决定后面全部
2. 统一裁剪至 1024×1024，人工剔除任何有细节矛盾的图（多一条腰带、少一个护腕都要剔）
3. 打标：统一触发词 `odysseus_grk` + 内容描述。**不要标服装细节**——要让服装绑进触发词，而非成为可变量
4. 训练 SDXL LoRA：rank 32，学习率 1e-4，约 1500~2000 步
5. 验证：用同一 seed 出 10 张不同姿势，逐张比对甲胄形制与配色。有漂移则回到第 1 步补数据

> 这半天是整个美术流程的**杠杆点**。LoRA 质量决定后面 124 帧的返工率——LoRA 好，返工接近零；LoRA 差，每一帧都要修。**不要为了赶进度跳过验证步骤。**

### 2.2 阶段二 · 获取骨架序列 已改用脚本生成

> **骨架不再需要录视频或手摆——由占位素材生成器直接算出。** 该生成器内部就是一套带 IK 的骨架，每帧的全部关节位置都是已知量，导出成 OpenPose 图只是多写一个渲染函数。

#### 现成产物

|  |  |
|---|---|
| `assets/placeholder/{角色}/_pose/{动作}/` | 每帧的 OpenPose COCO-18 骨架图，1024×1024，标准 18 色，**可直接喂 ControlNet** |
| `assets/placeholder/{角色}/_pose/joints.json` | 每帧 18 个关节的原始坐标。需要转 DWPose / BODY_25 等其他格式时用它 |
| `gen_placeholder.py` | 生成器源码。改姿势就是改一组角度数字，重跑几秒钟 |

#### 为什么这比录视频好

|  | 脚本生成 | 录视频 + DWPose |
|---|---|---|
| 帧间一致性 | **绝对一致**（中间帧是插值算出来的） | 有人体抖动与提取噪声 |
| 可版本控制 | **是**，姿势就是一组角度数字，改一帧 diff 一目了然 | 否，二进制视频 |
| 微调成本 | 改一个角度重跑，几秒 | 重录、重提、重抽帧 |
| 动作准确度 | 受限于摆姿势的人的想象 | 真人动作更自然 |
| 前置成本 | **零**，已经做好了 | 录制 + 环境搭建 |

#### 这一步真正的价值：手感与美术彻底解耦

> **占位素材与最终真素材共用同一套骨架。**所以在色块上调定的 hitbox 坐标、`hold` 时序、连段取消窗口，等 AI 按这些骨架生成出真图之后**一帧都不用改**——真图的姿势就是骨架决定的，与色块完全一致。  
>   
>  这意味着**手感现在就能调到定稿，美术可以慢慢来，到位后直接换皮**。程序进度与美术产能彻底脱钩。

#### 仍需人工的两种情况

- **动作看着"假"**——脚本骨架是几何插值，缺少真人的重心转移与预备动作。若某个动作怎么调都别扭，可以只对该动作录一段参考视频用 DWPose 提取，**单个动作替换，不必整套换流程**
- **骨架无法表达的东西**——武器角度、披风飘向、表情视线。这三类仍由文字提示词负责，见 §3.3

#### 骨架规范（生成器已满足，自制时须对齐）

- 全部**朝右侧视**；人物高度约占画面 58%；脚底贴近画面底边
- 同一动作组内骨架的**脚底基准线严格水平对齐**——骨架歪了，生成图不可能对齐
- OpenPose COCO-18，标准 18 色配色（ControlNet 是按这套颜色训练的，换配色会掉控制力）

### 2.3 阶段三 · 批量生成与后处理

ComfyUI 工作流节点链：

```
Load Checkpoint (SDXL base)
  └─ Load LoRA (odysseus_grk, strength 0.85)
       ├─ CLIP Text Encode  (正向，见 §3)
       ├─ CLIP Text Encode  (负向，见 §3)
       ├─ ControlNet Apply  (OpenPose, strength 0.90, end_percent 0.75)
       │    └─ Load Image   ← 骨架图（批量目录输入）
       ├─ IP-Adapter Apply  (参考 = idle_001, weight 0.35)   [可选]
       └─ KSampler
            seed        固定，整个动作组不变
            steps       32
            cfg         6.5
            sampler     dpmpp_2m
            scheduler   karras
            latent      1024 × 1024
              └─ VAE Decode
                   └─ BiRefNet 抠图  →  Despill  →  §4 对齐脚本  →  768×768 PNG-32
```

| 参数 | 值 | 为什么 |
|---|---|---|
| LoRA strength | 0.85 | 过高会僵化姿势并压制骨架，过低外观漂移 |
| ControlNet strength | 0.90 | 逐帧动画必须高。低于 0.7 骨架就压不住了 |
| ControlNet end_percent | 0.75 | 后 25% 的步数放开，让模型有余地处理布料与细节，否则披风会僵硬 |
| IP-Adapter weight | 0.35 | 仅作风格微调。高于 0.5 会与 ControlNet 争夺控制权 |
| seed | **整组固定** | 变量只留姿势。换动作组时可换 seed，组内绝不能变 |
| cfg | 6.5 | 过高会过饱和并加剧帧间色彩漂移 |

## 3 · 提示词模板（SDXL 语法）

> SDXL 的 CLIP 编码有 77 token 限制。ComfyUI 用 `BREAK` 分段可绕过截断，**但每段仍需独立控制在限额内**。因此提示词必须关键词化，不能写成长句散文。

### 3.1 正向模板

```
odysseus_grk, 1man, solo, bronze age greek warrior,
short curly black hair, short black beard, weathered face, no helmet,
bronze scale cuirass, deep red tunic, leather bracers,
dark crimson cloak clasped at right shoulder, bare legs, leather sandals
BREAK
{§6 的逐帧描述},
side view, facing right, full body, feet at bottom edge
BREAK
2d game sprite, hand painted illustration, thick dark outlines,
flat 2-tone shading, (readable silhouette:1.3),
(warm orange rim light from left:1.2), cool blue fill from right,
(plain solid magenta background:1.4)
```

第一段与第三段**逐字固定，永不修改**；只有第二段随帧变化。任何对第一、三段的临时改动都会造成整组不可用。

### 3.2 负向模板（固定）

```
text, watermark, signature, logo, ui, border, frame, grid, sprite sheet,
multiple people, crowd, duplicate, two characters,
background, scenery, ground, floor, shadow, cast shadow, reflection,
front view, back view, three-quarter view, isometric,
cropped, out of frame, extra limbs, extra fingers, bad hands, deformed, mutated,
motion blur, speed lines, depth of field, blurry, noisy,
photorealistic, 3d render, plastic, anime, chibi, cartoon,
helmet, mask, face covering, changing outfit, different armor
```

生成特洛伊兵时，须把 `helmet` 与 `face covering` 从负向词中**移除**——他们必须戴盔遮脸。

### 3.3 关于 §6 描述为什么这么短

> 骨架已经锁定了每个关节的位置，**再用文字描述肢体是多余且有害的**——文字与骨架冲突时会产生扭曲。  
>   
>  OpenPose 骨架**不包含**的只有三类信息：**① 武器的位置与角度 ② 布料（披风）的飘向 ③ 表情与视线**。§6 只描述这三类，外加必要的强调词。

## 4 · 后处理与对齐

1. **抠图** —— BiRefNet 或 RMBG-2.0 生成 alpha
2. **Despill** —— 对 alpha < 1.0 的边缘像素，按 `(1 − alpha)` 的比例扣除 magenta 分量（`R` 与 `B` 通道同时高于 `G` 的部分），消除品红溢色
3. **计算支撑点** —— alpha 包围盒**底部 10% 高度**区域内非透明像素的**水平质心**。用脚而非整体质心，因为挥剑时整体质心大幅偏移，脚不会
4. **缩放** —— 使包围盒高度 = 450px。**整组共用一个缩放系数**，取自该组首帧，**不逐帧计算**（逐帧算会把动作本身的高度变化误当成尺寸误差）
5. **平移** —— 支撑点落到画布 (384, 768)，即底边中点
6. **输出** —— 768×768，PNG-32，非预乘 alpha，sRGB
7. **质检** —— 跑抖动检测（《第 1 章详细设计》§6.3 四项阈值）

> 第 4 步的「整组共用缩放系数」是个反直觉但必须遵守的规则。`atk3` 起跳帧的角色高度天然高于起手帧，若逐帧归一化会把这个真实的动作幅度抹平，结果是角色看起来在原地"缩放呼吸"。

## 5 · 必杀技设计：「诱」

> 必杀消耗血量，需要一个叙事解释。奥德修斯的必杀不应是蛮力爆发，而应当是**他把自己当作诱饵**——先示弱露出破绽引敌上前，再暴起连斩。

这同时解决了三件事：**① 掉血有了叙事理由**（他主动把自己置于险地）；**② 与「谋」的角色内核一致**，而非又一个横扫；**③ 前摇的「示弱」在动画上极具辨识度**，剪影与任何攻击动作都不重合。

12 帧结构见 §6.9。

## 6 · 奥德修斯逐帧描述（待补 79 帧）

格式：填入 §3.1 模板的第二段。**骨架负责肢体，以下只描述武器、披风、视线。**

### 6.1 dash（4 帧，循环）

| 帧 | 描述 |
|---|---|
| 001 | running low, sword held back low along the right side, cloak streaming horizontally backward, eyes fixed forward |
| 002 | running low, sword back low, cloak fully extended backward and rippling, body driving forward |
| 003 | running low, sword back low, cloak snapping, lowest point of the stride |
| 004 | running low, sword back low, cloak beginning to settle, front foot reaching forward |

### 6.2 dashatk（5 帧）

|  |  |
|---|---|
| 001 | sword drawn far back at hip level, blade parallel to the ground, cloak streaming backward |
| 002 | sword beginning to drive forward, arm extending, cloak still trailing |
| 003 | **判定帧**: sword fully extended in a flat forward thrust, blade level and pointing right, arm locked straight, cloak violently flared backward, (maximum reach:1.2) |
| 004 | sword still extended forward, body carried past, cloak beginning to collapse |
| 005 | sword withdrawing toward the body, cloak falling, braking |

### 6.3 chargehold（2 帧，循环）

|  |  |
|---|---|
| 001 | sword raised high overhead and slightly behind, gripped in both hands, blade pointing up and back, cloak lifted by rising heat, (tense held pose:1.2), eyes forward |
| 002 | sword raised high overhead in both hands, blade trembling very slightly, firelight glinting along the edge, cloak settling |

两帧差异必须极小——蓄力是「憋住」，不是「摆动」。

### 6.4 chargerel（8 帧，三段蓄力共用）

|  |  |
|---|---|
| 001 | sword still high overhead in both hands, cloak at its highest |
| 002 | sword beginning to drop, blade tilting forward, cloak starting to fall |
| 003 | sword sweeping down in front of the body, blade at chest height, cloak whipping forward |
| 004 | **判定帧**: sword smashing down, blade near the ground, gripped in both hands, cloak flung forward over the shoulders, (full body commitment:1.3) |
| 005 | sword impacting the ground, blade point buried, cloak collapsing |
| 006 | sword still low, hands on the grip, cloak falling around the legs |
| 007 | sword lifting from the ground, cloak settling |
| 008 | sword returning to guard at hip, cloak at rest |

### 6.5 跳跃组（jumpup 2 / jumptop 1 / jumpfall 2 / jumpland 3）

|  |  |
|---|---|
| `jumpup` 001 | sword held tight at the right side, cloak beginning to lift, eyes up |
| `jumpup` 002 | sword tucked close to the body, cloak fully lifted and streaming below, airborne |
| `jumptop` 001 | sword held close, cloak spread wide and floating, (weightless apex:1.2) |
| `jumpfall` 001 | sword held ready, cloak beginning to stream upward as he falls |
| `jumpfall` 002 | sword ready at the side, cloak whipping upward, eyes down at the landing point |
| `jumpland` 001 | sword swung out for balance, cloak collapsing down around him, impact |
| `jumpland` 002 | sword low, cloak pooling, absorbing the landing |
| `jumpland` 003 | sword returning to guard, cloak settling, rising back up |

### 6.6 jumpatk（4 帧）

|  |  |
|---|---|
| 001 | airborne, sword raised high above the head, blade angled down-forward, cloak streaming upward |
| 002 | airborne, sword beginning a downward diagonal cut, cloak flaring |
| 003 | **判定帧**: airborne, sword slashing down and forward at full extension, blade angled 45 degrees downward, cloak violently flared, (diving attack:1.2) |
| 004 | airborne, sword swept past and low, cloak trailing, falling |

### 6.7 抓投组（grab 3 / throwf 6 / throwb 5 / throwd 7）

> 投技帧的骨架必须包含**被投者**——但生成时**只输出奥德修斯**，被投者是独立精灵（对方的 `grabbed` / `thrown` 动作）。因此骨架图里要画两个人，提示词里仍写 `solo`，并把被投者的骨架点**置于画面外或删除**，只保留奥德修斯的手臂位置作为参照。

|  |  |
|---|---|
| `grab` 001 | sword dropped to hang from the wrist strap, both hands reaching forward and open, cloak swinging forward |
| `grab` 002 | sword hanging from the wrist, both hands closed and gripping forward at chest height, arms tensed |
| `grab` 003 | sword hanging, both hands gripping and pulling back toward the chest, shoulders braced |
| `throwf` 001–002 | sword hanging from the wrist, both arms hauling a heavy weight upward and forward, torso twisting right |
| `throwf` 003 | arms fully extended forward and up at the release point, torso fully rotated, cloak whipping around, (release:1.2) |
| `throwf` 004–006 | arms following through downward, torso unwinding, sword swinging back into the right hand, returning to guard |
| `throwb` 001–002 | sword hanging, both arms hauling a weight up and pivoting the body backward, cloak spiralling |
| `throwb` 003 | arms extended backward over the shoulder at release, body fully pivoted, cloak wrapped around the torso |
| `throwb` 004–005 | unwinding, sword returning to the right hand, back to guard |
| `throwd` 001–003 | sword hanging, both arms lifting a heavy weight straight overhead, back arching, cloak hanging down |
| `throwd` 004 | arms slamming straight down in front, torso folding forward violently, cloak flung over the head, (ground slam:1.3) |
| `throwd` 005–007 | arms low and spread, straightening up, sword returning to the right hand, cloak settling |

### 6.8 parry（4 帧）

|  |  |
|---|---|
| 001 | sword snapped up vertically in front of the body, blade flat toward the viewer, left palm braced against the flat of the blade, cloak swept back, eyes sharp |
| 002 | **判定帧**: sword vertical and braced, a bright white spark at the blade edge, cloak snapping backward from the impact, (deflection:1.3) |
| 003 | sword rotating outward, deflecting to the right, body opening up, cloak swirling |
| 004 | sword swept out wide to the right, body fully open and ready to counter, cloak trailing |

### 6.9 special「诱」（12 帧）

> 前 3 帧是**示弱**——他故意露出破绽。这三帧的剪影必须与任何攻击动作截然不同：低、松、无威胁。之后九帧是爆发。

|  |  |
|---|---|
| 001 | sword lowered and hanging loosely at the side, shoulders dropped, body turned slightly away, (feigning weakness:1.3), eyes still watching |
| 002 | sword hanging low and slack, taking a half step back, head lowered, cloak hanging limp, (bait:1.2) |
| 003 | sword still low, body coiling almost imperceptibly, eyes narrowing, cloak beginning to tense |
| 004 | sword snapping up, explosive change, cloak violently flaring outward, (sudden burst:1.3) |
| 005 | driving forward low, sword sweeping in from the right, cloak streaming |
| 006 | **判定 1**: horizontal slash at full extension, blade level at waist height, cloak flared |
| 007 | **判定 2**: spinning reverse slash, blade sweeping back across, cloak wrapping around the body |
| 008 | **判定 3**: rising upward slash, blade pointing up-forward, body stretched tall, cloak flung upward |
| 009 | **判定 4**: downward smash, blade driven toward the ground with both hands, cloak collapsing forward |
| 010 | sword point driven into the ground, both hands on the grip, head down, cloak spread on the ground |
| 011 | drawing the sword out of the ground, rising, cloak lifting |
| 012 | flicking blood from the blade with a sharp wrist snap, returning to guard, cloak settling |

### 6.10 death（6 帧）

|  |  |
|---|---|
| 001 | sword slipping from the fingers, both arms falling loose, head dropping forward, cloak going slack |
| 002 | sword falling away, knees buckling, one hand reaching toward the ground |
| 003 | on one knee, empty hands, head down, cloak pooling around him |
| 004 | collapsing sideways, arms limp, cloak spreading |
| 005 | falling flat, face down, cloak covering part of the body |
| 006 | motionless on the ground, face down, one arm outstretched, cloak spread flat, (flattened silhouette:1.2) |

### 6.11 ranged 拉弓（5 帧）Demo 不做，备用

|  |  |
|---|---|
| 001 | a large horn-and-sinew bow held in the left hand, right hand reaching back for an arrow, sword sheathed at the hip |
| 002 | arrow nocked, bow raised, beginning to draw |
| 003 | bow drawn to full, string at the jaw, arms locked, (immense draw weight:1.2), cloak still |
| 004 | **判定帧**: release, string snapping forward, bow arm recoiling, cloak snapping backward |
| 005 | follow-through, right hand swept back past the ear, bow lowering |

## 7 · 下一步

| # | 事项 | 状态 |
|---|---|---|
| 1 | **可行性测试**：搭工作流 → 训 LoRA → 出 `atk1` 5 帧 → 抖动检测 | 最高优先级 |
| 2 | 标定抖动检测四项阈值（现为初值） | 测试后 |
| 3 | 特洛伊剑兵 42 帧逐帧描述 | 待补 |
| 4 | 盾兵 32 帧逐帧描述（骨架可复用剑兵） | 待补 |
| 4b | 骨架序列 | 已由 `gen_placeholder.py` 生成，110 帧 |
| 5 | 得伊福玻斯 62 帧逐帧描述（两阶段） | 待补 |
| 6 | AVG 立绘 4 张规格与提示词 | 待补 |
| 7 | 抠图 + 对齐 + 检测的自动化脚本 | 随工作流交付 |

> 第 3~5 项我可以随时补齐，但**建议等第 1 项跑完再补**。若可行性测试暴露出需要调整描述粒度（比如发现某类描述 AI 完全不响应），那么现在写的 136 条描述会按同样的错误模板产出。**先验证模板，再规模化。**

奥德赛 · AIGC 生产手册 · v0.1

§0 含对《第 1 章详细设计》§4~§5 的四处修正，以本册为准。
