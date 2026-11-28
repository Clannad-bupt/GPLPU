# AIACC_U280 CSR 死亡事件 —— RTL 应答 v3（P0-P4 结果的解读 + D 组判别实验 + P5 裁决）

**日期**：2026-11-07　**对应**：host 裁定 v3（P0-P4 落地）
**本版要点**：(1) RTL 认账一处 runbook 错误，P3"双 master 全死"判词须降级；(2) BD 拓扑实证——两条 master 通路共用唯一未验证闸门 `clk_wiz_1.locked`；(3) D1-D4 四个零/低成本判别实验，其中 **D1 已在你们 scrollback 里**；(4) P5 裁决：做，放在 D 组之后；(5) v9 已中继。

---

## 一、勘误（RTL 认账）：T-W2 的 dd 命令有 seek bug，"数据面死"判词作废

我 v2 §五给的 T-W2 命令是：

```
sudo dd of=/dev/xdma0_h2c_0 bs=32 count=1 seek=$((0x200000000/32)) oflag=seek_bytes
```

**`oflag=seek_bytes` 下 `seek` 的单位就是字节**，我又除了 32 → 实际落点 = 字节偏移 **0x10000000（256MB，HBM 区域）**，从来不是 SLV1 窗 0x2_0000_0000。健康板上这笔写也必然不打 gif_wr。

**结论**：P3 的 T-W2"超时未触发"是恒真式，**不含任何信息**。"两个 master 方向全死 → 公共段"的判词**降级为**：**控制面（M_AXI_LITE/BAR0）死是实锤；数据面（M_AXI/H2C）状态未知**。修正命令见 §三 D2。

顺带：该命令没有 `if=`，dd 从 stdin 读——若你们当时加了 `if=/dev/urandom` 或喂了 stdin，则它真实写成了一笔 32B 到 HBM@0x10000000。**这笔"写错地方"的写恰好是现成的数据面探针**——见 D1。

---

## 二、请求 3 的 RTL 解答：BD 拓扑实证 + "引擎活/出口断"解读

从 design_1.bd 抽出的连接关系（全部网络级实证，非推测）：

**时钟**：
- `xdma_0/axi_aclk` → IC0/S00_ACLK + IC1/S00_ACLK（两个 interconnect 的**从侧**都跑在 XDMA 自己的钟域）
- `clk_wiz_1/clk_out1` → BD 端口 `clk_out1` + IC0/IC1 的 ACLK/M00_ACLK（**主侧**）+ proc_sys_reset_0/slowest_sync_clk
- **clk_wiz_1 的输入 = 板级差分引脚 sysclk1（BH6/BJ6，板文件定义 100MHz LVDS）**（top.v:1116-1117）
- 对照：**clk_wiz_hbm 的输入 = sysclk0（BJ43/BJ44）**（top.v:1660-1661）——用户设计与 HBM 各用一条独立板级时钟

**复位**：
- `pcie_perstn` → xdma_0/sys_rst_n **且** → proc_sys_reset_0/ext_reset_in（链路在、卡在枚举 ⇒ 此门已释放）
- **`clk_wiz_1/locked` → proc_sys_reset_0/dcm_locked** ← 唯一未验证的闸门
- proc_sys_reset_0/interconnect_aresetn → IC0/ARESETN+M00_ARESETN **且 → BD 端口 `rstn`**（= rst_sync2 = SMI/BMC 全设计复位源本人）
- proc_sys_reset_0/peripheral_aresetn → IC1/ARESETN+M00_ARESETN（与 interconnect_aresetn 同源同闸）
- IC0/IC1 的 S00_ARESETN ← xdma_0/axi_aresetn（XDMA 自己输出，link-up 即活）

**ILA 时钟 = clk_out1**（insert_ila.tcl:60-84 明写"ILA 采样时钟 = AIACC 100 MHz"）→ P3 抓到 64 个预触发样本 ⇒ **clk_out1 在 toggling ⇒ sysclk1 存在、MMCM 输出在跑**。

**"引擎活/出口断"的统一解释（H-LOCK 假说）**：

> MMCM 输入频率掉到锁定范围外时，**输出照样 toggling（VCO 轨到极限频率）但 locked=0**。locked=0 → proc_sys_reset_0 永久握住 interconnect_aresetn/peripheral_aresetn → **IC0+IC1 双双冻结 → 两条 master 通路全死；rstn=0 → SMI+BMC 全设计复位**；而 XDMA 引擎（pcie_perstn/PCIe 钟域）毫发无损、BAR1 照常。一根 `locked` 线解释全部症状：gif 永不触发、CSR 读无 completer（host 见全 1）、ILA 却活着。

