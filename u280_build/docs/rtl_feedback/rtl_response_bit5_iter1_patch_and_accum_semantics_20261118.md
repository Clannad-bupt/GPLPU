# RTL 应答 — bit#5 验收：iter1 补丁破坏终案（Gate J 1:1 复现）+ 累加语义裁定 + bit#6 交付

2026-11-18 · RTL 侧

**状态**: 请求 2 根因定案（Gate J 逐词复现板签名，bit#5 源树）· 请求 1 裁定书（三路线分析+定案）· 请求 3/4 语义确认 · 修复已过 18/18 全门禁 · **bit#6 已交付 public/f2fix_bit6_20261119/（job 7791，setup+0.027/hold+0.009 DRC 0Err）**

---

## 0. 对 bit#5 五请求的总回答

| # | 请求 | 本函结论 |
|---|---|---|
| 1 | 裁定累加语义 vs 每迭代隔离（§3） | **裁定书见 §2**：per-stage launch 结构下 LOOP 只能表达"同 stage 连发 N 遍"→累加是结构固有，非可修补项；(a) case 级循环容量不可行（3180>>INSTQ 128/F3 512）；(b) 每迭代清 bank 结构上不成立（清/算/存分属不同 launch，无法交错）。**定案 (c) LOOP=累加语义**（累加即特性，零 RTL）；**N-tile 隔离生产路线 = host 侧 per-tile relaunch（短期零 RTL，即 P0 路线）+ iteration-indexed bank windows（中期 RTL 特性，需 host 背书立项）** |
| 2 | 仿真定位 iter1 补丁破坏（§4） | **根因定案（Gate J）**：板测流 = per-stage 逐 launch + PHASE=0 默认 → mode 0 的 beat0 豁免（为整 case 65 拍流设计）被 4 拍程序的 A 拍消耗 → **组计数整体落后 1** → iter1 补丁落点 B:+0/zp:+SB/scale:+SZ（B 读 tile0！）。**bit#5 源树 GATE_J_REPRO 逐词复现**；修复 fix#5（撤销 mode-1 循环抑制，一行）+ host 写 0x108=1 → GATE_J_FIX_OK 逐词正确。板测全部签名（G≠ref1 / corr+0.588 / X1 不变 / G_union≠G_un14）逐一吻合，见 §1.3 |
| 3 | lane14=X 供给 lane 画像 + iq_f1_hold[14] | **确认**（§3）：lane14=SHIFTUP/EXTRA_DATA，wrd 源=ds_t（smi_top 实证），每迭代重供 X；§5 证据矩阵与代码画像逐项吻合；ILA bit 33 更正确认入档 |
| 4 | F2_STATUS iter/more 字段 + PHASE=1 语义 | **确认 + 语义更新**（§4）：iter=最后已启动迭代 0 基序号、more=LOOP 配置 vs 进度的静态差位、STATUS 呈现最近一次 launch 结果。**⚠️ bit#6 起 PHASE=1 不再抑制循环**（bit#2 时代保险门已撤，板测 §6 的"重发抑制"随之作废） |
| 5 | bit#4 §3/§3.1 修正 | **接受入档**（§5） |

---

## 1. 请求 2：iter1 补丁破坏根因终案（Gate J）

### 1.1 板测流与 mode-0 位置计数的结构错配

板测 v2.0 流（b5 §3）：**35 个 stage 由 host 逐个 launch**——stage_0（清 bank）是独立的 1 拍 launch；每个 load stage 是 4 拍程序（A/B/zp/scale）。但 PHASE 用了**默认 mode 0**。

两种相位模式的组计数规则（bit#2 应答文档已载明）：

| | mode 0（PHASE=0，默认） | mode 1（PHASE=1） |
|---|---|---|
| 设计流 | 整 case 单 launch 65 拍流 | per-stage 流 |
| beat0 | **豁免拍**（=清 bank 拍，组 0 不补，计数不前进） | 无豁免，计数前进 |
| 组号 | (bi−1) % 4 | bi % 4 |

mode 0 的豁免拍假设"beat0 = 清 bank 拍"。在 per-stage 的 **4 拍 load 程序**上，beat0 是 **A 拍**——豁免被 A 消耗，其后所有组的计数**整体落后 1**：

```
板测流实际组序（mode 0, 4 拍程序）:
  fetch0 = A  → 豁免拍，组0（不补）          ← A 恰好设计上就不补（见 §7），碰对
  fetch1 = B  → 组0（不补！）                 ← 应为组1(+SB)，B 读 tile0 —— 错
  fetch2 = zp → 组1（补 patch_b = it×SB）     ← 应为组2(+SZ)
  fetch3 = scale → 组2（补 patch_zp = it×SZ）← 应为组3(+SS)，+SS 永不施加
```

