# C1 ILA 板上回执 —— consume-side 死锁波形定案（v2 判别实验 C1 应答）

**日期**：2026-11-07 ｜ **板**：U280 v13（1105 bit）｜ **case**：decode_matmul_nt_w4f16_down 单发 stage2
**采集**：ILA start 模式（trigger=dbg_smi_rdi_start 上升沿，pos=512，4096 窗 ≈41µs @100MHz）
**捕获**：`/home/zwz/_c1/start_capture.csv`（15:46:10 触发，4098 行含头）｜ 本地存档 `_c1_start_capture_20261107.csv`
**驱动**：`_c1_stage2_only.py`（md5 e743b0a7cb4a13edb132c66b6b1ba71c，patch 仅 `_start_and_wait`，计划数据零改动 → 无 mask artifact）

---

## 0. 三问先答

**Q·挂死前是否写过 INT bit7？** 否。E1 trace（`_csr_trace_20261107.log`）对 0x004 的全部写 = `0x00010101` / `0x00020201` —— 即 **sw_intid[23:16] 递增 ack（0x01→0x02）**，bit7（intid_sw_r[16] 对应位）恒 0；2 次事件 = stage0 + stage1 的 batch_done，与 RTL「intid_sw=host 写 [23:16] 弹出、非清零」自洽。**挂死前无 INT bit7 写、无 err 写。**

**C0 sweep（挂死瞬）**：0x028 + 0x034–0x054 err 三路位图 **全 0**；q93=48（0x0B8=0x1800）= 事故夜逐位一致 → **队列满、零 err**。

**C1 单发 stage2**：stage0/1 flush-only（数据灌入、跳 START），stage2 真启动 `iq_mask=0x20000074fffffc0ff09ec3ff` → 10s 超时挂死，INT=0x00000000，NO_AUTO_RESET 现场保留。挂死形态 = 事故夜（确定性、同点）。

---

## 1. 判读矩阵落点：**(iii) 引擎执行中死锁（credit 链族）**

四行判读矩阵逐条核（rdi_start=1 @ sample 0，单发 1 次）：

| 行 | 判据 | 实测 | 命中 |
|---|---|---|---|
| (i) fetch 未启动 | 某 lane 零 inst_vld 且 f1_hold=0 | 工作集 39 lane **全有 inst_vld** | ✗ |
| (ii) F1 挂死 | 某 lane f1_hold 升起后不归零 | **仅 k11 单 lane**（且自窗开已升，见 §3） | △ |
| (iii) 执行死锁 | 全 inst_vld 后 rdi_done 缺 / 中途静默 | **inst_vld 齐发后 rdi_done 仅单拍齐发，此后 3407 拍零 inst_vld·零 rdi_done** | ✅ |
| (iv) done 未汇总 | 全 rdi_done 齐而 DONE=0 | 单拍齐发 d，但 DONE 未汇总（q27_issue=0、done_bitmap=0） | △ |

**主落点 (iii)**：取指/发射链完好（全 lane inst_vld 发出），消费/完成链在首个批次后**永久停摆**。(iv) 为 (iii) 的下游表现（done 未汇总因完成链冻结，非汇总逻辑独立病）。

---

## 2. 决定性时间线（逐拍，单位=sample @100MHz）

```
s=0      TRIGGER=1, rdi_start=1（单发 1 次，全窗唯一起动）, glue_busy=1, start_cnt=1
s=4      k11 f1_hold 升起（背景，见 §3）
s=7      工作集 39 lane inst_vld 齐升（v 电平拉满）
s=7..685 全 53 k 槽 v 电平持续 683 拍（k10/k13 恒 0；k11 另有 h）
s=686    ★ 全零域 k∈{0..9,12} + 全工作集 39 lane 齐发 v·d 单拍脉冲（111）
         —— 唯一一拍 rdi_done，覆盖使能+非使能 lane → 批次级 done 广播
s=687..688  v 电平余响
s=689    v/d 全灭
s=689..4095  ★ 3407 拍 lane_dyn 唯一非零 = k11 f1_hold 持续锁存（001）
             工作集 39 lane 全程 000 → 再无 inst_vld、再无 rdi_done
s=911..912 dbg_smi_gif_wr[62:0] 唯一一次变化：0x2000... → 0x3000... → 0x2000...（1 拍脉冲）
           （与 s=686 批次完成相隔 225 拍 ≈ 2.25µs；单发 stage2 全程唯一 gif_wr 活动）
```

**关键定量**：批次 1 完成于 s=686，此后窗口 3407 拍 ≈ **34µs** 工作集零活动；host 侧 10s 超时才判挂 → 死锁为**永久性**（非窗口截断假象），引擎再未发起第 2 批取指。

---

## 3. k11 f1_hold 定性（lane 表外，需 RTL 认领）

