# RTL 应答 —— F2 硬件 N 循环 + AGU stride 补丁（bit #2）

**日期**：2026-11-16
**应答对象**：《RTL反馈_F1验收通过_F2开工_20261115.md》（三项待确认 + qacnt 口径）
与《RTL修改需求_F1F2F3_20261114.md》§2/§7.1/§7.2/§7.3/§7.5。
**基线**：F1 bit #1（job 7460，板上验收通过 2026-11-15）。
**改动面**：`smi_iq_iic.v` / `smi_ctrl_regs.v` / `smi_iq.v` / `smi_top.v` 四文件；
dispatcher 与两 queen 保持 v16+F1 原样（md5 e69657e6 / 2520724c 不变）。

---

## 0. 一页结论

| 事项 | 定案 |
|---|---|
| §7.1 位置计数相位 | **0x108 相位模式位两方案全实现**，默认 0 = 整 case 单 launch（F1 板证协议 + prologue 豁免）；**请 host 定案用哪个流**（见 §1） |
| §7.2 tap 物理位 | 确认 tap = IQ RAM 条目 **bits[52:13]**（金样位级比对实证，零错位） |
| §7.5 CSR 段址 | 确认 **0x0F0 段**（0x0F0-0x108），避开 qacnt 0x084-0x0B8 与 KEEP 0x0E0-0x0EC |
| qacnt 口径 | **选 (a)** 语义说明 + F2 期新观测窗口（见 §4，无需 ILA） |
| F2 迭代单位 | 一次迭代 = **一个完整 launch**（§7.3 verbatim），边界条件见 §3 |
| down 形状 | **F2 硬件循环被 F3 阻塞**（173 拍 > INSTQ 128 深度），见 §5 |
| 仿真门 | A（iic 两 case T1-T5）/ B（ctrl B0-B6）/ C（全系统 lint 0 Error）全 PASS |
| bit 交付 | job 7462，见 §8（构建完成时填） |

---

## 1. §7.1 相位对齐定案：0x108 相位模式位（协议矛盾的解决）

### 1.1 矛盾本身

- **§7.1**（host 修正案）要求"位置计数随 **per-stage 的 rdi_start** 归零"——前提是
  每个 load stage 各自发一次 launch（4 拍一段）。
- **§7.3**（loop 插入点）要求"iter++ 后**重发 rdi_start_new**"= 一次迭代重发一个
  launch；§7.4 数据"逐队列行数 = 1 + 4×nkb（65/173）**每 launch**"也把整 case
  记为单 launch。
- 两者对"launch 的粒度"定义相反：per-stage 重零在单 launch 流里不存在归零点
  （一次 launch 只有一个 rdi_start）；单 launch 流在 per-stage 重零下不存在
  （每段各自归零，无需豁免）。

### 1.2 解决：两种流都实现，0x108 选流（复位默认 = F1 板证流）

`0x108 F2_CTRL[0]`（RW，cfg_rst/硬复位清 0）：

| 模式 | 流 | 位置计数 | 组判定 |
|---|---|---|---|
| **0（默认）** | 整 case 单 launch（65 拍流，F1 板证协议） | 随 **launch 的 rdi_start** 归零 | **beat 0（清 bank）豁免不补**；beat k≥1：组 = (k−1) mod 4 → 0=A 不补 / 1=B / 2=zp / 3=scale |
| **1** | per-stage 逐段 launch（1 拍清 bank + 各 4 拍） | 随**每个 rdi_start** 归零（§7.1 原案） | 段内 bi mod 4 → 0/1/2/3，无豁免（清 bank 段单拍落 0 = 不补，天然正确） |

两模式在 iic 内同一 2bit 计数器实现（`f2_phase_mode` 端口穿透 iic/smi_iq/smi_top），
**模式 1 下 F2 循环重发恒被相位模式门掐灭**（`w_f2_loop_again &= !f2_phase_mode_r`）——
per-stage 流手动逐段驱动时 F2 循环必须惰性，mode 1 位级等价 F1 现状
（防"配好整 case 后切 per-stage 调试流忘清 loop_count"的 128 次重发楔死）。

**请 host 定案：F2 验收跑哪个流（写 0x108 哪个值）。RTL 默认 0 = 单 launch 流。**
两流的组补丁语义都过了仿真门（§6 Gate A T1-T3 / T4）。

### 1.3 组白名单（澄清④ 方案 2 定案）

- 方案 2（队列内 beat 位置白名单）已实现；方案 1（padding bit 烙组号）不需要。
- IQ27（ldb_axi）：组 = B/zp/scale 三组白名单，A 与清 bank 拍不补。
- IQ25（stb_axi）：**每拍全补** patch_store（澄清⑤ 定案，无位置逻辑）。
- 其余 IQ：`w_f2_patch ≡ 0`（generate 旁路，位级等价现状）。

