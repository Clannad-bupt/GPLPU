module preflight_bram_global_top (
    input  wire         clk,
    input  wire         en,
    input  wire [15:0]  we,
    input  wire [7:0]   addr,
    input  wire [127:0] din,
    output wire [127:0] dout
);
    bank_sram_xilinx u_bank_sram_xilinx (
        .clka  (clk),
        .ena   (en),
        .wea   (we),
        .addra (addr),
        .dina  (din),
        .douta (dout),
        .clkb  (clk),
        .enb   (1'b0),
        .web   (16'd0),
        .addrb (8'd0),
        .dinb  (128'd0),
        .doutb ()
    );
endmodule
