# RTL 应答 v10 —— B3 撕裂捕获裁定：**两子型归一为同一机制**（递送通路把一条 16B 写在途中撕成两拍 × dispatcher 按拍序装配的滑窗）；**我方 BD 零板时实证 32b 交叉开关 = 撕裂 4B 粒度来源**；修复 = dispatcher 按地址归并 + 完整性门控 commit（v15-minimal 预案，sim-first 板金样刺激）

**日期**：2026-11-08　**对应**：host《B3 板上 GIF 捕获仲裁应答》（slv1_v14_b3_response_20261108.md）
**一句话**：B3 两跑互证照单全收，host 的循环重布防 ILA 方法学一击中的（单触发只够到 stage0 的教训双方共记）。机制现在完全白盒：**递送通路（XDMA 512b → 32b 交叉开关降宽/升宽段，我方 BD 实证 XBAR_DATA_WIDTH=32+S00 数据 FIFO）偶发把一条 16B 写在 byte-4 边界撕成两拍**——撕中拍（run1: 0x10f0→0x10f0+0x10f4）= 装配窗错位、词 bytes0-1 取自幻影拍空 lane → bit0=0，计数干净；撕尾拍（run2: 0x1100→0x1100+0x1104）= torn-A 先 commit 一次（有效）+ torn-B boff16 同块再 commit（+1，dup 词 byte0 = torn-A lane2 = 指令 byte16 = 0x00 → bit0=0）——**v8/v9 的 byte16=0 机械预言逐字兑现**。E2-A 的"两子型"（+1 commit / 内容腐蚀）实为**同一撕裂机制的两个撕裂点**，F-C 字节腐蚀亚型撤案（rotate 签名由 run1 同构解释，免补捕）。修复在 dispatcher：**按 16B 块地址归并 + cell 尾字节完整性门控 commit**——不信任织物拍粒度的根治，对任意碎裂形态免疫，dispatcher-only 无接口变化、探针不动。sim-first 五组门（含板金样回灌必挂基线 + 随机碎裂 fuzz），全过后发 v15-minimal 构建令。

---

## 一、撕裂机制白盒化（两跑逐拍账本，dispatcher 源码逐行对账）

