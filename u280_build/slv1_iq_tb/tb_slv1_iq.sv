// tb_slv1_iq.sv — SLV1 IQ 直写通路单元仿真（BAD-A 排查）
// 复现 report §11 host pwrite 序列在 wrapper+dispatcher 上的行为：
//   CSR: 单拍写 CFG/IQ_EN/DONE_CLR/START
//   IQ : 34B @0x1000 = 32B(2 beats) + 2B(1 beat, wstrb=0x0003)（ILA v8-H 实测形态）
//        153B @0x1000 = 64B+64B+25B（三段 burst）
// 观察：gif beat 呈现形态、iq_wri_vld、iq_wri_addr、cfg_reg_we
`timescale 1ns/1ps
`include "smi_iq_cru_widths.vh"

module tb_slv1_iq;

localparam DATA_WIDTH = 128;

logic clk = 0;
logic rst_n = 0;
always #5 clk = ~clk;   // 100 MHz

// ---------------- AXI slave (host/XDMA side) ----------------
logic [11:0] awid = 0;
logic [31:0] awaddr = 0;
logic [7:0]  awlen = 0;
logic [2:0]  awsize = 0;
logic [1:0]  awburst = 1;
logic        awvalid = 0;
wire         awready;

logic [DATA_WIDTH-1:0]   wdata = 0;
logic [DATA_WIDTH/8-1:0] wstrb = 0;
logic                    wlast = 0;
logic                    wvalid = 0;
wire                     wready;

wire [11:0] bid;
wire [1:0]  bresp;
wire        bvalid;
logic       bready = 1;

logic [11:0] arid = 0;
logic [31:0] araddr = 0;
logic [7:0]  arlen = 0;
logic [2:0]  arsize = 0;
logic [1:0]  arburst = 1;
logic        arvalid = 0;
wire         arready;

wire [11:0] rid;
wire [DATA_WIDTH-1:0] rdata;
wire [1:0]  rresp;
wire        rlast;
wire        rvalid;
logic       rready = 1;

// ---------------- GIF (wrapper -> dispatcher) ----------------
wire                    gif_valid;
wire [31:0]             gif_addr;
wire                    gif_write;
wire [DATA_WIDTH-1:0]   gif_wdata;
wire [DATA_WIDTH/8-1:0] gif_wstrb;
wire                    gif_ready;

// ---------------- Dispatcher outputs ----------------
wire [3:0]   cfg_reg_we;   // §25 修复后: per-lane strobes
wire [11:0]  cfg_reg_addr;
wire [127:0] cfg_wdata;

// ---------------- ctrl_regs (§25 全链路验证) ----------------
wire         cfg_en;
wire         cfg_rst_pulse;
wire [127:0] iq_en_bus;
wire [127:0] rdi_active_en;
wire [1:0]   rdi_iqsid;
wire         rdi_start_csr;
wire         intr_out;
wire [4:0]   smc_id_out;
wire         smc_id_valid;
wire         axi_addr_clr_csr;
wire [127:0] cfg_rdata;

