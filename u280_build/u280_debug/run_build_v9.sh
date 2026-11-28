#!/bin/bash
# v9 bit 构建：§25 CSR 修复（dispatcher/ctrl_regs/smi_top）+ §27 信用链探针 17 组
# 判读表见 slv1_bada_rtl_verdict_20261101.md 附录 C.3
cd /home/weizhi.zhou/u280_build_20261017/u280_debug
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
