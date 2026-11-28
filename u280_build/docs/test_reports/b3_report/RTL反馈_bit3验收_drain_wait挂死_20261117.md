# RTL 反馈 — bit#3 (loop>1 排空修复) 验收：FAIL，drain_wait live-lock

**日期**: 2026-11-17
**板**: U280 @ 83:00.0，bit#3 (md5 850aead63fc3a92ad9d5a6ef9341bd98, ltx c47d27f0 与 v16/F1/bit#2 相同)
**验收人**: host 侧

---

## 一句话结论

**bit#3 loop>1 核心判据 FAIL**：keep=1 + LOOP=2 的任意形态（stride 全表 / 全 0）都在**第一个 keep=1 的 stage（stage_2）**进入 `drain_wait=1` 后**永不退出**（live-lock >15s，DONE 永不来，STATUS 恒 `0x00050001`）。keep=0 同参数不挂。**病灶在 bit#3 新增的 drain_idle 等待条件本身——keep=1 的活跃 lane 集合永远等不到 drain_idle=1**，与 stride 无关。

---

## 实验矩阵（qkvo, N=128=4 tile, K=4096, 35 stage, subq=0）

| 组 | keep_mask | F2_LOOP | stride (SB/SZ/SS/ST) | 结果 |
|---|---|---|---|---|
| A（参照） | 0 | 1（复位默认） | — | **PASS** ×2 tile，vs CPU 金样 maxerr=0.0001221（与 v16/F1 金样逐数字同） |
| B（判据） | union=0x20000074fffffc0fff9ec3ff | 2 | 0x10000/0x4000/0x4000/0x100 | **HANG @ stage_2** |
| C（keep 门判别） | 0 | 2 | 同上 | DONE 单遍（iter=0 收尾，keep=0 无重发资格=行为正确）；out0 vs 参照 DIFF（见 §4 疑点） |
| D（stride 无关性） | union | 2 | 全 0 | **HANG @ stage_2**（同 B） |

**判别**: B/D 同挂 + C 不挂 ⇒ 病灶与 stride 无关、与 keep=1 强相关；挂点恒为 stage_2 = F2 首个 keep=1 stage（stage_0/1 的 IQ_EN 与 keep 无交集，顺利通过）。

## 挂死现场（B 组，D 组逐字段相同）

```
F2_STATUS(0x104) = 0x00050001   iter=1  busy=1  more=0  drain_wait=1   ← 驻留 >15s
CSR_CFG (0x000)  = 0x00000001
CSR_INT (0x004)  = 0x00000201   intr=1 err=0 hw_intid=0x02 sw_intid=0x00
CSR_DONE(0x024)  = 0x00000000
CSR_START(0x020) = 0x00000000
F2_LOOP=2  SB=0x10000  SZ=0x4000  SS=0x4000  ST=0x100  CTRL=0
KEEP_MASK[0..3] = 0xff9ec3ff 0xfffffc0f 0x20000074 0x00000000
IQ_EN    [0..3] = 0xf09ec3ff 0xfffffc0f 0x20000074 0x00000000
```

STATUS 跃迁轨迹（~200Hz 采样，仅记变化）：
```
t=+0.000s  STATUS=0x00000001  iter=1 busy=0 more=0 drain_wait=0   ← START 后立即可见 iter=1
t=+0.018s  STATUS=0x00050001  iter=1 busy=1 more=0 drain_wait=1   ← 进入 drain_wait 后再无变化
```

qacnt 窗口（0x058-0x0B8 原始值，B/D 两组完全相同——挂死点一致）：
```
0x058: 0x00908204 0x0250a12a 0x00000912 0x06104000
0x068: 0x0a54a000 0x04800022 0x00000000 0x02414285
0x078: 0x02448912 0x00000000 0x00042200 0x04850000
0x088: 0x00814292 0x08410204 0x00408102 0x00408102
0x098: 0x04410102 0x00090000 0x00010204 0x00000000
0x0a8: 0x00000000 0x00000000 0x00000000 0x00000000
```

## 判读（供 RTL 定位）

1. **drain_idle 条件对 keep=1 lane 永不成立**。README 描述 drain_idle = dly FIFO 空 + FSM IDLE + 信用 lane 在途 0。挂死态 busy=1（FSM 非 IDLE）与 drain_wait=1 自洽——但 **iter 已经=1 而 more=0**：看起来 FSM 在第一个 keep=1 stage 就完成了 iter0 的"发射"，随后等 drain 等死。疑似：keep=1 的 lane 在 iter0 发射后 FSM 并未真正回到 IDLE（或信用账未清零），drain_idle 永远差一项。
2. **iter=1 在 START 后 0ms 即出现**（首采样已 iter=1）——iter 计数器在重发前就已置 1，与"重发资格判定后置 iter"的预期不符，请确认 iter 更新时点。
3. **C 组（keep=0+LOOP=2）单遍 DONE 但 out0 DIFF**：keep=0 时 F2 应完全不参与（README：不写 F2 段位级等价 F1；这里写了 LOOP=2 但 keep=0 无重发资格）。out0 与 keep=0+LOOP=1 参照 DIFF 说明 ** merely 写 F2_LOOP=2 就改变了单遍行为**——请确认 keep=0 时 F2 机构是否真被完全门控。（此 DIFF 也可能是本实验参照系问题，但 B/D 挂死是硬结论。）
4. INT=0x00000201：intr=1 + hw_intid=0x02。挂死伴随中断，非静默。