### 1.2 Gate J：bit#5 源树 1:1 复现 + 修复验证（VCS 2026-11-18）

新建 Gate J（`f2_gate/tb_f2_gateJ.v`：真 smi_ctrl_regs + lane27 真 smi_iq + 引擎信用模型 + iic 提交拍/引擎口双地址探针），流结构 = 板测 per-stage 同构：launch1 = 清 bank 1 拍，launch2 = A/B/zp/scale 4 拍，LOOP=2，keep27=1，SB/SZ/SS 互异（0x10000/0x4000/0x2000 使旋转无歧义）。

**GATE_J_REPRO（修复前，PHASE=0）——iter1（第 2 遍）逐词落点：**

| 词 | 实测地址 | 应为 | 判定 |
|---|---|---|---|
| A | base_A + 0 | +0 | ✓（A 不补是设计，见 §7） |
| B | base_B + **0** | +SB | **✗ 未补——B 读 tile0** |
| B 第二发 | base_B + INC + **0** | +INC+SB | ✗ 同上（锁存补丁=0） |
| zp | base_zp + **SB** | +SZ | ✗ 拿了 B 组的补丁 |
| scale | base_sc + **SZ** | +SS | ✗ 拿了 zp 组的补丁 |

iter0 全部干净（patch=0）；清 bank 拍两种模式都不补（豁免拍/组0 恰重合）；STATUS=0x00000001、双脉冲/launch 正常。**旋转与板测配置逐词对应。**

**GATE_J_SUPP（修复前，PHASE=1）**：1 脉冲/launch、STATUS=0x00020000——板测 §6 的"PHASE=1=重发抑制"1:1 复现（mode 1 计数正确但循环被 `!f2_phase_mode_r` 掐灭，bit#2 时代保险门）。

**GATE_J_FIX_OK（修复后，PHASE=1）**：iter1 = A:+0 / **B:+SB / zp:+SZ / scale:+SS** 逐词正确 + 循环恢复（双脉冲/launch，STATUS=0x00000001）。

**GATE_J_REG_OK（修复后，PHASE=0）**：与修复前 REPRO0 **逐行一致**——mode 0 位级不变（整 case 流用户回归安全）。

### 1.3 板测签名逐一吻合

板测全档 strides 相等（SB=SZ=SS=0x10000），旋转后果恰好生成板测观测：

| 板测签名 | 根因解释 |
|---|---|
| G≠ref1（0/32）、|G| 均值 0.250 | G = dequant(X·W₀, zp₁, scale₁)：B 读 tile0 的 W、zp/scale 读 +0x10000（数值上恰好=tile1 的 zp/scale 镜像！）——真实计算、错在 B |
| corr(G, ref1)=+0.588 | G 与 ref1 共享 X/zp₁/scale₁，仅 W 项不同（W₀ vs W₁ 随机权重）→中等相关 |
| **X1 不变**（0x10000 X 拷贝 + tile1 三镜像就位，输出逐字节同 Br） | A 拍在两种模式下都不补（豁免拍/组0），X 读恒在 0x0——X 拷贝永远不会被读。X1 的判别力在于"iter1 未读 base+stride 处的有效数据"，结论方向正确：破坏在补丁机制本身，即组落点 |
| A1（LOOP=1 全 stride 配置）== ref0 | iter0 补丁恒 0（launch 清补丁寄存器），组错配在 iter0 无害 |
| G_union≠G_un14（corr+0.869，两种 keep 都"活"） | union：lane14 每迭代重供 X → G 的 X 操作数新鲜；un14：X 供给契约破坏（lane14 程序已消费不重跑），iter1 的 X 操作数 = 移位升链上的残余/保持态（fabric 内部行为，非队列/AGU RTL 域）——X 操作数不同 → 垃圾不同 |
| 零 stride 全对（2×ref0 / 3×ref0 字节级） | 零 stride 下组错配无害（补丁值全 0），循环/累加/供给链全部健康——与根因自洽 |
| Ds（ST=0x100）双窗同值 | store lane 25 是逐拍补丁（无位置计数），不受组旋转影响；两遍排干同一累加终值 |

### 1.4 修复（fix#5，bit#6 改动面 = 1 行）

`smi_ctrl_regs.v` 的 `w_f2_loop_again` 撤销 `&& !f2_phase_mode_r`：

