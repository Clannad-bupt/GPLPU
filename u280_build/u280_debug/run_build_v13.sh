#!/bin/bash
# v13 bit 构建（2026-11-05）：fork-2 几何 replay 已脱罪（M0 板上形态 1142/1142
#   commit 逐字节全对，dispatcher 装配无 bug；M1 无背压形态发现同槽撞边 705 起
#   潜伏脆弱，板上被 pwrite 间隙掩住，v13 ⑦b 即其板上判官）。
#   v13 = 账户类进 CSR（挂死现场 NO_AUTO_RESET 直读）+ 动态类留 ILA：
#     RTL：dispatcher ⑦ per-sid IQ beat 计数（axi_addr_clr 上升清零）+
#           ⑦b q_addr_cnt 扁平引出（94×7b push 计数）；
#           dly_queen err_detail 3b / inst_queen dbg_req_hold_o 端口链；
#           ctrl_regs CSR 0x02C-0x0B8（sid_beat/err 三路位图/qacnt 24 word）。
#     探针 18 组/420bit（v12 146组/2922bit 砍 86%，针对 v12 构建时长归因：
#       每次 impl≈4.6h，~3.2h 是 router 在 ILA 内部关键路径打转）：
#       新 4 组：g_smi_gif_wr[62:0]（⑥ C1 判别：gif 层 wdata 零→丢在 GIF 之上）
#                g_smi_sid_beat[31:0]（⑦镜像）g_smi_addr_clr（stage 锚）
#                g_smi_lane_dyn[158:0]（⑨ 53lane×3b F5/F1/C2 判别）
#       留 14 组：C1/C2 四组 + q27_issue + ctrl_regs 三组 + v8 小五件 + rdi_start。
#   触发联动：download/load→gif_wr 首 sid0 IQ 拍；start→rdi_start；
#             hang→addr_clr 上升沿（capture_hw_ila.tcl 已同步）。
# enode 陈旧文件闸：bsub 作业先轮询 9 个 v13 改动文件的 md5，全对上才开工，
#   最多等 20 分钟，对不上大声失败（防 3670 白跑一综合型事故）。
set -euo pipefail
ROOT=/home/weizhi.zhou/u280_build_20261017

declare -A PIN=(
  [aiacc_u280_work/src/SMI/smi_axi_dispatcher.v]=9b6571a19edfdd493e9cc455d0d093f8
  [aiacc_u280_work/src/SMI/smi_iq_dly_queen.v]=1ed0a27eb753b0440507fa587f2365d0
  [aiacc_u280_work/src/SMI/smi_iq_inst_queen.v]=b496e3396673a3b7fe7d54c41cdc594e
  [aiacc_u280_work/src/SMI/smi_iq.v]=f952caa408248a21f3111814954e4984
  [aiacc_u280_work/src/SMI/smi_top.v]=4428501ea2d645ed15f4b96f570cfaf4
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=f4676328ef705bb844893bf20b623f8d
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=d1d905d9a3a04db9c6544955e730c3d5
)

echo "[v13-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[v13-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[v13-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[v13-gate] $(date '+%F %T') all 9 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