---

## 2. §7.2 补丁 tap 物理位确认

- AGU 补丁加法器 tap 的是 iic 内部 beat 向量的 **bits[52:13]**（= IQ RAM 条目
  bits[52:13]，即 host 双验证的 gr_base = code[13:53)）。iic 内部向量定义头在高位
  [153:104)，与 host 布局同向，无 {code,head} 换序、无 50bit 错位。
- **实证**：Gate A 金样模型按 `gr_base = beat[52:13]`、补丁 = 40b 加法、两 case
  （qkvo/gate_up）× 三迭代全 81 词位级全中（§6）。若 tap 错位，补丁会打进
  first_strb/last_strb 域，金样比对第一词即爆。
- padding bit 订正确认：每条目 6 个空闲位 = **bits[159:154]**（F2 未用，零格式改动）。

---

## 3. F2 迭代单位与边界条件（§7.3 verbatim + 一项前提）

**迭代单位 = 一个完整 launch**（单 launch 流下 = 整 case 65 拍取指流；per-stage
流下循环不生效，见 §1.2）。硬件序列：

1. host 配 CSR（LOOP/STRIDE/KEEP/相位模式）→ cfg_en → START → glue 发 rdi_start，
   `f2_iter=0`，四个补丁寄存器全零（**iter=0 补丁全零 → 未写 CSR 的 launch 位级
   等价 F1 现状**）。
2. 本 launch 全部激活 lane 的 queen 报 rdi_done（done_bitmap 收齐）→ batch_done：
   - **迭代边界**：`iter+1 < loop_count` 且激活 lane 全 keep=1 且 phase=0 →
     不置 DONE、不出 START 队、不发 INT；`iter++`，四补丁寄存器 ← `(iter+1)×stride`
     （17b×32b 乘法，边界拍一次性更新），重发 rdi_start（对下游 queen 等同 host
     背靠背 launch，keep=1 免重推、从 0 重取）。
   - **末遍**：置 smi_iq_done（0x024 可读）、INT 计一次（`intid_hw++`）、glue 释放。
3. **边界条件（host 时序前提，请知悉）**：迭代重发拍 = 全队列 **fetch 完成**拍
   （rdi_done 已收齐），**引擎侧 ring 尚在排空**——与 F1 板证 keep=1 背靠背 relaunch
   完全同型（环内 per-IQ FIFO 保序：迭代 k 的全部发射先于迭代 k+1 的同队列发射；
   dly_queen afull 反压节流每遍取指，无溢出路径）。
   **host 契约不变**：DONE/INT/wait_done 全部只在末遍，与 F1 完全一致。

**keep 资格门（防楔死）**：激活 lane（0x010 与实现掩码交）**任一** keep=0 时
该 batch 按单遍完成（不重发、立即 DONE）——keep=0 lane 的 queen 在 rdi_done 时已清
r_wr_inst_cnt（F1 语义），重发取指会遇到 amount=0 永不 done，故 RTL 主动放弃循环。
**F2 验收硬前提：激活面 4 lane（stb/stb_axi/ldb/ldb_axi，bit 24/25/26/27）KEEP_MASK
必须全 1**（0x0E0 写 0x0F00_0000）。

---

## 4. qacnt 观测口径定案（选 (a)，附 F2 期新观测窗口）

**语义（源码实锤，smi_axi_dispatcher.v:702-715）**：

- `q_addr_cnt[lane]` 计 **dispatcher 侧本 lane 落地的 host 推送拍数**
  （`iq_wri_vld` 逐拍 +1），**在每次 batch DONE 的上升沿清零**
  （`axi_addr_clr = smi_iq_done_r`；keep=0/keep=1/F1/F2 一视同仁）。
- 它是 **推送账，不是 launch 账**：launch、迭代、keep 都不碰它；唯一写它的动作是
  host 的推拍，唯一清它的动作是 batch DONE。

**由此解释 F1 验收实测（静息读恒 0）**：DONE 与清零同拍，DONE 之后的静息读必然
落在"已结算"相位 → 单条 PCIe 读永远采到 0。**"keep=1 commit 不归零"的原始预期
建模错了账本**：keep 的驻留在 queen 的 `r_wr_inst_cnt`/base（launch 级账本），
不在 qacnt（推送级账本）。keep=1 的功能判据（免重推 replay 逐字节一致）才是对的，
F1 判据③改判读正确，维持。

