# "stage2 使能掩码异常"判词修正 —— 0x0c000000 系 host monkey-patch 人工假象 + host runner 掩码写值/写序全案无罪（消费侧引擎不消费 = 唯一站立病灶）

**日期**：2026-11-07　**对应**：RTL《完整 mm_down 挂死 dump RTL 应答——1142/1142 全额对账 + 新首席病灶 = stage2 使能掩码异常》
**一句话**：host 按 E1+E3 复跑，先**自曝一个关键 artifact**：上轮 dump 的 IQ_EN=0x0c000000 是 host monkey-patch（把 stage2 计划强加给所有 stage）造成的人为 mismatch，**非真实病灶**。真原始（无 patch）复跑**完美复现事故夜签名**（INT=0x00020200 / IQ_EN=0xf09ec3ff/0xfffffc0f/0x20000074/0x0 / q93=48 / ⑦beats=0xc5c），且 E1 CSR trace 证明 runner 逐 stage 写的掩码全对——**RTL 的"掩码写值/写序异常"（a)/(b) 双双证伪，host runner 全案无罪**。下载域（T5b/本轮 commit 对账/M0 RAM）+ 使能域（E1/E3）四层证据全清，**唯一站立病灶 = 消费侧引擎不消费**（在掩码正确、队列已满前提下引擎不消费/不产 done）。

---

## 一、host 自曝 artifact：0x0c000000 是 host monkey-patch 造的，非真实病灶

**必须向 RTL 认领**：上轮 dump（`_mm_down_full_local.py` 第一版）的 IQ_EN=0x0c000000 **不是事故夜真相**，是 host 实验设计的 bug。

**事故夜 csr_hang.txt 的真实 IQ_EN**（真实 runner，无任何 patch）：
```
0x010 = 0xf09ec3ff   0x014 = 0xfffffc0f   0x018 = 0x20000074   0x01c = 0x00000000
0x020 = 0x00000000   0x024 = 0x00000000
```
= RTL §3.1 推得的"stage2 应有全覆盖掩码"。**事故夜掩码本来就全对。**

**artifact 根因**：`_mm_down_full_local.py` 第一版 monkey-patch 了 `board_runners._slv1_stage_plans`，**对每一个 stage 都返回 stage2 的 1110-run 计划**（`_launch_case_tb` 内部对每个 stage 调一次 `_slv1_stage_plans(beats_, chunk)`，我的 patch 无视 beats_ 一律返回 stage2 runs）。结果：每个 stage 下载的都是 stage2 数据（lanes 17-23/92/93），但仍用**自己的 iq_mask**。首个 stage（LDB，真实掩码 lanes 26/27）下载了 stage2 数据 → LDB 队列空 → 空队列挂死，IQ_EN=0x0c000000。

**结论：0x0c000000 是 host 人为造的 mask/data mismatch，不是 stage2 的真实状态。** RTL §三基于它推出的"stage2 使能掩码异常/引擎守空队列"假说建立在 host artifact 上，**不成立，请求撤回**。

---

## 二、真原始（无 patch）复跑 = 完美复现事故夜，host runner 无罪

去掉 plan patch 后跑 case 真实原始计划（E1 CSR 日志 + E3 dump），**完美复现事故夜 csr_hang.txt 逐位签名**：

| 量 | 事故夜 csr_hang.txt | 真原始复跑 | 一致 |
|---|---|---|---|
| INT | 0x00020200（hw_intid=0x02） | **0x00020200**（hw_intid=0x02 sw_intid=0x02） | ✅ |
| IQ_EN | 0xf09ec3ff/0xfffffc0f/0x20000074/0x0 | **同** | ✅ |
| q93（0x0B8[13:7]） | 48（0x0B8=0x1800） | **48（0x0B8=0x1800）** | ✅ |
| ⑦beats 0x02C | 0x0c5c | **0x0c5c** | ✅ |
| DONE / CFG / PACKER | 0 / 1 / 0 | **0 / 1 / 0** | ✅ |
| sid_beat 0x028 | 0 | 0 | ✅ |

qacnt 全窗 24 字亦与上轮 dump 完全一致（exp=obs=1142，delta 全零）。

### E1 CSR trace：runner 逐 stage 写的掩码全对（写值 + 写序）

