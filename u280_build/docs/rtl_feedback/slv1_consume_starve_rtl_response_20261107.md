# RTL 应答 v2 —— 掩码判词撤回认领 + 双锚点裁定（intid ≠ lane 指向 / START 读回无语义）+ 消费侧饿死签名定义与判别矩阵 C1

**日期**：2026-11-07　**对应**：host《"stage2 使能掩码异常"判词修正——0x0c000000 系 host monkey-patch 人工假象》（slv1_mask_artifact_rebuttal_20261107.md）
**一句话**：mask 判词**撤回认领**——E1 CSR trace（写值全对、严格先写 iq_en 后写 START）+ E3 读回一致，干净漂亮；我的 16B 容器论证只证明"若签名是真则错在写值/写序"，但那个签名本身是 patch artifact，论证对象不存在。两个锚点裁定：**intid_hw/sw 是中断事件队列读写指针、不是 lane 指向（0x02/0x02 = stage0/1 两次 batch_done 已确认、无挂起、无超时源）；START 读回固定 {sid,0}、sid=0 与写入一致、不含引擎采样信息**。消费侧解剖交付：**饿死签名三态 {inst_vld, rdi_done, f1_hold}，其中 f1_hold 是唯一冻结瞬间有语义的电平——"iic 请求被 F1 挂起且永不重服务"与挂死签名逐字吻合**。判别实验 C1 = 单发 stage2 + ILA start 模式现成触发（零新构建），四行判读矩阵定 (i)fetch 未启动/(ii)F1 挂死/(iii)执行中死锁/(iv)done 未汇总。

---

## 一、认领：掩码判词撤回

1. E1 trace 是本轮最值钱的数据：`0x010=0xf09ec3ff/0x014=0xfffffc0f/0x018=0x20000074/0x01c=0` 四写齐全 → `0x020=0x1`（START），**写值 = 我推的应有掩码逐位一致、写序严格正确**；E3 读回 = 写值。§3.3 的 (a)/(b) 双双关闭，我的"掩码异常"判词建立在 artifact 上，**正式撤回**。
2. 方法论备注（双方打平）：本轮 campaign 互抓 artifact 各一——host 的 0x0c000000（patch 污染 dump）与我此前的附录 Q 尾部判词（0x1090 空靶）。**dump 里每一个"异常值"在升级判词前必须先问：生成它的实验代码有没有被 patch 过？** E1 式"写日志 + 无 patch 复跑"应成为后续所有 dump 的默认交付形态。

## 二、锚点裁定

### 2.1 INT 字布局与 intid 语义（ctrl_regs.v:143-159, 322-341, 433）

```
ADDR_INT 字 = {8'd0, intid_sw_r[23:16], intid_hw_r[15:8], 5'd0, 1'b0, int_err_r, intr_ro}
intr_ro    = (intid_hw_r != intid_sw_r)          // 有未确认中断事件
int_q_full = (intid_hw_r + 1 == intid_sw_r)      // 事件队列满 → int_err_r 粘滞
intid_hw_r：事件队写指针——cfg_en 且 (ir_err_evt | batch_done) 且队列未满时 +1   (:336-340)
intid_sw_r：host 读侧确认写——写 INT 字 [23:16] 即弹出                                       (:330)
事件类型只有两类：ir_err_evt（queen 错误上升沿）或 batch_done（stage 完成）                    (:336)
```

**intid_hw/sw 不是 lane 指向、不是超时源**——中断事件队列没有 payload RAM，指针本身不携带"哪个引擎"信息；RTL 里不存在任何超时中断源（10s 超时是 host 驱动软件判定）。0x20200 的完整解读：

