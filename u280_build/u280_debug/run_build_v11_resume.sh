#!/bin/bash
# v11b 续跑（2026-11-03）：bsub 3523 在 resolve 关口退出——10 条 queen 层级探针路径
# 用了层级分隔符 g_credit_queen/xxx，综合后 generate 作用域拍平进叶名
# （g_credit_queen.xxx 圆点），已修 probe_spec。RTL 未动 → 复用 3523 的 synth DCP，
# 只续 resolve → insert → impl（省 ~35min 重综合）。
cd /home/weizhi.zhou/u280_build_20261017/u280_debug
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
set -e
./run_debug_build.sh resolve
./run_debug_build.sh insert
./run_debug_build.sh impl
