# v14 bit 交付 —— bug#22 q14 jump-end 末槽豁免修复，构建全收敛

**日期**：2026-11-08　**对应**：RTL 应答 v5（v14-minimal 构建令）
**包**：`public/v14_bit_20261108/`

| 文件 | md5 |
|---|---|
| aiacc_u280_8smc_100mhz_debug.bit | `1ff89308d4cd63d3ce7aa49b2e464084` |
| aiacc_u280_8smc_100mhz_debug.ltx | `c47d27f0c04042d4a8531da0de19eea5` |
| capture_hw_ila.tcl（与 v13 交付同一份，`6fb67bb0`） | `6fb67bb0a096803e6a7b9d4f0e58aa99` |

## 构建报告

- **LSF job 6311** @ enode6，00:53 提交 → 04:51 完成（~4h，`run_build_v14.sh all` = preflight → copyproj → synth → resolve → insert → impl，v13 同脚本仅两处 pin 更新）。
- **时序**：`setup_ws=+0.023 / hold_ws=+0.009`（DBG_IMPL_OK），全收敛，0 Error。
- **RTL 变更**：仅 `smi_iq_inst_queen.v` 一个文件两行条件（v14 gatefix，`b496e33`→`f36b0ed`）——`w_req_served`/`w_hold_serve` 的 EXTRA_DATA 闸加末槽豁免，仅 q14（全设计唯一 EXTRA_DATA lane）生效，其余 93 lane 逻辑逐位不变。单元仿真 4/4 金样已过（基线挂死复现 + 补丁 rdi_done 升起，见 v5）。
- **探针集**：v13 原样不动——ltx probe/netName 列表已 JSON 解析逐名核对 **18 组全同**（ltx 文件 md5 不同仅因构建元数据）。C1/C2 捕获脚本与触发模式**零改动直接复用**。

## 烧板验收协议（复位重测 ≥2 次铁律）

1. 烧 v14 → 复位 → 单发 stage2 → arm **rdi_start 触发模式**（v13 流程原样）；
2. 判读三条：
   - **k11(q14) hold 第 11 段不再锁存**（s≈340 一带 hold 不升或升起即释放）；
   - **s≈686 批次 done 广播纳入 k11**（done_bitmap bit14 置位）；
   - **整 case DONE=1 通过**；
3. 旁证：qacnt lane14=65 不变；q93=48 不变。

三条全过即 bug#22 终案坐实；任一不过请保留现场（NO_AUTO_RESET）回传捕获，RTL 侧按 lane_dyn 回炉。

**v13 挂死现场请保留至 v14 验收完成。**
