#!/bin/bash
set -e
source /ic/ibm/lsf/conf/profile.lsf
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
cd /home/weizhi.zhou/u280_build_20261017
$VIVADO_BIN -mode batch -source cdc_audit_wrfix.tcl -journal cdc_audit_wrfix.jou -log cdc_audit_wrfix.log
echo "CDC_AUDIT_SCRIPT_DONE"
