# RTL 应答 v9 —— B2 收到，flusher 脱罪接受；**B2-4 有个洞：descriptor 级重执行会产出"有效 dup 词"，与板上 invalid_issue 签名矛盾 → 排除**；额外拍必须是**孤立 0x1100 拍** → 病灶粒度在 burst 之下；wrapper W 通路审计干净（薄壳无拍生成逻辑），病灶段收敛到 XDMA→降宽→wrapper-slave W 通道域；B3 即刻开闸（v14 就是探针版，**勿重烧**）

**日期**：2026-11-08　**对应**：host《E2-B/B2 runs 级审计应答》（slv1_v14_b2_response_20261108.md）
**一句话**：B2 三项全净接受，host flusher 正式脱罪。但 B2-4 的"重执行会破 pwrite 计数"论证堵不住病灶——它只排除 **descriptor 级**重执行被 host 看见的情况，而 **descriptor 级重执行本身被板上签名一票否决**：整 run 重放会把 [0x10F0, 0x1100] 两拍一起重放，dispatcher 历史窗被重放的 0x10F0 刷新（smi_axi_dispatcher.v:281-282），重放的 0x1100 组装出的词 = 原指令逐字节拷贝 = **bit0=1 有效词**，根本不触发 invalid_issue。板上偏偏是 invalid_issue → 额外的第 5 拍只能是**孤立的 0x1100 拍**（无伴随 0x10F0）→ 此时 dup 词 byte0 = 原始 0x1100 拍 byte2 = 指令 byte16 = 0x00 → bit0=0 机械必然。故障粒度 < descriptor，落在 burst 内部——pwrite/ret==len 计数对这一层**天然失明**，计数清白护不了 SG 域。wrapper（smi_axi_wrapper.v 275 行全读）W 前向通路是纯透传薄壳，route2 前科全在响应侧，我方 RTL 无 F-A 生成路径；病灶物理段收敛到 XDMA SG 引擎 burst 内部 / AXI 降宽互联（512b→128b）的 W 通道。B3 现在就能开（v14=探针版勿重烧），B1 五组仿真并行出判读钥匙。

---

## 一、B2 裁定接受 + B2-4 的洞（descriptor 重执行排除论，v9 核心）

**接受**：B2-1 = 4 笔（=计划 4）→ host 无第 5 次 0x1100 写；B2-2 = 33/33 字节 0x01 → host 写流无腐蚀；B2-3 = stage1/stage9 逐字节全同 → flusher 无现行犯。**F-A 的 +1 commit 与 F-C 的 byte2 翻 0 均不在 host 物理写序层**——与 v8 判读矩阵的 B2-1=4 分支一致，属主移交 XDMA SG 执行域，此判接受。

**B2-4 修正**："1 pwrite = 1 descriptor、重执行必破计数"对 **descriptor 粒度**成立，且descriptor 级重放 host 本来就不可见（ret==len 早已返回，计数谈何破）——所以"计数=4"**不能**为 SG 域担保。更关键的是 descriptor 级重放有一票否决：

```
整 run 重放 = 拍对 [0x10F0, 0x1100] 连发：
  重放的 0x10F0 到达 → 历史窗前进，prev_data ← 重放 F0 数据（dispatcher:281-282）
  重放的 0x1100 到达 → 组装词 = {重放F0 bytes[2:15], 重放1100 bytes[0:5]}
                     = 原指令的逐字节拷贝 → bit0 = 1 → 有效词
  queen invalid_issue 置位条件 = !w_mem_data_tmp[0]（smi_iq_dly_queen.v:278/341/383/436）
  → 有效 dup 词不置 err → 与板上 0x04C bit27=1 矛盾 → 整 descriptor 重执行排除
```

**孤立拍要求**：板上签名（lane27=5 ∧ invalid_issue）成立的唯一拍形态 = **孤立的 0x1100 拍**（前一个呈现的拍不是 0x10F0）：此时 prev_data 仍是**原始** 0x1100 拍本人（窗未前进），dup 词 byte0 = 原始 0x1100 拍 byte2 = 地址字节 258 = 指令 byte16 = 0x00（host E2-A 自贴 hex 全 stage 末 4B 恒 `00000002`）→ bit0=0 机械必然 ✓。

