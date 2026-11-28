#!/bin/bash
# bit #8 构建（2026-11-21）：0x110/0x114 CSR 译码 lane 修正。
#   bit#7 基线 + 1 文件改动（smi_ctrl_regs.v，净 2 行）。
#
#   根因（bit#7 板验收 §4 判据 A FAIL）：0x110/0x114 译码错接 we[2]/we[3]，
#   而硬件字 lane 约定 = addr[3:2]（dispatcher 按 gif_wstrb 字节段分 we），
#   host 自然 lane 写（0x110→lane0 / 0x114→lane1）全被丢 → 读回恒 0。
#   Gate B 单元 TB 与 RTL 同错接 → 单元级自证盲区（host 教训）。
#
#   修正（smi_ctrl_regs.v 两行）：
#     wr_f2_bankstr: cfg_reg_we[2] → cfg_reg_we[0]，取 wdata_l0[15:0]（0x110）
#     wr_f2_accmode: cfg_reg_we[3] → cfg_reg_we[1]，取 wdata_l1[0]    （0x114）
#   机制侧（bit#7 判据 B 全绿：补丁积/LOOP=8/20 字节级）零改动 —— iic/iq/top
#   逐 md5 与 bit#7 相同。
#
#   仿真门（dnode28 VCS 2026-11-21，regression_bit8 全绿）：
#     Gate L（新，host §7.2 板级可见判据）：TB AXI4 主模型 → 真 wrapper（含
#       DW_axi_gs）→ 真 dispatcher（wstrb→we 在此层）→ 真 ctrl_regs + smi_top
#       读回采样逐字复制。写 0x110=512 AXI 读回 512 / 写 0x114=1 读回 1 /
#       513→513 / 既有段（0x0F0/0x0F4/0x0E0/0x108）同通路 / 负 lane（0x110 经
#       lane2 / 0x114 经 lane3 必须不写）/ reset_smi 清 0 / 补丁积真通路
#       （全 CSR 经 AXI 编程，LOOP=3 逐界 0/512/1024 + 新 launch 清零）。
#     Gate B B0-B8 TB_PASS（lane 修正后含负 lane 位）；Gate C 全系统
#       elaboration 0 Error（full_system_all.f，本源树）；A/D/E/G/H/I/J/K
#       与 bit#7 基线逐项相同（G_k14nrp 按 = 板签名复现门，非回归门）。
#
#   改动面（vs bit #7）：smi_ctrl_regs.v 仅此一文件（md5 dfec8f15…）。
# enode 陈旧文件闸：bsub 作业先轮询 11 个文件的 md5，全对上才开工，
#   最多等 20 分钟，对不上大声失败（防 3670 白跑一综合型事故）。
set -euo pipefail
ROOT=/home/weizhi.zhou/u280_build_20261017

declare -A PIN=(
  [aiacc_u280_work/src/SMI/smi_axi_dispatcher.v]=e69657e6e721a6601b0cbaa4e6b8df80
  [aiacc_u280_work/src/SMI/smi_iq_dly_queen.v]=7265e735cb69abffad914d9c86d74f8f
  [aiacc_u280_work/src/SMI/smi_iq_inst_queen.v]=47d9087258b21703627e891903e6ec72
  [aiacc_u280_work/src/SMI/smi_iq_iic.v]=75ae9eca99a303bdd27be5970fd0912e
  [aiacc_u280_work/src/SMI/smi_iq.v]=c415979f4b48ecda214d263a0fe5346d
  [aiacc_u280_work/src/SMI/smi_top.v]=44d85b0281bb41e5e982e8b4d8b6e5fa
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=dfec8f158697c2508aac999c4835e959
  [aiacc_u280_work/src/SMI/smi_ds_t.v]=26946c6b4e9b5fa9a45c8adee28394f1
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=6fb67bb0a096803e6a7b9d4f0e58aa99
)

echo "[r2l0-bit8-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[r2l0-bit8-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[r2l0-bit8-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[r2l0-bit8-gate] $(date '+%F %T') all 11 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
