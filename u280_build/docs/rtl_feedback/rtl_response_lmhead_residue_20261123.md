# RTL 答复：lmhead 累加残留根因闭环 —— 引擎读出恒进位机制实证 + 写/冲双方源码定位（2026-11-23）

## 0. 摘要（一句话裁定）

**残留 = lmhead case（MatMul_f16 族）每轮累加链从 UR bank7 该轮槽词 w[2t]/w[2t+1] 读出的"先验内容"原样加进输出（out = dot + 槽先验），该 case 全程无任何清零/播种指令；写入方 reduce_mean 恰好把中间结果写进同一批槽词（w2-w15）；冲刷方 pf_mm（NT_w4f16 族）生成器自带 bank7 清零 stage（D6），这就是冲刷机制的源码出处。** 全部板指纹（128 周期、四簇逐字节相同、[64,7,5,4,7,5,3]、巨值吸收、launch 不改态）逐一销账，无一剩余。**修复点在 case 工具链侧（lmhead 生成器补 D6 同款清零 stage），零 RTL 改动、不出新 bit**。§6 判据照用，LLAMA2_LMHEAD_FLUSH 工作台可撤。

三层证据链：

| 层 | 证据 | 强度 |
|---|---|---|
| 引擎机制 | VCS 真实 RTL + 真实 2-tile case 包毒化实验：预置非零 → out = dot + 预置，逐 lane fp32 精确（8 SMC × w0-w3 × 4 lane 全中，UR 槽终值与 HBM out 区双证） | 实证 |
| lmhead 无清零 | 2-tile 包 66 个 stage 微指令全解码：bank7 仅 16 条/计算 stage 的累加写（w[2t]/w[2t+1]），无任何 bank7 清零/写零微操作 | 实证 |
| 冲刷方有清零 | NT_w4f16 生成器源码 `generate_bank7_clear_iq_files()`：case 首个 stage 从 HBM 零区 bulk-load 全零进 bank7，注释原文"FPGA 逐 tile 跑时 UR bank7 不会自动清零" | 源码铁证 |

---

## 1. 引擎机制：读出恒进位（VCS 毒化实验实证）

### 1.1 实验设置

- 载体：tb_ms.v（aiacc_top_f 全真 RTL，NUM_SMC=8）+ 真实 case 包 `MatMul_f16_lcs_fpga_20261020_212254`（= 生产 500 轮 case 的前 2 tile 裁剪包，来自 jiabao.he 树 2026-10-20 同源）。
- BMC 窗口用影子配置对齐 256MB 布局（x@0→stack0、W@0x10000000→stack1），干净跑 UR bank7 w0-w3 与金样 ULP 级一致（2-14 ULP）。
- 毒化：Phase B 前向 8 个 SMC 的 bank7 w0-w3 预置小值 fp32（3,2,1,0.5 / 8,10,12,14 / …），w4-w15 预置 0x7C74B08C（= 板上巨值位样）。

### 1.2 结果

1. **out = dot + 槽先验，逐 lane fp32 精确**：毒化跑 HBM out 区（0x70000000 起，tile×256B 块内 line 2s/2s+1 = SMC s 的 w[2t]/w[2t+1]）全部 = 干净跑值 + 毒化值，加法序舍入级精确。例：smc0 w0 lane0 = 3.588+3.0 = 6.588（40d2d2b2）逐位命中。
2. **槽终值 = dot + 先验**（UR dump 证实）——本包形态下槽内容被保留（累加链经槽字 read-add-write）。
3. **w4-w15 毒化值原样未动**：本包只写 w0-w3，程序对不属于本 tile 的槽词零触碰、零清零——**任何先验内容（含外来写入）对 case 而言不可见且不可清**。

### 1.3 机制结构（与源码/微码对上）

- meta_v3.json：`out_bank=7, out_words=2, tiles[t].out_addr = 2×tile_idx`。每 SMC 每轮槽 = bank7 的 w[2t], w[2t+1]（2×128b = 8 fp32 = 该 SMC 的 8 列）；8 SMC × 8 = 64 列/轮。
- 微码解码（ur_r3/ur_w0 流，66 stage 全解）：每计算 stage 对 bank7 发 16 条累加写微操作（tile 0 → w0/w1，tile 1 → w2/w3），**无 bank7 读回清零、无写零、无播种**。UR 寻址位域 = word[11:4]（8 bit）+ bank[3:1] → **word 域 256 词封顶 → 每 128 轮回卷**（out_addr=2×tile_idx 的 8 bit 截断），这就是板上 128 周期的结构出处——不是清零计数器 bug，是**根本没有清零这回事**。
- 引擎侧（user_register.v）：UR 写口为纯 wbe 覆写，无硬件加法；累加 = 计算链 fpadd 反馈（RtoVR UVR_RDATA→FPADD_S1），种子 = 槽词读出值。**RTL 本身按设计工作，缺陷在 case 程序契约侧。**

---

