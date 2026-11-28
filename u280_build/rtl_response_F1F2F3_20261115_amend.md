# RTL 应答补篇 — F1F2F3（2026-11-15）

**致**: host 集成（llama2_demo）　**起草**: 周炜智（RTL）
**回应**: 《RTL修改需求_F1F2F3_20261114.md》v1.2 §7（应答处理记录）
**状态**: F1 RTL 已实施 + 单元仿真门全过，bit #1 构建中。

---

## 1. ⚠️ 紧急地址修正：IQ_KEEP_MASK 迁 0x0A0 → 0x0E0（host P1 宏落笔前必读）

v1.2 §7.5 CSR 表（host 正按此准备驱动宏）**0x0A0-0x0AC 段作废**——实现期发现
**qacnt 观测账窗与该段撞车**（ctrl_regs 源码实证，行号在文末）：

| 地址 | v13 现状占用 | §7.5 表所记 | 结果 |
|---|---|---|---|
| 0x058-0x07C | qacnt 字 0-9 | — | — |
| 0x080 | RTL_VERSION | — | — |
| 0x084-0x098 | qacnt 字 10-15 | — | — |
| **0x09C-0x0AC** | **qacnt 字 16-20** | IQ_KEEP_MASK[31:0]/[63:32]/[95:64]/[127:96] | **撞车** |
| **0x0B0-0x0B8** | **qacnt 字 21-23** | IQ_LOOP_COUNT / IQ_STRIDE_B / IQ_STRIDE_ZP | **撞车**（F2 同样中招） |
| 0x0BC-0x0C0 | （空） | IQ_STRIDE_SCALE / IQ_STRIDE_STORE | 可用 |
| **0x0E0-0x0EC** | （空） | — | **IQ_KEEP_MASK 已迁此** |

**F1 定案（RTL 已实现并过仿真门）**：

| 地址 | 名称 | 说明 |
|---|---|---|
| **0x0E0** | IQ_KEEP_MASK[31:0] | bit=lane（与 IQ_EN 同序），lane 0-31 |
| **0x0E4** | IQ_KEEP_MASK[63:32] | lane 32-63 |
| **0x0E8** | IQ_KEEP_MASK[95:64] | lane 64-95（lane 94 = bit 2，即本字 bit 2；lane 95+ 不存在） |
| **0x0EC** | IQ_KEEP_MASK[127:96] | 保留 lane 位（可写可读，无害，host 自清） |

- 写译码：`cfg_reg_addr[11:4]==8'h0E` 块 + per-lane strobe（与 IQ_EN 写法完全同构，host 驱动只需改宏地址）。
- cfg_rst 豁免：**不进** `wr_cfg && wdata_l0[1]` 清除块（case 首软复位不清）；仅硬 rst_n 清，复位值 0 = 现状。
- 仿真验证：写读回 4 字 / qacnt 区（0x0A0-0x0B8）零串扰 / cfg_rst 后保持 / 硬复位清零，全过（§4）。

**F2 建议**：0x0B0-0x0B8 同样撞 qacnt 字 21-23，F2 CSRs 迁 **0x0F0 段**（0x0F0 LOOP_COUNT /
0x0F4-0x0FC STRIDE_B/ZP/SCALE / 0x100 STRIDE_STORE），F2 bit 实施时定案后同步。

**host P1 宏请按 0x0E0 段改**，0x0A0 段读到的将是 qacnt 字 17-20（上次 launch 的 commit 账），
不是 keep 位图——若按旧表写，keep 写进 qacnt 只读区（无副作用）但读回恒为账值，极易误诊。

---

## 2. §7.1 接受：F2 位置计数 per-stage 对齐 — 协议钉死与落地机制

接受修正。先把 launch 协议钉死（决定实现方式的关键事实）：

**一次 launch = 整个 case**。证据链：
- u280.py `launch_iq()`：装载全部 IQ 文件 → **一次 START → 一次 DONE 等待**（真实后端主流程）；
- queen start 队列：每个 START 写一次 rdi_start_new，iic 一次取完 `inst_amount = r_wr_inst_cnt`（= 该子队列全部内容）；
- 故 ldb_axi 队列一次 launch 的取指流 = **65/173 拍连续流**（1 清 bank + nkb×4），流内**不存在 per-stage 的 rdi_start**（§7.3 契约"全部 push 段都在 START 之前"同此结论）。

**落地机制（与"per-stage 归零"逐拍等价）**：

- 位置计数在每次 **rdi_start_new** 归零（= 每 launch，无跨 launch 漂移 ✓）；
- launch 内**首拍（stage_0 清 bank prologue）固定组 0 = 不补**；
- 其后每 4 拍一组，组号 0/1/2/3 = A/B/zp/scale 循环。

一次 launch 的 65 拍组号序列：`0, (0,1,2,3)×16` —— 逐拍核对 §7.1 验收标准：
- stage_0 单拍落位置 0 = 不补 ✓（prologue 恒组 0）；
- 每个 load stage 内 0/1/2/3 = A/B/zp/scale 严格对齐 ✓（4 拍组相位从第 2 拍起锁定）；
- 跨 launch 相位无漂移 ✓（rdi_start_new 归零）。

F2 仿真门将做"清 bank + 16 load stage"全序列单测：65 拍逐拍组号 vs §7.4 背书表
（每 load stage subq0 文件 4 行恒序 A/B/zp/scale、stage_0 1 行、总计 1+4×nkb）。

## 3. §7.2 确认：补丁字段 tap = IQ RAM 条目 bits[52:13]