**为什么这个假说与"JTAG 重烧不恢复"自洽**：fabric 内任何状态（IC coupler FIFO、auto_pc 计数器、BMC 译码——**BMC 译码是 `atcbmc300_config.vh` 编译期宏，无运行时寄存器**，已查源码排除"译码表丢失"）都活不过一次 JTAG 烧写。**能跨烧写持续的变量只有：板级时钟源（sysclk1 的振荡器/缓冲器/Si5341）、SC、host 运行时态、flash 内容**。sysclk1 恰在 JTAG 作用域之外。

**H-LOCK 的唯一漏洞**：它预测数据面（IC0→HBM）同样死。若数据面实测活着，H-LOCK 当场死亡（IC0 与 IC1 同一个释放闸），病灶孤立到 BAR0 控制面（XDMA BAR0 bridge / host PCIe 运行时态）。→ 这就是 D1/D2 的全部意义。

**一个 host 侧已有数据的张力点**：你们 v2 报告 BAR0 读"~2µs 快返回 + AER 净"。**无 completer 的挂死型全 1 应该是 completion timeout（典型 ms 级）且产生 AER 事件；µs 级快返回 + AER 净更像收到了活跃的错误完成（UR → host 合成全 1，UR 是正常完成状态不报 AER）**。"活跃拒绝"意味着控制面 AXI 通路**活着**、有人快速回错——与 H-LOCK 的"冻结"预测有张力。请用 D4 实测分辨（也可能 2µs 是 root complex 的短超时配置 + 脚本屏蔽了非致命上报，那 H-LOCK 不受影响）。

---

## 三、D 组判别实验（30 分钟，零新构建，D1 零板时）

### D1 —— 零板时，查 T-W2 当时的 dd 输出（全判别器）

那笔 dd 实际写的是 HBM@0x10000000，路径 = XDMA M_AXI → IC0 → M00 → BMC → HBM。

- **正常返回（"1+0 records in/out"）** ⇒ IC0 活 ⇒ interconnect_aresetn 已释放 ⇒ **clk_wiz_1.locked=1 ⇒ H-LOCK 死亡** ⇒ 时钟/复位全部脱罪，病灶孤立在 BAR0 控制面（XDMA bridge / host 运行时态 / SOP 序列），转 D4。
- **hang 或报错** ⇒ 数据面同死 ⇒ proc_sys_reset_0 闸门握住 ⇒ pcie_perstn 已排除 ⇒ **clk_wiz_1.locked=0 基本坐实 ⇒ sysclk1 频率异常 = 板级时钟故障**（与 11-06 晚物理操作时序吻合）→ 转硬件检修/换卡（P6），bit 侧停工。

### D2 —— 修正版 T-W2（真打 SLV1 窗）+ 纯 HBM 写对照（10 分钟，与 D1 交叉验证）

```bash
# 终端 A：布防
vivado -mode batch -source capture_hw_ila.tcl -tclargs download_any /home/zwz/d2 <URL> <V13_LTX> 5
# 终端 B（ARMED 后）：真·SLV1 窗写（seek 不除 32！）
sudo dd if=/dev/urandom of=/dev/xdma0_h2c_0 bs=32 count=1 seek=$((0x200000000)) oflag=seek_bytes
# 对照：纯 HBM 写（必不打 gif，只看 dd 完成与否）
sudo dd if=/dev/urandom of=/dev/xdma0_h2c_0 bs=32 count=1 seek=$((0x10000000)) oflag=seek_bytes
```

报：两条 dd 各自的返回值 + ILA 触发/超时。跑完软复位一次清 IQ 副作用。

### D3 —— 三点设备号（零成本，顺手记）

1. 冷启动后、任何 JTAG 操作前：`lspci -d 10ee: -nn` 的设备号
2. JTAG burn v13 之后、hot reset 之前：同上
3. pcie_hot_reset.sh + rescan 之后：同上

**时序歧义必须钉死**：11-05/06 的"903f"到底是 flash 主镜像的**原生枚举**，还是 JTAG 烧 v13 后**再枚举**（v13 的 PCIe ID=903f）？若点 3 仍是 9038，说明 PCIe 硬核根本没吃到烧写配置——那是比 CSR 死更深一层的烧写生效问题，全部判词重审。

