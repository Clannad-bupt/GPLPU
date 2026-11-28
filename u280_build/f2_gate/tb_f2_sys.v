//=========================================================================
// F2 Gate D: loop>1 系统级复现/验证 TB —— 2026-11-16
//-------------------------------------------------------------------------
// DUT 链（全部真 RTL，仅引擎侧与 host 写侧为 TB 模型）：
//   smi_ctrl_regs（真）
//     └ rdi_start/rdi_iqsid → smi_iq u27（真：iic + inst_queen + dly_queen）
//         ├ wri ← TB host 模型（qkvo_ldbaxi_beats.hex 65 拍真流）
//         ├ cru_o → TB 引擎模型（消费 + 信用回 + 效应落地）
//         ├ crd_i ← TB 引擎模型
//         └ rdi_done(=inst_queen fetch-complete) → smi_iq_lsu_complete（真）
//             → rdi_done_bus[27] → smi_ctrl_regs batch_done
//   判别物：迭代边界重发时刻的引擎在途效应数（overlap）
//
// TB 引擎模型时序（对齐板证行为特征）：
//   CRD_LAT = 100 拍/字（lsu_complete 注释："credit 回路 ≥100 拍"）
//   EFF_LAT = 100 拍（credit 回给后效应才落地——SGDMA 通道 HBM 侧在 credit
//             之后仍在途，F1 板证 host 轮询余量即掩盖此段）
//   bit0=0（invalid issue）不回 credit 不落效应（v12 F4 语义：引擎写闸 cru[0]）
//
// 两个构建变体（同一 TB 源码，+VARIANT= plusarg 选期望）：
//   +VARIANT=0（pre-fix：batch_done 即重发）→ 期望：重发时 overlap>0 = 复现
//     "loop=2 → iter0 坏"（重发落进迭代1尾部效应在途窗，迭代2 clear_bank
//     先于迭代1尾部写入落地 → 两遍俱毁 = 板测 G 组签名）
//   +VARIANT=1（post-fix：WAIT_DRAIN+settle512 重发）→ 期望：重发时
//     overlap==0 且 drain_idle=1，两遍发射字数相等，DONE/INT/STATUS 正确
//=========================================================================
`timescale 1ns/1ps

module tb_f2_sys;

  // ---------------- 时钟/复位 ----------------
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  // ---------------- 引擎模型时序参数 ----------------
  localparam integer CRD_LAT = 100;
  localparam integer EFF_LAT = 100;
  localparam integer MAXFLIGHT = 512;
  localparam integer TIMEOUT_CYC = 200000;

  // ---------------- ctrl_regs 总线 ----------------
  reg  [3:0]   cfg_reg_we  = 4'd0;
  reg  [11:0]  cfg_reg_addr = 12'd0;
  reg  [127:0] cfg_wdata   = 128'd0;
  wire [187:0] rdi_iqeid_bus;
  wire [93:0]  rdi_done_bus, rdi_drain_bus;

  wire        cfg_en, cfg_rst_pulse, rdi_start, intr_out, smc_id_valid, axi_addr_clr;
  wire [127:0] iq_en_bus, rdi_active_en, cfg_rdata;
  wire [1:0]  rdi_iqsid;
  wire [4:0]  smc_id_out;
  wire [93:0]  iq_keep_bus;
  wire [39:0]  f2_patch_b, f2_patch_zp, f2_patch_scale, f2_patch_store;
  wire        f2_phase_mode;
  wire [15:0] f2_bank_patch;
  wire        f2_acc_mode;

  // ---------------- lane27 链信号 ----------------
  wire        iq27_done_dispatch;   // inst_queen fetch-complete（smi_iq.rdi_done）
  wire [1:0]  iq27_eid;
  wire [105:0] cru27;               // {inst[103:0], inst_keep, inst_valid}
  wire [4:0]  crd27;                // {done, inst_id[3:0]}
  wire [5:0]  iq27_inst_id;
  wire        iq27_err;
  wire [2:0]  iq27_err_detail;
  wire [1:0]  iq27_outstanding;
  wire        iq27_drain;
  wire        lsu27_done;

  reg  [127:0] rdi_active_en_r128;
  assign rdi_active_en_r128 = rdi_active_en;
  wire rdi_start_gated = rdi_start && rdi_active_en[27];

  // ---------------- DUT: ctrl_regs（pre-fix / post-fix 两构建共用本 TB）----------------
  smi_ctrl_regs #(
    .PARAM_SMC_NUM(4), .PARAM_SMC_ID_W(5), .PARAM_SMI_IQ_CNT(94),
    .PARAM_RTL_VERSION(32'h0004_2200)
  ) u_ctrl (
    .clk(clk), .rst_n(rst_n),
    .cfg_reg_we(cfg_reg_we), .cfg_reg_addr(cfg_reg_addr), .cfg_wdata(cfg_wdata),
    .ir_err_in(1'b0), .queen_err_in(5'd0),
    .sid_beat_cnt(64'd0), .q_addr_cnt(94*7'd0), .err_inorder_map(94'd0),
    .err_underflow_map(94'd0), .err_invalid_map(94'd0),
    .rdi_done_bus(rdi_done_bus), .rdi_iqeid_bus(rdi_iqeid_bus),
    .rdi_drain_bus(rdi_drain_bus),
    .cfg_en(cfg_en), .cfg_rst_pulse(cfg_rst_pulse), .iq_en_bus(iq_en_bus),
    .rdi_active_en(rdi_active_en), .rdi_iqsid(rdi_iqsid), .rdi_start(rdi_start),
    .intr_out(intr_out), .smc_id_out(smc_id_out), .smc_id_valid(smc_id_valid),
    .axi_addr_clr(axi_addr_clr), .cfg_rdata(cfg_rdata), .iq_keep_bus(iq_keep_bus),
    .f2_patch_b(f2_patch_b), .f2_patch_zp(f2_patch_zp),
    .f2_patch_scale(f2_patch_scale), .f2_patch_store(f2_patch_store),
    .f2_phase_mode(f2_phase_mode),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode)
  );

  // eid 总线：lane27 真值在 [55:54]，其余 0
  assign rdi_iqeid_bus = {90'd0, iq27_eid, 54'd0};
  // done 总线：lane27 = lsu_complete 输出在 bit27，其余 0
  assign rdi_done_bus  = {66'd0, lsu27_done, 27'd0};
  // drain 总线：lane27 = smi_iq drain_idle 在 bit27，其余 0
  assign rdi_drain_bus = {66'd0, iq27_drain, 27'd0};

  // ---------------- DUT: smi_iq lane27（真链）----------------
  reg  [153:0] wri_data;
  reg          wri_vld;
  reg  [8:0]   wri_addr;            // [8:7]=sid, [6:0]=slot
  wire         wra_full, wrd_full, iq27_rdy_unused, iq27_hold_unused;

  smi_iq #(
    .PARA_IQ_ID(27), .SMI_IQ_AMOUNT(94), .INSTQ_DEPTH(128),
    .EXTRA_ADDR(0), .EXTRA_DATA(0), .WR_DATA_WIDTH(32), .DATAQ_DEPTH(8),
    .PARA_OUTSTANDING_INST_NUM(4)
  ) u_iq27 (
    .clk(clk), .rst_n(rst_n),
    .cru_o(cru27), .inst_id(iq27_inst_id), .inst_rdy(iq27_rdy_unused),
    .crd_i(crd27),
    .inst_rdy_in({94{1'b1}}), .inst_jump_in(32'd0),
    .rdi_start(rdi_start_gated), .rdi_iqsid(rdi_iqsid),
    .rdi_done(iq27_done_dispatch), .rdi_iqeid(iq27_eid),
    .drain_idle(iq27_drain),
    .wri_data(wri_data), .wri_vld(wri_vld), .wri_addr(wri_addr),
    .wra_data(32'd0), .wra_vld(1'b0), .wra_start(1'b0), .wra_end(1'b0),
    .wra_iqsid(2'b0), .wra_full(wra_full),
    .wrd_data(32'd0), .wrd_vld(1'b0), .wrd_full(wrd_full),
    .keep_i(iq_keep_bus[27]),
    .f2_patch_b(f2_patch_b), .f2_patch_zp(f2_patch_zp),
    .f2_patch_scale(f2_patch_scale), .f2_patch_store(40'd0),
    .f2_phase_mode(f2_phase_mode),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .err(iq27_err), .err_detail(iq27_err_detail),
    .dbg_req_hold_o(iq27_hold_unused), .outstanding_inst_num(iq27_outstanding)
  );

  // ---------------- DUT: lsu_complete（真）----------------
  smi_iq_lsu_complete u_lsu27 (
    .clk(clk), .rst_n(rst_n),
    .rdi_done_dispatch(iq27_done_dispatch),
    .outstanding_inst_num(iq27_outstanding),
    .rdi_done_out(lsu27_done)
  );

  // ---------------- TB 引擎模型 ----------------
  // 发射账本：seq / valid(bit0) / credit 到期拍 / 效应到期拍 / 已回信用
  reg  [3:0]  m_seq   [0:MAXFLIGHT-1];
  reg         m_valid [0:MAXFLIGHT-1];
  integer     m_crd_t [0:MAXFLIGHT-1];
  integer     m_eff_t [0:MAXFLIGHT-1];
  reg         m_cred  [0:MAXFLIGHT-1];
  integer     m_wr = 0;             // 账本写入指针（累计发射）
  integer     n_issued = 0;
  integer     n_issued_iter0 = 0, n_issued_iter1 = 0;
  integer     n_credited = 0;
  integer     unlanded = 0;
  integer     cyc = 0;
  integer     n_start_pulse = 0;
  integer     overlap_at_refire = -1;     // 重发(第2个 rdi_start 拍)在途效应数
  integer     drain_at_refire = 0;
  integer     credits_since_refire = -1;  // 重发时刻距末笔 credit 的拍数
  integer     last_credit_cyc = -1;

  // 每 1000 拍心跳（后台可观测）
  integer hb;
  initial hb = 0;

  reg crd_r;
  reg [3:0] crd_seq_r;
  always @(posedge clk) begin
    integer i, oldest;
    if (!rst_n) begin
      m_wr <= 0; n_issued <= 0; n_credited <= 0; unlanded <= 0;
      crd_r <= 1'b0; crd_seq_r <= 4'd0;
      for (i = 0; i < MAXFLIGHT; i = i + 1) m_cred[i] <= 1'b0;
    end else begin
      crd_r <= 1'b0;
      // 发射入账
      if (cru27[0]) begin
        m_seq[m_wr]   <= cru27[2+96 -: 4];      // inst[96:93] = 重编号 seq
        m_valid[m_wr] <= cru27[2];              // inst[0] = 写闸位
        m_crd_t[m_wr] <= cyc + CRD_LAT;
        m_eff_t[m_wr] <= cyc + CRD_LAT + EFF_LAT;
        m_cred[m_wr]  <= 1'b0;
        m_wr <= m_wr + 1;
        n_issued <= n_issued + 1;
        if (n_start_pulse == 1) n_issued_iter0 <= n_issued_iter0 + 1;
        else if (n_start_pulse >= 2) n_issued_iter1 <= n_issued_iter1 + 1;
      end
      // 信用回给：到期且未回的最老 valid 项，每拍至多 1 笔
      oldest = -1;
      for (i = 0; i < m_wr; i = i + 1)
        if (m_valid[i] && !m_cred[i] && m_crd_t[i] <= cyc && (oldest < 0)) oldest = i;
      if (oldest >= 0) begin
        crd_r <= 1'b1;
        crd_seq_r <= m_seq[oldest];
        m_cred[oldest] <= 1'b1;
        n_credited <= n_credited + 1;
        last_credit_cyc <= cyc;
      end
      // 在途效应清点
      unlanded = 0;
      for (i = 0; i < m_wr; i = i + 1)
        if (m_valid[i] && m_eff_t[i] > cyc) unlanded = unlanded + 1;
    end
  end
  assign crd27 = crd_r ? {1'b1, crd_seq_r} : 5'd0;

  // rdi_start 脉冲观测 + 重发时刻采样
  reg start_d = 1'b0;
  integer dbg_n_crd = 0;
  // done 链逐环节边沿监视
  reg q_done_d = 1'b0, lsu_done_d = 1'b0;
  always @(posedge clk) begin
    if (rst_n) begin
      if (iq27_done_dispatch && !q_done_d)
        $display("[%0t] EV q_done(dispatch) eid=%0d outst=%0d", $time, iq27_eid, iq27_outstanding);
      if (lsu27_done && !lsu_done_d)
        $display("[%0t] EV lsu_done_out pulse", $time);
      if (u_ctrl.batch_done)
        $display("[%0t] EV batch_done", $time);
    end
    q_done_d   <= iq27_done_dispatch;
    lsu_done_d <= lsu27_done;
  end
  always @(posedge clk) begin
    if (!rst_n) begin
      n_start_pulse <= 0; start_d <= 1'b0; dbg_n_crd <= 0;
    end else begin
      start_d <= rdi_start;
      if (crd27[4]) begin
        dbg_n_crd <= dbg_n_crd + 1;
        if (dbg_n_crd < 10)
          $display("[%0t] CRD cyc=%0d seq=%0d dlyQ{st=%0d ecnt=%0d rd=%0d wr=%0d} br1=%b crdx=%b memdly=%0d ENCOND=%0d crdseen=%b",
                   $time, cyc, crd27[3:0],
                   u_iq27.u_smi_iq_dly_queen.r_state,
                   u_iq27.u_smi_iq_dly_queen.g_credit_queen.r_executing_inst_cnt,
                   u_iq27.u_smi_iq_dly_queen.r_mem_rd_cnt,
                   u_iq27.u_smi_iq_dly_queen.r_mem_wr_cnt,
                   ((~(|u_iq27.u_smi_iq_dly_queen.w_mem_dly) && 1'b1) && (u_iq27.u_smi_iq_dly_queen.inst_rdy_in[u_iq27.u_smi_iq_dly_queen.w_mem_cond] && 1'b0)),
                   u_iq27.u_smi_iq_dly_queen.w_crd_inst_done,
                   u_iq27.u_smi_iq_dly_queen.w_mem_dly,
                   u_iq27.u_smi_iq_dly_queen.EN_COND,
                   u_iq27.u_smi_iq_dly_queen.w_crd_inst_done);
      end
      if (rdi_start && !start_d) begin
        n_start_pulse <= n_start_pulse + 1;
        if (n_start_pulse == 1) begin
          overlap_at_refire <= unlanded;          // 第2个脉冲 = 迭代重发
          drain_at_refire   <= iq27_drain;
          credits_since_refire <= (last_credit_cyc < 0) ? -1 : (cyc - last_credit_cyc);
        end
      end
    end
  end

  // ---------------- CSR 任务 ----------------
  // 硬件约定：F2 CSR 段选字靠 BE lane（对齐 32b 写 = addr[3:2]），
  // 不能全走 lane0——否则 0x0F4/0x0F8/0x0FC 会以 we[0] 命中 wr_f2_loop 反复改写 LOOP
  task wr32(input [11:0] addr, input [31:0] data);
    reg [1:0] lane;
    begin
      lane = addr[3:2];
      cfg_wdata = 128'd0; cfg_wdata[lane*32 +: 32] = data;
      cfg_reg_addr = addr;
      @(posedge clk);
      cfg_reg_we = 4'b0001 << lane;
      @(posedge clk);
      cfg_reg_we = 4'd0;
      @(posedge clk);
    end
  endtask
  reg [31:0] rd_val;
  task rd32(input [11:0] addr);
    begin
      cfg_reg_addr = 12'h7F0; #1;
      cfg_reg_addr = addr; #1;
      rd_val = (addr[3:2] == 2'd0) ? cfg_rdata[31:0]  :
               (addr[3:2] == 2'd1) ? cfg_rdata[63:32] :
               (addr[3:2] == 2'd2) ? cfg_rdata[95:64] : cfg_rdata[127:96];
    end
  endtask
  integer errors = 0;
  task chk(input [31:0] exp, input [127:0] msg);
    begin
      if (rd_val !== exp) begin
        errors = errors + 1;
        $display("[%0t] ERR %s got=%h exp=%h", $time, msg, rd_val, exp);
      end
    end
  endtask

  // ---------------- 主流程 ----------------
  integer i, variant;
  reg [153:0] beats [0:255];
  integer n_beats;
  integer done_seen;

  initial begin
    if (!$value$plusargs("VARIANT=%d", variant)) variant = 1;
    $display("Gate D: VARIANT=%0d (%s) CRD_LAT=%0d EFF_LAT=%0d",
             variant, (variant == 0) ? "pre-fix 期望复现" : "post-fix 期望修复", CRD_LAT, EFF_LAT);
    rst_n = 1'b0;
    repeat (8) @(posedge clk);
    rst_n = 1'b1;
    repeat (4) @(posedge clk);

    // ---- 读入真 qkvo lane27 流（65 拍，154b/拍）----
    n_beats = 0;
    $readmemh("qkvo_ldbaxi_beats.hex", beats);
    for (i = 0; i < 256; i = i + 1) if (beats[i] !== 154'bx) n_beats = i + 1;
    if (n_beats != 65) begin
      $display("ERR beats=%0d != 65（hex 读入失败？）", n_beats);
      errors = errors + 1;
    end
    $display("qkvo_ldbaxi: %0d beats", n_beats);

    // ---- host 模型：整段流一次推入（F2 契约：单 tile 流推一次）----
    for (i = 0; i < n_beats; i = i + 1) begin
      @(negedge clk);
      wri_vld  = 1'b1;
      wri_addr = {2'b00, i[6:0]};
      wri_data = beats[i];
      @(posedge clk);
    end
    @(negedge clk);
    wri_vld = 1'b0;
    $display("流推入完成：%0d 拍 @slot0-%0d sid0", n_beats, n_beats-1);

    // ---- CSR 配置（对齐 host F2 单 tile 用法）----
    wr32(12'h000, 32'h0000_0001);           // cfg_en
    wr32(12'h010, 32'h0800_0000);           // iq_en bit27
    wr32(12'h0E0, 32'h0800_0000);           // keep bit27
    wr32(12'h0F0, 32'd2);                   // LOOP=2（复现组：G 组同构）
    wr32(12'h0F4, 32'h0001_0000);           // stride B（qkvo 表）
    wr32(12'h0F8, 32'h0000_4000);           // stride zp
    wr32(12'h0FC, 32'h0000_4000);           // stride scale
    wr32(12'h100, 32'h0000_0100);           // stride store（lane27 不消费，写全）
    wr32(12'h108, 32'h0);                   // PHASE=0
    $display("CSR 就绪：LOOP=2 keep27=1，launch sid0");

    // ---- launch ----
    wr32(12'h020, 32'h0000_0001);           // START sid0
    done_seen = 0;

    // ---- 运行 + 心跳 ----
    while (cyc < TIMEOUT_CYC && !done_seen) begin
      @(posedge clk);
      rd32(12'h024);
      if (rd_val[0]) done_seen = 1;
      hb = hb + 1;
      if (hb >= 1000) begin
        hb = 0;
        $display("[%0t] HB cyc=%0d issued=%0d credited=%0d unlanded=%0d starts=%0d dlyQ{wr=%0d rd=%0d st=%b ecnt=%0d} iic_st=%02h iqQ{wr=%0d rd=%0d rdaddr=%0d} hold=%b",
                 $time, cyc, n_issued, n_credited, unlanded, n_start_pulse,
                 u_iq27.u_smi_iq_dly_queen.r_mem_wr_cnt,
                 u_iq27.u_smi_iq_dly_queen.r_mem_rd_cnt,
                 u_iq27.u_smi_iq_dly_queen.r_state,
                 u_iq27.u_smi_iq_dly_queen.g_credit_queen.r_executing_inst_cnt,
                 u_iq27.u_smi_iq_iic.r_current_state,
                 u_iq27.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
                 u_iq27.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
                 u_iq27.u_smi_iq_inst_queen.r_rd_addr_cnt[0],
                 iq27_hold_unused);
        $display("[%0t]    CHAIN q_st=%0d prog_done=%b q_done=%b eid=%0d lsu_st=%b seen_ne=%b done_out=%b glue=%b act27=%b sid_r=%0d dmap=%h aen=%h",
                 $time,
                 u_iq27.u_smi_iq_inst_queen.rdi_state,
                 u_iq27.u_smi_iq_inst_queen.w_prog_done,
                 iq27_done_dispatch,
                 iq27_eid,
                 u_lsu27.state,
                 u_lsu27.seen_nonempty,
                 lsu27_done,
                 u_ctrl.glue_busy,
                 u_ctrl.active_en_r[27],
                 u_ctrl.active_sid_r,
                 u_ctrl.done_bitmap,
                 u_ctrl.rdi_active_en);
      end
    end

    // ---- 判定 ----
    $display("==================== Gate D SUMMARY ====================");
    $display("done=%0d cyc=%0d starts=%0d", done_seen, cyc, n_start_pulse);
    $display("issued: iter0=%0d iter1=%0d total=%0d credited=%0d",
             n_issued_iter0, n_issued_iter1, n_issued, n_credited);
    $display("重发时: overlap(在途效应)=%0d drain_idle=%0d 距末信用=%0d 拍",
             overlap_at_refire, drain_at_refire, credits_since_refire);
    $display("iq27: err=%b err_detail=%b outstanding=%0d", iq27_err, iq27_err_detail, iq27_outstanding);

    if (!done_seen) begin errors = errors + 1; $display("ERR 未在 %0d 拍内 DONE", TIMEOUT_CYC); end
    if (n_start_pulse !== 2) begin errors = errors + 1; $display("ERR rdi_start 脉冲=%0d != 2", n_start_pulse); end
    if (n_issued_iter0 !== n_issued_iter1) begin
      errors = errors + 1;
      $display("ERR 两遍发射字数不等 %0d != %0d", n_issued_iter0, n_issued_iter1);
    end
    if (iq27_err !== 1'b0) begin errors = errors + 1; $display("ERR iq27 err=1 detail=%b", iq27_err_detail); end
    if (n_credited !== n_issued - inv_issued()) begin
      errors = errors + 1;
      $display("ERR 信用数 %0d != 有效发射数 %0d", n_credited, n_issued - inv_issued());
    end
    rd32(12'h024); chk(32'h0000_0001, "DONE=1");
    rd32(12'h004);
    if (rd_val[15:8] !== 8'd1) begin errors = errors + 1; $display("ERR INT 计数 %0d != 1", rd_val[15:8]); end
    rd32(12'h104); chk(32'h0000_0001, "STATUS iter=1 busy=0 more=0");

    if (variant == 0) begin
      // pre-fix：必须复现 overlap（重发落进迭代1尾部效应在途窗）
      if (overlap_at_refire <= 0)
        begin errors = errors + 1; $display("ERR pre-fix 未复现 overlap（=%0d）——模型时序失效", overlap_at_refire); end
      else $display("PRE-FIX 复现成立：重发时 %0d 笔效应在途（迭代1尾部未落）", overlap_at_refire);
    end else begin
      // post-fix：重发必须在引擎全静息之后
      if (overlap_at_refire !== 0)
        begin errors = errors + 1; $display("ERR post-fix 重发时在途=%0d != 0", overlap_at_refire); end
      if (drain_at_refire !== 1)
        begin errors = errors + 1; $display("ERR post-fix 重发时 drain_idle=%0d != 1", drain_at_refire); end
      if (credits_since_refire < 512)
        begin errors = errors + 1; $display("ERR post-fix 距末信用仅 %0d 拍 < settle 512", credits_since_refire); end
      $display("POST-FIX：重发时 overlap=0 drain_idle=1 距末信用 %0d 拍（≥512）", credits_since_refire);
    end

    if (errors == 0) $display("TB_PASS: Gate D (VARIANT=%0d)", variant);
    else             $display("TB_FAIL: errors=%0d (VARIANT=%0d)", errors, variant);
    $finish;
  end

  // invalid issue 计数（bit0=0 发射，不占信用账）
  function integer inv_issued;
    integer k;
    begin
      inv_issued = 0;
      for (k = 0; k < m_wr; k = k + 1)
        if (!m_valid[k]) inv_issued = inv_issued + 1;
    end
  endfunction

  // 心跳/看门狗
  initial begin
    forever begin
      @(posedge clk); cyc = cyc + 1;
      if (cyc > TIMEOUT_CYC + 1000) begin $display("TIMEOUT"); $finish; end
    end
  end

endmodule
