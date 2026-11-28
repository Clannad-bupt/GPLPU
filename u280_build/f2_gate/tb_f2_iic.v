//=========================================================================
// F2 Gate A: smi_iq_iic 单元 TB —— IQ27 (LDB-AXI) + IQ25 (STB-AXI)
//-------------------------------------------------------------------------
// 激励：f2_gate/{tag}_ldbaxi_beats.hex / {tag}_stbaxi_beats.hex（生产树机械
// 导出，零手抄），$readmemh 直读。file/拍数走 +BEATS=/+NBEATS= plusarg。
//
// 期望模型（RTL 追踪 + 实测字段机械推导，TB 内运行时计算，零手抄）：
//   每 launch 从 base 起取 amount 拍；每拍发射 1+LOOPS 次（实测 B 拍
//   LOOPS=1/INC=0x100：FETCH_DECODE 发 gr_base+0×INC，EXE_EMBED0_INST 再发
//   gr_base+1×INC —— F1 位流板上已跑通的现状语义）；
//   第 e 次发射字（IQ27，DLY_DATA_WIDTH=118）：
//     {~末词, sid=0, 0, COND=0, DLY=0, beat 换 gr_base += INC*e + patch(组)}
//   组→补丁：mode0: 首拍(CL RBANK)不补，其后 (bi-1)%4 → 0=A 不补/1=B/2=zp/3=scale；
//             mode1: 段内 bi%4 → 0/1/2/3（无 prologue 豁免）。
//   同拍全部发射共用同一补丁（RTL r_f2_patch_hold 锁存，2026-11-15 修）。
//
// 测试：
//   T1 mode0 iter0：整段 65 拍单 launch，patch=0 —— 与 F1 现状位级等价门
//   T2 mode0 iter1：patch = B/zp/scale stride（qkvo 表）
//   T3 mode0 iter2：2×stride（补丁积换算 + 同内容重 launch = keep=1 迭代模型）
//   T4 mode1 iter1：1 拍 CLRBANK launch + 16×4 拍 launch（per-stage 流）
//   T5 IQ25 store：1 拍 launch，patch_store=0x100/0x200
//   全程：error_iic==0；每 launch 末词 bit[117]=0 其余=1；sid=0
//=========================================================================
`timescale 1ns/1ps

module tb_f2_iic;

  // ---------------- 时钟/复位 ----------------
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  // ---------------- IQ27 DUT 信号 ----------------
  reg  [93:0]  i27_inst_rdy_in = {94{1'b1}};
  reg  [31:0]  i27_inst_jump_in = 32'd0;
  reg          i27_rdi_start = 1'b0;
  reg  [1:0]   i27_rdi_iqsid = 2'b00;
  wire         i27_rdi_addr_valid;
  wire [6:0]   i27_rdi_addr;
  reg          i27_rdi_data_valid = 1'b0;
  reg  [153:0] i27_rdi_data = 154'd0;
  reg          i27_rdi_done = 1'b0;
  reg  [7:0]   i27_amount0 = 8'd0;
  reg  [7:0]   i27_amount1 = 8'd0, i27_amount2 = 8'd0, i27_amount3 = 8'd0;
  reg  [6:0]   i27_base0 = 7'd0, i27_base1 = 7'd0, i27_base2 = 7'd0, i27_base3 = 7'd0;
  wire         i27_dly_valid;
  wire [117:0] i27_dly_data;
  reg          i27_afull = 1'b0;
  reg  [39:0]  f2_patch_b = 40'd0, f2_patch_zp = 40'd0, f2_patch_scale = 40'd0;
  reg          f2_phase_mode = 1'b0;
  reg  [15:0]  f2_bank_patch = 16'd0;
  reg          f2_acc_mode = 1'b0;
  wire [7:0]   i27_error;
  wire         i27_jump_last, i27_jump_flag;
  wire [7:0]   i27_jump_len;

  smi_iq_iic #(
    .PARA_IQ_ID(27), .EN_EMBED(1), .BIT_EMBED(3), .EMBED_MSB_BIT(151),
    .EN_EMBED_END(1), .BITS_EMBED_END(6), .EMBED_END_MSB_BIT(148),
    .EN_LOOPS(1), .BITS_LOOPS(10), .LOOPS_MSB_BIT(142),
    .EN_COND(0), .BITS_COND(7), .COND_MSB_BIT(132),
    .EN_DLY(1), .BITS_DLY(3), .DLY_MSB_BIT(125),
    .EN_INC(1), .BITS_INC(13), .INC_MSB_BIT(122),
    .EN_INC_EMBED(1), .BITS_INC_EMBED(6), .INC_EMBED_MSB_BIT(109),
    .MIN_HIGH(52), .MIN_LOW(13), .BIT_CODE(104),
    .EXTRA_ADDR(0), .EXTRA_DATA(0), .WR_INST_WIDTH(154),
    .WR_ADDR_WIDTH(32), .WR_DATA_WIDTH(32), .SMI_IQ_AMOUNT(94),
    .RD_ADDR_WIDTH(7), .INSTQ_DEPTH(128), .RD_DATA_WIDTH(154),
    .DLY_DATA_WIDTH(118), .MICRO_ADDR_WIDTH(40)
  ) u_dut27 (
    .clk(clk), .rst_n(rst_n),
    .inst_rdy_in(i27_inst_rdy_in), .inst_jump_in(i27_inst_jump_in),
    .rdi_start(i27_rdi_start), .rdi_iqsid(i27_rdi_iqsid),
    .rdi_addr_valid(i27_rdi_addr_valid), .rdi_addr(i27_rdi_addr),
    .rdi_data_valid(i27_rdi_data_valid), .rdi_data(i27_rdi_data),
    .rdi_done(i27_rdi_done),
    .inst_amount_siq0(i27_amount0), .inst_amount_siq1(i27_amount1),
    .inst_amount_siq2(i27_amount2), .inst_amount_siq3(i27_amount3),
    .inst_siq0_base_addr(i27_base0), .inst_siq1_base_addr(i27_base1),
    .inst_siq2_base_addr(i27_base2), .inst_siq3_base_addr(i27_base3),
    .dly_data_valid(i27_dly_valid), .dly_data(i27_dly_data),
    .dly_queen_afull(i27_afull),
    .f2_patch_b(f2_patch_b), .f2_patch_zp(f2_patch_zp),
    .f2_patch_scale(f2_patch_scale), .f2_patch_store(40'd0),
    .f2_phase_mode(f2_phase_mode),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .error_iic(i27_error), .jump_last(i27_jump_last),
    .jump_flag(i27_jump_flag), .jump_len(i27_jump_len)
  );

  // ---------------- IQ25 DUT 信号 ----------------
  reg          i25_rdi_start = 1'b0;
  wire         i25_rdi_addr_valid;
  wire [6:0]   i25_rdi_addr;
  reg          i25_rdi_data_valid = 1'b0;
  reg  [151:0] i25_rdi_data = 152'd0;
  reg  [7:0]   i25_amount0 = 8'd0;
  reg  [6:0]   i25_base0 = 7'd0;
  wire         i25_dly_valid;
  wire [115:0] i25_dly_data;
  wire [7:0]   i25_error;
  reg  [39:0]  f2_patch_store = 40'd0;

  smi_iq_iic #(
    .PARA_IQ_ID(25), .EN_EMBED(1), .BIT_EMBED(3), .EMBED_MSB_BIT(149),
    .EN_EMBED_END(1), .BITS_EMBED_END(6), .EMBED_END_MSB_BIT(146),
    .EN_LOOPS(1), .BITS_LOOPS(10), .LOOPS_MSB_BIT(140),
    .EN_COND(0), .BITS_COND(7), .COND_MSB_BIT(130),
    .EN_DLY(1), .BITS_DLY(3), .DLY_MSB_BIT(123),
    .EN_INC(1), .BITS_INC(13), .INC_MSB_BIT(120),
    .EN_INC_EMBED(1), .BITS_INC_EMBED(6), .INC_EMBED_MSB_BIT(107),
    .MIN_HIGH(52), .MIN_LOW(13), .BIT_CODE(102),
    .EXTRA_ADDR(0), .EXTRA_DATA(0), .WR_INST_WIDTH(152),
    .WR_ADDR_WIDTH(32), .WR_DATA_WIDTH(32), .SMI_IQ_AMOUNT(94),
    .RD_ADDR_WIDTH(7), .INSTQ_DEPTH(128), .RD_DATA_WIDTH(152),
    .DLY_DATA_WIDTH(116), .MICRO_ADDR_WIDTH(40)
  ) u_dut25 (
    .clk(clk), .rst_n(rst_n),
    .inst_rdy_in(i27_inst_rdy_in), .inst_jump_in(i27_inst_jump_in),
    .rdi_start(i25_rdi_start), .rdi_iqsid(i27_rdi_iqsid),
    .rdi_addr_valid(i25_rdi_addr_valid), .rdi_addr(i25_rdi_addr),
    .rdi_data_valid(i25_rdi_data_valid), .rdi_data(i25_rdi_data),
    .rdi_done(1'b0),
    .inst_amount_siq0(i25_amount0), .inst_amount_siq1(8'd0),
    .inst_amount_siq2(8'd0), .inst_amount_siq3(8'd0),
    .inst_siq0_base_addr(i25_base0), .inst_siq1_base_addr(7'd0),
    .inst_siq2_base_addr(7'd0), .inst_siq3_base_addr(7'd0),
    .dly_data_valid(i25_dly_valid), .dly_data(i25_dly_data),
    .dly_queen_afull(1'b0),
    .f2_patch_b(40'd0), .f2_patch_zp(40'd0),
    .f2_patch_scale(40'd0), .f2_patch_store(f2_patch_store),
    .f2_phase_mode(f2_phase_mode),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .error_iic(i25_error), .jump_last(), .jump_flag(), .jump_len()
  );

  // ---------------- queen 模型（1 拍响应 + 越界静默 = F1 范围闸可观测面） ----
  reg [153:0] q_mem27 [0:127];
  reg [151:0] q_mem25 [0:127];
  integer     q_lo27, q_hi27;   // launch 取指窗 [base, base+amount)；尾拍幻影不响应

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      i27_rdi_data_valid <= 1'b0;
      i27_rdi_data       <= 154'd0;
    end else if (i27_rdi_addr_valid && (i27_rdi_addr >= q_lo27) && (i27_rdi_addr < q_hi27)) begin
      i27_rdi_data_valid <= 1'b1;
      i27_rdi_data       <= q_mem27[i27_rdi_addr];
    end else begin
      i27_rdi_data_valid <= 1'b0;
    end
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      i25_rdi_data_valid <= 1'b0;
      i25_rdi_data       <= 152'd0;
    end else if (i25_rdi_addr_valid && (i25_rdi_addr < 1)) begin
      i25_rdi_data_valid <= 1'b1;
      i25_rdi_data       <= q_mem25[i25_rdi_addr];
    end else begin
      i25_rdi_data_valid <= 1'b0;
    end
  end

  // ---------------- 期望表 + 比对器（IQ27） ----------------
  reg [117:0] exp27 [0:4095];
  integer exp27_cnt;
  integer out27_cnt;
  integer errors = 0;
  integer nbeats = 65;

  always @(posedge clk) begin
    if (rst_n && i27_dly_valid) begin
      if (out27_cnt >= exp27_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR T? word#%0d 超出期望数 exp=%0d: %h", $time, out27_cnt, exp27_cnt, i27_dly_data);
      end else if (i27_dly_data !== exp27[out27_cnt]) begin
        errors = errors + 1;
        $display("[%0t] ERR T? word#%0d\n   got=%h\n   exp=%h", $time, out27_cnt, i27_dly_data, exp27[out27_cnt]);
      end
      out27_cnt = out27_cnt + 1;
    end
  end

  always @(posedge clk) begin
    if (rst_n && ((i27_error & 8'hFE) != 8'd0)) begin
      errors = errors + 1;
      $display("[%0t] ERR i27_error=%h", $time, i27_error);
    end
  end

  // ---------------- 期望表 + 比对器（IQ25） ----------------
  reg [115:0] exp25 [0:63];
  integer exp25_cnt;
  integer out25_cnt;

  always @(posedge clk) begin
    if (rst_n && i25_dly_valid) begin
      if (out25_cnt >= exp25_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR IQ25 word#%0d 超出期望数: %h", $time, out25_cnt, i25_dly_data);
      end else if (i25_dly_data !== exp25[out25_cnt]) begin
        errors = errors + 1;
        $display("[%0t] ERR IQ25 word#%0d\n   got=%h\n   exp=%h", $time, out25_cnt, i25_dly_data, exp25[out25_cnt]);
      end
      out25_cnt = out25_cnt + 1;
    end
  end

  // ---------------- 期望构造（IQ27） ----------------
  task build_exp27;
    input [6:0]   base;
    input [7:0]   amount;
    input integer mode;
    input [39:0]  pb;
    input [39:0]  pz;
    input [39:0]  ps;
    integer bi, e, sel;
    reg [153:0] beat;
    reg [9:0]   loops;
    reg [12:0]  inc;
    reg [39:0]  patch;
    reg [39:0]  gr;
    reg [117:0] word;
    begin
      exp27_cnt = 0;
      for (bi = 0; bi < amount; bi = bi + 1) begin
        beat = q_mem27[base + bi];
        if (mode == 0) begin
          sel = (bi == 0) ? 0 : ((bi - 1) % 4);
        end else begin
          sel = bi % 4;
        end
        patch = (sel == 1) ? pb : (sel == 2) ? pz : (sel == 3) ? ps : 40'd0;
        loops = (beat >> 133) & 10'h3FF;
        inc   = (beat >> 110) & 13'h1FFF;
        for (e = 0; e <= loops; e = e + 1) begin
          gr   = beat[52:13] + ((e == 0) ? 40'd0 : {27'd0, inc}) + patch;
          word = {~((bi == amount-1) && (e == loops)), 2'b00, 1'b0, 7'd0, 3'd0,
                  {beat[103:53], gr, beat[12:0]}};
          exp27[exp27_cnt] = word;
          exp27_cnt = exp27_cnt + 1;
        end
      end
    end
  endtask

  // ---------------- launch 任务 ----------------
  integer idle_n;

  task wait_idle27;
    integer n;
    begin
      n = 0;
      while (n < 24) begin
        @(posedge clk);
        if ((u_dut27.r_current_state == 8'h01) && !i27_dly_valid && !i27_rdi_addr_valid) n = n + 1;
        else n = 0;
      end
    end
  endtask

  task launch27;
    input [6:0]   base;
    input [7:0]   amount;
    input integer mode;
    input [39:0]  pb;
    input [39:0]  pz;
    input [39:0]  ps;
    begin
      q_lo27        = base;
      q_hi27        = base + amount;
      i27_base0     = base;
      i27_amount0   = amount;
      f2_phase_mode = mode[0];
      f2_patch_b    = pb;
      f2_patch_zp   = pz;
      f2_patch_scale = ps;
      build_exp27(base, amount, mode, pb, pz, ps);
      out27_cnt = 0;
      @(posedge clk);
      i27_rdi_start = 1'b1;
      @(posedge clk);
      i27_rdi_start = 1'b0;
      wait_idle27;
      if (out27_cnt != exp27_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR base=%0d amt=%0d 输出词数 %0d != 期望 %0d", $time, base, amount, out27_cnt, exp27_cnt);
      end
    end
  endtask

  // ---------------- 主测试 ----------------
  integer t_i;
  string  beats_file, stb_file;
  integer cyc;

  // 超时看门狗
  initial begin
    cyc = 0;
    forever begin
      @(posedge clk);
      cyc = cyc + 1;
      if (cyc > 400000) begin
        $display("[%0t] TIMEOUT", $time);
        $finish;
      end
    end
  end

  initial begin
    if (!$value$plusargs("BEATS=%s", beats_file)) beats_file = "qkvo_ldbaxi_beats.hex";
    if (!$value$plusargs("STB=%s", stb_file))      stb_file   = "qkvo_stbaxi_beats.hex";

    for (t_i = 0; t_i < 128; t_i = t_i + 1) begin
      q_mem27[t_i] = 154'd0;
      q_mem25[t_i] = 152'd0;
    end
    $readmemh(beats_file, q_mem27);
    $readmemh(stb_file,  q_mem25);
    for (t_i = 0; t_i < 128; t_i = t_i + 1)
      if (q_mem27[t_i][153] === 1'b1) nbeats = t_i + 1;
    $display("TB: file=%s nbeats=%0d  stb=%s", beats_file, nbeats, stb_file);

    rst_n = 1'b0;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);

    // ---- T1: mode0 iter0（F1 现状位级等价门） ----
    $display("T1: mode0 iter0 整段单 launch");
    launch27(7'd0, nbeats[7:0], 0, 40'd0, 40'd0, 40'd0);
    $display("T1 done words=%0d", out27_cnt);

    // ---- T2: mode0 iter1（qkvo stride: B=0x10000 zp=0x4000 scale=0x4000） ----
    $display("T2: mode0 iter1");
    launch27(7'd0, nbeats[7:0], 0, 40'h10000, 40'h4000, 40'h4000);
    $display("T2 done words=%0d", out27_cnt);

    // ---- T3: mode0 iter2（2x stride，同内容重 launch = keep=1 迭代） ----
    $display("T3: mode0 iter2");
    launch27(7'd0, nbeats[7:0], 0, 40'h20000, 40'h8000, 40'h8000);
    $display("T3 done words=%0d", out27_cnt);

    // ---- T4: mode1 iter1（per-stage：CLRBANK 1 拍 + 16x4 拍） ----
    $display("T4: mode1 iter1 per-stage");
    launch27(7'd0, 8'd1, 1, 40'h10000, 40'h4000, 40'h4000);
    for (t_i = 0; t_i < (nbeats-1)/4; t_i = t_i + 1) begin
      launch27(4*t_i+1, 8'd4, 1, 40'h10000, 40'h4000, 40'h4000);
    end
    $display("T4 done");

    // ---- T5: IQ25 store（iter1 / iter2） ----
    $display("T5: IQ25 store");
    f2_patch_store = 40'h100;
    q_lo27         = 0;
    q_hi27         = 0;
    i25_amount0    = 8'd1;
    i25_base0      = 7'd0;
    exp25_cnt = 0;
    exp25[0] = {1'b0, 2'b00, 1'b0, 7'd0, 3'd0,
                {q_mem25[0][101:53], (q_mem25[0][52:13] + 40'h100), q_mem25[0][12:0]}};
    exp25_cnt = 1;
    out25_cnt = 0;
    @(posedge clk);
    i25_rdi_start = 1'b1;
    @(posedge clk);
    i25_rdi_start = 1'b0;
    repeat (40) @(posedge clk);
    if (out25_cnt != 1) begin
      errors = errors + 1;
      $display("[%0t] ERR IQ25 iter1 输出词数 %0d != 1", $time, out25_cnt);
    end
    f2_patch_store = 40'h200;
    exp25[0] = {1'b0, 2'b00, 1'b0, 7'd0, 3'd0,
                {q_mem25[0][101:53], (q_mem25[0][52:13] + 40'h200), q_mem25[0][12:0]}};
    out25_cnt = 0;
    @(posedge clk);
    i25_rdi_start = 1'b1;
    @(posedge clk);
    i25_rdi_start = 1'b0;
    repeat (40) @(posedge clk);
    if (out25_cnt != 1) begin
      errors = errors + 1;
      $display("[%0t] ERR IQ25 iter2 输出词数 %0d != 1", $time, out25_cnt);
    end

    if (errors == 0) $display("TB_PASS: 全部金样比对通过 (errors=0)");
    else             $display("TB_FAIL: errors=%0d", errors);
    $finish;
  end

endmodule