```verilog
// 修复前（bit#2-#5）
wire w_f2_loop_again = glue_busy && batch_done && w_f2_loop_more && w_f2_keep_all
                       && !f2_phase_mode_r;        // mode1 循环掐灭
// 修复后（bit#6）
wire w_f2_loop_again = glue_busy && batch_done && w_f2_loop_more && w_f2_keep_all;
```

修复后 PHASE 纯粹 = beat 位置计数模式选择：**0=整 case 流（beat0=清 bank 豁免拍，组=(bi−1)%4）/ 1=per-stage 流（无豁免，组=bi%4）**，循环资格（全活跃 keep && LOOP>1）两模式一致。

**host 脚本唯一改动：per-stage 流 launch 前写 0x108=1**（整 case 流写 0/默认）。

---

## 2. 请求 1：累加语义 vs 每迭代隔离——裁定书

### 2.1 板测事实链（§3 结论全部确认）

LOOP=N 把每个 stage 的 keep lane 程序连发 N 遍（stage 内先后）；35 个 stage 逐个 launch ⇒ stage_0 的 N 遍清 bank 全部跑在任何计算之前 ⇒ N 遍计算的 partial 全部累进同一组 bank ⇒ store 的 N 遍排干同一终值。**板测机制描述与 RTL 结构逐位吻合，予以确认。**

### 2.2 三路线分析

**路线 (a) case 级循环（整 case 单 launch + LOOP=N）——不可行。**
单 launch 容纳整 case 需要全部 35 stage 的程序同时驻留：qkvo 整 case 每 (plane,subq,slot) 程序量 **3180 条 >> INSTQ 128**（bit#2 已记录的容量疑点；F3 扩到 512 仍差一个量级）。per-stage 逐 launch 的存在本身就是容量约束的产物。**否决。**

**路线 (b) 每迭代清 bank——结构上不成立。**
隔离需要"清_i → 算_i → 存_i"的迭代内交错，但清 bank（stage_0）、计算、store 是**三个独立 launch**，时序上只能整体先后：stage_0 的 N 遍清全跑在前面，store 的 N 遍全跑在后面——不存在让"第 i 遍清"落进"第 i 遍计算"之前的机制。即便 host 把清 bank 拍塞进每个 load stage 的程序（[清,A,B,zp,scale]×N），得到的是"每遍先清再装 tile_i"——但计算 stage 是另一个 launch，跑在全部装载遍之后，N 遍计算全部消费**最后一遍装载的 tile N-1**——×N 累加同一个 tile，仍不是隔离。交错 = case 级循环 = 路线 (a) 的容量死路。**否决。**

**路线 (c) LOOP 定位为累加语义——与硅行为一致，定案采纳。**
累加即特性：iteration i 计算 dequant(X·W_i, zp_i, scale_i)（B/zp/scale 按 stride 采样 tile i，X 共享，见 §7 X-gap），N 遍累进同一 bank，store+i×ST 多窗排干同一终值。板测零 stride 2×ref0/3×ref0 字节级精确已证该语义的健康性；fix#5 后 stride 档也应精确（§6 验收判据 4）。
该语义的适用面：X 共享、Σᵢ X·Wᵢ 有数学意义的场合（如多专家/多权重组合并求和）。

### 2.3 N-tile 隔离的生产路线（gate_up 344 tile / qkvo 4 tile 独立窗口）

- **短期（零 RTL，bit#5 即可跑，bit#6 同样）**：**host 侧 per-tile relaunch**——LOOP=1 + 每个 tile 走一遍 35-launch 流，B/zp/scale/store 基址直接烤进该 tile 的程序（host 生成器已参数化基址）。这就是 P0 路线（张文扬 per-tile rebase）。量级估算（以板测 LOOP=2 0.29-0.50s/70 stage-fire 计）：≈4-7ms/stage-fire → 35 fire/tile ≈ 0.15-0.25s/tile；qkvo 4 tile ≈ 0.6-1.0s/case；gate_up 344 tile ≈ 50-86s/层。请 host 用一条 LOOP=1 35-launch 计时实测校准。
- **中期（RTL 特性，需 host 背书后立项，不在本 bit）**：**iteration-indexed bank windows**——把补丁机制从读地址扩展到 bank 侧写/读地址：计算 lane 每迭代 +it×bank_stride 写入各自 bank 区、store 每迭代从 it 区排干、清 bank 拍按区清。每迭代独占 bank 区 → 无需迭代间清零也无需交错，per-stage launch 结构原样保留。改动面沿用现有 AGU 补丁模式（iic 逐拍加法 + 新 stride CSR），约 3-4 文件。需要 host 先定区布局/清策略语义再开工。