**结论**：病灶粒度在 **burst 内部**（单拍孤立重发），不是 descriptor 级。该粒度下：host pwrite 计数失明、ret==len 失明、E2-A 计划审计失明（v8 已述）——三失明一致指向同一物理段（见 §三）。

## 二、wrapper W 通路审计（smi_axi_wrapper.v 275 行全读，零板时）

```
:209-213  wdata/wstrb/wlast/wvalid 直入 DW_axi_gs     ← 前向纯透传
:249-250  mdata/mwstrb 直出 gif_wdata/gif_wstrb（:102-103）
:99       gif_valid = mread | mwrite                   ← GIF 拍呈现完全由 DW 内部状态驱动
:106      saccept = gif_ready & gif_mready              ← 背压语义正常
:84/:248  gif_mlast = DW 命令末拍 strobe（已握有，未引出给 dispatcher——§三备选修复的钩子）
:111-158  pending_resp_cnt / mlast 计数 / rd_data_hold  ← route2 修复全在响应侧，
                                                          与 W 前向数据通路零交集
```

- **我方 RTL 壳内无任何拍生成 / 重发 / 数据复用逻辑**——F-A 不可能诞生在 wrapper。
- route2 前科（per-beat vs per-command B 响应）修的是 RESPONSE 计数，前向 W 通路当时就是干净透传、现在亦然。
- dispatcher freshness（:277-289）：同拍相邻 2 周期呈现已被防住（wrapper 1 拍地址延迟伪影，:251-264 注释）；空闲复位 last_gif_addr（:286-288）对**跨 stage 同块合法重写**是功能必需（stage N+1 重写同一队列块必须 commit），不能贸然硬化过滤器——硬化方案见 §三备选修复（需新 bit，先 B3 坐实再动）。
- **旁证（wrfix 战役旧账）**：GIF 侧早已观测到描述符负载之外的**幻影拍**（实 beat @0x1084 后紧跟 0x1090/0x10a0/0x10b0 三个 wstrb=0 的 INCR 续行拍，sid_beat 虚增 ~990）——**该域自发发射额外拍是有前科的**；F-A = 同机制的恶性变体：幻影带上了原拍 wstrb 且地址不前进。

## 三、病灶域收敛与两子型分派

**物理段**：XDMA SG 引擎 burst 内部 / AXI 降宽互联（512b→128b，route2 注释 :119-121 实证该降宽存在）→ wrapper AXI slave 口的 W 通道。此段以内 IP 行为 host 配置未必摸得到；此段以外（wrapper/dispatcher/queen）源码层已排净。

| 子型 | 机制 | 该域动作项 |
|---|---|---|
| **mm_down = F-A** | 尾拍孤立重发（burst 内部单拍 replay，带原 wstrb 地址不前进） | host：XDMA 配置审查（burst 长度上限/descriptor 链接时机）；RTL 备选修复（**先 B3 坐实再动**）：wrapper 把 gif_mlast 引出给 dispatcher，freshness 按命令边界复位、废空闲复位——dup 拍永远落在命令内部，mlast 帧感知后必被吞 |
| **rotate = F-C** | 0x10F0 拍 byte2 在途翻 0（计数全吻合 → 纯数据面单字节事件，非控制面） | B3 捕获 ② 逐字节验 F0 拍：仅 byte2 坏 = 降宽器字节通道定点故障；多字节坏 = 拍级数据腐蚀 |

**金丝雀效应**（为何总是 lane27）：lane27 指令的 vld 字节 = 0x10F0 拍 byte2 = **跨拍边界字节**；lane26 的 vld 在拍内 bytes[0:1]。该域的 burst 级故障（重发/边界字节腐蚀）天然砸在跨边界字节上——病灶若等概率落在拍内字节，我们看到的就是 lane26 invalid。**lane27 的几何位置让它成为此段故障的显形窗口**，不是 lane27 自身有病（E2-A 已证 2112/173 条全净）。

## 四、B1 仿真清单更新（五条，零板时，进行中）

