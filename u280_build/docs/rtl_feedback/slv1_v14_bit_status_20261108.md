# v14 bit 板上验收现状（2026-11-08）

**bit**: `aiacc_u280_8smc_100mhz_debug.bit` md5=`1ff89308d4cd63d3ce7aa49b2e464084`
**来源**: `/home/zwz/u280_8G_8smc_v14/`（LSF job 6311 @ enode6，v14-minimal 构建令）
**修复目标**: bug#22 — `smi_iq_inst_queen.v` q14（全设计唯一 EXTRA_DATA lane）jump-end 末槽豁免（`w_req_served`/`w_hold_serve` 两行条件）
**测试方**: host 侧（zwzbupt-1021），2026-11-08 12:00-12:40

---

## 1. 烧录流程（SOP 全程合规）

| 步骤 | 操作 | 结果 |
|------|------|------|
| 前置 | 清理残留 hw_server（PID 79690，23h 旧进程） | ✅ |
| 前置 | lsusb 确认 FT4232H 在、lspci 确认 83:00.0 在 | ✅ |
| Step 1 | `sudo pcie_disable_fatal_err.sh 0000:83:00.0` | ✅ Disabling fatal error reporting |
| Step 2 | `vivado -mode batch -source pgm_1108v14_usb.tcl` | ✅ **PROGRAM_OK**（41s），2 HBM + 1 ILA core |
| Step 3 | `sudo pcie_hot_reset.sh 0000:83:00.0` | ✅ xdma 绑定、Mem+ BusMaster+ |
| Step 4 | 验证 RTL_VERSION + 最小 probe | ✅ 0x00042200、decode/rsqrt 位精确 PASS |

## 2. 功能回归（_slv1_opt_probe.py，子进程隔离，8 case×3 attempt）

### 2.1 结果总表

| case | 结果 | 挂死签名 | 对比 v13(1105) |
|------|------|----------|----------------|
| decode/rsqrt | ✅ **2/2 PASS** | — | 同 |
| decode/rotate_half | ✅ **2/2 PASS** | — | 同 |
| decode/reduce_mean | ✅ **2/2 PASS** | — | 同（v13 也是 2/2） |
| decode/mm_qkvo | ⚠️ **骰子**（a1/a2 挂，a3 逃脱 2/2 PASS） | intr=1/hw=sw+1 | v13 也是骰子 |
| prefill/rotate_half | ❌ **0/3 确定性挂** | intr=1/hw=sw+1 | v13 也是 0/3 挂 |
| prefill/reduce_mean | ❌ **0/3 确定性挂** | intr=1/hw=sw+1 | v13 是 1过2挂（骰子） |
| decode/mm_down | ❌ **0/3 确定性挂** | intr=1/hw=sw+1 | v13 也是 0/3 挂 |
| prefill/mm_qkvo_m16 | ❌ **0/3 确定性挂** | intr=1/hw=sw+1 | v13 也是 0/3 挂 |

### 2.2 挂死签名详情

所有挂死 case 统一签名 **`intr=1, err=0, hw_intid=sw_intid+1, DONE=0`**：

| case | attempt | INT 值 | hw_intid |
|------|---------|--------|----------|
| prefill/rotate_half | a1 | 0x00020301 | 0x03 |
| | a2 | 0x00000101 | 0x01 |
| | a3 | 0x00000101 | 0x01 |
| prefill/reduce_mean | a1 | 0x00888901 | 0x89 |
| | a2 | 0x004b4c01 | 0x4c |
| | a3 | 0x00c4c501 | 0xc5 |
| decode/mm_down | a1 | 0x001f2001 | 0x20 |
| | a2 | 0x001d1e01 | 0x1e |
| | a3 | 0x001b1c01 | 0x1c |
| | **独立复跑** | **0x001b1c01** | **0x1c（与 a3 逐位一致）** |
| prefill/mm_qkvo_m16 | a1 | 0x00cccd01 | 0xcd |
| | a2 | 0x008b8c01 | 0x8c |
| | a3 | 0x008b8c01 | 0x8c |
| decode/mm_qkvo | a1 | 0x00111201 | 0x12 |
| | a2 | 0x00090a01 | 0x0a |
| | a3 | **逃脱**（397.6ms PASS） | — |

