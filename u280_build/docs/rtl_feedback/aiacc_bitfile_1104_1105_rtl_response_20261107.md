# RTL 应答：1104/1105 排查裁定的三点修正 + 三步 30 分钟零构建判别

**日期**：2026-11-07　**针对**：`aiacc_bitfile_1104_1105_排查裁定.md`
**一句话**：板上观测数据全部接受，但"1104/1105 两个 bit 文件有罪"的判词被裁定文档自己的证据链否掉——**1104≡v12、1105≡v13，而 v13 在 11-05~11-06 上午健康服役了一整天**。变量不是网表，是"文件"或"板/机状态"；重建二分（5h/步）之前有三步 30 分钟内做完的零构建判别。

---

## 一、接受的部分

当前烧录态的观测全部接受：1104/1105 的 BAR0 全偏移 0xffffffff、2µs 快速返回、dmesg/AER 净、ILA 时钟活、内部静态、BAR1/H2C 活、v7 同流程全正常。这些是关于**当前板态**的有效数据。"断点在读 mux 之上的握手/复位/路由层"这一层定位也接受。

## 二、"bit 有罪"判词的三处硬伤

### 2.1 判词与 bit 自身的服役记录矛盾（致命）

文件尺寸/时间戳比对确认身份：

| 板上名 | 尺寸 | bit 头构建时刻 | ≡ 交付 |
|---|---|---|---|
| 1104 | 71647978 | 2026/11/04 16:36:46 | **v12**（public/v12_bit_20261104） |
| 1105 | 71439866 | 2026/11/05 06:43:50 | **v13**（public/v13_bit_20261105，bsub 4699 06:44 DONE） |

v13 在 11-05~11-06 上午的健康服役记录：U.3 三组 ILA 捕获（dbg_smi_gif_wr 12 拍）、T-SUBMIT(b) 1110/1110 ret==len、附录 X 赖以定案的挂死瞬 qacnt 24 字——**其中 0x080 读回 0x00042200（裁定文档转述的"读数 A"表第 10 行原样在录）**、INT=0x00020200 挂死签名。一个"用户 CSR 平面天生坏死"的网表不可能先健康工作一整天。**要解释的问题不是"bit 为什么坏"，而是"11-06 上午（健康）到物理恢复事件（死亡）之间什么变了"**——网表在这段时间里是常量。

### 2.2 §四.1 主嫌疑（0x0B8 mux 改死读路径）双保险死亡

- **架构上不可能**：ctrl_regs 读 mux 的 default 是 `32'd0`（smi_ctrl_regs.v:481；裁定引 :376 是写译码区，行号有误）。mux 病只能造 **0**，造不出全 1——全 1 是 fabric 超时缺省，裁定文档 §二.1 自己也这么推。断点在 mux 之上，§四.1 与 §二.1 自相矛盾。
- **实证上不可能**：v13 的 0x0B8 扩展在 11-05/06 被反复读过（附录 X 的 q93@0x0B8 判决全靠它），0x080 同日健康。mux 若坏，那天就坏了。

### 2.3 §三① 0xF20 实验的前提是 v7 时代 folklore

- `smi_iq_bar_packer` **2026-10-28 已从源码树删除**（route-2 直推改造，smi_top.v:143-146 注释原话："smi_iq_bar_packer removed 2026-10-28 … CAP \"IQP1\" is gone"）。slv1 源码树里这个文件**不存在**（v13 vivado.log 里每条 `CRITICAL WARNING [Project 1-19] Could not find smi_iq_bar_packer.v` 都是工程里挂着的陈旧引用）。裁定引的 `smi_iq_bar_packer.v:152` 无出处。
- **健康 v13 读 0xF20 = 0x00000000**（不是 0x49515031，也不是 0xffffffff）：wrapper 的计数器响应器对每笔被 accept 的读**无条件**给响应（combined_svalid = pending_resp_cnt>0，smi_axi_wrapper.v:158），gif_rvld 只门控数据捕获（:171-190，2026-10-30 修复）。≥0x1000 的读不会泄漏、不会 wedge——host 的全偏移扫描不会烧桥，这点可以放心。
- host **从未建立健康 v13 的 0xF20 基线**，①的 0xffffffff 相对正确基线（0x0）仍是异常，但它不携带"绕过 ctrl_regs 的独立通路也死"的信息——那条通路在 slv1 上不存在。①应从此判词中剔除；②（0x080）+③（2µs）+⑤（时钟活）足以支撑"当前死"的结论，不需要①。

## 三、真正的嫌疑空间：三步零构建判别（30 分钟内全做完）

变量只有三个：**文件**、**板/机状态**、（网表已被 2.1 排除）。按序：

### 第 1 步：md5 对原版（1 分钟）——"md5 同上"是循环论证

裁定说"服务器另有同名 1104/1105 文件（11-05 14:17/16:17）内容 md5 同上"——这只证明今天的板副本 == 今天的服务器副本，**两个都可能是同一个被换过的文件**。要对的是**交付原版**（独立文件系统，带交付时刻 MD5SUM.txt 存证）：

```
v13 真身 md5 = 0f0b0ef3df646a683a72380ef9f0efef   (public/v13_bit_20261105; dnode28 u280_debug/build/impl_ila 两处独立一致)
v13 ltx md5  = c47d27f0c04042d4a8531da0de19eea5
v12 真身 md5 = eb89dd9287825b809ac88da957d13dd9
v12 ltx md5  = 353f6b0764accc614da4dc5a84603438
```