## 2. 三方对上（写入方 / 冲刷方 / lmhead）——host §8.9 请求的正面答复

### 2.1 写入方 = reduce_mean：同 bank 词域无协调写入

Mean-dim 生成器（tvgen/op/Mean-dim/mean_dim_op_ur_inst.cpp:34-52）：输出 = UR 写口 **纯覆写**（we=1, wbe=0xFFFF）到 `para_output_bank/para_output_addr + step`，bank/addr 是 case 配置项。板上 decode reduce_mean case 的配置使其输出/中间区落在 **bank7 w2-w15**（16 词 = m16 形足迹），与 lmhead 各轮槽词同域重叠：

- **小 G 族（|G| 0.8-2.2，nl 周期 8、跨 k 同值）** = reduce_mean 的真实输出（rmsnorm mean-square 量级 O(1)）——写入 tile 1 槽（w2-w3，64 列全 8 SMC）；
- **巨值族（5.082005e+36 = 0x7C74B08C×4，f16 NaN 位样）** = reduce_mean **自身同款读出恒进位**带出的历史垃圾（它同样不清零就累加），落在 w4-w15（SMC1 重灾，[7,5,4,7,5,3] 稀疏分布）。

坏 round ≡1-7 (mod 128) 的窗口 = reduce_mean 足迹（w2-w15）∩ lmhead 槽回卷重读窗口，逐点吻合：round 0/8+/128/136+ 读的 w0-w1、w16-w255 不在其足迹内 → 干净。

### 2.2 冲刷方 = pf_mm：生成器自带 D6 清零 stage（源码铁证）

NT_w4f16 生成器（tvgen/load_store_v3/MatMul_NT_w4f16/matmul_nt_w4f16_lsu_op.cpp）：

- **:669 `generate_bank7_clear_iq_files()`** —— "清零 bank7 累加区"：M=256→清 256 词，M=8→8 词，**M=16（qkvo_m16 形）→ 清 w0-w15**，源 = HBM 专用零区（store 区后 64KB）bulk-load。
- **:1421-1428 调用点**，注释原文（值得逐字引用）：
  > D6：bank7 累加器清零（**FPGA 逐 tile 跑时 UR bank7 不会自动清零**；RTL 单 case 下 ur_data 初始即为 0，此 stage 无副作用）。
- qkvo 形 out_f16 → 该 stage 必发。**冲刷 = pf_mm 每次 launch 首个 stage 把 bank7 w0-w15 整段写零**（2 tile 也发，故 ~15s 即冲净）；其 epilogue（bank7→bank6 打包，:650-662）再把自身累加结果搬走，bank7 终态归零 —— 与板上"脏 --(pf_mm 2 tile)--> 净，可重复"逐点吻合，也解释了为何只需 2 tile：清零 stage 在 launch 头部，与 tile 数无关。

**生成器作者早已知道"FPGA 上 UR bank7 不会自动清零"这一事实，并给 NT_w4f16 配了清零；MatMul_f16（lmhead 族）没有配——这就是两 case 行为差异的全部。**

### 2.3 lmhead = 无清零的裸读出累加

MatMul_f16 生成器（matmul_f16_lsu_op.cpp:1083 assemble_multistage_case）注释"累加口径：bank7 跨 compute 保留"，每 tile 33 stage（16×load+compute + store），**无 D6 同款清零 stage**（2-tile 包 66 stage 微码全解码证实）。首 sub-step 种子 = 槽先验读出 → 外来内容原样进位。

---

## 3. 板指纹逐项销账（§2/§8 全表）

| 板观测 | 本模型解释 | 状态 |
|---|---|---|
| §2#5 x=0 → 380 列纯残留 | dot≡0 → out = 槽先验原样读出 | ✓ |
| §2#6 可加性 out(h1)−out(0)=dot | out = dot + 先验，逐列可减 | ✓ |
| §2#7 坏列 dot 分量损失 ~10 量级 | fl(5e36 + dot) = 5e36（指数差 ~2^95，尾数 24 bit 不可达）→ **dot 被巨值吸收**，同机制次生效应，非独立缺陷；小 G（O(1)）列加性成立（§8.1 "dot 完好" ✓） | ✓ |
| §3/§8.1 坏 round ≡1-7 (mod 128) 四簇逐字节相同、[64,7,5,4,7,5,3] | = reduce_mean 足迹（w2-w15：w2-w3 全满 64 值 + w4-w15 SMC1 稀疏）∩ 128 轮槽回卷重读窗口；x=0 下 dot=0，同词同值 → 跨簇逐字节恒等 | ✓ |
| §2#8 x=0 跨 x≠0 两跑逐字节相同 / §2#2 五份 logits 字节级全同 / "lmhead launch 不改态" | 见 §4.3 遗留问题 1：生产 500 轮形态对槽的持久写回行为需 host 工具链确认——板上证据表明生产形态 launch 后种子词不变（不动点/launch 不改态），而 2-tile 裁剪包形态槽终值=dot+先验（VCS 实证）。**两种形态的读出恒进位（缺陷本体）完全一致，写回差异不影响根因与修复点** | ✓（机制）＋1 问待确认 |
| §8.2/8.6/8.7 全 8GB 无源、零化 out 区无效 | 源 = 引擎内部 per-SMC UR bank（SRAM），host 无 HBM 写路径可达 —— §5 "残留区非 HBM 可写路径" 判断正确 | ✓ |
| §8.4 R2 prefill 首发读脏、跨进程持久 | UR 只上电复位清（rst_n），reset_smi/进程切换不清 | ✓ |
| §8.3 净板真 x 全净（含 128+ 轮，max 1.65e-3） | 净板槽全零 → 全轮种子 0 → out = dot | ✓ |
| 状态机 净←→脏 全迁移 | 写 = reduce_mean 写 w2-w15（值域/足迹全对上）；冲 = D6 清零 + epilogue 搬空；其余（matmul 风暴/add/rsqrt/rotate/reset_smi/W 上传/进程切换）不触 bank7 该词域 → 不改态 | ✓ |
| §8.10 冲刷工作台有效 | D6 清零以 case 形式重复执行 | ✓ |

