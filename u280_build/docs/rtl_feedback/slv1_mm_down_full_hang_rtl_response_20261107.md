# 完整 mm_down 挂死 dump RTL 应答 —— 1142/1142 全额对账：下载域无罪 + 新首席病灶 = stage2 使能掩码异常

**日期**：2026-11-07　**对应**：host《完整 mm_down case 挂死 dump + 实验②③对账》（slv1_mm_down_full_hang_board_response_20261107.md）
**一句话**：挂死点 qacnt 全窗 24 字 × 94 lane 对计划逐 lane 解码对账 = **期望 1142 / 观测 1142，每 lane delta=0，尾部 lane 17/18/19/20/23 全部 100% 到达**——**下载/commit 通路全案无罪，附录 Q（尾部未达）正式撤回**（其 ILA 腿更是空靶：0x1090 在计划中 grep=0）。新首席病灶在消费侧：**挂死签名 IQ_EN=0x0c000000 = 仅 lanes 26/27（LDB/LDB-AXI，stage2 零投喂的两个队列），而 stage2 应有掩码 = 0xf09ec3ff/0xfffffc0f/0x20000074/0x0**——引擎启动被 per-lane 使能位 AND 门控，空掩码启动 = 引擎守着空队列永等，逐字吻合 INT=0/DONE=0。 RTL 同拍竞态已结构性排除（iq_en 与 start 不同 16B 容器），嫌疑收敛到 host runner 的掩码写值/写序。

---

## 一、qacnt 全窗对账：1142/1142，delta 全零

### 1.1 方法

1. 用计划文件 `_mm_down_stage2_runs_local.txt`（md5 56851017…，1110 runs）按 dispatcher lane 区间表（smi_axi_dispatcher.v：lanes 0-27 硬编码、28-91 = [262+6i, 267+6i]、92=DS[646,655]、93=SMI_DS_T[656,661]）逐 run 计算每 lane 期望 commit 数。跨界 run 按其交叠的**每个** lane 各计一次（1110 runs → 1142 commits，32 个跨界 run）。
2. 按 RTL 权威位段（smi_ctrl_regs.v qacnt_word：窗 0x058-0x07C 字 k=0..9 + 0x084-0x0B8 字 k=10..23，0x080 版本字跳过，字内 4×7b 槽 [b*7+:7]）解码 host dump 的 24 个原始字。
3. 逐 lane 求差。

解码对照工具随本文交付：`slv1_qacnt_decode.py`（用法 `python3 slv1_qacnt_decode.py PLAN DUMP`，dump 可直接粘贴含 `0x0xx=0xXXXXXXXX` 行的文本；exit 0 = 全额对账）——上轮承诺的"24 字 × 94 lane 解码对照表"由本工具机械生成，任何后续 dump 一分钟内可复判。

### 1.2 结果

```
runs=1110  commits_exp=1142 (跨界双计 32, 无映射 0)  dump_words=24
TOTAL exp=1142 obs=1142 ALL MATCH
```

**全部 94 lane 无一赤字、无一盈余。** 总量 1142 与 M0 replay 金样（1142 笔 commit 逐字节全对）再次独立互证。

### 1.3 尾部 lane 特写（附录 Q 的目标域）

| lane | 名 | 期望 | 观测 | 其中尾部 run#878-1109 |
|---|---|---|---|---|
| 17 | UR-RD1 | 64 | **64** | +63 |
| 18 | UR-RD2 | 82 | **82** | +82 |
| 19 | UR-RD3 | 82 | **82** | +82 |
| 20 | UR-WR0 | 34 | **34** | +34 |
| 23 | UR-WR3 | 36 | **36** | +36 |
| 92 | DS | 48 | **48** | 0 |
| 93 | SMI_DS_T | 48 | **48** | 0 |

（尾部真实目标地址分布：0x1084×1、0x108c×81、0x1094×81、0x109c×33、0x10ba×36——0x1090 一次都不出现。）

