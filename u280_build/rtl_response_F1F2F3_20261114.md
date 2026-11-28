# RTL 应答 — F1/F2/F3 需求确认 + 5 澄清定案（2026-11-14）

**对应**：《RTL修改需求_F1F2F3_20261114.md》v1.1 + 《修改计划_W常驻与F1F2F3_20261113.md》v1.1
**一句话**：F1/F2/F3 全部接下，优先级与阶梯同意；P0 纯软件确认 RTL 零待办。**5 项澄清全部有源码级答案**；澄清④ 定案 = **方案2（beat 位置白名单）**；新 bit 三条硬要求全收。F1 改动量小（queen 3 处 + ctrl_regs 若干 CSR），可立即开工。

---

## 0. 一页结论

| 项 | 裁定 |
|---|---|
| P0（W 常驻 + rebase） | 确认纯软件，RTL 无待办；v16 bit 直接跑 ✓ |
| F1 keep-mask | 接下。改动 = inst_queen 清零门 1 处 + session 首写重启 1 处 + CSR 4 个；**兼容档 mask=0 与现状逐位等价** |
| F2 N 循环 + AGU | 接下。**澄清④ 定案方案2**（位置白名单，零指令格式改动）；gr_base 补丁字段实锤 = beat[102:63]；loop 插入点 = smi_iq launch FSM |
| F3 INSTQ 512 | 同意原文节奏：先试综合，F1+F2 后单独立项 |
| 新 bit 三硬要求 | 全收（§4） |

---

## 1. F1 澄清答复（源码实锤，行号基于当前 v16 树）

### ① re-push 指针复位 —— 读侧天然满足（零改动），写侧补一个 session 首写重启

- **读侧零改动**：`r_rd_inst_cnt`/`r_rd_addr_cnt` 在**每次** `rdi_start_new` 无条件清零
  （smi_iq_inst_queen.v:550-552 / :579-581）→ 每次 launch 必然从队列头完整重放，
  与 done 清不清写计数无关。host 要的"重放等价"现状即成立。
- **写侧现状即覆盖语义**：dispatcher `q_addr_cnt` 每次 case done 由 `axi_addr_clr`
  清零（smi_ctrl_regs）→ 下一次 push 必从 RAM 地址 0 开始覆盖写（非追加）✓。
- **但有一个 keep=1 专属的新问题，F1 必须配套修**：queen 的 `r_wr_inst_cnt`
  在 keep=1 时不再被 rdi_done 清零，下一次 push 会在旧计数上 `+1` 累加
  （inst_queen.v:252）→ 取指长度翻倍、队列尾部读出上遍残词。
  **配套设计：per-queue "session 首写" 标志**——rdi_done 置位；keep=1 且标志在位时
  首个 wri_vld 把 `r_wr_inst_cnt` 重启为 1（而非 +1），标志随首写清除。
  → 覆盖写语义闭合，matmul 16/43 个 load stage 共用 ldb_axi 队列的逐 stage
  顺序覆盖行为完全保住（host 补充验收条的直接对应实现）。

### ② cfg_rst 豁免 —— 现状已满足，加一条 F1 新纪律

源码事实：cfg_rst 只清 ctrl_regs 的 CSR/glue 态（smi_ctrl_regs.v:287 起的清除块：
cfg_en/intid/err/iq_en_bus/done_bitmap/start_q/smc_id…）并经 `cfg_rst_pulse`
拉伸后只进 smi_iq 控制 FSM（smi_top.v:547）。**它不碰 queen 的任何计数器
（`r_wr_inst_cnt`/`r_rd_*`/`r_data_mem_*` 只认 `!rst_n` 与 `rdi_done`），
更不碰 IQ RAM**（RAM 无复位端）。

→ "cfg_rst 击穿 keep" 在现有路径上**不存在**。F1 唯一新纪律：**`IQ_KEEP_MASK` /
`IQ_LOOP_COUNT` / `IQ_STRIDE_*` 不得加入 cfg_rst 清除清单**（它们是模型加载期
配置，不是 case 态）——实现时从清除块显式豁免，本文 §2 CSR 表已标注。

