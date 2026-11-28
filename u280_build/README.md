# U280 稀疏 RtoVR + VIN/VOUT 可迁移构建包

本包只准备源码、IP、工程和构建脚本；打包服务器上没有执行综合或实现。

## 已包含的 RTL 修复

- 恢复 GPLPU v0.1.1 的稀疏 RtoVR 连接矩阵。
- 实例化 IQ68、IQ69、IQ70，分别控制 VIN0、VIN1、VOUT0。
- `IQ_EN_IMPLEMENTED_MASK` 开放 bit68-70：
  `128'h0000_0000_3000_0077_FFFF_FFFF_FFFF_FFFF`。
- SMI CRU 映射到 `o_cru_vin0/o_cru_vin1/o_cru_vout0`。
- IQ68-70 继续使用 48-bit 固定 ABI 槽；CODE[5:0] 有效，CODE[6] 保留，
  因此没有改变 dispatcher 地址和 IQ71 之后的偏移。
- RTL 版本更新为 `0x00042200`。

目标数据路径：

```text
UR input30/31
 -> RtoVR output14/15
 -> VIN0/VIN1
 -> RtoVR input11/12
 -> RtoVR output3/4
 -> FPMUL
 -> RtoVR input3/output16
 -> VOUT0
 -> RtoVR input13/output35
 -> UVR_WDATA0
```

## 调试探针

`MARK_DEBUG + KEEP` 覆盖（2026-10-17 v4，w4f16 fp16mul 全零排错版）：

- SMI 健康/触发组：err_ldb/err_ldbaxi/err_stbaxi/ir_err、rdi_start（新稳定名
  dbg_smi_rdi_start）、smi_iq_done、IQ68-70 的 en/wri_vld/inst_vld/rdi_done、
  VIN0/VIN1/VOUT0 CRU。
- w4f16 排错组：fp16mul 的 lane0 结果 dr_fp16mul_d0、操作数 dvr_fp16mul_s0/
  s4567、加法树结果 dr_fp32addtree8to1_d、cru_fp16mul/cru_fp16mul_s0123/
  cru_fp32addtree8to1 控制字、UR bank3 写口 dina/addra。
- 上一版的 RtoVR/FPMUL/AXI/UR 观测组已探针下架（RTL 中 mark_debug 线保留，
  复测时向 probe_spec.tcl 加回条目即可）。

共 22 组、227 bit，远低于 4096-bit 总宽度。

## 目录

- `aiacc_u280_work/`：完整 RTL、XDC、Xilinx IP、Vivado 工程和源构建脚本。
- `u280_debug/`：源码预检、重新综合、探针解析、ILA 插入和实现脚本。
- `docs/`：说明文档与测试结果归档（2026-11-28 整理）：
  - `specs/`：SMI Spec、Demo 方案、RtoVR 连接关系表
  - `requirements/`：RTL 修改需求、计划与提案
  - `rtl_feedback/`：板上问题反馈 ↔ RTL 应答/裁定全链文档
  - `test_reports/`：b3/b4/b5 验收报告与板上分析
  - `test_data/`：ILA 采集 CSV

解包后必须保持这两个目录同级。

## 环境

- Vivado 2023.2
- Python 3
- rsync
- 目标器件：`xcu280-fsvh2892-2L-e`
- 建议磁盘空间不少于 30 GB

## 构建过程

```bash
cd u280_debug
export VIVADO_BIN=/path/to/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=8

# 纯文本预检，不启动 Vivado
./run_debug_build.sh preflight

# 完整构建
./run_debug_build.sh all
```

`all` 依次执行：

1. `preflight`：检查稀疏矩阵、IQ68-70、探针和工程文件。
2. `copyproj`：复制干净的综合工程到 `u280_debug/build/`。
3. `synth`：从修改后的 RTL 重新综合；工程已清除旧 top.dcp 和增量综合引用。
4. `resolve`：确认 22 组探针全部可解析。
5. `insert`：插入 ILA。
6. `impl`：执行 opt/place/route 并生成 bit/ltx。

也可分步执行：

```bash
./run_debug_build.sh preflight
./run_debug_build.sh copyproj
./run_debug_build.sh synth
./run_debug_build.sh resolve
./run_debug_build.sh insert
./run_debug_build.sh impl
```

预期输出：

```text
u280_debug/build/impl_ila/aiacc_u280_8smc_100mhz_debug.bit
u280_debug/build/impl_ila/aiacc_u280_8smc_100mhz_debug.ltx
```

上板后先读 SMI `RTL_VERSION`（偏移 `0x80`），应为 `0x00042200`；
再写 `IQ_EN2=0x70`，读回应保持 `0x70`。