**F2 期新观测窗口（无需 ILA，host 单条读即可）**：F2 的 N 次迭代期间 DONE 只在
末遍发 → **整个循环期间 qacnt 保持推送值不结算**（例如 qkvo：lane27=65、
lane25=1、lane26=ldb 拍数，直到末遍 DONE 才清零）。**launch 之后、DONE 之前读
0x058-0x0B8 = keep 驻留的直接证据**（值在循环内静态，无竞态，任意时刻读都行）；
DONE 之后读 = 0（by design）。F2 验收顺带执行，一次读卡两用（retention 证据 +
观测账原位验证）。

---

## 5. down 形状：F2 被F3 阻塞

- down 单 launch 流 = **173 拍 > INSTQ_DEPTH=128**：第 129 拍起队列拒绝落位，
  launch 永不 done——硬件循环不可用。
- down 的 F2 验收**顺延到 F3**（INSTQ 512，原文已立项"先试综合评估 BRAM/URAM"）。
- 过渡期可用：**mode 1（per-stage 流）跑 down**（每段 4 拍 ≤ 128 深，43 段 + 清 bank，
  每段一个 launch，host 手动驱动；F2 循环在 mode 1 惰性 = F1 行为，stride 补丁仍生效）。
  这不是 F2 的收益路径（收益在单 launch 免重推），只是调试/对拍可用面。

---

## 6. 仿真门（dnode28 VCS 2024.09，2026-11-15/16）

**Gate A —— iic 单元 TB**（`f2_gate/tb_f2_iic.v`，金样 = 运行时机械构造，零手抄；
激励 = v2.0 树机械导出 beats.hex；queen 模型含取指窗/幻影 fetch 范围闸）：

| 测试 | 内容 | 结果 |
|---|---|---|
| T1 | mode0 iter0 整段单 launch，patch=0（**F1 现状位级等价门**） | qkvo/gate_up 各 81 词全中 |
| T2 | mode0 iter1（B=0x10000/zp=0x4000/scale=0x4000） | 81 词全中 |
| T3 | mode0 iter2（2× stride，补丁积换算） | 81 词全中 |
| T4 | mode1 iter1 per-stage（1 拍清 bank + 16×4 拍） | 17 launch 全中 |
| T5 | IQ25 store（patch_store=0x100/0x200） | 全中 |

81 = 65 拍 + 16 个 B 拍双发射（见 §7）。**两 case 全 TB_PASS，零词错。**

**Gate B —— ctrl_regs loop FSM TB**（`f2_gate/tb_f2_ctrl.v`）：

| 测试 | 内容 | 结果 |
|---|---|---|
| B0 | 复位默认（LOOP=1/STRIDE=0/PHASE=0/STATUS=0/补丁=0） | PASS |
| B1 | CSR 写读回（0x0F0/0x0F4/0x0F8/0x0FC/0x100/0x108） | PASS |
| B2 | cfg_rst：F2 段清默认、**KEEP_MASK 豁免存活**、IQ_EN 清 | PASS |
| B3 | loop=1 单遍（1×rdi_start，DONE=1，iter=0，补丁 0，INT 计 1） | PASS |
| B4 | loop=3 keep_all：**3×rdi_start**、DONE/INT 只末遍（INT 全程 1 次）、补丁积 1×/2× stride、STATUS 观测 | PASS |
| B5 | keep 不资格：单遍完成防楔死 | PASS |
| B6 | mode1 循环惰性（keep 满 + loop=3 仍不重发，位级等价 F1） | PASS |

**Gate C —— 全系统 elaborate lint**（`-f full_system_all.f`）：**0 Error**。
91 条 TFIPC 均为 inst_id/inst_jump/err_map 等 F1 基线既有松连（smi_top 68 +
smi_iq 16 + 其他），**零 f2_* 未连**；DW_axi URMI 既有。

---

## 7. B 拍双发射机理（F1 既有行为，F2 必须兼容的点）

v2.0 树实测：**全部 B 拍 LOOPS=1、INC=0x100，其余拍 LOOPS=0**。iic FSM 语义：
每拍发射 1+LOOPS 次——B 拍在取指拍发射 `gr_base+0×INC`，EXE_EMBED0_INST 再发射
`gr_base+1×INC`（= +0x100，AGU 嵌入循环既有自增）。**65 拍流 = 81 个输出词**。
这是 F1 bit #1 板证行为（引擎环按序吞下每个有效词），非本次改动。

**F2 的坑（已修）**：B 拍第二次发射发生在取指拍的**下一拍**——位置计数器已 +1，
组选择已从 B 滑到 zp。若无锁存，B 拍第二个词会拿到 zp 的补丁。修复：
`r_f2_patch_hold` 在取指拍锁存当拍补丁，非取指拍用保持值；rst_n 与 rdi_start 均清。
Gate A T2/T3（非零补丁 + 双发射）位级实证两词同补丁。

**给 host 的对账口径**：每迭代 lane27（ldb_axi）输出词数 = 65+16 = 81；每词补丁 =
该拍组补丁（两发射同补丁），第二发射另有 +0x100 内生 INC（不在 stride 账内）。

