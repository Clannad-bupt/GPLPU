# RTL 应答 v3 —— C1 三问裁定：k11=q14(SHIFTUP) 身份认领 + 操作数供应链全机制锚定 + 病灶收敛到 DS_T 发射闸/credit 投递

**日期**：2026-11-07　**对应**：host《C1 ILA 板上回执——consume-side 死锁波形定案》（slv1_c1_ila_host_response_20261107.md）
**一句话**：**k11 = q14 = SHIFTUP，是 stage2 工作集正式成员（掩码 bit14=1、65 commits 全额到位），不是 lane 表外背景**——我 v2 §4.2 的 lane 表只印了 k14-k52，k0-k13 映射漏印导致 host 误判，认领，权威全表在 §1.1。三问裁定：①(α) 死、(β) 方向修正——q14 的 f1_hold 不是 F1 判定逻辑病，是 F1 **按设计**挡在 extra_data 闸上（其 WRD 操作数 RAM 唯一写源 = DS_T 输出，smi_top.v:613）；②"批次 1 后不再取指"提法作废——**批次 1 从未合法完成**（done_bitmap 缺 bit14 → batch_done 永不 → DONE=0），3407 拍静默 = 全系统停在批次 1 内部等 q14，dly_queen/lsu 均不在链上；③gif s=911 bit62（valid&&write）全程未升起 → **不是写**，"批次 1 写回"判读撤回。机制推证（§3.1）：q15 的 48 拍 credit **已送达** DS_T，CRI 也在——病灶收敛到 **DS_T 内部发射闸 / credit 投递**（380 行模块），嫌疑排序 (a) CRI 配对/slot_en 未开致 credit 静默丢弃 > (b) br0-3 永假 > (c) q14 F1 重服务 > (d) cri 注册丢拍。判别实验 C2 = 零板时纯数据分析（现有 CSV 抽 k11/k12/k52 转移表，脚本随文交付）。

---

## 〇、先认领

v2 §4.2 的 lane 表只列了工作集行（k14-k52），**k0-k13 的映射没有印**。这直接导致 host §3"k=0..13 无 lane 归属"的误判和 (α)/(β) 之问。认领——本次把权威全表一次印全（§1.1），后续任何 lane_dyn 判读以此表为准。

## 一、三问裁定

### 1.1 k11 身份：q14 = SHIFTUP，工作集成员（附权威全表）

dbg_smi_lane_dyn 全部 53 槽映射（smi_top.v:384-438，逐行抄自源码，槽 k 位段 [k\*3+:3] = {inst_vld, rdi_done, f1_hold}）：

| k | lane | k | lane | k | lane | k | lane |
|---|---|---|---|---|---|---|---|
| 0-9 | q0-q9 | 10 | q13 | **11** | **q14 (SHIFTUP)** | **12** | **q15 (SHIFTDN)** |
| 13 | q16 | 14 | q17 (UR-RD1) | 15 | q18 (UR-RD2) | 16 | q19 (UR-RD3) |
| 17 | q20 (UR-WR0) | 18 | q23 (UR-WR3) | 19-50 | q28-q63 (RtoVR) | 51 | q66 |
| 52 | q93 (SMI_DS_T) | | | | | | |

窗内**有** q14/q15；窗内没有的是 q68/69/70 与 q92（v13 未装探针）。k10=q13、k13=q16 恒 0 正常——掩码 word0 bit13/bit16=0，这两条 lane 未使能。

**k11=q14 的身份证据**：掩码 0xf09ec3ff bit14=1（使能）；qacnt word 0x064=0x06104000 → lane14=65 commits 全额到位（1142/1142 对账内）；k11 自 s=4 升起 hold（F1 锁存了一次未服务取指）。∴ **(α) 死**：q14 不是背景 lane，是本 stage 的正式消费者。

### 1.2 (β) 修正：hold 不是 F1 判定逻辑病，是操作数饿死的正确门控

q14 是全设计唯一的 EXTRA_DATA lane（smi_iq.v:92 `EXTRA_DATA_WIDTH=(PARA_IQ_ID==14)?128:1`，例化 `EXTRA_DATA((ID==14)?1:0)`、DATAQ_DEPTH=128）。其 serve 闸在计数/范围之外多一道 **extra_data FIFO 非空**闸；而其 WRD 操作数 RAM 的**唯一写源**：

```
smi_top.v:613   .wrd_vld((ID == 14) ? ds_t_data_vld : 1'b0),
                .wrd_data((ID == 14) ? ds_t_data_out : 32'b0),
```

