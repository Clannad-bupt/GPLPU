#!/bin/bash
# F2 bit #2 构建（2026-11-16）：硬件 N 循环 —— F1 bit #1 基线 + 4 文件改动。
#   F2 = LOOP_COUNT(0x0F0)/STRIDE(0x0F4-0x100) CSR + RDI glue 迭代重发
#   （batch_done 且 iter+1<loop 且激活 lane 全 keep=1 时 iter++、补丁积
#   =iter×stride、重发 rdi_start，DONE/INT 只末遍上报，host 契约零变化；
#   keep 不满则单遍完成防楔死）+ F2_STATUS(0x104) 观测 + F2_CTRL(0x108[0])
#   相位模式（单 launch 65 拍 prologue 豁免 / per-stage 4 拍无豁免）+
#   iic IQ27 位置计数组补丁（B/zp/scale 白名单，40b 加法器，r_f2_patch_hold
#   锁存修 B 拍双发射补丁错组）+ IQ25 store 补丁。iter=0 补丁全零 →
#   不写 CSR 的 launch 位级等价 F1。cfg_rst 清 F2 段到默认（KEEP_MASK 豁免）。
#   仿真门（dnode28 VCS 2026-11-15/16）：
#     Gate A iic 单测 2 case 全 PASS（qkvo/gate_up 各 T1-T5：
#       mode0 81 词三迭代金样位级全中/mode1 per-stage 17 launch/IQ25 store）；
#     Gate B ctrl_regs 单测 PASS（B0-B6：复位默认/CSR 写读回/cfg_rst 语义/
#       loop=1 单遍/loop=3 keep_all 三重发 DONE-INT 只末遍/keep 不资格单遍/
#       mode1 循环惰性——相位模式门掐灭重发，per-stage 流位级等价 F1）；
#     Gate C 全系统 elaborate lint 0 Error（TFIPC=inst_id/jump 等 F1 既有松连，
#       零 f2_* 未连；DW_axi URMI 既有）。
#   改动面：smi_iq_iic.v / smi_ctrl_regs.v / smi_iq.v / smi_top.v。
#   dispatcher/queen 保持 v16+F1（e69657e6/2520724c，不动）。
# enode 陈旧文件闸：bsub 作业先轮询 10 个文件的 md5，全对上才开工，
#   最多等 20 分钟，对不上大声失败（防 3670 白跑一综合型事故）。
set -euo pipefail
ROOT=/home/weizhi.zhou/u280_build_20261017

declare -A PIN=(
  [aiacc_u280_work/src/SMI/smi_axi_dispatcher.v]=e69657e6e721a6601b0cbaa4e6b8df80
  [aiacc_u280_work/src/SMI/smi_iq_dly_queen.v]=1ed0a27eb753b0440507fa587f2365d0
  [aiacc_u280_work/src/SMI/smi_iq_inst_queen.v]=2520724c81962dff5a50b206a68056e1
  [aiacc_u280_work/src/SMI/smi_iq_iic.v]=054748ecb6f596601faf038ac4e12331
  [aiacc_u280_work/src/SMI/smi_iq.v]=cf821057b107de58d8dd41c44744064d
  [aiacc_u280_work/src/SMI/smi_top.v]=af9447f11ced96d3dc32ad55540432c7
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=ebf3289bbe61605236f5e59484aaeb3f
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=6fb67bb0a096803e6a7b9d4f0e58aa99
)

echo "[f2-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[f2-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[f2-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[f2-gate] $(date '+%F %T') all 10 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