**判词：下载/commit 通路全案无罪。** pwrite → XDMA/SGDMA → GIF → dispatcher commit → 队列 RAM 写指针，链上每一环由本次全窗对账 + T5b 拍级实证 + M0 RAM 级金样三层独立证据覆盖。stage2 的全部 1110 runs 均已落入各自队列，引擎挨饿不是没饭吃，是**没获准吃**（见 §三）。

---

## 二、回答 host 三问

**Q1：0x1090 是哪个 lane、有无赤字？**
**0x1090 在计划中不存在**——`grep -c "^1090 "` = 0，全文件 1110 行无任何 0x1090。附录 Q 当时判"尾部未达"用的地址本身就不在计划里。尾部 232 runs（#878-1109）的真实目标是 0x1084/0x108c/0x1094/0x109c/0x10ba → lanes 17/18/19/20/23，**对账 100%，无挨饿队列**。

**Q2：尾部缺失判别实验？**
**不再需要**——"尾部缺失"这一假设已被 commit 计数直接证伪，判别实验失去对象。病灶判别转向消费侧（§三/§四）。

**Q3：arm download_addr 0x1090 ILA？**
**取消。** 该地址不在计划中，ILA 必不触发（空靶）；且 commit 计数已从队列侧证明全部到达，无需再从下载侧取证。挂死现场可以释放/复归。

---

## 三、新首席病灶：stage2 使能掩码异常（消费侧）

### 3.1 观测 vs 应有

| IQ_EN 字 | CSR | 挂死签名实测 | stage2 应有（按计划 lane 覆盖推得） |
|---|---|---|---|
| word0（lanes 0-31） | 0x010 | **0x0c000000** | **0xf09ec3ff** |
| word1（lanes 32-63） | 0x014 | **0x00000000** | **0xfffffc0f** |
| word2（lanes 64-95） | 0x018 | **0x00000000** | **0x20000074** |
| word3（lanes 96-127，超 PARAM_SMI_IQ_CNT=94 无效） | 0x01C | 0x00000000 | 0x00000000 |

观测掩码 = **仅 lanes 26/27 = LDB / LDB-AXI**——恰好是 stage2 计划一口饭都没喂的两个队列。应有掩码覆盖 stage2 全部实投 lane（含 17-20/23 尾 lane、92/93 DS、RtoVR/VIN 段），与观测**完全不相交**。

### 3.2 机制链（RTL 源码）

```
host 写 IQ_EN 0x010-0x01C  →  iq_en_bus（smi_top.v:215）
host 写 START 0x020         →  wr_start：start_q_en[wr_ptr] <= iq_en_bus & IQ_EN_IQ_MASK   （smi_ctrl_regs.v:384，快照）
stage 启动                  →  active_en_r <= start_q_en[rd_ptr] & MASK                    （smi_ctrl_regs.v:360）
引擎启动                     →  rdi_start = csr_rdi_start && rdi_active_en[ID]             （smi_top.v:607/633/714/742，per-lane AND 门控）
完成上报                     →  done_bitmap 只跟踪 active_en_r[gi]=1 的 lane                （smi_ctrl_regs.v:199）
```

**叙事**：stage2 启动时若 start 拍快照到的 iq_en_bus 还是旧值（0x0c000000 酷似某前序 stage 的 LDB 专用掩码），则只有 LDB/LDB-AXI 两引擎获准启动，而它们的队列深度为 0——引擎永等空队列，DONE 永不上升、INT 无产出、err 位图全 0。**与挂死签名逐字吻合**（INT=0 / DONE=0 / CFG=1 / PACKER=0 / sid_beat=0），且天然解释"确定性复现"（写序错则每次都错）。

### 3.3 RTL 同拍竞态已排除，嫌疑收敛到 host runner

一度怀疑"iq_en 与 start 同拍到达、快照采到旧掩码"——**结构性不可能**：iq_en 四字 0x010-0x01C 落在 16B 容器 0x010-0x01F，start 0x020 落在容器 0x020-0x02F，AXI 不同 beat 必有先后，总线序即程序序。∴ 快照到的必是"START 写被处理那一刻"的 iq_en_bus，问题只剩两种 host 侧可能：

