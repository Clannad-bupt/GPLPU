#!/bin/bash
# F2 bit #6 构建（2026-11-18）：bit#5 板测 iter1 stride 补丁破坏终案修复 —— bit#5 基线 + 1 行改动。
#
#   Gate J 定案（VCS 2026-11-18，真 ctrl_regs + lane27 真 smi_iq，per-stage 流 1:1 同构）：
#     host 板测流 = per-stage 逐 launch（stage_0 清 bank 1 拍 / 每 load stage 4 拍 A/B/zp/scale）
#     + PHASE=0 默认。mode 0 的 beat0 豁免（为整 case 65 拍流设计：beat0=清 bank 拍）在 4 拍
#     程序上被 A 拍消耗 → 组计数整体落后 1 → iter1 补丁落点：
#       A:+0（豁免，恰好正确）/ B:+0（组0，应 +SB，错——B 读 tile0！）/
#       zp:+SB（组1=B 组补丁）/ scale:+SZ（组2=zp 组补丁），+SS 永不施加。
#     板测全档 strides 相等（SB=SZ=SS=0x10000）→ zp/scale 数值上恰好落在有效 tile1 镜像、
#     B 读 tile0 → G = dequant(X·W0, zp1, scale1)＝"在错数据上的真实计算"（G≠ref1 但
#     corr=+0.588、X1 双镜像不变、|G|~ref 量级全部吻合）。GATE_J_REPRO 逐词复现。
#     mode 1（per-stage 计数，无豁免，组=bi%4）才是 4 拍程序的正确位置计数
#     （iter1 = A:0/B:+SB/zp:+SZ/scale:+SS，GATE_J_FIX_OK 逐词验证），但 bit#2 起
#     w_f2_loop_again 挂 `!f2_phase_mode_r` 把 mode 1 循环掐灭（板测 §6 PHASE=1=重发抑制，
#     GATE_J_SUPP 复现 1 脉冲/launch STATUS=0x00020000）。
#
#   修复（smi_ctrl_regs.v，fix#5）：撤销 mode-1 循环抑制门（w_f2_loop_again 去掉
#     `&& !f2_phase_mode_r`，一行 + 注释）。PHASE 从此纯粹 = beat 位置计数模式选择：
#       0=整 case 流（beat0=清 bank 豁免拍，组=(bi-1)%4）——mode 0 位级不变
#         （GATE_J_REG0 与修复前 REPRO0 逐行一致）；
#       1=per-stage 流（无豁免，组=bi%4）——正确补丁 + 循环恢复。
#     循环资格（全活跃 keep && LOOP>1）两模式一致。防楔死职责移交 host 契约：
#     per-stage 流只在意图迭代时写 LOOP>1。
#     ⚠️ 语义变化（host 必读）：bit#2-#5 的 "PHASE=1 抑制循环" 行为已移除。
#     per-stage 流必须在 launch 前写 0x108=1（host 脚本唯一改动）。
#
#   仿真门（dnode28 VCS 2026-11-18，regression_bit6 18/18 全绿）：
#     Gate J 四变体：REPRO0（修复前板签名复现）/ SUPP1（修复前抑制复现）/
#       FIX1（修复后 PHASE=1 正确补丁+循环恢复）/ REG0（修复后 mode 0 位级不变）；
#     Gate A qkvo+gate_up 双 TB_PASS；Gate B B0-B7 TB_PASS（B6 更新为 mode1 循环解禁断言）；
#     Gate C 全系统 elaboration 0 Error；Gate D VARIANT=1 TB_PASS；
#     Gate E 52-lane drain_wait GATE_E_NO_REPRO；
#     Gate G K14/union2（repush 契约形态）GATE_G_NO_REPRO（norepush=板签名复现门非回归门）；
#     Gate H stride 3 变体全 GATE_H_PASS（mode 0 整 case 流回归位级不变）；
#     Gate I U0/U3/K0/K2 全 CLEAN。
#
#   改动面（vs bit #5）：仅 smi_ctrl_regs.v（fix#5 撤销 mode1 循环抑制门）。
#   dispatcher/dly_queen/inst_queen/iic/smi_iq/smi_top/ds_t 保持 bit#5 逐 md5 相同。
# enode 陈旧文件闸：bsub 作业先轮询 11 个文件的 md5，全对上才开工，
#   最多等 20 分钟，对不上大声失败（防 3670 白跑一综合型事故）。
set -euo pipefail
ROOT=/home/weizhi.zhou/u280_build_20261017

declare -A PIN=(
  [aiacc_u280_work/src/SMI/smi_axi_dispatcher.v]=e69657e6e721a6601b0cbaa4e6b8df80
  [aiacc_u280_work/src/SMI/smi_iq_dly_queen.v]=7265e735cb69abffad914d9c86d74f8f
  [aiacc_u280_work/src/SMI/smi_iq_inst_queen.v]=47d9087258b21703627e891903e6ec72
  [aiacc_u280_work/src/SMI/smi_iq_iic.v]=054748ecb6f596601faf038ac4e12331
  [aiacc_u280_work/src/SMI/smi_iq.v]=434bb8cd04c3c8229707d6063bab95c0
  [aiacc_u280_work/src/SMI/smi_top.v]=5d58a4a86b312b4dbc909ff1aadf7ea0
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=5510f1c0584fe4cf95d75a92411fd5a1
  [aiacc_u280_work/src/SMI/smi_ds_t.v]=26946c6b4e9b5fa9a45c8adee28394f1
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=6fb67bb0a096803e6a7b9d4f0e58aa99
)

echo "[f2fix6-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[f2fix6-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[f2fix6-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[f2fix6-gate] $(date '+%F %T') all 11 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