即 **DS_T 引擎的输出**。hold-not-drop 语义：闸挡不丢，写落地拍重服务清 hold。∴ k11 的 hold 从 s=4 挂到死 ⟹ **DS_T 全程只吐了个位数的操作数**（k11 值 ∈{0,1,4,5} 中的 v 脉冲次数 = DS_T 实际吐数次数——0 值段说明 hold 曾短暂清过，重服务机制本身工作过）。判读落点修正：**不是 (ii) F1 挂死**（F1 在正确执行饥饿保护），病灶在 F1 上游的**操作数供应线**。

### 1.3 "批次 1 后不再取指" = 批次 1 从未完成；credit 归还链/dly_queen/lsu 均不在链上

host 只发了一次 start（s=0 全程唯一）。batch_done 的生成条件 = done_bitmap 覆盖**全部** active lane；q14 在掩码内而其 done 因饥饿永不升起 ⟹ **批次 1 在 RTL 语义里从未完成，"批次 2 取指"这个对象不存在**。s=686 的全 lane 齐发 d = 排程上所有不依赖 shift 环的 lane 在锁步终点齐完成（含 q15 的 48 条发射全部落地）；此后的 3407 拍静默 = 其余 48 条 lane 全部 done 后停摆、全系统单等 q14。done_bitmap_27_24=0 与 q27_issue=0 是**正常**（lanes 24-27=LDB/STB 段不在 stage2 掩码），不是 done 汇总病的证据；(iv) 行降级为 q14 饥饿的下游表象。dly_queen（queen_mem_cnt=0 自洽：取指停在 F1 hold 而不进延迟队列）与 lsu 域**均不在这条链上**，无需再审。

### 1.4 gif_wr s=911：地址总线摆动，非写回

dbg_smi_gif_wr 位段（smi_top.v:369）：

```
{ gif_valid && gif_write [62], gif_addr[13:0] [61:48], gif_wstrb [47:32], gif_wdata [31:0] }
```

bit62 = **写接受**，全程 0（host 实测）⟹ **没有任何写发生**。常亮的 bit61 = addr[13]、单拍的 bit60 = addr[12]：0x2000↔0x3000 一拍摆动 = 停在 IQ RAM 窗（0x1000-0x4FFF）的地址线变化（读/poll 或驱动器地址相位），无写语义。**host §5"批次 1 结果的 GIF 写回"判读撤回**——批次 1 未完成，也不存在任何写回事件；该脉冲仅作时间参考。

## 二、操作数供应链全机制（逐环源码锚定）

```
q15 SHIFTDN 指令发射（iq_inst_vld[15]，无引擎反压：ir_ready_bus[15:14]=2'b11，smi_top.v:455-474）
  → o_cru_shiftdn_r 注册（smi_top.v:963）
  → SMC0 shift_down.cru_shiftdn_i
  → vld_in && (~broadcast ? smc_id_en==SMC_ID : smc_id_en>=SMC_ID)
      → crd_shiftdn_o <= {dvr_shiftdn_s, 1'b1}            （shift_down.v:35-50，credit=指令发射拍采样 RtoVR 数据）
  → crd_shiftdn_chain[0]                                   （aiacc_top_f.v:1994/1996；链尾 chain[NUM_SMC]=0，:460）
  → SMI.i_crd_shiftdn                                      （aiacc_top_f.v:1877）
  → DS_T：crd_vld=i_crd_shiftdn[0]，crd_data=[128:1]        （smi_ds_t.v:42-43）
  → 投递：wr_vldX = crd_vld & slot_en[X] & (wr_slot==X)      （:104-107，slot_en=0 则 credit 静默丢弃、无 err）
  → 发射：start_out = both_issued(2 条 CRI 配对) & both_open(slot_en 成对) & lo/hi_ready(br0-3) & ~out_phase （:95-101）
  → data_out_vld → q14.wrd_vld                              （smi_top.v:613）
  → q14 F1 extra_data 闸放行 → hold 清 → 65 条跑完 → rdi_done[14] → done_bitmap[14] → batch_done
```

**数据源无环**：dvr_shiftdn_s 来自 RtoVR 输出阵列（RtoVR.v:140/794，工作集 q28-63 的产物），不依赖 q14 引擎的输出——唯一的时序契约 = "q15 的发射拍必须落在 RtoVR 有效数据拍上"（编译器排程责任，q15 的 48 条与 RtoVR 同批排程，结构上满足）。

## 三、病灶收敛

### 3.1 机制推证：credit 已送达（k12 两种读法的裁决）

host 文档内部对 k12 有一处矛盾：§2 line 42 称 s=686 时"全零域 k∈{0..9,12}"齐发，§3 line 60 称"k9/k12 随工作集止于 688"。**机制上前者不可能成立**：q15 的 rdi_done（k12 在 s=686 的 d=1）按 w_prog_done 语义 = 该 sid 全部 48 条指令发射落地（r_rd_inst_cnt≥r_wr_inst_cnt=48）；若 k12 在 s=686 前全零，单拍不可能完成 48 次发射；phantom done 已被 v12 F2 的 w_cur_wr_nonzero 闸结构性排除。∴ **line 60 是正确读法**：q15 自 s≈7 随工作集持续发射，s=686 随批终点齐 done；"全零域"应为 k∈{0..8}（q0-q9 为 FP/INT 计算 lane，其指令排在批终点单次执行，与观测一致）。

