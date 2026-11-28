//=========================================================================
// F2 Gate J: bit#5 板测 iter1 stride 补丁破坏 —— per-stage 流 + mode-0 组
//   位置错位复现与修复验证 2026-11-18
//-------------------------------------------------------------------------
// 背景（host b5 报告 §4，排除清单已收敛）：
//   keep=union + LOOP=2 + SB/SZ/SS 非零 → out == ref0 + G，G≠ref1；
//   X1 双镜像判别证明破坏在补丁机制本身。板测流 = per-stage 逐 launch
//   （stage_0 清 bank 1 拍独立 launch；每个 load stage 4 拍 A/B/zp/scale），
//   但 PHASE 用默认 mode 0 —— mode 0 是为整 case 65 拍流设计的
//   （beat0=清 bank 豁免拍，组=(bi-1)%4）。
// 假设（本门验证）：
//   mode 0 的 beat0 豁免在 4 拍 load 程序上被 A 拍消耗 → 组计数整体落后 1：
//     iter1 补丁落点 = A:+0（豁免，恰好正确）/ B:+0（组0，应 +SB，错）/
//       zp:+SB（组1=B 组补丁）/ scale:+SZ（组2=zp 组补丁）
//   即板测 G = dequant(X·W_0, zp_1, scale_1)——B 读 tile0、zp/scale 读 tile1，
//   与全部板测签名吻合（G≠ref1 但 corr=+0.588、X1 双镜像不变、|G|~ref 量级）。
//   mode 1（per-stage 计数，无豁免，组=bi%4）给出正确落点：
//     iter1 = A:+0 / B:+SB / zp:+SZ / scale:+SS
//   但 bit#2 起 w_f2_loop_again 挂 `!f2_phase_mode_r` 把 mode 1 循环掐灭
//   （板测 §6：PHASE=1 实测=重发抑制，STATUS=0x00020000）。
// 流程（两 launch，板测 per-stage 结构同构）：
//   launch 1 = stage_0 清 bank 1 拍（beats[0]，清 bank 拍两种模式都不补）
//   launch 2 = load stage 4 拍（beats[1..4] = A/B/zp/scale）
//   LOOP=2，keep27=1，SB/SZ/SS 互异默认 0x10000/0x4000/0x2000（旋转无歧义）
// 判定（+EXPECT= 变体）：
//   0=REPRO0  PHASE=0 修复前 —— 复现旋转补丁（B:+0/zp:+SB/scale:+SZ）+ 2 脉冲
//   1=SUPP1   PHASE=1 修复前 —— 循环抑制（1 脉冲/launch，STATUS=0x00020000）
//   2=FIX1    PHASE=1 修复后 —— 正确补丁（A:0/B:+SB/zp:+SZ/scale:+SS）+ 2 脉冲
//   3=REG0    PHASE=0 修复后 —— mode 0 位级不变（仍 REPRO0 形态 = 回归安全）
//   4=L3FIX   PHASE=1 LOOP=3（host b6 §3 判别请求）—— LOOP=2 数值重合盲区
//             （(LOOP-1)=1 与"第 1 遍应 +1×S"重合）的拆解：断言
//             pass0=+0 / pass1=+1×S / pass2=+2×S（A:0/B:+SB/zp:+SZ/scale:+SS）。
//             证伪"补丁量预载终值 (LOOP-1)×stride"假设（该假设预测 pass0=+2S）。
//=========================================================================
`timescale 1ns/1ps

module tb_f2_gateJ;

  // ---------------- 时钟/复位 ----------------
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  // ---------------- 引擎模型时序参数（同 Gate D/H）----------------
  localparam integer CRD_LAT = 100;
  localparam integer EFF_LAT = 100;
  localparam integer MAXFLIGHT = 512;
  localparam integer TIMEOUT_CYC = 500000;
  localparam integer SLOT_BASE = 96;      // 每迭代槽记录容量（5 < 96）
  localparam integer MAX_SLOT = 8;

  // ---------------- ctrl_regs 总线 ----------------
  reg  [3:0]   cfg_reg_we  = 4'd0;
  reg  [11:0]  cfg_reg_addr = 12'd0;
  reg  [127:0] cfg_wdata   = 128'd0;
  wire [187:0] rdi_iqeid_bus;
  wire [93:0]  rdi_done_bus, rdi_drain_bus;

  wire        cfg_en, cfg_rst_pulse, rdi_start, intr_out, smc_id_valid, axi_addr_clr;
  wire [127:0] iq_en_bus, rdi_active_en, cfg_rdata;
  wire [1:0]  rdi_iqsid;
  wire [5:0]  smc_id_out;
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

  // ---------------- TB 引擎模型（信用/效应账本，同 Gate D/H）----------------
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
  // 槽 = 一次 rdi_start 脉冲（一次迭代取指）；元数据记录所属 launch/迭代
  integer     cur_slot = 0;          // 已开始的槽数
  integer     cur_launch = 0;        // 主流程维护：1=clear, 2=load
  integer     launch_pulse = 0;      // 本 launch 内已见脉冲数
  integer     slot_launch [0:MAX_SLOT-1];
  integer     slot_iter   [0:MAX_SLOT-1];
  reg  [39:0] rec_a  [0:MAX_SLOT*SLOT_BASE-1];   // iic 提交拍探针
  reg  [39:0] rec_b  [0:MAX_SLOT*SLOT_BASE-1];   // 引擎口探针
  integer     rec_a_cnt [0:MAX_SLOT-1];
  integer     rec_b_cnt [0:MAX_SLOT-1];
  reg  [39:0] addr_d1;
  reg         start_d;

  always @(posedge clk) begin
    if (!rst_n) begin
      cur_slot <= 0; addr_d1 <= 40'd0; start_d <= 1'b0;
      rec_a_cnt[0] <= 0; rec_a_cnt[1] <= 0; rec_a_cnt[2] <= 0;
      rec_a_cnt[3] <= 0; rec_a_cnt[4] <= 0; rec_a_cnt[5] <= 0;
      rec_a_cnt[6] <= 0; rec_a_cnt[7] <= 0;
    end else begin
      addr_d1 <= u_iq27.u_smi_iq_iic.w_operate_micro_addr;
      start_d <= rdi_start_gated;
      if (rdi_start_gated && !start_d) begin
        cur_slot <= cur_slot + 1;
        n_start_pulse <= n_start_pulse + 1;
        launch_pulse = launch_pulse + 1;
        if (cur_slot < MAX_SLOT) begin
          slot_launch[cur_slot] <= cur_launch;
          slot_iter[cur_slot]   <= launch_pulse - 1;
          rec_a_cnt[cur_slot]   <= 0;
        end
        $display("[%0t] EV rdi_start 脉冲 #%0d -> 槽 %0d (launch=%0d iter=%0d) patch={B:%010h Z:%010h S:%010h} iter_r=%0d",
                 $time, n_start_pulse + 1, cur_slot + 1, cur_launch, launch_pulse - 1,
                 u_iq27.f2_patch_b, u_iq27.f2_patch_zp, u_iq27.f2_patch_scale,
                 u_ctrl.f2_iter_r);
      end
      if (u_iq27.w_dly_data_valid && cur_slot >= 1 && cur_slot <= MAX_SLOT) begin
        if (rec_a_cnt[cur_slot-1] < SLOT_BASE) begin
          rec_a[(cur_slot-1)*SLOT_BASE + rec_a_cnt[cur_slot-1]] <= addr_d1;
          rec_a_cnt[cur_slot-1] <= rec_a_cnt[cur_slot-1] + 1;
        end
        if (^addr_d1 === 1'bx) begin
          $display("[%0t] X-WORD 现场快照: addr=%010h patch=%010h live_patchB=%010h cru_word=%h",
                   $time, addr_d1, u_iq27.u_smi_iq_iic.w_f2_patch,
                   u_iq27.f2_patch_b, u_iq27.w_dly_data);
        end
      end
    end
  end

  // 探针 B：引擎口 cru27[0] 脉冲拍，inst[52:13] = 补丁后 gr_base
  always @(posedge clk) begin
    if (!rst_n) begin
      rec_b_cnt[0] <= 0; rec_b_cnt[1] <= 0; rec_b_cnt[2] <= 0;
      rec_b_cnt[3] <= 0; rec_b_cnt[4] <= 0; rec_b_cnt[5] <= 0;
      rec_b_cnt[6] <= 0; rec_b_cnt[7] <= 0;
    end else if (cru27[0] && cur_slot >= 1 && cur_slot <= MAX_SLOT) begin
      if (rec_b_cnt[cur_slot-1] < SLOT_BASE) begin
        rec_b[(cur_slot-1)*SLOT_BASE + rec_b_cnt[cur_slot-1]] <= cru27[54:15];
        rec_b_cnt[cur_slot-1] <= rec_b_cnt[cur_slot-1] + 1;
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
  reg [31:0] stride_z = 32'h0000_4000;
  reg [31:0] stride_s = 32'h0000_2000;

  reg [153:0] beats [0:255];

  // launch2 词序：0=A, 1=B(fire0), 2=B(fire1), 3=zp, 4=scale
  // mode1=1: 正确 per-stage 计数（A:0/B:SB/zp:SZ/scale:SS）
  // mode1=0: mode-0 旋转（A:0/B:0/zp:SB/scale:SZ）
  function [39:0] exp_addr(input integer launch, input integer w,
                           input integer it, input integer mode1);
    integer bidx;
    reg [39:0] base, patch, inc;
    begin
      if (launch == 1) begin
        base = (beats[0] >> 13) & 40'h00FF_FFFF_FFFF;   // 清 bank 拍：两模式均不补
        exp_addr = base;
      end else begin
        bidx = (w == 0) ? 1 : (w <= 2) ? 2 : (w == 3) ? 3 : 4;
        base = (beats[bidx] >> 13) & 40'h00FF_FFFF_FFFF;
        inc  = (w == 2) ? {27'd0, beats[2][122:110]} : 40'd0;
        patch = 40'd0;
        if (it >= 1) begin
          if (w == 0)        patch = 40'd0;
          else if (w <= 2)   patch = mode1 ? {8'd0, it*stride_b} : 40'd0;
          else if (w == 3)   patch = mode1 ? {8'd0, it*stride_z} : {8'd0, it*stride_b};
          else               patch = mode1 ? {8'd0, it*stride_s} : {8'd0, it*stride_z};
        end
        exp_addr = base + inc + patch;
      end
    end
  endfunction

  // ---------------- 对账 ----------------
  integer n_mismatch = 0;

  task compare_slot(input integer s);
    integer it, w, expw, printed;
    reg [39:0] got, expc;
    reg mode1;
    begin
      it   = slot_iter[s];
      mode1 = (f2_phase_mode === 1'b1) ? 1 : 0;   // 期望按当前 PHASE 模式
      expw = (slot_launch[s] == 1) ? 1 : 5;
      $display("---- 槽 %0d (launch=%0d[%s] iter=%0d): A探针 %0d 词 / B探针 %0d 词（期望 %0d）",
               s + 1, slot_launch[s],
               (slot_launch[s] == 1) ? "clear" : "load", it,
               rec_a_cnt[s], rec_b_cnt[s], expw);
      if (rec_a_cnt[s] !== expw) begin
        errors = errors + 1;
        $display("ERR 槽 %0d A探针计数 %0d != %0d", s + 1, rec_a_cnt[s], expw);
      end
      if (rec_b_cnt[s] !== expw) begin
        errors = errors + 1;
        $display("ERR 槽 %0d B探针计数 %0d != %0d", s + 1, rec_b_cnt[s], expw);
      end
      printed = 0;
      for (w = 0; w < expw; w = w + 1) begin
        expc = exp_addr(slot_launch[s], w, it, mode1);
        if (w < rec_a_cnt[s]) begin
          got = rec_a[s*SLOT_BASE + w];
          if (got !== expc) begin
            errors = errors + 1; n_mismatch = n_mismatch + 1;
            if (printed < 8) begin
              printed = printed + 1;
              $display("ERR 槽%0d w=%0d A探针 got=%010h exp=%010h（launch=%0d it=%0d）",
                       s + 1, w, got, expc, slot_launch[s], it);
            end
          end
        end
        if (w < rec_b_cnt[s]) begin
          got = rec_b[s*SLOT_BASE + w];
          if (got !== expc) begin
            errors = errors + 1; n_mismatch = n_mismatch + 1;
            if (printed < 8) begin
              printed = printed + 1;
              $display("ERR 槽%0d w=%0d B探针 got=%010h exp=%010h（launch=%0d it=%0d）",
                       s + 1, w, got, expc, slot_launch[s], it);
            end
          end
        end
      end
      // 逐词落点速览（答辩证据）
      $write("   落点:");
      for (w = 0; w < expw && w < rec_a_cnt[s]; w = w + 1)
        $write(" %010h", rec_a[s*SLOT_BASE + w]);
      $display("");
    end
  endtask

  task compare_all;
    integer s;
    begin
      $display("==================== Gate J 地址对账 ====================");
      for (s = 0; s < cur_slot && s < MAX_SLOT; s = s + 1) compare_slot(s);
    end
  endtask

  // ---------------- 主流程 ----------------
  integer i;
  integer expect_sel = 0;    // 0=REPRO0 1=SUPP1 2=FIX1 3=REG0 4=L3FIX
  integer loop_val = 2;      // LOOP CSR 值（L3FIX 用 3）
  integer phase_val = 0;
  integer exp_pulse = 2;
  integer n_beats;
  integer done_seen;
  integer exp_int;

  task push_range(input integer lo, input integer hi);
    integer j;
    begin
      for (j = 0; j <= hi - lo; j = j + 1) begin
        @(negedge clk);
        wri_vld  = 1'b1;
        wri_addr = {2'b00, j[6:0]};
        wri_data = beats[lo + j];
        @(posedge clk);
      end
      @(negedge clk);
      wri_vld = 1'b0;
    end
  endtask

  task launch_and_wait(input integer exp_starts);
    integer snap;
    begin
      launch_pulse = 0;
      wr32(12'h020, 32'h0000_0001);
      snap = n_start_pulse;
      done_seen = 0;
      while (cyc < TIMEOUT_CYC && !done_seen) begin
        @(posedge clk);
        rd32(12'h024);
        if (rd_val[0]) done_seen = 1;
      end
      rd32(12'h104);
      $display("[LAUNCH done=%0d 新增脉冲=%0d STATUS=%08h issued=%0d credited=%0d]",
               done_seen, n_start_pulse - snap, rd_val, n_issued, n_credited);
      if (!done_seen) begin
        errors = errors + 1;
        $display("ERR launch 未在 %0d 拍内 DONE（挂死：见现场转储）", TIMEOUT_CYC);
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
    if (!$value$plusargs("SZ=%h", stride_z)) stride_z = 32'h0000_4000;
    if (!$value$plusargs("SS=%h", stride_s)) stride_s = 32'h0000_2000;
    if (!$value$plusargs("EXPECT=%d", expect_sel)) expect_sel = 0;
    if (!$value$plusargs("LOOP=%d", loop_val)) loop_val = 2;
    if (expect_sel == 4) loop_val = 3;   // L3FIX 固定 LOOP=3
    case (expect_sel)
      0: phase_val = 0;   // REPRO0
      1: phase_val = 1;   // SUPP1
      2: phase_val = 1;   // FIX1
      3: phase_val = 0;   // REG0
      4: phase_val = 1;   // L3FIX
    endcase
    exp_pulse = (expect_sel == 1) ? 1 : loop_val;
    $display("Gate J: per-stage 流（launch1=清bank1拍, launch2=A/B/zp/scale 4拍）LOOP=%0d keep27=1",
             loop_val);
    $display("        SB=%08h SZ=%08h SS=%08h PHASE=%0d EXPECT=%0d(%s) 期望脉冲/launch=%0d",
             stride_b, stride_z, stride_s, phase_val, expect_sel,
             (expect_sel == 0) ? "REPRO0" : (expect_sel == 1) ? "SUPP1" :
             (expect_sel == 2) ? "FIX1" : (expect_sel == 3) ? "REG0" : "L3FIX",
             exp_pulse);

    rst_n = 1'b0;
    repeat (8) @(posedge clk);
    rst_n = 1'b1;
    repeat (4) @(posedge clk);

    // ---- 读入真 qkvo lane27 流（取前 5 拍：清bank + A/B/zp/scale）----
    n_beats = 0;
    $readmemh("qkvo_ldbaxi_beats.hex", beats);
    for (i = 0; i < 256; i = i + 1) if (beats[i] !== 154'bx) n_beats = i + 1;
    if (n_beats < 5) begin
      $display("ERR beats=%0d < 5（hex 读入失败？）", n_beats);
      errors = errors + 1;
    end
    // 拍形健全性：全拍 INC=0x100；beats[2]=B 拍 LOOPS=1，其余 LOOPS=0
    for (i = 0; i < 5; i = i + 1) begin
      if (beats[i][122:110] !== 13'd256) begin
        $display("ERR 拍 %0d INC=%0d != 256", i, beats[i][122:110]);
        errors = errors + 1;
      end
      if (((i == 2) && beats[i][142:133] !== 10'd1) ||
          ((i != 2) && beats[i][142:133] !== 10'd0)) begin
        $display("ERR 拍 %0d LOOPS=%0d 与期望拍形不符", i, beats[i][142:133]);
        errors = errors + 1;
      end
    end
    $display("拍流装载：beats[0]=清bank, beats[1..4]=A/B/zp/scale，健全性 %s",
             (errors == 0) ? "OK" : "FAIL");

    // ---- CSR ----
    wr32(12'h000, 32'h0000_0001);           // cfg_en
    wr32(12'h010, 32'h0800_0000);           // iq_en bit27
    wr32(12'h0E0, 32'h0800_0000);           // keep bit27
    wr32(12'h0F0, loop_val);                 // LOOP（L3FIX=3，其余=2）
    wr32(12'h0F4, stride_b);
    wr32(12'h0F8, stride_z);
    wr32(12'h0FC, stride_s);
    wr32(12'h100, 32'h0000_0100);           // ST（lane27 不消费，板测同值）
    wr32(12'h108, phase_val);               // PHASE
    $display("CSR 就绪（PHASE=%0d）", phase_val);

    // ---- launch 1 = stage_0 清 bank（1 拍）----
    cur_launch = 1;
    push_range(0, 0);
    $display("launch1 推入完成（stage_0 清 bank 1 拍）");
    launch_and_wait(exp_pulse);

    // ---- launch 2 = load stage（4 拍 A/B/zp/scale）----
    cur_launch = 2;
    push_range(1, 4);
    $display("launch2 推入完成（load stage 4 拍，覆盖写 slots 0-3）");
    launch_and_wait(exp_pulse);

    // ---- 收尾对账 ----
    compare_all;

    rd32(12'h004);
    exp_int = rd_val[15:8];
    if (exp_int !== 2) begin
      errors = errors + 1;
      $display("ERR INT 计数 %0d != 2（每 launch 一次）", exp_int);
    end
    rd32(12'h104);
    if (expect_sel == 1) begin
      if (rd_val[17:0] !== 18'h0002_0000) begin
        errors = errors + 1;
        $display("ERR STATUS=%08h（SUPP1 期望 0x00020000：iter=0 more=1）", rd_val);
      end
    end else begin
      // 循环完成 launch 驻留 iter=LOOP-1、more=0（L2→0x1，L3→0x2）
      if (rd_val[17:0] !== (loop_val - 1)) begin
        errors = errors + 1;
        $display("ERR STATUS=%08h（期望 iter=%0d more=0：0x%05h）", rd_val, loop_val - 1, loop_val - 1);
      end
    end
    if (iq27_err !== 1'b0) begin
      errors = errors + 1;
      $display("ERR iq27 err=1 detail=%b", iq27_err_detail);
    end

    $display("==================== Gate J SUMMARY ====================");
    $display("EXPECT=%0d(%s) LOOP=%0d PHASE=%0d SB=%08h SZ=%08h SS=%08h starts=%0d issued=%0d credited=%0d mismatches=%0d",
             expect_sel,
             (expect_sel == 0) ? "REPRO0" : (expect_sel == 1) ? "SUPP1" :
             (expect_sel == 2) ? "FIX1" : (expect_sel == 3) ? "REG0" : "L3FIX",
             loop_val, phase_val, stride_b, stride_z, stride_s,
             n_start_pulse, n_issued, n_credited, n_mismatch);
    if (errors == 0) begin
      case (expect_sel)
        0: $display("GATE_J_REPRO: mode-0 组错位复现（B:+0/zp:+SB/scale:+SZ）＝板测 iter1 补丁破坏根因");
        1: $display("GATE_J_SUPP: PHASE=1 循环抑制复现（1 脉冲/launch，STATUS=0x00020000）＝板测 §6");
        2: $display("GATE_J_FIX_OK: PHASE=1 正确补丁（A:0/B:+SB/zp:+SZ/scale:+SS）+ 循环重发恢复");
        3: $display("GATE_J_REG_OK: mode 0 位级不变（回归安全）");
        4: $display("GATE_J_L3_OK: LOOP=3 补丁逐遍正确（pass0=+0/pass1=+1S/pass2=+2S）——无 (LOOP-1) 终值预载行为");
      endcase
    end else begin
      $display("GATE_J_FAIL: errors=%0d（见上方差异）", errors);
    end
    $finish;
  end

  // ---------------- 心跳/看门狗 ----------------
  always @(posedge clk) begin
    cyc = cyc + 1;
    if (cyc > TIMEOUT_CYC + 2000) begin
      $display("TIMEOUT cyc=%0d", cyc);
      compare_all;
      $display("GATE_J_FAIL: 超时（errors=%0d）", errors + 1);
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
