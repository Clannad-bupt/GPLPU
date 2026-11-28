#!/bin/bash
# SLV1 地址回绕修复版 bit 构建（top.v us0/us1 33b->34b）
cd /home/weizhi.zhou/u280_build_20261017/u280_debug
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
