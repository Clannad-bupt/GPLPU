#!/bin/bash
# 配置骰子修复版预检 (2026-10-31)：vlogan 全系统 + elab atcbmc300/smi_top/aiacc_top_f
# 改动文件: stb_ur_axi_conv.v(RECV_BUFFER 门控+2复位) / smi_top.v(cfg_rst 拉伸)
#           aiacc_top_f.v(smc_rst_n 接线) / hbm_0.xci(stack1 时钟 8 项)
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1
WORK=/tmp/dice_precheck_20261031
rm -rf $WORK && mkdir -p $WORK && cd $WORK
SRC=/home/weizhi.zhou/u280_build_20261017/u280_debug/src
FPGA=/home/weizhi.zhou/u280_build_20261017/u280_debug/fpga

echo "=== [1/5] vlogan 全系统 + fpga/top.v + hbm_axi_path.v ==="
vlogan -full64 -sverilog -F $SRC/full_system_all.f $FPGA/hbm_axi_path.v $FPGA/top.v -l vlogan.log
echo "VLOGAN_OK"

echo "=== [2/5] top.v 位宽告警检查 ==="
if grep -E "Warning-\[(PCWM|TMR|CWUC)" vlogan.log | grep -i "top.v"; then
    echo "WIDTH_WARN_FOUND"; exit 1
fi
echo "WIDTH_LINT_OK"

echo "=== [3/5] elab atcbmc300 ==="
vcs -full64 atcbmc300 -o simv_bmc -l elab_bmc.log >/dev/null
echo "ELAB_BMC_OK"

echo "=== [4/5] elab smi_top (cfg_rst 拉伸器) ==="
vcs -full64 smi_top -o simv_smi -l elab_smi.log >/dev/null
echo "ELAB_SMI_OK"

echo "=== [5/5] elab aiacc_top_f (smc_rst_n 接线) ==="
vcs -full64 aiacc_top_f -o simv_top -l elab_top.log >/dev/null
echo "ELAB_TOP_OK"

echo "PRECHECK_ALL_PASS"
