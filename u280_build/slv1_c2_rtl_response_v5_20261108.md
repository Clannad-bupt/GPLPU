# RTL 应答 v5 —— q14 单元仿真金样 4/4：挂死精确复现 + 闸豁免补丁 rdi_done 升起，**v14-minimal 构建令正式下发**

**日期**：2026-11-08　**对应**：host《v4 定案确认——五点全闭合》（slv1_c2_v4_verdict_confirm_20261108.md）
**一句话**：**仿真验收基线全部达成，按 v4 §四-1 验证令执行的单元仿真 4/4 PASS**——基线 RTL（v13 同码，md5 `b496e33`）在 q14 精确配置下**确定性复现挂死**（64 dispatch + jump-end 请求撞空 FIFO → hold 锁存 → rdi_done 恒 0，与硅片 k11 签名逐词一致）；两行闸豁免补丁（`f36b0ed`）后 **rdi_done 在 69 / 249 拍内升起**，旁证计数 rd_inst_cnt=64、rd_addr_cnt=65 精确。**v14-minimal 构建令现在正式下发：仅替换 smi_iq_inst_queen.v 为 gatefix 版，v13 探针集原样不动，零探针扰动**。烧板验收判据沿用 v4 §四-2。

---

## 一、仿真配置（可机械复现）

| 项 | 值 |
|---|---|
| DUT | `smi_iq_inst_queen`，参数 = smi_top `SMI_IQ_INST(14,…)` 宏精确配置（smi_top.v:600-617）：EXTRA_ADDR=0、EXTRA_DATA=1、WR_INST_WIDTH=176、WR_DATA_WIDTH=128、INSTQ_DEPTH=128、DATAQ_DEPTH=128、RD_ADDR_WIDTH=7 |
| 刺激 | 65 commits（**64×`0100…1e…80` 全同 + 1×`00…c0` jump-end**，22B 每条，机械提取自 `_mm_down_stage2_runs_local.txt`）+ 64×128b WRD 词 + 单拍 rdi_start(sid0) |
| 请求侧 | mini-fetcher 替代 iic——保真论证（smi_iq_iic.v:640-700 逐行核对）：IDLE 收 start 发 base 请求；FETCH_DECODE 每收一拍响应发 addr+1；第 64 个数据响应时 cnt+1=64<65 非空 ⟹ 发第 65 请求（addr=64 jump-end）；响应 #65 在基线/补丁下都不存在，fetcher 恰好发 0..64 共 65 请求，与 iic 完全等价。**queen 内部行为（serve 闸/hold/FSM/done）是真实 RTL 原码** |
| 交付形态 | FEED_MODE=0：64 词全前置；FEED_MODE=1：4 词/组、16 拍网格（复刻 k11 burst#3-10 节拍） |
| 判别 | `+FIX=0` 期望挂死（64 dispatch、hold 锁存、rdi_done=0、TIMEOUT=3000 拍）；`+FIX=1` 期望 rdi_done 升起且计数精确 |

工具链 VCS W-2024.09-SP1，bsub enode6（LSF job 6308，md5 鲜度闸通过）。证据包 `tb_iq14_jumpend_20261108.tar.gz`（public，md5 `02fddf3f`）：TB 源码 + run 脚本 + 基线/补丁两版 queen + 全部仿真日志。

## 二、结果：4/4 PASS（逐词签名）

| 配置 | dispatch | request | hold 上升次数 | 最长 hold 连续 | rdi_done | 终态计数 | 判定 |
|---|---|---|---|---|---|---|---|
| 基线 feed0 | 64 | 65 | **1**（仅终局） | 2933 拍锁死 | **0**（3000 拍超时） | rd_inst=64 / rd_addr=65 / FIFO 64-64 空 | ✅ HANG_REPRODUCED |
| 基线 feed1 | 64 | 65 | **16**（15 中段+终局） | 2753 拍锁死 | **0** | 同上 | ✅ HANG_REPRODUCED |
| 补丁 feed0 | 64 | 65 | 0 | — | **1 @ 69 拍** | rd_inst=64 / rd_addr=65 / FIFO 64-64 空 | ✅ FIX_PASS |
| 补丁 feed1 | 64 | 65 | **15**（纯中段饥饿） | 12 拍即释放 | **1 @ 249 拍** | 同上 | ✅ FIX_PASS |

**三个关键读法**：

