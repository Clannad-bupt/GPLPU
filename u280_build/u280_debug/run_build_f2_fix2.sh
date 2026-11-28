#!/bin/bash
# F2 bit #4 构建（2026-11-17）：bit#3 板测 drain_wait 挂死两根因修复 —— bit #3 基线 + 2 文件改动。
#   根因①（板测 B/D 组 stage_2 挂死，STATUS=0x00050001 驻留）：smi_top.v 两处手写 generate
#     （plain 28-66 / bridge 68-70）未接 .drain_idle，iq_drain_bus 对应位无驱动 → 综合绑 0 →
#     WAIT_DRAIN 的 w_f2_drain_all 恒差这 30 位 → 首个含这些 lane 的 stage 进 drain_wait 永锁。
#     板测挂死 stage_2 活跃集恰含 28-35/42-63/66/68-70；stage_0/1（仅 24-27，LSU 宏已接）通过。
#   根因②（二遍停摆，bit#3 未达即被①掩盖）：smi_iq_inst_queen.v EXTRA_DATA 数据 FIFO 两指针
#     在每次 rdi_done 无条件清零（keep_i 不门控）→ 迭代 1 重发取指时 extra_data FIFO 恒空
#     → 成对分发服务门恒假 → iic 卡 FETCH_DECODE，rdi_done #2 永不置位（lane14 唯一 EXTRA_DATA）。
#     修复：指针清零 keep 门控 + rdi_start rd 回卷 0 + r_data_new_push 覆盖写
#     （keep=0 时与清零+1 逐位等价，v16 单遍行为不变）。
#   仿真门（dnode28 VCS 2026-11-17，全绿）：
#     Gate E 52-lane 板测 1:1 复刻：+DRAIN_WIRING_BUG=1 复现板签名（STATUS=0x00050001 驻留
#       118695 拍，全 lane 内部健康=纯接线层）；修复后两遍完成全对（done=1 starts=2
#       batch=2 52 lane 全 2N，lane14=130，STATUS=0x00000001，settle 300 拍后无缺发）；
#     Gate F fix② 隔离：接线修复 + inst_queen 修复前 → rdi_start #2 后 batch_done 永卡 1，
#       lane14 iq{wr=65 rd=0} iic 卡取指（STATUS=0x00010001）——两修复各自必要、联合充分；
#     Gate A iic 金样（qkvo/gate_up）双跑 TB_PASS；Gate B ctrl_regs TB_PASS；
#     Gate D 系统双变体 TB_PASS（pref overlap=1 复现 / fixed overlap=0）；
#     Gate C 全系统 lint 0 Error。
#   改动面（vs bit #3）：smi_top.v（补 2 处 .drain_idle）/ smi_iq_inst_queen.v（fix②）。
#   dispatcher/dly_queen/iic/smi_iq/ctrl_regs 保持 bit #3（e69657e6/7265e735/054748ec/434bb8cd/88886c1e）。
# enode 陈旧文件闸：bsub 作业先轮询 10 个文件的 md5，全对上才开工，
#   最多等 20 分钟，对不上大声失败（防 3670 白跑一综合型事故）。
set -euo pipefail
ROOT=/home/weizhi.zhou/u280_build_20261017

declare -A PIN=(
  [aiacc_u280_work/src/SMI/smi_axi_dispatcher.v]=e69657e6e721a6601b0cbaa4e6b8df80
  [aiacc_u280_work/src/SMI/smi_iq_dly_queen.v]=7265e735cb69abffad914d9c86d74f8f
  [aiacc_u280_work/src/SMI/smi_iq_inst_queen.v]=0e326f3c606bcb5dbed0a2dc70f595e4
  [aiacc_u280_work/src/SMI/smi_iq_iic.v]=054748ecb6f596601faf038ac4e12331
  [aiacc_u280_work/src/SMI/smi_iq.v]=434bb8cd04c3c8229707d6063bab95c0
  [aiacc_u280_work/src/SMI/smi_top.v]=ee9d5043edf35d98047fcac52fe4f308
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=88886c1e663c2406b3f71e3ae782c246
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=6fb67bb0a096803e6a7b9d4f0e58aa99
)

echo "[f2fix4-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[f2fix4-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[f2fix4-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[f2fix4-gate] $(date '+%F %T') all 10 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
