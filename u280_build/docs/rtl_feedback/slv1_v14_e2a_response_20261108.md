# E2-A 计划审计应答 — host 计划全净，判 host 计划生成器无罪（2026-11-08）

**对应**：RTL 应答 v7 §E2-A（零板时计划审计，最高优先）
**板**：v14 bit 在板，**全程零板时**（未复位/未重烧/未发新 bit，NO_AUTO_RESET 现场保留）
**方法**：mock 后端 `store_case` 静态重建下载字节流，**按指令级**（`iqfile.instructions` 逐条）审计 lane27 指令槽窗 **[242,261]**（20B）与 lane26 对照窗 **[228,241]**（14B），逐词查 bit0（vld）+ 全零检测 + 条数对账。

---

## 一、裁定（判读矩阵）

| E2-A 检查项 | mm_down | rotate_half | 裁定 |
|---|---|---|---|
| lane27 词流含全零词 / bit0=0 词（padding、run-merge 残留） | **0 / 173** | **0 / 2112** | **host 计划生成器无罪** |
| 条数对账：挂死批 lane27 计划条数 vs qacnt | 计划 **4** vs qacnt **5** → **+1** | 计划 **33** vs qacnt **33** → **吻合** | 见 §三 |

**裁定：E2-A 两 case 计划词流全净 → 根因不在 host 计划生成器（BAD-A 镜像布局 / BAD-C 写序送垃圾同族在计划层排除）→ 按 RTL v7 流程转 E2-B（交付通路腐蚀排查，sim-first）。**

---

## 二、lane27 词流逐词审计（核心证据）

### 2.1 mm_down（decode_matmul_nt_w4f16_down）

- **lane27 指令总数 = 173 条**，分布 44 个 LDB 批 stage = {0,1,3,5,...,85}（偶=LDB 批 mask=0xc000000，奇=compute 批无 lane27）。
- **每 LDB 批 lane27 计划条数 = 4 条**（stage0 为 1 条，stage1 起每批 4 条）。
- **173/173 条 bit0 = 1（vld 全置位），0 条全零、0 条 bit0=0。**
- 早期 stage lane27 槽窗原始字节（20B little-endian）逐字节非零，bit0=1：

| stage | lane27 [242,261] 原始字节（hex） | bit0 |
|---|---|---|
| 0 | `011e000000080000100000000e00400000000002` | 1 |
| 1 | `011e000000040000100000000e00400000000002` | 1 |
| 3 | `011e200000040000100000200e00400000000002` | 1 |
| 5 | `011e400000040000100000400e00400000000002` | 1 |
| 7 | `011e600000040000100000600e00400000000002` | 1 |
| 9 | `011e800000040000100000800e00400000000002` | 1 |

- lane26 对照窗 [228,241]（14B）同 stage 原始字节同样 bit0=1、无零词（stage0/1/9 实测）：

| stage | lane26 [228,241] 原始字节（hex） | bit0 |
|---|---|---|
| 0 | `01e0100f02003800040000000002` | 1 |
| 1 | `01a0100f02003800040000000002` | 1 |
| 9 | `01a0100f02003a00040000000002` | 1 |

### 2.2 prefill_rotate_half

- **lane27 指令总数 = 2112 条**（64 个 LDB 批 × 33 条/批），分布 stage = {0,3,6,...,189}（每 3 stage 一个 LDB 批，192 stage 总）。
- **每 LDB 批 lane27 计划条数 = 33 条**（lane26 = 34 条/批，两通道**非 1:1 配对**，见 §3.4）。
- **2112/2112 条 bit0 = 1，0 条全零、0 条 bit0=0。**

---

## 三、条数对账 + qacnt 指纹（核心结论）

### 3.1 挂死时 qacnt 0x070 解码（lanes 24-27，7bit/通道）

| case | 0x070 原始 | lane24 | lane25 | lane26 | lane27 | INT (hw/sw) |
|---|---|---|---|---|---|---|
| **mm_down** | 0x00a10000 | 0 | 0 | **4** | **5** | 0x00090a01 → hw=0x0a(10) sw=0x09(9) |
| **prefill_rotate_half** | 0x04288000 | 0 | 0 | **34** | **33** | 0x00090a01 → hw=0x0a(10) sw=0x09(9) |
| mm_qkvo（逃脱） | 0x00000000 | 0 | 0 | 0 | 0 | 0x00232300 → hw=sw=0x23(35) |

### 3.2 INT 字段解码（`[0]=intr [1]=err [15:8]=hw_intid [23:16]=sw_intid`）

- **mm_down / rotate_half 挂死**：逐位相同 `intr=1, err=0, hw=10, sw=9` → **hw=sw+1**（10 事件已发、9 消费、1 在途未 ack）。
- **err=0**（bit1 未置位）——挂死 INT **不带 err 标志**；err 证据在 **0x028=0x00000008(bit3=err_ldbaxi)** 与 **0x04c=0x08000000(bit27=lane27 invalid_issue)**。

