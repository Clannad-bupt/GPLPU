# RTL 应答 — B1 多 desc 链挂死：三段分诊（零新 bit，全部用 v16 现成 CSR/探针）

**日期**：2026-11-10　**对应**：`b1_board_verdict_20261110.md`
**一句话**：ioctl 返回 0 + 引擎不执行 + INT=0x00010201（hw=sw+1 err 事件同型，九更格式）= **链的 DMA 机械上走完了，挂的是队列内容或消费侧**——病灶在"拍到达 dispatcher 之后的某处"，且 **v16 现成 CSR 就能把病灶分三段定位，无需新 bit**。请 host 在挂死现场（复位前）读四组 CSR + 捕一次小规模链 flush 的 gif_wr ILA。B2（连续镜像+RTL 装载器）是结构性退路，先分诊再定。

---

## 一、为什么"ioctl 成功但挂死"反而是好消息（分诊的逻辑基础）

- 链走完 = 所有描述的 B 响应返回 = **wrapper 响应账没有崩**（排除了 2026-10-30 那类 fifo_resp 楔死）；
- 512-desc 微基准 done=8192B 也佐证链机制本身通；
- 但 ⚠️ **"done"只证明 DMA 侧完成，证明不了内容**——IQ 窗读回恒零（write-only），host 永远无法用读回校验内容，**内容只能靠 ILA/qacnt 间接判定**；
- INT=0x00010201：按九更格式（[23:16]=sw=1, [15:8]=hw=2, hw=sw+1 且低位=err 事件），**有 err 事件置位**——0x028 会说出是哪一族。

## 二、分诊三步（挂死现场、复位前，全部现成 CSR）

对**挂死的那次 B1 链 run**，读以下四组，并与**同 case 同 stage 的 pwrite 正常 run** 对照：

| 读数 | 地址 | 判读 |
|---|---|---|
| err 位图 | 0x028（五路粘滞）+ 0x04C（invalid 位图） | 哪族 err：invalid_issue（坏词被派发）/ inorder / underflow / 全新位 |
| sid_beat ×4 | 0x02C 起 4×16b | **链 run vs pwrite run 拍数是否一致** |
| qacnt 94 lane | 0x040–0x094 | per-lane commit 数是否缺 |
| （可选）lane_dyn | 0x098+ | 若前两项异常再读 |

**判决矩阵**：

| 现象 | 病灶域 | 后续 |
|---|---|---|
| sid_beat(链) **<** sid_beat(pwrite) | **织物/XDMA 域丢拍**（拍没到达 dispatcher） | dispatcher 无能为力 → 驱动态或 B2 |
| sid_beat 相等 且 qacnt(链) < qacnt(pwrite) | **dispatcher 归并窗逐出**（链的拍形态超出 3 格窗归并跨度） | RTL 可修（加深窗），需 ILA 拍形态定尺寸 |
| sid_beat、qacnt 全等 且 0x04C 有 invalid 位 | **词内容腐蚀**（拍到了但字节错） | ILA 逐字节对拍 |
| 全部相等且无 err | 消费侧（fetch/credit）——与 B1 无关的新病灶 | 另查 |

## 三、ILA 捕获请求（权威证据，同 loop_3/loop_23 玩法）

用 v16 现成 `dbg_smi_gif_wr` 探针（dbg_smi_gif_wr accept 行塌缩即拍流）：

1. 挑一个**最小的会挂的 case/stage**（desc 数越少越好，几十条级）；
2. `LLAMA2_IQ_BATCH=1` 跑 B1 链 flush，ILA 以写口首拍触发，抓整段 flush；
3. 同一 stage 再用 legacy pwrite 抓一段作对照；
4. 两份 csv 给我们——**逐拍 diff** 直接回答：丢没丢拍、撕裂/零拍形态是否出现 pwrite 流里没有的新变种。

## 四、当前假设排序（供分诊对照，不作结论）

- **H1 dispatcher 归并窗被链形态打破**（v16 窗只 3 格：cur/prev/prev_prev；若链使同块字节片段间隔超过 3 个不同块即丢词）：可疑度中——单 desc 内片段理论相邻，但升宽器在描述符边界的部分冲刷时机是黑盒，**等 ILA 拍形态证实/证伪**；
- **H2 织物域静默丢拍**（密集链下 32b xbar/升宽器丢 beat）：可疑度中——sid_beat 一读便知；
- **H3 密集流下 CSR 交错/响应侧新坑**：可疑度低（wrapper 账已证 intact），但 0x028 会兜底；
- **H4 排序问题**（launch CSR 超过链尾拍）：可疑度低——ioctl 完成中断以 B 响应为准，链尾先于 launch。

## 五、B2 结构性退路的定位（更新）

B1 的卖点是"零 RTL"；若分诊落在 H2（织物丢拍）则 **B1 路线在驱动层也可能无药**（丢拍在 XDMA/织物黑盒内），B2（一次连续大写到 HBM + RTL 装载器分发）就**从备选变成正解**——它把"逐拍散写"彻底换成"一次大块写 + 片内分发"，天然绕开一切链/撕裂/窗口问题。若分诊落在 H1，RTL 加深归并窗即可救回 B1。**先分诊，再定路线，不预设。**

**host 一句话**：挂死现场别急着复位——读 0x028/0x04C + 0x02C sid_beat + 0x040-0x094 qacnt 三组数（对照同 stage pwrite run），再捕一段小规模链 flush 的 gif_wr ILA 和 pwrite 对照段；判决矩阵在 §二，四象限直接指向"织物丢拍 / 归并窗逐出 / 内容腐蚀 / 消费侧"四个不同的家。
