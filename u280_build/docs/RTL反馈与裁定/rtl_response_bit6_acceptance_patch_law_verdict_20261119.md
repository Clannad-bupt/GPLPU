# RTL 应答 — bit#6 验收：判据 1/2/3/5/6 确认 + 判据 4 定律重裁定（补丁量生成无罪 · 结构性机理 · Σref 两路线）

2026-11-19 · RTL 侧

**状态**: 判据 1/2/3/5/6 PASS 全部确认（fix#5 板位闭环，组映射字节级证实）· **判据 4 FAIL 根因重裁定——"补丁量=(LOOP−1)×stride 作用于全遍"假设被证伪**（新 Gate J LOOP=3 判别用例 + 源码级排除）：补丁量逐遍正确，定律 = **per-stage 流的结构性行为**（load stage 的 N 遍先把 bank 写成最后一遍的 tile，compute stage 的 N 遍随后消费同一终值）· bit#7 决定与 Σref 生产路线见 §4

---

## 0. 对 bit#6 验收的总回答

| # | 事项 | 本函结论 |
|---|---|---|
| 1 | 判据 1/2/3/5/6 PASS | **确认**。fix#5 板位闭环：PHASE=1 组计数把 SB/SZ/SS 全部落到正确拍（单 stride 隔离字节级 ×3）；loop=1/C 组/K14 位级不变；零 stride 档与 bit#5 相同；STATUS iter=LOOP−1 驻留与 §4 字段表一致 |
| 2 | 判据 4 FAIL 根因（§2 定律） | **重裁定：补丁量生成逻辑无缺陷**。新增 host §3 点名的 LOOP=3 判别用例（Gate J EXPECT=4）：**pass0=+0 / pass1=+1×S / pass2=+2×S 逐词 PASS**——"预载终值"假设预测 pass0=+2S，实测 +0。定律的真实机理是**结构性的**：load stage 的 N 遍（每遍读 tile i，补丁逐遍正确）先跑完，bank 只留最后一遍的 tile N−1；compute stage 的 N 遍（bank 读地址迭代不变）全部消费同一终值并累加 → out = N×H((N−1)×S)。见 §1 |
| 3 | §2.3 bit#5 勘误（5 条） | **全部接受入档**。本侧对应更正一并入档：b5 应答 §1.3 的 out 组成模型（"ref0+G"）作废，实为 2×G；G=h011 的刻画本身正确且被本次板测追认（bit#5 B == 2×h011 字节级）。见 §2 |
| 4 | §3 Gate J 判别盲区 | **承认，已补齐**。LOOP=2 数值重合盲区判断完全正确；L3 用例已实现并通过（GATE_J_L3_OK），FIX1/REG0 复跑无回归，已入回归脚本。见 §3 |
| 5 | §4 bit#7 修复请求 | **修复方向答复**：补丁量生成无可修项；"只改补丁量生成逻辑"达不到 §4 语义（数学论证见 §4.1）。Σref 两条生产路线：**路线一（立即可用，零 RTL，bit#6 直跑）host per-tile relaunch** + **路线二（RTL 特性，需 host 背书立项）iteration-indexed bank windows**（设计草案见 §4.3）。**不发布无功能变化的 bit#7**。见 §4 |

板上现场已由 host 清零（KEEP_MASK=0/LOOP=1/CTRL=0），无需 RTL 侧动作。

---

## 1. 判据 4 FAIL：定律重裁定——证据链

### 1.1 Gate J L3（host §3 原文请求的判别用例，已实现并通过）

`f2_gate/tb_f2_gateJ.v` 新增 `+EXPECT=4`（L3FIX）：LOOP=3、PHASE=1、keep27=1、SB/SZ/SS 互异（0x10000/0x4000/0x2000），板测 per-stage 同构流（launch1=清 bank 1 拍，launch2=A/B/zp/scale 4 拍），bit#6 源树（ctrl_regs 5510f1c0）真 RTL。**load stage 三遍逐词落点：**

