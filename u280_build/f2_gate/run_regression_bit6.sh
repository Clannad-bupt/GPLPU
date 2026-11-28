#!/bin/bash
# bit#6 (fix#5 mode1 循环解禁) 全门禁回归 —— 2026-11-18
# 源树 = aiacc_u280_work/src/SMI（smi_ctrl_regs.v 已含 fix#5）
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src/SMI
G=/home/weizhi.zhou/u280_build_20261017/f2_gate
cd $G
source /ic/tools/modules/init/bash
module load vcs/W-2024.09-SP1

R=$G/regression_bit6.log
: > $R
pass=0; fail=0

run_case() {  # name, simv, plusargs
  local name=$1 sim=$2 args=$3
  echo "=== [$name] $(date '+%T') ===" >> $R
  ./$sim $args -l run_bit6_${name}.log > /dev/null 2>&1
  if grep -qE "GATE_J_REPRO|GATE_J_SUPP|GATE_J_FIX_OK|GATE_J_REG_OK|GATE_J_L3_OK|TB_PASS|GATE_H_PASS|GATE_E_NO_REPRO|GATE_G_NO_REPRO|CLEAN" run_bit6_${name}.log; then
    echo "PASS $name" >> $R; pass=$((pass+1))
  else
    echo "FAIL $name" >> $R; fail=$((fail+1))
  fi
}

echo "#### Gate A 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit6_A $SRC/smi_iq_iic.v tb_f2_iic.v -o simv_bit6_A -l compile_bit6_A.log > /dev/null 2>&1
run_case A_qkvo   simv_bit6_A "+BEATS=qkvo_ldbaxi_beats.hex +STB=qkvo_stbaxi_beats.hex"
run_case A_gateup simv_bit6_A "+BEATS=gate_up_ldbaxi_beats.hex +STB=gate_up_stbaxi_beats.hex"

echo "#### Gate C 全系统 elaboration $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=$G/csrc_bit6_C -f full_system_all.f -o $G/simv_bit6_C -l compile_bit6_C.log > /dev/null 2>&1
if ! grep -qE "Error|error:" compile_bit6_C.log; then
  echo "PASS C_elab" >> $R; pass=$((pass+1))
else
  echo "FAIL C_elab" >> $R; fail=$((fail+1)); grep -m5 -E "Error" compile_bit6_C.log >> $R
fi

echo "#### Gate D 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit6_D $SRC/smi_iq.v $SRC/smi_iq_iic.v $SRC/smi_iq_inst_queen.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_lsu_complete.v $SRC/smi_ctrl_regs.v tb_f2_sys.v -o simv_bit6_D -l compile_bit6_D.log > /dev/null 2>&1
run_case D_v1 simv_bit6_D "+VARIANT=1"

echo "#### Gate E 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit6_E $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_inst_queen.v $SRC/smi_iq_lsu_complete.v tb_f2_gateE.v -o simv_bit6_E -l compile_bit6_E.log > /dev/null 2>&1
run_case E simv_bit6_E ""

echo "#### Gate G 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit6_G $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_inst_queen.v tb_f2_gateG.v -o simv_bit6_G -l compile_bit6_G.log > /dev/null 2>&1
run_case G_k14    simv_bit6_G "+MODE=0 +REPUSH=1"
run_case G_k14nrp simv_bit6_G "+MODE=0 +REPUSH=0"
run_case G_u2     simv_bit6_G "+MODE=1 +REPUSH=1"
run_case G_u2nrp  simv_bit6_G "+MODE=1 +REPUSH=0"

echo "#### Gate H 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit6_H $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_inst_queen.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_lsu_complete.v tb_f2_gateH.v -o simv_bit6_H -l compile_bit6_H.log > /dev/null 2>&1
run_case H_b10000  simv_bit6_H "+SB=00010000 +SZ=00010000 +SS=00010000"
run_case H_distinct simv_bit6_H "+SB=00010000 +SZ=00004000 +SS=00002000"
run_case H_norepush simv_bit6_H "+REPUSH=0"

echo "#### Gate I 编译 $(date '+%T')" >> $R
vcs -full64 -sverilog -v2k_generate -timescale=1ns/1ps -Mdir=csrc_bit6_I $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_inst_queen.v $SRC/smi_ds_t.v tb_f2_gateI.v -o simv_bit6_I -l compile_bit6_I.log > /dev/null 2>&1
run_case I_U0 simv_bit6_I "+SEQ=1 +SUP=0"
run_case I_U3 simv_bit6_I "+SEQ=1 +SUP=3"
run_case I_K0 simv_bit6_I "+SEQ=0 +SUP=0 +LAT=160"
run_case I_K2 simv_bit6_I "+SEQ=0 +SUP=2 +LAT=160"

echo "#### Gate J（已跑，复跑确认） $(date '+%T')" >> $R
vcs -full64 -sverilog -timescale=1ns/1ps -Mdir=csrc_bit6_J $SRC/smi_ctrl_regs.v $SRC/smi_iq.v $SRC/smi_iq_inst_queen.v $SRC/smi_iq_iic.v $SRC/smi_iq_dly_queen.v $SRC/smi_iq_lsu_complete.v tb_f2_gateJ.v -o simv_bit6_J -l compile_bit6_J.log > /dev/null 2>&1
run_case J_fix1 simv_bit6_J "+EXPECT=2"
run_case J_reg0 simv_bit6_J "+EXPECT=3"
run_case J_l3fix simv_bit6_J "+EXPECT=4"   # b6 §3 判别：LOOP=3 pass0=+0/pass1=+1S/pass2=+2S

echo "#### 汇总 $(date '+%T')" >> $R
echo "REGRESSION_BIT6: pass=$pass fail=$fail" >> $R
cat $R
