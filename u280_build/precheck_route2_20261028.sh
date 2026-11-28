#!/bin/bash
# 路线②预检：packer 删除 + BMC MST0_SLV1 打开后的语法/详细化检查
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

WORK=/tmp/route2_precheck_20261028
rm -rf $WORK && mkdir -p $WORK && cd $WORK

SRC=/home/weizhi.zhou/u280_build_20261017/u280_debug/src

echo "=== [1/3] vlogan 全系统语法分析（含改动后的 smi_top.v / atcbmc300_config.vh）==="
vlogan -full64 -sverilog -F $SRC/full_system_all.f -l vlogan.log
echo "VLOGAN_OK"

echo "=== [2/3] elab atcbmc300（MST0_SLV1=1 连通性详细化）==="
vcs -full64 atcbmc300 -o simv_bmc -l elab_bmc.log >/dev/null
echo "ELAB_BMC_OK"

echo "=== [3/3] elab smi_top（packer 直通详细化）==="
vcs -full64 smi_top -o simv_smi -l elab_smi.log >/dev/null
echo "ELAB_SMI_OK"

echo "PRECHECK_ALL_PASS"
