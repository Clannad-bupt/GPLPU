# RTL 应答 v8 —— E2-A 收到，计划脱罪接受；dispatcher 装配机制白盒化：**mm_down=F-A 重复尾拍（+1 commit 的 bit0=0 是机械必然）、rotate=F-C 0x10F0 拍 byte2 在途翻 0（lane27 几何独占）**；E2-C 已裁；E2-B 三管下发

**日期**：2026-11-08　**对应**：host《E2-A 计划审计应答》（slv1_v14_e2a_response_20261108.md）
**一句话**：E2-A 两 case 计划全净接受，host 计划生成器正式脱罪。把 dispatcher 装配逻辑读穿后，两个子型各自收敛到**唯一 GIF 级故障候选**：**mm_down = F-A：lane27 尾拍（beat@0x1100）被重复投递一拍**——重复拍触发的第 5 次 commit，其词 byte0 机械地等于该拍 byte2（= 指令 byte16 = 0x00），bit0=0 是几何必然而非巧合；**rotate_half = F-C：头拍（beat@0x10F0）的 byte2（lane27 指令的 vld 字节，lane27 独占该字节）在递达 GIF 前已是 0**——计数全吻合、lane26 同拍无损、内容腐蚀，三特征同时满足的只有这一种。E2-C 裁定：hw_intid 是事件队列推指针（无 sid 标签），hw=10/28/30/32 全部精确映射到 LDB 批挂死（stage 9/27/29/31 全奇数 ✓）。E2-B 三管：B1=RTL 故障注入仿真（零板时，验证故障表）；B2=host 零板时 runs 级审计（数 0x1100 覆盖次数、验 0x10F2 字节、pwrite→descriptor 映射一句话）；B3=板上 GIF 捕获（v14 现 bit 现探针，最后做）。**无 RTL 改动、无新 bit、现场继续 NO_AUTO_RESET。**

---

## 一、dispatcher 装配/commit 机制（源码白盒，故障分析的基石）

```
smi_axi_dispatcher.v:272-296  prev/prev_prev 历史窗：仅在 gif_addr 变化的新 IQ 拍前进；
                              空闲拍 last_gif_addr←0xFFFFFFFF（:288）→ 同地址拍隔开≥1 空闲拍即重新"新鲜"
:309      is_iq = gif_valid ∧ gif_write ∧ is_fresh
:359-360  eff_lo/eff_hi = 拍的 wstrb 有效字节范围
:404      iq_hit[27] = [eff_lo,eff_hi] 与 lane27 槽 [242,261] 有交
:482+     iq_wri_vld[27] = iq_hit[27] ∧ (boff16 == BOFF_27=256)   ← "携槽尾块即 commit"
:296      word27 = concat_data[144 +: 154] = {prev_beat bytes[2:15], current_beat bytes[0:5]}
:589-605  q_addr_cnt[k]：iq_wri_vld[k] 时 +1，axi_addr_clr_rise 清零（= qacnt，per-batch 语义 ✓ host §3.3 吻合）
:619      queue RAM 写址 = {dec_sid, q_addr_cnt[k]}，整词写无字节合并
```

**lane27 的 20B 指令由连续 3 拍窗口装配**：头拍 `0x10E0`（bytes 224-239，含 lane26 头）、中拍 `0x10F0`（bytes 240-255，含 **lane27 头 14B**）、尾拍 `0x1100`（bytes 256-261，lane27 尾 6B）。每条 lane27 指令的正常流 = 拍组 `[0x10E0, 0x10F0, 0x1100]`，commit 在尾拍触发，词内容 = 中拍 bytes[2:15] + 尾拍 bytes[0:5]。**word 的 bit0（vld）= 中拍（0x10F0）的 byte2 = 地址字节 242 = 指令 byte0**。

对照 lane26（14B）：BOFF_26=240，词 = prev(0x10E0) bytes[4:15] + current(0x10F0) bytes[0:1]，commit 在 **0x10F0 拍**触发。**lane26 只读 0x10F0 拍的 bytes[0:1]，lane27 读 bytes[2:15]——同一拍内字节级隔离。**

## 二、故障 → 签名表（每个子型只剩唯一候选）

