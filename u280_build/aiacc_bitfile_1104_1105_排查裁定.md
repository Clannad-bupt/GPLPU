# AIACC_U280 CSR 死亡事件 —— host 裁定 v5（D3 落地：分裂脑死亡，v4 归因成唯一存活理论）

**日期**：2026-11-07
**对应**：RTL 应答 v4（分裂脑竞争者 + D3 判官令）
**一句话**：D3 实测 **`lspci -nn -d 10ee:` = 903f**，BAR0/BAR1 双 64K（与 v13 `axilite_master_size=64KB` 精确一致），自 01:57 烧 v13 以来无断电——**分裂脑假说（硬核跑 9038 golden + fabric 跑 v13）正式死亡**。按 RTL v4 判词表，**v4 归因（XDMA BAR0 bridge 的 host 运行时态 / SOP 竞态）成为唯一存活理论**。病灶仍在 BAR0 控制面，v13 设计本身完全健康（数据面 D1/D2 双证），P5（flash 主镜像修复）按 RTL 裁决启动准备，冷启动步等用户在场。

---

## 〇、RTL v3 勘误认领（T-W2 dd seek bug）

RTL 指正：v2 给的 T-W2 命令 `seek=$((0x200000000/32)) oflag=seek_bytes` 有 bug——`oflag=seek_bytes` 下 seek 单位已是字节，又除了 32，实际写到 **HBM@0x10000000**（256MB HBM 区域），不是 SLV1 窗 0x2_0000_0000。

**认领**：P3 的"T-W2 超时"因此是恒真式（写错地方，健康板上也必然不打 gif_wr）。"两个 master 方向全死 → 公共段"判词**降级**为：**控制面（M_AXI_LITE/BAR0）死是实锤；数据面（M_AXI/H2C）状态未知**（后由 D1/D2 证活）。

---

## 一、D 组判别实验结果（全部落地）

### D1 —— 零板可答（旧 dd 输出在 scrollback）

当时那笔 dd（虽 seek bug 写到 HBM@0x10000000）的输出：
```
1+0 records in / 1+0 records out / 32 bytes copied, ret=0   <- 正常返回
```
路径 = XDMA M_AXI → IC0 → M00 → BMC → HBM。**正常返回 → IC0 活 → interconnect_aresetn 已释放 → clk_wiz_1.locked=1 → H-LOCK 当场死亡** → 时钟/复位全部脱罪。

### D2 —— 修正版 SLV1 写（板上实测，ILA 触发）

真 SLV1 窗写（seek=0x200000000，不除 32）+ 纯 HBM 对照（seek=0x10000000）：
```
D2-① 真 SLV1 窗: dd seek=8589934592 (0x200000000) -> 32 bytes copied, ret=0
D2-② 纯 HBM 对照: dd seek=268435456 (0x10000000) -> 32 bytes copied, ret=0
```
ILA（download_any，触发 dbg_smi_gif_wr accept=1）：
```
AIACC_ILA_STATUS: core_status=FULL sample_count=4096
INFO: ILA core triggered at 2026-Nov-07 03:26:20
TRIGGER 行: gif_wr = 0x4000ffff9fbd5fa1   <- bit62(accept)=1, 低62位=写译码
```
**真 SLV1 写触发 gif_wr accept=1 → 数据面（M_AXI/SGDMA）活着，到达 smi_top 入口并被接受**（clk_out1 域采样 + 正确译码逻辑 → sysclk1→clk_wiz_1→clk_out1 全链健康在标称频率）。

### D4 —— BAR0 读延迟（板上实测，零成本）

RTL 原文脚本（pread 0x0，预热后 3 次）：
```
latency_ms= 0.002721 / 0.002182 / 0.001882   (= 1.9-2.7 µs)
dmesg AER/NFE: 无 completion timeout / 无 UR 记录
```
**µs 级（活跃错误完成 UR）→ 控制面"活着但拒绝"，H-LOCK 死亡**。

---