| 遍 | B 发射 1 | B 发射 2（+INC） | zp | scale | 补丁寄存器（rdi_start 拍快照） |
|---|---|---|---|---|---|
| pass0 | base_B + **0** | base_B + INC + **0** | base_zp + **0** | base_sc + **0** | {B:0, Z:0, S:0} |
| pass1 | base_B + **0x10000** (+1×SB) | +INC+1×SB | base_zp + **0x4000** (+1×SZ) | base_sc + **0x2000** (+1×SS) | {B:0x10000, Z:0x4000, S:0x2000} |
| pass2 | base_B + **0x20000** (+2×SB) | +INC+2×SB | base_zp + **0x8000** (+2×SZ) | base_sc + **0x4000** (+2×SS) | {B:0x20000, Z:0x8000, S:0x4000} |

STATUS=0x00000002（iter=2）、INT=2（每 launch 末遍一次）、A 拍三遍恒 +0（设计）、清 bank 拍恒不补。**GATE_J_L3_OK。**

**这是"预载终值"假设的直接反例**：若补丁量在循环开始时预载 (LOOP−1)=2×S，pass0 的 B 应提交 base_B+0x20000——实测 +0。同时 launch 边界清 0 生效（launch1 终态补丁=2×S，launch2 pass0 归零）——"跨 launch 残留"亦排除。

### 1.2 源码级排除"终值/剩余数当步进量"

`smi_ctrl_regs.v` 补丁寄存器全生命周期（无其他写点）：

- **launch 出队拍清 0**（:548-551：`f2_patch_b_r <= 40'd0` 等 4 项，与 `f2_iter_r <= 0` 同拍）；
- **迭代边界拍装载 (iter+1)×stride**（:501-504：`f2_patch_b_r <= w_f2_mul_b[39:0]`，乘子 `w_f2_iter_p1 = f2_iter_r + 1`，:218/:221-224）。

全文件**不存在任何以 LOOP 配置（`w_f2_loop_eff`）为乘子的补丁装载路径**——LOOP 仅出现在循环资格比较（:298 `w_f2_loop_more`）。host §4 的两个疑点（"把循环终值/剩余数当成了步进量"或"预载终值且逐遍不更新"）在源码级均无对应路径。

### 1.3 结构机理：定律的真实来源

两个作用域事实 + 一个时序事实：

**① 补丁只改 HBM 读源，不改 bank 目的地。** 补丁加法器只存在于 IQ25/27 两个 lane 变体（`smi_iq_iic.v` :388-392），且只加到 `w_operate_micro_addr` → 微指令 **bits[52:13] = gr_base（HBM 读源）**；code 位与尾段（bank/side-band 字段）原样通过（:407）。LDB-AXI 读回数据落 bank 的目的地字段逐遍不变——**第 i 遍读的 tile i 覆盖第 i−1 遍的 tile**。

**② compute 侧对迭代盲。** UR lane 16-23 / FP16MUL lane 4-7 走 `g_f2_agu_bypass`（补丁恒 0），其 bank 地址（[7:0]/[1:0]）逐遍不变。compute 第 i 遍读哪个 bank 槽与 i 无关。

**③ per-stage 流的 launch 序列化**（b5 §3 host 自述："stage_0 清 bank 的 N 遍全部跑在任何计算 stage 之前"）。load stage 的 launch 先跑完全部 N 遍，bank 终值 = tile N−1 的 (W, zp, scale)；**此后** compute stage 的 launch 才开始，其 N 遍（读地址迭代不变）全部消费同一终值并累加：

```
out(LOOP=N) = N × dequant(X·W_{N−1}, zp_{N−1}, scale_{N−1}) = N × H((N−1)×S)
```

**= 板测定律，N=2/3/4 三点全中。**

### 1.4 板测数据全量重解（结构模型 vs 每条观测）