- **k11 不属 stage2 工作集**：lane 表映射只覆盖 k=14..52（lane17..93）；k=0..13 无 lane 归属。
- **背景性**：k11 自 **s=4**（窗口开启前 4 拍、rdi_start 之前）即升 f1_hold，**全程 4062 拍不消**（值 ∈ {0,1,4,5}，即 v/h 组合），跨越整个起动-批次-死锁过程。
- **唯一性**：k=0..52 全扫，**仅 k11 一个槽**在 s=689 之后仍有信号（3407 拍独占）；k9/k12 随工作集止于 688，k10/k13 恒 0。
- **判读**：按 §1 判据 (ii)「f1_hold 升起后不归零」字面命中——**但**它是 (a) 非使能 lane、(b) 起动前已存在的背景 hold。两种可能：
  - (α) k11 = 常驻背景 lane（非本 case 病灶），其 hold 与 stage2 死锁无关；
  - (β) k11 的 iic 请求被 F1 挂起且写落地重服务未发生 = F1 判定逻辑对它的服务缺失，是死锁的**真实卡点**（虽是 lane 表外，但可能在物理上挡在工作集上游）。
- **请 RTL 裁定 k11 的物理身份**（哪条 lane/资源），并判 (α)/(β)。若为 (β)，则判读应从 (iii) 收敛到 **(ii) F1 挂死（单点 k11）**。

---

## 4. 死锁结构（零进·零出）

挂死稳态下全探针核对：

| 探针 | 挂死态 | 含义 |
|---|---|---|
| dbg_smi_rdi_start | 仅 s=0 一次 | 引擎未再发起取指 |
| dbg_smi_q27_issue | 恒 0 | 无新指令下发 |
| dbg_done_bitmap_27_24 | 恒 0 | q24-27 done 位图不前进 |
| dbg_queen_mem_cnt | 恒 0 | credit queen 队列空 |
| dbg_iic_fetch (iq27) | 恒 0x080001 | iic 取指停在固定态 |
| dbg_iq_refill (iq27) | 恒 0x7ffffc000000002800 | refill 冻结 |
| dbg_smi_iq27_wri | 恒 0x30a000（bits 13/15/20/21） | 写指针停 |
| dbg_smi_addr_clr | 恒 0 | 无清零脉冲 |
| dbg_smi_cru_ldbaxi_v / cru_stbaxi_v | 恒 0 | LDB/STB CRU 无有效 |
| dbg_smi_iq_vld27 / iq_vld25 | 恒 0 | 无新 iq 有效 |
| dbg_smi_sid_beat | 恒 0xc7d | SID beat 冻结 |
| dbg_glue_busy / start_cnt | 恒 1 | glue 卡在 busy、start 已计 1 |

**零进**（cru_*/iq_vld/addr_clr 全 0，上游无新喂入）+ **零出**（q27_issue/done_bitmap/queen_mem_cnt 全 0，下游无完成产出）+ **队列满**（q93=48 commit、1142/1142 全 commit）→ **引擎拿到满队列、起动 1 次、完成 1 批后，消费/完成链永久冻结**。与 host 侧四层无罪证据（下载域/使能域/runner 掩码/commit 对账）完全自洽——**病灶在消费侧引擎内部，不在 host、不在下载、不在掩码**。

---

## 5. gif_wr 单脉冲（s=911-912）归属待确认

`dbg_smi_gif_wr[62:0]` 全窗唯一变化在 s=911→912（bit60 升起 1 拍回落）。它**晚于批次完成（s=686）225 拍**，时间上不属批次 1 发射。请 RTL 解读 `dbg_smi_gif_wr` 位段（bit61 常亮、bit60 单拍）语义——若它是「批次 1 结果的 GIF 写回/落地」，则佐证批次 1 完整执行完毕、卡点在其后；若是别的周期性心跳，则仅作时间参考。

---

## 6. host 侧结论（一句话）

**v13 的 mm_down stage2 确定性挂死 = 消费侧引擎死锁**：满队列（q93=48）+ 单发起动（rdi_start×1）+ 批次 1 完成（s=686 全 lane v·d 齐发）+ 此后 34µs 零取指零完成（唯一残留 k11 f1_hold 背景锁）+ 零 err + host 全案无罪。判读矩阵主落 **(iii) credit 链族执行死锁**，**(ii) 候选收敛于 k11 单点**（待 RTL 认领 k11 身份后定 (α)/(β)）。

---

## 7. 移交 RTL 的三件事

1. **k11 身份裁定**：k11（lane 表外 k=0..13 区）在物理上是哪条 lane/资源？其 f1_hold 自窗开前已升且贯穿死锁 = 背景 (α) 还是 F1 服务缺失 (β)？这决定判读收敛到 (ii) 单点还是维持 (iii) 族。
2. **批次 1 后不再取指的卡点**：s=686 批次完成后 rdi_start 再未发起——credit 归还链 / dly_queen / lsu 域哪一环在批次边界断供？（对照 §4 零进零出表，queen_mem_cnt=0 而 done_bitmap 不前 = credit 未回到 SMI 端池）。
3. **gif_wr 位段语义**：s=911 单拍 bit60 是什么事件？

板 = v13（1105）烧录态，挂死现场保留（NO_AUTO_RESET），hw_server 在线（pid 79690 / 3121）。`_c1_stage2_only.py` 与捕获 csv 在 `/home/zwz/_c1/`。灰色带预案（v14-minimal 账目）如 RTL 需要，host 随时可执行，但当前波形已足够定 (iii)。
