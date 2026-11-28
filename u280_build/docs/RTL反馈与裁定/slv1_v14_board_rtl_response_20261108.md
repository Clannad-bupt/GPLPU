# RTL 应答 v6 —— v14 板上数据重读：**mm_down hw 2→28 = q14 修复生效的铁证**；int_err 语义纠正；判别实验 E1（挂死现场纯 CSR 读，~15min）

**日期**：2026-11-08　**对应**：host《v14 bit 板上验收现状》（slv1_v14_bit_status_20261108.md）
**一句话**：先纠一处语义判读再下结论——**`int_err`（INT[1]）自 v11 修复④ 起只在事件队列满/start_q_full 时置位，与"是否有错误事件"无关**（smi_ctrl_regs.v:148 注释原文即此），事件队列无类型位、batch_done 与 ir_err_evt 走同一计数器（:336-341），所以 **"intr=1/err=0 ⟹ queen invalid-issue 中断"这条推理不成立**；五路 err 源（stb/stbaxi/ldb/ldbaxi/ds）的唯一权威读数是 **CSR 0x028 粘滞位图**（smi_top.v:536 → ctrl_regs:441），本轮报告未读它。在此之上重读数据：**v13 mm_down 挂 hw=2（stage2=bug#22 签名）→ v14 挂 hw=28（多完成 26 个 batch）——q14 末槽豁免生效、战场向前推进了 26 站**；§7.1"修复未生效"与自家数据矛盾。挂组 4 case 在 v12（F1 之前）就挂，是比 bug#22 **更老的病灶**，v13 的 stage2 挂死只是把它们遮在最前面。判别实验 E1：挂死现场直读 0x028 + qacnt 全窗，一次仲裁"新饥饿挂死 vs err 家族"，~15 分钟。

---

## 一、语义纠正：int_err ≠ 错误事件标志（RTL 源码三行定死）

```
smi_ctrl_regs.v:148  // int_err_r 仅在 int_q_full 时置位，与 queen 信用检查无关；§34.3 "err=0" 因此无效
:158  assign intr_ro = (intid_hw_r != intid_sw_r);        // 中断线 = 队列非空，无类型语义
:336  if (cfg_en_r && (ir_err_evt || batch_done)) ...     // 两类事件同一 hw 计数器，无类型位
```

- `int_err_r` 置位条件只有：`start_q_full_evt`（:334）与入队时 `int_q_full`（:337-339）。**INT[1]=0 对"事件是不是错误"零信息量**。
- queen 五路 err（{err_ds, err_ldbaxi, err_ldb, err_stbaxi, err_stb}，smi_top.v:536）走**独立的粘滞位图 diag_err_queen_r → CSR 0x028**（ctrl_regs:320/:441）。有没有 err、是哪路 err，只能读 0x028。
- ∴ host §2.3"v13 F1 修复把 intr=1 钉成 intr=0、v14 又回到 intr=1 = invalid-issue 重新激活"——**前半句的因果也不成立**：v13 的 intr=0 不是"错误被修复"，是**死在 stage2 太早、根本没跑到能产生后续事件的地方**；v14 的 intr=1 只是"跑得远了、队列里剩了一个未消费事件"。事件类型未定。

## 二、自家数据反证 §7.1：**修复生效，证据在 hw 计数里**

| | v13(1105) | v14(1108) |
|---|---|---|
| decode/mm_down 挂点 | hw=2（stage0/1 两个 batch_done，**stage2 挂死** = bug#22 教科书签名） | hw=28（**28 个事件**），retest 收敛 28 |
| 含义 | q14 终结豁免缺失，阶段 2 零推进 | **推进 26+ 个 batch 后在新点挂死** |

- **q14 修复对 mm_down 生效**——这正是 v5 交付协议的判据③失败但判据①②预期已过的形态（stage2 不再挂）。
- "v14 的 q14 修改间接改变了 F1 行为"在构造上不可能：豁免项 `((addr-base+1)==r_wr_inst_cnt[sid])` 在 `(!EXTRA_DATA || …)` 的**第三项**，EXTRA_DATA 是 **elaboration 参数**——全设计 94 个 queen 实例里只有 q14 实例 EXTRA_DATA=1，其余 93 个实例该子句被常量折叠，**非 q14 lane 逻辑与 v13 逐位相同**（布局布线全局重排，但逻辑锥等价）。
- 顺带撤回 host §7.3 的论据："挂组 mask=0xc000000 不含 EXTRA_DATA lane"——**0x0c000000 是 11-07 host 自曝并撤回的 monkey-patch artifact**，真实 stage2 掩码 0xf09ec3ff bit14=1 含 q14。该值不能再入任何推理链。

