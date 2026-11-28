#!/bin/bash
# bit #7 构建（2026-11-20）：路线二 L0 —— bank 窗补丁（8 行收敛 N 次循环）。
#   bit#6 基线 + 4 文件改动（smi_ctrl_regs.v / smi_iq_iic.v / smi_iq.v / smi_top.v）。
#
#   机制（host 路线二 bank 足迹探针交付 §4.4 全五项输入，L0 形态）：
#     F2_BANK_STRIDE(0x110, 16b 字节，16B 对齐，0=现状) + F2_ACC_MODE(0x114,[0]) 两 CSR；
#     launch 出队沿补丁积 f2_bank_patch = iter×stride（与既有 4 组 stride 补丁同时钟加载），
#     新 launch 迭代 0 自动清零。三补丁点（全部在 smi_iq_iic.v 微指令组装段，
#     25/27 既有 HBM 补丁不动）：
#       ① 16-23 UR：micro-op bits[11:4]（16B 词单位）+= patch[11:4]，
#          bank 命中 = 原指令 bits[3:1] ∈ {1,4,5} ∪ (acc_mode ∧ {6,7})
#       ② 26 LDB-U 写目的地：bits[15:1]（字节单位）+= patch[14:0]，bank = addr[14:12]
#       ③ 24 STB-U 排空源：同 ②
#     mode=0（K-split）：{6,7} 不补 → b6/b7/清拍固定 = b6 定律回归保证；
#     mode=1（N-rows）：{6,7} 补 → out/acc/clear 拍随迭代步进（单 tile 程序零改动，
#       LOOP=8 一次 launch 出 8 tile 输出）。
#   语义变化（host 必读）：STRIDE=0 时全 lane 位级等价 bit#6（现状回归位）。
#     写 0x110/0x114 是新行为，不写的 launch 分毫不差。
#
#   仿真门（dnode28 VCS 2026-11-20，regression_bit7 21/21 全绿）：
#     Gate A qkvo+gate_up 双 TB_PASS（25/27 HBM 补丁不回归位）；
#     Gate B B0-B8 TB_PASS（新增 B8：0x110/0x114 写读回 + 512B 三迭代补丁积
#       0/512/1024 逐界 + 新 launch 出队清零 + acc_mode 透传 + cfg_rst 清）；
#     Gate C 全系统 elaboration 0 Error（源树含 4 文件改动 + 穿线）；
#     Gate D VARIANT=1 TB_PASS（排空安全重发链不回归）；
#     Gate E 52-lane drain_wait NO_REPRO；Gate G K14/union2 NO_REPRO
#       （norepush = 板签名复现门，按设计 REPRODUCED 非回归门）；
#     Gate H stride 3 变体 GATE_H_PASS（mode 0 整 case 流位级不变）；
#     Gate I U0/U3/K0/K2 全 CLEAN；Gate J fix1/reg0/l3fix 全 PASS；
#     Gate K（新）三补丁点单元 TB PASS：IQ17/20（UR word 域）+ IQ24/26（字节域）
#       × 6 launch 逐词位级 —— K0 STRIDE=0 两模式恒等 / K1 mode0 {1,4,5} 补 /
#       K2 mode1 {1,4,5,6,7} 补 / K3 1024B 补丁积翻倍（[11:4] 切片判别）/
#       K4 1536B 非二次步进 / 边界：UR 256 词回绕不入 bank 位、SU bank 进位与
#       32KB 回绕逐字节。
#
#   改动面（vs bit #6）：smi_ctrl_regs.v（0x110/0x114 + 补丁积）/
#     smi_iq_iic.v（三补丁点 + 端口）/ smi_iq.v / smi_top.v（穿线 + 扇出 16-26）。
#     dispatcher/dly_queen/inst_queen/ds_t 保持 bit#6 逐 md5 相同。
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
  [aiacc_u280_work/src/SMI/smi_ctrl_regs.v]=8ceb6a8955ba72da6646acb6f56b1474
  [aiacc_u280_work/src/SMI/smi_ds_t.v]=26946c6b4e9b5fa9a45c8adee28394f1
  [u280_debug/scripts/probe_spec.tcl]=b4e820ad5b13741d67c478e2a9a7ca88
  [u280_debug/scripts/verify_sources.py]=3df54331ca4a348710a7f31eef559859
  [u280_debug/scripts/capture_hw_ila.tcl]=6fb67bb0a096803e6a7b9d4f0e58aa99
)

echo "[r2l0-bit7-gate] $(date '+%F %T') freshness gate start (host=$(hostname))"
deadline=$(( $(date +%s) + 1200 ))
while true; do
    bad=0
    for f in "${!PIN[@]}"; do
        cur=$(md5sum "$ROOT/$f" 2>/dev/null | cut -d' ' -f1)
        if [ "$cur" != "${PIN[$f]}" ]; then
            echo "[r2l0-bit7-gate] stale: $f cur=$cur want=${PIN[$f]}"
            bad=1
        fi
    done
    [ $bad -eq 0 ] && break
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "[r2l0-bit7-gate] FATAL: files still stale after 20min, aborting" >&2
        exit 3
    fi
    sleep 30
done
echo "[r2l0-bit7-gate] $(date '+%F %T') all 11 files fresh, build start"

cd "$ROOT/u280_debug"
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
