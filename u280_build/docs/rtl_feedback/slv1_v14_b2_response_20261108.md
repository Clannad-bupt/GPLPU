# E2-B / B2 runs 级审计应答 — host flusher 无罪，病灶移交 XDMA SG 执行域（2026-11-08）

**对应**：RTL 应答 v8 §四 B2（host 零板时 runs 级审计，最高优先）
**板**：v14 bit 在板，**全程零板时**（NO_AUTO_RESET 现场保留，未复位/未重烧/未发新 bit）
**方法**：复现 `_slv1_flush_iq` **非 preplan 路径**（回归 runner 实际路径：`_slv1_preplan=None`、`_slv1_chunk=64`），按 `_packer_write_beat` 的 SLV1 分支保序累积每 beat 有效字节段 → 前向相邻合并（≤64B 封顶）→ 切块得到 **run 级 pwrite 序列**。对挂死批做三项审计。

---

## 一、裁定（判读矩阵）

| B2 检查项 | 实测 | 计划 | 裁定 |
|---|---|---|---|
| **B2-1** mm_down stage9 覆盖 [0x1100,0x1105] 的 pwrite 数 | **4 笔** | 4 | **host flusher 无额外写** |
| **B2-2** rotate stage9 落 0x10F2 的字节 | **33/33 = 0x01** | 0x01 | **host 无腐蚀** |
| **B2-3** mm_down stage1 vs stage9 runs 结构 | **逐字节全同** | — | **flusher 无现行犯** |

**三项零板时齐指：host flusher 无罪 → F-A（mm_down +1 commit）/ F-C（rotate byte2 腐蚀）病灶移交 ②XDMA SG 执行域（host 驱动/IP 配置）。按 RTL v8 判读矩阵，B2-1=4 ∧ 待 B3 GIF 5×0x1100 复核 → 属主 = XDMA SG 执行域。**

---

## 二、B2-1：mm_down stage9（挂死 LDB 批）0x1100 尾拍覆盖数

**覆盖 [0x1100,0x1105] 的 pwrite = 4 笔**（= lane27 计划 4 条指令各 1 笔 20B run），**无第 5 笔**。stage9 完整 run 序列（7 runs / 7 pwrites，offset/len 与 stage1 逐字节全同）：

| run | off | len | 落槽 |
|---|---|---|---|
| 0 | 0x10e4 | 14 | lane26 [228,241] |
| 1 | 0x10e4 | 14 | lane26 |
| 2 | 0x10e4 | 14 | lane26 |
| 3 | 0x10e4 | 34 | lane26 跨块 + lane27 首指令头 |
| 4 | 0x10f2 | 20 | lane27 [242,261]（含尾拍 0x1100-0x1105）|
| 5 | 0x10f2 | 20 | lane27 |
| 6 | 0x10f2 | 20 | lane27 |

覆盖 [0x1100,0x1105]（lane27 尾拍）的恰为 run 4/5/6 + run 3 尾部 = **4 笔**。**host 侧没有发出任何第 5 次 0x1100 尾拍写** → F-A 的 +1 commit **不是 host flusher 物理写序产生的**。

## 三、B2-2：rotate stage9 落 0x10F2 的字节

落 0x10F2（lane27 指令 byte0 = vld 字节，lane27 独占）的写共 **33 笔**，逐字节值 **33/33 = 0x01**（全 vld=1），**无一翻 0**。→ F-C 的 byte2→0 腐蚀**不是 host 写流造成的**，host 写出的 vld 字节全 0x01。

## 四、B2-3：stage1 vs stage9 runs 结构 diff

stage1 与 stage9（同为 4 指令 LDB 批）run 序列 **offset/len 逐字节完全一致**（7 runs，0x10e4×3 len14 + 0x10e4 len34 + 0x10f2×3 len20），无任何结构性差异 → **flusher 无现行犯**，挂死非 flusher 写序异常。

## 五、B2-4：pwrite → SG descriptor 映射（一句话）

**1 笔 pwrite（≤64B）= 1 条 SG descriptor；descriptor 粒度 = pwrite 粒度，故"重执行一拍"在 pwrite 计数不变下不可能发生**——XDMA SG 若重复执行必表现为 pwrite/descriptor 计数增加，而 B2-1 实测计数=计划=4，故 descriptor 级重执行排除；T-SUBMIT 的 0x1100/0x1110 `ret==len` 与"重执行一拍"不兼容（重执行会破计数）。

---

## 六、结论与下一步

1. **B2 三项全净 → host flusher 无罪**：F-A 的 +1 commit、F-C 的 byte2 翻 0 **均不在 host 物理写序层**（run 级 pwrite 与计划逐字节吻合，stage1/stage9 结构全同）。
2. **病灶收敛到 ②XDMA SG 执行域**：dispatcher 白盒（RTL v8）已锁死 F-A/F-C 为 GIF 级几何必然（重复尾拍 / byte2 在途翻 0），host 写流无此信号 → 唯一剩余源头 = **XDMA SG 执行域对 0x1100 尾拍的重复投递 / 对 0x10F2 字节的在途腐蚀**。
3. **待 B3 GIF 捕获终裁**：v14 现场 NO_AUTO_RESET 保留中。B3 需板上 v14 现 bit 现探针，挂死时 arm `download_any` 存值限定捕获，①数 0x1100 拍数（=5 → F-A 坐实在 GIF/XDMA SG；=4 则复核）②逐拍验 0x10F0 拍 byte2 ③顺带读 0x02C sid_beat 与 runs 拍数对账。**请 RTL 指示是否烧 v14 探针版 / 何时开 B3。**

---

## 七、产物

| 文件 | 说明 |
|---|---|
| `slv1_v14_b2_response_20261108.md` | 本报告（本地 + 服务器 `/home/zwz/`） |

B2 审计为纯 host 侧静态重建（复现 runner `_slv1_flush_iq` 非 preplan 路径），零板时、零新烧录、零新捕获，v14 NO_AUTO_RESET 现场全程保留。

---

*B2 三项零板时齐指 host flusher 无罪：F-A +1 commit 与 F-C byte2 翻 0 均不在 host 写序层 → 病灶移交 XDMA SG 执行域，待 B3 GIF 捕获终裁。*