### ③ 2026-10-28 "beats 不可跨 launch 复用" 禁令机理 —— 源码定案，无需 ILA 前置

机理 = **`rdi_done` 清 `r_wr_inst_cnt`**（inst_queen.v:256）：launch 结束后队列
**长度**归零（IQ RAM 内容其实还在，但取指上界 = 该计数），于是"不重新 push 直接
再 launch" = 取 0 条指令 = 引擎空转/饿死。既不是"IQ 窗滑动"也不是
"cfg_rst 清 RAM"（cfg_rst 本来就不碰这些，见②）。

F1 的 keep 门控正是门掉这一行清零 → **禁令随 F1 失效，机理已归档**（本行号即
证据），board_runners.py:124 注释可按此解禁。host 若想要 ILA 留证，作为 F1
验收副产品顺带捕即可，非前置条件。

### EXTRA_DATA（shiftup）排除 —— 天然成立

`r_data_mem_wr_cnt` 的清零是独立语句（inst_queen.v:363，每个 rdi_done 都清，
注释即 IQ14 shiftup 重触发对齐用）。keep 门只加在 `r_wr_inst_cnt` 清零上，
**不搭界** → spec 要求的"EXTRA_DATA 队列内部计数器照常清零"自动满足，
shiftup 重触发行为与现状逐位一致。

### F1 CSR 定案

| 地址 | 名称 | 说明 |
|---|---|---|
| 0x0A0/0A4/0A8/0AC | `IQ_KEEP_MASK[127:0]` | **位序 = IQ_EN 完全同序（bit=lane）**；一个 keep 位管该 lane 全部 4 个 sid 子队列；cfg_rst 豁免；复位值 0 = 全清（现状行为） |

兼容性：mask=0 时清零门常开，逻辑与 v16 逐位等价 —— 13 case 回归必须全过。

---

## 2. F2 答复

### 澄清④ 定案：**方案2（beat 位置白名单）**

理由：零指令格式改动；A/B/zp/scale 顺序已由 host v2.0 全部 t0/t1 树逐位验证恒定；
清 bank 在独立 stage_0 天然隔离；6 个 padding bit（[159:54+50]，host 勘察一致）
保留给未来，不消耗。

**补丁字段实锤（生成器源码）**：
- LDBAXI code word 布局（`iq/modules/ldb_iq.cpp` `pack_cru_ldbaxi`）：
  [0]vld / [4:1]first_strb / [8:5]last_strb / [12:9]brst /
  **[52:13] gr_base(40b)** / [92:53] gr_intlv(40b) / [96:93]inst_id / [101:97]smc_id_en / [103:102]tid
- beat = 50bit 头 + 104bit code → **gr_base = beat[102:63]**（40bit）
- STB 同布局（`stb_iq.cpp:52` 同偏移）→ store 补丁同一字段。

**实现**：每个被补丁队列在取指派发通路挂 40bit 加法器
`beat[102:63] += iter × stride[group]`；组号由**队列内 2bit 位置计数**给出
（rdi_start_new 归零，LDBAXI 队列每取 1 拍 +1，mod 4：0=A 不补 / 1=B / 2=zp / 3=scale）；
IQ RAM 内容不碰（与 F1 可复合 ✓）。位置计数与 `r_rd_addr_cnt` 取指序同源，
jump 类指令不在 matmul ldb_axi 队列出现（如未来出现，位置计数随 rdi_start 重置即可，
不会出现跨 launch 相位漂移）。

### 澄清⑤ store 第 4 组 —— 同意

STBAXI 队列（lane25 系）**每拍全补** `+iter×IQ_STRIDE_STORE`（0x100），无需位置
计数。输出读回布局（host 侧按 `store+i×0x100` 扩到 n_tiles×256B，最大 gate_up
88KB）在 0x70000000 窗上方空间内，RTL 无额外约束 ✓。

### F2 CSR 提案（接 F1 段，全部 cfg_rst 豁免）