smi_ctrl_regs #(.PARAM_SMC_NUM(8), .PARAM_SMI_IQ_CNT(94)) u_ctrl (
    .clk(clk), .rst_n(rst_n),
    .cfg_reg_we(cfg_reg_we), .cfg_reg_addr(cfg_reg_addr), .cfg_wdata(cfg_wdata),
    .ir_err_in(1'b0),
    .rdi_done_bus({94{1'b0}}), .rdi_iqeid_bus({188{1'b0}}),
    .cfg_en(cfg_en), .cfg_rst_pulse(cfg_rst_pulse),
    .iq_en_bus(iq_en_bus), .rdi_active_en(rdi_active_en),
    .rdi_iqsid(rdi_iqsid), .rdi_start(rdi_start_csr),
    .intr_out(intr_out), .smc_id_out(smc_id_out), .smc_id_valid(smc_id_valid),
    .axi_addr_clr(axi_addr_clr_csr), .cfg_rdata(cfg_rdata)
);
wire [93:0] iq_wri_vld;
wire [94*9-1:0] iq_wri_addr;
localparam integer IQ_WRI_DATA_ALL_W = (
    `SMI_IQ_WIDTH_0+`SMI_IQ_WIDTH_1+`SMI_IQ_WIDTH_2+`SMI_IQ_WIDTH_3+`SMI_IQ_WIDTH_4+`SMI_IQ_WIDTH_5+`SMI_IQ_WIDTH_6+
    `SMI_IQ_WIDTH_7+`SMI_IQ_WIDTH_8+`SMI_IQ_WIDTH_9+`SMI_IQ_WIDTH_10+`SMI_IQ_WIDTH_11+`SMI_IQ_WIDTH_12+`SMI_IQ_WIDTH_13+
    `SMI_IQ_WIDTH_14+`SMI_IQ_WIDTH_15+`SMI_IQ_WIDTH_16+`SMI_IQ_WIDTH_17+`SMI_IQ_WIDTH_18+`SMI_IQ_WIDTH_19+`SMI_IQ_WIDTH_20+
    `SMI_IQ_WIDTH_21+`SMI_IQ_WIDTH_22+`SMI_IQ_WIDTH_23+`SMI_IQ_WIDTH_24+`SMI_IQ_WIDTH_25+`SMI_IQ_WIDTH_26+`SMI_IQ_WIDTH_27+
    (64*`SMI_IQ_WIDTH_RTOVR)+`SMI_IQ_WIDTH_92+`SMI_IQ_WIDTH_93
);
wire [IQ_WRI_DATA_ALL_W-1:0] iq_wri_data_all;

// ---------------- DUT ----------------
smi_axi_wrapper #(.DATA_WIDTH(DATA_WIDTH)) u_wrap (
    .clk(clk), .rst_n(rst_n),
    .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst),
    .awlock(2'b00), .awcache(4'b0), .awprot(3'b0), .awid(awid),
    .awvalid(awvalid), .awready(awready),
    .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
    .bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
    .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst),
    .arlock(2'b00), .arcache(4'b0), .arprot(3'b0), .arid(arid),
    .arvalid(arvalid), .arready(arready),
    .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
    .gif_valid(gif_valid), .gif_addr(gif_addr), .gif_write(gif_write),
    .gif_wdata(gif_wdata), .gif_wstrb(gif_wstrb), .gif_ready(gif_ready),
    .gif_rvld(1'b0), .gif_rdata({DATA_WIDTH{1'b0}})
);

smi_axi_dispatcher #(.DATA_WIDTH(DATA_WIDTH)) u_disp (
    .clk(clk), .rst_n(rst_n), .axi_addr_clr(1'b0),
    .gif_valid(gif_valid), .gif_addr(gif_addr), .gif_wdata(gif_wdata),
    .gif_wstrb(gif_wstrb), .gif_write(gif_write), .gif_ready(gif_ready),
    .cfg_reg_we(cfg_reg_we), .cfg_reg_addr(cfg_reg_addr), .cfg_wdata(cfg_wdata),
    .iq_wri_vld(iq_wri_vld), .iq_wri_addr(iq_wri_addr), .iq_wri_data_all(iq_wri_data_all)
);

// ---------------- TEST8 DUT: 真实 lsu_complete（§30 捕获A 早产 done 竞速） ----------------
logic       t8_dispatch = 0;
logic [1:0] t8_outst    = 0;
wire        t8_done;

smi_iq_lsu_complete u_lsu_t8 (
    .clk(clk), .rst_n(rst_n),
    .rdi_done_dispatch(t8_dispatch),
    .outstanding_inst_num(t8_outst),
    .rdi_done_out(t8_done)
);

integer cyc = 0;
always @(posedge clk) if (rst_n) cyc <= cyc + 1;
integer t8_done_cnt = 0;
integer t8_done_first_cyc = -1;
always @(posedge clk) if (rst_n && t8_done) begin
    t8_done_cnt <= t8_done_cnt + 1;
    if (t8_done_first_cyc < 0) t8_done_first_cyc <= cyc;
end

// ---------------- 监视 ----------------
always @(posedge clk) begin
    int s;
    if (rst_n && |iq_wri_vld) begin
        for (s = 0; s < 94; s = s + 1)
            if (iq_wri_vld[s])
                $display("[TB_MON] @%0t IQ_WRI_VLD slot=%0d wri_addr={plane%0d,row%0d}",
                         $time, s,
                         iq_wri_addr[s*9 +: 9] >> 7, iq_wri_addr[s*9 +: 9] & 9'h7F);
    end
    if (rst_n && |cfg_reg_we) begin
        for (int k = 0; k < 4; k++)
            if (cfg_reg_we[k])
                $display("[TB_MON] @%0t CSR_WE lane%0d reg=0x%03x data=0x%08x",
                         $time, k, {cfg_reg_addr[11:4], k[1:0], 2'b00}, cfg_wdata[k*32 +: 32]);
    end
end

// START 脉冲计数（TEST7b 幻影写检查用）
integer start_pulse_cnt = 0;
always @(posedge clk) if (rst_n && rdi_start_csr) start_pulse_cnt <= start_pulse_cnt + 1;
integer err_cnt = 0;

// 每拍 gif 状态（看 beat 呈现形态）
always @(posedge clk) begin
    if (rst_n && gif_valid)
        $display("[TB_GIF] @%0t VLD wr=%b addr=0x%08x wstrb=%04x wdata=%032x ready=%b",
                 $time, gif_write, gif_addr, gif_wstrb, gif_wdata, gif_ready);
end

// 取证：dispatcher 历史寄存器 + 关键槽位 commit 数据
localparam integer OFF_24 = 1462;             // sum(WIDTH_0..23)
localparam integer OFF_27 = 1820;             // +WIDTH_24/25/26 (100+152+106)
localparam integer OFF_68 = 1974 + 40*48;     // OFF_28 + (68-28)*WIDTH_RTOVR
localparam integer OFF_38 = 1974 + 10*48;     // RtoVR slot38 [322,328)
always @(posedge clk) begin
    if (rst_n && gif_valid && gif_write)
        $display("[TB_HIS] @%0t addr=%08x wstrb=%04x last_gif=%08x prev=%032x",
                 $time, gif_addr, gif_wstrb, u_disp.last_gif_addr, u_disp.prev_data);
end
always @(posedge clk) begin
    if (rst_n && iq_wri_vld[27])
        $display("[TB_C27] @%0t slot27 commit data=%039x", $time, iq_wri_data_all[OFF_27 +: 154]);
    if (rst_n && iq_wri_vld[68])
        $display("[TB_C68] @%0t slot68 commit data=%012x", $time, iq_wri_data_all[OFF_68 +: 48]);
    if (rst_n && iq_wri_vld[38])
        $display("[TB_C38] @%0t slot38 commit data=%012x", $time, iq_wri_data_all[OFF_38 +: 48]);
end

// ---------------- AXI 主设备任务 ----------------
task automatic axi_wr_burst(input [31:0] addr, input int nbeats,
                            input [15:0] last_wstrb, input [127:0] base_pattern);
    int b;
    begin
        @(posedge clk);
        awaddr <= addr; awlen <= nbeats-1; awsize <= 3'd4; awburst <= 2'b01; awvalid <= 1;
        wait (awready); @(posedge clk); awvalid <= 0;
        for (b = 0; b < nbeats; b = b + 1) begin
            wdata  <= base_pattern + b;
            wstrb  <= (b == nbeats-1) ? last_wstrb : 16'hFFFF;
            wlast  <= (b == nbeats-1);
            wvalid <= 1;
            wait (wready); @(posedge clk); wvalid <= 0; wlast <= 0;
        end
        wait (bvalid); @(posedge clk);
        $display("[TB] @%0t burst @0x%08x nbeats=%0d B resp=%b done", $time, addr, nbeats, bresp);
    end
endtask

// 通用段写：首拍/末拍 wstrb 可配，中间拍全 FFFF（模拟 host 一段连续镜像经 XDMA 的 burst 形态）
task automatic axi_wr_seg(input [31:0] addr, input int nbeats,
                          input [15:0] first_wstrb, input [15:0] last_wstrb,
                          input [127:0] base_pattern);
    int b;
    begin
        @(posedge clk);
        awaddr <= addr; awlen <= nbeats-1; awsize <= 3'd4; awburst <= 2'b01; awvalid <= 1;
        wait (awready); @(posedge clk); awvalid <= 0;
        for (b = 0; b < nbeats; b = b + 1) begin
            wdata  <= base_pattern + b;
            wstrb  <= (b == 0) ? first_wstrb : (b == nbeats-1) ? last_wstrb : 16'hFFFF;
            wlast  <= (b == nbeats-1);
            wvalid <= 1;
            wait (wready); @(posedge clk); wvalid <= 0; wlast <= 0;
        end
        wait (bvalid); @(posedge clk);
        $display("[TB] @%0t seg @0x%08x nbeats=%0d first=%04x last=%04x B ok",
                 $time, addr, nbeats, first_wstrb, last_wstrb);
    end
endtask

// 背靠背 burst：wvalid 持续拉高、拍间无空闲 —— 模拟板上 XDMA→降宽后的真实节拍
task automatic axi_wr_b2b(input [31:0] addr, input int nbeats,
                          input [15:0] first_wstrb, input [15:0] last_wstrb,
                          input [127:0] base_pattern);
    int b;
    begin
        @(posedge clk);
        awaddr <= addr; awlen <= nbeats-1; awsize <= 3'd4; awburst <= 2'b01; awvalid <= 1;
        wait (awready); @(posedge clk); awvalid <= 0;
        for (b = 0; b < nbeats; b = b + 1) begin
            wdata  <= base_pattern + b;
            wstrb  <= (b == 0) ? first_wstrb : (b == nbeats-1) ? last_wstrb : 16'hFFFF;
            wlast  <= (b == nbeats-1);
            wvalid <= 1;
            @(posedge clk);
            while (!wready) @(posedge clk);
        end
        wvalid <= 0; wlast <= 0;
        wait (bvalid); @(posedge clk);
        $display("[TB] @%0t b2b @0x%08x nbeats=%0d first=%04x last=%04x B ok",
                 $time, addr, nbeats, first_wstrb, last_wstrb);
    end
endtask

task automatic axi_wr32(input [31:0] addr, input [31:0] data);
    begin
        @(posedge clk);
        awaddr <= addr; awlen <= 0; awsize <= 3'd4; awburst <= 2'b01; awvalid <= 1;
        wait (awready); @(posedge clk); awvalid <= 0;
        wdata  <= {96'b0, data} << {addr[3:0], 3'b0};  // 数据放到 addr 对齐 lane
        wstrb  <= 16'h000F << addr[3:0];
        wlast  <= 1; wvalid <= 1;
        wait (wready); @(posedge clk); wvalid <= 0; wlast <= 0;
        wait (bvalid); @(posedge clk);
        $display("[TB] @%0t wr32 @0x%08x = 0x%08x B ok", $time, addr, data);
    end
endtask

// 背靠背独立单笔写（§25 原生形态：4 笔 4B pwrite 连续提交，不等 B 返回）
task automatic axi_wr32_b2b4(input [31:0] a0, input [31:0] d0,
                             input [31:0] a1, input [31:0] d1,
                             input [31:0] a2, input [31:0] d2,
                             input [31:0] a3, input [31:0] d3);
    int nb;
    logic [31:0] addrs [4];
    logic [31:0] datas [4];
    begin
        addrs[0]=a0; addrs[1]=a1; addrs[2]=a2; addrs[3]=a3;
        datas[0]=d0; datas[1]=d1; datas[2]=d2; datas[3]=d3;
        // 4 笔事务的 AW/W 背靠背驱动（每笔 1 拍 16B，wstrb 落在 addr 对齐 lane）
        fork
            begin : aw_drv
                for (int i = 0; i < 4; i++) begin
                    @(posedge clk);
                    awaddr <= addrs[i]; awlen <= 0; awsize <= 3'd4; awburst <= 2'b01; awvalid <= 1;
                    @(posedge clk); while (!awready) @(posedge clk);
                    awvalid <= 0;
                end
            end
            begin : w_drv
                for (int i = 0; i < 4; i++) begin
                    @(posedge clk);
                    wdata <= {96'b0, datas[i]} << {addrs[i][3:0], 3'b0};
                    wstrb <= 16'h000F << addrs[i][3:0];
                    wlast <= 1; wvalid <= 1;
                    @(posedge clk); while (!wready) @(posedge clk);
                    wvalid <= 0; wlast <= 0;
                end
            end
        join
        for (nb = 0; nb < 4; nb++) begin
            wait (bvalid); @(posedge clk);
        end
        $display("[TB] @%0t b2b4 4 x wr32 done", $time);
    end
endtask

// ---------------- 激励 ----------------
initial begin
    int k;
    repeat (10) @(posedge clk);
    rst_n <= 1;
    repeat (5) @(posedge clk);

    $display("\n===== TEST1: host 序列复现（34B stage0 镜像，ILA v8-H 形态）=====");
    // host: W CFG → W IQ_EN×4 → W DONE清 → W IQ流34B → W CFG=1 → IQ_EN×4 → W START
    axi_wr32(32'h0000_0000, 32'h0);
    axi_wr32(32'h0000_0010, 32'hFFFF_FFFF);
    axi_wr32(32'h0000_0014, 32'hFFFF_FFFF);
    axi_wr32(32'h0000_0018, 32'hFFFF_FFFF);
    axi_wr32(32'h0000_001C, 32'hFFFF_FFFF);
    axi_wr32(32'h0000_0024, 32'h1);                    // DONE clear
    // IQ 34B: burst1 2 beats @0x1000 (full), burst2 1 beat @0x1020 wstrb=0x0003
    axi_wr_burst(32'h0000_1000, 2, 16'hFFFF, 128'hAA00_0000_0000_0000_0000_0000_0000_0000);
    axi_wr_burst(32'h0000_1020, 1, 16'h0003, 128'hBB00_0000_0000_0000_0000_0000_0000_0000);
    axi_wr32(32'h0000_0000, 32'h1);                    // CFG=1
    axi_wr32(32'h0000_0020, 32'h1);                    // START
    repeat (20) @(posedge clk);

    $display("\n===== TEST2: 153B stage 镜像（64+64+25B 三段）=====");
    axi_wr_burst(32'h0000_1000, 4, 16'hFFFF, 128'hCC00_0000_0000_0000_0000_0000_0000_0000);
    axi_wr_burst(32'h0000_1040, 4, 16'hFFFF, 128'hDD00_0000_0000_0000_0000_0000_0000_0000);
    axi_wr_burst(32'h0000_1080, 2, 16'h01FF, 128'hEE00_0000_0000_0000_0000_0000_0000_0000);
    repeat (20) @(posedge clk);

    $display("\n===== TEST3: Rev4 稀疏布局金样 —— 高槽位 (STB/LDB/VIN) 可编程性证明 =====");
    // 段1: [196,262) = STB(24) + STB-AXI(25) + LDB(26) + LDB-AXI(27)
    //   beats @0x10C0(FFF0) 0x10D0 0x10E0 0x10F0 0x1100(003F)
    axi_wr_seg(32'h0000_10C0, 5, 16'hFFF0, 16'h003F, 128'h1100_0000_0000_0000_0000_0000_0000_0000);
    // 段2: [502,520) = VIN0(68) + VIN1(69) + VOUT0(70)
    //   beats @0x11F0(FFC0) 0x1200(00FF)
    axi_wr_seg(32'h0000_11F0, 2, 16'hFFC0, 16'h00FF, 128'h2200_0000_0000_0000_0000_0000_0000_0000);
    // 段3: plane-1 (stage1 子队列) STB @ [0x2000+196, +13)
    //   beats @0x20C0(FFF0) 0x20D0(0001) —— 期望 wri_addr = {plane1, row1}
    axi_wr_seg(32'h0000_20C0, 2, 16'hFFF0, 16'h0001, 128'h3300_0000_0000_0000_0000_0000_0000_0000);
    repeat (20) @(posedge clk);

    $display("\n===== TEST5: 板上背靠背节拍 —— 事务边界幻影 beat / 追加模式检查 =====");
    // 追加段 #1: LDB-AXI(27) @[242,262) = beats @0x10F0(FFFC) @0x1100(003F)
    axi_wr_b2b(32'h0000_10F0, 2, 16'hFFFC, 16'h003F, 128'hAAAA_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);
    // 追加段 #2: 同址再写 —— 期望仅 +1 条队列项, 且数据 = 本段字节
    axi_wr_b2b(32'h0000_10F0, 2, 16'hFFFC, 16'h003F, 128'hBBBB_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);
    // 单拍槽追加: VIN0(68) @[502,508) = beat @0x11F0(FFC0), 同址两次
    axi_wr_b2b(32'h0000_11F0, 1, 16'hFFC0, 16'hFFC0, 128'hCCCC_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);
    axi_wr_b2b(32'h0000_11F0, 1, 16'hFFC0, 16'hFFC0, 128'hDDDD_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);
    // 指令跨事务分裂: slot27 头拍/尾拍拆成两个独立事务 (64B 分块边界情形)
    axi_wr_b2b(32'h0000_10F0, 1, 16'hFFFC, 16'hFFFC, 128'hEEEE_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);
    axi_wr_b2b(32'h0000_1100, 1, 16'h003F, 16'h003F, 128'hFFFF_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);

    $display("\n===== TEST6: 64B 分块中段续写 —— host _slv1_chunk=64 切块边界病 =====");
    // host 新代码把前向合并的 66B LSU run @0x10C4 切成 64B+2B 两块 pwrite:
    //   chunk1 = [0x10C4,0x1104): beats C0(FFF0) D0 E0 F0 100(000F)
    //   chunk2 = [0x1104,0x1106): beat 100(0030)  ← 块 0x1100 被写两次!
    axi_wr_seg(32'h0000_10C0, 5, 16'hFFF0, 16'h000F, 128'hA1A1_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);
    axi_wr_seg(32'h0000_1100, 1, 16'h0030, 16'h0030, 128'hB2B2_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);
    // RtoVR 单块槽 (slot38 [322,328) ⊂ 块 0x140) 的同类续写:
    axi_wr_seg(32'h0000_1140, 1, 16'h003F, 16'h003F, 128'hC3C3_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);
    axi_wr_seg(32'h0000_1140, 1, 16'h0FC0, 16'h0FC0, 128'hD4D4_0000_0000_0000_0000_0000_0000_0000);
    repeat (10) @(posedge clk);

    $display("\n===== TEST7: CSR 窗多字拍/填充拍 —— §25 背靠背写丢字与幻影写 =====");
    // 7a: XDMA 合并形态 —— 一笔 16B 写 @0x10 wstrb=FFFF，4 个 word 在一拍里
    //     期望（理想）：IQ_EN0..3 全部落地；当前 RTL 只写 lane0
    axi_wr32(32'h0000_0000, 32'h0);                     // 清 CFG
    @(posedge clk);
    awaddr <= 32'h0000_0010; awlen <= 0; awsize <= 3'd4; awburst <= 2'b01; awvalid <= 1;
    wait (awready); @(posedge clk); awvalid <= 0;
    wdata <= 128'h00000000_30000077_80001d87_b0172181;  // word2 取实现位满掩码（§25 原向量 0x7080 全落保留槽, 掩码混淆）
    wstrb <= 16'hFFFF; wlast <= 1; wvalid <= 1;
    wait (wready); @(posedge clk); wvalid <= 0; wlast <= 0;
    wait (bvalid); @(posedge clk);
    $display("[TB] @%0t TEST7a 16B merged write @0x10 B ok", $time);
    repeat (5) @(posedge clk);
    if (iq_en_bus !== 128'h00000000_30000077_80001d87_b0172181)
        begin $display("[TEST7a][FAIL] 合并拍丢字: iq_en=%032x (期望 00000000_30000077_80001d87_b0172181)", iq_en_bus); err_cnt = err_cnt + 1; end
    else
        $display("[TEST7a][PASS] 16B 合并拍 4 字全部落地");

    // 7b: XDMA 降宽填充形态 —— 4B 写真身 + wstrb=0 填充拍落在 CSR 区
    //     4 拍 burst @0x10: 000F / 0000 / 0000 / 0000（填充拍地址 0x20/0x30/0x40）
    //     期望（理想）：仅 @0x10 一次 cfg_reg_we；当前 RTL 幻影写 @0x20/0x30/0x40
    @(posedge clk);
    awaddr <= 32'h0000_0010; awlen <= 3; awsize <= 3'd4; awburst <= 2'b01; awvalid <= 1;
    wait (awready); @(posedge clk); awvalid <= 0;
    wdata <= 128'h000000000000000000000000DEADBEEF; wstrb <= 16'h000F; wlast <= 0; wvalid <= 1;
    wait (wready); @(posedge clk);
    wdata <= 128'h0; wstrb <= 16'h0000; wlast <= 0;
    @(posedge clk); while (!wready) @(posedge clk);
    wdata <= 128'h0; wstrb <= 16'h0000; wlast <= 0;
    @(posedge clk); while (!wready) @(posedge clk);
    wdata <= 128'h0; wstrb <= 16'h0000; wlast <= 1;
    @(posedge clk); while (!wready) @(posedge clk);
    wvalid <= 0; wlast <= 0;
    wait (bvalid); @(posedge clk);
    $display("[TB] @%0t TEST7b 4B real + 3 padding beats B ok", $time);
    repeat (5) @(posedge clk);
    if (start_pulse_cnt != 1)
        begin $display("[TEST7b][FAIL] 填充拍幻影 START: start_pulse_cnt=%0d (期望 1=TEST1 那一次)", start_pulse_cnt); err_cnt = err_cnt + 1; end
    else
        $display("[TEST7b][PASS] 无幻影 START（wstrb=0 填充拍零写）");

    // 7c: §25 原生形态 —— 4 笔独立 4B 写背靠背（连续拍呈现），旧版边沿守卫必丢 w2
    axi_wr32_b2b4(32'h10, 32'h11111111, 32'h14, 32'h22222222,
                  32'h18, 32'h33333333, 32'h1c, 32'h44444444);
    repeat (5) @(posedge clk);
    if (iq_en_bus[31:0] !== 32'h11111111 || iq_en_bus[63:32] !== 32'h22222222 ||
        iq_en_bus[95:64] !== 32'h30000033 || iq_en_bus[127:96] !== 32'h0)
        begin $display("[TEST7c][FAIL] 背靠背写丢字: iq_en=%032x (期望 00000000_30000033_22222222_11111111, word2/3 经实现位掩码)", iq_en_bus); err_cnt = err_cnt + 1; end
    else
        $display("[TEST7c][PASS] 背靠背 4 笔写全部落地");

    $display("\n===== TEST8: lsu_complete 派遣/outst 拍级竞速 —— §30 捕获A 定案 =====");
    // 捕获A 时间轴：rdi_done_dispatch 脉冲 @T，dly_queen 首笔 outst 递增 @T+1
    // 旧逻辑：WAIT_DRAIN 首拍采到 outst==0 → 早产 done（真排空无人值守 → 挂死）
    // 新逻辑：seen_nonempty 守卫 —— 必须见过非零 outstanding 才接受 0 为排空
    begin : TEST8
        integer c_drain;
        // TEST8a：捕获A 对齐（commit 比 dispatch 晚 1 拍）
        t8_done_cnt = 0; t8_done_first_cyc = -1; t8_outst = 0; t8_dispatch = 0;
        @(negedge clk); t8_dispatch = 1;
        @(negedge clk); t8_dispatch = 0;
        @(negedge clk); t8_outst = 2'd1;                 // 首笔递增晚 1 拍
        repeat (40) @(negedge clk);                      // 引擎执行期
        t8_outst = 2'd0; c_drain = cyc;                  // 真排空
        repeat (6) @(negedge clk);
        if (t8_done_cnt != 1)
            begin $display("[TEST8a][FAIL] done 次数=%0d (期望恰 1 次)", t8_done_cnt); err_cnt = err_cnt + 1; end
        else if (t8_done_first_cyc <= c_drain)
            begin $display("[TEST8a][FAIL] 早产 done @cyc%0d ≤ 排空 @cyc%0d（捕获A 挂死机理复现）",
                           t8_done_first_cyc, c_drain); err_cnt = err_cnt + 1; end
        else
            $display("[TEST8a][PASS] 竞速对齐下 done 只在真排空后（@cyc%0d > %0d）",
                     t8_done_first_cyc, c_drain);

        // TEST8b：捕获B 对齐（dispatch 时 outst 已非零）——正常路径不回归
        t8_done_cnt = 0; t8_done_first_cyc = -1; t8_outst = 2'd1; t8_dispatch = 0;
        @(negedge clk); t8_dispatch = 1;
        @(negedge clk); t8_dispatch = 0;
        repeat (30) @(negedge clk);
        t8_outst = 2'd0; c_drain = cyc;
        repeat (6) @(negedge clk);
        if (t8_done_cnt != 1 || t8_done_first_cyc <= c_drain)
            begin $display("[TEST8b][FAIL] cnt=%0d first=%0d drain=%0d", t8_done_cnt, t8_done_first_cyc, c_drain);
                  err_cnt = err_cnt + 1; end
        else
            $display("[TEST8b][PASS] 先行 armed 对齐正常完成");

        // TEST8c：多笔增减（0→2→3→1→0，覆盖饱和读数 3=4 形态）——恰一次 done 在最终排空
        t8_done_cnt = 0; t8_done_first_cyc = -1; t8_outst = 0; t8_dispatch = 0;
        @(negedge clk); t8_dispatch = 1;
        @(negedge clk); t8_dispatch = 0;
        @(negedge clk); t8_outst = 2'd2;
        repeat (5) @(negedge clk); t8_outst = 2'd3;
        repeat (5) @(negedge clk); t8_outst = 2'd1;
        repeat (5) @(negedge clk); t8_outst = 2'd0; c_drain = cyc;
        repeat (6) @(negedge clk);
        if (t8_done_cnt != 1 || t8_done_first_cyc <= c_drain)
            begin $display("[TEST8c][FAIL] cnt=%0d first=%0d drain=%0d", t8_done_cnt, t8_done_first_cyc, c_drain);
                  err_cnt = err_cnt + 1; end
        else
            $display("[TEST8c][PASS] 多笔增减形态恰一次 done 在最终排空");
    end

    $display("\n===== SUMMARY: q_addr_cnt 非零槽位 =====");
    for (k = 0; k < 94; k = k + 1)
        if (u_disp.q_addr_cnt[k] != 0)
            $display("  slot %0d: cnt=%0d", k, u_disp.q_addr_cnt[k]);

    $display("\nALL_DONE err_cnt=%0d", err_cnt);
    $finish;
end

initial begin
    #2_000_000;
    $display("TIMEOUT"); $finish;
end

endmodule
