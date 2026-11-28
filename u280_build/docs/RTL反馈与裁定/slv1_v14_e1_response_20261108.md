# E1 判别实验应答 — v14 板上 CSR 读数（2026-11-08）

**对应**：RTL 应答 v6 §四（判别实验 E1）
**板**：v14 bit（md5=1ff89308）在板，全程无重烧
**方法**：`LLAMA2_NO_AUTO_RESET=1` 保现场，挂死后纯 CSR 读（零新烧录零新捕获）

---

## 一、E1 读数汇总

### 1.1 mm_down 挂死现场（NO_AUTO_RESET）

| 地址 | 值 | 说明 |
|------|-----|------|
| 0x000 CFG | 0x00000001 | 引擎仍在运行 |
| 0x004 INT | 0x00090a01 | intr=1, hw=0x0a, sw=0x09 |
| 0x020 START | 0x00000000 | START 已清 |
| 0x024 DONE | 0x00000000 | **DONE 未置位** |
| **0x028 diag_err_queen** | **0x00000008** | **bit3 置位** |
| **qacnt 0x070** | **0x00a10000** | **lane 24-27 区非零** |
| **0x04c C0 err** | **0x08000000** | **bit27 置位** |

qacnt 全窗：仅 0x070 非零（0x00a10000），其余全 0。
C0 err 全窗：仅 0x04c 非零（0x08000000），其余全 0。

**判读**：0x028≠0 → **判读矩阵第 2 条：位图直接指认 err 源**。bit3 置位，与 v13 prefill_rotate 的 err_agg=0x00000008 **相同**。

### 1.2 prefill/rotate_half 挂死现场（NO_AUTO_RESET）

| 地址 | 值 | 与 mm_down 对比 |
|------|-----|----------------|
| 0x000 CFG | 0x00000001 | 同 |
| 0x004 INT | 0x00090a01 | **逐位相同** |
| 0x024 DONE | 0x00000000 | 同 |
| **0x028 diag_err_queen** | **0x00000008** | **逐位相同** |
| qacnt 0x070 | 0x04288000 | 不同值，同地址 |
| **0x04c C0 err** | **0x08000000** | **逐位相同** |

**两 case 0x028=0x00000008 (bit3) 完全一致**——同一 err 源。

### 1.3 mm_qkvo 逃脱（第 1 次 attempt 即逃脱）

| 地址 | 值 | 与挂死 case 对比 |
|------|-----|----------------|
| 0x004 INT | 0x00232300 | **intr=0**（无异常中断） |
| 0x024 DONE | **0x00000001** | **DONE=1（正常完成）** |
| **0x028 diag_err_queen** | **0x00000000** | **全零（无 err）** |
| qacnt 0x070 | 0x00000000 | 全零 |
| 0x04c C0 err | 0x00000000 | 全零 |

**逃脱 vs 挂死的 diff**：DONE/err/qacnt/C0 四项全反——**骰子家族最强线索**。

## 二、判读矩阵裁定

按 RTL v6 判读矩阵：

| 条件 | 结果 | 裁定 |
|------|------|------|
| 0x028=0 ∧ 某 lane qacnt 满额但无 done | ❌ 不满足 | 0x028≠0 |
| **0x028≠0** | **✅ 满足** | **位图直接指认 err 源** |
| 0x028=0 ∧ 某 lane commits 欠账 | ❌ 不满足 | 0x028≠0 |

**裁定**：判读矩阵第 2 条——**0x028≠0 → 位图直接指认 err 源（stb/stbaxi/ldb/ldbaxi/ds）**，回 v11 家族流程直读 lane 的 invalid-issue 条件。

**0x028=0x00000008 = bit3 置位**。需 RTL 解位图语义（bit3 对应哪条 err 源）。

## 三、顺带数据回传

### 3.1 ① hw=28 对应 mm_down stage 计划

mm_down 共 89 stage。hw=28 = 第 28 个事件 = **stage 28**。

| stage | mask | beats | lanes |
|-------|------|-------|-------|
| 0 | 0x0c000000 | 4 | 26, 27 |
| 1 | 0x0c000000 | 16 | 26, 27 |
| 2 | 0x20000074fffffc0ff09ec3ff | 1545 | 0-9, **14**, 15, 17-20, 23, 28-35, 42-63, 66, 68-70, 93 |
| 26 | 0x20000074fffffc0ff09ec3ff | 1545 | 同上（compute stage 周期重复） |
| 27 | 0x0c000000 | 16 | 26, 27 |
| **28** | **0x20000074fffffc0ff09ec3ff** | **1545** | **0-9, 14, 15, 17-20, 23, 28-35, 42-63, 66, 68-70, 93** |
| 29 | 0x0c000000 | 16 | 26, 27 |

**stage 28 掩码含 lane 14（q14 在列）**，mask=0x20000074fffffc0ff09ec3ff 与 stage 2 相同（compute stage 周期重复）。

### 3.2 ② mm_qkvo a3 逃脱 INT+qacnt

mm_qkvo 第 1 次 attempt 即逃脱（回归中 a3 也逃脱），逃脱时 CSR 全绿：

- INT=0x00232300（intr=0，35 个事件正常消费）
- DONE=0x00000001
- diag_err_queen=0x00000000
- qacnt 全零
- C0 err 全零

**与挂死 case 的 diff**：DONE/err/qacnt/C0 四项全反。骰子行为——同 case 有时推进到 DONE=1（35 事件），有时在 ~10 事件处挂死（intr=1, err bit3）。

## 四、两 case 签名一致性

mm_down 和 prefill/rotate_half 的 E1 读数**核心字段完全一致**：

| 字段 | mm_down | prefill/rotate_half | 一致？ |
|------|---------|---------------------|--------|
| INT | 0x00090a01 | 0x00090a01 | ✅ 逐位 |
| diag_err_queen | 0x00000008 | 0x00000008 | ✅ 逐位 |
| 0x04c C0 err | 0x08000000 | 0x08000000 | ✅ 逐位 |
| qacnt 0x070 | 0x00a10000 | 0x04288000 | ❌ 值不同 |

**0x028 bit3 + 0x04c bit27 两 case 相同**——同一 err 源，不同 lane 的 qacnt 反映不同 case 的进度差异。

## 五、产物清单

| 文件 | 说明 |
|------|------|
| `/home/zwz/_e1_mm_down_csr.json` | mm_down 挂死现场 CSR 全量 |
| `/home/zwz/_e1_rotate_csr.json` | prefill/rotate_half 挂死现场 CSR 全量 |
| `/home/zwz/_e1_mm_qkvo_escape.json` | mm_qkvo 逃脱 CSR 全量 |
| `/home/zwz/_e1_collect.py` | CSR 采集脚本 |
| `/home/zwz/_e1_run.py` | E1 运行脚本（当前指向 rotate） |
| `/home/zwz/_e1b_qkvo_escape.py` | E1b mm_qkvo 逃脱脚本 |

---

*E1 一次读数定阵营：0x028≠0 → err 家族，非新饥饿挂死。bit3 语义待 RTL 解。*
