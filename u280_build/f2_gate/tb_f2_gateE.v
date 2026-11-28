//=========================================================================
// F2 Gate E: bit#3 板测 drain_wait live-lock 复现 TB —— 2026-11-17
//-------------------------------------------------------------------------
// 目标：1:1 复刻板上挂死 launch（b3_report B/D 组 stage_2，STATUS=0x00050001
//       驻留 >15s）：
//   - 真 smi_ctrl_regs + 52 条真 smi_iq（板测 IQ_EN 掩码逐 lane：
//     0-9,14,15,17,18,19,20,23,28-35,42-63,66,68,69,70,93）
//   - 逐 lane 真实推送词数（板测 qacnt 解码：lane0=4 ... lane18=82）
//   - done 路径 = 裸旁路（inst_queen fetch-complete，无 lsu_complete）
//     —— 与 smi_top 对非 24/25/26/27/92 lane 的接线一致
//   - 引擎 = 无信用 sink（板上 compute lane crd_i=0）
//   - CSR = 板测值：IQ_EN/KEEP=union, LOOP=2, stride 表, PHASE=0
// 判定：
//   GATE_E_REPRODUCED —— DONE 不来，drain_wait 驻留，活跃 lane 中
//                        drain_idle=0 集合静态（= 板测签名）
//   GATE_E_NO_REPRO   —— 两遍完成（DONE/INT/STATUS 正常）
//=========================================================================
`timescale 1ns/1ps

module tb_f2_gateE;

  // ---------------- 时钟/复位 ----------------
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  localparam integer TIMEOUT_CYC = 120000;

  // ---------------- ctrl_regs 总线 ----------------
  reg  [3:0]   cfg_reg_we  = 4'd0;
  reg  [11:0]  cfg_reg_addr = 12'd0;
  reg  [127:0] cfg_wdata   = 128'd0;
  reg  [93:0]  rdi_done_bus, rdi_drain_bus;               // TB 组合驱动
  reg  [187:0] rdi_iqeid_bus;                              // 94 lane × 2b

  wire        cfg_en, cfg_rst_pulse, rdi_start, intr_out, smc_id_valid, axi_addr_clr;
  wire [127:0] iq_en_bus, rdi_active_en, cfg_rdata;
  wire [1:0]  rdi_iqsid;
  wire [4:0]   smc_id_out;
  wire [93:0]  iq_keep_bus;
  wire [39:0]  f2_patch_b, f2_patch_zp, f2_patch_scale, f2_patch_store;
  wire        f2_phase_mode;
  wire [15:0] f2_bank_patch;
  wire        f2_acc_mode;

  // ---------------- 板测活跃 lane 表（IQ_EN 解码）+ 推送词数（qacnt 解码）----------------
  localparam integer N_ACT = 52;
  localparam integer ACT_ID [0:51] = '{
      0,  1,  2,  3,  4,  5,  6,  7,  8,  9,
     14, 15, 17, 18, 19, 20, 23, 28, 29, 30,
     31, 32, 33, 34, 35, 42, 43, 44, 45, 46,
     47, 48, 49, 50, 51, 52, 53, 54, 55, 56,
     57, 58, 59, 60, 61, 62, 63, 66, 68, 69,
     70, 93};
  localparam integer ACT_N [0:51] = '{
      4,  4, 66,  4, 42, 66, 66, 18, 18, 18,
     65, 48, 64, 82, 82, 34, 36,  5,  5,  5,
     18, 18, 18, 18, 18, 20, 36, 18,  5,  5,
      4,  4,  4,  4, 66,  2,  2,  2,  2,  2,
      2,  2,  2,  2,  2,  4, 34, 36,  4,  4,
      4,  4};

  // BIT_CODE 阶梯（smi_iq.v 逐字复刻）
  function automatic integer f_bit_code(input integer id);
    f_bit_code =
      ((id == 16) || (id == 17) || (id == 18) || (id == 19)) ? 12+5 :
      ((id == 20) || (id == 21) || (id == 22) || (id == 23)) ? 28+5 :
      (id == 24) ? 50 : (id == 25) ? 102 : (id == 26) ? 56 : (id == 27) ? 104 :
      ((id >= 28) && (id <= 91)) ? 7 :
      (id == 0) ? 13+5 : (id == 1) ? 2+5 :
      ((id == 6) || (id == 7)) ? 3+5 :
      (id == 2) ? 8 : (id == 3) ? 7 : (id == 4) ? 9 : (id == 5) ? 2+5 :
      (id == 8) ? 5+5 : ((id == 9) || (id == 11)) ? 5+5 : (id == 10) ? 7+5 :
      ((id == 12) || (id == 13)) ? 6+5 :
      (id == 14) ? 130+5 : (id == 15) ? 7 :
      (id == 92) ? 39 : (id == 93) ? 5 : 0;
  endfunction

  // ---------------- DUT: ctrl_regs ----------------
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
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .f2_phase_mode(f2_phase_mode)
  );

  // ---------------- 52 lane 实例（generate）----------------
  wire [51:0]  done_v, drain_v;      // 逐 lane done/drain
  wire [103:0] eid_v;                // 逐 lane eid [2g+:2]
  wire [51:0]  err_v;                // 逐 lane err
  // 逐 lane 状态镜像（诊断）
  wire [259:0] m_dly_state;          // 52×5
  wire [363:0] m_dly_wr, m_dly_rd;   // 52×7
  wire [103:0] m_iq_state;           // 52×2
  wire [415:0] m_iq_wr, m_iq_rd, m_iq_addr;  // 52×8
  wire [415:0] m_iic_state;          // 52×8
  integer n_issue [0:51];

  // 共享推送总线（TB 任务驱动，generate 内 mux 到目标 lane）
  reg         push_vld;
  reg  [8:0]  push_addr;
  reg  [254:0] push_data;
  integer     push_sel;
  // lane14 数据流（EXTRA_DATA）
  reg         wrd_vld;
  reg  [127:0] wrd_data;

  genvar g;
  generate
  for (g = 0; g < 52; g = g + 1) begin : ln
    localparam integer LID  = ACT_ID[g];
    localparam integer NW   = ACT_N[g];
    localparam integer BC   = f_bit_code(LID);
    localparam integer WRW  = 41 + BC;      // WR_INST_WIDTH（非 24-27 lane）
    localparam integer CRUW = BC + 2;       // cru_o 宽
    localparam integer EDA  = (LID == 14) ? 1 : 0;
    localparam integer OUT  = (LID == 93) ? 4 : 0;
    localparam integer WDW  = (LID == 14) ? 128 : 32;
    localparam integer DQD  = (LID == 14) ? 128 : 8;

    wire [CRUW-1:0] cru_local;
    wire done_local, drain_local;
    wire [1:0] eid_local;
    wire unused_rdy, unused_hold;
    wire [5:0] unused_iid;
    wire [2:0] unused_ed;
    wire unused_wraf, unused_wrdf;
    wire [1:0] unused_outst;
    wire wr_sel = (push_sel == g);

    smi_iq #(
      .PARA_IQ_ID(LID), .SMI_IQ_AMOUNT(94), .INSTQ_DEPTH(128),
      .EXTRA_ADDR(0), .EXTRA_DATA(EDA), .WR_DATA_WIDTH(WDW),
      .DATAQ_DEPTH(DQD), .PARA_OUTSTANDING_INST_NUM(OUT)
    ) u_iq (
      .clk(clk), .rst_n(rst_n),
      .cru_o(cru_local), .inst_id(unused_iid), .inst_rdy(unused_rdy),
      .crd_i(5'd0),
      .inst_rdy_in({94{1'b1}}), .inst_jump_in(32'd0),
      .rdi_start(rdi_start & rdi_active_en[LID]), .rdi_iqsid(rdi_iqsid),
      .rdi_done(done_local), .rdi_iqeid(eid_local),
      .drain_idle(drain_local),
      .wri_data(push_data[WRW-1:0]), .wri_vld(push_vld & wr_sel),
      .wri_addr(push_addr),
      .wra_data(32'd0), .wra_vld(1'b0), .wra_start(1'b0), .wra_end(1'b0),
      .wra_iqsid(2'b0), .wra_full(unused_wraf),
      .wrd_data(wrd_data[WDW-1:0]), .wrd_vld(wrd_vld & (LID == 14)),
      .wrd_full(unused_wrdf),
      .keep_i(iq_keep_bus[LID]),
      .f2_patch_b(f2_patch_b), .f2_patch_zp(f2_patch_zp),
      .f2_patch_scale(f2_patch_scale), .f2_patch_store(f2_patch_store),
      .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
      .f2_phase_mode(f2_phase_mode),
      .err(err_v[g]), .err_detail(unused_ed),
      .dbg_req_hold_o(unused_hold), .outstanding_inst_num(unused_outst)
    );

    assign done_v[g]    = done_local;
    assign drain_v[g]   = drain_local;
    assign eid_v[g*2 +: 2] = eid_local;

    // 状态镜像
    assign m_dly_state[g*5 +: 5]   = u_iq.u_smi_iq_dly_queen.r_state;
    assign m_dly_wr[g*7 +: 7]      = u_iq.u_smi_iq_dly_queen.r_mem_wr_cnt;
    assign m_dly_rd[g*7 +: 7]      = u_iq.u_smi_iq_dly_queen.r_mem_rd_cnt;
    assign m_iq_state[g*2 +: 2]    = u_iq.u_smi_iq_inst_queen.rdi_state;
    assign m_iq_wr[g*8 +: 8]      = u_iq.u_smi_iq_inst_queen.r_wr_inst_cnt[0];
    assign m_iq_rd[g*8 +: 8]      = u_iq.u_smi_iq_inst_queen.r_rd_inst_cnt[0];
    assign m_iq_addr[g*8 +: 8]    = u_iq.u_smi_iq_inst_queen.r_rd_addr_cnt[0];
    assign m_iic_state[g*8 +: 8]  = u_iq.u_smi_iq_iic.r_current_state;

    // 引擎 sink：无信用，纯计数
    always @(posedge clk) begin
      if (!rst_n) n_issue[g] <= 0;
      else if (cru_local[0]) n_issue[g] <= n_issue[g] + 1;
    end
  end
  endgenerate

  // 94 位总线组合组装（lane 表映射，其余位 0——杜绝 z/x 传染）
  // smi_top 接线层复刻（bit#3 板测根因）：bit#3 的 smi_top.v 中 28-66（plain
  // generate）与 68-70（bridge generate）两处 smi_iq 实例未接 .drain_idle，
  // iq_drain_bus 对应位无驱动 → 综合绑 0。+DRAIN_WIRING_BUG=1 复刻该缺陷
  // （复现板测挂死）；默认 = 修复后接线（全部连接）。
  integer wiring_bug = 0;
  integer kk;
  function is_plain_lane(input integer LID);
    begin
      is_plain_lane = ((LID >= 28) && (LID <= 66)) || ((LID >= 68) && (LID <= 70));
    end
  endfunction
  always @(*) begin
    rdi_done_bus   = 94'd0;
    rdi_drain_bus  = 94'd0;
    rdi_iqeid_bus  = 94'd0;
    for (kk = 0; kk < 52; kk = kk + 1) begin
      rdi_done_bus[ACT_ID[kk]]            = done_v[kk];
      rdi_drain_bus[ACT_ID[kk]]           = (wiring_bug && is_plain_lane(ACT_ID[kk])) ? 1'b0 : drain_v[kk];
      rdi_iqeid_bus[ACT_ID[kk]*2 +: 2]     = eid_v[kk*2 +: 2];
    end
  end

  // ---------------- CSR 任务 ----------------
  // 硬件约定：F2 CSR 段选字靠 BE lane（对齐 32b 写 = addr[3:2]）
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

  // ---------------- 事件/心跳监视 ----------------
  integer cyc = 0;
  integer n_start_pulse = 0;
  integer n_batch_done = 0;
  integer deficit_static_since = 0;
  reg [51:0] deficit_last = 52'h0;
  reg start_d = 1'b0, bd_d = 1'b0, dw_d = 1'b0;
  integer hb = 0;

  function integer deficit_cnt;
    integer i;
    begin
      deficit_cnt = 0;
      for (i = 0; i < 52; i = i + 1)
        if (!drain_v[i]) deficit_cnt = deficit_cnt + 1;
    end
  endfunction

  task print_deficit;
    integer i, first;
    begin
      first = 1;
      $write("[%0t] DEFICIT lanes(drain_idle=0):", $time);
      for (i = 0; i < 52; i = i + 1)
        if (!drain_v[i]) begin
          $write(" %0d", ACT_ID[i]);
          first = 0;
        end
      $write("\n");
    end
  endtask

  // 逐亏 lane 详情（最多前 12 条）
  task print_lane_detail;
    integer i, shown;
    begin
      shown = 0;
      for (i = 0; i < 52; i = i + 1) begin
        if (!drain_v[i] && shown < 12) begin
          $display("[%0t]   lane%0d dly{st=%0d wr=%0d rd=%0d} iq{st=%0d wr=%0d rd=%0d addr=%0d} iic=%02h issue=%0d err=%b",
                   $time, ACT_ID[i],
                   m_dly_state[i*5 +: 5], m_dly_wr[i*7 +: 7], m_dly_rd[i*7 +: 7],
                   m_iq_state[i*2 +: 2], m_iq_wr[i*8 +: 8], m_iq_rd[i*8 +: 8],
                   m_iq_addr[i*8 +: 8], m_iic_state[i*8 +: 8], n_issue[i], err_v[i]);
          shown = shown + 1;
        end
      end
    end
  endtask

  always @(posedge clk) begin
    if (!rst_n) begin
      n_start_pulse <= 0; n_batch_done <= 0;
      start_d <= 1'b0; bd_d <= 1'b0; dw_d <= 1'b0;
      deficit_static_since <= 0; deficit_last <= 52'd0;
    end else begin
      start_d <= rdi_start;
      bd_d <= u_ctrl.batch_done;
      dw_d <= u_ctrl.f2_drain_wait_r;
      if (rdi_start && !start_d) begin
        n_start_pulse <= n_start_pulse + 1;
        $display("[%0t] EV rdi_start #%0d (deficit=%0d/%0d)",
                 $time, n_start_pulse + 1, deficit_cnt(), 52);
      end
      if (u_ctrl.batch_done && !bd_d) begin
        n_batch_done <= n_batch_done + 1;
        $display("[%0t] EV batch_done #%0d iter=%0d loop_again=%b",
                 $time, n_batch_done + 1, u_ctrl.f2_iter_r, u_ctrl.w_f2_loop_again);
      end
      if (u_ctrl.f2_drain_wait_r && !dw_d) begin
        $display("[%0t] EV WAIT_DRAIN enter iter=%0d", $time, u_ctrl.f2_iter_r);
        print_deficit;
      end
      // 亏集静态检测（live-lock 判据：亏集 20k 拍不变）
      if (u_ctrl.f2_drain_wait_r) begin
        if (drain_v != deficit_last) begin
          deficit_last <= drain_v;
          deficit_static_since <= cyc;
          $display("[%0t] EV deficit set change -> %0d lanes", $time, deficit_cnt());
        end
      end
    end
  end

  // ---------------- 主流程 ----------------
  integer i, j, bc;
  integer done_seen;
  integer errors;
  reg [51:0] deficit_snap;

  initial begin
    errors = 0;
    if (!$value$plusargs("DRAIN_WIRING_BUG=%d", wiring_bug)) wiring_bug = 0;
    $display("Gate E mode: DRAIN_WIRING_BUG=%0d (%s)",
             wiring_bug, wiring_bug ? "bit#3 缺陷接线复刻——期望复现板测挂死"
                                    : "修复后接线——期望两遍完成");
    for (i = 0; i < 52; i = i + 1) n_issue[i] = 0;
    rst_n = 1'b0;
    repeat (8) @(posedge clk);
    rst_n = 1'b1;
    repeat (4) @(posedge clk);

    // ---- 逐 lane 推送（板测 qacnt 词数；合成词：VLD=1, DLY=k%3, 其余 0）----
    push_vld = 1'b0; push_sel = 0; push_addr = 9'd0; push_data = 255'd0;
    wrd_vld = 1'b0; wrd_data = 128'd0;
    for (i = 0; i < 52; i = i + 1) begin
      bc = f_bit_code(ACT_ID[i]);
      for (j = 0; j < ACT_N[i]; j = j + 1) begin
        @(negedge clk);
        push_sel = i;
        push_vld = 1'b1;
        push_addr = {2'b00, j[6:0]};
        // 字布局：VLD@bit(40+BC), DLY@[12+BC:10+BC], CODE=[BC-1:0]
        // code = 序号 j（全部 lane 的 j < N ≤ 2^bc，落在 code 字段内不越界）
        push_data = 255'd0;
        push_data = j;
        push_data[40 + bc] = 1'b1;
        push_data[10 + bc +: 3] = (j % 3);
        @(posedge clk);
      end
    end
    @(negedge clk);
    push_vld = 1'b0;
    $display("52 lane 推送完成（合计 %0d 词）", tot_words());

    // ---- lane14 数据流：改为按迭代重供模型（2026-11-18）----
    // 板上 lane14 的 wrd 源 = smi_ds_t.data_out（smi_top 实证），lane93 在 active
    // 掩码内每次迭代重发程序 → CRI 流重放 → ds_t 每迭代重供 64/65 词。
    // 本 TB 原为一次性预推 65 词（bit#3 时代无 ds_t 抽象），与 queen fix#3
    // （rdi_start 双指针回卷）不兼容：fix#3 按约定在每次 launch 回收 FIFO，
    // 数据必须按迭代重供。重供进程见文件尾部 l14_supply。
    $display("lane14 数据流改由 l14_supply 进程按迭代重供（65 词/迭代）");

    // ---- CSR（板测值）----
    wr32(12'h000, 32'h0000_0001);
    wr32(12'h010, 32'hf09ec3ff);
    wr32(12'h014, 32'hfffffc0f);
    wr32(12'h018, 32'h20000074);
    wr32(12'h0E0, 32'hff9ec3ff);
    wr32(12'h0E4, 32'hfffffc0f);
    wr32(12'h0E8, 32'h20000074);
    wr32(12'h0F0, 32'd2);                 // LOOP=2
    wr32(12'h0F4, 32'h0001_0000);         // stride B
    wr32(12'h0F8, 32'h0000_4000);         // stride zp
    wr32(12'h0FC, 32'h0000_4000);         // stride scale
    wr32(12'h100, 32'h0000_0100);         // stride store
    wr32(12'h108, 32'h0);                 // PHASE=0
    $display("CSR 就绪：IQ_EN/KEEP=板测掩码 LOOP=2");

    // ---- launch sid0 ----
    wr32(12'h020, 32'h0000_0001);
    done_seen = 0;

    // ---- 运行 + 心跳 ----
    while (cyc < TIMEOUT_CYC && !done_seen) begin
      @(posedge clk);
      rd32(12'h024);
      if (rd_val[0]) done_seen = 1;
      hb = hb + 1;
      if (hb >= 5000) begin
        hb = 0;
        rd32(12'h104);
        $display("[%0t] HB cyc=%0d STATUS=%08h starts=%0d batch=%0d dw=%b dcnt=%0d dall=%b deficit=%0d",
                 $time, cyc, rd_val, n_start_pulse, n_batch_done,
                 u_ctrl.f2_drain_wait_r, u_ctrl.f2_drain_cnt_r, u_ctrl.w_f2_drain_all,
                 deficit_cnt());
        if (u_ctrl.f2_drain_wait_r) print_lane_detail;
      end
    end

    // ---- 判定 ----
    $display("==================== Gate E SUMMARY ====================");
    $display("done=%0d cyc=%0d starts=%0d batch_done=%0d", done_seen, cyc, n_start_pulse, n_batch_done);
    rd32(12'h104);
    $display("F2_STATUS=%08h", rd_val);

    if (!done_seen) begin
      // 挂死：全 lane 状态表
      $display("---- 挂死现场：52 lane 全表（drain_idle=0 即亏 lane）----");
      for (i = 0; i < 52; i = i + 1)
        $display("  lane%0d N=%0d drain=%b issue=%0d dly{st=%0d wr=%0d rd=%0d} iq{st=%0d wr=%0d rd=%0d addr=%0d} iic=%02h err=%b",
                 ACT_ID[i], ACT_N[i], drain_v[i], n_issue[i],
                 m_dly_state[i*5 +: 5], m_dly_wr[i*7 +: 7], m_dly_rd[i*7 +: 7],
                 m_iq_state[i*2 +: 2], m_iq_wr[i*8 +: 8], m_iq_rd[i*8 +: 8],
                 m_iq_addr[i*8 +: 8], m_iic_state[i*8 +: 8], err_v[i]);
      print_deficit;
      $display("GATE_E_REPRODUCED: drain_wait live-lock（亏集静态 %0d 拍）", cyc - deficit_static_since);
      $display("TB_VERDICT: REPRO —— 板测签名复现，等待根因分析");
    end else begin
      // 完成：核对收尾
      rd32(12'h024);
      if (rd_val[0] !== 1'b1) begin errors = errors + 1; $display("ERR DONE != 1"); end
      rd32(12'h004);
      if (rd_val[15:8] !== 8'd1) begin errors = errors + 1; $display("ERR INT 计数 %0d != 1", rd_val[15:8]); end
      rd32(12'h104);
      if (rd_val !== 32'h0000_0001) begin errors = errors + 1; $display("ERR STATUS %08h != 1", rd_val); end
      if (n_start_pulse !== 2) begin errors = errors + 1; $display("ERR starts=%0d != 2", n_start_pulse); end
      // 逐 lane 两遍发射 = 2N（DONE=dispatch 完成语义：DLY 重 lane 在 DONE
      // 拍尚有 dly FIFO 在途词，settle 300 拍后必须补齐到 2N——区分"在途"
      // 与"真丢发"）
      for (i = 0; i < 52; i = i + 1)
        if (n_issue[i] !== 2*ACT_N[i])
          $display("INFO lane%0d issue=%0d < %0d (DONE 拍在途，非错误，待 settle)", ACT_ID[i], n_issue[i], 2*ACT_N[i]);
      repeat (300) @(posedge clk);
      for (i = 0; i < 52; i = i + 1)
        if (n_issue[i] !== 2*ACT_N[i]) begin
          errors = errors + 1;
          $display("ERR lane%0d issue=%0d != %0d (settle 300 拍后仍缺)", ACT_ID[i], n_issue[i], 2*ACT_N[i]);
        end
      if (errors == 0) $display("GATE_E_NO_REPRO: 两遍完成全部正确 —— 板测挂死未复现");
      else $display("GATE_E_NO_REPRO_BUT_ERR: 完成 but errors=%0d", errors);
      $display("TB_VERDICT: NO_REPRO");
    end
    $finish;
  end

  function integer tot_words;
    integer t;
    begin
      tot_words = 0;
      for (t = 0; t < 52; t = t + 1) tot_words = tot_words + ACT_N[t];
    end
  endfunction

  // 看门狗
  initial begin
    forever begin
      @(posedge clk); cyc = cyc + 1;
      if (cyc > TIMEOUT_CYC + 2000) begin $display("TIMEOUT"); $finish; end
    end
  end

  // ---- l14_supply：lane14 按迭代重供（板上 ds_t 拓扑模型）----
  // 每次lane14 的 rdi_start（launch/LOOP 迭代重发）后 20 拍起供 65×128b——
  // 对应 lane93 程序重发 → CRI 重放 → ds_t 转置重供。queen fix#3 在每次
  // rdi_start 回卷 wr/rd 双指针，本重供与之配对：每迭代全量重供。
  integer l14j;
  integer l14_sup_n = 0;
  initial begin : l14_supply
    wrd_vld = 1'b0;
    forever begin
      @(posedge clk);
      if (rdi_start && rdi_active_en[14]) begin
        repeat (20) @(posedge clk);          // ds_t 通路延迟
        for (l14j = 0; l14j < 65; l14j = l14j + 1) begin
          @(negedge clk);
          wrd_vld  = 1'b1;
          wrd_data = {4{(l14j[15:0] + 16'hD500)}};
          @(posedge clk);
        end
        @(negedge clk);
        wrd_vld = 1'b0;
        l14_sup_n = l14_sup_n + 1;
        $display("[%0t] l14_supply 完成第 %0d 次重供（65 词）", $time, l14_sup_n);
      end
    end
  end

endmodule
