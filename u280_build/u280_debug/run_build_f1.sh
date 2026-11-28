#!/bin/bash
# F1 bit #1 构建（2026-11-15）：keep-mask —— v16 基线 + 4 文件改动。
#   F1 = IQ_KEEP_MASK（0x0E0-0x0EC，bit=lane，keep=1 时 rdi_done 不清
#   r_wr_inst_cnt/r_siq_base_addr，host 免重推即可再 launch）+
#   session 首写重启（rdi_done 置位标志，本队列下一 wri_vld 无条件重启
#   计数为 1 = 覆盖写；不判 keep_i，keep 会话间翻转时 keep=0 路径逐位等价）。
#   cfg_rst 豁免：iq_keep_mask_r 不进 wr_cfg&&wdata_l0[1] 清除块，仅硬复位清。
#   仿真门（dnode28 VCS 2026-11-15）：
#     queen 单测 5/5 PASS（keep=1 重放×3/重推覆盖/keep=0 v16/16 轮循环/
#                        keep 翻转 drain+空 relaunch 拒 done，92 fetches 对账）；
#     ctrl_regs 单测 PASS（复位 0/4 字写读回/qacnt 区 0x0A0-0x0B8 零串扰/
#                        cfg_rst 豁免/硬复位清除）；
#     全模块 lint（-f smi_rtl.f）仅 DW_axi_gs 硬核 URMI（既有状态）。
#   改动面：smi_iq_inst_queen.v / smi_ctrl_regs.v / smi_iq.v / smi_top.v。
#   dispatcher 保持 v16 e69657e6（不动）。
# enode 陈旧文件闸：bsub 作业先轮询 9 个文件的 md5，全对上才开工，
#   最多等 20 分钟，对不上大声失败（防 3670 白跑一综合型事故）。
set -euo pipefail
ROOT=/home/weizhi.zhou/u280_build_20261017

declare -A PIN=(
  [aiacc_u280_work/src/SMI/smi_axi_dispatcher.v]=e69657e6e721a6601b0cbaa4e6b8df80
  [aiacc_u280_work/src/SMI/smi_iq_dly_queen.v]=1ed0a27eb753b0440507fa587f2365d0
  [aiacc_u280_work/src/SMI/smi_iq_inst_queen.v]=2520724c81962dff5a50b206a68056e1
  [aiacc_u280_work/src/SMI/smi_iq.v]=31e5eeddc1d069ec4730d56cdb7dd01e
  [aiacc_u280_work/src/SMI/smi_top.v]=cc2bb2e4abbe9065eef14bf9f5571aa2
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=75ab3b7a70d71bfc49fcdd7090e32cec
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=6fb67bb0a096803e6a7b9d4f0e58aa99
)

echo "[f1-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[f1-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[f1-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[f1-gate] $(date '+%F %T') all 9 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
