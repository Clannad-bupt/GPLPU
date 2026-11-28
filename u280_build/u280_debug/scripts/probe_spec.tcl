# probe_spec.tcl — U280 ILA 探针清单 v13（18 组/420bit）
# ==== v13 变更（2026-11-05）====
# §44 挂死判别：账户类进 CSR（NO_AUTO_RESET 挂死现场可读），动态类留 ILA。
# 背景：岔2（dispatcher 装配）已被几何 replay 仿真脱罪（M0 板上形态 1142/1142
# commit 逐字节全对）；剩余岔 = H-A（GIF 之上传输丢失）vs H-B（F1-F5 回归）。
# 构建时长归因（v12 教训）：每次 impl ≈4.6h，其中 ~3.2h 是 router 在 ILA 内部
# 关键路径上打转（WNS 终点在 u_ila_0 内 SRL）；探针位宽是第一杠杆。
# 本版大砍：2922bit → 420bit（-86%）。
#   新探针（4 组/255bit）：
#   - g_smi_gif_wr[62:0] ⑥：dispatcher 入口 GIF 写口 {accept_qual[62],
#     addr[13:0][61:48], wstrb[15:0][47:32], wdata[31:0][31:0]}。C1 复测：
#     gif 层 wdata 已为零 → 丢失在 GIF 之上（H2C/SGDMA 侧，坐实 H-A）；
#     gif 层非零而 queen 写口（g_iq27_wri）为零 → dispatcher→queen 段。
#   - g_smi_sid_beat[31:0] ⑦镜像：dispatcher per-sid IQ beat 计数 {sid1,sid0}
#     （全量 4×16b 在 CSR 0x02C/0x030；ILA 镜像看下载拍流推进节奏）。
#   - g_smi_addr_clr：stage 起点锚（⑦/⑦b 计数清零沿，触发对齐基准）。
#   - g_smi_lane_dyn[158:0] ⑨：53 lane × 3b {inst_vld, rdi_done, f1_hold}，
#     lane 集 = mm_down52 ∪ rotate-compute13 − q68-70
#     = q0-9, q13-20, q23, q28-35, q39-40, q42-63, q66, q93。
#     group k 在 [k*3 +: 3] = {inst_vld, rdi_done, f1_hold}，k0=q0 在 [2:0]，
#     k 升序 = 上述 lane 表升序（k52=q93 在 [158:156]）。
#     判 F5/F1 回归（f1_hold 挂起不放）+ C2 晚写（start 后 inst_vld 迟迟不来）。
#   CSR 侧（非本文件，smi_ctrl_regs v13）：⑦ 0x02C/0x030、⑧ err 三路位图
#   0x034-0x054、⑦b per-lane commit 计数 0x058-0x07C/0x084-0x0B8。
#   保留探针（9 组/165bit，挂死判别仍需要）：
#   - v12 C1/C2 四组：g_iq27_wri[22:0] / g_iq27_refill[70:0] /
#     g_iq27_fetch[26:0] / g_q27_memcnt[11:0]（写零实锤 + 重填竞速对拍）。
#   - g_smi_q27_issue[17:0]：rotate 写零变体逐 AR 发射监视。
#   - ctrl_regs 三组：done_bitmap_27_24 / glue_busy / start_cnt（批完成尾段）。
#   - v8 小五件：cru_ldbaxi_v / cru_stbaxi_v / iq_vld27 / iq_vld25 / cfg_rst_ext。
#   - g_rdi_start：稳定名 start 触发锚。
#   删除（SMC 侧已验证通过，用户号令可删；判读职责已被 CSR ⑧/⑦b 接管）：
#   - v4-v7 引擎数据面全部（fp16mul_s0-3/s4567/addtree/cru/bank3/bank7/
#     ldb_ur_wdata/shiftdn/shiftup/uvr/stb_aw*/ur_rdata1/fpadd_d/vout0_d 等）
#   - v8 SMC_ALL AXI 全通道 + ds1 BMC 口 + ldb/stb_diag
#   - v9/v11 信用链：crd_ldb/ldbaxi/stb/stbaxi/ds chain、SMC1-7 ldb/stb_diag、
#     smi_crd_* 镜像、iq_outst_*、rdi_done_disp_*、lsu_state×5
#   - v11b：smc0_ldbaxi_ar/ldb_pop/residue、crd_iq_27_26、SMC1-7 ovf×28、
#     q26/q27 queen 层级 err/cnt（⑧ CSR 位图已接管同信息，且可读于挂死现场）
#   - err_ldb/ldbaxi/stbaxi/ir_err、smi_iq_done 管脚、68-70/vin/vout 组
#     （CSR 0x024/0x028 + ⑧ 位图已接管；capture 触发改挂 gif_wr/addr_clr）
#
# 触发联动（capture_hw_ila.tcl 已同步 v13）：
#   - download → dbg_smi_gif_wr 首 sid0 IQ 拍（accept=1 且 addr[13:12]=01）
#   - start    → dbg_smi_rdi_start==1（不变）
#   - hang     → dbg_smi_addr_clr 上升沿（stage 起点，窗口居中看下载全程）