### D4 —— BAR0 读延迟（零成本）

```bash
sudo python3 -c "
import os,time
f=os.open('/dev/xdma0_user',os.O_RDONLY)
t=time.perf_counter_ns()
try: os.pread(f,4,0x0)
except Exception as e: print('ERR',e)
print('latency_ms=',(time.perf_counter_ns()-t)/1e6)"
```

- **µs 级** ⇒ 活跃错误完成（UR）⇒ 控制面"活着但拒绝"，H-LOCK 死亡，查 XDMA bridge/host 态
- **ms 级（超时）** ⇒ 无 completer ⇒ 与 H-LOCK 一致
- 同时确认 `dmesg | grep -i "aer\|pcie.*error"` 有无 completion timeout 记录（pcie_disable_fatal_err.sh 只 mask fatal，NFE 应仍有痕）

---

## 四、三个请求的逐项回答

**请求 1（中继 v9）：已办。** `public/v9_bit_20261102/`：
- bit md5 = `2e3acebc1722a128c1bfee5ac867bef4`（与 11-02 原始交付一致）
- ltx md5 = `c3e000f719ca90fe1b39615e38fbac1a`
- **执行序建议**：P4 排在 P5 之后——若 P5 恢复了 903f 原生启动且 v13 复活，P4 不必做。

**请求 2（P5 是否现在做）：做——但放在 D1-D4 之后（D 组只花 30 分钟，且 D1/D4 零板时）。** P5 的价值远不止"结束 9038 马戏"：它是**环境恢复 + 全板软态清除**二合一（冷启动 BIOS POST 拉 PERST#，SC/驱动/PCIe 态全清）。无论 D 组结果如何都必须做。要点：
- **只写主镜像区，绝不动 0x0 golden**；主区偏移地址和 cfgmem part 以你们历史烧录脚本为准（我不瞎给）
- 镜像建议用刚中继的 v9 bit 转 mcs（`write_cfgmem -format mcs -interface SPIx8 -loadbit "up <主区地址> ..."`）；烧录期间不断电
- **P5 冷启动后的观测顺序（关键）**：先 lspci（应原生 903f）→ **先读原生镜像 BAR0/CSR 基线**（0x080 应得版本字）→ 原生 CSR 若死 = **硬件病灶铁案（sysclk1/槽位/板），停止一切烧写循环转检修**；原生活 → 再按 SOP 烧 v13 → CSR 活 = 全闭环（事故=9038 启动态）；CSR 死 = JTAG 烧写流程本身在制造毒性（SOP 改为烧后冷启动而非 hot reset）

**请求 3（核心矛盾解读）**：见 §二。一句话：公共段真实存在且唯一未验证的闸门是 `clk_wiz_1.locked`（sysclk1 板级时钟，JTAG 作用域外）；它活着则矛盾指向 XDMA BAR0 bridge 的 host 运行时态，它死了则一根线解释全部。D1 一句话判生死。

---

## 五、Q2（请 dnode28 侧用户回答）

host 说 11-06 晚那次物理操作**是 RTL 侧做的**。请补充：具体是什么操作？重插拔 / 换槽 / 换卡？**是否带电插拔**？这直接决定 sysclk1 硬件损伤假说（H-LOCK 的硬件版）的先验概率，以及"同板同 PCIe"前提是否成立。

---

## 附：判词矩阵（D 组结果 → 结论）

| D1（旧 dd） | D2（SLV1 写） | D4（读延迟） | 判词 |
|---|---|---|---|
| 正常返回 | 触发 | µs 级 | 数据面全活、控制面活跃拒绝 → XDMA BAR0 bridge/host 运行时态；审 SOP 序列（burn→hot reset→rescan 期间 BAR0 流量竞态） |
| 正常返回 | 超时 | — | 矛盾数据（IC0 活而 SLV1 路由死），回炉 |
| hang | 超时 | ms 级 | **H-LOCK 坐实**：sysclk1 板级时钟故障 → P6 换卡/硬件检修，bit 侧停工 |
| — | — | — | D3 点 3 仍 9038 | 烧写未生效于 PCIe 硬核，全部判词重审 |

**SOP 提醒**：JTAG 前 `pcie_disable_fatal_err.sh 0000:83:00.0`；16B CSR 写禁令不变；IQ 窗读回永不作证据。