**确认**。AGU 加法器 tap 的物理位 = **IQ RAM 条目 bits[52:13]**（gr_base 40b），
与 u280.py `FixAddr` 的改写字段（bits[52:13] / gr_intlv bits[92:53]）同一物理位。
应答文档的 "beat[102:63]" 是我内部向量命名（{head, code} 序的 beat 向量）指同一物理位，非字段勘误。
实现上不按位号手工切片——**直接 tap ldb_axi 指令译码器已抽取的 gr_base 信号**
（物理位由既有译码结构保证，从根上杜绝 50b 头 tap 错位进 first_strb/last_strb 域）。
padding bit 范围 **[159:154]** 确认（应答 "[159:54+50]" 系笔误）。

## 4. F1 实施通报（v1.2 应答之后的三个实现期发现/加固）

1. **r_siq_base_addr 同门控**（原应答只列 r_wr_inst_cnt）：min 地址跟踪器在 rdi_done 也清零，
   keep=1 时若只保计数不保 base，重 launch 范围闸 `(rdi_addr - base) < wr_cnt` 全部失配 → 永挂。
   两处 rdi_done 清零（r_wr_inst_cnt + r_siq_base_addr）都已挂 keep 门。
2. **session 首写重启改无条件**（不判 keep_i）：host 在会话间把 keep 1→0 翻转时，
   原条件（keep=1 且标志在位才重启）会漏重启 → 变追加（队列深度翻倍）。改无条件后：
   keep=0 路径 rdi_done 已清零，重启为 1 与清零后 +1 逐位等价（v16 兼容不变）；
   keep=1 路径防追加。该边界已入 queen 单测（keep 翻转用例）。
3. **CSR 迁址**（§1）：0x0A0 → 0x0E0-0x0EC。

**仿真门结果（dnode28 VCS，全部机械生成，无手抄）**：

| 门 | 用例 | 结果 |
|---|---|---|
| queen 单测 | A keep=1 免重推连发 3 launch（每轮取指数=4） | PASS |
| queen 单测 | B keep=1 重推覆盖写（4 不变 8） | PASS |
| queen 单测 | C keep=0 v16 兼容（launch 清零 + 重推重启） | PASS |
| queen 单测 | D keep=1 连续 16 轮 push+launch（逐轮 4） | PASS |
| queen 单测 | E keep 翻转：残留 drain（4/有 done）→ 空 relaunch（0 取指/拒 done） | PASS |
| ctrl_regs 单测 | 复位值 0 / 4 字写读回 / qacnt 区（0x0A0-0x0B8）零串扰 / **cfg_rst 豁免**（CFG=0x2 脉冲发出且 KEEP 保持）/ 硬复位清除 | PASS |

EXTRA_DATA 摘出（§1 需求原文）：keep 门只挂 r_wr_inst_cnt/r_siq_base_addr 两条 rdi_done 清零，
r_data_mem_wr_cnt/rd_cnt FIFO 清零独立语句未动 —— 结构性满足。

**VCS 仿真注意（host 侧建模如读 CSR 需知悉，非 RTL bug）**：
cfg_rdata 的 continuous assign 调 automatic 函数（csr_word_at 内嵌 qacnt_word），
VCS 的函数敏感表提取不含函数体内读的 REG —— [11:4] 不变时读值冻结在旧求值。
这是 **v16 既有仿真假象**（IQ_EN 读回在安静仿真里同样冻结；qacnt 因 q_addr_cnt 每拍翻转换新）。
**netlist 无此问题**：综合将 assign 展平为纯组合逻辑，对全部读敏感——板上
`_bar_write_checked`（写后读回验证）对 CFG/IQ_EN 整个 11 月战役全通过即实证。
板上 IQ_KEEP_MASK 写读回 sanity 同理可用（三硬要求第 1 条的用例即此）。

## 5. bit #1 交付（已完成）

- **public/f1_bit_20261115/**：bit md5 `4e3c185d7896d9efa984b72b223bfb6b`（71,411,934 B）+
  ltx md5 `c47d27f0c04042d4a8531da0de19eea5`（98,521 B，**与 v16 逐字节相同**——探针集未动，调试视图与 v16 完全一致）。README 含三硬要求与回退路径。
- 构建：LSF job 7460（enode6，normal），2026-11-15 01:22 提交 → 01:23:49 鲜度闸一次通过（9 文件全 fresh）→ 04:43:45 完工，约 **3h20m**。
- 时序：**setup_ws=+0.018 / hold_ws=+0.009，DRC 0 Errors，Bitgen 成功**（v16 基线 +0.011/+0.009，setup 更好）；`DBG_IMPL_OK` 在，routed_dcp = build/impl_ila/top_routed_ila.dcp。
- 改动范围 = 4 文件（smi_iq_inst_queen.v / smi_ctrl_regs.v / smi_iq.v / smi_top.v），dispatcher 保持 v16 `e69657e6` 不动。
- 验收（三硬要求内化）：①上板首件事 CSR 写读回 sanity = IQ_KEEP_MASK 0x0E0-0x0EC 写读回；
  ②每点复位后重测 ≥2 遍相同结果；③v13 观测账 CSR（0x02C/0x028/0x04C/qacnt）原址保留未动。
- mask=0 全 bit 向后兼容：keep 门全部 `&& !keep_i` / 复位值 0，逐位等价 v16。
- 功能判据（keep 生效直接证据）：keep=1 lane launch 完成后 qacnt 账面不归零、免重推再 launch 结果与重推一遍逐字节一致；keep=0 lane 与 v16 板金样一致。

---
*证据行号（ctrl_regs.v，2026-11-15 版）：qacnt 读窗 0x058-0x07C + 0x084-0x0B8（L490-513，
跳 0x080 RTL_VERSION L514）；IQ_KEEP_MASK localparam L120-123、写译码 L257-260、
写生效 L403-406、读窗 L472-475；cfg_rst 清除块不含 keep（L307 区域）。*
