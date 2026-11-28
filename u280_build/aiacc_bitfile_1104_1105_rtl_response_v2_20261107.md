# RTL 应答 v2：复位/时钟假设类关闭（源码实证）+ 板上实验矩阵 P0–P7

**日期**：2026-11-07　**针对**：`aiacc_bitfile_1104_1105_排查裁定.md` v2（md5 0b01466f）
**一句话**：RTL 侧源码核查关闭整个"卡在复位/时钟里"假设类（推理链见 §一）；板上下一步按 P0→P7 优先级走——**P0 两个历史问题零板时就能砍掉半棵树，P3 的两个 ILA 实验 15 分钟给出断点空间坐标**。

---

## 一、RTL 家庭作业：复位/时钟链核查（top.v + design_1.bd 源码实证）

**复位链**（u280_debug/fpga/top.v）：

```
design_1_wrapper.rstn[0] ──(async)──> rst_sync1/rst_sync2（2-flop, clk_out1 域, top.v:855-862）
   rst_sync2 ──> aiacc_top_f.rst_n（:1283 → smi_top :1843 → wrapper/ctrl_regs）
   rst_sync2 ──> hbm_lock_sync 链（:1063）
hbm_clkwiz_locked ──> hbm_apb_rst_pipe ──> hbm_apb_resetn（:1075-1084）
hbm_apb_resetn + apb_complete_0&1（HBM 双 stack 初始化完成）──> bmc_rst_pipe ──> bmc_aresetn（:1097-1108）
   bmc_aresetn ──> HBM AXI_00-07 口（:1676-1683）+ 全部 ds/us AXI 口（:1984-2628）
```

**两个板上事实反推整条链**：

1. **H2C 活**（host 实测 ret=4、ISR 完成）⇒ HBM AXI 口活 ⇒ `bmc_aresetn` 释放 ⇒ 其上游 `rst_sync2` 释放、MMCM locked、双 stack APB init 完成 ⇒ **smi_top/wrapper/ctrl_regs 全部出复位**。
2. **ILA 1024 样本采满** ⇒ `clk_out1` 在跑。

**结论："设计卡在复位里/时钟没起"整个假设类关闭。** v13 内部静态（gif_wr=0、start_cnt=0）不是"被复位按住"，是"事务根本没到"。

**M01（BAR0/CSR）路径纯连线核查**：XDMA `M_AXI_LITE` → BD 内 `axi_interconnect` → `M01_AXI_PCIE_REG` 口 → top.v **纯 assign**（:924 arvalid、:941 arready、:948 rvalid，无寄存器无逻辑可 wedge）→ `aiacc_top_f.bmc_us1` → atcbmc300 → ds1 → wrapper。top.v 这一层无罪。

**探针现状**：v13 ltx 只有 SMI 侧 18 组；`dbg_top_ds1_*`（aiacc_top_f.v:1943-1946，ds1 口 AW/W/B）和 `dbg_top_smc_rst_n`（:1942）**源码里有 mark_debug 但没编进 v13 探针集**——M01 路径当前无探针可用，直探只能等 P7。

## 二、P0：两个历史问题（零板时，先答再动板）

1. **11-05/06 v13 健康时，每次开机卡枚举是 903f（主镜像）还是 9038（fallback）？** 翻当时烧录日志即知。若当时是 903f → "卡每次从 fallback 启动"是事故后新状态，环境变量锁定；若当时也是 9038 → fallback 启动不是变量，直接砍枝。
2. **11-06 晚的"物理操作"具体是什么？** 重新插拔？换槽？换机？**换卡？** ——若涉及换卡/换机，"同 PCIe 同驱动同板"前提必须重审（v7 活/v13 死 可能携带卡个体差异信息）。

## 三、P1：XDMA 运行时态审计（10 分钟，针对"有人应答全 1"）

```bash
# ① 完整能力表，v13 态一份、烧 v7 再一份，逐项 diff
sudo lspci -vvv -s 83:00.0 > lspci_v13.txt   # 重点：MSI-X BIR/Offset/PBA、BAR flags、DevCtl、LnkCap/LnkSta
# ② XDMA 寄存器平面经 BAR1 dump，v13 vs v7 diff
for off in $(seq 0 4 0x2FF) $(seq 0x1000 4 0x1FF) $(seq 0x2000 4 0xFF); do
  printf "0x%04x = " $off; sudo dd if=/dev/xdma0_control bs=4 count=1 skip=$((off/4)) 2>/dev/null | xxd -p
done > xdma_regs_v13.txt
```

MSI-X 表若与 BAR0 低段重叠（table/PBA 的 BIR=0）且驱动 enable 了 MSI-X，硬块会**截获** BAR0 读直接应答——这是"有人快速应答但数据不对"的唯一 PCIe 层候选机制，lspci 一行就能排除。（注：若真重叠，11-05/06 也该死，所以预期是否定——但必须排除。）

## 四、P2：readback 验证（20 分钟，排"配置 SRAM 当前内容 ≠ 文件"）

DONE+CRC=0 只证明**烧的时刻**帧传输完整；readback 证明**现在**装的就是 v13：

```tcl
open_hw_manager; connect_hw_server -url <HW_SERVER_URL>; open_hw_target
current_hw_device [lindex [get_hw_devices] 0]
refresh_hw_device [current_hw_device]
# 状态寄存器全 dump（顺带答 v2 请求 2）
report_property [current_hw_device] REGISTER.CONFIG_STATUS
report_property [current_hw_device] REGISTER.BOOT_STATUS      ;# fallback/golden 启动标志在此
report_property [current_hw_device] REGISTER.STATUS
# 回读并与原 bit 核对
readback_hw_device -readback_file /home/zwz/v13_readback.rbd [current_hw_device]
verify_hw_bitstream [current_hw_device] /home/zwz/v13.bit    ;# 板上 v13 原版路径
```