## ILA 波形（4096 样本 @100MHz，trigger_now 稳态直捕）

**文件**（服务器 /home/zwz/）：
- `ila_b3_drainwait_20261117.csv` — Vivado 导出 CSV（4096 行，全部 18 探针）
- `ila_b3_drainwait_20261117.vcd` — GTKWave 用
- `ila_b3_drainwait_20261117.ila` — Vivado 原生（可回灌波形查看器）
- 捕获脚本 `_ila_capture_b3.tcl`（2021.2 语法 `eq1'b1` + `upload_hw_ila_data` 流程）

**全窗口零翻转**——18/18 探针在 4096 拍（41µs）内无任何跳变，证实纯稳态 live-lock。关键探针值：

| 探针 | 值 | 判读 |
|---|---|---|
| `dbg_smi_rdi_start` | 0 | 重发脉冲未发出（或未在窗内） |
| `dbg_glue_busy` | **1** | **全局 glue 逻辑忙=1 驻留**——与 CSR STATUS busy=1 互证 |
| `dbg_start_cnt[2:0]` | 1 | START 已消费 1 次（未重复计数） |
| `dbg_done_bitmap_27_24[3:0]` | **0** | **q24-27 全部未 done** |
| `dbg_smi_iq_vld27` / `vld25` | 0 | IQ 27/25 无有效指令流动 |
| `dbg_smi_cru_ldbaxi_v` / `stbaxi_v` | 0 | LDB/STB AXI 无活动 |
| `dbg_smi_addr_clr` | 0 | 无地址清零脉冲 |
| `dbg_queen_mem_cnt[11:0]` | 0x30c | queen RAM 有内容驻留（0x30c 拍） |
| `dbg_iq_refill[70:0]` | 0x7ffffc000000002000 | refill 状态字 |
| `dbg_smi_q27_issue[17:0]` | 0x100fb | q27 issue 端口状态 |
| `dbg_smi_lane_dyn[158:0]` | 0 | lane 动态全 0（无 lane 在跑动） |

**波形结论**：挂死稳态下引擎全面静止（无指令流、无 AXI 活动、无 lane 动态），但 `glue_busy=1` 且 `done_bitmap=0`——FSM 停在"等 drain"状态，`drain_idle` 条件因某一 keep=1 lane 的内部状态（dly FIFO/信用账/FSM 子态）未达 IDLE 而永不满足。RTL 可用 `.ila` 回灌查看器复核。

## 附带事项

- **BAR 读 0xffffffff 楔死**（与本验收无关但需备案）：bit#3 首烧后出现，v16 金样同流程复现，重启+重烧+热复位+remove/rescan 全无效；SGDMA 数据通路 + SG CSR 通路完全正常（RTL_VERSION=0x00042200 可读），生产 u280.py slv1 模式不走 BAR 故全部测试不受影响。疑似卡/槽位级 PCIe 配置空间问题，待维护窗真断电重启。验收全程走 SG 通路。
- loop=1 回归（判据 3）：v16_decode_selftest 10/10 ×2 + add 2/2 ×2，误差值与 F1/v16 金样**逐数字相同**（qkvo=0.0001221, rmsnorm_mul_weight=1.776e-05, rope_mul_cos=4.405e-05, mul_gate=2.867e-05）——bit#3 单遍路径无回归。
- F2 CSR sanity（判据 1）：LOOP/STRIDE/CTRL 写读回全字 PASS，STATUS RO 读正常，KEEP_MASK 4 字写读回 PASS。（F2_LOOP 复位值=1 为设计默认，已知。）
- 验收脚本：服务器 `/home/zwz/_f2_loop2_probe.py`（四连发判别组，可复跑）。

## 请求

1. drain_idle 等待条件在 keep=1 lane 上的不满足机制——请 RTL 用 Gate D 仿真复现（keep=union+LOOP=2，stage_2 即挂）或直查 `smi_iq_dly_queen.v` drain_idle 组合逻辑对 keep lane 的覆盖。
2. iter 计数器更新时点确认（START 后 0ms 即 iter=1）。
3. keep=0 + LOOP=2 单遍行为差异确认。
4. bit#3 修复期间如需板侧配合抓 ILA，现场可保留（当前板仍挂死态，NO_AUTO_RESET）。

---

*host 侧 · 2026-11-17*
