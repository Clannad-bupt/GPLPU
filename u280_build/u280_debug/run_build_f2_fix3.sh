#!/bin/bash
# F2 bit #5 构建（2026-11-18）：bit#4 板测 lane14 跨 launch 挂死两根因修复 —— bit #4 基线 + 3 文件改动。
#   板测病灶收敛（host b4_report 判别矩阵）：挂死必要+充分+特异+确定都在 lane14（EXTRA_DATA 唯一 lane）；
#   K14 形态=首次 loop 发射完成、第二次发射挂死 @iter=0（0x00030000）；union 形态=首个 loop 发射
#   挂 @iter=1（0x00010001）。两签名与 root② 未修预测吻合。
#
#   Gate I 定案（VCS 2026-11-18，真 ctrl_regs + 真 smi_ds_t + lane14/93 真 smi_iq + CRI/CRD 回放）：
#     bit#4 fix#2 只回卷 rd 不回卷 wr —— keep=1 时驻留数据跨 launch 存活，重发取指重消费驻留词
#     的同时 ds_t 并发健康重供触发 r_data_new_push（rdi_done 置位过）→ wr 由驻留值跳 1，驻留词被
#     孤儿化 → wr/rd 交叉 → w_data_mem_empty 永假 → 尾词误弹 → w_siq_jump_end_drain 永不满足 →
#     rdi_done 永不置位。供数相位决定落点：
#       U,SUP=0,LAT=20（健康快供）→ 交叉挂死 0x00010001 iter=1（union 板签名，健康供即复现）；
#       K,SUP=2,LAT=160（慢供+批间残留词）→ 尾词窗口竞态挂死 0x00030000 iter=0 launch#2（K14 板签名）；
#       K,SUP=0,LAT=160（慢供无残留）→ 自愈循环全过（板上偶发通过的解释）。
#
#   修复 A（smi_iq_inst_queen.v，fix#3）：dwr 也在 rdi_start 回卷 0 —— launch 级双指针垃圾回收。
#     取指与重供都从槽 0 起步，指针无交叉可能，批间/迭代间残留词按 launch 粒度回收（恢复 v16 每
#     done 清零的容差语义但粒度放宽到 launch，不破坏 keep 跨迭代 W 常驻）。keep=0 路径 wr 本已在
#     rdi_done 清零，冗余无害逐位不变。r_data_new_push 因此完全冗余（保留作护栏）。
#     契约变化：lane14 数据源 = ds_t（smi_top 实证），lane93 在 active 掩码内每次迭代重发 →
#     ds_t 每迭代重供 64 词 —— fix#3 与之配对：每次 launch 全量重供、全量回收。
#   修复 B（smi_ds_t.v + smi_top.v 接线，fix#4）：ds_t 新增 session_abort 端口，绑
#     csr_rdi_start && rdi_active_en[14] —— 上一 launch 中断留下的半开会话在 lane14 重发时丢弃
#     （否则下一个 T0 误配成旧组的 T1，8 个陈旧 beat 交织进新流）。健康流中会话在 hi_out_last_beat
#     早已关闭，abort 恒空操作。价值=卫生/数据新鲜度，非独立挂死修复。
#
#   仿真门（dnode28 VCS 2026-11-18，全绿）：
#     Gate I pre-fix 复现矩阵：U,SUP=0 → 0x00010001（dwr=64/drd=65 交叉）＝union 板签名；
#       U,SUP=1 → 0x00010001（杂散词 clobber）；U,SUP=3 → 0x00010001；K,SUP=2 → launch#2
#       0x00030000（dwr=130/drd=65 残留尾弹）＝K14 板签名。
#     Gate I post-fix：U,SUP=0 / U,SUP=3（stale_cnt=0，fix B 生效）/ K,SUP=0 / K,SUP=2
#       （residue_cnt=0）全 CLEAN；U,SUP=1 = 合成欠供诚实挂（RTL 无中生有不可，板上不存在此形态）。
#     Gate A/B 单元 TB_PASS；Gate C 全系统 elaboration 0 Error；
#     Gate D VARIANT=1 TB_PASS（VARIANT=0 为冻结前缀 ctrl_regs 对照源，非本树门）；
#     Gate E 52-lane drain_wait 门（lane14 已改板上拓扑重供）GATE_E_NO_REPRO；
#     Gate G K14/union2 多 launch（lane14 重供 + keep=0 lane 每 launch 重推）双跑 GATE_G_NO_REPRO；
#     Gate H stride 3 变体全 GATE_H_PASS。
#
#   改动面（vs bit #4）：smi_iq_inst_queen.v（fix#3 wr 回卷）/ smi_ds_t.v（session_abort）/
#     smi_top.v（u_ds_t 接 .session_abort）。
#   dispatcher/dly_queen/iic/smi_iq/ctrl_regs 保持 bit#4（e69657e6/7265e735/054748ec/434bb8cd/88886c1e）。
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
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=88886c1e663c2406b3f71e3ae782c246
  [aiacc_u280_work/src/SMI/smi_ds_t.v]=26946c6b4e9b5fa9a45c8adee28394f1
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=6fb67bb0a096803e6a7b9d4f0e58aa99
)

echo "[f2fix5-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[f2fix5-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[f2fix5-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[f2fix5-gate] $(date '+%F %T') all 11 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