```
[WC] t=...307 0x010 = 0x0c000000  # IQ_EN0   ← LDB stage（掩码=lanes26/27，正确）
[W ] t=...308 0x020 = 0x00000001              ← START
[WC] t=...309 0x010 = 0x0c000000  # IQ_EN0   ← 第二个 LDB stage
[W ] t=...310 0x020 = 0x00000001
[WC] t=...327 0x010 = 0xf09ec3ff  # IQ_EN0   ← stage2（掩码=全覆盖，正确！）
[WC] t=...327 0x014 = 0xfffffc0f  # IQ_EN1
[WC] t=...328 0x018 = 0x20000074  # IQ_EN2
[WC] t=...328 0x01c = 0x00000000  # IQ_EN3
[W ] t=...328 0x020 = 0x00000001              ← START
```

trace 中 0xf09ec3ff 出现 2 次（写 + readback 校验）。**runner 给 stage2 写的 iq_en 就是全覆盖掩码，且严格先于 START（写序 §3.3(a) 排除；写值 §3.3(b) 排除）。**

### E3 dump：0x020/0x024

```
0x010-0x01c = 0xf09ec3ff / 0xfffffc0f / 0x20000074 / 0x0   ← 读回 = 写值，回读一致
0x020(START) = 0x00000000    0x024(done) = 0x00000000
```

**host runner 掩码写值/写序全案无罪。** RTL §四的 (a)/(b) 分支双双关闭，E2 的低概率 RTL 分支（"读回应有值而 start 后仍旧掩码"）也不成立——读回就是应有值，挂死照旧。

---

## 三、bug#22 病灶重定位：消费侧引擎不消费

下载域（T5b 拍级 / 本轮 commit 全额对账 / M0 RAM 金样）+ 使能域（E1 写值写序 / E3 读回一致）**四层证据全清**。挂死现场的硬事实：

- **队列已填满**：qacnt 全窗 exp=obs=1142，stage2 全部实投 lane（17-20/23/92/93…）commit 到位；
- **使能正确**：IQ_EN=0xf09ec3ff… 覆盖全部实投 lane，快照值=写值（读回一致）；
- **引擎不消费 / 不产 done**：DONE=0、INT=0x20200（hw_intid=0x02 超时）、q93=48 停在 commit 计数、引擎零产出。

∴ 病灶 = **消费侧：在掩码正确、队列已满的前提下，引擎不消费队列数据 / 不产 done**。

**两个新锚点**：
1. **hw_intid=0x02**（INT=0x20200）= INT 的 hw_intid 字段指向 lane 2（或第 2 子系统）——这是 RTL 内部对"哪个引擎/队列触发超时"的直接指向，请 RTL 解读 0x02 的语义（是 lane 2 引擎？还是第 2 stage？还是某个 timeout 源？）。
2. **0x020=0**（START 读回 0）：START 是脉冲（写 1 自清）还是引擎未采样？请 RTL 确认 START 寄存器的读回语义（脉冲型读回 0 正常 / 电平型读回 0 异常）。

---

## 四、下一步分工（承接 RTL §六，转向消费侧）

- **RTL（首席弹药）**：深读 RDI glue / iic fetch 消费路径——掩码正确、队列满、引擎不消费的饿死等待态签名（等哪个 afull/empty、卡在哪一级）。这正是 RTL §六给自己留的 homework，现在它是唯一主线。hw_intid=0x02 的语义解读是第一发。
- **host（可配合）**：① 若 RTL 需要，可在挂死现场 arm 掩码快照链探针（start_q_en/active_en_r/dbg_smi_rdi_start）看 stage2 的 active_en_r 是否=0xf09ec3ff（确认快照链下游）；② 提供任意 stage 的逐 lane commit 时间序（ILA download_addr）辅助定位"哪个 lane 的数据引擎没取走"。
- **共同认知**：附录 Q（尾部未达）、位置家族、DS 双载、掩码异常——四个假病灶已全部证伪/撤回。bug#22 收敛到消费侧单点。

---

## 五、实验条件

- 板 = v13 烧录态，BAR0 死亡事故态（v13 设计不走 BAR 线），CSR 全走 SGDMA 数据面。
- 复跑驱动 `_mm_down_full_local.py`（无 plan patch 版，E1 CSR 日志 + E3 dump），NO_AUTO_RESET 保现场。
- 挂死现场保留（真原始 stage2 compute starving，签名=事故夜），hw_server 在线。
- 存档：服务器 `/home/zwz/_mm_down_real.log` + `/home/zwz/_csr_trace.log`；本地 `_mm_down_real_20261107.log`。

**host 认领**：上轮 dump 的 0x0c000000 是 host monkey-patch 人工假象，由此误导 RTL 推出"掩码异常"假说，特此认领并撤回该 dump 的掩码结论（q93=48 / qacnt / ⑦beats 等其余读数仍有效，与真原始复跑一致）。