set ::SMI_CELL  u_aiacc_top_f/u_smi_top
set ::CR_CELL   u_aiacc_top_f/u_smi_top/u_ctrl_regs
set ::SMC0_CELL u_aiacc_top_f/u_smc
set ::SMC0_UR   $::SMC0_CELL/u_user_register
set ::TOP_CELL  u_aiacc_top_f

set ::probe_spec [list \
    [dict create name g_rdi_start    mode nets net $::SMI_CELL/*dbg_smi_rdi_start      expect 1] \
    \
    [dict create name g_smi_gif_wr    mode nets net $::SMI_CELL/*dbg_smi_gif_wr\[\*\]    expect 63] \
    [dict create name g_smi_sid_beat  mode nets net $::SMI_CELL/*dbg_smi_sid_beat\[\*\]  expect 32] \
    [dict create name g_smi_addr_clr  mode nets net $::SMI_CELL/*dbg_smi_addr_clr        expect 1] \
    [dict create name g_smi_lane_dyn  mode nets net $::SMI_CELL/*dbg_smi_lane_dyn\[\*\]  expect 159] \
    \
    [dict create name g_iq27_wri    mode nets net $::SMI_CELL/*dbg_smi_iq27_wri\[\*\]    expect 23] \
    [dict create name g_iq27_refill mode nets net $::SMI_CELL/u_iq_27/*dbg_iq_refill\[\*\] expect 71] \
    [dict create name g_iq27_fetch  mode nets net $::SMI_CELL/u_iq_27/u_smi_iq_iic/g_dbg_v12.dbg_iic_fetch\[\*\]        expect 27] \
    [dict create name g_q27_memcnt  mode nets net $::SMI_CELL/u_iq_27/u_smi_iq_dly_queen/g_credit_queen.dbg_queen_mem_cnt\[\*\] expect 12] \
    [dict create name g_smi_q27_issue    mode nets net $::SMI_CELL/*dbg_smi_q27_issue\[\*\]      expect 18] \
    \
    [dict create name g_done_bitmap_27_24 mode nets net $::CR_CELL/dbg_done_bitmap_27_24\[\*\]   expect 4] \
    [dict create name g_glue_busy       mode nets net $::CR_CELL/dbg_glue_busy                   expect 1] \
    [dict create name g_start_cnt       mode nets net $::CR_CELL/dbg_start_cnt\[\*\]             expect 3] \
    \
    [dict create name g_smi_cru_ldbaxi_v  mode nets net $::SMI_CELL/*dbg_smi_cru_ldbaxi_v      expect 1] \
    [dict create name g_smi_cru_stbaxi_v  mode nets net $::SMI_CELL/*dbg_smi_cru_stbaxi_v      expect 1] \
    [dict create name g_smi_iq_vld27      mode nets net $::SMI_CELL/*dbg_smi_iq_vld27          expect 1] \
    [dict create name g_smi_iq_vld25      mode nets net $::SMI_CELL/*dbg_smi_iq_vld25          expect 1] \
    [dict create name g_smi_cfg_rst_ext   mode nets net $::SMI_CELL/*dbg_smi_cfg_rst_ext       expect 1] \
]

# 总计 18 组、420 bit（v13 新增 4 组/255bit + 保留 14 组/165bit），
# 较 v12 的 146 组/2922bit 砍 86%；远低于 u_ila_0 的 4096 bit 上限。
# 注：被删 SMC 侧信号在 RTL 中的 mark_debug/keep 属性保留不删（insert 流程
# 纯 spec 驱动，未列网不进 ILA 核心；属性仅作 keep 防扫，日后复测加回条目即可）。