`verify` 不一致 → 配置体/烧录过程病变（与 DONE/CRC 矛盾时保留 readback 文件找 RTL）；一致 → "FPGA 里跑的就是 v13"铁案，注意力全部转向 XDMA/BD 运行时态与板硬件。

## 五、P3：ILA 写路径空间分辨（15 分钟，v13 在位即可，现成探针）

`capture_hw_ila.tcl`（md5 6fb67bb0）的 `download_any` 模式 = gif_wr accept=1 即触发。**gif_wr 探针在 smi_top 入口——比 start_cnt（ctrl_regs 深处）高一级空间分辨率**。

```bash
# T-W1：BAR0 控制面写路径
vivado -mode batch -source capture_hw_ila.tcl -tclargs download_any /home/zwz/w1 <URL> <V13_LTX> 5
# ARMED 后：sudo python3 -c "import os;f=os.open('/dev/xdma0_user',os.O_WRONLY);os.pwrite(f,(1).to_bytes(4,'little'),0x20)" ×5 次

# T-W2：SGDMA/M_AXI 数据面写路径（route-2 SLV1 窗）
vivado -mode batch -source capture_hw_ila.tcl -tclargs download_any /home/zwz/w2 <URL> <V13_LTX> 5
# ARMED 后：sudo dd of=/dev/xdma0_h2c_0 bs=32 count=1 seek=$((0x200000000/32)) oflag=seek_bytes 写 32B
#   （窗地址按 host 侧 _slv1 实际路径的基址 0x2_0000_0000；写完软复位一次清 IQ 副作用）
```

| T-W1（BAR0 写） | T-W2（SGDMA 写） | 判词 |
|---|---|---|
| 触发 | — | 写到达 SMI 边界 → 断点在 SMI 内部（与"复位链健康"矛盾，回炉 §一） |
| 超时 | 触发 | **AXI-Lite 控制面专属死**（M01/BD-interconnect/us1 段），数据面全活——最可能落点 |
| 超时 | 超时 | 两个 master 方向全死 → 公共段（BD/clk/BMC 核），P2 readback + P6 换卡权重上调 |

## 六、P4：v9 烧录对照（20 分钟，零新构建）

route-2 落地（10-28）后、v12/v13 前的家族成员，本campaign 从未在事故后上过板：

```
文件：u280_debug/build/impl_ila/backup_20261102_v9/aiacc_u280_8smc_100mhz_debug.bit
bit md5 = 2e3acebc1722a128c1bfee5ac867bef4   ltx md5 = c3e000f719ca90fe1b39615e38fbac1a
```

- **v9 活** → 病灶对 v12/v13 连号特有（11-04 后源码 delta / v12 起的探针集 × 当前板态）；
- **v9 死** → "route-2 后全家死、route-2 前（v7）活"成立，刀口切向 route-2 顶层改动（us0 34-bit 寻址、BMC 参数、packer 拆除）与当前板态的交互——RTL 侧同步开 v7-era vs route-2-era 顶层 diff。

## 七、P5：环境归一化（P0–P4 无获时）——修 flash，结束 9038 马戏

卡每次开机 9038 fallback = flash 主镜像坏。**JTAG 间接烧 QSPI 把已知好镜像写回主区**（0916 生产镜像或 v7 均可）→ 冷启动卡原生枚举 903f → 再按 SOP JTAG 烧 v13 读 CSR。v13 复活 → 根因 = fallback 启动态（SC/电源/时钟树按 golden 规格初始化）；仍死 → 板硬件嫌疑升级。这一步无论结果如何都必须做——flash 不修，每次开机都在非常态。

## 八、P6/P7

- **P6 换卡/换机**：若实验室有第二张 U280 或第二台带卡机器，v13 烧过去——活 = 原卡硬件嫌疑（事故可能打坏器件级东西）；死 = bit×环境交互升级。
- **P7 v14-minimal debug build（仅当 P1–P6 全灭）**：M01 路径 4 探针（BD 出口 M01 arvalid/arready、aiacc_top_f 入口 us1 arvalid/arready）+ dbg_top_ds1_* 组 + wrapper rst_n 直探 + rstn[0]/user_lnk_up——一刀定位 AR 死在哪一段。这是当前唯一有正当性的重建，且必须等 P 系列结果。

## 九、答 v2 四请求（汇总）

1. **加载方式**：11-05/06 健康期 v13 也是 JTAG `program_hw_devices` + 热复位，同一 SOP——加载方式不是变量；变量是启动态（P0-Q1）。
2. **CONFIG_STATUS 细读**：§四 tcl（CONFIG_STATUS + **BOOT_STATUS**（fallback 标志）+ STATUS 全 dump + readback verify 一并做掉）。
3. **ILA 探针**：v13 探针全在 SMI 侧，M01 路径无探针（§一末段）；零构建能做 P3 两个 gif_wr 实验；直探 M01 要 P7。
4. **板态深层变量**：复位/时钟类已关闭（§一推理链）；剩余变量 = P0 两问 + P1 XDMA 运行时态 + P2 配置完整性 + P5 启动态 + P6 板个体。

**优先级**：P0（零板时）→ P3（15 分钟出空间坐标）→ P1（10 分钟）→ P2（20 分钟）→ P4（20 分钟）→ P5 → P6 → P7。host 任意一步卡住随时回传，RTL 侧同步备 v7-era/route-2-era 顶层 diff 与 P7 探针清单。
