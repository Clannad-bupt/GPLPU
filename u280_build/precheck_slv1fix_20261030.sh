#!/bin/bash
# SLV1 地址回绕修复预检（2026-10-30 二轮）：top.v us0/us1 33b->34b（BMC_US_ADDR_WIDTH）
# 在 route2 预检基础上增加 fpga/top.v + hbm_axi_path.v 的 vlogan 分析
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

WORK=/tmp/slv1fix_precheck_20261030
rm -rf $WORK && mkdir -p $WORK && cd $WORK

SRC=/home/weizhi.zhou/u280_build_20261017/u280_debug/src
FPGA=/home/weizhi.zhou/u280_build_20261017/u280_debug/fpga

echo "=== [1/4] vlogan 全系统 + fpga/top.v + hbm_axi_path.v（语法/位宽分析）==="
vlogan -full64 -sverilog -F $SRC/full_system_all.f $FPGA/hbm_axi_path.v $FPGA/top.v -l vlogan.log
echo "VLOGAN_OK"

echo "=== [2/4] top.v 位宽告警检查（us0/us1 拼接应零告警）==="
if grep -E "Warning-\[(PCWM|TMR|CWUC)" vlogan.log | grep -i "top.v"; then
    echo "WIDTH_WARN_FOUND"; exit 1
fi
echo "WIDTH_LINT_OK"

echo "=== [3/4] elab atcbmc300 ==="
vcs -full64 atcbmc300 -o simv_bmc -l elab_bmc.log >/dev/null
echo "ELAB_BMC_OK"

echo "=== [4/4] elab smi_top ==="
vcs -full64 smi_top -o simv_smi -l elab_smi.log >/dev/null
echo "ELAB_SMI_OK"

echo "PRECHECK_ALL_PASS"