| 地址 | 名称 | 说明 |
|---|---|---|
| 0x0B0 | `IQ_LOOP_COUNT` | [15:0]，1 = 现状行为；上限 65535（decode 需求 344 ✓） |
| 0x0B4 | `IQ_STRIDE_B` | 32b（实际 ≤0x40000，余量足） |
| 0x0B8 | `IQ_STRIDE_ZP` | 32b |
| 0x0BC | `IQ_STRIDE_SCALE` | 32b |
| 0x0C0 | `IQ_STRIDE_STORE` | 32b（现值 0x100） |

gr_base 已含槽内偏移 → **只配 stride 不配 base**（host §4.3 的判断成立）✓。
iter 从 0 起：iter0 = 不补丁 = v2.0 t0 树逐位对应，t1 = iter0+1×stride ——
黄金对拍自洽。

**loop_count 插入点**：smi_iq.v launch FSM —— 全队列 done 收集齐后，
若 `iter < loop_count-1` 则 `iter++` 并对全部使能队列重发 `rdi_start_new`，
`smi_iq_done`/INT 只在末遍上报。host 感知 = 一次 launch 跑了 N 遍，
DONE/INT/wait_done 契约零变化。

### 一个请 host 最终背书的小点

位置白名单以"队列内指令序严格 = 4-beat (A/B/zp/scale) 组循环"为前提。
v2.0 t0 树已验 load stage `iq_ldb_axi.hex` = 4 行/stage ✓ 证据已足；
联调时按 v2.0 树把三形状逐队列行数=4×nkb 再核一次即闭环（零板时）。

---

## 3. F3 —— 同意原文节奏

`SMI_IQ_INSTQ_DEPTH` 128→512（smi_top.v:22-23 参数 + `q_addr_cnt` 7→9bit
（dispatcher:702）+ `r_wr_inst_cnt` 8→10bit（inst_queen:116）），代码侧是参数化
小改；真问题在 IQ RAM 面积/时序 —— **先试综合**，F1+F2 落地后单独立项，不挡路。

---

## 4. 新 bit 三条硬要求 —— 全收并内化

1. **CSR sanity 上板第一件事**：F1 bit 的 sanity 用例天然 = 写读回
   `IQ_KEEP_MASK`/`IQ_LOOP_COUNT`（1104/1105"配置绿用户逻辑死"教训已记）。
2. **每点复位后 ≥2 遍相同才汇报** ✓ 写入 F1/F2 验收流程。
3. **v13 观测账常驻**：0x02C 拍数账 / 0x028 五路 err / 0x04C invalid / qacnt
   一组不动（F1/F2 与它们无交互；mm 家族挂死诊断还要靠它们）。

---

## 5. 验收映射（host 条目 → RTL 自证计划，仿真门先于 bit）

| host 条目 | RTL 自证 |
|---|---|
| F1：keep 集连发 3 次 golden 逐字节一致 | dispatcher+queen 级仿真：push→launch→skip-push→launch×2，比对取指序列 |
| F1：mask=0 现行 13 case 回归全过 | 现有 replay 门（slv1_replay 全套 T0/T4/T5 向量）直接复用 |
| F1：EXTRA_DATA 连发无错乱 | w4f16 含 shiftup case 连发 3 次，比对 dispatch/data 对齐 |
| F1 补充：共用队列覆盖写无串联 | session-restart 单测：16 stage 顺序覆盖 ldb_axi，keep=1 下逐 stage 长度=4 不漂 |
| F2：loop_count=2 vs t0/t1 黄金 | v2.0 t0/t1 树 beat 级对拍（host 已背书） |
| F2：loop_count=128 ≡ 128 次独立 launch | 仿真 128 遍 vs 逐遍 golden |
| F2：loop_count=1 ≡ 现状 | 回归门 |

## 6. 节奏

F1：RTL ~1 天 + 仿真门 ~1 天 + 构建 ~4h → **bit #1 可立即开工**（与 host P0 并行）。
F2：F1 bit 联调启动后开工，改动量略大于 F1（AGU 加法器 + loop FSM + 位置计数）。
F3：试综合先行，F1+F2 后立项。

**给 host 的一句话**：F1/F2 设计闭合、5 项澄清全部有源码级答案、方案2 定案；
请按 §1 CSR 表（0x0A0 起）与 §2 CSR 表（0x0B0 起）准备驱动侧宏，bit #1 开工。