| 板测观测 | 结构模型预测 |
|---|---|
| B(LOOP=2) == 2×h111 = 2×ref1 字节级 | load 两遍读 tile0/tile1 → bank 终值 h111 → compute 两遍各算 h111 累加 = 2×h111 ✓ |
| 仅 SB == 2×h100 / 仅 SZ == 2×h010 / 仅 SS == 2×h001（字节级） | bank 终值 = **最后一遍**的读（SB 落 B 拍 ✓ fix#5 组映射板位证实）→ compute ×2 ✓ |
| B3 == h222×3（27³ 穷举归一） | load 三遍 tile0/1/2 → bank 终值 h222 → ×3 ✓ |
| B4 == 4×ref3 字节级 | load 四遍 → bank 终值 h333 → ×4 ✓ |
| **bit#5 B (PHASE=0) == 2×h011 字节级** | PHASE=0 旋转下 load 最后一遍（pass1）读 (W₀, zp₁, scale₁)——恰为 Gate J REPRO 的逐词落点（B:+0/zp:+SB/scale:+SZ）→ bank 终值 h011 → compute ×2 = 2×h011 ✓（b6 §2.2-4 板测追认与本模型逐字吻合） |
| bit#5 un14 == 1×h011 字节级（256/256B） | bank 终值同为 h011；compute 两遍中第 2 遍 X 断供（lane14 不重发，供给契约见 bit#5 终案）贡献恰 0 → 1×h011 ✓ |
| 零 stride Ds == 2×ref0 / L3s0 == 3×ref0（31/32） | bank 终值 = tile0 → N×h000 = N×ref0 ✓（N 项累加舍入次序与 31/32 纪律一致） |
| Ds 双窗同值（out0==out1） | store stage 在 compute stage 之后 launch，两遍排干同一累加终值 ✓ |
| B_xc（X 拷贝）== B 逐字节 | A 拍不补（设计，X-gap），X 拷贝永不被读 ✓ |
| A1(LOOP=1 全 stride) == ref0 | 单遍：bank = tile0 → 1×h000 ✓ |
| C 组 / K14 == ref0 | keep 不资格 / load 队列不激活 → 单遍无补丁 ✓ |

**零残差。** 含 bit#5 的全部观测在结构模型下重新闭合（含 b6 §2.3 的 5 条勘误方向）。

### 1.5 为什么两个模型在板测上数值等价——Gate J 是唯一拆解器

"补丁卡终值 (N−1)×S"与"补丁逐遍正确 + compute N× 终值"对**全部 load 侧观测量测给出相同预测**——两模型的 bank 终值相同（都是最后一遍的读）。单 stride 隔离档因此**不能**证明"该 stride 施加于两遍"（b6 §2.2-1 的注意项）：它只证明最后一遍带了该 stride（前一遍的读已被覆盖）。唯一拆解器 = 直接观测 load 提交地址随遍数的演化 = Gate J。**L3 已裁决：逐遍正确，0/1×S/2×S。**

---

## 2. §2.3 勘误接受 + 本侧更正

host 五条勘误（iter0 干净框架作废 / 补丁机制破坏撤回 / X1 字段级破坏撤回 / §3 每遍读不同 tile 作废 / B3 无匹配同解）**全部接受入档**。

本侧对应更正（b5 应答文档 `rtl_response_bit5_iter1_patch_and_accum_semantics_20261118.md`）：

- **§1.3 表的 out 组成模型作废**："out = ref0 + G（iter0 干净 + iter1 垃圾）"框架错误，实为 out = 2×G（compute 两遍消费同一终值 bank）。该表中 **G = dequant(X·W₀, zp₁, scale₁) = h011 的刻画本身正确**，且被本次板测追认（bit#5 B == 2×h011 字节级）——G 从来就是 h011，错的只是 out 的分解方式。
- Gate J 的 REPRO（组旋转逐词）与 FIX（组映射）验证不受影响——b6 单 stride 隔离字节级 ×3 证实组映射全部正确。
- b5 应答 §2.1"板测机制描述与 RTL 结构逐位吻合"一节中"每遍 partial 累进"的表述，按本函 §1.3 结构机理修正：累加发生在 **compute stage 的 N 遍**，消费的是 **load stage 留下的单一终值**。

---

## 3. §3 Gate J 判别盲区——承认与补齐

host 指出完全正确：FIX1 在 LOOP=2 下验证，(LOOP−1)=1 与"第 1 遍应 +1×S"数值重合，且未断言 iter0 地址——**盲区属实**。已补：

- `tb_f2_gateJ.v` 新增 `+EXPECT=4`（L3FIX，LOOP=3 固定）：断言 pass0=+0 / pass1=+1×S / pass2=+2×S（host 建议的原样断言集）；
- **结果 GATE_J_L3_OK**（§1.1 表）；
- FIX1/REG0 复跑无回归（TB 改动零影响）；
- 已入 `run_regression_bit6.sh`（J_l3fix 用例 + 判定标记）。

