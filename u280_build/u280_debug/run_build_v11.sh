#!/bin/bash
# v11 bit 构建（2026-11-03 v11b 版）：v10 全部内容（§25 CSR 修复 + lsu_complete
#   seen_nonempty 守卫 + §27 信用链探针 + §31 复盘探针 18 组）之上，加 §35 修复+定段：
#   修复① 四链 crd_o 排除态冻结清除（v11-tree 已有）
#   修复② stb/stbaxi 槽3 对称加固+粘滞（v11-tree 已有）
#   修复③ dly_queen outstanding 下溢守卫 ×6（cnt==0 来信用→粘滞不再回绕 7 锁门）
#   修复④ 五 LSU queen err 解沉 → CSR 0x028 ADDR_DIAG_ERR 逐位粘滞（int_clr 清）
#   修复⑤ queen err 拆分三路：inorder|underflow|invalid_issue（payload bit0=0 派发）
#   修复⑥ ldb 引擎侧 pop_invalid×2 + array_full×2 粘滞（mark_debug）
#   修复⑦ 槽3 ovf 粘滞 28 路（SMC1-7 × ldb/ldbaxi/stb/stbaxi）入探针清单
#   探针 §35.5①：g_smi_q27_issue[17:0]（FSM 闸 vs payload bit0 冒烟枪对）
#                + g_smc0_ldbaxi_ar[18:0]/g_smc0_ldb_pop[13:0] 引擎逐 AR 对拍
#           G.5：queen26/27 三路 err+raw cnt+id cycle 层级探针（generate 块命名
#                g_credit_queen 锚定）+ g_smi_crd_iq_27_26 + g_smc0_ldb_residue
#   探针总量 142 组/2789bit（< 4096 上限）。机制 V-a′=queen 输出位0腐蚀一事件闭环：
#   outst=1 ∧ err=0 ∧ 4AR[16×4] ∧ 八站 0x244 ∧ 骰子 ∧ 漂移。
cd /home/weizhi.zhou/u280_build_20261017/u280_debug
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