---

## 8. CSR 终表（F2 段全部新面，F1/v16 语义零改动）

| 地址 | 名 | 属性 | 语义 |
|---|---|---|---|
| 0x0F0 | F2_LOOP | RW | [15:0] 循环遍数；**1=现状单遍（默认）；0 视作 1**；cfg_rst→1 |
| 0x0F4 | F2_STRIDE_B | RW | 32b，每迭代 B 组补丁步长；cfg_rst→0 |
| 0x0F8 | F2_STRIDE_ZP | RW | 32b；cfg_rst→0 |
| 0x0FC | F2_STRIDE_SCALE | RW | 32b；cfg_rst→0 |
| 0x100 | F2_STRIDE_STORE | RW | 32b，IQ25 每拍补丁步长；cfg_rst→0 |
| 0x104 | F2_STATUS | RO | [15:0]=iter（末遍停留）[16]=glue_busy [17]=loop_more（loop/iter 静态函数） |
| 0x108 | F2_CTRL | RW | **[0]=相位模式**（0=单 launch+prologue 豁免 / 1=per-stage 无豁免且循环惰性）；cfg_rst→0 |
| 0x0E0-0x0EC | KEEP_MASK | RW | F1 既有；**F2 循环资格硬前提：激活 lane 全 1**；cfg_rst 豁免 |

写法约束（既有）：单字 per-lane strobe 写（**16B 写永久禁令不变**——SGDMA 通道层
死亡超 RTL 作用域）；qacnt 0x058-0x0B8、v13 观测窗、0x080 RTL_VERSION 原位未动。

**步长表（host 背书值照录）**：qkvo/gate_up：B=0x10000，zp=0x4000，scale=0x4000，
store=0x100，LOOP=128；down：B=0x40000，zp=0x10000，scale=0x10000，store=0x100，
LOOP=344（F3 后启用）。

---

## 9. F2 板上验收判据（建议，对齐需求 §2 验收三条 + 三硬要求）

1. **CSR sanity（新 bit 硬要求①）**：写读回 0x0E0 KEEP_MASK + 0x0F0 LOOP +
   0x0F4/0x0F8/0x0FC/0x100 步长 + 0x108 相位模式，全字回读一致；0x024 DONE=0 起步。
2. **loop=1 ≡ 现状**（需求验收③）：不写 F2 CSR 直接跑 → 与 F1 bit #1 同流逐字节一致。
3. **loop=2 双遍 golden**（需求验收①）：两遍输出分别 = t0/t1 软件 golden
   （v2.0 qkvo_dec_resident_t0/t1 树）。
4. **loop=128 连跑**（需求验收②）：一次 launch 128 遍，输出 = 128 次独立 launch
   golden 拼接；DONE/INT 恰各一次；循环中读 0x104 观测 iter 递增、读 0x058-0x0B8
   得 lane27=65/lane25=1 驻留账（§4 口径）。
5. **复位置复测（新 bit 硬要求②）**：≥2 次硬复位后完整重跑，结果逐字节一致。
6. **观测账原位（硬要求③）**：v13 窗（0x02C/0x028/0x04C/qacnt 0x058-0x0B8）常读。

---

## 10. bit #2 交付记录 —— 2026-11-16

**交付目录**：`/ic/project/IPSet/public/f2_bit_20261116/`

| 文件 | md5 | 大小 |
|---|---|---|
| aiacc_u280_8smc_100mhz_debug.bit | `56a0ed5225feaa11bf8b990e9454d1e2` | 71,095,718 B |
| aiacc_u280_8smc_100mhz_debug.ltx | `c47d27f0c04042d4a8531da0de19eea5` | 98,521 B |

- **ltx 与 v16/F1 逐字节相同**（探针集未动）——调试视图与 v16/F1 完全一致，只有 RTL 变。
- LSF job 7462（enode6，normal 队列）2026-11-16 00:18 提交、00:25 起跑、**04:18:33 完工**
  （约 3h53m）；鲜度闸 10 文件全 fresh 一次通过（ctrl_regs 当日 00:1x 两改，NFS 数分钟内跟上）。
- 时序：**setup_ws=+0.011 / hold_ws=+0.009，0 Errors**（`DBG_IMPL_OK` 标记在；
  routed_dcp = `u280_debug/build/impl_ila/top_routed_ila.dcp`）。
- 构建脚本：`u280_debug/run_build_f2.sh`（pin 表 = v16+F1 基线 + F2 四文件新 md5）。
  首提 7461 为 mode1 惰性门改动主动杀掉，无综合损耗。
- 回退：F1 bit 在 `public/f1_bit_20261115/`（md5 4e3c185d）。