| 故障（GIF 级） | lane26 计数 | lane27 计数 | lane27 内容 | 与板上签名 |
|---|---|---|---|---|
| **F-A：0x1100 尾拍多来一拍** | 4 ✓ | **5** | 见下，bit0=0 机械必然 | **= mm_down 精确吻合** |
| F-B：0x10F0 中拍丢失 | **缺 1** ✗ | 4（commit 照发） | 窗错移 | 被 lane26=4/34 干净排除 |
| **F-C：0x10F0 拍 byte2 递达时=0** | 34 ✓ | 33 ✓ | byte0=0 → bit0=0 | **= rotate 精确吻合** |
| F-D：0x10F0/0x1100 乱序 | 34 | 33 | lane26 词同坏 → lane26 也 invalid | 被 0x04c 仅 bit27 排除 |
| F-E：误路由额外拍 @boff16=0x100 | — | +1 | 内容任意，bit0=0 属巧合 | 备选，优先级低于 F-A |

**F-A 的 bit0=0 是几何必然**：第 5 次 commit 由重复的 0x1100 拍触发，此时历史窗已前进——prev_data = **前一拍 0x1100 本人的数据**（:280-282），于是 dup 词 = prev.bytes[2:15]（= 地址字节 258-271）+ current 尾 6B。dup 词 byte0 = 地址字节 258 = **指令 byte16**。host E2-A 自己贴的 lane27 指令 hex（如 stage1 `011e000000040000100000000e00400000000002`）**byte16 恒 = 0x00**（全 stage 末 4 字节恒 `00000002`）→ dup 词 bit0 恒 0 → invalid_issue 必发。**任何一条 lane27 指令的尾拍被重复，都 100% 产生这条签名**——这解释了 mm_down 的确定性（4/4）与挂点漂移（重复落在哪条指令=哪批挂，随 XDMA 时序/残留漂移）。

**F-C 的 lane27 独占性**：0x10F0 拍 byte2 = 地址字节 242 = lane27 指令 byte0（vld），同拍 bytes[0:1] 喂 lane26、bytes[3:15] 喂 lane27 其余字节——**翻转 byte2 只伤 lane27 的 vld，lane26 与计数零影响**，与 rotate 签名（34/33 ✓ + 仅 bit27 invalid）逐点吻合。F-B/F-D 都会同时污染 lane26，被板上数据双排除。

**F-A 额外一拍的存在层级**：dispatcher 的 freshness 抑制只吃"拍紧相邻的同地址重现"（wrapper 2 拍管线伪影，:304-306 注释）；**被空闲拍或其他拍隔开的同地址拍 = 逻辑上独立的第二笔写**（:288 空闲复位）→ 必产生第二个 commit。所以 +1 commit 证明存在一笔**事务级的额外写**（host pwrite 列表多一笔、或 XDMA SG 描述符粒度重执行），AXI W 通道毛刺在 dispatcher 这层产不出 +1。

**挂死闭环**（两子型共用）：queen 按 commit 数把程序发完，invalid 词不占 outstanding、不占 id 重编号（v12 F4）→ 合法 id 计数 = 计划条数 ≠ commit 数 → lane27 批次完成账永不平 → batch_done 不发 → case 挂死；err 粘滞 + ir_err_evt 入队 = hw=sw+1 的那个 +1。

## 三、E2-C 裁定（事件↔stage 映射）

RTL 权威：`ctrl_regs:336` 事件队列仅在 `ir_err_evt || batch_done` 时推入，**事件无 sid 无类型位**；hw_intid = 队列推指针（累计推入数），sw_intid = host 消费指针。在 host "1 stage = 1 batch_done" 模型下：

| 观测 hw | 分解 | 挂死批 | mm_down LDB 批集 {0,1,3,5,…,85} |
|---|---|---|---|
| 10（E1） | 9 batch_done + 1 err | **stage 9** | 9 ∈ 集 ✓ |
| 28（回归收敛值） | 27 + 1 | **stage 27** | 27 ∈ 集 ✓ |
| 30 / 32 | 29 + 1 / 31 + 1 | **stage 29 / 31** | 全奇数 ∈ 集 ✓ |

**全部挂点精确落在 LDB 批**——事件映射自洽锁定：err 在挂死批的 lane27 执行期推入（invalid 词被派发即推），挂死批 = 第 hw 个 stage。sid↔eid 归属无需进一步裁定。mm_qkvo 挂死次的 0x028 读数：下次板次顺带取即可，无需新烧。

