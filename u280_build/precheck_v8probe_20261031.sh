#!/bin/bash
# v8 BAD-A 二分探针预检（2026-10-31）
# 覆盖本轮全部 RTL 编辑：stb/ldb conv（DECERR 判据+sticky err+dbg 口）、
# stb_top/ldb_top（dbg 总线）、SMC_ALL（16 组 tap+实例接线）、smi_top（5 tap）、
# aiacc_top_f（5 tap）。
# vlogan 全系统抓语法；elab 四个层级抓跨层端口错接。
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

WORK=/tmp/v8probe_precheck_20261031
rm -rf $WORK && mkdir -p $WORK && cd $WORK

SRC=/home/weizhi.zhou/u280_build_20261017/u280_debug/src
FPGA=/home/weizhi.zhou/u280_build_20261017/u280_debug/fpga

echo "=== [1/6] vlogan 全系统 + fpga/top.v + hbm_axi_path.v（语法/位宽分析）==="
vlogan -full64 -sverilog -F $SRC/full_system_all.f $FPGA/hbm_axi_path.v $FPGA/top.v -l vlogan.log
echo "VLOGAN_OK"

echo "=== [2/6] 编辑文件零告警检查（Error 直接失败）==="
if grep -E "^Error|Error-\[" vlogan.log; then
    echo "VLOGAN_ERROR_FOUND"; exit 1
fi
echo "VLOGAN_LINT_OK"

echo "=== [3/6] elab stb_top（含 conv DECERR 判据+sticky err+dbg 口）==="
vcs -full64 stb_top -o simv_stb -l elab_stb.log >/dev/null
echo "ELAB_STB_OK"

echo "=== [4/6] elab ldb_top（含 conv DECERR_R 6+dbg 口）==="
vcs -full64 ldb_top -o simv_ldb -l elab_ldb.log >/dev/null
echo "ELAB_LDB_OK"

echo "=== [5/6] elab SMC_ALL（16 组 tap+u_stb/u_ldb dbg 接线）==="
vcs -full64 SMC_ALL -o simv_smc -l elab_smc.log >/dev/null
echo "ELAB_SMC_OK"

echo "=== [6/6] elab smi_top（5 组 tap）==="
vcs -full64 smi_top -o simv_smi -l elab_smi.log >/dev/null
echo "ELAB_SMI_OK"

echo "PRECHECK_ALL_PASS"