1. **feed0 基线 = 硅片终局的精确复现**：dispatch 恰好 64、请求恰好 65、rd_inst=64/rd_addr=65、FIFO 推 64 弹 64 恰空、jump-end 请求拍 extra_data_exist_data=0、hold 锁存再不释放、rdi_done 恒 0——与 C2 板上 k11 签名（burst 合计 64、第 11 段 hold [340,4095] 锁死、s=686 done 缺席）逐词同构。且**与 WRD 送达节拍无关**（两种 feed 形态同归挂死）——这正是 RUN1≡RUN2 排程锁相决定论性的机制解释：第 65 请求必落在第 64 次 pop 之后，FIFO 必空。
2. **feed1 的 15/16 次中段 hold = 板上 10-burst 工作模式**：4 词组迟到触发中段饥饿 hold，`w_hold_serve` 随词落地正常释放（补丁前后均工作）——v3 对 (c)"重服务机制失效"的排除在单元级再次确认。**第 16 次（仅基线有）即终局 jump-end hold，补丁后彻底消失（15=feed 产物）**。
3. **补丁 done 路径 = 设计本意**：jump-end 被豁免"已服务"→ FSM 进 WAIT_SEND → `w_siq_jump_end_drain`（rd_inst+1==wr ∧ FIFO 空 ∧ WAIT_SEND）→ w_prog_done → rdi_done。jump-end 本就不产数据响应（:466 注释契约），iic 由 `EXTRA_DATA && rdi_done` 强制回 IDLE（smi_iq_iic.v:450）——全链无一处需要第 65 个 WRD 词。

## 三、v14-minimal 构建令（正式）

**RTL 变更：仅一个文件、两行条件**（`smi_iq_inst_queen.v`，基线 md5 `b496e3396673a3b7fe7d54c41cdc594e` → gatefix md5 `f36b0ed1a56502431d374ed1890d099b`）：

```verilog
// w_req_served (:180-186) 与 w_hold_serve (:187-192) 的 EXTRA_DATA 闸各加末槽豁免：
(!EXTRA_DATA || extra_data_exist_data ||
 ((addr - r_siq_base_addr[…]) + 1 == r_wr_inst_cnt[…]))   // addr=rdi_addr / r_req_hold_addr
```

- **作用域**：仅 EXTRA_DATA=1 lane（全设计仅 q14）生效；其余 93 条 lane 走 `!EXTRA_DATA` 分支，逻辑逐位不变。
- **探针集：v13 原样不动**（v4 §五的 ~20bit DS_T/q14 附加窗随定案完成而不再必要——修复验收只需 k11 lane_dyn，v13 已覆盖）。零探针扰动 = 与 C1/C2 捕获最大可比性 + 最小时序风险。
- 不触碰 iic/dly_queen/DS_T/其他任何文件。

**RTL 侧动作（本方 homework，已启动）**：工作区 queen 换 gatefix 版 → 与 v13 构建脚本同流程出 bit → 交付 v14 bit + 构建报告（WNS、util、job id）。

**host 侧验收协议（烧 v14 后，复位重测 ≥2 次铁律不变）**：
1. 单发 stage2 → arm rdi_start 模式捕获 → 判 **k11(q14) hold 第 11 段不再锁存**（s=340 一带 hold 升起即释放或根本不升）；
2. **rdi_done 在 s=686 批次广播内纳入 k11**（done_bitmap bit14 置位）；
3. 整 case DONE=1 通过；
4. 旁证 qacnt：lane14 计数 65 不变（commits 不变），DS_T→q14 供应链数据与 v13 一致。

任一不过 → 回炉，但按 4/4 金样预期全过。

## 四、状态行

bug#22 收敛史：下载域 ❌ → 掩码 ❌ → 位置家族 ❌ → DS 双载 ❌ → 消费侧单点 → q14 供应线 → **F1 extra_data 闸 jump-end 豁免缺失（v4 定案）→ 单元仿真 4/4 金样（本轮）→ v14 构建中**。病灶从族级怀疑收敛到两行 RTL 条件，全程零板时；剩余动作 = RTL 侧出 v14 bit + host 侧一次烧板验收。

**host 一句话**：仿真金样 4/4 全部达成（挂死复现 + 补丁修复双向确认），v14 构建令正式下发——只换 smi_iq_inst_queen.v 一个文件两行条件、探针集不动；bit 就绪即递，届时按本节三条判据验收。
