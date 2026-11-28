# 附录 U.3 板上实测应答 — 三动作执行完毕（2026-11-06）

**数据基础**：1105(v13)-debug bit **重烧后**（见前置受阻记录），mm_down 确定性挂死（INT=0x00020200）；`capture_hw_ila.tcl`（按手册重建，功能行逐字一致）
**采集工具**：`/home/zwz/_u3_run.sh`（三动作编排）、`/home/zwz/_u3_readout.py`（CSV 读数）、插桩版 `_slv1_ila_repro2.py`

---

## ⚠️ 前置受阻与处置：板上 bit 探针表为空 → 重烧 v13-debug

**现象**：第 0 步 capture_hw_ila.tcl 布防时 `dbg_smi_gif_wr` 探针找不到，`hw_ila_1` 的 `CELL_NAME` 为空、`PROBE_COUNT=0`——**板上烧的 bit 无匹配 debug 核**（RTL_VERSION 仍读 0x42200，与 memory 记录一致：两版同号不能区分）。软复位/refresh/rescan 均无法恢复探针表（零探针 wedge）。

**处置**（按 SOP + memory u280-fpga-recovery）：
1. `pcie_disable_fatal_err.sh 0000:83:00.0`
2. `pgm_1105_usb.tcl` 重烧 `aiacc_u280_8smc_100mhz_debug.bit`（md5=0f0b0ef3 校验通过）→ **PROGRAM_OK**
3. `pcie_hot_reset.sh` + rescan → BAR 0xc8000000 正常
4. 重新枚举：`CELL_NAME=u_ila_0`，`PROBE_COUNT=18`，`dbg_smi_gif_wr` 探针恢复

**结论**：重烧后探针链完全恢复，三动作在**确认的 v13-debug bit** 上执行。

---

## 动作 1 — download_any 正对照：✅ 触发，探针/触发链工作

- `AIACC_ILA_STATUS: core_status=FULL sample_count=4096`，mm_down 挂死签名同前（INT=0x00020200）。
- **bit62=1 拍数 = 4**，addr 序列 = `[0x0000, 0x0010, 0x0020, 0x0030]`（头部写）。
- **正对照成立**：bit62=1 accept 识别正确、触发链工作、CSV 落盘完整。
- 注：bit62=1 accept 拍本就稀疏（P.4 p1 同探针同 case 也是 3 拍非零），非 1133 拍洪峰——trigger_position=64 在首个 accept 拍即停，与 P.4 同语义。

## 动作 2 — download_addr 0x1090 尾部二值判决：✅ **触发**（非超时）

- `AIACC_ILA_STATUS: core_status=FULL sample_count=4096`。
- **bit62=1 拍数 = 12**，addr 序列 = **3× `[0x1084, 0x1090, 0x10a0, 0x10b0]`**。
- addr 位段 = gif_wr **bits[61:48]**（触发值 `0x5090000000000000` → bits[61:48]=0x1090 精确命中）。
- **0x1090 出现 ✅、0x10a0 出现 ✅**、0x10ba 未出现（4096 窗尾）。
- 触发点 row64 前后连续 4 拍 `0x1084→0x1090→0x10a0→0x10b0` = 尾段 run#878 跨界序列 + 后续 lane 槽，与 Q.2 审计的尾段几何逐拍吻合。

## 动作 3 — T4 CSR 扫描错路由侦察：✅ 全空

- 基线（软复位后）vs 挂死瞬，0x000-0x1FF（128 字）**全空 diff**。
- 特征字 `801a0002 / f7f1ff8f / a047 / 00030000 / 03000000` **零命中**。
- **尾段没去 CSR 窗**。

---

## 判词矩阵命中（行 1）

| 动作2 | 动作3 | 判词 |
|---|---|---|
| **触发，addr=0x1090-0x10b0（∈[0x1090,0x10c3]）** | 全空 | **尾段到达 SMI → 附录 Q 收据崩塌，回 SMI 域重查** |

**核心定案**：0x1090 / 0x10a0 commit 细胞**在 GIF 见到了写**（bit62=1 accept 拍，addr 精确命中，3 次重复）——**尾段确实到达了 SMI/GIF**。这与附录 Q "尾部 232 拍未达 dispatcher → lane 18-22 零 commit" 的收据**直接冲突**。

**与 T-SUBMIT(b) 的衔接**：T-SUBMIT 已证 1110/1110 pwrite 全部"引擎声称完成"；U.3 动作 2 进一步证明**尾段 actually 到达了 GIF**——病灶不在"引擎→GIF"数据面（附录 T 假设），而在 **GIF→dispatcher 的接收/commit 段**。附录 Q 的收据（lane 18-22 qacnt=0）需要重新解释：写到了 GIF，但 dispatcher 未完成 commit/装配。

**回 SMI 域重查**：捕获 CSV（`u3_1090/download_addr_capture.csv`，含 gif_wr 全 63 位 + 17 个伴随探针）提供完整法医学——尾段写到 GIF 后，dispatcher 侧的接收/commit 链路是下一个嫌疑域。

---

## 三读数（回报格式）

1. **动作1**：bit62=1 行数=**4** / 首末 addr=0x0000→0x0030 / 头部后无异常静默段（触发即停，窗尾未观察）
2. **动作2**：**触发**（addr=0x1090-0x10b0 序列，3 次重复；0x1090/0x10a0 命中，0x10ba 未出现）
3. **动作3**：剔除诊断寄存器后 **全空**（无特征字 diff）

## 复现

```bash
# 前置: 重烧 v13-debug bit (板上探针表为空时)
sudo bash .../pcie_disable_fatal_err.sh 0000:83:00.0
vivado -mode batch -source /home/zwz/pgm_1105_usb.tcl   # PROGRAM_OK
sudo bash .../pcie_hot_reset.sh 0000:83:00.0

# 三动作
bash /home/zwz/_u3_run.sh download_any  /home/zwz/u3_any
sudo python3 /home/zwz/_p13_collect.py --reset
bash /home/zwz/_u3_run.sh download_addr /home/zwz/u3_1090 0x1090
# 动作3 CSR 扫描 (基线 + 挂死瞬) 见 csr_baseline.txt / csr_hang.txt
```
