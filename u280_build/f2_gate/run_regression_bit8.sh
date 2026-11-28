#!/bin/bash
# bit#8 (0x110/0x114 CSR lane 修正) 全门禁回归 —— 2026-11-21
# 源树 = aiacc_u280_work/src/SMI（smi_ctrl_regs.v we[0]/we[1] 修正 + 既有三补丁点）
# 新增 Gate L：wrapper+dispatcher+ctrl_regs 全真通路 CSR 门（host §7.2 判据）
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src/SMI
S=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src
G=/home/weizhi.zhou/u280_build_20261017/f2_gate
cd $G
source /ic/tools/modules/init/bash
module load vcs/W-2024.09-SP1

R=$G/regression_bit8.log
: > $R
pass=0; fail=0

run_case() {  # name, simv, plusargs
  local name=$1 sim=$2 args=$3
  echo "=== [$name] $(date '+%T') ===" >> $R
  ./$sim $args -l run_bit8_${name}.log > /dev/null 2>&1
  if grep -qE "TB_PASS|GATE_J_REPRO|GATE_J_SUPP|GATE_J_FIX_OK|GATE_J_REG_OK|GATE_J_L3_OK|GATE_H_PASS|GATE_E_NO_REPRO|GATE_G_NO_REPRO|CLEAN" run_bit8_${name}.log; then
    echo "PASS $name" >> $R; pass=$((pass+1))
  else
    echo "FAIL $name" >> $R; fail=$((fail+1))
  fi
}

echo "#### Gate A（25/27 HBM 补丁不回归位） 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit8_A $SRC/smi_iq_iic.v tb_f2_iic.v -o simv_bit8_A -l compile_bit8_A.log > /dev/null 2>&1
run_case A_qkvo   simv_bit8_A "+BEATS=qkvo_ldbaxi_beats.hex +STB=qkvo_stbaxi_beats.hex"
run_case A_gateup simv_bit8_A "+BEATS=gate_up_ldbaxi_beats.hex +STB=gate_up_stbaxi_beats.hex"

echo "#### Gate B（ctrl_regs 含 B8 bank 窗 lane 修正） 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit8_B $SRC/smi_ctrl_regs.v tb_f2_ctrl.v -o simv_bit8_B -l compile_bit8_B.log > /dev/null 2>&1
run_case B_all simv_bit8_B ""

echo "#### Gate C 全系统 elaboration $(date '+%T')" >> $R
# full_system_all.f 内路径相对该文件目录（-f 按调用 CWD 解析）→ 必须 cd src 编译
( cd $S && vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=$G/csrc_bit8_C -f full_system_all.f -o $G/simv_bit8_C -l $G/compile_bit8_C.log > /dev/null 2>&1 )
if ! grep -qE "Error|error:" $G/compile_bit8_C.log; then
  echo "PASS C_elab" >> $R; pass=$((pass+1))
else
  echo "FAIL C_elab" >> $R; fail=$((fail+1)); grep -m5 -E "Error" $G/compile_bit8_C.log >> $R
fi

echo "#### Gate D 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit8_D $SRC/smi_iq.v $SRC/smi_iq_iic.v $SRC/smi_iq_inst_queen.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_lsu_complete.v $SRC/smi_ctrl_regs.v tb_f2_sys.v -o simv_bit8_D -l compile_bit8_D.log > /dev/null 2>&1
run_case D_v1 simv_bit8_D "+VARIANT=1"

echo "#### Gate E 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit8_E $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_inst_queen.v $SRC/smi_iq_lsu_complete.v tb_f2_gateE.v -o simv_bit8_E -l compile_bit8_E.log > /dev/null 2>&1
run_case E simv_bit8_E ""

echo "#### Gate G 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit8_G $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_inst_queen.v tb_f2_gateG.v -o simv_bit8_G -l compile_bit8_G.log > /dev/null 2>&1
run_case G_k14    simv_bit8_G "+MODE=0 +REPUSH=1"
run_case G_k14nrp simv_bit8_G "+MODE=0 +REPUSH=0"
run_case G_u2     simv_bit8_G "+MODE=1 +REPUSH=1"
run_case G_u2nrp  simv_bit8_G "+MODE=1 +REPUSH=0"

echo "#### Gate H 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit8_H $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_inst_queen.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_lsu_complete.v tb_f2_gateH.v -o simv_bit8_H -l compile_bit8_H.log > /dev/null 2>&1
run_case H_b10000  simv_bit8_H "+SB=00010000 +SZ=00010000 +SS=00010000"
run_case H_distinct simv_bit8_H "+SB=00010000 +SZ=00004000 +SS=00002000"
run_case H_norepush simv_bit8_H "+REPUSH=0"

echo "#### Gate I 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -v2k_generate -timescale=1ns/1ps -Mdir=csrc_bit8_I $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_inst_queen.v $SRC/smi_ds_t.v tb_f2_gateI.v -o simv_bit8_I -l compile_bit8_I.log > /dev/null 2>&1
run_case I_U0 simv_bit8_I "+SEQ=1 +SUP=0"
run_case I_U3 simv_bit8_I "+SEQ=1 +SUP=3"
run_case I_K0 simv_bit8_I "+SEQ=0 +SUP=0 +LAT=160"
run_case I_K2 simv_bit8_I "+SEQ=0 +SUP=2 +LAT=160"

echo "#### Gate J 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit8_J $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_inst_queen.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_lsu_complete.v tb_f2_gateJ.v -o simv_bit8_J -l compile_bit8_J.log > /dev/null 2>&1
run_case J_fix1 simv_bit8_J "+EXPECT=2"
run_case J_reg0 simv_bit8_J "+EXPECT=3"
run_case J_l3fix simv_bit8_J "+EXPECT=4"

echo "#### Gate K（路线二三补丁点） 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit8_K $SRC/smi_iq_iic.v tb_f2_gateK.v -o simv_bit8_K -l compile_bit8_K.log > /dev/null 2>&1
run_case K_all simv_bit8_K ""

echo "#### Gate L（全真通路 CSR 门——bit8 新增） 编译 $(date '+%T')" >> $R
# -F DW_axi_gs/DW_axi_gs.f 内是相对路径 → 必须 cd src 编译
( cd $S && vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=$G/csrc_bit8_L +incdir+SMI -F DW_axi_gs/DW_axi_gs.f SMI/smi_axi_wrapper.v SMI/smi_axi_dispatcher.v SMI/smi_ctrl_regs.v $G/tb_f2_gateL.v -o $G/simv_bit8_L -l $G/compile_bit8_L.log > /dev/null 2>&1 )
if [ -x $G/simv_bit8_L ] && ! grep -qE "^Error" $G/compile_bit8_L.log; then
  run_case L_all simv_bit8_L ""
else
  echo "FAIL L_compile" >> $R; fail=$((fail+1)); grep -m5 -E "^Error" $G/compile_bit8_L.log >> $R
fi

echo "#### 汇总 $(date '+%T')" >> $R
echo "REGRESSION_BIT8: pass=$pass fail=$fail" >> $R
cat $R