---

## 4. bit#7 决定与 Σref 生产路线

### 4.1 为什么"只改补丁量生成逻辑"达不到 §4 语义

per-stage 流下 out = N_compute × h(bank 终值)（§1.3）。补丁量的任何改变只能改变 **bank 终值是哪个 tile**（即 N×h(哪个)），不可能让 compute 的第 i 遍读到 tile i——compute 侧的 bank 读地址在补丁作用域之外（§1.3-②）。§4 请求的语义（第 i 遍读 base+i×S、out=Σᵢ dequant(X·Wᵢ,zpᵢ,scaleᵢ)）需要"每遍 compute 消费不同 tile"，超出补丁机制的表达力。**故不发布无功能变化的 bit#7**（补丁生成无缺陷，无可修项；fix#5 保持）。

### 4.2 路线一（立即可用，零 RTL，bit#6 直跑）：host per-tile relaunch

裁定书 §2.3 短期路线的直接应用：

- **LOOP=1**（全部 stage 单遍）+ **每个 tile 走一遍 35-launch 流**，B/zp/scale/store 基址直接烤进该 tile 的程序（host 生成器已参数化基址）；
- 每 tile 输出落独立窗（store 基址参数化），host 读回求和 = **Σref**；或同窗由 host 累加；
- 量级（裁定书估算，以 LOOP=2 0.29-0.50s/70 stage-fire 计）：≈4-7ms/stage-fire → 35 fire/tile；**qkvo 4 tile ≈ 0.6-1.0s/case；gate_up 344 tile ≈ 50-86s/层**。请 host 用一条 LOOP=1 35-launch 流实测校准。

### 4.3 路线二（RTL 特性，需 host 背书后立项）：iteration-indexed bank windows

把补丁机制从 HBM 读源扩展到 **bank 侧**，使 per-stage 流原地获得 Σref/N-tile 隔离：

- **语义**：load 第 i 遍把 tile i 写入 bank 区 i（bank 目的地 +it×bank_stride）；compute 第 i 遍从区 i 读（bank 源 +it×bank_stride），**累加目的地固定**；store 排干固定累加区；清 bank 拍可按区清。
- **实现面**：新 CSR `F2_BANK_STRIDE`（建议 0x110，cfg_rst 清 0=现行为）；IQ27 LDB-AXI 的 bank 目的地字段进补丁；UR 16-23 / FP16MUL 4-7 的 bank 源地址进补丁（位域 [7:0]/[1:0]，逐 lane 定位）；ctrl_regs CSR + iic 补丁扩展 + smi_iq/smi_top 穿透。**改动面估 3-4 文件**。
- **需 host 先定 4 件事**：① bank 区步进与每 tile bank 足迹（迭代上限 = bank 容量/足迹，需按 qkvo/gate_up 实测足迹核对）；② 哪些 lane 的 bank 地址进补丁（逐 lane 清单，含 zp/scale 供给路径是否同样分区）；③ 清 bank 语义（全清 vs 按区清）；④ store 窗策略（固定累加区单窗 vs 按迭代多窗）。
- 立项节奏（对齐 F2 经验）：RTL 1d + 仿真门 1d + 构建 4-5h。

### 4.4 决定

- **bit#7 不发布**（无功能变化即无验收对象）；
- fix#5 保持（判据 1/2/3/5/6 板位闭环）；
- host 选路线：**P0 可立即在 bit#6 上开跑**（零 RTL）；bank-windows 背书后立项（本函 §4.3 草案 + 4 个待定项即立项书底稿）。

---

## 5. 复现与产物

- 判别用例：`f2_gate/tb_f2_gateJ.v` `+EXPECT=4`（GATE_J_L3_OK）；回归脚本已含 J_l3fix；
- 本轮无 RTL 改动——bit#6 源树（ctrl_regs 5510f1c0）即复现树；
- host 板测脚本/数据清单（§5）与本裁定逐项对账见 §1.4 表。

---

*RTL 侧 · 2026-11-19*
