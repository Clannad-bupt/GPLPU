
/*****************************************************************************
** Project  :  AIACC NPU                                                     **
******************************************************************************
** File name:  smi_ctrl_regs.v                                               **
** Designer :  AI-Assisted                                                   **
******************************************************************************
** Module Description:                                                       **
** SMI_CTRL_REGS - SMI Control Register Bank (AIACC ISA v0.4.19 §5.4.2.1).   **
**                                                                           **
** Register Map:                                                             **
**   0x000 (cfg):         cfg_en[0], cfg_rst[1]                             **
**   0x004 (int):         intr[0], int_err[1], int_clr[7],                  **
**                        intid_hw[15:8], intid_sw[23:16]                    **
**   0x008 (smc_id):      SMC ID shift chain (WO)                           **
**   0x010-0x01C:         smi_iq_en0..3                                      **
**   0x020 (smi_iq_start): smi_iq_sid[9:8], smi_iq_start[0] WU               **
**   0x024 (smi_iq_done):  smi_iq_eid[9:8], smi_iq_done[0]                  **
**   0x080 (rtl_version):  RTL version RO (extension)                        **
******************************************************************************
** Revision        Date            By               Reason                  **
** ------------   ------------   ------------      ------------            **
**     1.0         2026-03-09     AI-Assisted        Creation               **
**     2.0         2026-06-10     AI-Assisted        v0.4.19 alignment       **
******************************************************************************
******************************************************************************
** This file has been provided pursuant to a License Agreement containing   **
** restrictions on its use. This data contains valuable trade secrets       **
** and proprietary information of InchiTech and is protected                **
*****************************************************************************/
// $Revision: 2.0 $

