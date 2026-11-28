//=========================================================================
// F2 Gate B: smi_ctrl_regs loop FSM TB（2026-11-16 排空安全重发版）
//-------------------------------------------------------------------------
// 覆盖面（需求 §7.3/§7.5 + 三硬要求 CSR sanity + 排空安全重发 fix）：
//   B0 复位默认：LOOP=1/STRIDE=0/PHASE=0/STATUS 全零（现状行为门）
//   B1 CSR 写读回：0x0F0/0x0F4/0x0F8/0x0FC/0x100/0x108 全字
//   B2 cfg_rst 语义：F2 段清默认（LOOP=1/STRIDE=0/PHASE=0），KEEP_MASK 豁免
//   B3 loop=1 单遍：1 次 rdi_start、DONE=1、iter=0、补丁全零、INT 计 1
//   B4 loop=3 keep_all：3 次 rdi_start（迭代边界重发），DONE 只末遍，
//      INT 只计 1（§7.3 INT/DONE 末遍上报），补丁积 0/1x/2x stride，
//      STATUS 观测 iter/busy/more/wait；边界先排空门（drain 低 300 拍不发）
//   B5 keep 不资格：单遍完成防楔死（无重发、DONE 立即）
//   B6 mode1 循环解禁（fix#5 后相位模式不再抑制重发）
//   B7 排空门精确时序：drain 恒低 1500 拍不重发；settle 中途掉 0 重计窗
//      （最终 drain 高后 ≥512 拍才重发，且重发确实发生）
//   B8 路线二 bank 窗（2026-11-20）：0x110/0x114 写读回 + 补丁积 0/512/1024
//      三迭代逐界校验 + 新 launch 出队清零 + acc_mode 透传
//      （bit#8 修正：字选 lane=addr[3:2] → 0x110 走 lane0 / 0x114 走 lane1；
//        bit#7 曾与 RTL 同错接 lane2/lane3——单元自证盲区，真通路门 = Gate L）
//
// 已知 VCS 假象（v16 既有，netlist 正确）：cfg_rdata 的 automatic 函数敏感表
// 不含 REG——读回前地址切换再切回强制重求值。
//=========================================================================
`timescale 1ns/1ps

module tb_f2_ctrl;

  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  // ---- DUT 总线 ----
  reg  [3:0]   cfg_reg_we  = 4'd0;
  reg  [11:0]  cfg_reg_addr = 12'd0;
  reg  [127:0] cfg_wdata   = 128'd0;
  reg  [93:0]  rdi_done_bus = 94'd0;
  reg  [93:0]  rdi_drain_bus = 94'd0;
  wire [187:0] rdi_iqeid_bus;

  wire        cfg_en, cfg_rst_pulse, rdi_start, intr_out, smc_id_valid, axi_addr_clr;
  wire [127:0] iq_en_bus, rdi_active_en, cfg_rdata;
  wire [1:0]  rdi_iqsid;
  wire [4:0]  smc_id_out;
  wire [93:0]  iq_keep_bus;
  wire [39:0]  f2_patch_b, f2_patch_zp, f2_patch_scale, f2_patch_store;
  wire        f2_phase_mode;
  wire [15:0] f2_bank_patch;
  wire        f2_acc_mode;

  // eid 总线恒 sid=0（全 TB 只用 sid0）
  assign rdi_iqeid_bus = 188'd0;

  smi_ctrl_regs #(
    .PARAM_SMC_NUM(4), .PARAM_SMC_ID_W(5), .PARAM_SMI_IQ_CNT(94),
    .PARAM_RTL_VERSION(32'h0004_2200)
  ) u_dut (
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

  // ---- 观测计数 ----
  integer n_start = 0;
  always @(posedge clk) if (rst_n && rdi_start) n_start = n_start + 1;

  integer errors = 0;

  // ---- 写任务：lane0-3 单字 ----
  task wr32(input [11:0] addr, input integer lane, input [31:0] data);
    begin
      cfg_wdata  = {128{1'b0}};
      cfg_wdata[lane*32 +: 32] = data;
      cfg_reg_addr = addr;
      @(posedge clk);
      cfg_reg_we = 4'b0001 << lane;
      @(posedge clk);
      cfg_reg_we = 4'd0;
      @(posedge clk);
    end
  endtask

  // ---- 读任务（地址切换强制重求值，规避 automatic 函数敏感表假象）----
  reg [31:0] rd_val;
  task rd32(input [11:0] addr);
    begin
      cfg_reg_addr = 12'h7F0;
      #1;
      cfg_reg_addr = addr;
      #1;
      rd_val = (addr[3:2] == 2'd0) ? cfg_rdata[31:0]  :
               (addr[3:2] == 2'd1) ? cfg_rdata[63:32] :
               (addr[3:2] == 2'd2) ? cfg_rdata[95:64] : cfg_rdata[127:96];
    end
  endtask

  task chk32(input [11:0] addr, input [31:0] exp, input [127:0] msg);
    begin
      rd32(addr);
      if (rd_val !== exp) begin
        errors = errors + 1;
        $display("[%0t] ERR %s @%h got=%h exp=%h", $time, msg, addr, rd_val, exp);
      end
    end
  endtask

  // ---- 激活面 = stb/stbaxi/ldb/ldbaxi（bit24-27），全 keep ----
  localparam [31:0] EN4  = 32'h0F00_0000;

  task pulse_done(input integer lane);
    begin
      @(posedge clk);
      rdi_done_bus[lane] = 1'b1;
      @(posedge clk);
      rdi_done_bus[lane] = 1'b0;
    end
  endtask

  // 一遍迭代：4 lane 分散打 done（累积/末拍 batch_done 都走到）
  task iter_done;
    begin
      pulse_done(24); repeat (3) @(posedge clk);
      pulse_done(25); repeat (3) @(posedge clk);
      pulse_done(26); repeat (3) @(posedge clk);
      pulse_done(27); repeat (3) @(posedge clk);
    end
  endtask

  // ---- drain 驱动（TB 模拟 lane 引擎侧排空）----
  task drain_up;
    begin
      rdi_drain_bus[24] = 1'b1; rdi_drain_bus[25] = 1'b1;
      rdi_drain_bus[26] = 1'b1; rdi_drain_bus[27] = 1'b1;
    end
  endtask
  task drain_down;
    begin
      rdi_drain_bus[24] = 1'b0; rdi_drain_bus[25] = 1'b0;
      rdi_drain_bus[26] = 1'b0; rdi_drain_bus[27] = 1'b0;
    end
  endtask

  // 等 rdi_start 上升沿（上限 nlim 拍，超时 errors++）
  task wait_refire(input integer nlim);
    integer k;
    begin
      k = 0;
      while (rdi_start !== 1'b1 && k < nlim) begin
        @(posedge clk);
        k = k + 1;
      end
      if (rdi_start !== 1'b1) begin
        errors = errors + 1;
        $display("[%0t] ERR wait_refire 超时 %0d 拍无重发", $time, nlim);
      end
      @(posedge clk);
    end
  endtask

  integer i;
  reg [31:0] v;
  integer saved_start;

  initial begin
    rst_n = 1'b0;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);

    // ================= B0 复位默认 =================
    $display("B0: 复位默认");
    chk32(12'h0F0, 32'h0000_0001, "B0 LOOP 默认");
    chk32(12'h0F4, 32'h0, "B0 STRIDE_B");
    chk32(12'h0F8, 32'h0, "B0 STRIDE_ZP");
    chk32(12'h0FC, 32'h0, "B0 STRIDE_SCALE");
    chk32(12'h100, 32'h0, "B0 STRIDE_STORE");
    chk32(12'h108, 32'h0, "B0 PHASE 默认");
    chk32(12'h110, 32'h0, "B0 BANK_STRIDE 默认");
    chk32(12'h114, 32'h0, "B0 ACC_MODE 默认");
    chk32(12'h104, 32'h0, "B0 STATUS 全零");
    if (f2_bank_patch !== 16'd0 || f2_acc_mode !== 1'b0) begin
      errors = errors + 1; $display("[%0t] ERR B0 bank 补丁/模式输出非零", $time);
    end
    if (f2_patch_b !== 40'd0 || f2_patch_zp !== 40'd0 ||
        f2_patch_scale !== 40'd0 || f2_patch_store !== 40'd0) begin
      errors = errors + 1; $display("[%0t] ERR B0 补丁输出非零", $time);
    end

    // ================= B1 CSR 写读回 =================
    $display("B1: CSR 写读回");
    wr32(12'h0F0, 0, 32'd3);
    wr32(12'h0F4, 1, 32'h0001_0000);
    wr32(12'h0F8, 2, 32'h0000_4000);
    wr32(12'h0FC, 3, 32'h0000_4000);
    wr32(12'h100, 0, 32'h0000_0100);
    wr32(12'h108, 2, 32'h0000_0001);
    wr32(12'h110, 0, 32'h0000_0200);          // 路线二 bank 步进 512B
    wr32(12'h114, 1, 32'h0000_0001);          // N-rows
    chk32(12'h0F0, 32'd3,           "B1 LOOP");
    chk32(12'h0F4, 32'h0001_0000,    "B1 STRIDE_B");
    chk32(12'h0F8, 32'h0000_4000,    "B1 STRIDE_ZP");
    chk32(12'h0FC, 32'h0000_4000,    "B1 STRIDE_SCALE");
    chk32(12'h100, 32'h0000_0100,    "B1 STRIDE_STORE");
    chk32(12'h108, 32'h0000_0001,    "B1 PHASE=1");
    chk32(12'h110, 32'h0000_0200,    "B1 BANK_STRIDE=512B");
    chk32(12'h114, 32'h0000_0001,    "B1 ACC_MODE=1");
    wr32(12'h108, 2, 32'h0000_0000);
    chk32(12'h108, 32'h0, "B1 PHASE 回 0");

    // ================= B2 cfg_rst：F2 清默认，KEEP 豁免 =================
    $display("B2: cfg_rst 语义");
    wr32(12'h0E0, 0, EN4);                    // keep bit24-27
    wr32(12'h0F0, 0, 32'd5);                  // 非 1 loop
    wr32(12'h0F4, 1, 32'hDEAD_BEEF);
    wr32(12'h108, 2, 32'h1);
    wr32(12'h110, 0, 32'hCAFE);
    wr32(12'h114, 1, 32'h1);
    wr32(12'h000, 0, 32'h0000_0002);          // cfg_rst
    chk32(12'h0F0, 32'd1,           "B2 LOOP 清 1");
    chk32(12'h0F4, 32'h0,           "B2 STRIDE_B 清 0");
    chk32(12'h0F8, 32'h0,           "B2 STRIDE_ZP 清 0");
    chk32(12'h0FC, 32'h0,           "B2 STRIDE_SCALE 清 0");
    chk32(12'h100, 32'h0,           "B2 STRIDE_STORE 清 0");
    chk32(12'h108, 32'h0,           "B2 PHASE 清 0");
    chk32(12'h110, 32'h0,           "B2 BANK_STRIDE 清 0");
    chk32(12'h114, 32'h0,           "B2 ACC_MODE 清 0");
    chk32(12'h0E0, EN4,            "B2 KEEP 豁免存活");
    chk32(12'h010, 32'h0,           "B2 IQ_EN 被清");

    // ================= B3 loop=1 单遍 =================
    $display("B3: loop=1 单遍");
    wr32(12'h0F4, 1, 32'h0001_0000);          // stride 非零但 iter=0 → 补丁 0
    wr32(12'h0F8, 2, 32'h0000_4000);
    wr32(12'h0FC, 3, 32'h0000_4000);
    wr32(12'h100, 0, 32'h0000_0100);
    wr32(12'h000, 0, 32'h0000_0001);          // cfg_en
    wr32(12'h010, 0, EN4);                    // iq_en bit24-27
    drain_up;                                 // loop=1 无重发，drain 态无关
    n_start = 0;
    wr32(12'h020, 0, 32'h0000_0001);          // START sid0
    repeat (2) @(posedge clk);
    chk32(12'h024, 32'h0, "B3 DONE 未置位(进行中)");
    iter_done;
    repeat (2) @(posedge clk);
    if (n_start !== 1) begin errors = errors + 1; $display("[%0t] ERR B3 rdi_start 次数=%0d != 1", $time, n_start); end
    chk32(12'h024, 32'h0000_0001, "B3 DONE=1");
    rd32(12'h004); v = rd_val;
    if (v[15:8] !== 8'd1) begin errors = errors + 1; $display("[%0t] ERR B3 INT 计数 %0d != 1", $time, v[15:8]); end
    chk32(12'h104, 32'h0000_0000, "B3 STATUS iter=0 busy=0");
    if (f2_patch_b !== 40'd0 || f2_patch_store !== 40'd0) begin
      errors = errors + 1; $display("[%0t] ERR B3 补丁非零 b=%h", $time, f2_patch_b);
    end

    // ================= B4 loop=3 keep_all（排空安全重发）=================
    $display("B4: loop=3 keep_all");
    wr32(12'h0F0, 0, 32'd3);
    drain_down;                               // 边界先不排空
    n_start = 0;
    wr32(12'h020, 0, 32'h0000_0001);
    repeat (2) @(posedge clk);
    if (n_start !== 1) begin errors = errors + 1; $display("[%0t] ERR B4 首发 rdi_start=%0d", $time, n_start); end

    iter_done;                                // 迭代 0 完成 → 进 WAIT_DRAIN
    repeat (300) @(posedge clk);              // drain 恒低 300 拍：不得重发
    if (n_start !== 1) begin errors = errors + 1; $display("[%0t] ERR B4 排空中不得重发（%0d 拍后 n=%0d）", $time, 300, n_start); end
    chk32(12'h104, 32'h0007_0001, "B4 STATUS iter=1 busy=1 more=1 wait=1");
    chk32(12'h024, 32'h0, "B4 排空等待中 DONE=0");
    drain_up;                                 // lane 排空
    wait_refire(600);                         // settle 512 + 余量
    if (n_start !== 2) begin errors = errors + 1; $display("[%0t] ERR B4 迭代1 rdi_start=%0d != 2", $time, n_start); end
    chk32(12'h104, 32'h0003_0001, "B4 STATUS iter=1 busy=1 more=1");
    if (f2_patch_b !== 40'h0001_0000 || f2_patch_zp !== 40'h0000_4000 ||
        f2_patch_scale !== 40'h0000_4000 || f2_patch_store !== 40'h0000_0100) begin
      errors = errors + 1;
      $display("[%0t] ERR B4 迭代1 补丁 b=%h zp=%h sc=%h st=%h", $time, f2_patch_b, f2_patch_zp, f2_patch_scale, f2_patch_store);
    end

    iter_done;                                // 迭代 1 完成 → WAIT_DRAIN（drain 已高）
    wait_refire(600);
    if (n_start !== 3) begin errors = errors + 1; $display("[%0t] ERR B4 迭代2 rdi_start=%0d != 3", $time, n_start); end
    chk32(12'h024, 32'h0, "B4 中间 DONE=0");
    if (f2_patch_b !== 40'h0002_0000 || f2_patch_store !== 40'h0000_0200) begin
      errors = errors + 1; $display("[%0t] ERR B4 迭代2 补丁 b=%h st=%h", $time, f2_patch_b, f2_patch_store);
    end

    iter_done;                                // 迭代 2 完成 → 末遍
    repeat (2) @(posedge clk);
    if (n_start !== 3) begin errors = errors + 1; $display("[%0t] ERR B4 末遍多发 rdi_start=%0d", $time, n_start); end
    chk32(12'h024, 32'h0000_0001, "B4 末遍 DONE=1");
    rd32(12'h004); v = rd_val;
    if (v[15:8] !== 8'd2) begin errors = errors + 1; $display("[%0t] ERR B4 INT 计数 %0d != 2（迭代中间不得计 INT）", $time, v[15:8]); end
    chk32(12'h104, 32'h0000_0002, "B4 STATUS iter=2 busy=0 more=0");

    // ================= B5 keep 不资格 → 单遍防楔死 =================
    $display("B5: keep 不资格单遍");
    wr32(12'h0E0, 0, 32'h0);                   // keep 清空
    wr32(12'h000, 0, 32'h0000_0001);           // cfg_en（保险重写）
    drain_down;
    n_start = 0;
    wr32(12'h020, 0, 32'h0000_0001);
    repeat (2) @(posedge clk);
    iter_done;
    repeat (2) @(posedge clk);
    if (n_start !== 1) begin errors = errors + 1; $display("[%0t] ERR B5 rdi_start=%0d != 1（不得重发）", $time, n_start); end
    chk32(12'h024, 32'h0000_0001, "B5 立即 DONE=1");
    // more=1 是 loop/iter 静态函数（loop=3/iter=0），与 keep 资格门无关
    chk32(12'h104, 32'h0002_0000, "B5 STATUS iter=0 busy=0 more=1");

    // ================= B6 fix#5 mode1 循环解禁（per-stage 流循环恢复）=================
    // bit#2 时代的相位抑制门已撤（bit#5 板测终案：host 实际流 = per-stage 逐
    // launch + PHASE=1，mode 1 组计数才是 4 拍程序的正确位置计数）。
    $display("B6: mode1 循环解禁（fix#5）");
    wr32(12'h108, 2, 32'h1);                   // 相位模式 1
    wr32(12'h0E0, 0, EN4);                     // keep=1（资格满足）
    wr32(12'h0F0, 0, 32'd3);                   // loop=3
    drain_up;                                  // 排空 → 应重发（同 mode0 语义）
    n_start = 0;
    wr32(12'h020, 0, 32'h0000_0001);
    repeat (2) @(posedge clk);
    iter_done;                                 // 迭代 0 完成 → WAIT_DRAIN（drain 已高）
    wait_refire(600);                          // settle 512 后应重发（抑制门已撤）
    if (n_start !== 2) begin errors = errors + 1; $display("[%0t] ERR B6 迭代0 后 rdi_start=%0d != 2（mode1 应循环）", $time, n_start); end
    chk32(12'h024, 32'h0, "B6 中间 DONE=0");
    iter_done;                                 // 迭代 1 完成 → 再重发
    wait_refire(600);
    if (n_start !== 3) begin errors = errors + 1; $display("[%0t] ERR B6 迭代1 后 rdi_start=%0d != 3", $time, n_start); end
    iter_done;                                 // 迭代 2 完成 → 末遍 DONE
    repeat (2) @(posedge clk);
    if (n_start !== 3) begin errors = errors + 1; $display("[%0t] ERR B6 末遍多发 rdi_start=%0d", $time, n_start); end
    chk32(12'h024, 32'h0000_0001, "B6 末遍 DONE=1");
    chk32(12'h104, 32'h0000_0002, "B6 STATUS iter=2 busy=0 more=0");

    // ================= B7 排空门精确时序（settle 重计窗）=================
    $display("B7: 排空门精确时序");
    wr32(12'h108, 2, 32'h0);                   // 回相位 0
    wr32(12'h0F0, 0, 32'd3);                   // loop=3
    drain_down;
    n_start = 0;
    wr32(12'h020, 0, 32'h0000_0001);
    repeat (2) @(posedge clk);
    if (n_start !== 1) begin errors = errors + 1; $display("[%0t] ERR B7 首发 n=%0d", $time, n_start); end

    iter_done;
    repeat (1500) @(posedge clk);              // drain 恒低 1500 拍：不得重发
    if (n_start !== 1) begin errors = errors + 1; $display("[%0t] ERR B7 drain 低 1500 拍不得重发 n=%0d", $time, n_start); end
    chk32(12'h104, 32'h0007_0001, "B7 STATUS 排空等待中");

    drain_up;                                  // settle 走 100 拍
    repeat (100) @(posedge clk);
    drain_down;                                // 中途掉 0 → settle 窗必须重计
    repeat (50) @(posedge clk);
    drain_up;                                  // 重新排空（此拍起 settle 才有效累计）
    saved_start = n_start;
    repeat (400) @(posedge clk);               // 400 < 512+余量：不得重发
    if (n_start !== saved_start) begin
      errors = errors + 1;
      $display("[%0t] ERR B7 settle 重计后 400 拍内不得重发（重计窗失效）n=%0d exp=%0d", $time, n_start, saved_start);
    end
    wait_refire(200);                          // 512-400=112 拍余量内应重发
    if (n_start !== saved_start + 1) begin
      errors = errors + 1; $display("[%0t] ERR B7 重计窗后应恰重发 n=%0d exp=%0d", $time, n_start, saved_start + 1);
    end

    iter_done;                                 // 迭代 1 完成 → 仍非末遍 → 又一重发
    wait_refire(600);                          // drain 已高，512 拍后重发到迭代 2
    iter_done;                                 // 迭代 2 完成 → 末遍 DONE
    repeat (2) @(posedge clk);
    if (n_start !== 3) begin errors = errors + 1; $display("[%0t] ERR B7 rdi_start=%0d != 3", $time, n_start); end
    chk32(12'h024, 32'h0000_0001, "B7 末遍 DONE=1");
    rd32(12'h004); v = rd_val;
    if (v[15:8] !== 8'd5) begin errors = errors + 1; $display("[%0t] ERR B7 INT 计数 %0d != 5（B3/B4/B5/B6/B7 各计 1）", $time, v[15:8]); end
    chk32(12'h104, 32'h0000_0002, "B7 STATUS iter=2 busy=0 more=0 wait=0");

    // ================= B8 路线二 bank 窗补丁积（stride=512B 三迭代）=================
    $display("B8: bank 窗补丁积 loop=3");
    wr32(12'h110, 0, 32'h0000_0200);          // BANK_STRIDE=512B
    wr32(12'h114, 1, 32'h0000_0001);          // ACC_MODE=1（模式位不参与补丁积，仅透传检查）
    wr32(12'h0F0, 0, 32'd3);                  // LOOP=3（B5 后 keep=0 → 先补 keep）
    wr32(12'h0E0, 0, EN4);
    drain_up;
    n_start = 0;
    wr32(12'h020, 0, 32'h0000_0001);
    repeat (2) @(posedge clk);
    if (n_start !== 1) begin errors = errors + 1; $display("[%0t] ERR B8 首发 rdi_start=%0d", $time, n_start); end
    if (f2_bank_patch !== 16'd0) begin
      errors = errors + 1; $display("[%0t] ERR B8 迭代0 补丁 %h != 0", $time, f2_bank_patch);
    end
    if (f2_acc_mode !== 1'b1) begin
      errors = errors + 1; $display("[%0t] ERR B8 acc_mode 透传 0", $time);
    end

    iter_done;                                // 迭代 0 完成
    drain_up;                                 // B7 末态 drain 已高
    wait_refire(600);
    if (n_start !== 2) begin errors = errors + 1; $display("[%0t] ERR B8 迭代1 rdi_start=%0d != 2", $time, n_start); end
    if (f2_bank_patch !== 16'd512) begin
      errors = errors + 1; $display("[%0t] ERR B8 迭代1 bank 补丁 %0d != 512", $time, f2_bank_patch);
    end

    iter_done;                                // 迭代 1 完成
    wait_refire(600);
    if (n_start !== 3) begin errors = errors + 1; $display("[%0t] ERR B8 迭代2 rdi_start=%0d != 3", $time, n_start); end
    if (f2_bank_patch !== 16'd1024) begin
      errors = errors + 1; $display("[%0t] ERR B8 迭代2 bank 补丁 %0d != 1024", $time, f2_bank_patch);
    end

    iter_done;                                // 迭代 2 完成 → 末遍 DONE
    repeat (2) @(posedge clk);
    chk32(12'h024, 32'h0000_0001, "B8 末遍 DONE=1");
    // 下一 launch 出队清零：stride/loop 配置仍在，新 launch 迭代0 补丁必须归零
    n_start = 0;
    wr32(12'h020, 0, 32'h0000_0001);
    repeat (2) @(posedge clk);
    if (f2_bank_patch !== 16'd0) begin
      errors = errors + 1; $display("[%0t] ERR B8 新 launch 补丁未清零 %0d", $time, f2_bank_patch);
    end
    iter_done;                                // loop=3 → 会重发；末态收尾勿留悬挂
    drain_up;
    wait_refire(600);
    iter_done;
    wait_refire(600);
    iter_done;
    repeat (2) @(posedge clk);

    if (errors == 0) $display("TB_PASS: Gate B 全部通过");
    else             $display("TB_FAIL: errors=%0d", errors);
    $finish;
  end

  // 看门狗（B4/B7 各有 512+ 拍 settle 窗 + 1500 拍排空保持）
  integer cyc = 0;
  initial begin
    forever begin
      @(posedge clk); cyc = cyc + 1;
      if (cyc > 40000) begin $display("[%0t] TIMEOUT", $time); $finish; end
    end
  end

endmodule
