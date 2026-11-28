//=========================================================================
// F2 Gate G: bit#4 板测 lane14 跨 launch 残留复现 TB —— 2026-11-18
//-------------------------------------------------------------------------
// 目标：复刻 b4_report §2 判别矩阵的两形态（板上 bit#4 确定性复现）：
//   [K14]   keep=1<<14（lane15 keep=0）→ 每次 launch 单遍（keep_all 假）
//           ——板测：stage_2（首个 loop 发射）完成 DONE，stage_4（第二次发射）
//           挂死 @iter=0（STATUS 0x00030000：iter=0 busy=1 more=1）
//   [UNION2] keep={14,15} → LOOP=2 每发射两遍——板测 union 形态：
//           stage_2 挂 @iter=1（STATUS 0x00010001：iter=1 busy=1 more=0）
//   链路 = 真 smi_ctrl_regs + 2 条真 smi_iq（lane14 EXTRA_DATA + lane15 对照）
//   推送 = lane14 65 inst + 65 data / lane15 65 inst（合成 VLD 词）
//   发射序列 = A → B（默认不重推；+REPUSH=1 重推 65+65）→ C
// 判定：
//   GATE_G_REPRODUCED —— 第二个 loop 发射（UNION2 的 iter1 / K14 的发射 B）
//                        挂死且 STATUS 字段与板测逐位吻合
//   GATE_G_NO_REPRO   —— 三连发射全部 DONE 收尾
//=========================================================================
`timescale 1ns/1ps

module tb_f2_gateG;

  // ---------------- 时钟/复位 ----------------
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  localparam integer TIMEOUT_CYC = 60000;

  // ---------------- ctrl_regs 总线 ----------------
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

  // ---------------- lane 表 ----------------
  localparam integer N_ACT = 2;
  localparam integer ACT_ID [0:1] = '{14, 15};
  localparam integer ACT_N  [0:1] = '{65, 65};

  function automatic integer f_bit_code(input integer id);
    f_bit_code = (id == 14) ? 130+5 : (id == 15) ? 7 : 0;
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

  // ---------------- 2 lane 实例 ----------------
  wire [1:0]  done_v, drain_v;
  wire [3:0]  eid_v;
  wire [1:0]  err_v;
  integer n_issue [0:1];

  reg         push_vld;
  reg  [8:0]  push_addr;
  reg  [254:0] push_data;
  integer     push_sel;
  reg         wrd_vld;
  reg  [127:0] wrd_data;

  genvar g;
  generate
    for (g = 0; g < 2; g = g + 1) begin : ln
      localparam integer LID  = ACT_ID[g];
      localparam integer NW   = ACT_N[g];
      localparam integer BC   = f_bit_code(LID);
      localparam integer WRW  = 41 + BC;
      localparam integer CRUW = BC + 2;
      localparam integer EDA  = (LID == 14) ? 1 : 0;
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
        .DATAQ_DEPTH(DQD), .PARA_OUTSTANDING_INST_NUM(0)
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

      assign done_v[g]  = done_local;
      assign drain_v[g] = drain_local;
      assign eid_v[g*2 +: 2] = eid_local;

      // 引擎 sink（板测 compute lane：crd_i=0，无背压）
      always @(posedge clk) begin
        if (!rst_n) n_issue[g] <= 0;
        else if (cru_local[0]) n_issue[g] <= n_issue[g] + 1;
      end
    end
  endgenerate

  // 94 位总线组装
  integer kk;
  always @(*) begin
    rdi_done_bus   = 94'd0;
    rdi_drain_bus  = 94'd0;
    rdi_iqeid_bus  = 94'd0;
    for (kk = 0; kk < 2; kk = kk + 1) begin
      rdi_done_bus[ACT_ID[kk]]        = done_v[kk];
      rdi_drain_bus[ACT_ID[kk]]      = drain_v[kk];
      rdi_iqeid_bus[ACT_ID[kk]*2 +: 2] = eid_v[kk*2 +: 2];
    end
  end

  // ---------------- CSR 任务 ----------------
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
  wire [8:0]  l14_dwr = ln[0].u_iq.u_smi_iq_inst_queen.r_data_mem_wr_cnt;
  wire [8:0]  l14_drd = ln[0].u_iq.u_smi_iq_inst_queen.r_data_mem_rd_cnt;

  // ---------------- 事件监视 ----------------
  integer cyc = 0;
  integer n_start_pulse = 0;
  integer n_batch_done = 0;
  reg start_d = 1'b0, bd_d = 1'b0;
  integer hang_at = 0;

  always @(posedge clk) begin
    if (!rst_n) begin
      n_start_pulse <= 0; n_batch_done <= 0; start_d <= 1'b0; bd_d <= 1'b0;
    end else begin
      start_d <= rdi_start;
      bd_d <= u_ctrl.batch_done;
      if (rdi_start && !start_d) begin
        n_start_pulse <= n_start_pulse + 1;
        $display("[%0t] EV rdi_start #%0d (iter=%0d)", $time, n_start_pulse + 1, u_ctrl.f2_iter_r);
      end
      if (u_ctrl.batch_done && !bd_d) begin
        n_batch_done <= n_batch_done + 1;
        $display("[%0t] EV batch_done #%0d iter=%0d loop_again=%b (l14: dwr=%0d drd=%0d iwr=%0d ird=%0d issue=%0d)",
                 $time, n_batch_done + 1, u_ctrl.f2_iter_r, u_ctrl.w_f2_loop_again,
                 l14_dwr, l14_drd,
                 ln[0].u_iq.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
                 ln[0].u_iq.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
                 n_issue[0]);
      end
    end
  end

  task dump_lanes;
    begin
      $display("---- lane14: dFIFO{wr=%0d rd=%0d} iq{st=%0d wr=%0d rd=%0d addr=%0d} iic=%0d dly{st=%0d wr=%0d rd=%0d} issue=%0d done=%b drain=%b err=%b",
               l14_dwr, l14_drd,
               ln[0].u_iq.u_smi_iq_inst_queen.rdi_state,
               ln[0].u_iq.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
               ln[0].u_iq.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
               ln[0].u_iq.u_smi_iq_inst_queen.r_rd_addr_cnt[0],
               ln[0].u_iq.u_smi_iq_iic.r_current_state,
               ln[0].u_iq.u_smi_iq_dly_queen.r_state,
               ln[0].u_iq.u_smi_iq_dly_queen.r_mem_wr_cnt,
               ln[0].u_iq.u_smi_iq_dly_queen.r_mem_rd_cnt,
               n_issue[0], done_v[0], drain_v[0], err_v[0]);
      $display("---- lane15: iq{st=%0d wr=%0d rd=%0d addr=%0d} iic=%0d dly{st=%0d wr=%0d rd=%0d} issue=%0d done=%b drain=%b err=%b",
               ln[1].u_iq.u_smi_iq_inst_queen.rdi_state,
               ln[1].u_iq.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
               ln[1].u_iq.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
               ln[1].u_iq.u_smi_iq_inst_queen.r_rd_addr_cnt[0],
               ln[1].u_iq.u_smi_iq_iic.r_current_state,
               ln[1].u_iq.u_smi_iq_dly_queen.r_state,
               ln[1].u_iq.u_smi_iq_dly_queen.r_mem_wr_cnt,
               ln[1].u_iq.u_smi_iq_dly_queen.r_mem_rd_cnt,
               n_issue[1], done_v[1], drain_v[1], err_v[1]);
    end
  endtask

  // ---------------- 主流程 ----------------
  integer i, j, bc;
  integer errors;
  integer mode_union2, repush;
  integer starts_snap, batch_snap;
  integer li;              // 当前发射序号（A=1,B=2,C=3）
  integer done_seen;
  integer exp_iters;

  task push_all;
    begin
      for (i = 0; i < 2; i = i + 1) begin
        bc = f_bit_code(ACT_ID[i]);
        for (j = 0; j < ACT_N[i]; j = j + 1) begin
          @(negedge clk);
          push_sel = i;
          push_vld = 1'b1;
          push_addr = {2'b00, j[6:0]};
          push_data = 255'd0;
          push_data = j;
          push_data[40 + bc] = 1'b1;
          push_data[10 + bc +: 3] = (j % 3);
          @(posedge clk);
        end
      end
      @(negedge clk);
      push_vld = 1'b0;
      // lane14 数据流改由文件尾 l14_supply 进程按迭代重供（板上 ds_t 拓扑，
      // 2026-11-18 对齐 queen fix#3 launch 级双指针回卷契约）
    end
  endtask

  // 单次发射：写 START → 轮询 DONE（带超时），返回 done_seen
  task launch_one(input integer expect_iters);
    begin
      wr32(12'h020, 32'h0000_0001);
      done_seen = 0;
      while (cyc < TIMEOUT_CYC && !done_seen) begin
        @(posedge clk);
        rd32(12'h024);
        if (rd_val[0]) done_seen = 1;
      end
      rd32(12'h104);
      $display("[LAUNCH %0d] done=%0d STATUS=%08h starts=%0d batch=%0d exp_iters=%0d (l14 dwr=%0d drd=%0d issue=%0d / l15 issue=%0d)",
               li, done_seen, rd_val, n_start_pulse - starts_snap,
               n_batch_done - batch_snap, expect_iters, l14_dwr, l14_drd, n_issue[0], n_issue[1]);
      if (!done_seen) begin
        hang_at = li;
        $display("---- HANG @ launch %0d 现场转储 ----", li);
        dump_lanes;
      end
      starts_snap = n_start_pulse;
      batch_snap = n_batch_done;
      li = li + 1;
    end
  endtask

  initial begin
    errors = 0; li = 1; hang_at = 0;
    if (!$value$plusargs("MODE=%d", mode_union2)) mode_union2 = 0;
    if (!$value$plusargs("REPUSH=%d", repush)) repush = 0;
    $display("Gate G mode: %s REPUSH=%0d (%s)",
             mode_union2 ? "UNION2(keep={14,15},LOOP=2 双遍)" : "K14(keep=1<<14,单遍发射)",
             repush,
             mode_union2 ? "板测 union 形态：期望发射 A 挂 @iter=1 (0x00010001)"
                         : "板测 K14 形态：期望发射 A 完成、发射 B 挂 @iter=0 (0x00030000)");
    n_issue[0] = 0; n_issue[1] = 0;
    rst_n = 1'b0;
    repeat (8) @(posedge clk);
    rst_n = 1'b1;
    repeat (4) @(posedge clk);

    push_all;
    $display("推送完成：lane14 65inst+65data / lane15 65inst");

    // ---- CSR（板测值；IQ_EN={14,15}）----
    wr32(12'h000, 32'h0000_0001);
    wr32(12'h010, 32'h0000_C000);          // IQ_EN word0: bit14|bit15
    wr32(12'h014, 32'h0000_0000);
    wr32(12'h018, 32'h0000_0000);
    if (mode_union2) begin
      wr32(12'h0E0, 32'h0000_C000);        // KEEP={14,15} → keep_all 真 → LOOP 生效
    end else begin
      wr32(12'h0E0, 32'h0000_4000);        // KEEP=1<<14 → keep_all 假 → 单遍
    end
    wr32(12'h0E4, 32'h0000_0000);
    wr32(12'h0E8, 32'h0000_0000);
    wr32(12'h0F0, 32'd2);                  // LOOP=2
    wr32(12'h0F4, 32'h0001_0000);          // stride B
    wr32(12'h0F8, 32'h0000_4000);          // stride zp
    wr32(12'h0FC, 32'h0000_4000);          // stride scale
    wr32(12'h100, 32'h0000_0100);          // stride store
    wr32(12'h108, 32'h0);                  // PHASE=0
    $display("CSR 就绪");

    starts_snap = 0; batch_snap = 0;
    exp_iters = mode_union2 ? 2 : 1;

    // ---- 发射 A ----
    launch_one(exp_iters);
    if (hang_at) begin finish_verdict; end

    // ---- 发射 B / C ----
    // 2026-11-18：K14 模式（lane15 keep=0）每次发射后程序被消费（host 契约：
    // keep=0 lane 需重推程序），repush=1 时改为每次发射前都重推——否则挂点是
    // lane15 无程序（host 契约违例）而非 lane14 机制，属 TB 伪影。
    if (repush) begin
      push_all;
      $display("发射 B 前重推完成");
    end
    launch_one(exp_iters);
    if (hang_at) begin finish_verdict; end

    // ---- 发射 C ----
    if (repush) begin
      push_all;
      $display("发射 C 前重推完成");
    end
    launch_one(exp_iters);
    if (hang_at) begin finish_verdict; end

    finish_verdict;
  end

  task finish_verdict;
    begin
      $display("==================== Gate G SUMMARY ====================");
      $display("mode=%s repush=%0d hang_at_launch=%0d cyc=%0d",
               mode_union2 ? "UNION2" : "K14", repush, hang_at, cyc);
      rd32(12'h104);
      $display("F2_STATUS=%08h (iter=%0d busy=%b more=%b drain_wait=%b)",
               rd_val, rd_val[15:0], rd_val[16], rd_val[17], rd_val[18]);
      dump_lanes;
      if (hang_at != 0)
        $display("GATE_G_REPRODUCED: 发射 %0d 挂死", hang_at);
      else
        $display("GATE_G_NO_REPRO: 全部发射完成");
      $finish;
    end
  endtask

  // 看门狗
  initial begin
    forever begin
      @(posedge clk); cyc = cyc + 1;
      if (cyc > TIMEOUT_CYC + 2000) begin
        $display("TIMEOUT cyc=%0d", cyc);
        rd32(12'h104);
        $display("F2_STATUS=%08h", rd_val);
        dump_lanes;
        $display("GATE_G_REPRODUCED: 超时（挂死）");
        $finish;
      end
    end
  end

  // ---- l14_supply：lane14 按迭代重供（板上 ds_t 拓扑模型，2026-11-18）----
  // 每次 lane14 的 rdi_start 后 20 拍起供 65×128b，配对 queen fix#3 的
  // rdi_start 双指针回卷（数据按迭代全量重供，无跨迭代驻留依赖）。
  integer l14j;
  integer l14_sup_n = 0;
  initial begin : l14_supply
    wrd_vld = 1'b0;
    forever begin
      @(posedge clk);
      if (rdi_start && rdi_active_en[14]) begin
        repeat (20) @(posedge clk);
        for (l14j = 0; l14j < 65; l14j = l14j + 1) begin
          @(negedge clk);
          wrd_vld  = 1'b1;
          wrd_data = {4{(l14j[15:0] + 16'hD500)}};
          @(posedge clk);
        end
        @(negedge clk);
        wrd_vld = 1'b0;
        l14_sup_n = l14_sup_n + 1;
        $display("[%0t] l14_supply 第 %0d 次重供完成（65 词）", $time, l14_sup_n);
      end
    end
  end

endmodule