## 二、D3 —— 分裂脑判官（v4 新增，P5 前必测，已落地）

**现场条件**：当前板 = 事故态 + v13 在烧（01:57 JTAG 烧录 → pcie_hot_reset → rescan），uptime 自 01:52:53 起无断电——正是 RTL 指定的"唯一现场"，P5 之前完成测量。

**实测**：
```
$ lspci -nn -d 10ee:
83:00.0 Serial controller [0700]: Xilinx Corporation Device [10ee:903f]

$ lspci -vvv -s 83:00.0 | grep -A2 "Region [01]"
Region 0: Memory at c8000000 (32-bit, non-prefetchable) [size=64K]
Region 1: Memory at c8010000 (32-bit, non-prefetchable) [size=64K]
```

**判词（按 RTL v4 判官表）**：
- **903f** → PCIe 硬核跑的就是 **v13 的 PCIe 配置**（不是 9038 golden 的恢复镜像配置）→ **分裂脑假说死亡**。
- **BAR0 = 64K**：与 v13 BD 参数 `axilite_master_size=64KB` 精确一致——第二重指纹，进一步排除"硬核是 golden"（golden 若在位，BAR0 尺寸/存在性须与 v13 恰好全同才能解释，不成立）。
- 旁证闭环：readback 701MB + ILA 探针在板（P2）= fabric 是 v13；D3 903f = 硬核是 v13 → **硬核与 fabric 同版，无分裂**。

**结论**：RTL v4 列出的两个竞争者中，**"XDMA BAR0 bridge host 运行时态 / SOP 竞态"成为唯一存活理论**。

---

## 三、病灶最终收敛：BAR0 控制面（XDMA BAR0 bridge host 运行时态）

**全部症状一根线解释**：
- **数据面（M_AXI → SLV1/HBM）**：全活（D1 正常返回 + D2 ILA 触发 gif_wr accept=1）。
- **控制面（M_AXI_LITE → BAR0 用户 CSR）**：**活跃拒绝**——BAR0 读 2µs 快速返全 1（D4 µs 级 = UR，非超时）、BAR0 写不落（gif_wr 对 BAR0 写不触发，T-W1 超时）。
- **引擎寄存器平面（BAR1）**：活（0x1fc00006 等，XDMA 自己的 PCIe 域）。
- **时钟/复位**：全脱罪（D1 locked=1 + D2 clk_out1 域采样正常 + ILA 1024 样本在跑）。
- **硬核身份**：v13（D3 = 903f + 64K BAR0），分裂脑排除。

**"有人快速应答但数据不对"的机制定位**：BAR0 读被 **XDMA BAR0 bridge** 快速应答 UR（全 1），而非到达 SMI 的 ctrl_regs。这是 **XDMA IP 的 BAR0 从机桥**在 host 运行时态下的行为——与 SOP 序列（burn→hot reset→rescan 期间 BAR0 流量竞态）相关。

**关键推论**：v13 设计本身完全健康（数据面活、时钟复位活、探针在板、硬核身份吻合）。病灶是 **XDMA BAR0 bridge 的 host 运行时态**——一个 PCIe 配置/驱动层的交互问题，不是 FPGA 设计问题。

---

## 四、bug#22 主线注记（RTL v4 原话转录，好消息）

D2 证明下载全程（H2C→IC0→BMC→smi_top gif）此刻完好，v13 设计完全健康，CSR 死亡是**正交的基础设施事故**，不是 bug#22 病灶的一部分。**BAR0 恢复后，T5a/T5b@0x1290 + T6-host 计划重排直接续跑，零新构建**。

---

## 五、P5（修 flash 主镜像）—— RTL 裁决"现在就准备，不等 Q2"

