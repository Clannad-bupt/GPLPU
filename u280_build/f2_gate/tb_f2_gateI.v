//=========================================================================
// F2 Gate I: lane14 供数链保真复现 TB —— 2026-11-18 (v2)
//-------------------------------------------------------------------------
// 保真度升级 vs Gate G：lane14 数据不再 TB 预推（板上 wrd 恒由 smi_ds_t 驱动，
// smi_top:648），改走真 smi_ds_t + CRD 节拍/CRI 指挥回放（= lane93/lane15
// fabric 供数链的行为模型，k11/C2 定案节拍：每遍 64 词 = 会话1(16) + 会话2(16)
// + bypass(8组×4)）。
//
// SEQ（两形态都 keep_all=真，与板测一致）：
//   U: active={14,93} keep={14,93} LOOP=2，1 次 START（iter0+refire 两遍）
//   K: 同上配置，3 次 START（每 launch 两遍）——板测 K14 = 每 stage 一次 START
//
// 供数损伤模式（SUP）：
//   0 = 健康（每遍全额 64 词重供）
//   1 = [U] union 复现：iter0 健康 64 + drain 窗口落 1 杂散 bypass 词
//       （消耗 r_data_new_push → dwr 64→1 回卷清掉驻留）+ refire 仅 32 bypass
//       → 取指卡中部 f1_hold=1 → 期望 HANG iter1 0x00010001（板测 union 签名）
//   2 = [K] K14 复现：每遍健康 64 + 每 launch batch 完成后落 2 个超供词
//       （首个消耗 flag → dwr→2）→ 下 launch iter0 供数 append 到 dwr=66
//       → 尾词 fifo_empty(66≠64) 永假 → 期望 launch2 HANG iter0 0x00030000
//   3 = [U] ds_t 卡死会话注入：iter0 健康 + drain 窗口注入杂散 T0+8 拍
//       （slot0 填满 stale、session 卡 issue_cnt=1）+ refire 全额 64
//       → pre-fix：refire 会话1 的 T0 被误配为 T1 → 出 8 stale 词（词数仍 64，
//       完成但数据夹陈旧）→ 数据新鲜度检查 FAIL；fix B(session_abort) 后全新鲜
//
// 判定：GATE_I_REPRODUCED（板签名复现）/ GATE_I_CLEAN（全完成）
//   U,SUP=3 与 K,SUP=2 的 stale_cnt 是 fix A/B 的疗效判据
//=========================================================================
`timescale 1ns/1ps

module tb_f2_gateI;

  // ---------------- 时钟/复位 ----------------
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  localparam integer TIMEOUT_CYC = 60000;

  // ---------------- ctrl_regs 总线（同 Gate G） ----------------
  reg  [3:0]   cfg_reg_we  = 4'd0;
  reg  [11:0]  cfg_reg_addr = 12'd0;
  reg  [127:0] cfg_wdata   = 128'd0;
  reg  [93:0]  rdi_done_bus, rdi_drain_bus;
  reg  [187:0] rdi_iqeid_bus;

  wire        cfg_en, cfg_rst_pulse, rdi_start, intr_out, smc_id_valid, axi_addr_clr;
  wire [127:0] iq_en_bus, rdi_active_en, cfg_rdata;
  wire [1:0]  rdi_iqsid;
  wire [4:0]   smc_id_out;
  wire [93:0]  iq_keep_bus;
  wire [39:0]  f2_patch_b, f2_patch_zp, f2_patch_scale, f2_patch_store;
  wire        f2_phase_mode;
  wire [15:0] f2_bank_patch;
  wire        f2_acc_mode;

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

  // ---------------- lane14（EXTRA_DATA DUT）+ lane93（伴随 lane） ----------------
  // lane14: BIT_CODE=135 → WR_INST_WIDTH=176, CRUW=137
  // lane93: BIT_CODE=7   → WR_INST_WIDTH=48,  CRUW=9
  wire [136:0] cru14;
  wire [8:0]   cru93;
  wire done14, done93, drain14, drain93;
  wire [1:0] eid14, eid93;
  reg  err14, err93;
  wire unused_rdy14, unused_rdy93, unused_hold14;
  wire [5:0] unused_iid;
  wire [2:0] unused_ed;
  wire unused_wraf, unused_wrdf;
  wire [1:0] unused_outst;
  integer n_issue14, n_issue93;

  reg         push_vld;
  reg  [8:0]  push_addr;
  reg  [175:0] push_data;
  integer     push_sel;    // 0=lane14, 1=lane93

  wire rdi_start_w = rdi_start & rdi_active_en[14];

  // ---------------- 真 smi_ds_t（lane14 数据源，板上唯一 wrd 驱动） ----------------
  wire [127:0] ds_t_data_out;
  wire        ds_t_data_vld, ds_t_inst_done;
  reg  [4:0]  cri;
  reg  [128:0] crd;
  initial begin cri = 5'd0; crd = 129'd0; end

`ifdef GATEI_ABORT
  smi_ds_t u_ds_t (
    .clk(clk), .rst_n(rst_n),
    .i_crd_shiftdn(crd), .cri_ds_t(cri),
    .data_out(ds_t_data_out), .data_out_vld(ds_t_data_vld),
    .inst_done(ds_t_inst_done),
    .session_abort(rdi_start_w)
  );