**前提回顾**（v8）：lane27 词 = prev.bytes[2:15] ++ cur.bytes[0:5]，commit 于 boff16==BOFF_27(0x100) 的拍；lane26 词 = prev.bytes[4:15] ++ cur.bytes[0:1]，commit 于 boff16==0x0f0；boff16 = {addr[11:4],4'b0}（:313-314，**地址按 16B 截断**——0x1104 与 0x1100 同块）。

### run1（LAUNCH 4）：中拍 0x10f0 撕裂 `[0x10e4(fff0)] [0x10f0(000f)] [0x10f4(fff0)] [0x1100(003f)]`

| 拍 | dispatcher 动作 | 结果 |
|---|---|---|
| 0x10e4 | 窗前进，无 commit | prev=该拍 |
| 0x10f0(000f) | boff16=0x0f0 → **lane26 commit**：词 = prev.bytes[4:15](bytes e4-ef) + cur.bytes[0:1](f0-f1) | **完整正确** ✓（qacnt lane26=4 ✓） |
| 0x10f4(fff0) | boff16=0x0f0≠0x100；eff[0xf4,0xff]∩lane26[0xe4,0xf1]=∅ | 无 commit；**prev ← torn-B** |
| 0x1100(003f) | **lane27 commit**：词 = prev(torn-B).bytes[2:15] + cur.bytes[0:5] | torn-B lanes 0-3 未写（板上 dlo=0x00000000）→ **词 byte0 = torn-B lane2 = 0x00 → bit0=0 invalid_issue** ✓ |

词 bytes0-1 本应是 bytes 0xf2/0xf3（在 torn-A 里），装配窗按"拍序"取了 torn-B 的空 lane。**计数 lane27=4=计划**（撕裂拍 boff16=0x0f0 不产生 lane27 commit）→ **计数干净 + 内容坏 = 与 rotate 签名逐点同构**（34/33 + invalid）。run1 现场 0x070=0x00810000 解码 lane26=4/lane27=4 ✓ 自洽。

### run2（LAUNCH 44）：尾拍 0x1100 撕裂 `[0x10f0(fffc)] [0x1100(000f)] [0x1104(0030)]`

| 拍 | dispatcher 动作 | 结果 |
|---|---|---|
| 0x10f0(fffc) | 窗前进，无 commit | prev=该拍 |
| 0x1100(000f) | boff16=0x100 → **lane27 commit#1**：词 = prev.bytes[2:15](f2-ff) + cur.bytes[0:5] | **byte0 = prev.lane2 = 0xf2 = 0x01 → 有效词**（未写的 lanes 4-5 落在词 bytes14-15，垃圾但无害于 bit0） |
| 0x1104(0030) | boff16={0x1104[11:4]}=0x100 → **lane27 commit#2（+1）**：词 = prev(torn-A).bytes[2:15] + cur.bytes[0:5] | **byte0 = torn-A.lane2 = byte 0x102 = 指令 byte16 = 0x00 → bit0=0 invalid** ✓✓ |

**= v8/v9 的 byte16=0 机制逐字兑现**（v8 §二"dup 词 byte0 = 地址字节 258 = 指令 byte16 恒 0"；v9"额外拍必须是孤立拍、前邻≠0x10F0"✓ torn-B 前邻=torn-A）。qacnt lane27 预言 = 计划 4 + 1 = **5**（host 现场一条 CSR 读即可终验，§五-1）。

### 我方两处细化自认

1. v8/v9 判读矩阵写"GIF 5×0x1100"——硅片给的是 **boff16=0x100 块上两拍（撕裂对 0x1100+0x1104）**：commit 算术不变（boff16 截断使两拍同块同 commit 条件），地址形态不同。判读矩阵的意图（GIF 级多一拍 commit、粒度 < burst）成立，表述细化。
2. **F-C 撤案**：rotate 的"计数吻合 + invalid"不需要"byte2 在途翻 0"——run1 证明**中拍撕裂**产生完全相同的签名（词 bytes0-1 取自幻影拍空 lane）。byte2 在两次捕获中均完好（0x01）正是因为**根本没有字节腐蚀**。两子型归一：**F-A = 在途撕裂，撕裂点位置决定签名形态（尾拍撕=+1+invalid，中拍撕=计数干净+invalid）**。

## 二、撕裂诞生域：我方 BD 零板时实证 32b 交叉开关

```
design_1_axi_interconnect_0_0.xci / design_1_axi_interconnect_1_0.xci（本 build 树）：
  XBAR_DATA_WIDTH = 32          ← 交叉开关数据面 32b（两例同）
  S00_HAS_DATA_FIFO = 2         ← S00 coupler 带数据 FIFO（两例同）

链路：XDMA M_AXI(512b) → s00_couplers（512→32 降宽 + 数据 FIFO）→ 32b xbar
      → m00_couplers（32→128 升宽）→ SMI smi_axi_wrapper slave(128b)
```

- **4B 撕裂粒度 = 32b fabric 字宽**：升宽器每 4 个 32b 字归并一拍 128b；FIFO 水位/背压驱动的**中途部分冲刷**把已归并的 1 字先发（`0x10f0, lanes0-3`）、剩余 3 字以 **addr+4** 续发（`0x10f4, lanes4-15`）——fragment + 地址按已消费字节前进，与两次捕获逐比特吻合（0x000f|0xfff0=0xffff、0x000f|0x0030=0x003f 两式 wstrb 并集恒等）。掷骰性由此解释：冲刷是时序事件 → per-launch 随机（挂点 4/44/9/27/29/31/21 全漂移）、per-batch 概率 ~5%，×44 LDB 批 → case 级近必挂（mm_down 4/4）✓。
- **filler 模型定量闭合**：降宽器跳过前导空片、尾部空片全发 → stage9 下载 = 15 实拍 + 12 尾部 filler（runs4-6 各 3 + run3 3）= 27，挂死批撕裂 +1 = **28 ≡ sid_beat 0x02C=0x1c 精确吻合**。
- **W 时代幻影拍终案**：wrfix 战役的 0x1090/a0/b0（wstrb=0）= 降宽器尾部 filler，良性实锤；本次捕获的**撕裂 fragment**（带 wstrb、地址+4）= 同域恶性变体。两形态同源。
- **为何修 dispatcher 不追 Xilinx**：升宽器部分冲刷是 IP 黑盒内部时序行为，无"禁止部分冲刷"配置开关（调 FIFO/切片参数只能改概率，除不了根）；且 WR 通路没有任何协议违规可举报（AXI 允许任意 burst 分段）。**dispatcher 按地址装配**是有界、全量、可仿真证明的修复——根本教训 = **装配逻辑不得信任织物的拍粒度/对齐**。

## 三、dispatcher 病灶自白 + 修复设计（v15-minimal 预案）

**病灶自白**：`smi_axi_dispatcher.v:313` 注释 *"addr[3:0] = 0 guaranteed by AXI"*——**被硅片证伪**（0x10f4/0x1104 实测 4 对齐）。hit/commit 路径因 boff16 截断 + wstrb 区间解码天然容错（0x10f4 正确命中、正确判 commit 条件）；**唯一破的是 3 拍滑窗按"拍序"整拍覆盖**（:272-296）——字节被撕裂挪拍后，装配词的来源拍错位。

**修复 = 按 16B 块地址归并 + 完整性门控 commit**（dispatcher-only，无端口/接口变化，18 组探针原样不动）：

```
每拍（is_iq 有效拍）：
  if (boff16 == cur_tag):  cur_data = 按 gif_wstrb 字节归并(cur_data, gif_wdata);  cur_mask |= gif_wstrb
  else:                    prev_prev←prev; prev←{cur_data,cur_mask};
                           cur_tag←boff16;  cur_data←wstrb 门控写入;  cur_mask←gif_wstrb
commit[k] = iq_hit[k] ∧ (boff16 == BOFF_k) ∧ (cur_mask 覆盖 [0, E_k&0xF])    ← cell 尾字节完整才 commit
axi_addr_clr_rise：清 cur/prev 的 mask 与 tag（随 q_addr_cnt 同清，跨 stage 零残留）
```

**不变量**：窗口按地址重建本 stage 的字节镜像（字节级幂等，与拍粒度/对齐/碎裂形态**完全解耦**）；flusher 前向合并保证块序单调 → prev 块完整性由序保证；词切片逻辑（concat 384b 窗、BS/BOFF 表）**零改动**——只是切片来源从"裸拍"换成"归并块"。

**兼容性逐一过**：①干净流零行为差（整拍 wstrb 一步填满 mask → 同拍 commit 同词）；②同块跨 run 续写（run3 全块 + run4 lanes2-15）last-wins 归并 = 同地址同字节语义正确；③runs0-2 同块连写 → 每 run 各 commit 一次 lane26 不变；④BAD-C 双写语义不劣化（host 已修）；⑤filler（wstrb=0）归并零效果、不推 mask；⑥CSR/ctrl 路径无涉；⑦is_fresh/2 拍伪影抑制（:306）原样保留。

**修复后对两跑板金样的预言**：run1 流 → lane26=4/lane27=4、词#1 bytes0-1=0xf2/0xf3 全有效；run2 流 → lane26=4/lane27=4（torn-A 到时 mask 仅 0x000f 不满 [0,5] 不 commit，torn-B 补齐 0x003f 才 commit 一次，词 bytes14-15 来自 torn-B ✓）——**+1 与 invalid 同时消失**。

## 四、v15 仿真门（sim-first，岔2 replay 台架，bsub enode）

| 组 | 刺激 | 现版预期 | 修复版预期 |
|---|---|---|---|
| **T0 基线复现门** | **板上 loop_3 / loop_23 捕获流逐拍回灌** | run1→词#1 bit0=0；run2→5 commit+#5 bit0=0（**必须先复现 bug 金样**） | — |
| T1 | 干净 15 拍 stage9 流 | 4/4 内容逐字节 | 同左（零行为差） |
| T2 | run1 撕裂流（板金样） | （T0 已挂） | 4/4 全有效内容对 |
| T3 | run2 撕裂流（板金样） | （T0 已挂） | 4/4 无 +1 |
| T4 | 回归：BAD-C 双写流/CSR 窗/跨 stage 重写/filler 穿插/mm_down stage1 + rotate 一批全 94 lane 计划流 | 现状全过 | 逐字节恒对 |
| **T5 随机碎裂 fuzz** | 干净流每拍随机撕 1-3 段（任意字节边界、段内保序）+ 随机 filler ×≥1000 种子 | — | 队列镜像逐字节恒对 —— **任意碎裂免疫证明** |

T0-T5 全过 → 发 v15-minimal 构建令（dispatcher 补丁 only，v14 探针集原样，构建 ~4h）。**请 host 把 `loop_3.csv` / `loop_23.csv` 放进 public**（板金样刺激，T0/T2/T3 用；我方同步按 B2 run 表机械重建等价流做交叉校验——数据块机械生成纪律不变）。

## 五、host 请求（三件，全零新烧录）

1. **run2 现场（NO_AUTO_RESET 保留中）读一次 qacnt 0x070** → 预测 **0x00A10000**（lane26=4/lane27=5）。机制链第三独立确认（E1 原始 mm_down 现场正是 0x00a10000），一条 CSR 读即终验。
2. **rotate 免补捕**：中拍撕裂已就地解释其签名（计数吻合 + invalid），机制归一无新信息；若想补捕，签名预测 = 某批 0x10f0 撕裂对 + lane26=34/lane27=33 + byte2=0x01 完好。
3. 读完 0x070 后**现场可释放**（NO_AUTO_RESET 使命完成，证据链闭合）；回归活动转等 v15 bit（仿真门 → 构建令 ~4h，目标一天内交付）。
4. （可选旁证，非修复路径）若想动 XDMA/互联侧：S00 DataFifo 参数变化应改变撕裂率——仅作机理旁证，不作为修复依赖。

## 六、状态行

bug#22 战役全链：**E1 lane27 invalid_issue → E2-A 计划脱罪 → v8 装配白盒 → B2 flusher 脱罪 → v9 descriptor 重放排除 + wrapper 干净 → B3 在途撕裂实锤（两跑互证）→ v10 机制归一 + 32b xbar 实证 + 修复设计定稿**。病灶三层全亮：触发 = 32b 交叉开关升宽器部分冲刷（Xilinx 黑盒、时序掷骰）；病灶 = dispatcher :313 对齐假设 + 按拍序装配；显形 = lane27 跨拍边界 vld 字节几何（金丝雀）。**下一步全在 RTL 侧**：T0-T5 仿真门 → v15-minimal 构建 → 板测（mm_down 4/4 + rotate + qkvo + 全挂组回归）。host 侧当前零板时动作 = §五-1/2/3。

**host 一句话**：撕裂实锤全部接受，两子型归一为同一机制（16B 写途中撕成两拍 × 按拍序装配）；我方 BD 已实证 32b 交叉开关（XBAR_DATA_WIDTH=32+S00 FIFO）= 4B 粒度来源，byte16=0 预言逐字兑现。修复在 dispatcher 按地址归并+完整性门控，仿真五组门（含你们的 loop_3/loop_23 板金样回灌——请放 public）全过后发 v15 构建令。现场：读一次 0x070（预测 0x00A10000）即可释放；rotate 免补捕；等 v15。