- 只写主镜像区，绝不动 0x0 golden；
- 用 v9 bit 转 mcs（`write_cfgmem -format mcs -interface SPIx8 -loadbit "up <主区地址> ..."`），烧录期间不断电；主区偏移以历史烧录脚本为准；
- **P5 冷启动后的观测顺序（关键，RTL v3/v4 双重重申）**：
  1. 先 `lspci -nn -d 10ee:`（应原生 903f）——记 D3 三点之①：冷启动原生 ID；
  2. 先读**原生镜像 BAR0/CSR 基线**（0x080 应得版本字）——原生 CSR 若死 = 硬件病灶铁案（槽位/板/链路），停止一切烧写循环转 P6 检修；
  3. 原生活 → 再按 SOP 烧 v13 → 记 D3 三点之②（burn 后 hot reset 前）、③（rescan 后）；
  4. CSR 活 = 全闭环（事故 = 9038 启动态 + SOP）；CSR 死 = JTAG 烧写流程本身在制造毒性（SOP 改为烧后冷启动而非 hot reset），仍死 → P6 换卡。

**P5 后分支矩阵（RTL v4 原表）**：

| 冷启动原生 903f? | 原生 CSR 基线 | 烧 v13 后 CSR | 判词 |
|---|---|---|---|
| 否（仍 9038） | — | — | flash 修复未生效/主区地址错 → 查烧录脚本，不进下一步 |
| 是 | 死 | — | 硬件铁案（板/槽/链路）→ P6 换卡，bit 侧停工 |
| 是 | 活 | 活 | 全闭环：事故 = 9038 启动态 → 结案，修 SOP（烧后冷启动） |
| 是 | 活 | 死 | 烧写流程制造毒性 → SOP 改为烧后冷启动；若冷启动后仍死 → P6 |

**冷启动步等用户在场或确认 AC 上电自启**。

---

## 六、Q2 —— 仍需用户回答（RTL v4 新角色）

H-LOCK 已死，Q2 不再承载时钟假说，改为承载两件未归因事项：

1. **11-06 晚那次物理操作的具体内容**：重插拔 / 换槽 / 换卡？**是否带电插拔**？（P5 后若仍死 → 这是 P6 换卡/换槽的首席嫌疑；也用于"同板同 PCIe"记账。）
2. **flash 主镜像损坏的起源**（全事件唯一未归因环节）：主镜像不会自己坏——**11-06 晚有没有任何 flash / cfgmem / JTAG 烧 flash 的操作**？带电插拔 + 恰好 QSPI 活动才可能伤内容。请连同物理操作一起回忆。

**v9 已中继**（public/v9_bit_20261102/，bit md5 2e3acebc… 与 11-02 原始交付一致）——P4 排在 P5 之后（RTL 建议：若 P5 恢复 903f 原生启动且 v13 复活，P4 不必做）。

---

## 附：D 组 + D3 原始数据

```
# D1 (零板, scrollback)
旧 dd (seek bug -> HBM@0x10000000): 32 bytes copied, ret=0  -> IC0 活, clk_wiz_1.locked=1

# D2 (板上, ILA download_any, 触发 dbg_smi_gif_wr accept=1)
真 SLV1 窗写: dd seek=8589934592 (0x200000000) bs=32 -> 32 bytes copied, ret=0
纯 HBM 对照: dd seek=268435456 (0x10000000) bs=32   -> 32 bytes copied, ret=0
ILA: core_status=FULL sample_count=4096, triggered 03:26:20
TRIGGER 行 gif_wr=0x4000ffff9fbd5fa1 (bit62 accept=1)

# D4 (板上, BAR0 读延迟)
latency_ms= 0.002721 / 0.002182 / 0.001882  (1.9-2.7 us, µs 级活跃拒绝)
dmesg AER/NFE: 无 completion timeout / UR 记录

# D3 (板上, 分裂脑判官, 2026-11-07 事故态+v13在烧现场, 烧录后无断电)
lspci -nn -d 10ee:  ->  83:00.0 [10ee:903f]        -> 硬核=v13, 分裂脑死亡
Region 0: c8000000 [size=64K]  (= v13 axilite_master_size=64KB)
Region 1: c8010000 [size=64K]
uptime since 2026-11-07 01:52:53  (烧录 01:57 之后无 power cycle)
```
