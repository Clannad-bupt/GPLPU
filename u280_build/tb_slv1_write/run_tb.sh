#!/bin/bash
# SLV1 写通路 TB：orig（复现板签名）+ fix（验证）两变体，bsub enode 执行
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

TB=/home/weizhi.zhou/u280_build_20261017/tb_slv1_write
SRC=/home/weizhi.zhou/u280_build_20261017/u280_debug/src

run_variant () {
  local V=$1 WRAP=$2
  local W=$TB/work_$V
  rm -rf $W && mkdir -p $W && cd $W
  echo "===== [$V] vlogan ====="
  vlogan -full64 -sverilog -timescale=1ns/1ps -F $SRC/DW_axi_gs/DW_axi_gs.f $WRAP $TB/tb_smi_axi_wrapper.v -l vlogan.log > vlogan.stdout 2>&1
  echo "===== [$V] vcs elab ====="
  vcs -full64 tb_smi_axi_wrapper -o simv -l vcs.log > vcs.stdout 2>&1
  echo "===== [$V] simv ====="
  ./simv -l sim.log > sim.stdout 2>&1 || true
  echo "===== [$V] result ====="
  grep -E "TB_PASS|TB_FAIL|TB_ERR|TB_NOTE|GLOBAL WATCHDOG|SUMMARY" sim.log || true
  echo "===== [$V] B/R 统计 ====="
  grep -E "\[TB\] (B handshakes|spurious)" sim.log || true
}

VARIANTS="${1:-orig fix}"
for V in $VARIANTS; do
  if [ "$V" = orig ]; then run_variant orig $TB/smi_axi_wrapper_orig.v
  else run_variant fix $SRC/SMI/smi_axi_wrapper.v; fi
done
echo "TB_VARIANTS_DONE: $VARIANTS"