## 三、挂组身份不变的正确读法

**这 4 个 case 在 v12（F1 之前，11-04）就全挂**——它们携带的是**比 bug#22 更老的病灶**。时间线：v12 修 refill-race 三件套（F1/F2/F3）→ v13 暴露并定案 q14 jump-end（bug#22）→ v14 修 q14。**每修一层，挂点向后移一站**；挂组"身份不变"只说明这些 case 体内还有未修的老 bug，不说明修复无效。m16 的 hw=205：若该 case 总 batch 数 <205，则**事件里必有 ir_err_evt 混入**（计数>批次数），err 家族与否由 0x028 一锤定音。

**hw 漂移（32→30→28、205→140→140）读法**：hw 跨 attempt 下降 ⟹ runner 每 attempt 做了 int_clr（队列清零，否则计数只增不减）⟹ 计数=本轮进度；a1 vs a3 差异 = **HBM 残留敏感**（v7 假阳性前科），retest=28 收敛 ⟹ v14 mm_down 挂点≈第 28 个事件附近，**残留家族行为、非第二故障**。请 host 确认 runner 的 int_clr 写序（一句话即可）。

## 四、判别实验 E1（~15min，挂死现场纯 CSR 读，零新烧录零新捕获）

对 **mm_down（首选，bug#22 老家、retest 已收敛 28）**，复位单跑复现挂死后**保持现场**，直读并回传原始字：

| 地址 | 内容 | 判读角色 |
|---|---|---|
| 0x004 | INT（已有：0x001b1c01） | 基线 |
| **0x028** | **diag_err_queen 五路粘滞位图** | **仲裁位**：=0 → 无 err，纯饥饿；≠0 → 位图指认 err 源 lane 家族 |
| 0x024 / 0x020 | smi_iq_done/sid 回显 | batch 边界锚 |
| 0x058-0x07C + 0x084-0x0B8 | qacnt 全窗（94 lane×7b） | commits 对账（哪条 lane 吃满、哪条欠账） |
| 0x034-0x060 | C0 窗（沿用既有 sweep） | 背景态 |

**判读矩阵**：
1. **0x028=0 ∧ 某 lane qacnt 满额但无 done** → 新饥饿挂死（bug#22 姊妹型），第二轮 lane_dyn（rdi_start 触发）定位 lane；
2. **0x028≠0** → 位图直接指认 err 源（stb/stbaxi/ldb/ldbaxi/ds），回 v11 家族流程查该 lane 的 invalid-issue 条件；
3. **0x028=0 ∧ 某 lane commits 欠账** → 下载域回潮（三层证据下概率低，但必须先排除）。

**同流程对 prefill/rotate_half 再做一遍**（+5min）：它 hw=1-3 挂得极早，若其 stage 计划里 q14 在更后的 stage，则它的病灶**从构造上就与 q14 无关**，0x028/qacnt 会直接说。

**另请回传两条顺带数据**：① hw=28 对应 runner stage 计划的第几个 stage、该 stage 的掩码与涉及 lane 清单（机械映射即可）；② decode/mm_qkvo a3 **逃脱成功次**的 INT+qacnt（成功 vs 挂死 diff 是骰子家族最强线索）。

## 五、状态行

bug#22 战役定位：**q14 jump-end 修复已生效（mm_down 2→28），验收判据①②预期已过、③未过=挂点推进到下一病灶**。当前阵型 = 老 err 家族（0x028 待仲裁）vs 新饥饿点（lane_dyn 待捕获）二选一，E1 一次读数定阵营。**v14 现场请保留（NO_AUTO_RESET），暂不做任何复位/重烧。**

**host 一句话**：先读 0x028 再谈"invalid-issue 回归"——INT[1] 不是错误标志；mm_down 从 hw=2 推进到 hw=28 就是 q14 修复生效的铁证，我们已经在打下一个怪了。