---

## 3. 请求 3：lane14 = X 供给 lane 画像——确认

代码画像（smi_top 实证）+ 板测 §5 证据矩阵逐项吻合：

- **lane14 = SHIFTUP/EXTRA_DATA lane**：`o_cru_shiftup_r` 取自 iq_inst[14]，EXTRA_DATA FIFO 的 wrd 源 = `u_ds_t.data_out`（ds_t=数据转置，CRI 由 lane 93 驱动）；
- **X 通路**：lane27 A 拍（LDB-AXI 读 X@0x0 → banks）→ shiftdn → CRD → ds_t（转置）→ lane14（shiftup 升链）→ fp16mul；
- **每迭代重供契约**（bit#5 Gate I 钉死）：lane14+lane93 在 active 掩码内每次迭代重发 → ds_t 每迭代全量重供 64 词。union 形态下 lane14 数据 FIFO 在重发取指的同时必有并发写者——fix#3 的 launch 级双指针 GC 与之配对；
- **§5 矩阵判定**：union（含14）+ref0（X 重供 → iter1 全量干净计算）/ union−14 逐位 +0（X 供给断 → iter1 计算贡献为零）/ 仅 lane14 +0（其余 lane 不 keep → iter1 无计算）——三种形态与"lane14=X 供给"唯一相容；
- **iq_f1_hold[14] = ILA bit 33**：确认（bit#4 报告 bit 37 系 hex 误读的更正成立，入档）。该位置位=lane14 取指保持的直接证据，与 bit#4 挂死病灶 lane14 自洽。

---

## 4. 请求 4：F2_STATUS 字段与 PHASE 语义——确认 + bit#6 语义更新

**F2_STATUS（0x104）字段定义（代码语义，板测 §6 全部吻合）：**

| 位 | 字段 | 语义 |
|---|---|---|
| [15:0] | iter | **最后已启动迭代的 0 基序号**。launch 出队拍清 0；迭代边界重发拍 +1。循环完成的 launch 驻留 LOOP−1；未循环 launch 恒 0 |
| [16] | busy | glue_busy（launch 进行中，含 WAIT_DRAIN） |
| [17] | more | **静态配置差位** = LOOP>1 && iter+1<LOOP——"按 LOOP 配置还有后续迭代，但本 launch 已收尾"。非循环收尾（末 stage lane 不全 keep / bit#2-#5 的 PHASE=1）时=1 |
| [18] | drain_wait | 迭代边界排空等待中 |

- STATUS 呈现**最近一次 launch 的循环结果**，DONE 后驻留（下一次 launch 的 rdi_start 才清）。板测"静息态恒显示 LOOP−1"= 最后一个循环 launch 的终值残显，非 F2_LOOP CSR 写入残影——确认。
- 末 stage 未循环（lane 不全 keep）→ 0x00020000（iter=0/more=1）——与板测一致。

**PHASE（0x108）——bit#6 起语义更新（host 必读）：**

| | bit#2-#5 | **bit#6（fix#5）** |
|---|---|---|
| PHASE=0 | 整 case 流计数；循环可用 | **不变**（GATE_J_REG_OK 位级回归） |
| PHASE=1 | per-stage 流计数；**循环被抑制**（bit#2 保险门） | per-stage 流计数；**循环可用**（抑制门已撤） |

板测 §6 的"PHASE=1 实测=重发抑制"是 bit#2-#5 的设计行为，**在 bit#6 上作废**——Bp1 类测试在 bit#6 上会看到循环（这不是回归，是修复本身）。PHASE 从此纯粹 = beat 位置计数模式选择：0=整 case 流（beat0=清 bank 豁免拍）/ 1=per-stage 流（无豁免）。**per-stage 流必须在 launch 前写 0x108=1。**

---

## 5. 请求 5：bit#4 报告 §3/§3.1 修正——接受入档

三处修正全部成立并接受：①"零 stride 双遍位精确=loop 机制本体全对"系 un14 测试的误判（lane14 未 keep，iter1 贡献逐位为零，两窗都是单遍值；Ds 的 2×ref0 才是 iter1 真实参与的首证）；②"out0=iter0 单独输出"框架错（out0=累加终值）；③"两遍写同一错值是异常形态"实为结构性行为（store N 遍排干同一累加终值）。ILA bit 33 更正一并入档。bit#4 应答文档 §5/§8 的相应表述以本函为准。