### 2.3 与 v13 挂死签名的关键差异

**v13(1105)**：挂死签名 `intr=0, 0x00020200`（首个 compute stage 零推进）
**v14(1108)**：挂死签名 `intr=1, hw=sw+1`（queen invalid-issue 中断，v11 家族回归）

签名从 v13 的 intr=0 变回 intr=1 家族，说明 queen 的 invalid-issue 中断路径在 v14 中重新激活（v13 的 F1 修复被 v14 的 q14 修改影响，或 v14 的 bug#22 修复引入了新的 queen 行为）。

## 3. 确定性确认（复位重测铁律）

mm_down 在回归 3/3 全挂后，额外做了一次**独立复位+单跑**：

- 板子复位到全 0 → 单跑 mm_down → **同样挂死**
- 挂死签名 `INT=0x001b1c01` 与回归第 3 次 attempt **逐位一致**
- **4/4 确定性挂死确认**，排除骰子

## 4. 与交付文档验收协议的对照

交付文档（`slv1_v14_bit_delivery_20261108.md`）验收协议三条：

| 判据 | 状态 | 说明 |
|------|------|------|
| k11(q14) hold 第 11 段不再锁存 | **未验证** | 需 ILA 捕获（rdi_start 触发） |
| s≈686 批次 done 广播纳入 k11（done_bitmap bit14 置位） | **未验证** | 需 ILA 捕获 |
| 整 case DONE=1 通过 | **❌ 未通过** | 功能回归 4 case 确定性挂死（DONE=0） |

**第三条已失败**（功能层面 DONE=0），前两条的 ILA 验证意义有限（挂死 case 的 queen 在 invalid-issue 后停摆，done_bitmap 不会推进）。

## 5. 挂组跨 bit 身份不变

| case | v12(1104) | v13(1105) | v14(1108) |
|------|-----------|-----------|-----------|
| prefill/rotate_half | ❌ 挂 | ❌ 挂 | ❌ 挂 |
| prefill/reduce_mean | ❌ 挂 | ⚠️ 骰子 | ❌ 挂 |
| decode/mm_down | ❌ 挂 | ❌ 挂 | ❌ 挂 |
| prefill/mm_qkvo_m16 | ❌ 挂 | ❌ 挂 | ❌ 挂 |

**4 case 跨 3 版 bit 挂组身份零变化**，case 相关 RTL 缺陷主成分不变。

## 6. 板态

- v14 在板，回归后 CFG/INT/DONE 全 0，**无 wedge**
- 现场已清理，可随时做 ILA 捕获或其他实验
- 烧录日志/回归日志：`/home/zwz/_v14_regression3.log`、`_v14_mmdown_retest.log`

## 7. 初步判读

1. **bug#22 修复未生效或未覆盖到挂组 case 的根因**。q14 末槽豁免修复针对的是 `w_req_served`/`w_hold_serve` 的 EXTRA_DATA 闸条件，但挂组 4 case 的 queen invalid-issue 中断路径（intr=1/hw=sw+1）与 q14 的 jump-end 问题不是同一条路径。
2. **签名回归**：v13 的 F1 修复把挂死从 intr=1 钉成 intr=0（0x00020200），v14 又回到 intr=1。这说明 v14 的 q14 修改可能影响了 queen 的中断上报行为（invalid-issue 重新激活），或者 v14 构建中 F1 的行为被 q14 修改间接改变。
3. **挂组 4 case 的根因与 q14 jump-end 无关**——q14 是 EXTRA_DATA lane，但挂组 case 的 mask 不含 EXTRA_DATA lane（LDB 0xc000000 = q26/q27）。bug#22 修复范围不覆盖挂组。

---

*报告 md5 待填，双端同步后回填*
