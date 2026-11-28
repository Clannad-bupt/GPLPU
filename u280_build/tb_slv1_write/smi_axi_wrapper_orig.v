`timescale 1ns/1ps

/*****************************************************************************
** Module: smi_axi_wrapper
** Description: AXI4 to GIF (Generic Interface) protocol bridge.
**              Wraps Synopsys DW_axi_gs for SMI subsystem.
**              Implements correct svalid/sresp handshake for both
**              read (sresp[0]=0) and write (sresp[0]=1) responses.
**
** DW_axi_gs GIF Response Protocol:
**   rd_resp = svalid & ~sresp[0]  → triggers rdata/rvalid on AXI
**   wr_resp = svalid &  sresp[0]  → triggers bresp/bvalid on AXI
**   mready  = resp FIFO has space → must gate saccept if 0
**
** Revision:
**   1.0  2026-03-27  Initial
**   2.0  2026-04-02  Fixed sresp/svalid protocol, mready backpressure
******************************************************************************/

module smi_axi_wrapper #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 128
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // AXI Slave Interface
    input  wire [ADDR_WIDTH-1:0]       awaddr,
    input  wire [7:0]                  awlen,
    input  wire [2:0]                  awsize,
    input  wire [1:0]                  awburst,
    input  wire [1:0]                  awlock,
    input  wire [3:0]                  awcache,
    input  wire [2:0]                  awprot,
    input  wire [11:0]                 awid,
    input  wire                        awvalid,
    output wire                        awready,

    input  wire [DATA_WIDTH-1:0]       wdata,
    input  wire [(DATA_WIDTH/8)-1:0]   wstrb,
    input  wire                        wlast,
    input  wire                        wvalid,
    output wire                        wready,

    output wire [11:0]                 bid,
    output wire [1:0]                  bresp,
    output wire                        bvalid,
    input  wire                        bready,

    input  wire [ADDR_WIDTH-1:0]       araddr,
    input  wire [7:0]                  arlen,
    input  wire [2:0]                  arsize,
    input  wire [1:0]                  arburst,
    input  wire [1:0]                  arlock,
    input  wire [3:0]                  arcache,
    input  wire [2:0]                  arprot,
    input  wire [11:0]                 arid,
    input  wire                        arvalid,
    output wire                        arready,

    output wire [11:0]                 rid,
    output wire [DATA_WIDTH-1:0]       rdata,
    output wire [1:0]                  rresp,
    output wire                        rlast,
    output wire                        rvalid,
    input  wire                        rready,

    // GIF (Generic Interface) to SMI Internal
    output wire                        gif_valid,
    output wire [ADDR_WIDTH-1:0]       gif_addr,
    output wire                        gif_write,
    output wire [DATA_WIDTH-1:0]       gif_wdata,
    output wire [(DATA_WIDTH/8)-1:0]   gif_wstrb,
    input  wire                        gif_ready,
    input  wire                        gif_rvld,       // Read response valid (from dispatcher)
    input  wire [DATA_WIDTH-1:0]       gif_rdata       // Read response data
);

    // ==========================================================================
    // Internal Signal Declarations (Declare First)
    // ==========================================================================
    wire                               mread;
    wire                               mwrite;
    wire                               gif_mready;     // DW response FIFO ready
    wire [ADDR_WIDTH-1:0]              maddr;
    wire [DATA_WIDTH-1:0]              mdata;
    wire [(DATA_WIDTH/8)-1:0]          mwstrb;
    wire                               saccept;

    // Combined svalid/sresp for DW_axi_gs
    wire                               combined_svalid;
    wire [1:0]                         combined_sresp;

    // =========================================================================
    // GIF Interface Bridge (Direct Assignment for Stability)
    // =========================================================================
    // mread/mwrite go high at T0.
    assign gif_valid = mread | mwrite;
    assign gif_write = mwrite;
    assign gif_addr  = maddr[31:0];
    assign gif_wdata = mdata;
    assign gif_wstrb = mwstrb;

    // Accept handshake: directly connected to gif_ready and response FIFO capacity
    assign saccept   = gif_ready & gif_mready;

    // =========================================================================
    // GIF Response Generation (Counter-Based)
    // ==========================================================================
    reg [3:0]  pending_resp_cnt;
    reg [15:0] pending_resp_is_wr_q;
    reg [3:0]  pending_resp_q_wptr;
    reg [3:0]  pending_resp_q_rptr;

    wire req_accept     = saccept & (mwrite | mread);
    wire resp_delivered = combined_svalid & gif_mready;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pending_resp_cnt     <= 4'd0;
            pending_resp_is_wr_q <= 16'd0;
            pending_resp_q_wptr  <= 4'd0;
            pending_resp_q_rptr  <= 4'd0;
        end else begin
            case ({req_accept, resp_delivered})
                2'b10: pending_resp_cnt <= pending_resp_cnt + 1'b1;
                2'b01: pending_resp_cnt <= pending_resp_cnt - 1'b1;
                default: ; // unchanged
            endcase

            if (req_accept) begin
                pending_resp_is_wr_q[pending_resp_q_wptr] <= mwrite;
                pending_resp_q_wptr <= pending_resp_q_wptr + 1'b1;
            end

            if (resp_delivered) begin
                pending_resp_q_rptr <= pending_resp_q_rptr + 1'b1;
            end
        end
    end

    // Assert svalid when there is at least one pending response
    assign combined_svalid = (pending_resp_cnt > 0) || gif_rvld;
    assign combined_sresp  = (combined_svalid && pending_resp_is_wr_q[pending_resp_q_rptr]) ? 2'b01 : 2'b00;

    // =========================================================================
    // DW_axi_gs IP Instantiation
    // =========================================================================
    DW_axi_gs u_dw_axi_gs (
        .aclk(clk),
        .aresetn(rst_n),
        .gclken(1'b1),

        // AXI Write Address Channel
        .awid(awid),
        .awaddr(awaddr),
        .awlen(awlen),
        .awsize(awsize),
        .awburst(awburst),
        .awlock(awlock),
        .awcache(awcache),
        .awprot(awprot),
        .awvalid(awvalid),
        .awready(awready),

        // AXI Write Data Channel
        .wdata(wdata),
        .wstrb(wstrb),
        .wlast(wlast),
        .wvalid(wvalid),
        .wready(wready),

        // AXI Write Response Channel
        .bid(bid),
        .bresp(bresp),
        .bvalid(bvalid),
        .bready(bready),

        // AXI Read Address Channel
        .arid(arid),
        .araddr(araddr),
        .arlen(arlen[3:0]),
        .arsize(arsize),
        .arburst(arburst),
        .arlock(arlock),
        .arcache(arcache),
        .arprot(arprot),
        .arvalid(arvalid),
        .arready(arready),

        // AXI Read Data Channel
        .rid(rid),
        .rdata(rdata),
        .rresp(rresp),
        .rlast(rlast),
        .rvalid(rvalid),
        .rready(rready),

        // GIF Request Side
        .maddr(maddr),
        .mread(mread),
        .mwrite(mwrite),
        .msize(),
        .mburst(),
        .mlen(),
        .mlast(),
        .mdata(mdata),
        .mwstrb(mwstrb),
        .saccept(saccept),          // Unified Handshake

        // GIF Response Side
        .svalid(combined_svalid),
        .sdata(gif_rdata),
        .sresp(combined_sresp),
        .mready(gif_mready)
    );

    // ==========================================================================
    // Diagnostic Trace
    // ==========================================================================
    always @(posedge clk) begin
        if (gif_valid || combined_svalid || (pending_resp_cnt > 0)) begin
             $display("[AXI_DEBUG] @%0t GIF_STS: VLD=%b RDY=%b MREADY=%b SACCEPT=%b PEND=%d SVAL=%b SRESP=%b",
                      $time, gif_valid, gif_ready, gif_mready, saccept, pending_resp_cnt, combined_svalid, combined_sresp);
             $fflush(32'h8000_0001);
        end
        if (bvalid && bready) begin
             $display("[AXI_DEBUG] @%0t B-Channel Handshake Completed (BVALID=1).", $time);
             $fflush(32'h8000_0001);
        end
    end

endmodule