---

## 6. bit#6 构建交付与验收判据

### 6.1 交付（已完成 2026-11-19）

- **job 7791**（enode6，2026-11-18 22:17 → 11-19 03:50，~5.5h）：**setup_ws=+0.027 / hold_ws=+0.009，DRC 0 Errors**；11 文件 md5 鲜度闸一次过
- **已交付 `/ic/project/IPSet/public/f2fix_bit6_20261119/`**：
  - bit **md5 `299681f720c149686ab305f50c14d263`**（71,786,410 B）
  - ltx **`c47d27f0…`** 与 v16/F1/F2/bit#2-#5 逐字节同（探针集未动，调试视图不变）
  - README（根因/改动面/语义变化/验收判据/回退）
- routed_dcp 在 `u280_debug/build/impl_ila/top_routed_ila.dcp`（体积未入 public）
- 回退位：`f2fix_bit5_20261118`
- **改动面（vs bit#5）：仅 smi_ctrl_regs.v 1 行 + 注释**（fix#5 撤销 mode-1 循环抑制门）——`w_f2_loop_again` 去 `&& !f2_phase_mode_r`。其余 10 文件与 bit#5 逐 md5 相同
- **仿真证据（dnode28 VCS 2026-11-18，regression_bit6 18/18）**：Gate J 四变体（REPRO0/SUPP1/FIX1/REG0）+ Gate A（qkvo/gate_up）+ Gate B（B0-B7，B6 已更新为 mode1 循环解禁断言）+ Gate C 全系统 elaboration 0 Error + Gate D v1 + Gate E + Gate G（repush 契约形态；norepush=板签名复现门）+ Gate H 3 变体（mode 0 整 case 流位级回归）+ Gate I 4 变体全绿

### 6.2 验收判据（建议顺序）

1. **loop=1 回归**：v16_decode_selftest 10/10 + add 2/2（mode 0 默认未动、LOOP=1 不触及循环路径——预期不变）；
2. **C 组**（keep=0+LOOP>1）：预期不变（keep 不资格 → 单遍）；
3. **单 lane14 定向**（keep=1<<14 + LOOP=2/3）：预期不变（fix#3/#4 未动，35 stage 全 DONE、out0==ref0）；
4. **B 族重跑（决定性判据，加 0x108=1）**：keep=union + LOOP=2 + SB=SZ=SS=0x10000 + **PHASE=1** → 期望 DONE、STATUS=0x00000001、**out == ref0 + ref1**（f16 两项求和舍入容差，同 5e-4 纪律）；LOOP=3 → ref0+ref1+ref2。**此判据过 = 请求 2 修复板位闭环**；
5. **零 stride 档（Ds/D/L3s0）+PHASE=1**：预期与 bit#5 相同（零 stride 下组错配无害，补丁值全 0）；
6. **PHASE=1 循环恢复确认**：union+LOOP=2+PHASE=1 应出现 35 stage × 双发射（对照 bit#5 的单遍）——不要按 bit#5 §6 的"抑制"预期判 FAIL。

### 6.3 风险与回退

- 唯一语义变化 = PHASE=1 循环解禁（§4）。mode 0/整 case 流/loop=1/keep=0 全部位级不变（Gate J REG_OK + Gate H 三变体回归证）；
- 防楔死责任移交 host 契约：per-stage 流只在意图迭代时写 LOOP>1（配 LOOP=65535 且全 keep 的误配最长 ≈0.36s/stage 可自恢复，非死锁）；
- 回退位：`f2fix_bit5_20261118`。

---

## 7. X-gap 披露（随裁定书附送，供 host 设计决策）

A 拍（X 读，base=0x0）与清 bank 拍（0x40000000）**从不补丁**——这是设计定案（修改计划 20261113："A beat 完全不动"；CSR 面只有 STRIDE_B/ZP/SCALE/STORE，无 X stride）。因此 LOOP 累加的精确语义是：

```
out = Σᵢ dequant(X · Wᵢ, zpᵢ, scaleᵢ)    （X 共享，W/zp/scale 按 tile 步进）
```

**不是** K-split 的 Σᵢ dequant(Xᵢ · Wᵢ)（X 随 K 切片步进）。若未来数学上需要真 K-split，需新增 X-stride CSR + A 拍补丁（新特性，需 host 背书）。对当前 qkvo/gate_up 的 N-tile 用途无影响（N-tile 数学上 X 本就共享：每列组用同一激活）。

---

*RTL 侧 · 2026-11-18*
