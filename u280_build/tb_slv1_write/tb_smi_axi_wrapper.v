`timescale 1ns/1ps
// ============================================================================
// tb_smi_axi_wrapper — SLV1 写通路挂死根因复现/验证 TB (2026-10-30)
//
// 板级签名:
//   exp2: 读 ✓ 后 4B CSR 写 @0x010 → 写无 B 超时,随后全窗死
//   exp4: 16B IQ 写 @0x1000 → B OK,随后读挂死; 只有 JTAG 重烧可恢复
//
// 机理 (DW_axi_gs 源码实证):
//   DW_axi_gs 的 GIF 写响应是 per-COMMAND (fifo_bid 深度=1, 每 wr_resp pop 一次,
//   BVALID 每命令一次); 读响应是 per-BEAT (rd_resp_ctr 计到 frlen)。
//   被测 wrapper 若按"每拍 accept 计一个响应", 多 beat 写突发(XDMA H2C 512b→128b
//   降宽后任何写都是 4 beat)会产生 4 个 wr_resp → fifo_bid 下溢 + 3 个幻影写响应
//   占满 fifo_resp(深度1) → 后续读永远阻塞 → 桥永久死。
//
// TB 策略: 模拟板上 bready 策略 = 只在有 outstanding 写时接受 B (同 Xilinx DWC)。
//   旧 RTL: P3 应抓到幻影 B / P4 读挂死 (复现板签名); 新 RTL: 全过。
// ============================================================================
module tb_smi_axi_wrapper;

  localparam AW = 32;
  localparam DW = 128;

  reg clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;

  // ---------------- AXI ----------------
  reg  [AW-1:0]   awaddr;  reg [7:0] awlen;  reg [2:0] awsize; reg [1:0] awburst;
  reg              awvalid; wire       awready;
  reg  [DW-1:0]   wdata;   reg [DW/8-1:0] wstrb; reg wlast; reg wvalid; wire wready;
  wire [11:0]     bid;     wire [1:0] bresp;  wire bvalid;  reg bready;
  reg  [AW-1:0]   araddr;  reg [7:0] arlen;  reg [2:0] arsize; reg [1:0] arburst;
  reg              arvalid; wire       arready;
  wire [11:0]     rid;     wire [DW-1:0] rdata; wire [1:0] rresp; wire rlast;
  wire             rvalid;  reg        rready;

  // ---------------- GIF ----------------
  wire             gif_valid; wire [AW-1:0] gif_addr; wire gif_write;
  wire [DW-1:0]   gif_wdata; wire [DW/8-1:0] gif_wstrb;
  reg              gif_ready;
  reg              gif_rvld;
  reg  [DW-1:0]   gif_rdata;

  smi_axi_wrapper #(.ADDR_WIDTH(AW), .DATA_WIDTH(DW)) dut (
    .clk(clk), .rst_n(rst_n),
    .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst),
    .awlock(2'b00), .awcache(4'h0), .awprot(3'b000), .awid(12'h001),
    .awvalid(awvalid), .awready(awready),
    .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
    .bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
    .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst),
    .arlock(2'b00), .arcache(4'h0), .arprot(3'b000), .arid(12'h002),
    .arvalid(arvalid), .arready(arready),
    .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
    .gif_valid(gif_valid), .gif_addr(gif_addr), .gif_write(gif_write),
    .gif_wdata(gif_wdata), .gif_wstrb(gif_wstrb),
    .gif_ready(gif_ready), .gif_rvld(gif_rvld), .gif_rdata(gif_rdata)
  );

  // ---------------- GIF 从机模型: 忠实复刻 smi_top ----------------
  // gif_ready 常 1 (dispatcher); CSR 读下一拍 gif_rvld + 数据, 否则两者清零
  // (与 smi_top L235-246 的 else 清零行为一致 —— 这是最严苛建模)
  function automatic [DW-1:0] mem_d(input [AW-1:0] a);
    mem_d = {4{(32'h4220_0000 + a)}};
  endfunction

  wire csr_rd = gif_valid && !gif_write && (gif_addr < 32'h0000_1000);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n)        begin gif_rvld <= 1'b0; gif_rdata <= {DW{1'b0}}; end
    else if (csr_rd)   begin gif_rvld <= 1'b1; gif_rdata <= mem_d(gif_addr); end
    else               begin gif_rvld <= 1'b0; gif_rdata <= {DW{1'b0}}; end
  end

  // ---------------- 计分板 ----------------
  integer b_cnt, r_cnt, spur_b, spur_r, data_err, rlast_err;
  integer wr_outst;               // outstanding 写命令数 (未收首个 B)
  reg     [AW-1:0] exp_raddr;     // 当前读突发下一拍期望地址
  reg     [7:0]    exp_rbeats;    // 当前读突发剩余拍数

  // bready 策略 = 模拟 Xilinx DWC: 仅在写 outstanding 时接受 B
  always @(*) bready = (wr_outst > 0);

  always @(posedge clk) begin
    if (rst_n) begin
      // B: bready=(wr_outst>0), 合法 B 必握手; bvalid 拉起但无人接受 = 幻影
      if (bvalid && bready) begin
        b_cnt    = b_cnt + 1;
        wr_outst = wr_outst - 1;
      end else if (bvalid) begin
        spur_b = spur_b + 1;   // 卡死的幻影 B (fifo_resp 被堵的板级签名)
      end
      if (rvalid && rready) begin
        if (exp_rbeats == 0) begin
          spur_r = spur_r + 1;  // 无 outstanding 读却完成了一次 R 握手
        end else begin
          r_cnt = r_cnt + 1;
          if (rdata !== mem_d(exp_raddr)) begin
            data_err = data_err + 1;
            $display("[TB_ERR] @%0t RDATA mismatch: got %h exp %h (addr %h)",
                     $time, rdata, mem_d(exp_raddr), exp_raddr);
          end
          if (rresp !== 2'b00) begin
            data_err = data_err + 1;
            $display("[TB_ERR] @%0t RRESP=%b not OKAY", $time, rresp);
          end
          if ((exp_rbeats == 1) && !rlast) begin
            rlast_err = rlast_err + 1;
            $display("[TB_ERR] @%0t missing RLAST on final beat (addr %h)", $time, exp_raddr);
          end
          if ((exp_rbeats > 1) && rlast) begin
            rlast_err = rlast_err + 1;
            $display("[TB_ERR] @%0t early RLAST (addr %h, beats left %0d)", $time, exp_raddr, exp_rbeats);
          end
          exp_raddr  = exp_raddr + 32'h10;
          exp_rbeats = exp_rbeats - 1;
        end
      end else if (rvalid && (exp_rbeats == 0)) begin
        spur_r = spur_r + 1;    // 无 outstanding 读的 R 拉起且未被接受
      end
    end
  end

  // ---------------- AXI 主设备 BFM ----------------
  // 注意: fifo_addr 深度=1, awready/arready 在接受命令后立即撤低 ——
  // 必须在 POSEDGE 判定握手, 且 AW/W 两通道并发驱动 (DW 收齐 AW 后还要等 W 数据)
  task axi_write(input [AW-1:0] addr, input [7:0] len, input [2:0] size,
                 input [DW/8-1:0] strb0);
    integer i;
    begin
      fork
        begin : aw_th
          @(negedge clk); awaddr = addr; awlen = len; awsize = size; awburst = 2'b01; awvalid = 1;
          do @(posedge clk); while (!awready);
          @(negedge clk); awvalid = 0;
          wr_outst = wr_outst + 1;
        end
        begin : w_th
          @(negedge clk);
          for (i = 0; i <= len; i = i + 1) begin
            wdata  = {4{(32'hDEAD_0000 + i)}};
            wstrb  = (i == 0) ? strb0 : {(DW/8){1'b0}};
            wlast  = (i == len); wvalid = 1;
            do @(posedge clk); while (!wready);
            @(negedge clk);
          end
          wvalid = 0; wlast = 0;
        end
      join
    end
  endtask

  task axi_read(input [AW-1:0] addr, input [7:0] len, input [2:0] size);
    begin
      @(negedge clk); araddr = addr; arlen = len; arsize = size; arburst = 2'b01; arvalid = 1;
      exp_raddr = addr; exp_rbeats = len + 1;
      do @(posedge clk); while (!arready);
      @(negedge clk); arvalid = 0;
    end
  endtask

  // 等待 B / R 完成, 带看门狗 (超时 = 板级挂死签名)
  task wait_b(input integer n, input integer to);
    integer t;
    begin
      t = 0;
      while ((b_cnt < n) && (t < to)) begin @(posedge clk); t = t + 1; end
      if (b_cnt < n) begin
        $display("[TB_FAIL] @%0t TIMEOUT waiting B (got %0d/%0d) — WRITE HUNG (board exp2 signature)", $time, b_cnt, n);
        $fatal(1);
      end
    end
  endtask

  task wait_r(input integer n, input integer to);
    integer t;
    begin
      t = 0;
      while ((r_cnt < n) && (t < to)) begin @(posedge clk); t = t + 1; end
      if (r_cnt < n) begin
        $display("[TB_FAIL] @%0t TIMEOUT waiting R (got %0d/%0d) — READ HUNG AFTER WRITE (board exp4 signature)", $time, r_cnt, n);
        $fatal(1);
      end
    end
  endtask

  task quiesce(input integer cyc);
    integer sb, sr, i;
    begin
      sb = spur_b; sr = spur_r;
      for (i = 0; i < cyc; i = i + 1) @(posedge clk);
      if ((spur_b != sb) || (spur_r != sr))
        $display("[TB_NOTE] @%0t quiesce window: +%0d spurious B, +%0d spurious R", $time, spur_b-sb, spur_r-sr);
    end
  endtask

  // ---------------- 测试序列 (镜像板级实验) ----------------
  initial begin
    awvalid=0; wvalid=0; wlast=0; arvalid=0; rready=0;
    awaddr=0; awlen=0; awsize=3'b010; awburst=1; araddr=0; arlen=0; arsize=3'b100; arburst=1;
    wdata=0; wstrb=0; gif_ready=1'b1;
    b_cnt=0; r_cnt=0; spur_b=0; spur_r=0; data_err=0; rlast_err=0; wr_outst=0;
    exp_raddr=0; exp_rbeats=0;

    repeat (20) @(posedge clk);
    rst_n = 1'b1;
    repeat (10) @(posedge clk);
    $display("[TB] ==== P1: single 32b write @0x010 (回归: 应得恰好1个B) ====");
    axi_write(32'h010, 8'd0, 3'b010, 16'h000F);
    wait_b(1, 500); quiesce(100);

    $display("[TB] ==== P2: single read @0x080 (回归) ====");
    rready = 1;
    axi_read(32'h080, 8'd0, 3'b100);
    wait_r(1, 500); quiesce(50);

    $display("[TB] ==== P3: 4-beat write burst @0x010 strb{F,0,0,0} (板 exp2: XDMA 4B H2C 经512->128降宽) ====");
    rready = 0;
    axi_write(32'h010, 8'd3, 3'b100, 16'h000F);
    wait_b(2, 500); quiesce(100);

    $display("[TB] ==== P4: 4-beat read burst @0x080 (写后读 — 板 exp2 随后读挂死点) ====");
    rready = 1;
    axi_read(32'h080, 8'd3, 3'b100);
    wait_r(5, 500); quiesce(50);

    $display("[TB] ==== P5: 4-beat write burst @0x1000 strb{FFFF,0,0,0} (板 exp4: 16B IQ 写) ====");
    rready = 0;
    axi_write(32'h1000, 8'd3, 3'b100, 16'hFFFF);
    wait_b(3, 500); quiesce(100);

    $display("[TB] ==== P6: single read @0x080 (板 exp4 随后读挂死点) ====");
    rready = 1;
    axi_read(32'h080, 8'd0, 3'b100);
    wait_r(6, 500); quiesce(50);

    $display("[TB] ==== P7: 4-beat read @0x080 with rready 2on/1off backpressure (bug#2 hazard) ====");
    fork
      begin : bp
        integer k;
        for (k = 0; k < 200; k = k + 1) begin
          @(negedge clk); rready = (k % 3 != 2);
        end
        rready = 1;
      end
      begin
        axi_read(32'h080, 8'd3, 3'b100);
        wait_r(10, 2000);
      end
    join
    quiesce(50);

    $display("[TB] ==== P7b: 8-beat read @0x040 with rready 1on/2off (mid-burst deferral stress) ====");
    fork
      begin : bp2
        integer k;
        for (k = 0; k < 300; k = k + 1) begin
          @(negedge clk); rready = (k % 3 == 0);
        end
        rready = 1;
      end
      begin
        axi_read(32'h040, 8'd7, 3'b100);
        wait_r(18, 3000);
      end
    join
    quiesce(50);

    $display("[TB] ==== P8: alternating single wr/rd x8 ====");
    begin : alt
      integer j;
      for (j = 0; j < 8; j = j + 1) begin
        rready = 0;
        axi_write(32'h01C, 8'd0, 3'b010, 16'h000F);
        wait_b(4 + j, 500);
        rready = 1;
        axi_read(32'h084, 8'd0, 3'b100);
        wait_r(19 + j, 500);
      end
    end
    quiesce(200);

    $display("[TB] ==================== SUMMARY ====================");
    $display("[TB] B handshakes = %0d (expect 11), R beats = %0d (expect 26)", b_cnt, r_cnt);
    $display("[TB] spurious_B = %0d, spurious_R = %0d, data_err = %0d, rlast_err = %0d", spur_b, spur_r, data_err, rlast_err);
    if ((b_cnt == 11) && (r_cnt == 26) && (spur_b == 0) && (spur_r == 0) && (data_err == 0) && (rlast_err == 0))
      $display("[TB_PASS] ALL CHECKS PASSED");
    else
      $display("[TB_FAIL] mismatches found");
    $finish;
  end

  // 全局看门狗
  initial begin
    #2000000;
    $display("[TB_FAIL] GLOBAL WATCHDOG — bridge wedged (board permanent-hang signature)");
    $fatal(1);
  end

  // 调试探针: 复位释放后每 50 拍打印握手/DW 内部状态
  initial begin : probe
    wait (rst_n === 1'b1);
    repeat (5) @(posedge clk);
    forever begin
      repeat (50) @(posedge clk);
      $display("[PROBE] @%0t awv=%b awr=%b wv=%b wr=%b bv=%b | gifv=%b gifw=%b sac=%b mr=%b cnt=%0d | asel=%b fsr=%b swv=%b swr=%b srv=%b srr=%b state=%b",
        $time, awvalid, awready, wvalid, wready, bvalid,
        gif_valid, gif_write, dut.saccept, dut.gif_mready, dut.pending_resp_cnt,
        dut.u_dw_axi_gs.req.aselect, dut.u_dw_axi_gs.req.faddr_src_rdy,
        dut.u_dw_axi_gs.req.start_wr_valid, dut.u_dw_axi_gs.resp.start_wr_ready,
        dut.u_dw_axi_gs.req.start_rd_valid, dut.u_dw_axi_gs.resp.start_rd_ready,
        dut.u_dw_axi_gs.sm.state);
    end
  end

endmodule
