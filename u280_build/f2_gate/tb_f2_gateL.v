//=========================================================================
// F2 Gate L: 板级可见 CSR 通路门（bit#8——host §7.2 教训答复）
//-------------------------------------------------------------------------
// 背景：bit#7 的 0x110/0x114 译码误接 we[2]/we[3]，host 自然 lane 写（wstrb
// 字节 0-3 / 4-7 → dispatcher 出 we[0]/we[1]）全被丢；Gate B 单元 TB 用了
// 同样的错 lane → 单元级自证盲区。本门 = 全真通路（无 TB 桩）：
//
//   TB AXI4 主模型 → smi_axi_wrapper（真，含 DW_axi_gs）
//                  → smi_axi_dispatcher（真，wstrb→per-lane we 在此发生）
//                  → smi_ctrl_regs（真，0x110/0x114 新译码在此）
//   读回走 smi_top:282-298 的采样逻辑（逐字复制：csr_axi_read/gif_rvld/
//   cfg_rdata 寄存），wrapper 经 rd_data_hold 回 AXI R 通道。
//
// 覆盖面（host §8 判据表的板级项）：
//   L0 复位默认：AXI 读 0x0F0=1 / 0x0F4=0 / 0x108=0 / 0x110=0 / 0x114=0
//   L1 host 判据：写 0x110=512 → AXI 读回 512；写 0x114=1 → 读回 1
//      （含非 2 幂值 513 → 513）
//   L2 既有段同通路回归：0x0F0=5 / 0x0F4=0x10000 / 0x0E0=0x12345678 /
//      0x108=1（host §2 对照表原值）
//   L3 reset_smi（0x000=2 cfg_rst）：两新 CSR 清 0，0x0F0 回 1，KEEP 豁免
//   L5 负 lane：0x110 经 lane2 wstrb / 0x114 经 lane3 wstrb → 必须不写
//      （证明承载修复的就是 lane=addr[3:2] 约定本身）
//   L4 补丁积真通路：全 CSR 经 AXI 编程（512/1/LOOP=3/keep/iq_en/cfg_en/
//      START），launch 机器跑 3 迭代，f2_bank_patch 逐界 0/512/1024，
//      新 launch 出队清零，acc_mode 透传
//
// 驱动形态（板级忠实，教训记录）：
//   写 = 4 拍 64B 对齐 INCR 突发（XDMA 512b→4×128b 升宽），仅含目标字的
//   拍带 wstrb（v16 §25 降宽填充拍形态）；W 每拍数据在 NEGEDGE 驱动。
//   ⚠️ 若在 posedge 沿口用 blocking 换 W 数据，会与 DW_axi_gs 内部 mem
//   NBA 采样同沿竞争（VCS 排 TB blocking 在前）→ 每拍 push 捕下一拍的
//   数据 → addr/data 错位一拍；此前记录的"推挤依赖/双写重发"假象均系此
//   TB 竞争，板级（真实 host 数据采样沿前已稳定）无此现象。
//
// 残留仿真假象 ×2（TB 侧绕开，RTL 不动）：
//   (a) ctrl_regs csr_word_at automatic 函数敏感表不含内部寄存器（v16
//       既有，netlist/板正确，Gate B 同款）——读前切地址强制重求值；
//   (b) 单拍 AR 下幻影 R 拍——读后静默 16 拍排干。
//=========================================================================
`timescale 1ns/1ps

module tb_f2_gateL;

  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n;

  integer errors = 0;

  // =====================================================================
  // TB AXI4 主模型（单拍事务，16B beat，arsize/awsize=4）
  //   写：字放 lane，wstrb = 0xF << 4*lane（host 自然 lane = addr[3:2]）
  //   读：全 16B 读，按 addr[3:2] 取自然 lane 字 —— 与 host 读回一致
  // =====================================================================
  reg  [31:0]  awaddr_r = 0,  araddr_r = 0;
  reg  [7:0]   awlen_r = 0,   arlen_r = 0;
  reg  [2:0]   awsize_r = 3'b100, arsize_r = 3'b100;
  reg  [1:0]   awburst_r = 2'b01, arburst_r = 2'b01;  // INCR
  reg  [11:0]  awid_r = 0,   arid_r = 0;
  reg          awvalid_r = 0, arvalid_r = 0;
  reg  [127:0] wdata_r = 0;
  reg  [15:0]  wstrb_r = 0;
  reg          wlast_r = 1, wvalid_r = 0;
  reg          bready_r = 1, rready_r = 1;
  wire         awready, wready, bvalid;
  wire [11:0]  bid; wire [1:0] bresp;
  wire         arready, rvalid, rlast;
  wire [11:0]  rid; wire [127:0] rdata; wire [1:0] rresp;

  integer t;
  integer bi;

  // 板级忠实写形态：4 拍 64B 对齐突发（XDMA 512b→4×128b 升宽），只有含目
  // 标字的拍带 wstrb，其余拍 wstrb=0（v16 §25 fix 的"降宽填充拍"形态）。
  // 单拍写会让 DW 模型把选通命令隔拍呈现两次，空闲拍重置 freshness 跟踪
  // 器 → 同一 CSR 双写：幂等寄存器无害，但 START 队列会双入队（板级无此
  // 形态：多拍突发每拍恰好呈现一次，地址各异各 fire 一次）。
  task axi_wr32(input [31:0] addr, input integer lane, input [31:0] data);
    reg [31:0] base;
    integer beat_hit;
    begin
      base    = {addr[31:6], 6'b0};      // 64B 对齐底（26+6=32b，勿写 26'd0 会截断）
      beat_hit = addr[5:4];
      // AW 通道（len=3）—— 先握手 AW，静默 2 拍再推 W：DW 的 W 入队门
      // (sm_high_pwr) 在 AW 未接受时是低的，AW+W 同拍发起会丢首拍 W 数据
      // （板级 host SGDMA 地址先行，无此形态）
      awaddr_r = base; awlen_r = 8'd3; awsize_r = 3'b100;
      awburst_r = 2'b01; awid_r = 12'd0; awvalid_r = 1;
      t = 0;
      while (awready !== 1'b1 && t < 1000) begin @(posedge clk); t = t + 1; end
      if (awready !== 1'b1) begin
        errors = errors + 1; $display("[%0t] ERR axi_wr32 AW 握手超时 @%h", $time, addr);
      end
      @(posedge clk); awvalid_r = 0;
      repeat (2) @(posedge clk);
      // W 通道：4 拍，目标拍带数据/strobe。
      // 每拍数据在 NEGEDGE 驱动（板级忠实：真实 host 数据在采样沿前已稳定；
      // 若在 posedge 沿口用 blocking 换数，会与 DW 内部 mem NBA 采样竞争——
      // VCS 排 TB 的 blocking 在前，导致每拍 push 捕获下一拍的数据（addr/data
      // 错位一拍的真根源，含此前观察到的"推挤依赖"假象）。
      @(negedge clk);
      wvalid_r = 1;
      wdata_r = 128'd0;
      if (0 == beat_hit) wdata_r[lane*32 +: 32] = data;
      wstrb_r = (0 == beat_hit) ? (16'h000F << (4*lane)) : 16'd0;
      wlast_r = 1'b0;
      for (bi = 1; bi < 4; bi = bi + 1) begin
        @(posedge clk);                     // 上一拍在此沿握手/入栈
        if (wready !== 1'b1) begin
          errors = errors + 1; $display("[%0t] ERR axi_wr32 W 握手超时 @%h", $time, addr);
        end
        @(negedge clk);                     // 半拍后换本拍数据（零竞争）
        wdata_r = 128'd0;
        if (bi == beat_hit) wdata_r[lane*32 +: 32] = data;
        wstrb_r = (bi == beat_hit) ? (16'h000F << (4*lane)) : 16'd0;
        wlast_r = (bi == 3);
      end
      @(posedge clk);                       // 末拍握手沿
      if (wready !== 1'b1) begin
        errors = errors + 1; $display("[%0t] ERR axi_wr32 W 末拍握手超时 @%h", $time, addr);
      end
      @(negedge clk); wvalid_r = 0; wstrb_r = 0; wlast_r = 1'b0;
      // B 响应（bready 恒 1）
      t = 0;
      while (bvalid !== 1'b1 && t < 2000) begin @(posedge clk); t = t + 1; end
      if (bvalid !== 1'b1) begin
        errors = errors + 1; $display("[%0t] ERR axi_wr32 B 超时 @%h", $time, addr);
      end else if (bresp !== 2'b00) begin
        errors = errors + 1; $display("[%0t] ERR axi_wr32 B bresp=%b @%h", $time, bresp, addr);
      end
      @(posedge clk);
    end
  endtask

  reg [31:0] rd_word;
  task axi_rd32(input [31:0] addr);
    begin
      araddr_r = addr; arlen_r = 8'd0; arsize_r = 3'b100;
      arburst_r = 2'b01; arid_r = 12'd0; arvalid_r = 1;
      t = 0;
      while (arready !== 1'b1 && t < 1000) begin @(posedge clk); t = t + 1; end
      if (arready !== 1'b1) begin
        errors = errors + 1; $display("[%0t] ERR axi_rd32 AR 握手超时 @%h", $time, addr);
      end
      @(posedge clk); arvalid_r = 0;
      // R 响应（rready 恒 1；rvalid 观测点即采样点——rdata 稳定到握手沿）
      t = 0;
      while (rvalid !== 1'b1 && t < 2000) begin @(posedge clk); t = t + 1; end
      if (rvalid !== 1'b1) begin
        errors = errors + 1; $display("[%0t] ERR axi_rd32 R 超时 @%h", $time, addr);
        rd_word = 32'hXXXX_XXXX;
      end else begin
        rd_word = rdata[addr[3:2]*32 +: 32];   // host 自然 lane 读回
        $display("[RDBG] @%0t addr=%h rd_word=%h", $time, addr, rd_word);
        if (rresp !== 2'b00) begin
          errors = errors + 1; $display("[%0t] ERR axi_rd32 rresp=%b @%h", $time, rresp, addr);
        end
      end
      @(posedge clk);
    end
  endtask

  // 响应流排干：单拍 AR 下 DW_axi_gs 把同一 gif 命令呈现两次 → 每 AR 多出
  // 一个幻影 R 拍（rready 恒 1 自动排走）。读与读之间静默若干拍，防止下一
  // 次读把幻影拍当数据收（纯仿真模型行为，板级 host 多拍读无此现象）。
  task drain_resp;
    integer k;
    begin
      for (k = 0; k < 16; k = k + 1) @(posedge clk);
      if (rvalid !== 1'b0) begin
        errors = errors + 1;
        $display("[%0t] ERR drain_resp 16 拍后 rvalid 仍高（幻影拍未排尽）", $time);
      end
    end
  endtask

  // 板级可见判据主体（host §7.2 原话）：写 X 读回 X。
  // 读前先读 0x7F0 切地址——ctrl_regs 的 csr_word_at 是 automatic 函数，
  // VCS 敏感表不含其内部寄存器（v16 既有假象，netlist/板级正确，Gate B
  // 同款绕法）：切地址再切回强制以当前寄存器值重求值，读回即新鲜。
  task chk_axi(input [31:0] addr, input [31:0] exp, input [127:0] msg);
    begin
      axi_rd32(32'h7F0);      // 地址切换 → 强制重求值（不校验返回值）
      drain_resp;
      axi_rd32(addr);         // 真读
      drain_resp;
      if (rd_word !== exp) begin
        errors = errors + 1;
        $display("[%0t] ERR %s @%h got=%h exp=%h", $time, msg, addr, rd_word, exp);
      end
    end
  endtask

  // =====================================================================
  // DUT 级联（全真）：wrapper → dispatcher → ctrl_regs + smi_top 读回采样
  // =====================================================================
  // --- wrapper 输出的 gif 请求 ---
  wire        gif_valid, gif_write;
  wire [31:0] gif_addr;
  wire [127:0] gif_wdata;
  wire [15:0] gif_wstrb;
  wire        gif_ready;

  // --- smi_top:282-298 读回采样逻辑的信号（先声明，wrapper 端口用）---
  wire csr_axi_read = gif_valid && !gif_write && (gif_addr < 32'h0000_1000);
  reg  gif_rvld;
  reg  [127:0] cfg_rdata;
  wire [127:0] ctrl_cfg_rdata;

  smi_axi_wrapper #(.ADDR_WIDTH(32), .DATA_WIDTH(128)) u_wrap (
    .clk(clk), .rst_n(rst_n),
    .awaddr(awaddr_r), .awlen(awlen_r), .awsize(awsize_r), .awburst(awburst_r),
    .awlock(2'b00), .awcache(4'd0), .awprot(3'd0), .awid(awid_r),
    .awvalid(awvalid_r), .awready(awready),
    .wdata(wdata_r), .wstrb(wstrb_r), .wlast(wlast_r), .wvalid(wvalid_r), .wready(wready),
    .bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready_r),
    .araddr(araddr_r), .arlen(arlen_r), .arsize(arsize_r), .arburst(arburst_r),
    .arlock(2'b00), .arcache(4'd0), .arprot(3'd0), .arid(arid_r),
    .arvalid(arvalid_r), .arready(arready),
    .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready_r),
    .gif_valid(gif_valid), .gif_addr(gif_addr), .gif_write(gif_write),
    .gif_wdata(gif_wdata), .gif_wstrb(gif_wstrb), .gif_ready(gif_ready),
    .gif_rvld(gif_rvld), .gif_rdata(cfg_rdata)
  );

  // --- dispatcher（真；wstrb→per-lane we 就发生在这一层）---
  wire [3:0]  cfg_reg_we;
  wire [11:0] cfg_reg_addr;
  wire [127:0] cfg_wdata;
  wire axi_addr_clr;

  // smi_top 的 smi_rst_n 语义（cfg_rst 16 拍扩展）逐字复制
  wire        cfg_rst_pulse;
  reg  [15:0] cfg_rst_ext_sr;
  wire        cfg_rst_ext;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) cfg_rst_ext_sr <= 16'd0;
    else        cfg_rst_ext_sr <= {cfg_rst_ext_sr[14:0], cfg_rst_pulse};
  end
  assign cfg_rst_ext = |cfg_rst_ext_sr;
  wire smi_rst_n = rst_n & ~cfg_rst_ext;

  smi_axi_dispatcher #(
    .DATA_WIDTH(128),
    .IQ_WRI_ADDR_WIDTH(9)
  ) u_disp (
    .clk(clk), .rst_n(smi_rst_n), .axi_addr_clr(axi_addr_clr),
    .gif_valid(gif_valid), .gif_addr(gif_addr), .gif_wdata(gif_wdata),
    .gif_wstrb(gif_wstrb), .gif_write(gif_write), .gif_ready(gif_ready),
    .cfg_reg_we(cfg_reg_we), .cfg_reg_addr(cfg_reg_addr), .cfg_wdata(cfg_wdata),
    .iq_wri_vld(), .iq_wri_addr(), .iq_wri_data_all(),   // IQ 空间本 TB 不访问
    .dbg_sid_beat_cnt(), .dbg_q_addr_cnt()
  );

  // --- ctrl_regs（真；0x110/0x114 新译码层）---
  reg  [93:0] rdi_done_bus = 94'd0;
  reg  [93:0] rdi_drain_bus = 94'd0;
  wire [187:0] rdi_iqeid_bus;
  assign rdi_iqeid_bus = 188'd0;   // 恒 sid=0

  wire        cfg_en, rdi_start, intr_out, smc_id_valid;
  wire [127:0] iq_en_bus, rdi_active_en;
  wire [1:0]  rdi_iqsid;
  wire [4:0]  smc_id_out;
  wire [93:0]  iq_keep_bus;
  wire [39:0] f2_patch_b, f2_patch_zp, f2_patch_scale, f2_patch_store;
  wire        f2_phase_mode;
  wire [15:0] f2_bank_patch;
  wire        f2_acc_mode;

  smi_ctrl_regs #(
    .PARAM_SMC_NUM(4), .PARAM_SMI_IQ_CNT(94),
    .PARAM_RTL_VERSION(32'h0004_2200)
  ) u_regs (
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
    .axi_addr_clr(axi_addr_clr), .cfg_rdata(ctrl_cfg_rdata), .iq_keep_bus(iq_keep_bus),
    .f2_patch_b(f2_patch_b), .f2_patch_zp(f2_patch_zp),
    .f2_patch_scale(f2_patch_scale), .f2_patch_store(f2_patch_store),
    .f2_phase_mode(f2_phase_mode),
    .f2_bank_patch(f2_bank_patch), .f2_acc_mode(f2_acc_mode)
  );

  // --- smi_top:282-298 读回采样逻辑逐字复制 ---
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      gif_rvld <= 1'b0;
      cfg_rdata <= 128'd0;
    end else if (csr_axi_read) begin
      gif_rvld <= 1'b1;
      cfg_rdata <= ctrl_cfg_rdata;
    end else begin
      gif_rvld <= 1'b0;
      cfg_rdata <= 128'd0;
    end
  end

  // =====================================================================
  // launch 机器（与 Gate B 同款；iter_done/drain/wait_refire）
  // =====================================================================
  integer n_start = 0;
  always @(posedge clk) if (rst_n && rdi_start) n_start = n_start + 1;

  localparam [31:0] EN4 = 32'h0F00_0000;    // bit24-27 激活面

  task pulse_done(input integer lane);
    begin
      @(posedge clk);
      rdi_done_bus[lane] = 1'b1;
      @(posedge clk);
      rdi_done_bus[lane] = 1'b0;
    end
  endtask

  task iter_done;
    begin
      pulse_done(24); repeat (3) @(posedge clk);
      pulse_done(25); repeat (3) @(posedge clk);
      pulse_done(26); repeat (3) @(posedge clk);
      pulse_done(27); repeat (3) @(posedge clk);
    end
  endtask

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

  task wait_refire(input integer nlim);
    integer k;
    begin
      k = 0;
      while (rdi_start !== 1'b1 && k < nlim) begin
        @(posedge clk); k = k + 1;
      end
      if (rdi_start !== 1'b1) begin
        errors = errors + 1;
        $display("[%0t] ERR wait_refire 超时 %0d 拍无重发", $time, nlim);
      end
      @(posedge clk);
    end
  endtask

  // AXI 单字写便捷封装：默认自然 lane（= addr[3:2]，host 语义）。
  // 写后静默排干（幻影 R 拍排出 + 命令收尾）。
  task host_wr32(input [31:0] addr, input [31:0] data);
    begin
      axi_wr32(addr, addr[3:2], data);
      drain_resp;
    end
  endtask

  // =====================================================================
  integer i;
  reg [31:0] v;

  initial begin
    rst_n = 1'b0;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (5) @(posedge clk);

    // ============== L0 复位默认（全 AXI 读回）==============
    $display("L0: 复位默认");
    chk_axi(32'h0F0, 32'h0000_0001, "L0 LOOP 默认 1");
    chk_axi(32'h0F4, 32'h0,          "L0 STRIDE_B 默认 0");
    chk_axi(32'h108, 32'h0,          "L0 PHASE 默认 0");
    chk_axi(32'h110, 32'h0,          "L0 BANK_STRIDE 默认 0");
    chk_axi(32'h114, 32'h0,          "L0 ACC_MODE 默认 0");
    chk_axi(32'h080, 32'h0004_2200,  "L0 RTL_VERSION");
    if (f2_bank_patch !== 16'd0 || f2_acc_mode !== 1'b0) begin
      errors = errors + 1; $display("[%0t] ERR L0 bank 补丁/模式输出非零", $time);
    end

    // ============== L1 host 判据：写 0x110=512 读回 512 ==============
    $display("L1: host 板级判据（写 X 读回 X）");
    host_wr32(32'h110, 32'd512);
    chk_axi(32'h110, 32'd512, "L1 0x110 写 512 读回 512");
    host_wr32(32'h114, 32'd1);
    chk_axi(32'h114, 32'd1,  "L1 0x114 写 1 读回 1");
    host_wr32(32'h110, 32'd513);           // 非 2 幂值（host 扫描用过 513）
    chk_axi(32'h110, 32'd513, "L1 0x110 写 513 读回 513");
    if (f2_acc_mode !== 1'b1) begin
      errors = errors + 1; $display("[%0t] ERR L1 acc_mode 透传 0", $time);
    end

    // ============== L2 既有段同通路回归（host §2 对照表原值）==============
    $display("L2: 既有段同通路回归");
    host_wr32(32'h0F0, 32'd5);
    chk_axi(32'h0F0, 32'd5, "L2 LOOP=5");
    host_wr32(32'h0F4, 32'h0001_0000);
    chk_axi(32'h0F4, 32'h0001_0000, "L2 STRIDE_B=0x10000");
    host_wr32(32'h0E0, 32'h1234_5678);
    chk_axi(32'h0E0, 32'h1234_5678, "L2 KEEP[0]");
    host_wr32(32'h108, 32'd1);
    chk_axi(32'h108, 32'd1, "L2 PHASE=1");
    host_wr32(32'h108, 32'd0);              // 还原
    chk_axi(32'h108, 32'd0, "L2 PHASE 回 0");

    // ============== L5 负 lane：错 lane wstrb 必须不写 ==============
    $display("L5: 负 lane（bit#7 失效形态）");
    host_wr32(32'h110, 32'd512);
    axi_wr32(32'h110, 2, 32'hDEAD_BEEF);    // 0x110 经 lane2（bit#7 的错接 lane）
    chk_axi(32'h110, 32'd512, "L5 0x110 lane2 写必须被丢弃");
    axi_wr32(32'h114, 3, 32'hCAFEBABE);     // 0x114 经 lane3
    chk_axi(32'h114, 32'd1,  "L5 0x114 lane3 写必须被丢弃");

    // ============== L3 reset_smi：两新 CSR 清 0 ==============
    $display("L3: reset_smi 清默认");
    host_wr32(32'h0E0, EN4);                // keep bit24-27（豁免检查用）
    host_wr32(32'h000, 32'h0000_0002);      // cfg_rst
    repeat (40) @(posedge clk);              // cfg_rst_ext 16 拍 + 余量
    chk_axi(32'h110, 32'd0, "L3 0x110 清 0");
    chk_axi(32'h114, 32'd0, "L3 0x114 清 0");
    chk_axi(32'h0F0, 32'd1, "L3 LOOP 回 1");
    chk_axi(32'h0F4, 32'd0, "L3 STRIDE_B 清 0");
    chk_axi(32'h0E0, EN4,  "L3 KEEP 豁免存活");
    if (f2_acc_mode !== 1'b0) begin
      errors = errors + 1; $display("[%0t] ERR L3 acc_mode 未清", $time);
    end

    // ============== L4 补丁积真通路（全 CSR 经 AXI 编程）==============
    $display("L4: 补丁积 0/512/1024 真通路");
    host_wr32(32'h110, 32'd512);             // BANK_STRIDE=512B
    host_wr32(32'h114, 32'd1);               // ACC_MODE=1
    host_wr32(32'h0F0, 32'd3);               // LOOP=3
    host_wr32(32'h0E0, EN4);                 // keep bit24-27
    host_wr32(32'h000, 32'h0000_0001);       // cfg_en
    host_wr32(32'h010, EN4);                 // iq_en bit24-27
    drain_up;
    n_start = 0;
    host_wr32(32'h020, 32'h0000_0001);       // START sid0
    repeat (2) @(posedge clk);
    if (n_start !== 1) begin
      errors = errors + 1; $display("[%0t] ERR L4 首发 rdi_start=%0d != 1", $time, n_start);
    end
    if (f2_bank_patch !== 16'd0) begin
      errors = errors + 1; $display("[%0t] ERR L4 迭代0 补丁 %0d != 0", $time, f2_bank_patch);
    end
    if (f2_acc_mode !== 1'b1) begin
      errors = errors + 1; $display("[%0t] ERR L4 acc_mode 透传 0", $time);
    end

    iter_done;                              // 迭代 0 完成 → 排空重发
    wait_refire(600);
    if (n_start !== 2) begin
      errors = errors + 1; $display("[%0t] ERR L4 迭代1 rdi_start=%0d != 2", $time, n_start);
    end
    if (f2_bank_patch !== 16'd512) begin
      errors = errors + 1; $display("[%0t] ERR L4 迭代1 bank 补丁 %0d != 512", $time, f2_bank_patch);
    end

    iter_done;                              // 迭代 1 完成
    wait_refire(600);
    if (n_start !== 3) begin
      errors = errors + 1; $display("[%0t] ERR L4 迭代2 rdi_start=%0d != 3", $time, n_start);
    end
    if (f2_bank_patch !== 16'd1024) begin
      errors = errors + 1; $display("[%0t] ERR L4 迭代2 bank 补丁 %0d != 1024", $time, f2_bank_patch);
    end

    iter_done;                              // 迭代 2 完成 → 末遍 DONE
    repeat (2) @(posedge clk);
    $display("[PROBE] @%0t done=%b iter=%0d busy=%b more=%b wait=%b start_cnt=%0d",
             $time, u_regs.smi_iq_done_r, u_regs.f2_iter_r, u_regs.glue_busy,
             u_regs.w_f2_loop_more, u_regs.f2_drain_wait_r, u_regs.start_cnt);
    chk_axi(32'h024, 32'h0000_0001, "L4 末遍 DONE=1");
    // 新 launch 出队清零
    n_start = 0;
    host_wr32(32'h020, 32'h0000_0001);
    repeat (2) @(posedge clk);
    if (f2_bank_patch !== 16'd0) begin
      errors = errors + 1; $display("[%0t] ERR L4 新 launch 补丁未清零 %0d", $time, f2_bank_patch);
    end
    iter_done;                              // loop=3 → 收尾不留悬挂
    drain_up;
    wait_refire(600);
    iter_done;
    wait_refire(600);
    iter_done;
    repeat (2) @(posedge clk);
    chk_axi(32'h024, 32'h0000_0001, "L4 收尾 DONE=1");
    chk_axi(32'h104, 32'h0000_0002, "L4 STATUS iter=2 busy=0 more=0");

    if (errors == 0) $display("TB_PASS: Gate L 全部通过（真通路 CSR 写读回 + 负 lane + 补丁积）");
    else             $display("TB_FAIL: errors=%0d", errors);
    $finish;
  end

  // 看门狗
  integer cyc = 0;
  initial begin
    forever begin
      @(posedge clk); cyc = cyc + 1;
      if (cyc > 80000) begin $display("[%0t] TIMEOUT", $time); $finish; end
    end
  end

endmodule