`timescale 1ns/1ps

module smi_ctrl_regs #(
    parameter PARAM_SMC_NUM      = 4,
    parameter PARAM_SMC_ID_W     = 5,
    parameter PARAM_SMI_IQ_CNT   = 128,
    parameter [31:0] PARAM_RTL_VERSION = 32'h0004_2100
) (/*AUTOARG*/
/******************************************************** INPUTS **************************************************************/
    input  wire                          clk,
    input  wire                          rst_n,

    input  wire                          cfg_reg_we,
    input  wire [11:0]                   cfg_reg_addr,
    input  wire [31:0]                   cfg_wdata,

    input  wire                          ir_err_in,
    input  wire [PARAM_SMI_IQ_CNT-1:0]   rdi_done_bus,
    input  wire [PARAM_SMI_IQ_CNT*2-1:0] rdi_iqeid_bus,

/******************************************************** OUTPUTS *************************************************************/
    output wire                          cfg_en,
    output reg                           cfg_rst_pulse,
    output reg  [127:0]                  iq_en_bus,
    output reg  [127:0]                  rdi_active_en,

    output reg  [1:0]                    rdi_iqsid,
    output reg                           rdi_start,

    output wire                          intr_out,

    output wire [PARAM_SMC_ID_W-1:0]     smc_id_out,
    output reg                           smc_id_valid,

    output wire                          axi_addr_clr,
    output wire [127:0]                  cfg_rdata
);

// ============================================================================
// Register Address Decodes
// ============================================================================
localparam ADDR_CFG          = 12'h000;
localparam ADDR_INT          = 12'h004;
localparam ADDR_SMC_ID       = 12'h008;
localparam ADDR_IQ_EN_0      = 12'h010;
localparam ADDR_IQ_EN_1      = 12'h014;
localparam ADDR_IQ_EN_2      = 12'h018;
localparam ADDR_IQ_EN_3      = 12'h01C;
localparam ADDR_SMI_IQ_START = 12'h020;
localparam ADDR_SMI_IQ_DONE  = 12'h024;
localparam ADDR_RTL_VERSION  = 12'h080;

localparam START_Q_DEPTH     = 4;

localparam [127:0] IQ_EN_IQ_MASK = {
    {(128 - PARAM_SMI_IQ_CNT){1'b0}},
    {PARAM_SMI_IQ_CNT{1'b1}}
};

// ============================================================================
// cfg (0x000)
// ============================================================================
reg        cfg_en_r;

assign cfg_en = cfg_en_r;

// ============================================================================
// int (0x004)
// ============================================================================
reg [7:0]  intid_hw_r;
reg [7:0]  intid_sw_r;
reg        int_err_r;

reg        ir_err_in_d1;
wire       ir_err_evt;
wire       intr_ro;
wire       int_q_full;

assign ir_err_evt  = ir_err_in & ~ir_err_in_d1;
assign intr_ro     = (intid_hw_r != intid_sw_r);
assign int_q_full  = ((intid_hw_r + 8'd1) == intid_sw_r);
assign intr_out    = intr_ro;

// ============================================================================
// smi_iq_done visible regs (0x024)
// ============================================================================
reg [1:0]  rdi_iqsid_r;
reg [1:0]  smi_iq_eid_r;
reg        smi_iq_done_r;

assign axi_addr_clr = smi_iq_done_r;

// ============================================================================
// RDI glue — START queue + batch completion
// ============================================================================
reg [127:0] start_q_en  [0:START_Q_DEPTH-1];
reg [1:0]   start_q_sid [0:START_Q_DEPTH-1];
reg [2:0]   start_cnt;
reg [1:0]   start_rd_ptr;
reg [1:0]   start_wr_ptr;

reg         glue_busy;
reg [127:0] active_en_r;
reg [1:0]   active_sid_r;
reg [PARAM_SMI_IQ_CNT-1:0] done_bitmap;

reg         start_q_full_evt;

wire [PARAM_SMI_IQ_CNT-1:0] active_en_iq;
wire [PARAM_SMI_IQ_CNT-1:0] done_match;
wire [PARAM_SMI_IQ_CNT-1:0] done_bitmap_next;
wire                        batch_done;

assign rdi_active_en = active_en_r;
assign active_en_iq  = active_en_r[PARAM_SMI_IQ_CNT-1:0];

genvar gi;
generate
    for (gi = 0; gi < PARAM_SMI_IQ_CNT; gi = gi + 1) begin : gen_done_match
        assign done_match[gi] = rdi_done_bus[gi]
                             && active_en_r[gi]
                             && (rdi_iqeid_bus[gi*2 +: 2] == active_sid_r);
    end
endgenerate

assign done_bitmap_next = done_bitmap | done_match;
assign batch_done = glue_busy
                 && (|active_en_iq)
                 && (done_bitmap_next == active_en_iq);

// ============================================================================
// SMC ID Shift Register (0x008)
// ============================================================================
reg [PARAM_SMC_ID_W-1:0]     smc_id_shift_r [0:PARAM_SMC_NUM-1];
reg [$clog2(PARAM_SMC_NUM):0] smc_id_wr_cnt_r;

assign smc_id_out = smc_id_shift_r[0];

// ============================================================================
// CSR write edge guard
// ============================================================================
reg r_cfg_reg_we_d1;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        r_cfg_reg_we_d1 <= 1'b0;
    else
        r_cfg_reg_we_d1 <= cfg_reg_we;
end

wire cfg_we_rise = cfg_reg_we && !r_cfg_reg_we_d1;

// ============================================================================
// Soft reset — cfg_rst[1] RWC clears all mutable CSR/glue state
// ============================================================================
integer qi;
integer si;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        cfg_en_r         <= 1'b0;
        cfg_rst_pulse    <= 1'b0;
        intid_hw_r       <= 8'd0;
        intid_sw_r       <= 8'd0;
        int_err_r        <= 1'b0;
        ir_err_in_d1     <= 1'b0;
        iq_en_bus        <= 128'd0;
        rdi_iqsid_r      <= 2'd0;
        rdi_iqsid        <= 2'd0;
        rdi_start        <= 1'b0;
        smi_iq_eid_r     <= 2'd0;
        smi_iq_done_r    <= 1'b0;
        active_en_r      <= 128'd0;
        active_sid_r     <= 2'd0;
        glue_busy        <= 1'b0;
        done_bitmap      <= {PARAM_SMI_IQ_CNT{1'b0}};
        start_q_full_evt <= 1'b0;
        start_cnt        <= 3'd0;
        start_rd_ptr     <= 2'd0;
        start_wr_ptr     <= 2'd0;
        smc_id_valid     <= 1'b0;
        smc_id_wr_cnt_r  <= {($clog2(PARAM_SMC_NUM)+1){1'b0}};
        for (qi = 0; qi < START_Q_DEPTH; qi = qi + 1) begin
            start_q_en[qi]  <= 128'd0;
            start_q_sid[qi] <= 2'd0;
        end
        for (si = 0; si < PARAM_SMC_NUM; si = si + 1)
            smc_id_shift_r[si] <= {PARAM_SMC_ID_W{1'b0}};
    end else begin
        cfg_rst_pulse    <= 1'b0;
        rdi_start        <= 1'b0;
        start_q_full_evt <= 1'b0;
        smc_id_valid     <= 1'b0;

        // --- cfg_rst: single-cycle pulse + full mutable-state clear ---
        if (cfg_we_rise && (cfg_reg_addr == ADDR_CFG) && cfg_wdata[1]) begin
            cfg_rst_pulse    <= 1'b1;
            cfg_en_r         <= 1'b0;
            intid_hw_r       <= 8'd0;
            intid_sw_r       <= 8'd0;
            int_err_r        <= 1'b0;
            ir_err_in_d1     <= 1'b0;
            iq_en_bus        <= 128'd0;
            rdi_iqsid_r      <= 2'd0;
            rdi_iqsid        <= 2'd0;
            smi_iq_eid_r     <= 2'd0;
            smi_iq_done_r    <= 1'b0;
            active_en_r      <= 128'd0;
            active_sid_r     <= 2'd0;
            glue_busy        <= 1'b0;
            done_bitmap      <= {PARAM_SMI_IQ_CNT{1'b0}};
            start_cnt        <= 3'd0;
            start_rd_ptr     <= 2'd0;
            start_wr_ptr     <= 2'd0;
            smc_id_wr_cnt_r  <= {($clog2(PARAM_SMC_NUM)+1){1'b0}};
            for (qi = 0; qi < START_Q_DEPTH; qi = qi + 1) begin
                start_q_en[qi]  <= 128'd0;
                start_q_sid[qi] <= 2'd0;
            end
            for (si = 0; si < PARAM_SMC_NUM; si = si + 1)
                smc_id_shift_r[si] <= {PARAM_SMC_ID_W{1'b0}};
        end else begin
            ir_err_in_d1 <= ir_err_in;

            // --- INT register ---
            if (cfg_reg_we && (cfg_reg_addr == ADDR_INT)) begin
                if (cfg_wdata[7]) begin
                    int_err_r  <= 1'b0;
                    intid_hw_r <= 8'd0;
                    intid_sw_r <= 8'd0;
                end else if (cfg_wdata[1])
                    int_err_r <= 1'b0;
                intid_sw_r <= cfg_wdata[23:16];
            end

            if (start_q_full_evt)
                int_err_r <= 1'b1;

            if (cfg_en_r && (ir_err_evt || batch_done)) begin
                if (int_q_full)
                    int_err_r <= 1'b1;
                else
                    intid_hw_r <= intid_hw_r + 8'd1;
            end

            // --- RDI glue: done tracking ---
            if (glue_busy && !batch_done)
                done_bitmap <= done_bitmap_next;

            if (batch_done) begin
                smi_iq_done_r <= 1'b1;
                smi_iq_eid_r  <= active_sid_r;
                glue_busy     <= 1'b0;
                active_en_r   <= 128'd0;
                done_bitmap   <= {PARAM_SMI_IQ_CNT{1'b0}};
                if (start_cnt != 3'd0) begin
                    start_cnt    <= start_cnt - 3'd1;
                    start_rd_ptr <= start_rd_ptr + 2'd1;
                end
            end

            if (!glue_busy && (start_cnt != 3'd0)) begin
                active_en_r   <= start_q_en[start_rd_ptr] & IQ_EN_IQ_MASK;
                active_sid_r  <= start_q_sid[start_rd_ptr];
                rdi_iqsid     <= start_q_sid[start_rd_ptr];
                glue_busy     <= 1'b1;
                smi_iq_done_r <= 1'b0;
                done_bitmap   <= {PARAM_SMI_IQ_CNT{1'b0}};
                rdi_start     <= 1'b1;
            end else if (!glue_busy)
                rdi_iqsid <= rdi_iqsid_r;

            // --- CSR writes (rising-edge guarded) ---
            if (cfg_we_rise) begin
                case (cfg_reg_addr)
                    ADDR_CFG: begin
                        cfg_en_r <= cfg_wdata[0];
                    end
                    ADDR_IQ_EN_0: iq_en_bus[31:0]   <= cfg_wdata & IQ_EN_IQ_MASK[31:0];
                    ADDR_IQ_EN_1: iq_en_bus[63:32]  <= cfg_wdata & IQ_EN_IQ_MASK[63:32];
                    ADDR_IQ_EN_2: iq_en_bus[95:64]  <= cfg_wdata & IQ_EN_IQ_MASK[95:64];
                    ADDR_IQ_EN_3: iq_en_bus[127:96] <= cfg_wdata & IQ_EN_IQ_MASK[127:96];
                    ADDR_SMI_IQ_START: begin
                        rdi_iqsid_r <= cfg_wdata[9:8];
                        if (cfg_wdata[0] && cfg_en_r) begin
                            if (start_cnt == 3'd4) begin
                                start_q_full_evt <= 1'b1;
                            end else begin
                                start_q_en[start_wr_ptr]  <= iq_en_bus & IQ_EN_IQ_MASK;
                                start_q_sid[start_wr_ptr] <= cfg_wdata[9:8];
                                start_wr_ptr              <= start_wr_ptr + 2'd1;
                                start_cnt                 <= start_cnt + 3'd1;
                            end
                        end
                    end
                    ADDR_SMI_IQ_DONE: begin
                        smi_iq_eid_r  <= cfg_wdata[9:8];
                        smi_iq_done_r <= cfg_wdata[0];
                    end
                    default: ;
                endcase
            end

            // --- SMC ID shift (any write beat) ---
            if (cfg_reg_we && (cfg_reg_addr == ADDR_SMC_ID)) begin
                for (si = PARAM_SMC_NUM - 1; si > 0; si = si - 1)
                    smc_id_shift_r[si] <= smc_id_shift_r[si-1];
                smc_id_shift_r[0] <= cfg_wdata[PARAM_SMC_ID_W-1:0];
                smc_id_wr_cnt_r   <= smc_id_wr_cnt_r + 1'b1;
                if (smc_id_wr_cnt_r == PARAM_SMC_NUM - 1)
                    smc_id_valid <= 1'b1;
            end
        end
    end
end

// ============================================================================
// Combinational read
// ============================================================================
reg [31:0] cfg_rdata_word;

always @(*) begin
    case (cfg_reg_addr[11:0])
        ADDR_CFG:          cfg_rdata_word = {30'd0, 1'b0, cfg_en_r};
        // v0.4.19 §5.4.2.1: intr[0] int_err[1] int_clr[7] intid_hw[15:8] intid_sw[23:16]
        ADDR_INT:          cfg_rdata_word = {8'd0, intid_sw_r, intid_hw_r, 5'd0, 1'b0, int_err_r, intr_ro};
        ADDR_IQ_EN_0:      cfg_rdata_word = iq_en_bus[31:0];
        ADDR_IQ_EN_1:      cfg_rdata_word = iq_en_bus[63:32];
        ADDR_IQ_EN_2:      cfg_rdata_word = iq_en_bus[95:64];
        ADDR_IQ_EN_3:      cfg_rdata_word = iq_en_bus[127:96];
        ADDR_SMI_IQ_START: cfg_rdata_word = {22'd0, rdi_iqsid_r, 7'd0, 1'b0};
        ADDR_SMI_IQ_DONE:  cfg_rdata_word = {22'd0, smi_iq_eid_r, 6'd0, smi_iq_done_r};
        ADDR_RTL_VERSION:  cfg_rdata_word = PARAM_RTL_VERSION;
        default:           cfg_rdata_word = 32'd0;
    endcase
end

assign cfg_rdata = (cfg_reg_addr[3:2] == 2'b00) ? {96'd0, cfg_rdata_word} :
                   (cfg_reg_addr[3:2] == 2'b01) ? {64'd0, cfg_rdata_word, 32'd0} :
                   (cfg_reg_addr[3:2] == 2'b10) ? {32'd0, cfg_rdata_word, 64'd0} :
                                                  {cfg_rdata_word, 96'd0};

endmodule