### 3.3 qacnt = 当前挂死批的 commit 计数（rotate 实证）

rotate_half 挂死批 qacnt lane26=34 / lane27=33 **与该批计划条数逐位吻合**（rotate 每 LDB 批计划 lane26=34 / lane27=33）。→ **qacnt 是当前批（per-batch）的入队 commit 计数，批次完成后由 `axi_addr_clr` 清零**（§8.2），非全局累计。

### 3.4 两 case 对账结论（一个 +1、一个吻合）

| | mm_down（挂死 LDB 批） | rotate_half（挂死 LDB 批） |
|---|---|---|
| lane26 计划 / qacnt | 4 / **4** ✓ | 34 / **34** ✓ |
| lane27 计划 / qacnt | 4 / **5** ✗ **+1** | 33 / **33** ✓ |
| 判定 | **lane27 多 commit 一拍** | **条数吻合，无多 commit** |

**mm_down**：lane26 计划 4 = qacnt 4（正常）；**lane27 计划 4、qacnt 却 5 → 多 commit 了一拍**。这正是 RTL v7 预判的分支——*"若计划只有 4 条而 queen 消费了 5 条 → 交付通路多写一拍（BAD-C 型双 commit 回潮），转 E2-B"*。多的那一拍 commit 进 lane27 队列的是一条**计划外的 vld=0 词**（计划 173 条全 bit0=1，§二），引擎 cru[0]=0 永不完成 → 下游饿死 → 挂死。

**rotate_half**：条数完全吻合（34/33 = 计划 34/33），**无多 commit**。但计划 2112 条全 bit0=1、硬件仍报 lane27 invalid_issue → **坏词不是多出来的，而是某条已交付词的 bit0 在 SGDMA 写通路上被翻转成 0**（内容腐蚀，非计数错乱）——同样落在交付通路，与 mm_down 的"多 commit"是**同族不同子型**。

**两 case 共同点**：计划词流干净、病灶都在 **lane27（LDB-AXI）**、err 签名同为 `0x028=bit3 / 0x04c=bit27`。差异仅在 lane27 多 commit（mm_down）vs 内容腐蚀（rotate_half）。

---

## 四、事件→stage 映射（E2-C 顺带，host 侧推断）

`launch_case` 为 **per-stage 单批**：每 stage = 写 beats → START → 等 DONE → 下一 stage，**1 stage = 1 batch_done 事件**。

挂死 hw=10/sw=9（hw=sw+1）：10 事件已发、9 已消费、1 在途。**精确的 sid↔intid 归属（hw_intid 是"最近完成批"还是"当前在途批"）host 侧无法完全锁定**——若 hw_intid=最近完成批则挂死在其后一个 LDB 批（lane27 在场，自洽）；若=当前在途批则挂死批的 lane 归属需 RTL 按 §7.6.3 eid/sid 语义裁定。**此为 E2-C 待 RTL 确认项**，但不影响 E2-A 裁定（计划全净）与条数对账（qacnt=当前批 commit 计数已由 rotate 吻合实证）。

mm_qkvo 挂死次 0x028 读数（E2-C 第二项）需板侧再捕获，**当前 v14 现场为 NO_AUTO_RESET 保留态，未动**；待 RTL 指示是否在新烧/新捕时一并取。

---

## 五、结论与下一步

1. **E2-A 裁定：host 计划生成器无罪**。mm_down 173 条 + rotate_half 2112 条 lane27 指令**全 bit0=1**、无全零词、无 run-merge 残留半词、无 padding 坏词；lane26 对照窗同样全净。**BAD-A / BAD-C 同族在计划层排除。**
2. **转 E2-B**：lane27 队列里的 vld=0 坏词（mm_down 多 commit 一拍 / rotate_half 内容腐蚀）**只能来自交付通路**——SGDMA 写通路 / dispatcher 槽位字节寻址 / "携槽尾块即 commit"触发逻辑。按 RTL v7，E2-B **sim-first** 排查。
3. **qacnt 语义已部分锁定**：= 当前批 commit 计数（rotate 34/33 吻合实证）。mm_down 的 lane27=5 vs 计划 4 是 **+1 多 commit**，非语义歧义。

---

## 六、产物

| 文件 | 说明 |
|---|---|
| `/home/zwz/_e1_mm_down_csr.json` | mm_down 挂死现场 CSR（E1） |
| `/home/zwz/_e1_rotate_csr.json` | prefill_rotate_half 挂死现场 CSR（E1） |
| `/home/zwz/_e1_mm_qkvo_escape.json` | mm_qkvo 逃脱 CSR（E1） |

E2-A 审计为纯 host 侧 `store_case` 静态重建（mock 后端），零板时、零新烧录、零新捕获，v14 NO_AUTO_RESET 现场全程保留。

---

*E2-A 一次审计定阵营：计划全净 → host 计划生成器脱罪 → 病灶移交交付通路（E2-B）。mm_down lane27 计划 4/qacnt 5 多一拍、rotate_half 33/33 吻合但内容腐蚀，同族两子型。*
