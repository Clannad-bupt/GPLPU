//=========================================================================
// tb_smi_iq14_jumpend.v — bug#22 q14(SHIFTUP) unit-level repro / fix verification
// 2026-11-08
//
// DUT: smi_iq_inst_queen with the exact q14 configuration used by smi_top
//      (SMI_IQ_INST macro @ smi_top.v:600-617, PARA_IQ_ID=14):
//        EXTRA_ADDR=0, EXTRA_DATA=1, WR_INST_WIDTH=176, WR_DATA_WIDTH=128,
//        INSTQ_DEPTH=128, DATAQ_DEPTH=128, RD_ADDR_WIDTH=7, RD_DATA_MEM_DEPTH=7
//
// Stimulus (mechanically extracted from slv1_replay/_mm_down_stage2_runs_local.txt,
// NEVER hand-copied — see extract log in run_tb.sh output):
//   65 commits  = 64 x INST_DATA (22B, byte-identical) + 1 x INST_JUMP (jump-end)
//   64 WRD words (128b each) — the complete q14 operand supply (2 sessions x 16 + 8 x 4 bypass)
//   1 x rdi_start, sid 0
//
// Mini-fetcher replaces smi_iq_iic for the REQUEST side only. Faithfulness argument
// (smi_iq_iic.v:640-700, verified line-by-line):
//   IDLE:   on start pop -> rdi_addr_valid=1, rdi_addr = siq base (request #0)
//   FETCH_DECODE: on each rdi_data_valid -> rdi_addr_valid=1, rdi_addr+1 (next request)
//   The 64th data response (cnt=63, 63+1=64 < 65=amount) is NOT siq-empty, so the iic
//   issues request #64 (addr=64, the jump-end). Response #65 never arrives in both the
//   baseline and the fixed run, so the fetcher issues exactly requests 0..64 — identical
//   to the iic. Queen internal behavior (serve gates, hold, FSM, done) is the REAL RTL.
//
// Hang mechanism under test (smi_iq_inst_queen.v):
//   dispatch #64 pops the 64th (last) WRD word -> FIFO empty
//   -> request #64 (jump-end, addr=64) fails the EXTRA_DATA gate (extra_data_exist_data=0)
//   -> baseline: r_req_hold latches; w_cur_hold_pending=1 seals w_prog_done; rdi_done=0
//      forever (v12 F1 regression — pre-v12 the unserved request simply went to WAIT_SEND
//      and done fired via w_siq_jump_end_drain)
//   -> gatefix: jump-end is "served" (last-slot exemption); FSM goes to WAIT_SEND;
//      drain path w_siq_jump_end_drain fires; rdi_done must rise.
//
// PASS criteria:
//   +FIX=0 : hang reproduced == n_data_valid==64 AND r_req_hold stuck 1 AND no rdi_done
//            within TIMEOUT cycles after start.
//   +FIX=1 : rdi_done rises; n_data_valid==64; r_rd_inst_cnt[0]==64; r_rd_addr_cnt[0]==65.
//=========================================================================
`timescale 1ns/1ps

module tb_smi_iq14_jumpend;

localparam WR_INST_WIDTH    = 176;
localparam WR_ADDR_WIDTH    = 32;
localparam WR_DATA_WIDTH    = 128;
localparam RD_ADDR_WIDTH    = 7;
localparam EXTRA_DATA_WIDTH = 128;
localparam RD_DATA_WIDTH    = WR_INST_WIDTH;              // EXTRA_DATA && !EXTRA_ADDR
localparam SUB_IQ_NUM       = 4;

// q14 program, 22B per commit, from _mm_down_stage2_runs_local.txt (mechanical extract)
localparam [175:0] INST_DATA = 176'h010000000000000000000000000000001e0000000080;
localparam [175:0] INST_JUMP = 176'h000000000000000000000000000000000000000000c0;

reg                              clk;
reg                              rst_n;
reg  [WR_INST_WIDTH-1:0]         wri_data;
reg                              wri_vld;
reg  [RD_ADDR_WIDTH+1:0]         wri_addr;   // [8:7]=sid, [6:0]=slot
reg  [WR_DATA_WIDTH-1:0]         wrd_data;
reg                              wrd_vld;
wire                             wrd_full;
reg                              rdi_start;
reg  [1:0]                       rdi_iqsid;
wire                             rdi_done;
wire [1:0]                       rdi_iqeid;
reg                              rdi_addr_valid;
reg  [RD_ADDR_WIDTH-1:0]         rdi_addr;
wire                             rdi_data_valid;
wire [RD_DATA_WIDTH-1:0]         rdi_data;
reg                              jump_last;
reg                              jump_flag;
reg  [7:0]                       jump_len;
wire [SUB_IQ_NUM-1:0]            extra_addr_exist_data;
wire                             extra_data_exist_data;
wire [70:0]                      dbg_iq_refill_o;
wire                             dbg_req_hold_o;
wire                             rdi_start_new;
wire [1:0]                       rdi_iqsid_new;

smi_iq_inst_queen #(
    .PARA_IQ_ID        (14),
    .SUB_IQ_NUM        (SUB_IQ_NUM),
    .WR_INST_WIDTH     (WR_INST_WIDTH),
    .WR_ADDR_WIDTH     (WR_ADDR_WIDTH),
    .WR_DATA_WIDTH     (WR_DATA_WIDTH),
    .RD_DATA_WIDTH     (RD_DATA_WIDTH),
    .EXTRA_ADDR        (0),
    .EXTRA_DATA        (1),
    .INSTQ_DEPTH       (128),
    .RD_ADDR_WIDTH     (RD_ADDR_WIDTH),
    .ADDRQ_DEPTH       (8),
    .DATAQ_DEPTH       (128),
    .RD_DATA_MEM_DEPTH (7),
    .EXTRA_DATA_WIDTH  (EXTRA_DATA_WIDTH)
) dut (
    .clk                   (clk),
    .rst_n                 (rst_n),
    .wri_data              (wri_data),
    .wri_vld               (wri_vld),
    .wri_addr              (wri_addr),
    .wra_data              (32'b0),
    .wra_vld               (1'b0),
    .wra_start             (1'b0),
    .wra_end               (1'b0),
    .wra_iqsid             (2'b0),
    .wra_full              (),
    .wrd_data              (wrd_data),
    .wrd_vld               (wrd_vld),
    .wrd_full              (wrd_full),
    .inst_amount_siq0      (),
    .inst_amount_siq1      (),
    .inst_amount_siq2      (),
    .inst_amount_siq3      (),
    .inst_siq0_base_addr   (),
    .inst_siq1_base_addr   (),
    .inst_siq2_base_addr   (),
    .inst_siq3_base_addr   (),
    .rdi_start             (rdi_start),
    .rdi_iqsid             (rdi_iqsid),
    .rdi_start_new         (rdi_start_new),
    .rdi_iqsid_new         (rdi_iqsid_new),
    .rdi_done              (rdi_done),
    .rdi_iqeid             (rdi_iqeid),
    .rdi_addr_valid        (rdi_addr_valid),
    .rdi_addr              (rdi_addr),
    .rdi_data_valid        (rdi_data_valid),
    .rdi_data              (rdi_data),
    .jump_last             (jump_last),
    .jump_flag             (jump_flag),
    .jump_len              (jump_len),
    .extra_addr_exist_data (extra_addr_exist_data),
    .extra_data_exist_data (extra_data_exist_data),
    .dbg_iq_refill_o       (dbg_iq_refill_o),
    .dbg_req_hold_o        (dbg_req_hold_o)
);

always #5 clk = ~clk;

integer fix;        // +FIX=0 baseline (expect hang), +FIX=1 gatefix (expect rdi_done)
integer feed_mode;  // +FEED_MODE=0 all 64 WRD upfront; 1 = groups of 4 on a 16-cycle grid
integer n_data_valid;
integer n_addr_valid;
integer n_hold_rise;  // rising edges of dbg_req_hold_o (mid-stream starvation diagnostic)
integer run_cycles; // cycles since start pulse
integer hold_max_streak;   // longest consecutive dbg_req_hold=1 (baseline diagnostic)
integer hold_streak;
reg     done_seen;
reg     err_flag;

localparam TIMEOUT = 3000;

// ---------------------------------------------------------------------------
// Mini-fetcher (smi_iq_iic request-side equivalent — see file header)
// ---------------------------------------------------------------------------
localparam F_WAIT_START = 2'd0;
localparam F_WAIT_RESP  = 2'd1;
reg [1:0]                    fsm;
reg [RD_ADDR_WIDTH-1:0]      f_addr;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        fsm               <= F_WAIT_START;
        rdi_addr_valid    <= 1'b0;
        rdi_addr          <= {RD_ADDR_WIDTH{1'b0}};
        f_addr            <= {RD_ADDR_WIDTH{1'b0}};
    end else begin
        rdi_addr_valid    <= 1'b0;
        case (fsm)
            F_WAIT_START: begin
                if (rdi_start_new && (rdi_iqsid_new == 2'b00)) begin
                    rdi_addr_valid <= 1'b1;
                    rdi_addr       <= 7'd0;
                    f_addr         <= 7'd0;
                    fsm            <= F_WAIT_RESP;
                end
            end
            F_WAIT_RESP: begin
                if (rdi_data_valid) begin
                    rdi_addr_valid <= 1'b1;
                    rdi_addr       <= f_addr + 7'd1;
                    f_addr         <= f_addr + 7'd1;
                end
            end
            default: fsm <= F_WAIT_START;
        endcase
    end
end

// ---------------------------------------------------------------------------
// Stimulus + scoreboard
// ---------------------------------------------------------------------------
integer i;
integer feed_group;
integer feed_idx;
integer feed_gap;

initial begin
    $dumpfile("tb_iq14.vcd");
    $dumpvars(0, tb_smi_iq14_jumpend.clk,
                 tb_smi_iq14_jumpend.rdi_start_new,
                 tb_smi_iq14_jumpend.rdi_addr_valid,
                 tb_smi_iq14_jumpend.rdi_addr,
                 tb_smi_iq14_jumpend.rdi_data_valid,
                 tb_smi_iq14_jumpend.rdi_done,
                 tb_smi_iq14_jumpend.dbg_req_hold_o,
                 tb_smi_iq14_jumpend.extra_data_exist_data,
                 tb_smi_iq14_jumpend.wrd_vld,
                 tb_smi_iq14_jumpend.n_data_valid,
                 tb_smi_iq14_jumpend.run_cycles,
                 tb_smi_iq14_jumpend.dut.r_wr_inst_cnt[0],
                 tb_smi_iq14_jumpend.dut.r_rd_inst_cnt[0],
                 tb_smi_iq14_jumpend.dut.r_rd_addr_cnt[0],
                 tb_smi_iq14_jumpend.dut.r_data_mem_wr_cnt,
                 tb_smi_iq14_jumpend.dut.r_data_mem_rd_cnt,
                 tb_smi_iq14_jumpend.dut.r_current_state[0],
                 tb_smi_iq14_jumpend.dut.w_prog_done);
end

initial begin
    if (!$value$plusargs("FIX=%d", fix))       fix = 0;
    if (!$value$plusargs("FEED_MODE=%d", feed_mode)) feed_mode = 0;
    n_data_valid = 0; n_addr_valid = 0; run_cycles = 0; n_hold_rise = 0;
    hold_max_streak = 0; hold_streak = 0; done_seen = 0; err_flag = 0;
    clk = 0; rst_n = 0;
    wri_data = 0; wri_vld = 0; wri_addr = 0;
    wrd_data = 0; wrd_vld = 0;
    rdi_start = 0; rdi_iqsid = 0;
    jump_last = 0; jump_flag = 0; jump_len = 0;
    feed_group = 0; feed_idx = 0; feed_gap = 0;

    repeat (20) @(posedge clk);
    rst_n = 1;
    repeat (5) @(posedge clk);

    // ---- phase 1: commit 65 instructions to sid 0, slots 0..64 ----------------
    for (i = 0; i < 65; i = i + 1) begin
        @(negedge clk);
        wri_vld  = 1;
        wri_addr = {2'b00, i[6:0]};
        wri_data = (i < 64) ? INST_DATA : INST_JUMP;
        @(posedge clk);
    end
    @(negedge clk);
    wri_vld = 0;
    if (dut.r_wr_inst_cnt[0] !== 8'd65) begin
        $display("FAIL: wr_inst_cnt=%0d after 65 commits (expect 65)", dut.r_wr_inst_cnt[0]);
        err_flag = 1;
    end
    if (dut.r_siq_base_addr[0] !== 7'd0) begin
        $display("FAIL: siq_base_addr=%0d after commits (expect 0)", dut.r_siq_base_addr[0]);
        err_flag = 1;
    end

    // ---- phase 2: feed 64 WRD words -------------------------------------------
    // FEED_MODE=0: all 64 back-to-back (FIFO depth 128, no overflow)
    // FEED_MODE=1: groups of 4 on a 16-cycle grid (mimics k11 burst#3-10 cadence;
    //              exercises mid-stream hold + w_hold_serve re-service)
    if (feed_mode == 0) begin
        for (i = 0; i < 64; i = i + 1) begin
            @(negedge clk);
            wrd_vld  = 1;
            wrd_data = {~i[31:0], i[31:0], 32'hdead0000 | i[31:0], 32'h5a5a0000 | i[31:0]};
            @(posedge clk);
        end
        @(negedge clk);
        wrd_vld = 0;
    end

    // ---- phase 3: start pulse --------------------------------------------------
    @(negedge clk);
    rdi_start  = 1;
    rdi_iqsid  = 2'b00;
    @(negedge clk);
    rdi_start  = 0;

    // ---- phase 4: run with watchdog --------------------------------------------
    while (run_cycles < TIMEOUT && !done_seen) begin
        @(posedge clk);
        run_cycles = run_cycles + 1;

        if (feed_mode == 1) begin
            if (feed_group < 16) begin
                // 4 words then 12-cycle gap (16-cycle grid)
                if (feed_gap == 0 && feed_idx < 4) begin
                    wrd_vld  <= 1;
                    i = feed_group * 4 + feed_idx;
                    wrd_data <= {~i[31:0], i[31:0], 32'hdead0000 | i[31:0], 32'h5a5a0000 | i[31:0]};
                    feed_idx = feed_idx + 1;
                    if (feed_idx == 4) begin
                        feed_gap  = 12;
                        feed_idx  = 0;
                        feed_group = feed_group + 1;
                    end
                end else begin
                    wrd_vld <= 0;
                    if (feed_gap > 0) feed_gap = feed_gap - 1;
                end
            end else begin
                wrd_vld <= 0;   // feed complete — never leave wrd_vld stuck high
            end
        end

        if (dbg_req_hold_o) begin
            if (hold_streak == 0) n_hold_rise = n_hold_rise + 1;   // rising edge
            hold_streak = hold_streak + 1;
            if (hold_streak > hold_max_streak) hold_max_streak = hold_streak;
        end else begin
            hold_streak = 0;
        end

        if (rdi_done) done_seen = 1;
    end

    // ---- phase 5: verdict -------------------------------------------------------
    $display("==================== TB SUMMARY ====================");
    $display("FIX=%0d FEED_MODE=%0d", fix, feed_mode);
    $display("n_data_valid(dispatch)=%0d  n_addr_valid(request)=%0d", n_data_valid, n_addr_valid);
    $display("run_cycles=%0d  done_seen=%0d  hold_max_streak=%0d  n_hold_rise=%0d",
             run_cycles, done_seen, hold_max_streak, n_hold_rise);
    $display("dut: wr_inst_cnt=%0d rd_inst_cnt=%0d rd_addr_cnt=%0d",
             dut.r_wr_inst_cnt[0], dut.r_rd_inst_cnt[0], dut.r_rd_addr_cnt[0]);
    $display("dut: fifo_wr=%0d fifo_rd=%0d req_hold=%0b state0=%b prog_done=%b",
             dut.r_data_mem_wr_cnt, dut.r_data_mem_rd_cnt, dbg_req_hold_o,
             dut.r_current_state[0], dut.w_prog_done);

    if (err_flag) begin
        $display("VERDICT: TB_INTERNAL_ERROR");
        $fatal(1);
    end

    if (fix == 0) begin
        // baseline: hang must be reproduced
        if (n_data_valid == 64 && !done_seen && dbg_req_hold_o &&
            dut.r_rd_inst_cnt[0] == 8'd64 && dut.r_rd_addr_cnt[0] == 8'd65) begin
            $display("VERDICT: HANG_REPRODUCED");
        end else begin
            $display("VERDICT: BASELINE_UNEXPECTED (hang NOT reproduced)");
            $fatal(1);
        end
    end else begin
        // gatefix: rdi_done must rise, counts exact
        if (done_seen && n_data_valid == 64 &&
            dut.r_rd_inst_cnt[0] == 8'd64 && dut.r_rd_addr_cnt[0] == 8'd65 &&
            dut.r_data_mem_wr_cnt == dut.r_data_mem_rd_cnt) begin
            $display("VERDICT: FIX_PASS");
        end else begin
            $display("VERDICT: FIX_FAIL");
            $fatal(1);
        end
    end
    $display("====================================================");
    $finish;
end

always @(posedge clk) begin
    if (rst_n) begin
        if (rdi_data_valid) n_data_valid = n_data_valid + 1;
        if (rdi_addr_valid) n_addr_valid = n_addr_valid + 1;
    end
end

// safety net
initial begin
    #2000000;
    $display("VERDICT: TB_TIMEOUT_SAFETY_NET");
    $fatal(1);
end

endmodule