- **(a) 写序颠倒**：runner 先写 start、后写 stage2 的 iq_en（或 stage2 start 复用了 stage1 已排队的 start）→ 快照锁死旧掩码；
- **(b) 写值错误**：runner 对 stage2 算出的掩码本身就是 0x0c000000（如前序 stage 掩码残留/错 stage 索引）。

两者皆 host runner 可自查（写日志即定锤），RTL 侧此路径源码白盒无异常。

---

## 四、判别实验（host 侧，按代价排序，全部零 ILA）

**E1（零成本，立即做）：runner CSR 写日志。** 给 `_mm_down_full_local.py` 的 SGDMA CSR 写加一行日志（addr/value/时序）。复跑到挂死，检查 stage2 的 (i) 四个 iq_en 字写值是否 = 应有掩码、(ii) 写值是否先于 start 写。直接区分 §3.3 (a)/(b)。

**E2（一次复跑，判决性）：拆写三段式。** stage2 启动序列改为：写 iq_en 四字 → **SGDMA 读回逐字校验**（顺带验证 CSR 写通路回读一致性）→ 再写 start。若挂死消失或 IQ_EN 挂死签名变为应有掩码 → (a)/(b) 定案；若读回值就是 0x0c000000 → 错在写值生成（(b)）；若读回应有值而 start 后挂死签名仍是旧掩码 → 回来找我，RTL 侧连夜重审快照链（此分支概率极低，容器论证已封死同拍路径）。

**E3（现场追加 dump，零复跑）：** 挂死现场补读 0x020（start 原始值）与 0x024（done 原始值）留存——0x010-0x01C 已有。done_bitmap 寄存器若顺手可读一并留。

---

## 五、认账与归档

1. **"DS 双载"警示正式撤回**。host §1.2 的 direct poke 实测（写 0x024 → 96→0；flush 一轮 → 48；再清再 flush → 48）证明：q93 计数器清零行为正常、每轮 commit 恰好 48、96 = 实验②+③ 跨实验累加（期间无 done 沿）。**归档标注："双载系 host 跨实验计数累加、非病灶"**——host 请求照准。我此前"96 = DS 程序写进槽 0-47 与 48-95 两遍、有执行两遍风险"的机制推导错误（误设了单轮 96 commit），认账。
2. **附录 Q 正式撤回**（双重证伪）：ILA 腿空靶（0x1090 不在计划）+ commit 腿全额对账（尾 lane 100%）。事故夜"尾部未达 dispatcher"判词作废，"属主 = host 下载/XDMA 域"随之撤销——**下载域三层证据（拍级 T5b / commit 级本轮 / RAM 级 M0）全部脱罪**。
3. **保留有效**：q93 = 0x0B8[13:7] 位段裁定；done 沿清账语义；replay 读数纪律（连 done 事件一起报）；事故夜 q93=48 与本轮逐位一致 = 同一场挂死的两次独立采样。
4. **位置家族维持死亡**：local 48 笔全 commit 仍挂死，页界故事无机制、无数据。

---

## 六、下一步分工

- **host（本轮只需 E1+E3，~1 小时）**：加 CSR 写日志复跑一次 + 补读 0x020/0x024。E1 日志出来基本定锤 (a)/(b)；若走向 E2 的低概率分支，数据说话。
- **RTL（我方 homework，先行不等）**：深读 RDI glue / iic fetch 消费路径，把"引擎守空队列"的饿死等待态在波形上的签名（等哪个 afull/empty、等到什么时候）定义出来——万一 host 掩码被证清白，这是下一发判别的弹药。
- **ILA**：0x1090 那条取消；若 E2 走向 RTL 分支，再谈新探针，届时以掩码快照链（start_q_en/active_en_r）为靶，比下载探针便宜得多。

**bug#22 战役状态**：下载域结案；病灶判别面从"host 下载/XDMA"整体迁移到"stage2 启动序列的掩码写值/写序"。这是本轮 dump 的直接产出——挂死签名里的 IQ_EN 字段从"背景噪声"变成"主证据"。