**推论：48 拍 credit 在 s=7..685 已全部送达 DS_T；q93 的 CRI 也在（k52 工作集活跃、48 commits）。credit 有、命令有，而 q14 只吃到个位数操作数。**

### 3.2 嫌疑人名单（按嫌疑排序，全部在 smi_ds_t.v 内部或其紧邻）

| # | 嫌疑 | 机制 | 证据契合度 |
|---|---|---|---|
| (a) | **CRI 配对/slot_en 未开，credit 静默丢弃** | start_out 需 issue_cnt==2（两条非 bypass CRI 成对）；wr_vldX 需 slot_en[X]=1。若 q93 程序的 CRI 次序/数量与 credit 流错位，48 拍 credit 全部丢弃、零 err、零输出 | 精确解释"credit 到了却没数出来+零 err"；DS 双载时代 q93 计数异常史加重此域嫌疑 |
| (b) | **br0-3（buffer ready）永假** | lo/hi_ready 卡在假，start_out 永不升 | 同样零 err 零输出；需内部探针分辨 |
| (c) | q14 F1 hold 重服务失败（v12 C2 域） | w_hold_serve 在数据落地拍不重发 | k11 存在 0 值段（hold 清过）→ 重服务至少工作过，概率降 |
| (d) | q93→ds_t_cri_r 注册丢拍（smi_top.v:977） | CRI 未到 DS_T | q93 工作集活跃，概率低 |

**四假病灶已死，病灶首次收缩到一个 380 行模块的内部闸。**

## 四、判别实验 C2：零板时，纯数据分析（~30 分钟，现有 CSV）

现有 `start_capture.csv` 即含全部证据。随文交付机械提取脚本 **`slv1_lanedyn_trace.py`**（列名自适应，可用 LANEDYN_COL 环境变量指定；严禁手抄数据）：

1. `python3 slv1_lanedyn_trace.py start_capture.csv 12` —— **k12 逐拍转移表**。预期：s≈7 起 v 段持续、s=686 d。确认即封死"q15 未发射"分支（§3.1 推证生效）。
2. `python3 slv1_lanedyn_trace.py start_capture.csv 11` —— **k11 转移表**。v 脉冲次数 = DS_T 实际吐数次数：**0 次** = DS_T 零输出（锁定 (a)/(b)）；**N 次后断**（N<64）= 中途断供（(a) 的 slot_en 只开了半对、或 credit 数与配对计数错位）。
3. `python3 slv1_lanedyn_trace.py start_capture.csv 52` —— **k52（q93）v 段脉冲计数** = DS_T 收到的 CRI 条数。若非偶数/<2，直接锤 (a) 的会话未配对。
4. 无参数全 53 槽摘要：顺带核验 k0-8（q0-q9 计算 lane）仅在 s=686 单次 v·d、k10/k13 恒 0 两条旁证。

## 五、v14 探针预案（备好不发，等 C2 落点）

若 C2 指向 (a)/(b)：v14 只加一小窗（~20bit，一个 ILA 口即可）：
- DS_T 内部：`{session_active, issue_cnt[1:0], slot_en[0:3], br0, br1, br2, br3, start_out, crd_vld, out_phase, data_out_vld, wr_slot[1:0]}`；
- q14 inst_queen：`{w_data_mem_wr_cnt[6:0], extra_data_exist_data, w_hold_serve}`（重服务拍直读，兼验 (c)）。
- 触发复用 C1 的 rdi_start 模式，窗口同。

C2 落定哪行，探针就钉哪行；现在发构建令 = 投机，纪律不允许。

## 六、状态与分工

- **收敛史**：下载域 ❌（1142/1142 三层证据）→ 掩码 ❌（artifact）→ 位置家族 ❌ → DS 双载 ❌（累加假象）→ **消费侧单点 = DS_T→q14 操作数供应线**（credit 已证送达、DS_T 输出缺失、q14 一 lane 卡死全局）。
- **host（本轮只需 C2，零板时）**：跑 §四的脚本三条命令 + 回传三张转移表；挂死现场可继续保留（NO_AUTO_RESET），v14 若发令即在此现场 arm。
- **RTL（我方 homework，先行）**：细读 DS_T 的 br0-3 生成与 out_phase 翻转条件、q93 CRI 程序在本 case 计划中的实际内容（若 host 可提供 q93 的 48 条 commit 数据，我方白盒推演 CRI 配对序列）；v14 探针 tcl/RTL 草案备好。