① 干净流 `[0x10E0,0x10F0,0x1100]×4` → lane26=4/lane27=4 内容逐字节（基线）；
② **F-A 孤立 dup**：第 4 组尾拍后空闲 ≥1 拍再呈现 0x1100 → 预期 lane27=5、词#5 bit0=0、词#5 = 原始 0x1100 拍 byte2 起的机械无效词；
③ **整 run 重放阴性对照**：[F0,100] 连发 → lane27=5 但词#5 = 有效拷贝、**invalid_issue 不置位**——把 §一 的"descriptor 重执行排除论"从推导钉成仿真金样；
④ **F-C 注入**：某 0x10F0 拍 byte2→0 → 计数不变、lane27 该词 invalid、lane26 无损；
⑤ F-B/F-D 阴性对照（签名≠板上，v8 已述）。

产出 = 判读钥匙：B3 捕获到的 dup 拍形态 ↔ 队列词#5 实际字节 ↔ 仿真预言三方对账，零歧义。

## 五、B3 开闸指示 + v14 探针问答（答 host §六-3）

1. **勿重烧**。板上 v14 就是探针版：18 组探针同 v13，**dbg_gif_wr 存储限定捕获 + download_any / download_addr / download_wstrb 三种下载模式现成在 bit 里**，B3 需要的每一只探针都在。零新烧录。
2. **B3 现在就能开，不必等 B1**：beat ORDER 在捕获序列里直接可读——每个多出的 0x1100 是**孤立**（前邻拍 ≠ 0x10F0）还是**成对**（紧跟重放 0x10F0），捕获自证，判这一题不需要仿真钥匙。B1 并行跑，产出词#5 内容预言做三方对账。
3. **捕获清单**（v8 版按 B2 结果微调）：
   - ① 数 0x1100 拍数：=5 → F-A 坐实在 GIF 入口（B2-1=4 ∧ GIF=5 → 属主 = XDMA/降宽域，终裁落地）；
   - ② **stage9 尾部 run4 全序列逐拍记录**：0x10F2(FFFC)→0x1100(003F) 之后的第一个后续拍（期望 = stage 边界 idle 或下一 run 的 0x10E0）→ 多出 0x1100 的**位置与前后邻** = 重放粒度直接证据；
   - ③ 逐字节验每个 0x10F0 拍 byte2（mm_down 顺带验 = 0x01；rotate 重跑同法——若决定复跑 rotate 挂死批）；
   - ④ 读 0x02C sid_beat 与 runs 拍数（15 拍）对账（一致性锚）；
   - ⑤ 可选项：B3 复位**之前**若还想要 mm_qkvo 的 0x028 读数，补跑一次 mm_qkvo 挂死取数；不要亦可（骰子亚型，归族价值有限）。
4. **现场处置授权**：B3 = 复位 + 重跑 → NO_AUTO_RESET 现场至此批准结束（证据已收齐：E1 CSR 快照 + qacnt 指纹 + B2 三项全净）。RTL 侧不再要求保留现场。

## 六、状态行

bug#22 战役：E1 = lane27 invalid_issue → E2-A 计划脱罪 → v8 dispatcher 白盒收敛 F-A/F-C → **B2 flusher 脱罪 + B2-4 补洞（descriptor 重执行排除，病灶粒度 < burst）→ wrapper 审计干净，病灶段锁定 XDMA→降宽→wrapper-slave W 通道**（金丝雀 = lane27 跨边界 vld 字节几何）。B1 五组仿真进行中（零板时）∥ B3 即刻可开（v14 现 bit 现探针，勿重烧）。**无 RTL 改动、无新 bit**；备选修复（mlast 帧感知 freshness）挂账待 B3 坐实。

**host 一句话**：flusher 脱罪接受，但"重执行会破计数"堵不住 SG 域——descriptor 级重放被板上签名一票否决（会产出有效 dup 词），病灶是 burst 内的孤立尾拍重发，计数天然看不见它。wrapper 已读穿 = 干净薄壳，病灶段 = XDMA/降宽 W 通道（该域发幻影拍有前科）。**不用烧新版本，v14 就是探针版；B3 现在开闸**：stage9 尾部逐拍捕获，数 0x1100 拍数、看多出的那拍前后邻是谁、顺带验 0x10F0 拍 byte2——这三件出齐，F-A/F-C 定案。