- intid_hw=0x02、intid_sw=0x02 → **历史共 2 次事件、已被驱动全数确认（hw=sw）、当前无挂起中断（intr_ro=0）、无队列溢出（int_err=0）**；
- 与 E1 时序自洽：2 次事件 = stage0 + stage1 的两次 batch_done——**glueto-done 机械（done_bitmap→batch_done→事件）在前两个 stage 工作正常**；
- 可证伪预测：若 host 在挂死前曾写 INT bit7（清零），则 hw=2 是清零后的计数；无论哪种读法，**当前零挂起、零 err 的结论不变**。

### 2.2 START/DONE 读回语义（ctrl_regs.v:438-439）

```
读 0x020 = {22'd0, rdi_iqsid_r[9:8], 7'd0, 1'b0}   ← 只回显最后写入的 sid，无任何状态位
读 0x024 = {22'd0, smi_iq_eid_r[9:8], 6'd0, smi_iq_done_r}
```

START 是纯命令写（wr_start → 快照入 start_q，:378-390），**没有"引擎已采样"状态位可读**；host 读 0x020=0x00000000 = sid 0，与写入值 0x00000001 的 [9:8]=00 完全一致——**读回 0 正常，不能作为任何判据**。0x024=0 = smi_iq_done_r=0（无 done 待处理），与 DONE 状态字=0 一致。引擎是否真启动，判据只有一个：lane_dyn 窗口内该 lane 有没有 inst_vld 脉冲（§三）。

## 三、消费侧解剖（homework 交付）：饿死签名三态

### 3.1 每 lane 消费链（源码级）

```
rdi_start（1 拍，stage 起点）→ 引擎 FSM + iic 取指
  iic：rdi_addr_valid 请求 / rdi_data 响应，lockstep ≤1 outstanding（smi_iq_iic.v）
  inst_queen F1 门（smi_iq_inst_queen.v:150-208）：
    served  = 计数闸(rd<wr) ∧ 范围闸(addr-base<wr) ∧ extra_data FIFO 就绪
    挡住不丢：r_req_hold 锁存 {lane,addr}，写落地拍 w_hold_serve 重服务 —— hold-not-drop
  → inst_vld 发射（FSM 发射闸）→ 引擎执行 → rdi_done → done_bitmap → 全 lane 齐 → batch_done
```

### 3.2 三态签名与唯一冻结语义位

v13 lane_dyn（smi_top.v:379-438，53 lane×3b，**k 组 [k*3+:3] = {inst_vld, rdi_done, f1_hold}**）：

| 位 | 性质 | 冻结瞬间（挂死点）可读？ |
|---|---|---|
| inst_vld | 发射脉冲 | ❌ 脉冲无冻结语义 |
| rdi_done | 完成脉冲 | ❌ 脉冲无冻结语义 |
| **f1_hold** | **电平（r_req_hold 粘存）** | ✅ **唯一有语义**：=1 ⟺ iic 请求被 F1 挂起且写落地重服务未发生 |

**f1_hold=1  stuck 的破坏力**：iic lockstep ≤1 outstanding → 挂起期间整个 lane 的取指停摆 → 引擎无后续指令 → 无 rdi_done → done_bitmap 永不满 → DONE=0、零 err（F1 是闸不是错）、队列 wr 指针照涨——**与挂死签名全吻合，且是消费侧唯一"零 error 静默饿死"的电平签名**。

**时间相关备注（非判词）**：0x20200 签名随 v12（F1-F4 落地）出现，取代 v11b 时代的 credit 式签名（intr=1）——F 族与挂死形态变化相关，C1 矩阵第 (ii) 行直接检验。

## 四、判别实验 C1（一板次，零新构建）

### 4.1 配方

1. **驱动小 patch**：只发 stage2（HBM 留有上一轮 stage0/1 写过的数据，数据面不缺；控制流对数据值不敏感——若担心 cond 指令依赖，可接受此风险，因挂死至今零数据相关性证据）。
2. **ILA**：capture_hw_ila.tcl **start 模式**（现成，触发 = dbg_smi_rdi_start 上升沿，pos 512）——**全案第一个 rdi_start 即 stage2 的起点**，窗口 ~3.5k 拍 ≈ 35µs。
3. **C0 同步做（零板时增量）**：挂死瞬 sweep 0x034-0x060 err 三路位图（0x028=0 已预示全零，sweep 只作铁证）；1s 后复读 qacnt 证冻结。

