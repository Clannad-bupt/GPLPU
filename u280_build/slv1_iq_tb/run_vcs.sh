#!/bin/bash
# tb_slv1_iq: SLV1 IQ 直写通路单元仿真（BAD-A 排查，report §14 激励复现）
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_iq_tb
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

echo "=== VCS compile ==="
vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMI \
    $SRC/SMI/smi_axi_wrapper.v \
    $SRC/SMI/smi_axi_dispatcher.v \
    $SRC/SMI/smi_ctrl_regs.v \
    $SRC/SMI/smi_iq_lsu_complete.v \
    -F $SRC/DW_axi_gs/DW_axi_gs.f \
    tb_slv1_iq.sv \
    -o simv_slv1 -l compile.log

echo "=== sim ==="
./simv_slv1 -l sim.log

echo "ALL_DONE"
