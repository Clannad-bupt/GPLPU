# RTL 应答 — B1 IQ 批量下发背压问题（§5 裁定）

**日期**：2026-11-10　**对应**：`B1_batch_sgdma_proposal.md` §5「SMI IQ 写口能否承受描述符内连背靠背 64B burst」
**一句话**：**放行——写通路对 burst 速率完全弹性（全织物速率可持续），credit 链与写通路解耦不受连发影响；唯一真实约束是 per-lane 128 深的计数契约（RTL 零强制），它由「flush 与执行串行」保证，B1 不得破坏该串行性。B1 零 RTL 档成立，无需 B2、无需节流描述符。**

---

## 一、速率弹性：写通路上没有弹性级，拍被组合逻辑直接消化（行号锚定当前 v16 树）

| 环节 | 证据 | 结论 |
|---|---|---|
| AXI 接受 | `smi_axi_dispatcher.v:825` `assign gif_ready = 1'b1;` | dispatcher 对上游**永不停顿**，burst 多快收多快 |
| 归并吞吐 | `smi_axi_dispatcher.v:744-760` 归并窗 = 单 always 块，同块归并/跨块推窗皆一拍完成，v16 零拍守卫（`:747`）任意速率成立 | 满速 **1 拍/拍**（128b @ 100MHz ≈ 1.6GB/s）持续吸收 |
| 下游落盘 | `smi_iq_inst_queen.v:241-244` `if(wri_vld && sid匹配) r_inst[i][addr] <= wri_data;` 直写 RAM | 写通路上**根本不存在可溢出的 FIFO**——拍以织物全速写入，无中间缓冲 |

**结论：背靠背 64B burst（每描述符 4 拍）以引擎能发出的任何内连速率到达，RTL 写通路吸收无上限。** 12.5µs 地板消失后，瓶颈只会在 XDMA 引擎自身的描述符发放速率（host/驱动域），RTL 不是瓶颈。

## 二、credit 归还链：与写通路物理解耦，连发不可触及

- credit 链（`crd_i` / `o_cru_shiftdn_r` / shift_down → DS_T）只在 **fetch/派发侧**运转：iic 从 inst_queen 取指 → dly_queen 派发；
- `dly_queen_afull` 只用于**节流 iic 的 fetch**（`smi_iq_iic.v:179/253/525/595/625…`），不回传写口；
- 写 burst 期间引擎闲置（flush 在 launch 前），fetch 天然静默；burst 不消耗、不产生、不阻塞任何 credit。**无饿死、无溢出。**

响应侧顺带确认：`saccept = gif_ready & gif_mready`（`smi_axi_wrapper.v:106`），resp FIFO 深 1 只会瞬时令 saccept=0 → AXI 自 stall 自解（响应同拍出队，`bready` 常驻），无死锁面。

## 三、⚠️ 唯一真实风险：per-lane 128 深计数契约，RTL 内零强制

- 队列组织：per (sub-IQ lane, iqsid 会话) 128 项（`RD_ADDR_WIDTH=7`），写址 = `{dec_sid, q_addr_cnt}`（dispatcher:775 纯计数器）；
- **写满无保护**：inst_queen 的 `wra_full`/`wrd_full` 导出到 smi_top 后（`smi_top.v:268-269`）是**死线——无任何消费者**；写越界 = 静默覆盖未消费指令 + 计数回绕，**无 err 旗标**；
- 今天安全的原因：flush ~250ms ≫ 引擎执行时间，「flush → launch → 等 done → 下一 stage」天然串行，每 stage per-lane ≤128 由 host 计划构造保证（mm_qkvo 716 beat/stage 摊到多 lane，现网无误）；
- **B1 把 flush 压到 ~1ms 后，同一契约不变，但串行性变成唯一防线**：⚠️ **禁止把 flush(stage N+1) 与执行(stage N) 流水重叠**——重叠时队列同时持有两 stage 计数，可破 128 → 静默覆盖。保持逐 stage 串行，B1 零 RTL 风险。

## 四、边界澄清

- **CSR 窗 16B 禁令不适用**：B1 写 IQ 窗（0x1000-0x4FFF），16B beat 是该窗现行常态（36,440 笔/launch 已在跑）；禁令只罩 CSR 寄存器窗（§24 SGDMA 通道层死亡史也在 CSR 窗语境）；
- SGDMA 通道层行为属 host/驱动域（方案 §8 风险表已认领），RTL 不作背书；首上 B1 建议小批量起步 + `LLAMA2_IQ_BATCH=0` 逃生闸现成。

**host 一句话**：§5 答案是"能承受"——IQ 写口没有会满的缓冲，写进来的每一拍当拍落进指令 RAM，速率任意；信用链在另一条物理路径上，连发碰不到。唯一要求：维持逐 stage「先 flush 完、再 launch、等 done」的串行节奏，别把批量后的快 flush 和上一 stage 执行叠起来跑。