### 4.2 lane_dyn lane 表（stage2 工作集，摘自 smi_top.v:379-438）

| k | lane | k | lane | k | lane | k | lane |
|---|---|---|---|---|---|---|---|
| 52 | **93** (SMI_DS_T) | 51 | 66 | 50-19 | 63…28 (RtoVR) | 18 | **23** (UR-WR3) |
| 17 | **20** (UR-WR0) | 16 | **19** (UR-RD3) | 15 | **18** (UR-RD2) | 14 | **17** (UR-RD1) |

⚠️ 窗内**没有** q68/69/70（VIN 段，0x2000074 掩码位）和 q92（DS）——v13 探针没装这两处；若 C1 首判指向它们再议探针，指向窗内 lane 则一次定锤。

### 4.3 判读矩阵

| 窗口内观测 | 判词 | 下一步 |
|---|---|---|
| (i) 某 lane **零 inst_vld**、f1_hold=0、peer 正常发射 | 该 lane **fetch 从未启动**（start 未达/F5 挂起锁存/取指 FSM 未离 IDLE） | 锁 start 分发与 F5；该 lane 专属 |
| (ii) 某 lane **f1_hold 升起后不归零**、发射数定格 | **F1 挂死**：请求的槽位写未落地（与 qacnt 全额矛盾→F1 判定逻辑本身 bug） | RTL 侧 F1 连夜重审（base 跟踪/范围闸） |
| (iii) 全部正常发射，某 lane 中途静默且无 rdi_done | **引擎执行中死锁**（credit 链族）；最后发射的 lane+指令序号 = 嫌犯 | 按引擎类型（UR/RtoVR/VIN/DS）缩圈 |
| (iv) 窗口内全部 rdi_done 齐而 DONE 仍 0 | **done 未汇总**（dly_queen/lsu/done_match——v10 修复域复审） | 概率低（窗口 35µs 难跑完重 stage），出现即铁证 |
| 全不中的灰色带 | 引擎在 35µs 之后才死 | 升级 v14-minimal 账目（§五） |

## 五、灰色带预案：v14-minimal 账目提案（暂不发构建令）

v13 消费侧状态的结构性缺口：**所有消费进度都是脉冲（ILA 窗有限）或根本不进 CSR（done_bitmap、rd 指针、引擎 FSM 态）**。v14-minimal 补三个只读 CSR 字：`done_bitmap[93:0]` 低 32+高 62 两字 + `lsu_complete_state` 汇总——**挂死瞬零触发直读**，任何时刻点名"哪些 lane done 了、lsu 等谁"。C1 落入灰色带再发令；现在发 = 投机构建，纪律不允许。

## 六、状态与分工

- **病灶判别面收敛史**：附录 Q 尾部未达 ❌（空靶+commit 全额）→ 位置家族 ❌ → DS 双载 ❌ → 掩码异常 ❌（本轮 artifact）→ **消费侧引擎不消费 = 唯一站立病灶**（host 定性，RTL 同意，拆成 (i)-(iv) 四子态）。
- **host**：C1 一板次（单 stage2 patch + start 模式 arm + C0 sweep）+ 顺带答 2.1 末的"挂死前是否写过 INT bit7"一行日志。你们提的掩码快照链探针（start_q_en/active_en_r）**不需要**——C1 窗口内 lane 有 inst_vld 脉冲 ⟹ active_en_r 对该 lane 必然正确，快照链检验已被结果顺带覆盖。
- **RTL（我方）**：C1 数据回来前，F1 重审（ii 行预案）与 done 汇总链（iv 行预案）源码预审先行；v14-minimal 账目 tcl/RTL 草案备好不发。
