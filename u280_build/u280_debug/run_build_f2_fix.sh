#!/bin/bash
# F2 bit #3 构建（2026-11-16）：loop>1 排空安全重发修复 —— bit #2 基线 + 4 文件改动。
#   根因（板上 loop>1 全形态失效，bit #2）：迭代边界 batch_done = 取指完 + 已发射词
#   credit 清零（lsu_complete），但引擎尾部效应（SGDMA 通道 HBM 侧）≥100 拍仍在途
#   ——立即重发让下一遍首词（清 bank 拍）落进上一遍尾部写入在途窗 → 两遍俱毁。
#   修复：迭代边界先 WAIT_DRAIN（全活跃 lane drain_idle=1 = dly FIFO 空 + FSM IDLE +
#   信用 lane 在途 0），再 settle 512 拍，然后重发 rdi_start；资格不变
#   （iter+1<LOOP && 激活 lane 全 keep=1 && PHASE=0）；F2_STATUS 新 [18]=排空等待中。
#   仿真门（dnode28 VCS 2026-11-16）：
#     Gate B ctrl_regs 单测 TB_PASS（B0-B7：复位默认/CSR 写读回/cfg_rst 语义/
#       loop=1 单遍/loop=3 keep_all 三重发 DONE-INT 只末遍/keep 不资格单遍/
#       mode1 循环惰性/B7 排空门精确时序——drain 低 1500 拍不发、settle 中途
#       掉 0 重计窗、512 拍后恰重发）；
#     Gate D 系统级双变体 TB_PASS（真 smi_iq27 链 + qkvo 真 65 拍流 + CRD/EFF=100
#       拍引擎模型）：pre-fix 复现板测签名（重发时距末信用 4 拍、在途效应 1 笔），
#       post-fix 重发时在途效应=0 / drain_idle=1 / 距末信用 517 拍 ≥512；
#     Gate C 全系统 lint 0 Error（drain_idle/f2_* 新端口全连通）。
#   改动面（vs bit #2）：smi_iq_dly_queen.v / smi_iq.v / smi_top.v / smi_ctrl_regs.v。
#   dispatcher/inst_queen/iic 保持 bit #2（e69657e6/2520724c/054748ec，不动）。
# enode 陈旧文件闸：bsub 作业先轮询 10 个文件的 md5，全对上才开工，
#   最多等 20 分钟，对不上大声失败（防 3670 白跑一综合型事故）。
set -euo pipefail
ROOT=/home/weizhi.zhou/u280_build_20261017

declare -A PIN=(
  [aiacc_u280_work/src/SMI/smi_axi_dispatcher.v]=e69657e6e721a6601b0cbaa4e6b8df80
  [aiacc_u280_work/src/SMI/smi_iq_dly_queen.v]=7265e735cb69abffad914d9c86d74f8f
  [aiacc_u280_work/src/SMI/smi_iq_inst_queen.v]=2520724c81962dff5a50b206a68056e1
  [aiacc_u280_work/src/SMI/smi_iq_iic.v]=054748ecb6f596601faf038ac4e12331
  [aiacc_u280_work/src/SMI/smi_iq.v]=434bb8cd04c3c8229707d6063bab95c0
  [aiacc_u280_work/src/SMI/smi_top.v]=3b00b4892c0b54f0be281e9d3d389d3e
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=88886c1e663c2406b3f71e3ae782c246
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=6fb67bb0a096803e6a7b9d4f0e58aa99
)

echo "[f2fix-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[f2fix-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[f2fix-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[f2fix-gate] $(date '+%F %T') all 10 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