`else
  smi_ds_t u_ds_t (
    .clk(clk), .rst_n(rst_n),
    .i_crd_shiftdn(crd), .cri_ds_t(cri),
    .data_out(ds_t_data_out), .data_out_vld(ds_t_data_vld),
    .inst_done(ds_t_inst_done)
  );
`endif

  smi_iq #(
    .PARA_IQ_ID(14), .SMI_IQ_AMOUNT(94), .INSTQ_DEPTH(128),
    .EXTRA_ADDR(0), .EXTRA_DATA(1), .WR_DATA_WIDTH(128),
    .DATAQ_DEPTH(128), .PARA_OUTSTANDING_INST_NUM(0)
  ) u_iq14 (
    .clk(clk), .rst_n(rst_n),
    .cru_o(cru14), .inst_id(unused_iid), .inst_rdy(unused_rdy14),
    .crd_i(5'd0),
    .inst_rdy_in({94{1'b1}}), .inst_jump_in(32'd0),
    .rdi_start(rdi_start_w), .rdi_iqsid(rdi_iqsid),
    .rdi_done(done14), .rdi_iqeid(eid14),
    .drain_idle(drain14),
    .wri_data(push_data), .wri_vld(push_vld & (push_sel == 0)),
    .wri_addr(push_addr),
    .wra_data(32'd0), .wra_vld(1'b0), .wra_start(1'b0), .wra_end(1'b0),
    .wra_iqsid(2'b0), .wra_full(unused_wraf),
    .wrd_data(ds_t_data_out), .wrd_vld(ds_t_data_vld),
    .wrd_full(unused_wrdf),
    .keep_i(iq_keep_bus[14]),
    .f2_patch_b(f2_patch_b), .f2_patch_zp(f2_patch_zp),
    .f2_patch_scale(f2_patch_scale), .f2_patch_store(f2_patch_store),
    .f2_phase_mode(f2_phase_mode),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .err(err14), .err_detail(unused_ed),
    .dbg_req_hold_o(unused_hold14), .outstanding_inst_num(unused_outst)
  );

  smi_iq #(
    .PARA_IQ_ID(93), .SMI_IQ_AMOUNT(94), .INSTQ_DEPTH(128),
    .EXTRA_ADDR(0), .EXTRA_DATA(0), .WR_DATA_WIDTH(32),
    .DATAQ_DEPTH(8), .PARA_OUTSTANDING_INST_NUM(4)
  ) u_iq93 (
    .clk(clk), .rst_n(rst_n),
    .cru_o(cru93), .inst_id(unused_iid), .inst_rdy(unused_rdy93),
    .crd_i(5'd0),
    .inst_rdy_in({94{1'b1}}), .inst_jump_in(32'd0),
    .rdi_start(rdi_start & rdi_active_en[93]), .rdi_iqsid(rdi_iqsid),
    .rdi_done(done93), .rdi_iqeid(eid93),
    .drain_idle(drain93),
    .wri_data(push_data[47:0]), .wri_vld(push_vld & (push_sel == 1)),
    .wri_addr(push_addr),
    .wra_data(32'd0), .wra_vld(1'b0), .wra_start(1'b0), .wra_end(1'b0),
    .wra_iqsid(2'b0), .wra_full(unused_wraf),
    .wrd_data(32'd0), .wrd_vld(1'b0),
    .wrd_full(unused_wraf),
    .keep_i(iq_keep_bus[93]),
    .f2_patch_b(f2_patch_b), .f2_patch_zp(f2_patch_zp),
    .f2_patch_scale(f2_patch_scale), .f2_patch_store(f2_patch_store),
    .f2_phase_mode(f2_phase_mode),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .err(err93), .err_detail(unused_ed),
    .dbg_req_hold_o(), .outstanding_inst_num()
  );

  // ---------------- 总线组装 ----------------
  always @(*) begin
    rdi_done_bus   = 94'd0;
    rdi_drain_bus  = 94'd0;
    rdi_iqeid_bus  = 187'd0;
    rdi_done_bus[14] = done14;  rdi_drain_bus[14] = drain14;
    rdi_iqeid_bus[14*2 +: 2] = eid14;
    rdi_done_bus[93] = done93;  rdi_drain_bus[93] = drain93;
    rdi_iqeid_bus[93*2 +: 2] = eid93;
  end

  // ---------------- CSR 任务（BE lane = addr[3:2]，同 Gate G） ----------------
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

  // ---------------- lane14 内部镜像 ----------------
  wire [8:0] l14_dwr = u_iq14.u_smi_iq_inst_queen.r_data_mem_wr_cnt;
  wire [8:0] l14_drd = u_iq14.u_smi_iq_inst_queen.r_data_mem_rd_cnt;
  wire       l14_hold = u_iq14.u_smi_iq_inst_queen.r_req_hold;

  // ---------------- 事件监视 ----------------
  integer cyc = 0;
  integer n_start_pulse = 0;
  reg start_d = 1'b0;
  integer hang_launch = 0;
  integer n_sup_word = 0;

  // 词标签监测：data_out_vld 逐词记录 {tag[15:0], cnt[15:0]}（crd[127:112]/[111:96]）
  integer mon_n = 0;
  reg [31:0] mon_tag [0:511];
  always @(posedge clk) begin
    if (!rst_n) begin
      n_start_pulse <= 0; start_d <= 1'b0; n_sup_word <= 0; mon_n <= 0;
    end else begin
      start_d <= rdi_start_w;
      if (rdi_start_w && !start_d) begin
        n_start_pulse <= n_start_pulse + 1;
        $display("[%0t] EV rdi_start#%0d iter=%0d l14: dwr=%0d drd=%0d",
                 $time, n_start_pulse + 1, u_ctrl.f2_iter_r, l14_dwr, l14_drd);
      end
      if (ds_t_data_vld) begin
        n_sup_word <= n_sup_word + 1;
        if (mon_n < 512) begin
          mon_tag[mon_n] <= {ds_t_data_out[127:112], ds_t_data_out[111:96]};
          mon_n <= mon_n + 1;
        end
      end
    end
  end

  // ---------------- 程序推送 ----------------
  // lane14：64×WRD（valid=1/jump=0/embed[173:171]=111/loops=0）+ 1×jump-end 尾词
  // lane93：48×WRD 纯词（bit47=valid, embed=0）——非 EXTRA_DATA done=计数对齐，
  //         无需 jump 尾（板上真 q93 = 48 词无尾；Gate G 已证纯词流可完成）
  task push_all;
    integer j;
    begin
      for (j = 0; j < 65; j = j + 1) begin
        @(negedge clk);
        push_sel = 0;
        push_vld = 1'b1;
        push_addr = {2'b00, j[6:0]};
        push_data = 176'd0;
        push_data[175] = 1'b1;
        if (j < 64) begin
          push_data[173:171] = 3'b111;
          push_data[134:0]   = j;
        end else begin
          push_data[174] = 1'b1;
          push_data[41:40] = 2'b11;
        end
        @(posedge clk);
      end
      for (j = 0; j < 48; j = j + 1) begin
        @(negedge clk);
        push_sel = 1;
        push_vld = 1'b1;
        push_addr = {2'b00, j[6:0]};
        push_data = 176'd0;
        push_data[47] = 1'b1;
        push_data[6:0] = j;
        @(posedge clk);
      end
      @(negedge clk);
      push_vld = 1'b0;
    end
  endtask

  // ---------------- CRI/CRD 驱动（k11 节拍回放） ----------------
  // 供数协议（与 smi_ds_t.v 逐行核对）：
  //   T0 分支: cri_vld&&!bypass&&!session_active&&issue_cnt==0 → 开 pair_slot_lo
  //   T1 分支: cri_vld&&!bypass&&session_active&&issue_cnt==1 → 开 pair_slot_hi
  //   填充: both_open 后非 interleave → 先填 lo(8 拍) 再 hi(8 拍)，共 16 拍
  //   输出: both ready → start_out → 16 词（beat 0-7 从 lo、8-15 从 hi）
  //   bypass: cri_bypass&&crd_vld 同拍 → 下一拍直出
  integer SUP_MODE, SUP_LAT;

  task cri_pulse(input [4:0] v);
    begin
      cri = v; @(negedge clk); cri = 5'd0;
    end
  endtask
  task crd_beat(input [15:0] tag, input [15:0] cnt);
    begin
      crd = 129'd0;
      crd[0] = 1'b1;
      crd[127:112] = tag;
      crd[111:96]  = cnt;
      @(negedge clk);
      crd = 129'd0;
    end
  endtask
  task cri_bypass_crd(input [15:0] tag, input [15:0] cnt);
    begin
      cri = 5'b00011;                  // {vld, bypass}
      crd = 129'd0;
      crd[0] = 1'b1;
      crd[127:112] = tag;
      crd[111:96]  = cnt;
      @(negedge clk);
      cri = 5'd0; crd = 129'd0;
    end
  endtask

  // 一遍全额 64 词：会话1(16) + 会话2(16) + bypass(8组×4)
  task supply_full(input [15:0] tag);
    integer b, g;
    begin
      repeat (SUP_LAT) @(negedge clk);
      cri_pulse(5'b00001);                          // T0 grp0 → slot0
      cri_pulse(5'b00001);                          // T1 → slot1
      for (b = 0; b < 16; b = b + 1) crd_beat(tag, b);
      repeat (24) @(negedge clk);                   // 等 16 词出完+会话关闭
      cri_pulse(5'b00101);                          // T0 grp1 → slot2
      cri_pulse(5'b00001);                          // T1 → slot3
      for (b = 0; b < 16; b = b + 1) crd_beat(tag, 16+b);
      repeat (24) @(negedge clk);
      for (g = 0; g < 8; g = g + 1) begin
        for (b = 0; b < 4; b = b + 1)
          cri_bypass_crd(tag, 32 + g*4 + b);
        repeat (12) @(negedge clk);
      end
    end
  endtask

  // 短供 32 词（仅 bypass）
  task supply_bypass32(input [15:0] tag);
    integer b, g;
    begin
      repeat (SUP_LAT) @(negedge clk);
      for (g = 0; g < 8; g = g + 1) begin
        for (b = 0; b < 4; b = b + 1)
          cri_bypass_crd(tag, 32 + g*4 + b);
        repeat (12) @(negedge clk);
      end
    end
  endtask

  // 供数驱动：按 rdi_start 脉冲序号（每脉冲=一遍）
  //   U: 脉冲1=launch1.iter0  脉冲2=launch1.refire
  //   K: 脉冲1-2=launch1 两遍, 3-4=launch2, 5-6=launch3
  integer total_iters;
  integer stale_cnt_result = 0;

  // ---------------- 发射与轮询 ----------------
  integer li = 1;
  integer done_seen;

  task launch_one;
    begin
      wr32(12'h020, 32'h0000_0001);
      done_seen = 0;
      while (cyc < TIMEOUT_CYC && !done_seen) begin
        @(posedge clk);
        rd32(12'h024);
        if (rd_val[0]) done_seen = 1;
      end
      rd32(12'h104);
      $display("[LAUNCH %0d] done=%0d STATUS=%08h (iter=%0d busy=%b more=%b dw=%b) l14: dwr=%0d drd=%0d hold=%b sup=%0d issue=%0d",
               li, done_seen, rd_val, rd_val[15:0], rd_val[16], rd_val[17], rd_val[18],
               l14_dwr, l14_drd, l14_hold, n_sup_word, n_issue14);
      if (!done_seen) begin
        hang_launch = li;
        $display("---- HANG @ launch %0d 现场转储 ----", li);
        dump_state;
      end
      li = li + 1;
    end
  endtask

  task dump_state;
    begin
      $display("---- lane14: iq{st=%0d wr=%0d rd=%0d addr=%0d} dFIFO{dwr=%0d drd=%0d newpush=%b} hold=%b iic=%0d dly{st=%0d wr=%0d rd=%0d} err=%b",
               u_iq14.u_smi_iq_inst_queen.rdi_state,
               u_iq14.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
               u_iq14.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
               u_iq14.u_smi_iq_inst_queen.r_rd_addr_cnt[0],
               l14_dwr, l14_drd,
               u_iq14.u_smi_iq_inst_queen.r_data_new_push,
               l14_hold,
               u_iq14.u_smi_iq_iic.r_current_state,
               u_iq14.u_smi_iq_dly_queen.r_state,
               u_iq14.u_smi_iq_dly_queen.r_mem_wr_cnt,
               u_iq14.u_smi_iq_dly_queen.r_mem_rd_cnt, err14);
      $display("---- ds_t: sess_active=%b issue_cnt=%0d out_phase=%b beat_rd=%0d beat_out=%0d slot_en=%b%b%b%b sup_words=%0d",
               u_ds_t.session_active, u_ds_t.issue_cnt, u_ds_t.out_phase,
               u_ds_t.beat_rd, u_ds_t.beat_out,
               u_ds_t.slot_en[3], u_ds_t.slot_en[2], u_ds_t.slot_en[1], u_ds_t.slot_en[0],
               n_sup_word);
      $display("---- lane93: iq{st=%0d wr=%0d rd=%0d} iic=%0d dly{st=%0d wr=%0d rd=%0d} done=%b",
               u_iq93.u_smi_iq_inst_queen.rdi_state,
               u_iq93.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
               u_iq93.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
               u_iq93.u_smi_iq_iic.r_current_state,
               u_iq93.u_smi_iq_dly_queen.r_state,
               u_iq93.u_smi_iq_dly_queen.r_mem_wr_cnt,
               u_iq93.u_smi_iq_dly_queen.r_mem_rd_cnt, done93);
    end
  endtask

  // ---------------- 主流程 ----------------
  integer seq_u, i, j;
  integer errors = 0;

  initial begin
    if (!$value$plusargs("SEQ=%d", seq_u)) seq_u = 0;       // 0=K, 1=U
    if (!$value$plusargs("SUP=%d", SUP_MODE)) SUP_MODE = 0;
    if (!$value$plusargs("LAT=%d", SUP_LAT)) SUP_LAT = 20;
    $display("Gate I: SEQ=%s SUP=%0d LAT=%0d",
             seq_u ? "UNION(1xSTART,LOOP=2双遍)" : "K14(3xSTART,每launch双遍)",
             SUP_MODE, SUP_LAT);
    n_issue14 = 0; n_issue93 = 0;
    rst_n = 1'b0;
    repeat (8) @(posedge clk);
    rst_n = 1'b1;
    repeat (4) @(posedge clk);

    push_all;
    $display("推送完成：lane14 65 inst / lane93 49 inst（数据走 ds_t，不预推）");

    // ---- CSR：active={14,93} keep={14,93}（keep_all 真）LOOP=2 ----
    wr32(12'h000, 32'h0000_0001);
    wr32(12'h010, 32'h0000_4000);          // IQ_EN word0 bit14
    wr32(12'h014, 32'h0000_0000);
    wr32(12'h018, 32'h2000_0000);          // IQ_EN word2 bit93
    wr32(12'h01C, 32'h0000_0000);
    wr32(12'h0E0, 32'h0000_4000);          // KEEP word0 bit14
    wr32(12'h0E4, 32'h0000_0000);
    wr32(12'h0E8, 32'h2000_0000);          // KEEP word2 bit93 → keep_all 真
    wr32(12'h0EC, 32'h0000_0000);
    wr32(12'h0F0, 32'd2);                  // LOOP=2
    wr32(12'h0F4, 32'd0);                  // stride 全 0
    wr32(12'h0F8, 32'd0);
    wr32(12'h0FC, 32'd0);
    wr32(12'h100, 32'd0);
    wr32(12'h108, 32'd0);                  // PHASE=0
    $display("CSR 就绪");

    if (seq_u) begin
      // ============ U：1 次 START，脉冲 1-2 ============
      fork
        begin : sup_drv_u
          integer my_iter;
          // 脉冲 1（iter0）供数
          wait (n_start_pulse >= 1); @(negedge clk);
          if (SUP_MODE == 1 || SUP_MODE == 3)
            supply_full(16'h0001);
          else
            supply_full(16'h0001);
          if (SUP_MODE == 1) begin
            // drain 窗口杂散词：消耗 r_data_new_push → dwr 64→1 清驻留
            repeat (60) @(negedge clk);
            $display("[%0t] 注入 drain 窗口杂散 bypass 词（union 复现）", $time);
            cri_bypass_crd(16'hAA01, 16'h0001);
          end
          if (SUP_MODE == 3) begin
            // drain 窗口注入卡死会话：杂散 T0 + 8 拍填 slot0（stale）
            repeat (60) @(negedge clk);
            $display("[%0t] 注入 drain 窗口杂散 T0+8拍（ds_t 卡死会话复现）", $time);
            cri_pulse(5'b00001);
            for (j = 0; j < 8; j = j + 1) crd_beat(16'hAA03, j);
          end
          // 脉冲 2（refire）供数
          wait (n_start_pulse >= 2); @(negedge clk);
          if (SUP_MODE == 1)
            supply_bypass32(16'h0002);    // 短供 32（板测 union 重供死亡形态）
          else
            supply_full(16'h0002);
        end
        begin : launcher_u
          launch_one;
        end
      join
    end else begin
      // ============ K：3 次 START，脉冲 1-6 ============
      fork
        begin : sup_drv_k
          integer my_iter;
          for (my_iter = 1; my_iter <= 6; my_iter = my_iter + 1) begin
            wait (n_start_pulse >= my_iter);
            @(negedge clk);
            supply_full(my_iter[15:0]);
          end
        end
        begin : launcher_k
          launch_one;
          if (!hang_launch) begin
            if (SUP_MODE == 2) begin
              repeat (30) @(negedge clk);
              $display("[%0t] 注入 batch 间 2 个超供词（K14 复现）", $time);
              cri_bypass_crd(16'hBB01, 16'h0001);
              cri_bypass_crd(16'hBB01, 16'h0002);
            end
            push_all;
            launch_one;
          end
          if (!hang_launch) begin
            if (SUP_MODE == 2) begin
              repeat (30) @(negedge clk);
              cri_bypass_crd(16'hBB02, 16'h0001);
              cri_bypass_crd(16'hBB02, 16'h0002);
            end
            push_all;
            launch_one;
          end
        end
      join
    end

    // SUP=3 数据新鲜度检查：refire（脉冲 2）供数的词里数 tag=0xAA03 的陈旧词
    if (SUP_MODE == 3) begin
      for (j = 0; j < mon_n; j = j + 1)
        if (mon_tag[j][31:16] == 16'hAA03) stale_cnt_result = stale_cnt_result + 1;
      $display("SUP=3 陈旧词计数 stale_cnt=%0d（pre-fix 预期 8 / fix B 后 0）", stale_cnt_result);
    end
    if (SUP_MODE == 2) begin
      stale_cnt_result = 0;
      for (j = 0; j < mon_n; j = j + 1)
        if (mon_tag[j][31:16] == 16'hBB01 || mon_tag[j][31:16] == 16'hBB02)
          stale_cnt_result = stale_cnt_result + 1;
      $display("SUP=2 超供词残留计数 residue_cnt=%0d", stale_cnt_result);
    end

    finish_verdict;
  end

  task finish_verdict;
    begin
      $display("==================== Gate I SUMMARY ====================");
      $display("SEQ=%s SUP=%0d hang_launch=%0d sup_words=%0d cyc=%0d",
               seq_u ? "UNION" : "K14", SUP_MODE, hang_launch, n_sup_word, cyc);
      rd32(12'h104);
      $display("F2_STATUS=%08h (iter=%0d busy=%b more=%b drain_wait=%b) l14_hold=%b",
               rd_val, rd_val[15:0], rd_val[16], rd_val[17], rd_val[18], l14_hold);
      dump_state;
      if (hang_launch != 0)
        $display("GATE_I_REPRODUCED: launch %0d 挂死（板测签名复现）", hang_launch);
      else
        $display("GATE_I_CLEAN: 全部发射完成");
      $finish;
    end
  endtask

  // 引擎 sink
  always @(posedge clk) begin
    if (!rst_n) begin n_issue14 <= 0; n_issue93 <= 0; end
    else begin
      if (cru14[0]) n_issue14 <= n_issue14 + 1;
      if (cru93[0]) n_issue93 <= n_issue93 + 1;
    end
  end

  // 看门狗
  initial begin
    forever begin
      @(posedge clk); cyc = cyc + 1;
      if (cyc > TIMEOUT_CYC + 3000) begin
        $display("TIMEOUT cyc=%0d", cyc);
        rd32(12'h104);
        $display("F2_STATUS=%08h", rd_val);
        dump_state;
        $display("GATE_I_REPRODUCED: 超时（挂死）");
        $finish;
      end
    end
  end

endmodule