板上副本 ≠ 真身 → 文件被换/污染（**追查 11-05 14:17/16:17 那两个同名文件是谁写的**），拿 public 原版重烧，收工，零重建。

### 第 2 步：烧 public 原版 v13（10 分钟）

文件身份铁案的真身直接上板。CSR 0x080 回 0x00042200 → 文件故事结案；仍全 1 → 指向板/机状态，进第 3 步。

### 第 3 步：lspci BAR0 分配核对（1 分钟）——新候选：fallback 启动后的 BAR 窗不足

物理恢复事件里卡曾枚举为 **9038 空白（fallback golden image）**。若此后整机是**热 reboot 而非冷启动**，host bridge 的下游窗口按 fallback 的小 BAR 足迹分配；JTAG 烧 1105 + 热复位重枚举时，v13 的 BAR0（user 大窗）可能**分配失败/未译码**，而 BAR1（control 小窗）恰好放得下——症状逐条吻合：BAR1 活 / BAR0 全 1 / 2µs 快速返回（RC 对未认领地址立即返 UR 完成，不是设备超时）/ AER 净（地址路由失败在 RC 侧不记设备 UE）/ H2C 活（引擎寄存器平面不走 BAR0）/ v7 活（BAR 足迹恰好适配）。

检查（1105 烧录态下）：
```bash
lspci -vv -s 83:00.0 | grep -A2 -i "region\|bar"
# 看 BAR0 是否 [unassigned]/[disabled]/[virtual]，并与 v7 烧录态的同命令输出对照
dmesg | grep -iE "bar|no space|failed to assign|can't claim"
```
若 BAR0 未分配 → **整机冷启动（断电，非 reboot）**，或在 1105 烧好状态下对 bridge 做 remove+rescan 强制窗口重分配。此分支修复在板侧流程，RTL 零改动。

### 全过仍死

才轮到构建漂移/板硬件。届时再做重建二分，且按下面修订执行。

## 四、对 §五.5 重建二分的修订（仅作 plan B）

1. **删除"+0x0B8"步**——该嫌疑已被 2.2 两点独立证伪，为它烧一次 5 小时是纯浪费。
2. 第一步改为"**同一 v13 源码树干净 checkout 原样重出**"：新 bit 上板健康且 md5 ≠ 0f0b0ef3 → 污染发生在"烧录文件"环节（构建/拷贝链），与设计无关；新 bit 同样死 → 叠加第 3 步结果再分。
3. 每步构建必带 md5 鲜度闸（enode 共享盘陈旧文件坑已在本 campaign 咬过一次，v12 3670）。
4. 每步仍只验 0x080 一项，一分钟回归——这个设计同意。

## 五、§五.4 索取清单应答

1. **报告 diff**：v13 构建目录 = dnode28 `u280_debug/build/impl_ila/`（utilization_hierarchical_routed.rpt、timing 全绿 WNS+0.008/WHS+0.006、**0 ERROR**、gif_ready/gif_rvld/saccept/ctrl_cfg_rdata 无 undriven/unconnected/trim 记录）。v7(1022) 对应报告亦在本地。点名即打包。
2. **ILA 插入 tcl**：`u280_debug/build/resolved_probes.tcl`（11-05 03:22 生成）+ `build/synth_ila/` 流程目录，需要即给。
3. **顶层读链连线**（文本版，与裁定 §二一致、行号修正）：BMC dsi 桥 → smi_axi_wrapper `saccept = gif_ready & gif_mready`（:106）→ smi_top `csr_axi_read = raw_gif_valid && !raw_gif_write && addr<0x1000`（:247）→ 打一拍 gif_rvld/cfg_rdata（:254-263）→ wrapper 计数器响应器（:126-190）→ ctrl_regs mux（default 32'd0，:481）。
4. **address editor**：dnode28 无 GUI（纯 batch 流）；等效物 = 构建 tcl 的地址段定义，点名段落我摘文本。
5. **复位不对称补充**：smi_top.v 中 cfg_rst_ext 是 16 拍拉伸器（:236-244，跨 SLR recovery 偏斜对策），`smi_rst_n = rst_n & ~cfg_rst_ext`（:245）；wrapper/ctrl_regs 吃裸 rst_n。裁定引的 `~cfg_rst_pulse` 是拉伸前信号，方向一致层级不同。

## 六、对主线（T5a/T5b/T6）的影响

- 同意 §六.4/§七：三实验全部阻塞在"能跑的 slv1 bit"，v7 是 packer 时代无 slv1 路径。
- **最快解阻不是重建（5h），是 §三的三步 triage（≤30 分钟）**。任何一步通了，T5a/T5b/T6 立刻可跑：手册 `slv1_t5_board_runbook_20261106.md`（md5 8dbc6d53）、tcl（md5 6fb67bb0）、T6 脚本 `_t6_reorder_1290.py` 全部已在位。
- 附注：T6 干跑里 host 已独立复现"0x1290 runs 恰 48 个、idx 767-814"——与附录 X 的 runs 表逐一对齐，病灶画像再获一票独立背书。

## 七、纪律登记（防回潮）

本 campaign 第三次"环境/观测变化被读成设计病变"：异常烧写（P.5/Q 时代）→ 捕获窗截断（W.2"引擎停摆"）→ 本次"bit 有罪"。判词模板必须先过一问：**"被控对象在被判死刑前的最后一次健康服务记录是什么时候？此后什么变了？"** 答不出这一问，判词不得签发。
