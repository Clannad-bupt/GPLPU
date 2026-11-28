/*****************************************************************************
** Project  :  AIACC NPU                                                     **
******************************************************************************
** File name:  smi_top.v                                                     **
** Designer :  AI-Assisted (Refined)                                         **
** Module Description:                                                       **
** SMI_TOP - Self-contained Stream Multiprocessor Micro Instruction Unit.    **
** Encapsulates Instruction Queues, Dispatcher, IR, DS_T, and Ctrl Regs.     **
******************************************************************************/

`timescale 1ns/1ps
`include "smi_iq_cru_widths.vh"

module smi_top #(
    parameter DATA_WIDTH             = 128,
    parameter PARAM_SMC_NUM          = 4,
    parameter PARAM_SMC_ID_W         = 5,
    parameter PARAM_UR_BYTE_CNT      = 32,
    parameter PARAM_OUTSTANDING_NUM  = 4,
    parameter PARAM_INST_ID_WIDTH    = 6,
    parameter SMI_IQ_CNT             = 94,
    parameter SMI_IQ_INSTQ_DEPTH     = 128,
    parameter SMI_IQ_WRI_ADDR_WIDTH  = $clog2(SMI_IQ_INSTQ_DEPTH)+2
) (
    input  wire                             clk,
    input  wire                             rst_n,

    // === AXI Slave Interface ===
    input  wire [11:0]                      s_axi_awid,
    input  wire [31:0]                      s_axi_awaddr,
    input  wire [3:0]                       s_axi_awlen,
    input  wire [2:0]                       s_axi_awsize,
    input  wire [1:0]                       s_axi_awburst,
    input  wire                             s_axi_awvalid,
    output wire                             s_axi_awready,
    input  wire [DATA_WIDTH-1:0]            s_axi_wdata,
    input  wire [(DATA_WIDTH/8)-1:0]        s_axi_wstrb,
    input  wire                             s_axi_wvalid,
    input  wire                             s_axi_wlast,
    output wire                             s_axi_wready,
    output wire [11:0]                      s_axi_bid,
    output wire [1:0]                       s_axi_bresp,
    output wire [0:0]                       s_axi_bvalid,
    input  wire                             s_axi_bready,
    input  wire [11:0]                      s_axi_arid,
    input  wire  [31:0]                     s_axi_araddr,
    input  wire  [3:0]                      s_axi_arlen,
    input  wire [2:0]                       s_axi_arsize,
    input  wire [1:0]                       s_axi_arburst,
    input  wire                             s_axi_arvalid,
    output wire                             s_axi_arready,
    output wire [11:0]                      s_axi_rid,
    output wire [DATA_WIDTH-1:0]            s_axi_rdata,
    output wire [1:0]                       s_axi_rresp,
    output wire                             s_axi_rlast,
    output wire                             s_axi_rvalid,
    input  wire                             s_axi_rready,

    // === CRD Downstream Feedback ===
    input  wire [DATA_WIDTH:0]              i_crd_shiftdn,
    input  wire [PARAM_INST_ID_WIDTH:0]     i_crd_stb,
    input  wire [PARAM_INST_ID_WIDTH:0]     i_crd_stbaxi,
    input  wire [PARAM_INST_ID_WIDTH:0]     i_crd_ldb,
    input  wire [PARAM_INST_ID_WIDTH:0]     i_crd_ldbaxi,
    input  wire [PARAM_INST_ID_WIDTH:0]     i_crd_ds,

    // === CRU Upstream Instructions (Aligned with CSV v0.1.0 Golden Source) ===
    output wire `W_RANGE(`CRU_INTADD_W)      o_cru_intadd,
    output wire `W_RANGE(`CRU_INT8TOFP16_W)  o_cru_int8tofp16,
    output wire `W_RANGE(`CRU_FP16MUL_W)     o_cru_fp16mul,
    output wire `W_RANGE(`CRU_FP16MUL_S0123_W) o_cru_fp16mul_s0123,
    output wire `W_RANGE(`CRU_FP16MUL_S4567_W) o_cru_fp16mul_s4567,
    output wire `W_RANGE(`CRU_FP32ADDTREE5TO1_W) o_cru_fp32addtree5to1,
    output wire `W_RANGE(`CRU_FP32ADDTREE8TO1_W) o_cru_fp32addtree8to1,
    output wire `W_RANGE(`CRU_FPMUL_W)       o_cru_fpmul,
    output wire `W_RANGE(`CRU_FPADD_W)       o_cru_fpadd,
    output wire `W_RANGE(`CRU_FPTOFP_W)      o_cru_fptofp,
    output wire `W_RANGE(`CRU_INTTOINT_W)    o_cru_inttoint,
    output wire `W_RANGE(`CRU_FPTOINT_W)     o_cru_fptoint,
    output wire `W_RANGE(`CRU_INTTOFP_W)     o_cru_inttofp,
    output wire `W_RANGE(`CRU_LOGIC_W)       o_cru_logic,
    output wire `W_RANGE(`CRU_SHIFTUP_IQ_W)  o_cru_shiftup,
    output wire `W_RANGE(`CRU_SHIFTDN_CTRL_W)  o_cru_shiftdn,
    output wire `W_RANGE(`CRU_URRD_W)        o_cru_urrd0,
    output wire `W_RANGE(`CRU_URRD_W)        o_cru_urrd1,
    output wire `W_RANGE(`CRU_URRD_W)        o_cru_urrd2,
    output wire `W_RANGE(`CRU_URRD_W)        o_cru_urrd3,
    output wire `W_RANGE(`CRU_URWR_W)        o_cru_urwr0,
    output wire `W_RANGE(`CRU_URWR_W)        o_cru_urwr1,
    output wire `W_RANGE(`CRU_URWR_W)        o_cru_urwr2,
    output wire `W_RANGE(`CRU_URWR_W)        o_cru_urwr3,
    output wire `W_RANGE(`CRU_STB_W)         o_cru_stb,
    output wire `W_RANGE(`CRU_STB_AXI_W)     o_cru_stb_axi,
    output wire `W_RANGE(`CRU_LDB_W)         o_cru_ldb,
    output wire `W_RANGE(`CRU_LDB_AXI_W)     o_cru_ldb_axi,
    output wire `W_RANGE(`CRU_RTOVR_W)       o_cru_rtovr,
    output wire `W_RANGE(`CRU_DS_W)          o_cru_ds,
    output wire `W_RANGE(`CRU_VIN_W)         o_cru_vin0,
    output wire `W_RANGE(`CRU_VIN_W)         o_cru_vin1,
    output wire `W_RANGE(`CRU_VOUT_W)        o_cru_vout0,

    // === Control Sideband ===
    output wire                             o_cfg_rst,
    output wire                             o_intr,
    output wire [93:0]                      o_debug_iq_vld // Added for TB monitoring
);

    // Forward declarations for signals used in top-level output assignments
    wire [SMI_IQ_CNT-1:0]            iq_inst_vld;
    wire [SMI_IQ_CNT-1:0][134:0]     iq_inst;
    wire [SMI_IQ_CNT-1:0][136:0]     iq_cru_o;
    wire [SMI_IQ_CNT-1:0]            rdi_done_dispatch;
    wire [SMI_IQ_CNT-1:0]            rdi_done_bus;
    wire [SMI_IQ_CNT*2-1:0]          rdi_iqeid;
    wire [1:0]                       iq_outstanding_24;
    wire [1:0]                       iq_outstanding_25;
    wire [1:0]                       iq_outstanding_26;
    wire [1:0]                       iq_outstanding_27;
    wire [1:0]                       iq_outstanding_92;

    assign o_debug_iq_vld = iq_inst_vld;

    // ==========================================================================
    // Internal Signal Declarations
    // ==========================================================================
    // Raw GIF from AXI wrapper.  User BAR accesses are 32-bit transactions
    // carried on this 128-bit bus with lane-select WSTRB.
    wire                             raw_gif_valid;
    wire                             raw_gif_write;
    wire                             raw_gif_ready;
    wire [31:0]                      raw_gif_addr;
    wire [DATA_WIDTH-1:0]            raw_gif_wdata;
    wire [(DATA_WIDTH/8)-1:0]        raw_gif_wstrb;

    // Effective GIF into the existing dispatcher.  It is either a normal
    // pass-through request or one complete beat emitted by the IQ packer.
    wire                             gif_valid;
    wire                             gif_write;
    wire                             gif_ready;
    wire [31:0]                      gif_addr;
    wire [DATA_WIDTH-1:0]            gif_wdata;
    wire [(DATA_WIDTH/8)-1:0]        gif_wstrb;

    wire                             packer_csr_read_hit;
    wire [31:0]                      packer_csr_rdata;
    wire [DATA_WIDTH-1:0]            packer_csr_rdata_aligned;

    // The XDMA AXI-Lite width converter selects one 32-bit lane from the
    // 128-bit SMI read bus according to address[3:2].  Match the existing
    // smi_ctrl_regs lane placement for all packer CSRs, especially STATUS at
    // 0xF1C (lane 3).
    assign packer_csr_rdata_aligned =
        (raw_gif_addr[3:2] == 2'b00) ? {{96{1'b0}}, packer_csr_rdata} :
        (raw_gif_addr[3:2] == 2'b01) ? {{64{1'b0}}, packer_csr_rdata, 32'd0} :
        (raw_gif_addr[3:2] == 2'b10) ? {{32{1'b0}}, packer_csr_rdata, 64'd0} :
                                       {packer_csr_rdata, 96'd0};

    wire [93:0]                      iq_wri_vld;
    wire [SMI_IQ_CNT*SMI_IQ_WRI_ADDR_WIDTH-1:0] iq_wri_addr;
    localparam integer IQ_WRI_DATA_ALL_W = (
        `SMI_IQ_WIDTH_0+`SMI_IQ_WIDTH_1+`SMI_IQ_WIDTH_2+`SMI_IQ_WIDTH_3+`SMI_IQ_WIDTH_4+`SMI_IQ_WIDTH_5+`SMI_IQ_WIDTH_6+
        `SMI_IQ_WIDTH_7+`SMI_IQ_WIDTH_8+`SMI_IQ_WIDTH_9+`SMI_IQ_WIDTH_10+`SMI_IQ_WIDTH_11+`SMI_IQ_WIDTH_12+`SMI_IQ_WIDTH_13+
        `SMI_IQ_WIDTH_14+`SMI_IQ_WIDTH_15+`SMI_IQ_WIDTH_16+`SMI_IQ_WIDTH_17+`SMI_IQ_WIDTH_18+`SMI_IQ_WIDTH_19+`SMI_IQ_WIDTH_20+
        `SMI_IQ_WIDTH_21+`SMI_IQ_WIDTH_22+`SMI_IQ_WIDTH_23+`SMI_IQ_WIDTH_24+`SMI_IQ_WIDTH_25+`SMI_IQ_WIDTH_26+`SMI_IQ_WIDTH_27+
        (64*`SMI_IQ_WIDTH_RTOVR)+`SMI_IQ_WIDTH_92+`SMI_IQ_WIDTH_93
    );
    wire [IQ_WRI_DATA_ALL_W-1:0]     iq_wri_data_all;


    // --- Bit Offset Synchronization (Must match dispatcher exactly) ---
    localparam WIDTH_0=`SMI_IQ_WIDTH_0,WIDTH_1=`SMI_IQ_WIDTH_1,WIDTH_2=`SMI_IQ_WIDTH_2,WIDTH_3=`SMI_IQ_WIDTH_3,WIDTH_4=`SMI_IQ_WIDTH_4,WIDTH_5=`SMI_IQ_WIDTH_5,WIDTH_6=`SMI_IQ_WIDTH_6,WIDTH_7=`SMI_IQ_WIDTH_7,WIDTH_8=`SMI_IQ_WIDTH_8,WIDTH_9=`SMI_IQ_WIDTH_9,WIDTH_10=`SMI_IQ_WIDTH_10,WIDTH_11=`SMI_IQ_WIDTH_11,WIDTH_12=`SMI_IQ_WIDTH_12,WIDTH_13=`SMI_IQ_WIDTH_13;
    localparam WIDTH_14=`SMI_IQ_WIDTH_14, WIDTH_15=`SMI_IQ_WIDTH_15;
    localparam WIDTH_16=`SMI_IQ_WIDTH_16, WIDTH_17=`SMI_IQ_WIDTH_17, WIDTH_18=`SMI_IQ_WIDTH_18, WIDTH_19=`SMI_IQ_WIDTH_19, WIDTH_20=`SMI_IQ_WIDTH_20, WIDTH_21=`SMI_IQ_WIDTH_21, WIDTH_22=`SMI_IQ_WIDTH_22, WIDTH_23=`SMI_IQ_WIDTH_23;
    localparam WIDTH_24=`SMI_IQ_WIDTH_24, WIDTH_25=`SMI_IQ_WIDTH_25, WIDTH_26=`SMI_IQ_WIDTH_26, WIDTH_27=`SMI_IQ_WIDTH_27;
    localparam WIDTH_RtoVR = `SMI_IQ_WIDTH_RTOVR;
    localparam WIDTH_92 = `SMI_IQ_WIDTH_92;
    localparam WIDTH_93 = `SMI_IQ_WIDTH_93;
    // Bit Offsets Synchronized with Dispatcher (Spec v0.1.0 Tight Packing)
    localparam OFF_0  = 0;
    localparam OFF_1  = OFF_0  + WIDTH_0;
    localparam OFF_2  = OFF_1  + WIDTH_1;
    localparam OFF_3  = OFF_2  + WIDTH_2;
    localparam OFF_4  = OFF_3  + WIDTH_3;
    localparam OFF_5  = OFF_4  + WIDTH_4;
    localparam OFF_6  = OFF_5  + WIDTH_5;
    localparam OFF_7  = OFF_6  + WIDTH_6;
    localparam OFF_8  = OFF_7  + WIDTH_7;
    localparam OFF_9  = OFF_8  + WIDTH_8;
    localparam OFF_10 = OFF_9  + WIDTH_9;
    localparam OFF_11 = OFF_10 + WIDTH_10;
    localparam OFF_12 = OFF_11 + WIDTH_11;
    localparam OFF_13 = OFF_12 + WIDTH_12;
    localparam OFF_14 = OFF_13 + WIDTH_13;
    localparam OFF_15 = OFF_14 + WIDTH_14;
    localparam OFF_16 = OFF_15 + WIDTH_15;
    localparam OFF_17 = OFF_16 + WIDTH_16;
    localparam OFF_18 = OFF_17 + WIDTH_17;
    localparam OFF_19 = OFF_18 + WIDTH_18;
    localparam OFF_20 = OFF_19 + WIDTH_19;
    localparam OFF_21 = OFF_20 + WIDTH_20;
    localparam OFF_22 = OFF_21 + WIDTH_21;
    localparam OFF_23 = OFF_22 + WIDTH_22;
    localparam OFF_24 = OFF_23 + WIDTH_23;
    localparam OFF_25 = OFF_24 + WIDTH_24;
    localparam OFF_26 = OFF_25 + WIDTH_25;
    localparam OFF_27 = OFF_26 + WIDTH_26;
    localparam OFF_28 = OFF_27 + WIDTH_27;
    localparam OFF_92 = OFF_28 + (64 * WIDTH_RtoVR); // IQ92 DS
    localparam OFF_93 = OFF_92 + WIDTH_92;          // IQ93 SMI_DS_T

    wire                             cfg_reg_we;
    wire [11:0]                      cfg_reg_addr;
    wire [31:0]                      cfg_wdata;
    reg  [DATA_WIDTH-1:0]            cfg_rdata;
    wire [DATA_WIDTH-1:0]            ctrl_cfg_rdata;
    wire                             csr_axi_read;

    wire [PARAM_SMC_ID_W-1:0]        smc_id_out;
    wire                             smc_id_valid;

    wire [127:0]                     iq_en_bus;
    wire [127:0]                     rdi_active_en;
    wire [1:0]                       csr_rdi_iqsid;
    wire                             csr_rdi_start;

    // iq_wr_addr_ptr logic moved into dispatcher

    wire                             cfg_rst_pulse;
    wire                             intr_out;
    wire                             smi_rst_n;

    assign smi_rst_n  = rst_n & ~cfg_rst_pulse;
    assign o_cfg_rst  = cfg_rst_pulse;
    assign o_intr     = intr_out;

    assign csr_axi_read = raw_gif_valid && !raw_gif_write &&
                          (raw_gif_addr < 32'h0000_1000);
    // assign cfg_rdata    = csr_axi_read ? ctrl_cfg_rdata : {DATA_WIDTH{1'b0}};
    // assign gif_rvld     = csr_axi_read;
    reg gif_rvld;
    always @ (posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            gif_rvld <= 1'b0;
            cfg_rdata <= {DATA_WIDTH{1'b0}};
        end else if (csr_axi_read) begin
            gif_rvld <= 1'b1;
            cfg_rdata <= packer_csr_read_hit ?
                         packer_csr_rdata_aligned :
                         ctrl_cfg_rdata;
        end else begin
            gif_rvld <= 1'b0;
            cfg_rdata <= {DATA_WIDTH{1'b0}};
        end
    end
    // IQ Output Buses (Packed for Hierarchical Visibility)
    // (Declarations moved to top to satisfy VCS sequential dependency)
    wire [SMI_IQ_CNT-1:0][5:0]       iq_inst_id;
    wire [SMI_IQ_CNT-1:0]            iq_wra_full;
    wire [SMI_IQ_CNT-1:0]            iq_wrd_full;
    wire [SMI_IQ_CNT-1:0]            iq_err_sink;
    wire [SMI_IQ_CNT-1:0]            iq_inst_rdy_unused;

    // IQ93 SMI_DS_T (cri). IQ92 DS drives o_cru_ds to SMC data_shuffle.
    wire [DATA_WIDTH-1:0]            ds_t_data_out;
    wire                             ds_t_data_vld;
    wire                             ds_t_inst_done;
    wire [4:0]                       crd_ds_iq_i;

    assign crd_ds_iq_i   = {i_crd_ds[1], i_crd_ds[5:2]};

    // Preserve the complete IQ68-70 control boundary for ILA correlation.
    (* mark_debug = "true", keep = "true" *) wire [2:0] dbg_smi_iq_en_68_70;
    (* mark_debug = "true", keep = "true" *) wire [2:0] dbg_smi_iq_wri_vld_68_70;
    (* mark_debug = "true", keep = "true" *) wire [2:0] dbg_smi_iq_inst_vld_68_70;
    (* mark_debug = "true", keep = "true" *) wire [2:0] dbg_smi_rdi_done_68_70;
    (* mark_debug = "true", keep = "true" *) wire [5:0] dbg_smi_cru_vin0;
    (* mark_debug = "true", keep = "true" *) wire [5:0] dbg_smi_cru_vin1;
    (* mark_debug = "true", keep = "true" *) wire [5:0] dbg_smi_cru_vout0;

    assign dbg_smi_iq_en_68_70       = iq_en_bus[70:68];
    assign dbg_smi_iq_wri_vld_68_70  = iq_wri_vld[70:68];
    assign dbg_smi_iq_inst_vld_68_70 = iq_inst_vld[70:68];
    assign dbg_smi_rdi_done_68_70     = rdi_done_bus[70:68];
    assign dbg_smi_cru_vin0           = o_cru_vin0;
    assign dbg_smi_cru_vin1           = o_cru_vin1;
    assign dbg_smi_cru_vout0          = o_cru_vout0;

    // IR Backpressure
    wire                             ir_stb_rdy;
    wire                             ir_stbaxi_rdy;
    wire                             ir_ldb_rdy;
    wire                             ir_ldbaxi_rdy;
    wire                             ir_ds_rdy;
    wire [SMI_IQ_CNT-1:0]            ir_ready_bus;

    assign ir_ds_rdy = 1'b1;



    // ==========================================================================
    // Backpressure Routing (Logical IDs)
    // ==========================================================================
    assign ir_ready_bus = {
        1'b1,                          // ID 93: SMI_DS_T
        ir_ds_rdy,                     // ID 92: DS (data_shuffle crd)
        {24{1'b1}},                    // 91..68
        {40{1'b1}},                    // 67..28: RtoVR
        ir_ldbaxi_rdy,                 // 27
        ir_ldb_rdy,                    // 26
        ir_stbaxi_rdy,                 // 25
        ir_stb_rdy,                    // 24
        {8{1'b1}},                     // 23..16: UR
        {2{1'b1}},                     // 15..14: Shifters
        {14{1'b1}}                     // 13..0: Compute
    };

    // ==========================================================================
    // Module Instantiations
    // ==========================================================================

    // --- IQ WRITE MONITOR (BIT-ACCURATE) ---
    always @(posedge clk) begin
        if (iq_wri_vld[8])   $display("[IQ_WRI_AUDIT] @%0t | ID:08 (FPADD) | Data: %h", $time, iq_wri_data_all[OFF_8  +: WIDTH_8]);
        if (iq_wri_vld[16])  $display("[IQ_WRI_AUDIT] @%0t | ID:16 (UR-RD) | Data: %h", $time, iq_wri_data_all[OFF_16 +: WIDTH_16]);
        if (iq_wri_vld[17])  $display("[IQ_WRI_AUDIT] @%0t | ID:17 (UR-RD) | Data: %h", $time, iq_wri_data_all[OFF_17 +: WIDTH_17]);
        if (iq_wri_vld[20])  $display("[IQ_WRI_AUDIT] @%0t | ID:20 (UR-WR) | Data: %h", $time, iq_wri_data_all[OFF_20 +: WIDTH_20]);
        // RtoVR IDs (28-91) use calculated offsets
        if (iq_wri_vld[33])  $display("[IQ_WRI_AUDIT] @%0t | ID:33 (RtoVR) | Data: %h", $time, iq_wri_data_all[OFF_28 + (33-28)*WIDTH_RtoVR +: WIDTH_RtoVR]);
        if (iq_wri_vld[34])  $display("[IQ_WRI_AUDIT] @%0t | ID:34 (RtoVR) | Data: %h", $time, iq_wri_data_all[OFF_28 + (34-28)*WIDTH_RtoVR +: WIDTH_RtoVR]);
        if (iq_wri_vld[63])  $display("[IQ_WRI_AUDIT] @%0t | ID:63 (RtoVR) | Data: %h", $time, iq_wri_data_all[OFF_28 + (63-28)*WIDTH_RtoVR +: WIDTH_RtoVR]);
    end

    // AXI Bus Handshake Monitor (Debug Hangs)
    always @(posedge clk) begin
        if (raw_gif_valid && raw_gif_write && !raw_gif_ready)
            $display("[PROBE] @%0t | AXI_GIF_STALL: Addr: %h | Write: %b", $time, raw_gif_addr, raw_gif_write);
    end
    wire axi_addr_clr;
    // --- 32-bit User BAR to one complete 128-bit IQ beat ---
    smi_iq_bar_packer #(
        .DATA_WIDTH(DATA_WIDTH)
    ) u_iq_bar_packer (
        .clk(clk), .rst_n(smi_rst_n),
        .in_valid(raw_gif_valid), .in_addr(raw_gif_addr),
        .in_wdata(raw_gif_wdata), .in_wstrb(raw_gif_wstrb),
        .in_write(raw_gif_write), .in_ready(raw_gif_ready),
        .out_valid(gif_valid), .out_addr(gif_addr),
        .out_wdata(gif_wdata), .out_wstrb(gif_wstrb),
        .out_write(gif_write), .out_ready(gif_ready),
        .csr_read_hit(packer_csr_read_hit),
        .csr_rdata(packer_csr_rdata)
    );

    // --- Dispatcher ---
    smi_axi_dispatcher #(
        .DATA_WIDTH(DATA_WIDTH),
        .IQ_WRI_ADDR_WIDTH(SMI_IQ_WRI_ADDR_WIDTH)
    ) u_disp (
        .clk(clk), .rst_n(smi_rst_n),.axi_addr_clr(axi_addr_clr),
        .gif_valid(gif_valid), .gif_addr(gif_addr), .gif_wdata(gif_wdata), .gif_wstrb(gif_wstrb), .gif_write(gif_write),
        .gif_ready(gif_ready),
        .cfg_reg_we(cfg_reg_we), .cfg_reg_addr(cfg_reg_addr), .cfg_wdata(cfg_wdata),
        .iq_wri_vld(iq_wri_vld), .iq_wri_addr(iq_wri_addr), .iq_wri_data_all(iq_wri_data_all)
    );

    // --- Control Registers ---
    wire ir_err;
    wire err_stb, err_stbaxi, err_ldb, err_ldbaxi, err_ds, err_ds_t;
    smi_ctrl_regs #(
        .PARAM_SMC_NUM    (PARAM_SMC_NUM),
        .PARAM_SMI_IQ_CNT (SMI_IQ_CNT)
    ) u_ctrl_regs (
        .clk(clk), .rst_n(rst_n),
        .cfg_reg_we(cfg_reg_we), .cfg_reg_addr(cfg_reg_addr), .cfg_wdata(cfg_wdata),
        .ir_err_in(ir_err),
        .rdi_done_bus (rdi_done_bus),
        .rdi_iqeid_bus(rdi_iqeid),
        .iq_en_bus(iq_en_bus),
        .rdi_active_en(rdi_active_en),
        .cfg_rst_pulse(cfg_rst_pulse),
        .rdi_iqsid(csr_rdi_iqsid),
        .rdi_start(csr_rdi_start),
        .intr_out(intr_out),
        .smc_id_out(smc_id_out), .smc_id_valid(smc_id_valid),
        .axi_addr_clr(axi_addr_clr),
        .cfg_rdata(ctrl_cfg_rdata)
    );
    assign ir_err = err_stb | err_stbaxi | err_ldb | err_ldbaxi | err_ds;

    // BMC SLV1 基址 0x8000_0000：端口为绝对地址，wrapper/dispatcher 使用去掉 bit[31:24] 后的本地偏移
    localparam [31:0] SMI_AXI_ADDR_BASE = 32'h8000_0000;
    wire [31:0] s_axi_awaddr_local;
    wire [31:0] s_axi_araddr_local;
    assign s_axi_awaddr_local = s_axi_awaddr - SMI_AXI_ADDR_BASE;
    assign s_axi_araddr_local = s_axi_araddr - SMI_AXI_ADDR_BASE;

    // --- AXI Wrapper ---
    smi_axi_wrapper #( .DATA_WIDTH(DATA_WIDTH) ) u_axi_wrapper (
        .clk(clk), .rst_n(rst_n),
        .awid(s_axi_awid), .awaddr(s_axi_awaddr_local), .awlen({4'b0, s_axi_awlen}), .awsize(s_axi_awsize), .awburst(s_axi_awburst),
        .awlock(2'b00), .awcache(4'b0000), .awprot(3'b000), // Tied off missing sidebands
        .awvalid(s_axi_awvalid), .awready(s_axi_awready),
        .wdata(s_axi_wdata), .wstrb(s_axi_wstrb), .wlast(s_axi_wlast), .wvalid(s_axi_wvalid), .wready(s_axi_wready),
        .bid(s_axi_bid), .bresp(s_axi_bresp), .bvalid(s_axi_bvalid), .bready(s_axi_bready),
        .arid(s_axi_arid), .araddr(s_axi_araddr_local), .arlen({4'b0, s_axi_arlen}), .arsize(s_axi_arsize), .arburst(s_axi_arburst),
        .arlock(2'b00), .arcache(4'b0000), .arprot(3'b000), // Tied off missing sidebands
        .arvalid(s_axi_arvalid), .arready(s_axi_arready),
        .rid(s_axi_rid), .rdata(s_axi_rdata), .rresp(s_axi_rresp), .rlast(s_axi_rlast), .rvalid(s_axi_rvalid), .rready(s_axi_rready),
        .gif_valid(raw_gif_valid), .gif_addr(raw_gif_addr),
        .gif_wdata(raw_gif_wdata), .gif_wstrb(raw_gif_wstrb),
        .gif_write(raw_gif_write), .gif_ready(raw_gif_ready),
        .gif_rvld(gif_rvld), .gif_rdata(cfg_rdata)
    );

    generate
        for (genvar iq_map_i = 0; iq_map_i < SMI_IQ_CNT; iq_map_i = iq_map_i + 1) begin : gen_iq_cru_map
            assign iq_inst_vld[iq_map_i] = iq_cru_o[iq_map_i][0];
            assign iq_inst[iq_map_i]     = iq_cru_o[iq_map_i][136:2];
        end
    endgenerate

    // --- Instruction Queues (SMI_IQ_CNT Instances) ---
    // Explicit mapping covers unique-width instructions (0-27, 92-93).
    // IQ28-66 are the 39 active RtoVR outputs, IQ67 is reserved,
    // IQ68-70 control VIN0/VIN1/VOUT0, and IQ71-91 remain reserved.

    `define SMI_IQ_INST(ID, WRI_OFF, WRI_W, CRD_I, ERR) \
        smi_iq #( \
            .PARA_IQ_ID(ID), .SMI_IQ_AMOUNT(SMI_IQ_CNT), \
            .INSTQ_DEPTH(SMI_IQ_INSTQ_DEPTH), \
            .EXTRA_ADDR(0), \
            .EXTRA_DATA((ID == 14) ? 1 : 0), \
            .WR_DATA_WIDTH((ID == 14) ? 128 : 32), \
            .DATAQ_DEPTH((ID == 14) ? 128 : 8), \
            .PARA_OUTSTANDING_INST_NUM((ID == 93) ? 4 : 0) \
        ) u_iq_``ID ( \
            .clk(clk), .rst_n(smi_rst_n), \
            .cru_o(iq_cru_o[ID]), .inst_id(iq_inst_id[ID]), .inst_rdy(iq_inst_rdy_unused[ID]), \
            .inst_rdy_in(ir_ready_bus), .inst_jump_in(32'h0), \
            .rdi_start(csr_rdi_start && rdi_active_en[ID]), .rdi_iqsid(csr_rdi_iqsid), \
            .rdi_done(rdi_done_dispatch[ID]), .rdi_iqeid(rdi_iqeid[ID*2 +: 2]), \
            .wri_vld(iq_wri_vld[ID]), .wri_addr(iq_wri_addr[ID*SMI_IQ_WRI_ADDR_WIDTH +: SMI_IQ_WRI_ADDR_WIDTH]), \
            .wri_data(iq_wri_data_all[WRI_OFF +: WRI_W]), \
            .wra_data(32'b0), .wra_vld(1'b0), .wra_start(1'b0), .wra_end(1'b0), .wra_iqsid(2'b0), \
            .wra_full(iq_wra_full[ID]), \
            .wrd_vld((ID == 14) ? ds_t_data_vld : 1'b0), .wrd_data((ID == 14) ? ds_t_data_out : 32'b0), \
            .wrd_full(iq_wrd_full[ID]), \
            .crd_i(CRD_I), .err(ERR) \
        );

    `define SMI_IQ_LSU_INST(ID, WRI_OFF, WRI_W, CRD_I, ERR, OS_SIG) \
        smi_iq #( \
            .PARA_IQ_ID(ID), .SMI_IQ_AMOUNT(SMI_IQ_CNT), \
            .INSTQ_DEPTH(SMI_IQ_INSTQ_DEPTH), \
            .EXTRA_ADDR(0), \
            .EXTRA_DATA(0), \
            .WR_DATA_WIDTH(32), \
            .DATAQ_DEPTH(8), \
            .PARA_OUTSTANDING_INST_NUM(4) \
        ) u_iq_``ID ( \
            .clk(clk), .rst_n(smi_rst_n), \
            .cru_o(iq_cru_o[ID]), .inst_id(iq_inst_id[ID]), .inst_rdy(iq_inst_rdy_unused[ID]), \
            .inst_rdy_in(ir_ready_bus), .inst_jump_in(32'h0), \
            .rdi_start(csr_rdi_start && rdi_active_en[ID]), .rdi_iqsid(csr_rdi_iqsid), \
            .rdi_done(rdi_done_dispatch[ID]), .rdi_iqeid(rdi_iqeid[ID*2 +: 2]), \
            .wri_vld(iq_wri_vld[ID]), .wri_addr(iq_wri_addr[ID*SMI_IQ_WRI_ADDR_WIDTH +: SMI_IQ_WRI_ADDR_WIDTH]), \
            .wri_data(iq_wri_data_all[WRI_OFF +: WRI_W]), \
            .wra_data(32'b0), .wra_vld(1'b0), .wra_start(1'b0), .wra_end(1'b0), .wra_iqsid(2'b0), \
            .wra_full(iq_wra_full[ID]), \
            .wrd_vld(1'b0), .wrd_data(32'b0), \
            .wrd_full(iq_wrd_full[ID]), \
            .crd_i(CRD_I), .err(ERR), \
            .outstanding_inst_num(OS_SIG) \
        );

    `SMI_IQ_INST(0, OFF_0, WIDTH_0, 5'b0, iq_err_sink[0])
    `SMI_IQ_INST(1, OFF_1, WIDTH_1, 5'b0, iq_err_sink[1])
    `SMI_IQ_INST(2, OFF_2, WIDTH_2, 5'b0, iq_err_sink[2])
    `SMI_IQ_INST(3, OFF_3, WIDTH_3, 5'b0, iq_err_sink[3])
    `SMI_IQ_INST(4, OFF_4, WIDTH_4, 5'b0, iq_err_sink[4])
    `SMI_IQ_INST(5, OFF_5, WIDTH_5, 5'b0, iq_err_sink[5])
    `SMI_IQ_INST(6, OFF_6, WIDTH_6, 5'b0, iq_err_sink[6])
    `SMI_IQ_INST(7, OFF_7, WIDTH_7, 5'b0, iq_err_sink[7])
    `SMI_IQ_INST(8, OFF_8, WIDTH_8, 5'b0, iq_err_sink[8])
    
    // Final Verification Probe for FPADD Data Integrity (Local variables only)
    always @(posedge clk) begin
        if (iq_wri_vld[8]) begin
            $display("[HW_DEBUG] SMI_TOP saw IQ[8] VLD! Data from TotalBus: %h at OFF:%0d", iq_wri_data_all[OFF_8 +: WIDTH_8], OFF_8);
        end
    end
    
    wire [5:0] crd_stb_iq_i, crd_stbaxi_iq_i, crd_ldb_iq_i, crd_ldbaxi_iq_i;
    assign crd_stb_iq_i = {i_crd_stb[1],i_crd_stb[5:2]};
    assign crd_stbaxi_iq_i = {i_crd_stbaxi[1],i_crd_stbaxi[5:2]};
    assign crd_ldb_iq_i = {i_crd_ldb[1],i_crd_ldb[5:2]};
    assign crd_ldbaxi_iq_i = {i_crd_ldbaxi[1],i_crd_ldbaxi[5:2]};

    `SMI_IQ_INST(9, OFF_9, WIDTH_9, 5'b0, iq_err_sink[9])
    `SMI_IQ_INST(10, OFF_10, WIDTH_10, 5'b0, iq_err_sink[10])
    `SMI_IQ_INST(11, OFF_11, WIDTH_11, 5'b0, iq_err_sink[11])
    `SMI_IQ_INST(12, OFF_12, WIDTH_12, 5'b0, iq_err_sink[12])
    `SMI_IQ_INST(13, OFF_13, WIDTH_13, 5'b0, iq_err_sink[13])
    `SMI_IQ_INST(14, OFF_14, WIDTH_14, 5'b0, iq_err_sink[14])
    `SMI_IQ_INST(15, OFF_15, WIDTH_15, 5'b0, iq_err_sink[15])
    `SMI_IQ_INST(16, OFF_16, WIDTH_16, 5'b0, iq_err_sink[16])
    `SMI_IQ_INST(17, OFF_17, WIDTH_17, 5'b0, iq_err_sink[17])
    `SMI_IQ_INST(18, OFF_18, WIDTH_18, 5'b0, iq_err_sink[18])
    `SMI_IQ_INST(19, OFF_19, WIDTH_19, 5'b0, iq_err_sink[19])
    `SMI_IQ_INST(20, OFF_20, WIDTH_20, 5'b0, iq_err_sink[20])
    `SMI_IQ_INST(21, OFF_21, WIDTH_21, 5'b0, iq_err_sink[21])
    `SMI_IQ_INST(22, OFF_22, WIDTH_22, 5'b0, iq_err_sink[22])
    `SMI_IQ_INST(23, OFF_23, WIDTH_23, 5'b0, iq_err_sink[23])
    `SMI_IQ_LSU_INST(24, OFF_24, WIDTH_24, crd_stb_iq_i,     err_stb,    iq_outstanding_24)
    `SMI_IQ_LSU_INST(25, OFF_25, WIDTH_25, crd_stbaxi_iq_i,  err_stbaxi, iq_outstanding_25)
    `SMI_IQ_LSU_INST(26, OFF_26, WIDTH_26, crd_ldb_iq_i,     err_ldb,    iq_outstanding_26)
    `SMI_IQ_LSU_INST(27, OFF_27, WIDTH_27, crd_ldbaxi_iq_i,  err_ldbaxi, iq_outstanding_27)
    
    genvar idx;
    generate
        for (idx = 28; idx <= 66; idx = idx + 1) begin : gen_iq
            localparam [31:0] B_OFF = OFF_28 + (idx - 28) * WIDTH_RtoVR;
            smi_iq #(
                .PARA_IQ_ID(idx), .SMI_IQ_AMOUNT(SMI_IQ_CNT), .WR_DATA_WIDTH(32),
                .INSTQ_DEPTH(SMI_IQ_INSTQ_DEPTH)
            ) u_iq (
                .clk(clk), .rst_n(smi_rst_n),
                .cru_o(iq_cru_o[idx]), .inst_id(iq_inst_id[idx]), .inst_rdy(iq_inst_rdy_unused[idx]),
                .inst_rdy_in(ir_ready_bus), .inst_jump_in(32'h0),
                .rdi_start(csr_rdi_start && rdi_active_en[idx]), .rdi_iqsid(csr_rdi_iqsid),
                .rdi_done(rdi_done_dispatch[idx]), .rdi_iqeid(rdi_iqeid[idx*2 +: 2]),
                .wri_vld(iq_wri_vld[idx]), .wri_addr(iq_wri_addr[idx*SMI_IQ_WRI_ADDR_WIDTH +: SMI_IQ_WRI_ADDR_WIDTH]),
                .wri_data(iq_wri_data_all[B_OFF +: WIDTH_RtoVR]),
                .wra_data(32'b0), .wra_vld(1'b0), .wra_start(1'b0), .wra_end(1'b0), .wra_iqsid(2'b0),
                .wra_full(iq_wra_full[idx]),
                .wrd_vld(1'b0), .wrd_data(32'b0),
                .wrd_full(iq_wrd_full[idx]),
                .crd_i(5'b0), .err(iq_err_sink[idx])
            );
        end
    endgenerate

    // VIN/VOUT retain the architectural 48-bit packed IQ slot. Their CODE
    // uses bits [5:0]; bit 6 is reserved so dispatcher offsets stay unchanged.
    genvar bridge_idx;
    generate
        for (bridge_idx = 68; bridge_idx <= 70; bridge_idx = bridge_idx + 1) begin : gen_iq_bridge
            localparam [31:0] B_OFF = OFF_28 + (bridge_idx - 28) * WIDTH_RtoVR;
            smi_iq #(
                .PARA_IQ_ID(bridge_idx), .SMI_IQ_AMOUNT(SMI_IQ_CNT), .WR_DATA_WIDTH(32),
                .INSTQ_DEPTH(SMI_IQ_INSTQ_DEPTH)
            ) u_iq (
                .clk(clk), .rst_n(smi_rst_n),
                .cru_o(iq_cru_o[bridge_idx]), .inst_id(iq_inst_id[bridge_idx]), .inst_rdy(iq_inst_rdy_unused[bridge_idx]),
                .inst_rdy_in(ir_ready_bus), .inst_jump_in(32'h0),
                .rdi_start(csr_rdi_start && rdi_active_en[bridge_idx]), .rdi_iqsid(csr_rdi_iqsid),
                .rdi_done(rdi_done_dispatch[bridge_idx]), .rdi_iqeid(rdi_iqeid[bridge_idx*2 +: 2]),
                .wri_vld(iq_wri_vld[bridge_idx]),
                .wri_addr(iq_wri_addr[bridge_idx*SMI_IQ_WRI_ADDR_WIDTH +: SMI_IQ_WRI_ADDR_WIDTH]),
                .wri_data(iq_wri_data_all[B_OFF +: WIDTH_RtoVR]),
                .wra_data(32'b0), .wra_vld(1'b0), .wra_start(1'b0), .wra_end(1'b0), .wra_iqsid(2'b0),
                .wra_full(iq_wra_full[bridge_idx]),
                .wrd_vld(1'b0), .wrd_data(32'b0),
                .wrd_full(iq_wrd_full[bridge_idx]),
                .crd_i(5'b0), .err(iq_err_sink[bridge_idx])
            );
        end
    endgenerate

    // IQ67 is reserved_out_39; IQ71-91 have no consumer.
    // Keep all architectural, debug, and completion buses fully driven.
    genvar stub_idx;
    generate
        for (stub_idx = 67; stub_idx <= 91; stub_idx = stub_idx + 1) begin : gen_iq_stub
            if ((stub_idx == 67) || (stub_idx >= 71)) begin : gen_reserved
                assign iq_cru_o[stub_idx]           = 137'd0;
                assign iq_inst_id[stub_idx]         = 6'd0;
                assign iq_inst_rdy_unused[stub_idx] = 1'b0;
                assign rdi_done_dispatch[stub_idx]  = 1'b0;
                assign rdi_iqeid[stub_idx*2 +: 2]   = 2'd0;
                assign iq_wra_full[stub_idx]        = 1'b0;
                assign iq_wrd_full[stub_idx]        = 1'b0;
                assign iq_err_sink[stub_idx]        = 1'b0;
            end
        end
    endgenerate

    `SMI_IQ_LSU_INST(92, OFF_92, WIDTH_92, crd_ds_iq_i, err_ds, iq_outstanding_92)
    `SMI_IQ_INST(93, OFF_93, WIDTH_93, 5'b0, err_ds_t)

    // LSU IQ: delay rdi_done until outstanding_inst_num drains to zero
    smi_iq_lsu_complete u_lsu_complete_24 (
        .clk(clk), .rst_n(smi_rst_n),
        .rdi_done_dispatch(rdi_done_dispatch[24]),
        .outstanding_inst_num(iq_outstanding_24),
        .rdi_done_out(rdi_done_bus[24])
    );
    smi_iq_lsu_complete u_lsu_complete_25 (
        .clk(clk), .rst_n(smi_rst_n),
        .rdi_done_dispatch(rdi_done_dispatch[25]),
        .outstanding_inst_num(iq_outstanding_25),
        .rdi_done_out(rdi_done_bus[25])
    );
    smi_iq_lsu_complete u_lsu_complete_26 (
        .clk(clk), .rst_n(smi_rst_n),
        .rdi_done_dispatch(rdi_done_dispatch[26]),
        .outstanding_inst_num(iq_outstanding_26),
        .rdi_done_out(rdi_done_bus[26])
    );
    smi_iq_lsu_complete u_lsu_complete_27 (
        .clk(clk), .rst_n(smi_rst_n),
        .rdi_done_dispatch(rdi_done_dispatch[27]),
        .outstanding_inst_num(iq_outstanding_27),
        .rdi_done_out(rdi_done_bus[27])
    );
    smi_iq_lsu_complete u_lsu_complete_92 (
        .clk(clk), .rst_n(smi_rst_n),
        .rdi_done_dispatch(rdi_done_dispatch[92]),
        .outstanding_inst_num(iq_outstanding_92),
        .rdi_done_out(rdi_done_bus[92])
    );

    genvar gi_rdi_done;
    generate
        for (gi_rdi_done = 0; gi_rdi_done < SMI_IQ_CNT; gi_rdi_done = gi_rdi_done + 1) begin : gen_rdi_done_bypass
            if ((gi_rdi_done != 24) && (gi_rdi_done != 25) && (gi_rdi_done != 26) &&
                (gi_rdi_done != 27) && (gi_rdi_done != 92)) begin : gen_rdi_done_bypass_lane
                assign rdi_done_bus[gi_rdi_done] = rdi_done_dispatch[gi_rdi_done];
            end
        end
    endgenerate

    // DS_T CRI (declare before u_ds_t — avoid implicit wire; TB may force ds_t_cri_r)
    reg [4:0] ds_t_cri_r;

    // --- DS_T Integration (AIACC ISA v0.4.19 SMI_DS_T) ---
    smi_ds_t u_ds_t (
        .clk(clk),
        .rst_n(smi_rst_n),
        .i_crd_shiftdn(i_crd_shiftdn),
        .cri_ds_t(ds_t_cri_r),
        .data_out(ds_t_data_out),
        .data_out_vld(ds_t_data_vld),
        .inst_done(ds_t_inst_done)
    );


    // ==========================================================================
    // CRU Interface Mapping (To SMC.sv)
    // ==========================================================================

    // CRU outputs: registered on posedge clk (async rst_n), 1-cycle after IQ bus
    reg `W_RANGE(`CRU_INTADD_W)           o_cru_intadd_r;
    reg `W_RANGE(`CRU_INT8TOFP16_W)       o_cru_int8tofp16_r;
    reg `W_RANGE(`CRU_FP16MUL_W)          o_cru_fp16mul_r;
    reg `W_RANGE(`CRU_FP16MUL_S0123_W)    o_cru_fp16mul_s0123_r;
    reg `W_RANGE(`CRU_FP16MUL_S4567_W)    o_cru_fp16mul_s4567_r;
    reg `W_RANGE(`CRU_FP32ADDTREE5TO1_W)  o_cru_fp32addtree5to1_r;
    reg `W_RANGE(`CRU_FP32ADDTREE8TO1_W)  o_cru_fp32addtree8to1_r;
    reg `W_RANGE(`CRU_FPMUL_W)            o_cru_fpmul_r;
    reg `W_RANGE(`CRU_FPADD_W)            o_cru_fpadd_r;
    reg `W_RANGE(`CRU_FPTOFP_W)           o_cru_fptofp_r;
    reg `W_RANGE(`CRU_INTTOINT_W)         o_cru_inttoint_r;
    reg `W_RANGE(`CRU_FPTOINT_W)          o_cru_fptoint_r;
    reg `W_RANGE(`CRU_INTTOFP_W)          o_cru_inttofp_r;
    reg `W_RANGE(`CRU_LOGIC_W)            o_cru_logic_r;
    reg `W_RANGE(`CRU_SHIFTUP_IQ_W)       o_cru_shiftup_r;
    reg `W_RANGE(`CRU_SHIFTDN_CTRL_W)       o_cru_shiftdn_r;
    reg `W_RANGE(`CRU_URRD_W)             o_cru_urrd0_r;
    reg `W_RANGE(`CRU_URRD_W)             o_cru_urrd1_r;
    reg `W_RANGE(`CRU_URRD_W)             o_cru_urrd2_r;
    reg `W_RANGE(`CRU_URRD_W)             o_cru_urrd3_r;
    reg `W_RANGE(`CRU_URWR_W)             o_cru_urwr0_r;
    reg `W_RANGE(`CRU_URWR_W)             o_cru_urwr1_r;
    reg `W_RANGE(`CRU_URWR_W)             o_cru_urwr2_r;
    reg `W_RANGE(`CRU_URWR_W)             o_cru_urwr3_r;
    reg `W_RANGE(`CRU_STB_W)              o_cru_stb_r;
    reg `W_RANGE(`CRU_STB_AXI_W)          o_cru_stb_axi_r;
    reg `W_RANGE(`CRU_LDB_W)              o_cru_ldb_r;
    reg `W_RANGE(`CRU_LDB_AXI_W)          o_cru_ldb_axi_r;
    reg `W_RANGE(`CRU_RTOVR_W)            o_cru_rtovr_r;
    reg `W_RANGE(`CRU_DS_W)               o_cru_ds_r;
    reg `W_RANGE(`CRU_VIN_W)              o_cru_vin0_r;
    reg `W_RANGE(`CRU_VIN_W)              o_cru_vin1_r;
    reg `W_RANGE(`CRU_VOUT_W)             o_cru_vout0_r;
    integer cru_rtovr_i;
    assign o_cru_intadd           = o_cru_intadd_r;
    assign o_cru_int8tofp16       = o_cru_int8tofp16_r;
    assign o_cru_fp16mul          = o_cru_fp16mul_r;
    assign o_cru_fp16mul_s0123    = o_cru_fp16mul_s0123_r;
    assign o_cru_fp16mul_s4567    = o_cru_fp16mul_s4567_r;
    assign o_cru_fp32addtree5to1  = o_cru_fp32addtree5to1_r;
    assign o_cru_fp32addtree8to1  = o_cru_fp32addtree8to1_r;
    assign o_cru_fpmul            = o_cru_fpmul_r;
    assign o_cru_fpadd            = o_cru_fpadd_r;
    assign o_cru_fptofp           = o_cru_fptofp_r;
    assign o_cru_inttoint         = o_cru_inttoint_r;
    assign o_cru_fptoint          = o_cru_fptoint_r;
    assign o_cru_inttofp          = o_cru_inttofp_r;
    assign o_cru_logic            = o_cru_logic_r;
    assign o_cru_shiftup          = o_cru_shiftup_r;
    assign o_cru_shiftdn          = o_cru_shiftdn_r;
    assign o_cru_urrd0            = o_cru_urrd0_r;
    assign o_cru_urrd1            = o_cru_urrd1_r;
    assign o_cru_urrd2            = o_cru_urrd2_r;
    assign o_cru_urrd3            = o_cru_urrd3_r;
    assign o_cru_urwr0            = o_cru_urwr0_r;
    assign o_cru_urwr1            = o_cru_urwr1_r;
    assign o_cru_urwr2            = o_cru_urwr2_r;
    assign o_cru_urwr3            = o_cru_urwr3_r;
    assign o_cru_stb              = o_cru_stb_r;
    assign o_cru_stb_axi          = o_cru_stb_axi_r;
    assign o_cru_ldb              = o_cru_ldb_r;
    assign o_cru_ldb_axi          = o_cru_ldb_axi_r;
    assign o_cru_rtovr            = o_cru_rtovr_r;
    assign o_cru_ds               = o_cru_ds_r;
    assign o_cru_vin0             = o_cru_vin0_r;
    assign o_cru_vin1             = o_cru_vin1_r;
    assign o_cru_vout0            = o_cru_vout0_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_cru_intadd_r           <= {`CRU_INTADD_W{1'b0}};
            o_cru_int8tofp16_r       <= {`CRU_INT8TOFP16_W{1'b0}};
            o_cru_fp16mul_r          <= {`CRU_FP16MUL_W{1'b0}};
            o_cru_fp16mul_s0123_r    <= {`CRU_FP16MUL_S0123_W{1'b0}};
            o_cru_fp16mul_s4567_r    <= {`CRU_FP16MUL_S4567_W{1'b0}};
            o_cru_fp32addtree5to1_r  <= {`CRU_FP32ADDTREE5TO1_W{1'b0}};
            o_cru_fp32addtree8to1_r  <= {`CRU_FP32ADDTREE8TO1_W{1'b0}};
            o_cru_fpmul_r            <= {`CRU_FPMUL_W{1'b0}};
            o_cru_fpadd_r            <= {`CRU_FPADD_W{1'b0}};
            o_cru_fptofp_r           <= {`CRU_FPTOFP_W{1'b0}};
            o_cru_inttoint_r         <= {`CRU_INTTOINT_W{1'b0}};
            o_cru_fptoint_r          <= {`CRU_FPTOINT_W{1'b0}};
            o_cru_inttofp_r          <= {`CRU_INTTOFP_W{1'b0}};
            o_cru_logic_r            <= {`CRU_LOGIC_W{1'b0}};
            o_cru_shiftup_r          <= {`CRU_SHIFTUP_IQ_W{1'b0}};
            o_cru_shiftdn_r          <= {`CRU_SHIFTDN_CTRL_W{1'b0}};
            o_cru_urrd0_r            <= {`CRU_URRD_W{1'b0}};
            o_cru_urrd1_r            <= {`CRU_URRD_W{1'b0}};
            o_cru_urrd2_r            <= {`CRU_URRD_W{1'b0}};
            o_cru_urrd3_r            <= {`CRU_URRD_W{1'b0}};
            o_cru_urwr0_r            <= {`CRU_URWR_W{1'b0}};
            o_cru_urwr1_r            <= {`CRU_URWR_W{1'b0}};
            o_cru_urwr2_r            <= {`CRU_URWR_W{1'b0}};
            o_cru_urwr3_r            <= {`CRU_URWR_W{1'b0}};
            o_cru_stb_r              <= {`CRU_STB_W{1'b0}};
            o_cru_stb_axi_r          <= {`CRU_STB_AXI_W{1'b0}};
            o_cru_ldb_r              <= {`CRU_LDB_W{1'b0}};
            o_cru_ldb_axi_r          <= {`CRU_LDB_AXI_W{1'b0}};
            o_cru_rtovr_r            <= {`CRU_RTOVR_W{1'b0}};
            o_cru_ds_r               <= {`CRU_DS_W{1'b0}};
            ds_t_cri_r               <= 5'b0;
            o_cru_vin0_r             <= {`CRU_VIN_W{1'b0}};
            o_cru_vin1_r             <= {`CRU_VIN_W{1'b0}};
            o_cru_vout0_r            <= {`CRU_VOUT_W{1'b0}};
        end else begin
            o_cru_intadd_r           <= iq_inst_vld[0]  ? iq_inst[0][`CRU_INTADD_W-1:0] : {`CRU_INTADD_W{1'b0}};
            o_cru_int8tofp16_r       <= iq_inst_vld[1]  ? iq_inst[1][`CRU_INT8TOFP16_W-1:0] : {`CRU_INT8TOFP16_W{1'b0}};
            o_cru_fp16mul_r          <= iq_inst_vld[2]  ? iq_inst[2][`CRU_FP16MUL_W-1:0] : {`CRU_FP16MUL_W{1'b0}};
            o_cru_fp16mul_s0123_r    <= iq_inst_vld[3]  ? iq_inst[3][`CRU_FP16MUL_S0123_W-1:0] : {`CRU_FP16MUL_S0123_W{1'b0}};
            o_cru_fp16mul_s4567_r    <= iq_inst_vld[4]  ? iq_inst[4][`CRU_FP16MUL_S4567_W-1:0] : {`CRU_FP16MUL_S4567_W{1'b0}};
            o_cru_fp32addtree5to1_r  <= iq_inst_vld[5]  ? iq_inst[5][`CRU_FP32ADDTREE5TO1_W-1:0] : {`CRU_FP32ADDTREE5TO1_W{1'b0}};
            o_cru_fp32addtree8to1_r  <= iq_inst_vld[6]  ? iq_inst[6][`CRU_FP32ADDTREE8TO1_W-1:0] : {`CRU_FP32ADDTREE8TO1_W{1'b0}};
            o_cru_fpmul_r            <= iq_inst_vld[7]  ? iq_inst[7][`CRU_FPMUL_W-1:0] : {`CRU_FPMUL_W{1'b0}};
            o_cru_fpadd_r            <= iq_inst_vld[8]  ? iq_inst[8][`CRU_FPADD_W-1:0] : {`CRU_FPADD_W{1'b0}};
            o_cru_fptofp_r           <= iq_inst_vld[9]  ? iq_inst[9][`CRU_FPTOFP_W-1:0] : {`CRU_FPTOFP_W{1'b0}};
            o_cru_inttoint_r         <= iq_inst_vld[10] ? iq_inst[10][`CRU_INTTOINT_W-1:0] : {`CRU_INTTOINT_W{1'b0}};
            o_cru_fptoint_r          <= iq_inst_vld[11] ? iq_inst[11][`CRU_FPTOINT_W-1:0] : {`CRU_FPTOINT_W{1'b0}};
            o_cru_inttofp_r          <= iq_inst_vld[12] ? iq_inst[12][`CRU_INTTOFP_W-1:0] : {`CRU_INTTOFP_W{1'b0}};
            o_cru_logic_r            <= iq_inst_vld[13] ? iq_inst[13][`CRU_LOGIC_W-1:0] : {`CRU_LOGIC_W{1'b0}};
            o_cru_shiftup_r          <= iq_inst_vld[14] ? iq_inst[14][`CRU_SHIFTUP_IQ_W-1:0] : {`CRU_SHIFTUP_IQ_W{1'b0}};
            o_cru_shiftdn_r          <= iq_inst_vld[15] ? iq_inst[15][`CRU_SHIFTDN_CTRL_W-1:0] : {`CRU_SHIFTDN_CTRL_W{1'b0}};
            o_cru_urrd0_r            <= iq_inst_vld[16] ? iq_inst[16][`CRU_URRD_W-1:0] : {`CRU_URRD_W{1'b0}};
            o_cru_urrd1_r            <= iq_inst_vld[17] ? iq_inst[17][`CRU_URRD_W-1:0] : {`CRU_URRD_W{1'b0}};
            o_cru_urrd2_r            <= iq_inst_vld[18] ? iq_inst[18][`CRU_URRD_W-1:0] : {`CRU_URRD_W{1'b0}};
            o_cru_urrd3_r            <= iq_inst_vld[19] ? iq_inst[19][`CRU_URRD_W-1:0] : {`CRU_URRD_W{1'b0}};
            o_cru_urwr0_r            <= iq_inst_vld[20] ? iq_inst[20][`CRU_URWR_W-1:0] : {`CRU_URWR_W{1'b0}};
            o_cru_urwr1_r            <= iq_inst_vld[21] ? iq_inst[21][`CRU_URWR_W-1:0] : {`CRU_URWR_W{1'b0}};
            o_cru_urwr2_r            <= iq_inst_vld[22] ? iq_inst[22][`CRU_URWR_W-1:0] : {`CRU_URWR_W{1'b0}};
            o_cru_urwr3_r            <= iq_inst_vld[23] ? iq_inst[23][`CRU_URWR_W-1:0] : {`CRU_URWR_W{1'b0}};
            o_cru_stb_r              <= iq_inst_vld[24] ? iq_inst[24][`CRU_STB_W-1:0] : {`CRU_STB_W{1'b0}};
            o_cru_stb_axi_r          <= iq_inst_vld[25] ? iq_inst[25][`CRU_STB_AXI_W-1:0] : {`CRU_STB_AXI_W{1'b0}};
            o_cru_ldb_r              <= iq_inst_vld[26] ? iq_inst[26][`CRU_LDB_W-1:0] : {`CRU_LDB_W{1'b0}};
            o_cru_ldb_axi_r          <= iq_inst_vld[27] ? iq_inst[27][`CRU_LDB_AXI_W-1:0] : {`CRU_LDB_AXI_W{1'b0}};
            o_cru_ds_r               <= iq_inst_vld[92] ? iq_inst[92][`CRU_DS_W-1:0] : {`CRU_DS_W{1'b0}};
            ds_t_cri_r               <= iq_inst_vld[93] ? iq_inst[93][`CRI_DS_T_W-1:0] : {`CRI_DS_T_W{1'b0}};
            o_cru_vin0_r             <= iq_inst_vld[68] ? iq_inst[68][`CRU_VIN_W-1:0] : {`CRU_VIN_W{1'b0}};
            o_cru_vin1_r             <= iq_inst_vld[69] ? iq_inst[69][`CRU_VIN_W-1:0] : {`CRU_VIN_W{1'b0}};
            o_cru_vout0_r            <= iq_inst_vld[70] ? iq_inst[70][`CRU_VOUT_W-1:0] : {`CRU_VOUT_W{1'b0}};
            for (cru_rtovr_i = 0; cru_rtovr_i < 40; cru_rtovr_i = cru_rtovr_i + 1)
                o_cru_rtovr_r[cru_rtovr_i*`RTOVR_BITS_PER_OUT +: `RTOVR_BITS_PER_OUT] <=
                    iq_inst_vld[28+cru_rtovr_i] ? iq_inst[28+cru_rtovr_i][`RTOVR_BITS_PER_OUT-1:0] : {`RTOVR_BITS_PER_OUT{1'b0}};
        end
    end

    // [CP4_GRAD]    // CP4: Graduation (SMI -> SMC)
    always @(posedge clk) begin
        if (o_cru_fpadd[0]) begin // vld bit for FPADD
            $display("[SMI_TOP] %t | CP4: SMI-EXIT [Graduation] | CODE=%h (vld=%b, prec=%b, sub=%b, smc_id=%h)", 
                     $time, o_cru_fpadd, o_cru_fpadd[0], o_cru_fpadd[1], o_cru_fpadd[4], o_cru_fpadd[9:5]);
        end
    end

endmodule