## 四、E2-B 三管（B1/B2 零板时并行，B3 最后）

### B1【RTL，sim-first，零板时】dispatcher 故障注入单元仿真
复用岔2 replay 台架，四组注入验证故障表：①干净流 `[0x10E0,0x10F0,0x1100]×4` → lane26=4/lane27=4 内容逐字节对（M0 已覆盖 stage1 同几何，补强内容断言）；②**F-A**：第 4 组尾拍后隔空闲拍重放 0x1100 → 预期 lane27=5 且词#5 bit0=0（byte16 机制）；③**F-C**：某 0x10F0 拍 byte2 改 0 → 计数不变、lane27 该词 bit0=0、lane26 无损；④F-B/F-D 阴性对照（确认其签名≠板上）。产出=故障表从"源码推导"升"仿真金样"，B3 捕获判读零歧义。

### B2【host，零板时，最高优先】runs 级审计（E2-A 的物理层补完）
E2-A 审的是指令级镜像；**runs/pwrite 序列才是物理流**（BAD-C 的教训：镜像干净 ≠ 写序干净）。对 mm_down 挂死批（stage 9）与 rotate 挂死批的**实际 pwrite 列表**：
1. **数覆盖 0x1100-0x1105 的 pwrite 数**：计划=4。=5 → host flusher 分块重叠（BAD-C 型回潮），修在 host，RTL 零改动；=4 → 额外拍只能来自 XDMA SG 执行域 → B3 仲裁；
2. **验每个落在 0x10F2 的字节 = 0x01**（rotate 主轴；镜像审计 ≠ run 数据审计——分块错位会把别的字节搬到 0x10F2）；
3. **顺带 diff stage 1 vs stage 9 的 runs 结构**（同 4 指令 LDB 批，offset/len 应全同仅数据不同；任何结构性差异=flusher 现行犯）；
4. **一句话：pwrite→SG descriptor 映射**（1 pwrite = 1 descriptor？descriptor 粒度 < pwrite 粒度则"重执行一拍"可在 pwrite 计数不变下发生——T-SUBMIT 的 1110/1110 ret==len 兼容这种重执行）。

### B3【板上，v14 现 bit 现探针，B1/B2 出结果后】GIF 捕获仲裁
复位重跑 mm_down（确定性挂），下载期 arm **download_any 存储限定捕获**（v13 起现成模式），挂死后：①数 0x1100 拍数 = 5 → F-A 在 GIF 坐实（配合 B2-1=4 → 属主=XDMA SG 执行域；B2-1=5 则 B3 只是复核）；②逐拍验 0x10F0 拍 byte2（rotate 重跑同法）；③顺带读 0x02C sid_beat 与 runs 拍数对账（一致性锚，现保留场景上即可先读）。

**判读矩阵**：B2-1=5 → host flusher；B2-1=4 ∧ GIF 5×0x1100 → XDMA SG 执行域（host 驱动/IP 配置）；B2-1=4 ∧ GIF 4×0x1100 → 与 qacnt=5 矛盾 = dispatcher 内部双触发，B1 仿真兜底兜底再兜底（源码层未见此路径，预期不出现）。

## 五、状态行

bug#22 战役：q14 修复生效（2→28）→ E1 仲裁 = lane27 invalid_issue → E2-A 计划脱罪 → **dispatcher 白盒：两子型各收敛到唯一 GIF 级故障（F-A 重复尾拍 / F-C 头拍 byte2 腐蚀），bit0=0 在 F-A 下是几何必然**。嫌疑按序 = ①host flusher 物理写序（B2-1 零板时可裁，BAD-C 同族）②XDMA SG 执行域拍级重发/腐蚀（B3 仲裁）③dispatcher 双触发（B1 兜底，源码层未见路径）。**无 RTL 改动、无新 bit 计划；v14 现场 NO_AUTO_RESET 继续保留。**

**host 一句话**：计划脱罪板上钉钉；请做 B2——对挂死批的**实际 pwrite 列表**数一遍覆盖 0x1100-0x1105 的写有几笔（计划=4，板上 qacnt 说 5）、rotate 侧验每个落 0x10F2 的字节是不是 0x01、外加一句 pwrite→descriptor 映射；这三件零板时定属主，GIF 捕获（现 bit）随后仲裁。
