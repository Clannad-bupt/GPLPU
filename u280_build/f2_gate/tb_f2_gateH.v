//=========================================================================
// F2 Gate H: bit#4 板测 stride 非零全错 —— lane27 补丁链逐拍地址核查 2026-11-18
//-------------------------------------------------------------------------
// 目标（host 请求 3）：SB/SZ/SS 非零 → 两遍全错（含第一遍）、两遍同值、
//   非步进形态。本门用真 qkvo 65 拍流 + 双 launch × LOOP=2，对 lane27 的
//   每一笔分发词抓两份独立地址探针，与设计期望逐词对账：
//     探针 A（iic 提交拍）：dly_data_valid 拍取上一拍 w_operate_micro_addr
//          （dly_data 与补丁地址在同一时钟沿锁存，寄存器输出稳定，取前一拍
//            组合值即为本笔分发的补丁后地址——非跳变采样）
//     探针 B（引擎口）  ：cru27[0] 脉冲拍取 cru27[54:15] = inst[52:13] = gr_base
//   期望（mode 0 位置白名单，实测 beat 场解码已核）：
//     每迭代 81 词 = [清bank×1] + Σ_{g=0..15}[A, B+0×INC, B+1×INC, zp, scale]
//     地址(beat, fire, it) = min(beat) + fire×INC(beat) + it×stride[组]
//       组 = (beat-1)%4 → 0=A 不补 / 1=B 补 SB / 2=zp 补 SZ / 3=scale 补 SS
//       （B 拍 LOOPS=1 双发射，第二发 +INC=0x100，补丁沿用锁存值；A/zp/scale/
//         清bank 均 LOOPS=0 单发）
//   跨 launch 核查：launch B 的迭代 0 必须全部回落 base+0（ctrl_regs launch
//   清补丁 + iic 组计数归零，无跨 launch 泄漏）。
// 判定：
//   GATE_H_PASS     —— 4 个迭代槽（L1it0/L1it1/L2it0/L2it1）× 双探针 逐词吻合
//   GATE_H_MISMATCH —— 任一槽计数≠81 或地址错位（打印前 12 处差异）
//   → PASS = RTL 补丁链干净（mode0 语义在真拍流下逐词成立），板测 stride 故障
//     在补丁链之外；MISMATCH = 差异形态直接指认根因。
//=========================================================================
`timescale 1ns/1ps

module tb_f2_gateH;

  // ---------------- 时钟/复位 ----------------
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  // ---------------- 引擎模型时序参数（同 Gate D）----------------
  localparam integer CRD_LAT = 100;
  localparam integer EFF_LAT = 100;
  localparam integer MAXFLIGHT = 512;
  localparam integer TIMEOUT_CYC = 500000;
  localparam integer SLOT_BASE = 96;      // 每迭代槽记录容量（81 < 96）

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
  wire        iq27_done_dispatch;
  wire [1:0]  iq27_eid;
  wire [105:0] cru27;               // {inst[103:0], inst_keep, inst_valid}
  wire [4:0]  crd27;
  wire [5:0]  iq27_inst_id;
  wire        iq27_err;
  wire [2:0]  iq27_err_detail;
  wire [1:0]  iq27_outstanding;
  wire        iq27_drain;
  wire        lsu27_done;

  wire rdi_start_gated = rdi_start && rdi_active_en[27];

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
    .f2_phase_mode(f2_phase_mode),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode)
  );

  assign rdi_iqeid_bus = {90'd0, iq27_eid, 54'd0};
  assign rdi_done_bus  = {66'd0, lsu27_done, 27'd0};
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

  smi_iq_lsu_complete u_lsu27 (
    .clk(clk), .rst_n(rst_n),
    .rdi_done_dispatch(iq27_done_dispatch),
    .outstanding_inst_num(iq27_outstanding),
    .rdi_done_out(lsu27_done)
  );

  // ---------------- TB 引擎模型（信用/效应账本，同 Gate D）----------------
  reg  [3:0]  m_seq   [0:MAXFLIGHT-1];
  reg         m_valid [0:MAXFLIGHT-1];
  integer     m_crd_t [0:MAXFLIGHT-1];
  integer     m_eff_t [0:MAXFLIGHT-1];
  reg         m_cred  [0:MAXFLIGHT-1];
  integer     m_wr = 0;
  integer     n_issued = 0;
  integer     n_credited = 0;
  integer     unlanded = 0;
  integer     cyc = 0;
  integer     n_start_pulse = 0;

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
      if (cru27[0]) begin
        m_seq[m_wr]   <= cru27[2+96 -: 4];
        m_valid[m_wr] <= cru27[2];
        m_crd_t[m_wr] <= cyc + CRD_LAT;
        m_eff_t[m_wr] <= cyc + CRD_LAT + EFF_LAT;
        m_cred[m_wr]  <= 1'b0;
        m_wr <= m_wr + 1;
        n_issued <= n_issued + 1;
      end
      oldest = -1;
      for (i = 0; i < m_wr; i = i + 1)
        if (m_valid[i] && !m_cred[i] && m_crd_t[i] <= cyc && (oldest < 0)) oldest = i;
      if (oldest >= 0) begin
        crd_r <= 1'b1;
        crd_seq_r <= m_seq[oldest];
        m_cred[oldest] <= 1'b1;
        n_credited <= n_credited + 1;
      end
      unlanded = 0;
      for (i = 0; i < m_wr; i = i + 1)
        if (m_valid[i] && m_eff_t[i] > cyc) unlanded = unlanded + 1;
    end
  end
  assign crd27 = crd_r ? {1'b1, crd_seq_r} : 5'd0;

  // ---------------- 迭代槽与地址记录 ----------------
  // cur_slot: 0=静默 1=L1it0 2=L1it1 3=L2it0 4=L2it1
  integer     cur_slot = 0;
  reg  [39:0] rec_a  [0:5*SLOT_BASE-1];   // iic 提交拍探针（槽1-4）
  reg  [39:0] rec_b  [0:5*SLOT_BASE-1];   // 引擎口探针（槽1-4）
  integer     rec_a_cnt [0:4];
  integer     rec_b_cnt [0:4];
  reg  [39:0] addr_d1;
  reg         start_d;

  // 探针 A：dly_data_valid 为 1 的周期里，addr_d1 = 上一沿锁存的补丁后地址
  //（dly_data 与 dly_data_valid 同沿寄存，本周期内 w_operate_micro_addr 可能
  //  已翻到下一笔——取 addr_d1 即本笔）
  always @(posedge clk) begin
    if (!rst_n) begin
      cur_slot <= 0; addr_d1 <= 40'd0; start_d <= 1'b0;
      rec_a_cnt[0] <= 0; rec_a_cnt[1] <= 0; rec_a_cnt[2] <= 0;
      rec_a_cnt[3] <= 0; rec_a_cnt[4] <= 0;
    end else begin
      addr_d1 <= u_iq27.u_smi_iq_iic.w_operate_micro_addr;
      start_d <= rdi_start_gated;
      if (rdi_start_gated && !start_d) begin
        cur_slot <= cur_slot + 1;
        n_start_pulse <= n_start_pulse + 1;
        $display("[%0t] EV rdi_start pulse #%0d -> slot %0d (%s) queen{wr=%0d rd=%0d base=%0d} iic_rdi_addr=%0d patch={B:%010h Z:%010h S:%010h} iter=%0d",
                 $time, n_start_pulse + 1, cur_slot + 1,
                 (cur_slot == 0) ? "L1 iter0" : (cur_slot == 1) ? "L1 iter1" :
                 (cur_slot == 2) ? "L2 iter0" : "L2 iter1",
                 u_iq27.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
                 u_iq27.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
                 u_iq27.u_smi_iq_inst_queen.r_siq_base_addr[0],
                 u_iq27.u_smi_iq_iic.rdi_addr,
                 u_iq27.f2_patch_b, u_iq27.f2_patch_zp, u_iq27.f2_patch_scale,
                 u_ctrl.f2_iter_r);
      end
      if (u_iq27.w_dly_data_valid && cur_slot >= 1 && cur_slot <= 4) begin
        if (rec_a_cnt[cur_slot] < SLOT_BASE) begin
          rec_a[cur_slot*SLOT_BASE + rec_a_cnt[cur_slot]] <= addr_d1;
          rec_a_cnt[cur_slot] <= rec_a_cnt[cur_slot] + 1;
        end
        // 首个 X 地址词现场快照
        if (^addr_d1 === 1'bx) begin
          $display("[%0t] X-WORD 现场快照: addr=%010h min_base=%010h patch=%010h live_patchB=%010h",
                   $time, addr_d1,
                   u_iq27.u_smi_iq_iic.w_min_base_addr,
                   u_iq27.u_smi_iq_iic.w_f2_patch,
                   u_iq27.f2_patch_b);
          $display("        queen{wr=%0d rd=%0d base=%0d} iic{rdi_addr=%0d st=%02h} ctrl{iter=%0d} cru_word=%h",
                   u_iq27.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
                   u_iq27.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
                   u_iq27.u_smi_iq_inst_queen.r_siq_base_addr[0],
                   u_iq27.u_smi_iq_iic.rdi_addr,
                   u_iq27.u_smi_iq_iic.r_current_state,
                   u_ctrl.f2_iter_r,
                   u_iq27.w_dly_data);
        end
      end
    end
  end

  // 探针 B：引擎口 cru27[0] 脉冲拍，inst[52:13] = 补丁后 gr_base
  always @(posedge clk) begin
    if (!rst_n) begin
      rec_b_cnt[0] <= 0; rec_b_cnt[1] <= 0; rec_b_cnt[2] <= 0;
      rec_b_cnt[3] <= 0; rec_b_cnt[4] <= 0;
    end else if (cru27[0] && cur_slot >= 1 && cur_slot <= 4) begin
      if (rec_b_cnt[cur_slot] < SLOT_BASE) begin
        rec_b[cur_slot*SLOT_BASE + rec_b_cnt[cur_slot]] <= cru27[54:15];
        rec_b_cnt[cur_slot] <= rec_b_cnt[cur_slot] + 1;
      end
    end
  end

  // ---------------- CSR 任务（F2 段选字靠 BE lane）----------------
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

  // ---------------- 期望地址 ----------------
  reg [31:0] stride_b = 32'h0001_0000;
  reg [31:0] stride_z = 32'h0001_0000;
  reg [31:0] stride_s = 32'h0001_0000;

  reg [153:0] beats [0:255];

  function [39:0] exp_addr(input integer beat_idx, input integer fire, input integer it);
    integer grp;
    reg [39:0] base, patch, inc;
    begin
      base = (beats[beat_idx] >> 13) & 40'h00FF_FFFF_FFFF;
      inc  = {27'd0, beats[beat_idx][122:110]};
      grp = 0;
      if (beat_idx >= 1) grp = (beat_idx - 1) % 4;
      patch = 40'd0;
      if (it >= 1) begin
        if (grp == 1)      patch = {8'd0, stride_b};
        else if (grp == 2) patch = {8'd0, stride_z};
        else if (grp == 3) patch = {8'd0, stride_s};
      end
      exp_addr = base + inc * fire + patch;
    end
  endfunction

  // 期望序列第 w 词（0..80）的 beat/fire
  task exp_unpack(input integer w, output integer bidx, output integer fire,
                  output integer g, output integer r);
    begin
      if (w == 0) begin
        bidx = 0; fire = 0; g = -1; r = -1;
      end else begin
        g = (w - 1) / 5;
        r = (w - 1) % 5;
        bidx = 1 + 4*g + ((r == 0) ? 0 : (r <= 2) ? 1 : (r == 3) ? 2 : 3);
        fire = (r == 2) ? 1 : 0;
      end
    end
  endtask

  // ---------------- 对账 ----------------
  integer n_mismatch = 0;

  task compare_slot(input integer s);
    integer it, w, g, r, bidx, fire, printed;
    reg [39:0] got, expc;
    begin
      it = (s == 1 || s == 3) ? 0 : 1;
      $display("---- 槽 %0d（%s it%0d）: A探针 %0d 词 / B探针 %0d 词（期望 81）",
               s, (s <= 2) ? "L1" : "L2", it, rec_a_cnt[s], rec_b_cnt[s]);
      if (rec_a_cnt[s] !== 81) begin
        errors = errors + 1;
        $display("ERR 槽 %0d A探针计数 %0d != 81", s, rec_a_cnt[s]);
      end
      if (rec_b_cnt[s] !== 81) begin
        errors = errors + 1;
        $display("ERR 槽 %0d B探针计数 %0d != 81", s, rec_b_cnt[s]);
      end
      printed = 0;
      for (w = 0; w < 81; w = w + 1) begin
        exp_unpack(w, bidx, fire, g, r);
        expc = exp_addr(bidx, fire, it);
        // A 探针
        if (w < rec_a_cnt[s]) begin
          got = rec_a[s*SLOT_BASE + w];
          if (got !== expc) begin
            errors = errors + 1; n_mismatch = n_mismatch + 1;
            if (printed < 12) begin
              printed = printed + 1;
              $display("ERR 槽%0d w=%0d A探针 got=%010h exp=%010h (g=%0d r=%0d beat=%0d fire=%0d it=%0d)",
                       s, w, got, expc, g, r, bidx, fire, it);
            end
          end
        end
        // B 探针
        if (w < rec_b_cnt[s]) begin
          got = rec_b[s*SLOT_BASE + w];
          if (got !== expc) begin
            errors = errors + 1; n_mismatch = n_mismatch + 1;
            if (printed < 12) begin
              printed = printed + 1;
              $display("ERR 槽%0d w=%0d B探针 got=%010h exp=%010h (g=%0d r=%0d beat=%0d fire=%0d it=%0d)",
                       s, w, got, expc, g, r, bidx, fire, it);
            end
          end
        end
      end
      // 组 0 落点速览（w1..w5 = A, B, B+INC, zp, scale）
      $write("   组0 落点:");
      for (w = 1; w <= 5; w = w + 1) begin
        exp_unpack(w, bidx, fire, g, r);
        $write(" %010h", rec_a[s*SLOT_BASE + w]);
      end
      $display("");
    end
  endtask

  task compare_all;
    integer s;
    begin
      $display("==================== Gate H 地址对账 ====================");
      for (s = 1; s <= 4; s = s + 1) compare_slot(s);
    end
  endtask

  // ---------------- 主流程 ----------------
  integer i, repush;
  integer n_beats;
  integer done_seen;
  integer exp_int;

  task push_flow;
    begin
      for (i = 0; i < n_beats; i = i + 1) begin
        @(negedge clk);
        wri_vld  = 1'b1;
        wri_addr = {2'b00, i[6:0]};
        wri_data = beats[i];
        @(posedge clk);
      end
      @(negedge clk);
      wri_vld = 1'b0;
    end
  endtask

  task launch_and_wait(input integer exp_starts);
    integer snap;
    begin
      wr32(12'h020, 32'h0000_0001);
      snap = n_start_pulse;
      done_seen = 0;
      while (cyc < TIMEOUT_CYC && !done_seen) begin
        @(posedge clk);
        rd32(12'h024);
        if (rd_val[0]) done_seen = 1;
      end
      rd32(12'h104);
      $display("[LAUNCH] done=%0d 新增脉冲=%0d STATUS=%08h issued=%0d credited=%0d",
               done_seen, n_start_pulse - snap, rd_val, n_issued, n_credited);
      if (!done_seen) begin
        errors = errors + 1;
        $display("ERR launch 未在 %0d 拍内 DONE（挂死：见上方心跳）", TIMEOUT_CYC);
        $display("---- 现场转储 ----");
        $display("lane27: iic_st=%02h dlyQ{st=%0d wr=%0d rd=%0d} iqQ{st=%0d wr=%0d rd=%0d rdaddr=%0d} drain=%b err=%b",
                 u_iq27.u_smi_iq_iic.r_current_state,
                 u_iq27.u_smi_iq_dly_queen.r_state,
                 u_iq27.u_smi_iq_dly_queen.r_mem_wr_cnt,
                 u_iq27.u_smi_iq_dly_queen.r_mem_rd_cnt,
                 u_iq27.u_smi_iq_inst_queen.rdi_state,
                 u_iq27.u_smi_iq_inst_queen.r_wr_inst_cnt[0],
                 u_iq27.u_smi_iq_inst_queen.r_rd_inst_cnt[0],
                 u_iq27.u_smi_iq_inst_queen.r_rd_addr_cnt[0],
                 iq27_drain, iq27_err);
        $display("ctrl: glue=%b iter=%0d drain_wait=%b done_map=%h active=%h keep27=%b",
                 u_ctrl.glue_busy, u_ctrl.f2_iter_r, u_ctrl.f2_drain_wait_r,
                 u_ctrl.done_bitmap, u_ctrl.rdi_active_en, iq_keep_bus[27]);
      end else begin
        if (n_start_pulse - snap !== exp_starts) begin
          errors = errors + 1;
          $display("ERR launch 脉冲数 %0d != %0d", n_start_pulse - snap, exp_starts);
        end
      end
    end
  endtask

  initial begin
    if (!$value$plusargs("SB=%h", stride_b)) stride_b = 32'h0001_0000;
    if (!$value$plusargs("SZ=%h", stride_z)) stride_z = 32'h0001_0000;
    if (!$value$plusargs("SS=%h", stride_s)) stride_s = 32'h0001_0000;
    if (!$value$plusargs("REPUSH=%d", repush)) repush = 1;
    $display("Gate H: SB=%08h SZ=%08h SS=%08h LOOP=2 keep27=1 双launch REPUSH=%0d（板测主探针 0x10000×3 同构）",
             stride_b, stride_z, stride_s, repush);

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
    // 拍形健全性：B 拍（idx%4==2）LOOPS=1，其余 LOOPS=0；全拍 INC=0x100
    for (i = 0; i < n_beats; i = i + 1) begin
      if ((((i >= 1) && ((i - 1) % 4 == 1)) && beats[i][142:133] !== 10'd1) ||
          ((((i == 0) || ((i - 1) % 4 != 1))) && beats[i][142:133] !== 10'd0)) begin
        $display("ERR 拍 %0d LOOPS=%0d 与期望拍形不符", i, beats[i][142:133]);
        errors = errors + 1;
      end
      if (beats[i][122:110] !== 13'd256) begin
        $display("ERR 拍 %0d INC=%0d != 256", i, beats[i][122:110]);
        errors = errors + 1;
      end
    end
    $display("拍流装载：%0d 拍，拍形健全性 %s", n_beats, (errors == 0) ? "OK" : "FAIL");

    // ---- CSR ----
    wr32(12'h000, 32'h0000_0001);           // cfg_en
    wr32(12'h010, 32'h0800_0000);           // iq_en bit27
    wr32(12'h0E0, 32'h0800_0000);           // keep bit27
    wr32(12'h0F0, 32'd2);                   // LOOP=2
    wr32(12'h0F4, stride_b);
    wr32(12'h0F8, stride_z);
    wr32(12'h0FC, stride_s);
    wr32(12'h100, 32'h0000_0100);           // ST（lane27 不消费，板测同值）
    wr32(12'h108, 32'h0);                   // PHASE=0
    $display("CSR 就绪");

    // ---- launch A ----
    push_flow;
    $display("流推入完成（launch A）");
    launch_and_wait(2);

    // ---- launch B（板测 per-stage 程序覆盖写同构）----
    if (repush) begin
      push_flow;
      $display("流重推完成（launch B，覆盖写 slots 0-64）");
    end else begin
      $display("launch B 不重推（W 常驻：同程序再取指）");
    end
    launch_and_wait(2);

    // ---- 收尾对账 ----
    compare_all;

    rd32(12'h004);
    exp_int = rd_val[15:8];
    if (exp_int !== 2) begin
      errors = errors + 1;
      $display("ERR INT 计数 %0d != 2（每 launch 一次）", exp_int);
    end
    rd32(12'h104);
    if (rd_val[17:0] !== 18'd1) begin
      errors = errors + 1;
      $display("ERR STATUS=%08h（期望 iter=1 busy=0 more=0 drain_wait=0）", rd_val);
    end
    if (iq27_err !== 1'b0) begin
      errors = errors + 1;
      $display("ERR iq27 err=1 detail=%b", iq27_err_detail);
    end

    $display("==================== Gate H SUMMARY ====================");
    $display("SB=%08h SZ=%08h SS=%08h REPUSH=%0d starts=%0d issued=%0d credited=%0d mismatches=%0d",
             stride_b, stride_z, stride_s, repush, n_start_pulse, n_issued, n_credited, n_mismatch);
    if (errors == 0) $display("GATE_H_PASS: 4 迭代槽 × 双探针 逐词 = 设计期望（补丁链干净）");
    else             $display("GATE_H_MISMATCH: errors=%0d（见上方差异）", errors);
    $finish;
  end

  // ---------------- 心跳/看门狗 ----------------
  integer hb = 0;
  always @(posedge clk) begin
    cyc = cyc + 1;
    if (cyc > TIMEOUT_CYC + 2000) begin
      $display("TIMEOUT cyc=%0d", cyc);
      compare_all;
      $display("GATE_H_MISMATCH: 超时（errors=%0d）", errors + 1);
      $finish;
    end
    if (cyc % 10000 == 0) begin
      $display("[%0t] HB cyc=%0d slot=%0d issued=%0d credited=%0d unlanded=%0d dlyQ{wr=%0d rd=%0d} iic_st=%02h",
               $time, cyc, cur_slot, n_issued, n_credited, unlanded,
               u_iq27.u_smi_iq_dly_queen.r_mem_wr_cnt,
               u_iq27.u_smi_iq_dly_queen.r_mem_rd_cnt,
               u_iq27.u_smi_iq_iic.r_current_state);
    end
  end

endmodule