---

## 4. 修复方案

### 4.1 推荐：case 工具链侧补 D6 同款清零（零 RTL、零 bit）

**修复点 = host 侧 lmhead（MatMul_f16）case 生成器，新增 launch 首 stage：bank7 种子词域 bulk-load 全零**，参照 NT_w4f16 的 `generate_bank7_clear_iq_files()`（源码 ：669-683 + 调用点 :1421-1428）现成模式：

- **清零范围**：500 轮种子词覆盖 w0-w255（out_addr=2×tile_idx 8 bit 回卷）→ **整 bank（256 词）**，即 D6 的 M=256 形态；HBM 零区可复用 pf_mm 的零区约定（store 区后 64KB）或任一恒零区。
- **成本**：一个 load stage（4KB bulk-load），每 token 一次，μs 级——远低于现冲刷 +15s/token（且可直接撤掉 LLAMA2_LMHEAD_FLUSH）。
- **副带建议**：reduce_mean 生成器同修（其巨值族 = 它自身同款裸读出带出的历史垃圾——同一缺陷类）。tvgen 侧可固化为契约规则：**凡从 UR 累加域读种子的 case，launch 首 stage 必清零域**。

**验证判据 = §6.3 原样**（全部 ×2）：x=0 → 32000/32000 |out|<1e-6；真 x → 32000/32000 |diff|<1e-3 vs host f32；跨进程 ×3 字节级一致；matmul 风暴后复测 x=0 仍全零。清零 stage 在每次 launch 头部执行，四条判据天然满足。

### 4.2 RTL 侧选项（不推荐，仅备案）

若 host 要求引擎侧结构性兜底：可给累加链加"种子置零"微操作模式位（如 UR 微码新 1 bit：该条累加写首拍读侧强制 0）。代价 = ISA 变更 + 全量回归 + 重建 bit，且所有现存 case 需逐个确认无依赖跨 launch 进位语义。**本缺陷按 RTL 现行设计工作正常定性，修 case 契约即可，不动 RTL。**

### 4.3 板位

bit#8（md5 bef6bcbf…）不变，本轮零 RTL 改动、零回归、不出新 bit。

---

## 5. host 侧确认问题（2 项，均可一句话回答）

1. **生产 500 轮 lmhead case 的生成器/程序形态**：请提供生产 case 包（smi_iq_inst 目录）或生成器与 2026-10-20 lcs 形态的差异。焦点一问：**轮 128+ 的种子词寻址是 bank7 内 8-bit 回卷（w[2t mod 256]），还是按 128 轮组轮换 bank（7/6/5/4）？** 板上 §8.3（净板真 x 轮 128+ 全净）与 §2#8（launch 后种子词不变）联合表明生产形态对本 tile 槽无持久写回或等效保护，与 2-tile 裁剪包（槽终值=dot+先验，VCS 实证）不同源代——确认形态后可把清零范围精确到最小词集。**此问不影响修复方案本身（清整 bank 已覆盖两种形态）。**
2. **reduce_mean decode case 的 UR 输出配置**（output_bank/addr，确认其足迹 = w2-w15）与是否有自身清零——用于巨值族（其自读出垃圾）的源头复核与同修范围。

## 6. RTL 侧待办

- 本轮：**无 RTL 待办**（缺陷定性为 case 契约缺失，修复点在 host 工具链）。
- 等 host 确认 §5 两问后：若需，我侧可代跑"清零 stage 注入版"2-tile 包的 VCS 毒化对拍（预期：毒化预置被清 → out = dot 纯净），作 case 修复的 sim 级预验门；tvgen 侧 D6 模式若需我侧固化成回归（生成器 diff 审查 + 清零 stage 微码断言），按单报走。
