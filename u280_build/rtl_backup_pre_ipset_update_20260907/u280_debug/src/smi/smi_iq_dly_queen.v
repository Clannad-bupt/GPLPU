//=========================================================================
// Project:     AIACC
// File:        smi_iq_dly_queen.v
// Module:      smi_iq_dly_queen
// Author:      zhuzhenglong
// Email:       zhuzhenglong@inchitech.com
// Created:     2026-1-9
// Modified:    2025-1-9
// Version:     v0.1
//=========================================================================

// Description:
// 

// Parameters:
// - 

//=========================================================================
// Revision History:
// v0.1 - 2026-1-9  - Initial version
//
//=========================================================================
`timescale 1ns/1ps

module smi_iq_dly_queen #(
    parameter  PARA_IQ_ID                = 1,
    parameter  SUB_IQ_NUM                = 4,
    parameter  WR_INST_WIDTH             = 32,
    parameter  WR_ADDR_WIDTH             = 32,  
    parameter  WR_DATA_WIDTH             = 32,
    parameter  SMI_IQ_AMOUNT             = 32,
    parameter  BITS_COND                 = 7,
    parameter  BITS_DLY                  = 3,
    parameter  BIT_CODE                  = 10,
    parameter  EN_COND                   = 1,
    parameter  EN_DLY                    = 1,
    parameter  EXTRA_ADDR                = 1,
    parameter  EXTRA_DATA                = 1,
    parameter  DLY_INST_WIDTH            = BIT_CODE + WR_ADDR_WIDTH + WR_DATA_WIDTH,
    parameter  DLY_DATA_WIDTH            = (EXTRA_ADDR && EXTRA_DATA) ? (1+2+1+BITS_COND + BITS_DLY + WR_ADDR_WIDTH + WR_DATA_WIDTH + BIT_CODE) : 
                                            EXTRA_ADDR                ? (1+2+1+BITS_COND + BITS_DLY + WR_ADDR_WIDTH + BIT_CODE)                 : 
                                            EXTRA_DATA                ? (1+2+1+BITS_COND + BITS_DLY + WR_DATA_WIDTH + BIT_CODE)                 : (1+2+1+BITS_COND + BITS_DLY + BIT_CODE),
    parameter PARA_OUTSTANDING_INST_NUM  = 0
)(
    input                                clk,
    input                                rst_n,

    //from smi_iq_iic
    input                                dly_data_valid,
    input        [DLY_DATA_WIDTH-1:0]    dly_data,
    output                               dly_queen_afull,

    //iqsid start and done
    input                                rdi_start,
    input        [1:0]                   rdi_iqsid,
    input                                rdi_done,

    //to SMC
    // output reg   [DLY_INST_WIDTH-1:0]    inst,
    // output reg                           inst_keep,
    // output reg                           inst_valid,
    output       [DLY_INST_WIDTH+1:0]    cru_o,
    input        [4:0]                   crd_i,
    output reg   [5:0]                   inst_id,
    output reg                           inst_rdy,
    input        [SMI_IQ_AMOUNT-1:0]     inst_rdy_in,
    output       [SUB_IQ_NUM*3-1:0]      error_inst_queen,

    input        [SUB_IQ_NUM-1:0]        extra_addr_exist_data,          //extra address memory already have data
    input                                extra_data_exist_data,          //extra data memory already have data
    output reg                           err,
    output       [1:0]                   outstanding_inst_num
);

localparam  IDLE             = 5'b00001;
localparam  INST_DECODE      = 5'b00010;
localparam  WAIT_DLY         = 5'b00100;
localparam  WAIT_COND        = 5'b01000;

localparam  MEM_DEPTH        = 32;
localparam  MEM_CLOG2        = $clog2(MEM_DEPTH);

reg  [4:0]                     r_state;
reg  [4:0]                     r_current_state;
reg  [4:0]                     r_next_state;
reg  [DLY_DATA_WIDTH-1:0]      r_inst_data_mem[MEM_DEPTH-1:0];   //depth =32 
reg  [MEM_CLOG2:0]             r_mem_wr_cnt;
wire [MEM_CLOG2:0]             w_mem_wr_cnt_plus1;
wire [MEM_CLOG2:0]             w_mem_wr_cnt_plus2;
wire [MEM_CLOG2:0]             w_mem_wr_cnt_plus3;
reg  [MEM_CLOG2:0]             r_mem_rd_cnt;
reg  [DLY_DATA_WIDTH-1:0]      r_mem_rd_data;       //{iq_last-flag, iqsid, cond_en, cond, dly, code}
reg  [BITS_DLY-1:0]            r_dly_cnt;
reg  [DLY_INST_WIDTH-1:0]      r_mem_data_prev;

reg   [DLY_INST_WIDTH-1:0]     inst;
reg                            inst_keep;
reg                            inst_valid;

wire                           w_mem_empty;
wire                           w_mem_afull;
wire [BITS_COND-1:0]           w_mem_cond;
wire [BITS_DLY-1:0]            w_mem_dly;
wire [DLY_INST_WIDTH-1:0]      w_mem_data;

wire                           w_crd_inst_done;
wire [3:0]                     w_crd_inst_id;
reg  [63:0]                    r_crd_inst_cnt;
reg  [63:0]                    r_cru_inst_cnt;

assign cru_o                   = {inst, inst_keep, inst_valid};

assign w_crd_inst_done         = crd_i[4];
assign w_crd_inst_id           = crd_i[3:0];

assign w_mem_wr_cnt_plus1      = r_mem_wr_cnt + 'd1;
assign w_mem_wr_cnt_plus2      = r_mem_wr_cnt + 'd2;
assign w_mem_wr_cnt_plus3      = r_mem_wr_cnt + 'd3;
assign w_mem_afull             = ((r_mem_rd_cnt[MEM_CLOG2-1:0] == w_mem_wr_cnt_plus1[MEM_CLOG2-1:0]) && (r_mem_rd_cnt[MEM_CLOG2] ^ w_mem_wr_cnt_plus1[MEM_CLOG2])) || 
                                 ((r_mem_rd_cnt[MEM_CLOG2-1:0] == w_mem_wr_cnt_plus2[MEM_CLOG2-1:0]) && (r_mem_rd_cnt[MEM_CLOG2] ^ w_mem_wr_cnt_plus2[MEM_CLOG2])) || 
                                 ((r_mem_rd_cnt[MEM_CLOG2-1:0] == w_mem_wr_cnt_plus3[MEM_CLOG2-1:0]) && (r_mem_rd_cnt[MEM_CLOG2] ^ w_mem_wr_cnt_plus3[MEM_CLOG2])) ||
                                 ((r_mem_rd_cnt[MEM_CLOG2-1:0] == r_mem_wr_cnt[MEM_CLOG2-1:0]) && (r_mem_rd_cnt[MEM_CLOG2] ^ r_mem_wr_cnt[MEM_CLOG2]));   //almost full flag
assign w_mem_empty             = r_mem_rd_cnt == r_mem_wr_cnt;
assign dly_queen_afull         = w_mem_afull;

//decode memory data
assign w_mem_cond              = r_mem_rd_data[DLY_DATA_WIDTH-5 -: BITS_COND];
assign w_mem_dly               = r_mem_rd_data[DLY_INST_WIDTH +: BITS_DLY];
assign w_mem_data              = r_mem_rd_data[DLY_INST_WIDTH-1:0];


//write instruction to reg array
always @(posedge clk) begin
    if(!rst_n) begin
        r_mem_wr_cnt                                            <= 'd0;
        inst_id                                                 <= PARA_IQ_ID;
    end else begin
        inst_id                                                 <= PARA_IQ_ID;

        if(dly_data_valid) begin
            r_mem_wr_cnt                                        <= r_mem_wr_cnt + 'd1;
            r_inst_data_mem[r_mem_wr_cnt[MEM_CLOG2-1:0]]        <= dly_data;
        end
    end
end
            
generate
    if(((PARA_IQ_ID == 24) || (PARA_IQ_ID == 25) || (PARA_IQ_ID == 26) || (PARA_IQ_ID == 27) || (PARA_IQ_ID == 92)) && (PARA_OUTSTANDING_INST_NUM != 0)) begin
        localparam                     PARA_IQ_ID_STB    = 93;
        localparam                     PARA_IQ_ID_STBAXI = 94;
        localparam                     PARA_IQ_ID_LDB    = 95;
        localparam                     PARA_IQ_ID_LDBAXI = 96;
        localparam                     PARA_IQ_ID_SMI_DS = 97;

        reg  [2:0]                     r_executing_inst_cnt;

        localparam  STB_INST_ID_MSB              = 42;
        localparam  STBAXI_INST_ID_MSB           = 96;
        localparam  LDB_INST_ID_MSB              = 50;
        localparam  LDBAXI_INST_ID_MSB           = 96;
        localparam  SMI_DS_INST_ID_MSB           = 33;
        localparam  INST_ID_MSB                  = (PARA_IQ_ID == 24) ? STB_INST_ID_MSB    : 
                                                   (PARA_IQ_ID == 25) ? STBAXI_INST_ID_MSB :
                                                   (PARA_IQ_ID == 26) ? LDB_INST_ID_MSB    :
                                                   (PARA_IQ_ID == 27) ? LDBAXI_INST_ID_MSB :
                                                   (PARA_IQ_ID == 92) ? SMI_DS_INST_ID_MSB : 4;

        reg  [3:0]                     r_inst_cnt_cycle;
        wire [DLY_INST_WIDTH-1:0]      w_mem_data_tmp;

        assign w_mem_data_tmp                        = {w_mem_data[DLY_INST_WIDTH-1:INST_ID_MSB+1], r_inst_cnt_cycle[3:0], w_mem_data[INST_ID_MSB-4:0]};

        assign outstanding_inst_num                  = (r_executing_inst_cnt[2:0] == 3'd4) ? 2'd3 : r_executing_inst_cnt[1:0];

        always @(posedge clk) begin
            if(!rst_n) begin
                r_mem_data_prev                           <= {DLY_INST_WIDTH{1'b0}};
            end else begin
                r_mem_data_prev                           <= w_mem_data_tmp;
            end
        end

        always @(posedge clk) begin
            if(!rst_n) begin
                r_crd_inst_cnt                            <= 64'd0;
                r_cru_inst_cnt                            <= 64'd0;
                err                                       <= 1'b0;
            end else begin
                if(w_crd_inst_done) begin
                    r_crd_inst_cnt                        <= r_crd_inst_cnt + 64'd1;

                    if((r_crd_inst_cnt[3:0] != w_crd_inst_id) || (r_crd_inst_cnt > r_cru_inst_cnt)) begin
                        err                               <= 1'b1;
                    end
                end

                if(inst_valid) begin
                    r_cru_inst_cnt                        <= r_cru_inst_cnt + 64'd1;
                end
            end
        end

        //handle dly and cond
        always @(posedge clk) begin
            if(!rst_n) begin
                r_mem_rd_cnt                              <= 'd0;
                inst_keep                                 <= 1'b0;
                r_state                                   <= IDLE;
                r_dly_cnt                                 <= {BITS_DLY{1'b0}};
                inst_valid                                <= 1'b0;
                inst                                      <= {DLY_INST_WIDTH{1'b0}};
                r_executing_inst_cnt                      <= 3'd0;
                r_inst_cnt_cycle                          <= 4'd0;
            end else begin
                case (r_state)
                    IDLE: begin
                        inst_valid                        <= 1'b0;

                        if(w_crd_inst_done) begin
                            r_executing_inst_cnt          <= r_executing_inst_cnt - 3'd1;
                        end
        
                        if(~w_mem_empty) begin
                            r_mem_rd_cnt                  <= r_mem_rd_cnt + 'd1;
                            r_mem_rd_data                 <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                            r_state                       <= INST_DECODE;
                        end
                    end
         
                    INST_DECODE: begin
                        // r_mem_data_prev                   <= w_mem_data_tmp;
                        if(r_mem_data_prev == w_mem_data_tmp) begin
                            inst_keep                     <= 1'b1;
                        end else begin
                            inst_keep                     <= 1'b0;
                        end

                        inst_valid                        <= 1'b0;
        
                        //when dly=0 && cond is ready
                        if((~(|w_mem_dly) && EN_DLY) && (inst_rdy_in[w_mem_cond] && EN_COND)) begin
                            if((r_executing_inst_cnt < PARA_OUTSTANDING_INST_NUM) || ((r_executing_inst_cnt == PARA_OUTSTANDING_INST_NUM) && w_crd_inst_done)) begin
                                r_mem_rd_data             <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                                inst_valid                <= 1'b1;
                                inst                      <= w_mem_data_tmp;

                                if(w_mem_data_tmp[0]) begin
                                    r_inst_cnt_cycle      <= r_inst_cnt_cycle + 4'd1;
                                end
    
                                if(w_crd_inst_done) begin
                                    r_executing_inst_cnt  <= r_executing_inst_cnt;
                                end else begin
                                    r_executing_inst_cnt  <= r_executing_inst_cnt + 3'd1;
                                end
            
                                if(w_mem_empty) begin
                                    r_state               <= IDLE;
                                end else begin
                                    r_mem_rd_cnt          <= r_mem_rd_cnt + 'd1;
                                end
                            end
                        end else if(~inst_rdy_in[w_mem_cond] && EN_COND) begin           //if(~inst_rdy_in[w_mem_cond]) 
                            inst_valid                    <= 1'b0;
                            r_dly_cnt                     <= w_mem_dly;

                            if(w_crd_inst_done) begin
                                r_executing_inst_cnt      <= r_executing_inst_cnt - 3'd1;
                            end

                            r_state                       <= WAIT_COND;
                        end else if((|w_mem_dly) && EN_DLY) begin                       //w_mem_dly != 0
                            r_dly_cnt                     <= w_mem_dly - 'd1;
                            inst_valid                    <= 1'b0;
                            // rdi_done                      <= 1'b0;

                            if(w_crd_inst_done) begin
                                r_executing_inst_cnt      <= r_executing_inst_cnt - 3'd1;
                            end

                            r_state                       <= WAIT_DLY;
                        end else begin
                            if((r_executing_inst_cnt < PARA_OUTSTANDING_INST_NUM) || ((r_executing_inst_cnt == PARA_OUTSTANDING_INST_NUM) && w_crd_inst_done)) begin
                                r_mem_rd_data             <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                                inst_valid                <= 1'b1;
                                inst                      <= w_mem_data_tmp;

                                if(w_mem_data_tmp[0]) begin
                                    r_inst_cnt_cycle      <= r_inst_cnt_cycle + 4'd1;
                                end
    
                                if(w_crd_inst_done) begin
                                    r_executing_inst_cnt  <= r_executing_inst_cnt;
                                end else begin
                                    r_executing_inst_cnt  <= r_executing_inst_cnt + 3'd1;
                                end
            
                                if(w_mem_empty) begin
                                    r_state               <= IDLE;
                                end else begin
                                    r_mem_rd_cnt          <= r_mem_rd_cnt + 'd1;
                                end
                            end
                        end
                    end
         
                    WAIT_DLY: begin
                        inst_valid                            <= 1'b0;

                        if(~(|r_dly_cnt)) begin                                         //r_dly_cnt == 0
                            if((r_executing_inst_cnt < PARA_OUTSTANDING_INST_NUM) || ((r_executing_inst_cnt == PARA_OUTSTANDING_INST_NUM) && w_crd_inst_done)) begin
                                r_mem_rd_data             <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                                inst_valid                <= 1'b1;
                                inst                      <= w_mem_data_tmp;
                                if(w_mem_data_tmp[0]) begin
                                    r_inst_cnt_cycle      <= r_inst_cnt_cycle + 4'd1;
                                end
    
                                if(w_crd_inst_done) begin
                                    r_executing_inst_cnt  <= r_executing_inst_cnt;
                                end else begin
                                    r_executing_inst_cnt  <= r_executing_inst_cnt + 3'd1;
                                end
            
                                if(w_mem_empty) begin
                                    r_state               <= IDLE;
                                end else begin
                                    r_mem_rd_cnt          <= r_mem_rd_cnt + 'd1;
                                    r_state               <= INST_DECODE;
                                end
                            end
                        end else begin
                            r_dly_cnt                         <= r_dly_cnt - 'd1;

                            if(w_crd_inst_done) begin
                                r_executing_inst_cnt          <= r_executing_inst_cnt - 3'd1;
                            end
                        end
                    end
         
                    WAIT_COND: begin
                        inst_valid                            <= 1'b0;

                        if(inst_rdy_in[w_mem_cond]) begin
                            if(~(|r_dly_cnt)) begin                                         //r_dly_cnt == 0
                                if((r_executing_inst_cnt < PARA_OUTSTANDING_INST_NUM) || ((r_executing_inst_cnt == PARA_OUTSTANDING_INST_NUM) && w_crd_inst_done)) begin
                                    r_mem_rd_data             <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                                    inst_valid                <= 1'b1;
                                    inst                      <= w_mem_data_tmp;
    
                                    if(w_mem_data_tmp[0]) begin
                                        r_inst_cnt_cycle      <= r_inst_cnt_cycle + 4'd1;
                                    end
                
                                    if(w_crd_inst_done) begin
                                        r_executing_inst_cnt  <= r_executing_inst_cnt;
                                    end else begin
                                        r_executing_inst_cnt  <= r_executing_inst_cnt + 3'd1;
                                    end
                
                                    if(w_mem_empty) begin
                                        r_state               <= IDLE;
                                    end else begin
                                        r_mem_rd_cnt          <= r_mem_rd_cnt + 'd1;
                                        r_state               <= INST_DECODE;
                                    end
                                end
                            end else begin
                                r_dly_cnt                     <= r_dly_cnt - 'd1;

                                if(w_crd_inst_done) begin
                                    r_executing_inst_cnt      <= r_executing_inst_cnt - 3'd1;
                                end

                                r_state                       <= WAIT_DLY;
                            end
                        end else begin
                            if(w_crd_inst_done) begin
                                r_executing_inst_cnt          <= r_executing_inst_cnt - 3'd1;
                            end
                        end
                    end
         
                    default: begin
                        r_state                               <= IDLE;
                        r_dly_cnt                             <= {BITS_DLY{1'b0}};
                        inst_valid                            <= 1'b0;
                        inst                                  <= {DLY_INST_WIDTH{1'b0}};
                    end
                endcase
            end
        end
    end else begin
        assign outstanding_inst_num                       = 2'd0;

        always @(posedge clk) begin
            if(!rst_n) begin
                r_mem_data_prev                           <= {DLY_INST_WIDTH{1'b0}};
            end else begin
                r_mem_data_prev                           <= w_mem_data;
            end
        end

        //handle dly and cond
        always @(posedge clk) begin
            if(!rst_n) begin
                r_mem_rd_cnt                              <= 'd0;
                inst_keep                                 <= 1'b0;
                r_state                                   <= IDLE;
                r_dly_cnt                                 <= {BITS_DLY{1'b0}};
                inst_valid                                <= 1'b0;
                inst                                      <= {DLY_INST_WIDTH{1'b0}};
            end else begin
                case (r_state)
                    IDLE: begin
                        inst_valid                        <= 1'b0;
        
                        if(~w_mem_empty) begin
                            r_mem_rd_cnt                  <= r_mem_rd_cnt + 'd1;
                            r_mem_rd_data                 <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                            r_state                       <= INST_DECODE;
                        end
                    end
         
                    INST_DECODE: begin
                        // r_mem_data_prev                   <= w_mem_data;
                        if(r_mem_data_prev == w_mem_data) begin
                            inst_keep                     <= 1'b1;
                        end else begin
                            inst_keep                     <= 1'b0;
                        end
        
                        //when dly=0 && cond is ready
                        if((~(|w_mem_dly) && EN_DLY) && (inst_rdy_in[w_mem_cond] && EN_COND)) begin
                            r_mem_rd_data                 <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                            inst_valid                    <= 1'b1;
                            inst                          <= w_mem_data;
        
                            if(w_mem_empty) begin
                                r_state                   <= IDLE;
                            end else begin
                                r_mem_rd_cnt              <= r_mem_rd_cnt + 'd1;
                            end
                        end else if(~inst_rdy_in[w_mem_cond] && EN_COND) begin           //if(~inst_rdy_in[w_mem_cond]) 
                            inst_valid                    <= 1'b0;
                            r_dly_cnt                     <= w_mem_dly;
                            r_state                       <= WAIT_COND;
                        end else if((|w_mem_dly) && EN_DLY) begin                       //w_mem_dly != 0
                            r_dly_cnt                     <= w_mem_dly - 3'd1;
                            inst_valid                    <= 1'b0;
                            // rdi_done                      <= 1'b0;
                            r_state                       <= WAIT_DLY;
                        end else begin
                            r_mem_rd_data                 <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                            inst_valid                    <= 1'b1;
                            inst                          <= w_mem_data;
        
                            if(w_mem_empty) begin
                                r_state                   <= IDLE;
                            end else begin
                                r_mem_rd_cnt              <= r_mem_rd_cnt + 'd1;
                            end
                        end
                    end
         
                    WAIT_DLY: begin
                        if(~(|r_dly_cnt)) begin                                         //r_dly_cnt == 0
                            r_mem_rd_data                 <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                            inst_valid                    <= 1'b1;
                            inst                          <= w_mem_data;
        
                            if(w_mem_empty) begin
                                r_state                   <= IDLE;
                            end else begin
                                r_mem_rd_cnt              <= r_mem_rd_cnt + 'd1;
                                r_state                   <= INST_DECODE;
                            end
                        end else begin
                            r_dly_cnt                     <= r_dly_cnt - 3'd1;
                        end
                    end
         
                    WAIT_COND: begin
                        if(inst_rdy_in[w_mem_cond]) begin
                            if(~(|r_dly_cnt)) begin                                         //r_dly_cnt == 0
                                r_mem_rd_data             <= r_inst_data_mem[r_mem_rd_cnt[MEM_CLOG2-1:0]];
                                inst_valid                <= 1'b1;
                                inst                      <= w_mem_data;
            
                                if(w_mem_empty) begin
                                    r_state               <= IDLE;
                                end else begin
                                    r_mem_rd_cnt          <= r_mem_rd_cnt + 'd1;
                                    r_state               <= INST_DECODE;
                                end
                            end else begin
                                r_dly_cnt                 <= r_dly_cnt - 3'd1;
                                r_state                   <= WAIT_DLY;
                            end
                        end
                    end
         
                    default: begin
                        r_state                           <= IDLE;
                        r_dly_cnt                         <= {BITS_DLY{1'b0}};
                        inst_valid                        <= 1'b0;
                        inst                              <= {DLY_INST_WIDTH{1'b0}};
                    end
                endcase
            end
        end
    end
endgenerate

//generate inst_rdy
generate
    if(EXTRA_ADDR && EXTRA_DATA) begin
        always @(posedge clk) begin
            if(!rst_n) begin
                inst_rdy                                  <= 1'b0;
            end else begin
                if(rdi_start & extra_data_exist_data & extra_addr_exist_data[rdi_iqsid]) begin
                    inst_rdy                              <= 1'b1;
                end
        
                if(rdi_done) begin
                    inst_rdy                              <= 1'b0;
                end
            end
        end
    end else if(EXTRA_ADDR) begin
        always @(posedge clk) begin
            if(!rst_n) begin
                inst_rdy                                  <= 1'b0;
            end else begin
                if(rdi_start & extra_addr_exist_data[rdi_iqsid]) begin
                    inst_rdy                              <= 1'b1;
                end
        
                if(rdi_done) begin
                    inst_rdy                              <= 1'b0;
                end
            end
        end
    end else if(EXTRA_DATA) begin
        always @(posedge clk) begin
            if(!rst_n) begin
                inst_rdy                                  <= 1'b0;
            end else begin
                if(rdi_start & extra_data_exist_data) begin
                    inst_rdy                              <= 1'b1;
                end
        
                if(rdi_done) begin
                    inst_rdy                              <= 1'b0;
                end
            end
        end
    end else begin
        always @(posedge clk) begin
            if(!rst_n) begin
                inst_rdy                                  <= 1'b0;
            end else begin
                if(rdi_start) begin
                    inst_rdy                              <= 1'b1;
                end
        
                if(rdi_done) begin
                    inst_rdy                              <= 1'b0;
                end
            end
        end
    end
endgenerate

endmodule    

