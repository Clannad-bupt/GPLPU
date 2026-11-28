//=========================================================================
// F2 Gate K: 路线二 bank 窗补丁 —— 三补丁点单元 TB（2026-11-20）
//-------------------------------------------------------------------------
// DUT: smi_iq_iic × 4 —— IQ17(UR-RD) / IQ20(UR-WR) / IQ24(STB-U) / IQ26(LDB-U)
//   补丁点①（16-23 UR word 域）：micro-op bits[11:4]（16B 词单位）
//   补丁点②（24/26 字节域）  ：micro-op bits[15:1]（字节单位，bank=[14:12]）
//   （25/27 HBM 补丁不在本门覆盖 —— Gate A 已有；本门 f2_patch_* 恒 0）
//
// 期望模型（TB 内运行时构造，逐词位级比对 iic dly 输出）：
//   UR:   ecode = {beat[BC-1:12], hit? word+patch[11:4] : word, beat[3:0]}
//         hit = bank(beat[3:1]) ∈ {1,4,5} ∪ (acc_mode ∧ {6,7})
//   24/26: ecode = {beat[BC-1:16], hit? addr+patch[14:0] : addr, beat[0]}
//         hit = addr[14:12] ∈ {1,4,5} ∪ (acc_mode ∧ {6,7})
//   拍型：VLD=1 / LOOPS=0 / INC=0 / EMBED=0 → 每拍恰发 1 词，地址 = beat 基值
//   （与 Gate A 同机制：dly 词 = {~last, sid=0, 0, COND=0, DLY=0, micro}）
//
// 子测（全部 lane 同 beat 集反复 launch，变补丁/模式）：
//   K0  STRIDE=0：两模式下全 lane 位级恒等（现状等价门）
//   K1  mode0 STRIDE=512B：{1,4,5} 补（word+32 / byte+512），{0,2,3,6,7} 原样
//   K2  mode1 STRIDE=512B：{1,4,5,6,7} 补，{0,2,3} 原样
//   K3  mode1 STRIDE=1024B：补丁积翻倍（word+64 / byte+1024）—— [11:4] 切片判别
//   K4  mode0 STRIDE=1536B：非二次步进（word+96 / byte+1536）
//   边界拍（每次 launch 都覆盖）：
//     UR w0xE0(b1)+0x20→w0x00（256 词回绕不入 bank 位）；w0xFF(b4)+0x20→w0x1F
//     SU 0x5E00(b5)+0x200→0x6000（bank 5→6 地址自然进位）；0x7F00(b7)+0x200→0x0100（32KB 回绕）
//=========================================================================
`timescale 1ns/1ps

module tb_f2_gateK;

  // ---------------- 时钟/复位 ----------------
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  // ---------------- 共享补丁输入（四 DUT 同源） ----------------
  reg  [15:0] f2_bank_patch = 16'd0;
  reg         f2_acc_mode   = 1'b0;

  integer errors = 0;
  localparam integer NB = 10;      // 每 lane beat 数

  // ---------------- beat 内容规格（共用逻辑集，按 lane 截位） ----------------
  // UR 规格：bank / word / bit0 / upper（upper 截 BC-12 位）
  reg [2:0]  ur_bank [0:NB-1];
  reg [7:0]  ur_word [0:NB-1];
  reg        ur_bit0 [0:NB-1];
  reg [39:0] ur_up   [0:NB-1];
  // SU 规格：addr(15b) / bit0 / upper（upper 截 BC-16 位）
  reg [14:0] su_addr [0:NB-1];
  reg        su_bit0 [0:NB-1];
  reg [39:0] su_up   [0:NB-1];

  integer bi;
  initial begin
    // UR：bank 0-7 + 2 边界拍（回绕探针）
    for (bi = 0; bi < 8; bi = bi + 1) begin
      ur_bank[bi] = bi[2:0];
      ur_bit0[bi] = bi[0];
      ur_up[bi]   = (bi+1)*40'h155 + 40'h02A;
    end
    ur_word[0]=8'h07; ur_word[1]=8'h00; ur_word[2]=8'h0A; ur_word[3]=8'h10;
    ur_word[4]=8'h0D; ur_word[5]=8'h20; ur_word[6]=8'h0F; ur_word[7]=8'h11;
    ur_bank[8]=3'd1; ur_word[8]=8'hE0; ur_bit0[8]=1'b0; ur_up[8]=9*40'h155+40'h02A;   // +0x20 回绕 → 0x00
    ur_bank[9]=3'd4; ur_word[9]=8'hFF; ur_bit0[9]=1'b1; ur_up[9]=10*40'h155+40'h02A;  // +0x20 回绕 → 0x1F
    // SU：bank 0-7 + 2 边界拍（进位/回绕探针）
    su_addr[0]=15'h0080; su_addr[1]=15'h11C0; su_addr[2]=15'h2200; su_addr[3]=15'h3240;
    su_addr[4]=15'h4280; su_addr[5]=15'h52C0; su_addr[6]=15'h6300; su_addr[7]=15'h7340;
    su_addr[8]=15'h5E00;   // b5 +0x200 → 0x6000（bank 进位）
    su_addr[9]=15'h7F00;   // b7 +0x200 → 0x0100（32KB 回绕）
    for (bi = 0; bi < NB; bi = bi + 1) begin
      su_bit0[bi] = bi[0];
      su_up[bi]   = (bi+1)*40'h155 + 40'h02A;
    end
  end

  //=======================================================================
  // IQ17 —— UR-RD（BIT_CODE=17，word 域 [11:4]，bank [3:1]）
  //=======================================================================
  reg         s17_rdi_start = 1'b0;
  wire        s17_addr_vld;
  wire [6:0]  s17_addr;
  reg         s17_data_vld = 1'b0;
  reg [57:0]  s17_data = 58'd0;
  reg  [7:0]  s17_amount = 8'd0;
  reg  [6:0]  s17_base = 7'd0;
  wire        s17_dly_vld;
  wire [30:0] s17_dly;
  wire [7:0]   s17_err;

  smi_iq_iic #(
    .PARA_IQ_ID(17), .EN_EMBED(1), .BIT_EMBED(3), .EMBED_MSB_BIT(55),
    .EN_EMBED_END(1), .BITS_EMBED_END(6), .EMBED_END_MSB_BIT(52),
    .EN_LOOPS(1), .BITS_LOOPS(10), .LOOPS_MSB_BIT(46),
    .EN_COND(0), .BITS_COND(7), .COND_MSB_BIT(36),
    .EN_DLY(1), .BITS_DLY(3), .DLY_MSB_BIT(29),
    .EN_INC(1), .BITS_INC(4), .INC_MSB_BIT(26),
    .EN_INC_EMBED(1), .BITS_INC_EMBED(6), .INC_EMBED_MSB_BIT(22),
    .MIN_HIGH(11), .MIN_LOW(4), .BIT_CODE(17),
    .EXTRA_ADDR(0), .EXTRA_DATA(0), .WR_INST_WIDTH(58),
    .WR_ADDR_WIDTH(32), .WR_DATA_WIDTH(32), .SMI_IQ_AMOUNT(94),
    .RD_ADDR_WIDTH(7), .INSTQ_DEPTH(128), .RD_DATA_WIDTH(58),
    .DLY_DATA_WIDTH(31), .MICRO_ADDR_WIDTH(11)
  ) u_dut17 (
    .clk(clk), .rst_n(rst_n),
    .inst_rdy_in({94{1'b1}}), .inst_jump_in(32'd0),
    .rdi_start(s17_rdi_start), .rdi_iqsid(2'b00),
    .rdi_addr_valid(s17_addr_vld), .rdi_addr(s17_addr),
    .rdi_data_valid(s17_data_vld), .rdi_data(s17_data),
    .rdi_done(1'b0),
    .inst_amount_siq0(s17_amount), .inst_amount_siq1(8'd0),
    .inst_amount_siq2(8'd0), .inst_amount_siq3(8'd0),
    .inst_siq0_base_addr(s17_base), .inst_siq1_base_addr(7'd0),
    .inst_siq2_base_addr(7'd0), .inst_siq3_base_addr(7'd0),
    .dly_data_valid(s17_dly_vld), .dly_data(s17_dly),
    .dly_queen_afull(1'b0),
    .f2_patch_b(40'd0), .f2_patch_zp(40'd0),
    .f2_patch_scale(40'd0), .f2_patch_store(40'd0),
    .f2_phase_mode(1'b0),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .error_iic(s17_err), .jump_last(), .jump_flag(), .jump_len()
  );

  // 期望表 + 比对（IQ17）
  reg [57:0]  q17 [0:127];
  integer     q17_lo, q17_hi;
  reg [30:0]  exp17 [0:255];
  integer     exp17_cnt, out17_cnt;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s17_data_vld <= 1'b0; s17_data <= 58'd0;
    end else if (s17_addr_vld && (s17_addr >= q17_lo) && (s17_addr < q17_hi)) begin
      s17_data_vld <= 1'b1; s17_data <= q17[s17_addr];
    end else begin
      s17_data_vld <= 1'b0;
    end
  end

  always @(posedge clk) begin
    if (rst_n && s17_dly_vld) begin
      if (out17_cnt >= exp17_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ17 word#%0d 超出期望数 exp=%0d: %h", $time, out17_cnt, exp17_cnt, s17_dly);
      end else if (s17_dly !== exp17[out17_cnt]) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ17 word#%0d\n   got=%h\n   exp=%h", $time, out17_cnt, s17_dly, exp17[out17_cnt]);
      end
      out17_cnt = out17_cnt + 1;
    end
    if (rst_n && ((s17_err & 8'hFE) != 8'd0)) begin
      errors = errors + 1; $display("[%0t] ERR K/IQ17 error_iic=%h", $time, s17_err);
    end
  end

  task build_exp17;
    integer i;
    reg [16:0] code, ecode;
    reg [7:0]  word, pw;
    reg [2:0]  bank;
    begin
      exp17_cnt = 0;
      pw = f2_bank_patch[11:4];
      for (i = 0; i < NB; i = i + 1) begin
        bank = ur_bank[i];
        word = ur_word[i];
        code = {ur_up[i][4:0], word, bank, ur_bit0[i]};
        if (bank == 3'd1 || bank == 3'd4 || bank == 3'd5 ||
            (f2_acc_mode && (bank == 3'd6 || bank == 3'd7)))
          ecode = {code[16:12], word + pw, code[3:0]};
        else
          ecode = code;
        exp17[exp17_cnt] = {(i != NB-1), 2'b00, 1'b0, 7'd0, 3'd0, ecode};
        exp17_cnt = exp17_cnt + 1;
      end
    end
  endtask

  //=======================================================================
  // IQ20 —— UR-WR（BIT_CODE=33，word 域 [11:4]，bank [3:1]）
  //=======================================================================
  reg         s20_rdi_start = 1'b0;
  wire        s20_addr_vld;
  wire [6:0]  s20_addr;
  reg         s20_data_vld = 1'b0;
  reg [73:0]  s20_data = 74'd0;
  reg  [7:0]  s20_amount = 8'd0;
  reg  [6:0]  s20_base = 7'd0;
  wire        s20_dly_vld;
  wire [46:0] s20_dly;
  wire [7:0]   s20_err;

  smi_iq_iic #(
    .PARA_IQ_ID(20), .EN_EMBED(1), .BIT_EMBED(3), .EMBED_MSB_BIT(71),
    .EN_EMBED_END(1), .BITS_EMBED_END(6), .EMBED_END_MSB_BIT(68),
    .EN_LOOPS(1), .BITS_LOOPS(10), .LOOPS_MSB_BIT(62),
    .EN_COND(0), .BITS_COND(7), .COND_MSB_BIT(52),
    .EN_DLY(1), .BITS_DLY(3), .DLY_MSB_BIT(45),
    .EN_INC(1), .BITS_INC(4), .INC_MSB_BIT(42),
    .EN_INC_EMBED(1), .BITS_INC_EMBED(6), .INC_EMBED_MSB_BIT(38),
    .MIN_HIGH(11), .MIN_LOW(4), .BIT_CODE(33),
    .EXTRA_ADDR(0), .EXTRA_DATA(0), .WR_INST_WIDTH(74),
    .WR_ADDR_WIDTH(32), .WR_DATA_WIDTH(32), .SMI_IQ_AMOUNT(94),
    .RD_ADDR_WIDTH(7), .INSTQ_DEPTH(128), .RD_DATA_WIDTH(74),
    .DLY_DATA_WIDTH(47), .MICRO_ADDR_WIDTH(8)
  ) u_dut20 (
    .clk(clk), .rst_n(rst_n),
    .inst_rdy_in({94{1'b1}}), .inst_jump_in(32'd0),
    .rdi_start(s20_rdi_start), .rdi_iqsid(2'b00),
    .rdi_addr_valid(s20_addr_vld), .rdi_addr(s20_addr),
    .rdi_data_valid(s20_data_vld), .rdi_data(s20_data),
    .rdi_done(1'b0),
    .inst_amount_siq0(s20_amount), .inst_amount_siq1(8'd0),
    .inst_amount_siq2(8'd0), .inst_amount_siq3(8'd0),
    .inst_siq0_base_addr(s20_base), .inst_siq1_base_addr(7'd0),
    .inst_siq2_base_addr(7'd0), .inst_siq3_base_addr(7'd0),
    .dly_data_valid(s20_dly_vld), .dly_data(s20_dly),
    .dly_queen_afull(1'b0),
    .f2_patch_b(40'd0), .f2_patch_zp(40'd0),
    .f2_patch_scale(40'd0), .f2_patch_store(40'd0),
    .f2_phase_mode(1'b0),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .error_iic(s20_err), .jump_last(), .jump_flag(), .jump_len()
  );

  reg [73:0]  q20 [0:127];
  integer     q20_lo, q20_hi;
  reg [46:0]  exp20 [0:255];
  integer     exp20_cnt, out20_cnt;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s20_data_vld <= 1'b0; s20_data <= 74'd0;
    end else if (s20_addr_vld && (s20_addr >= q20_lo) && (s20_addr < q20_hi)) begin
      s20_data_vld <= 1'b1; s20_data <= q20[s20_addr];
    end else begin
      s20_data_vld <= 1'b0;
    end
  end

  always @(posedge clk) begin
    if (rst_n && s20_dly_vld) begin
      if (out20_cnt >= exp20_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ20 word#%0d 超出期望数 exp=%0d: %h", $time, out20_cnt, exp20_cnt, s20_dly);
      end else if (s20_dly !== exp20[out20_cnt]) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ20 word#%0d\n   got=%h\n   exp=%h", $time, out20_cnt, s20_dly, exp20[out20_cnt]);
      end
      out20_cnt = out20_cnt + 1;
    end
    if (rst_n && ((s20_err & 8'hFE) != 8'd0)) begin
      errors = errors + 1; $display("[%0t] ERR K/IQ20 error_iic=%h", $time, s20_err);
    end
  end

  task build_exp20;
    integer i;
    reg [32:0] code, ecode;
    reg [7:0]  word, pw;
    reg [2:0]  bank;
    begin
      exp20_cnt = 0;
      pw = f2_bank_patch[11:4];
      for (i = 0; i < NB; i = i + 1) begin
        bank = ur_bank[i];
        word = ur_word[i];
        code = {ur_up[i][20:0], word, bank, ur_bit0[i]};
        if (bank == 3'd1 || bank == 3'd4 || bank == 3'd5 ||
            (f2_acc_mode && (bank == 3'd6 || bank == 3'd7)))
          ecode = {code[32:12], word + pw, code[3:0]};
        else
          ecode = code;
        exp20[exp20_cnt] = {(i != NB-1), 2'b00, 1'b0, 7'd0, 3'd0, ecode};
        exp20_cnt = exp20_cnt + 1;
      end
    end
  endtask

  //=======================================================================
  // IQ24 —— STB-U（BIT_CODE=50，字节域 [15:1]，bank=[14:12]）
  //=======================================================================
  reg         s24_rdi_start = 1'b0;
  wire        s24_addr_vld;
  wire [6:0]  s24_addr;
  reg         s24_data_vld = 1'b0;
  reg [99:0]  s24_data = 100'd0;
  reg  [7:0]  s24_amount = 8'd0;
  reg  [6:0]  s24_base = 7'd0;
  wire        s24_dly_vld;
  wire [63:0] s24_dly;
  wire [7:0]   s24_err;

  smi_iq_iic #(
    .PARA_IQ_ID(24), .EN_EMBED(1), .BIT_EMBED(3), .EMBED_MSB_BIT(97),
    .EN_EMBED_END(1), .BITS_EMBED_END(6), .EMBED_END_MSB_BIT(94),
    .EN_LOOPS(1), .BITS_LOOPS(10), .LOOPS_MSB_BIT(88),
    .EN_COND(0), .BITS_COND(7), .COND_MSB_BIT(78),
    .EN_DLY(1), .BITS_DLY(3), .DLY_MSB_BIT(71),
    .EN_INC(1), .BITS_INC(13), .INC_MSB_BIT(68),
    .EN_INC_EMBED(1), .BITS_INC_EMBED(6), .INC_EMBED_MSB_BIT(55),
    .MIN_HIGH(15), .MIN_LOW(1), .BIT_CODE(50),
    .EXTRA_ADDR(0), .EXTRA_DATA(0), .WR_INST_WIDTH(100),
    .WR_ADDR_WIDTH(32), .WR_DATA_WIDTH(32), .SMI_IQ_AMOUNT(94),
    .RD_ADDR_WIDTH(7), .INSTQ_DEPTH(128), .RD_DATA_WIDTH(100),
    .DLY_DATA_WIDTH(64), .MICRO_ADDR_WIDTH(15)
  ) u_dut24 (
    .clk(clk), .rst_n(rst_n),
    .inst_rdy_in({94{1'b1}}), .inst_jump_in(32'd0),
    .rdi_start(s24_rdi_start), .rdi_iqsid(2'b00),
    .rdi_addr_valid(s24_addr_vld), .rdi_addr(s24_addr),
    .rdi_data_valid(s24_data_vld), .rdi_data(s24_data),
    .rdi_done(1'b0),
    .inst_amount_siq0(s24_amount), .inst_amount_siq1(8'd0),
    .inst_amount_siq2(8'd0), .inst_amount_siq3(8'd0),
    .inst_siq0_base_addr(s24_base), .inst_siq1_base_addr(7'd0),
    .inst_siq2_base_addr(7'd0), .inst_siq3_base_addr(7'd0),
    .dly_data_valid(s24_dly_vld), .dly_data(s24_dly),
    .dly_queen_afull(1'b0),
    .f2_patch_b(40'd0), .f2_patch_zp(40'd0),
    .f2_patch_scale(40'd0), .f2_patch_store(40'd0),
    .f2_phase_mode(1'b0),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .error_iic(s24_err), .jump_last(), .jump_flag(), .jump_len()
  );

  reg [99:0]  q24 [0:127];
  integer     q24_lo, q24_hi;
  reg [63:0]  exp24 [0:255];
  integer     exp24_cnt, out24_cnt;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s24_data_vld <= 1'b0; s24_data <= 100'd0;
    end else if (s24_addr_vld && (s24_addr >= q24_lo) && (s24_addr < q24_hi)) begin
      s24_data_vld <= 1'b1; s24_data <= q24[s24_addr];
    end else begin
      s24_data_vld <= 1'b0;
    end
  end

  always @(posedge clk) begin
    if (rst_n && s24_dly_vld) begin
      if (out24_cnt >= exp24_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ24 word#%0d 超出期望数 exp=%0d: %h", $time, out24_cnt, exp24_cnt, s24_dly);
      end else if (s24_dly !== exp24[out24_cnt]) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ24 word#%0d\n   got=%h\n   exp=%h", $time, out24_cnt, s24_dly, exp24[out24_cnt]);
      end
      out24_cnt = out24_cnt + 1;
    end
    if (rst_n && ((s24_err & 8'hFE) != 8'd0)) begin
      errors = errors + 1; $display("[%0t] ERR K/IQ24 error_iic=%h", $time, s24_err);
    end
  end

  task build_exp24;
    integer i;
    reg [49:0] code, ecode;
    reg [14:0] addr, pb;
    begin
      exp24_cnt = 0;
      pb = f2_bank_patch[14:0];
      for (i = 0; i < NB; i = i + 1) begin
        addr = su_addr[i];
        code = {su_up[i][33:0], addr, su_bit0[i]};
        if ((addr[14:12] == 3'd1) || (addr[14:12] == 3'd4) || (addr[14:12] == 3'd5) ||
            (f2_acc_mode && ((addr[14:12] == 3'd6) || (addr[14:12] == 3'd7))))
          ecode = {code[49:16], addr + pb, code[0]};
        else
          ecode = code;
        exp24[exp24_cnt] = {(i != NB-1), 2'b00, 1'b0, 7'd0, 3'd0, ecode};
        exp24_cnt = exp24_cnt + 1;
      end
    end
  endtask

  //=======================================================================
  // IQ26 —— LDB-U（BIT_CODE=56，字节域 [15:1]，bank=[14:12]）
  //=======================================================================
  reg         s26_rdi_start = 1'b0;
  wire        s26_addr_vld;
  wire [6:0]  s26_addr;
  reg         s26_data_vld = 1'b0;
  reg [105:0] s26_data = 106'd0;
  reg  [7:0]  s26_amount = 8'd0;
  reg  [6:0]  s26_base = 7'd0;
  wire        s26_dly_vld;
  wire [69:0] s26_dly;
  wire [7:0]   s26_err;

  smi_iq_iic #(
    .PARA_IQ_ID(26), .EN_EMBED(1), .BIT_EMBED(3), .EMBED_MSB_BIT(103),
    .EN_EMBED_END(1), .BITS_EMBED_END(6), .EMBED_END_MSB_BIT(100),
    .EN_LOOPS(1), .BITS_LOOPS(10), .LOOPS_MSB_BIT(94),
    .EN_COND(0), .BITS_COND(7), .COND_MSB_BIT(84),
    .EN_DLY(1), .BITS_DLY(3), .DLY_MSB_BIT(77),
    .EN_INC(1), .BITS_INC(13), .INC_MSB_BIT(74),
    .EN_INC_EMBED(1), .BITS_INC_EMBED(6), .INC_EMBED_MSB_BIT(61),
    .MIN_HIGH(15), .MIN_LOW(1), .BIT_CODE(56),
    .EXTRA_ADDR(0), .EXTRA_DATA(0), .WR_INST_WIDTH(106),
    .WR_ADDR_WIDTH(32), .WR_DATA_WIDTH(32), .SMI_IQ_AMOUNT(94),
    .RD_ADDR_WIDTH(7), .INSTQ_DEPTH(128), .RD_DATA_WIDTH(106),
    .DLY_DATA_WIDTH(70), .MICRO_ADDR_WIDTH(15)
  ) u_dut26 (
    .clk(clk), .rst_n(rst_n),
    .inst_rdy_in({94{1'b1}}), .inst_jump_in(32'd0),
    .rdi_start(s26_rdi_start), .rdi_iqsid(2'b00),
    .rdi_addr_valid(s26_addr_vld), .rdi_addr(s26_addr),
    .rdi_data_valid(s26_data_vld), .rdi_data(s26_data),
    .rdi_done(1'b0),
    .inst_amount_siq0(s26_amount), .inst_amount_siq1(8'd0),
    .inst_amount_siq2(8'd0), .inst_amount_siq3(8'd0),
    .inst_siq0_base_addr(s26_base), .inst_siq1_base_addr(7'd0),
    .inst_siq2_base_addr(7'd0), .inst_siq3_base_addr(7'd0),
    .dly_data_valid(s26_dly_vld), .dly_data(s26_dly),
    .dly_queen_afull(1'b0),
    .f2_patch_b(40'd0), .f2_patch_zp(40'd0),
    .f2_patch_scale(40'd0), .f2_patch_store(40'd0),
    .f2_phase_mode(1'b0),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode),
    .error_iic(s26_err), .jump_last(), .jump_flag(), .jump_len()
  );

  reg [105:0] q26 [0:127];
  integer     q26_lo, q26_hi;
  reg [69:0]  exp26 [0:255];
  integer     exp26_cnt, out26_cnt;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s26_data_vld <= 1'b0; s26_data <= 106'd0;
    end else if (s26_addr_vld && (s26_addr >= q26_lo) && (s26_addr < q26_hi)) begin
      s26_data_vld <= 1'b1; s26_data <= q26[s26_addr];
    end else begin
      s26_data_vld <= 1'b0;
    end
  end

  always @(posedge clk) begin
    if (rst_n && s26_dly_vld) begin
      if (out26_cnt >= exp26_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ26 word#%0d 超出期望数 exp=%0d: %h", $time, out26_cnt, exp26_cnt, s26_dly);
      end else if (s26_dly !== exp26[out26_cnt]) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ26 word#%0d\n   got=%h\n   exp=%h", $time, out26_cnt, s26_dly, exp26[out26_cnt]);
      end
      out26_cnt = out26_cnt + 1;
    end
    if (rst_n && ((s26_err & 8'hFE) != 8'd0)) begin
      errors = errors + 1; $display("[%0t] ERR K/IQ26 error_iic=%h", $time, s26_err);
    end
  end

  task build_exp26;
    integer i;
    reg [55:0] code, ecode;
    reg [14:0] addr, pb;
    begin
      exp26_cnt = 0;
      pb = f2_bank_patch[14:0];
      for (i = 0; i < NB; i = i + 1) begin
        addr = su_addr[i];
        code = {su_up[i][39:0], addr, su_bit0[i]};
        if ((addr[14:12] == 3'd1) || (addr[14:12] == 3'd4) || (addr[14:12] == 3'd5) ||
            (f2_acc_mode && ((addr[14:12] == 3'd6) || (addr[14:12] == 3'd7))))
          ecode = {code[55:16], addr + pb, code[0]};
        else
          ecode = code;
        exp26[exp26_cnt] = {(i != NB-1), 2'b00, 1'b0, 7'd0, 3'd0, ecode};
        exp26_cnt = exp26_cnt + 1;
      end
    end
  endtask

  //=======================================================================
  // launch 任务（base=0 / amount=NB，四 lane 串行独立）
  //=======================================================================
  task wait_idle17;
    integer n;
    begin
      n = 0;
      while (n < 24) begin
        @(posedge clk);
        if ((u_dut17.r_current_state == 8'h01) && !s17_dly_vld && !s17_addr_vld) n = n + 1;
        else n = 0;
      end
    end
  endtask

  task launch17;
    begin
      q17_lo = 0; q17_hi = NB;
      s17_base = 7'd0; s17_amount = NB[7:0];
      build_exp17;
      out17_cnt = 0;
      @(posedge clk);
      s17_rdi_start = 1'b1;
      @(posedge clk);
      s17_rdi_start = 1'b0;
      wait_idle17;
      if (out17_cnt != exp17_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ17 输出词数 %0d != 期望 %0d", $time, out17_cnt, exp17_cnt);
      end
    end
  endtask

  task wait_idle20;
    integer n;
    begin
      n = 0;
      while (n < 24) begin
        @(posedge clk);
        if ((u_dut20.r_current_state == 8'h01) && !s20_dly_vld && !s20_addr_vld) n = n + 1;
        else n = 0;
      end
    end
  endtask

  task launch20;
    begin
      q20_lo = 0; q20_hi = NB;
      s20_base = 7'd0; s20_amount = NB[7:0];
      build_exp20;
      out20_cnt = 0;
      @(posedge clk);
      s20_rdi_start = 1'b1;
      @(posedge clk);
      s20_rdi_start = 1'b0;
      wait_idle20;
      if (out20_cnt != exp20_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ20 输出词数 %0d != 期望 %0d", $time, out20_cnt, exp20_cnt);
      end
    end
  endtask

  task wait_idle24;
    integer n;
    begin
      n = 0;
      while (n < 24) begin
        @(posedge clk);
        if ((u_dut24.r_current_state == 8'h01) && !s24_dly_vld && !s24_addr_vld) n = n + 1;
        else n = 0;
      end
    end
  endtask

  task launch24;
    begin
      q24_lo = 0; q24_hi = NB;
      s24_base = 7'd0; s24_amount = NB[7:0];
      build_exp24;
      out24_cnt = 0;
      @(posedge clk);
      s24_rdi_start = 1'b1;
      @(posedge clk);
      s24_rdi_start = 1'b0;
      wait_idle24;
      if (out24_cnt != exp24_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ24 输出词数 %0d != 期望 %0d", $time, out24_cnt, exp24_cnt);
      end
    end
  endtask

  task wait_idle26;
    integer n;
    begin
      n = 0;
      while (n < 24) begin
        @(posedge clk);
        if ((u_dut26.r_current_state == 8'h01) && !s26_dly_vld && !s26_addr_vld) n = n + 1;
        else n = 0;
      end
    end
  endtask

  task launch26;
    begin
      q26_lo = 0; q26_hi = NB;
      s26_base = 7'd0; s26_amount = NB[7:0];
      build_exp26;
      out26_cnt = 0;
      @(posedge clk);
      s26_rdi_start = 1'b1;
      @(posedge clk);
      s26_rdi_start = 1'b0;
      wait_idle26;
      if (out26_cnt != exp26_cnt) begin
        errors = errors + 1;
        $display("[%0t] ERR K/IQ26 输出词数 %0d != 期望 %0d", $time, out26_cnt, exp26_cnt);
      end
    end
  endtask

  task launch_all(input [15:0] patch, input acc_mode);
    begin
      f2_bank_patch = patch;
      f2_acc_mode   = acc_mode;
      launch17; launch20; launch24; launch26;
    end
  endtask

  //=======================================================================
  // 主测试
  //=======================================================================
  integer i;
  integer cyc = 0;

  initial begin
    forever begin
      @(posedge clk); cyc = cyc + 1;
      if (cyc > 60000) begin $display("[%0t] TIMEOUT", $time); $finish; end
    end
  end

  initial begin
    for (i = 0; i < 128; i = i + 1) begin
      q17[i] = 58'd0;  q20[i] = 74'd0;
      q24[i] = 100'd0; q26[i] = 106'd0;
    end
    // 拍字构造：VLD@top + 全 0 中段 + code（LOOPS/INC/EMBED 全 0 → 每拍 1 词）
    for (i = 0; i < NB; i = i + 1) begin
      q17[i] = {1'b1, {40{1'b0}}, {ur_up[i][4:0],  ur_word[i], ur_bank[i], ur_bit0[i]}};
      q20[i] = {1'b1, {40{1'b0}}, {ur_up[i][20:0], ur_word[i], ur_bank[i], ur_bit0[i]}};
      q24[i] = {1'b1, {49{1'b0}}, {su_up[i][33:0], su_addr[i], su_bit0[i]}};
      q26[i] = {1'b1, {49{1'b0}}, {su_up[i][39:0], su_addr[i], su_bit0[i]}};
    end
    q17_lo = 0; q17_hi = 0; q20_lo = 0; q20_hi = 0;
    q24_lo = 0; q24_hi = 0; q26_lo = 0; q26_hi = 0;

    rst_n = 1'b0;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);

    $display("K0: STRIDE=0 恒等（mode0 + mode1）");
    launch_all(16'd0, 1'b0);
    launch_all(16'd0, 1'b1);

    $display("K1: mode0 STRIDE=512B（{1,4,5} 补 / 其余原样）");
    launch_all(16'd0200, 1'b0);

    $display("K2: mode1 STRIDE=512B（{1,4,5,6,7} 补 / {0,2,3} 原样）");
    launch_all(16'd0200, 1'b1);

    $display("K3: mode1 STRIDE=1024B（补丁积翻倍，[11:4] 切片判别）");
    launch_all(16'd0400, 1'b1);

    $display("K4: mode0 STRIDE=1536B（非二次步进）");
    launch_all(16'd0600, 1'b0);

    if (errors == 0) $display("TB_PASS: Gate K 全部通过（4 lane × 6 launch 逐词位级）");
    else             $display("TB_FAIL: errors=%0d", errors);
    $finish;
  end

endmodule
