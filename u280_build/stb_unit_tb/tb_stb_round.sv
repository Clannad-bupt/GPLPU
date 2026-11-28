//=========================================================================
// tb_stb_round.sv
// 单元仿真：验证 rtl_investigation_20261026.md 问题 A（store 轮边界丢数）
//
// DUT = stb_top（stb_ur_axi_conv + 真实 DW_axi_gm，GIF FIFO 深度=1）
// 场景：每轮 4 条 sub，每条 sub = 1×STB(1024B UR 读) + 4×STBAXI(各256B burst)，
//       轮基址 = r*0x1000，与板上 prefill mul 族一致；轮间留 compute 空档。
// UR 模型：字节 ramp（元素 e of round r = {r[3:0], e[11:0]}），每轮重填。
// AXI 从机：可编程 awready/wready 模式（plusarg WSTALL/AWSTALL）。
// 检查：HBM 字节像 vs 期望；并记录每轮窗口头/尾失配区间、盲发事件。
//=========================================================================
`timescale 1ns/1ps
module tb_stb_round;

localparam ADDR_WIDTH       = 40;
localparam DATA_WIDTH       = 128;
localparam NROUNDS          = 4;
localparam SUBS             = 4;          // store subs per round
localparam SUB_BYTES        = 1024;       // bytes per sub
localparam STBAXI_PER_SUB   = 4;          // stbaxi insts per sub (256B each)
localparam BRST             = 15;         // 16 beats x 16B = 256B per stbaxi inst
localparam ROUND_BYTES      = SUBS*SUB_BYTES;              // 4096
localparam ROUND_ELEMS      = ROUND_BYTES/2;               // 2048
localparam INTER_ROUND_GAP  = 300;        // cycles, compute gap between rounds
localparam UR_BYTES         = 32768;

reg clk = 1'b0;
reg rst_n = 1'b0;
always #5 clk = ~clk;                     // 100 MHz

// ---------------- DUT I/F ----------------
reg  [49:0]  cru_stb_i;
wire [49:0]  cru_stb_o;
reg  [101:0] cru_stbaxi_i;
wire [101:0] cru_stbaxi_o;
reg  [5:0]   crd_stb_i;
wire [5:0]   crd_stb_o;
reg  [6:0]   crd_stbaxi_i;
wire [6:0]   crd_stbaxi_o;
wire         ur_re;
wire [14:0]  ur_addr;
reg  [127:0] ur_rdata;

wire [2:0]  awid;
wire        awvalid;
wire [39:0] awaddr;
wire [3:0]  awlen;
wire [2:0]  awsize;
wire [1:0]  awburst;
wire [0:0]  awlock;
wire [3:0]  awcache;
wire [2:0]  awprot;
reg         awready;
wire        wvalid;
wire        wlast;
wire [127:0] wdata;
wire [15:0] wstrb;
reg         wready;
reg  [2:0]  bid;
reg         bvalid;
reg  [1:0]  bresp;
wire        bready;

wire        axism_m_tvalid;
reg         axism_m_tready;
wire [127:0] axism_m_tdata;
wire [15:0] axism_m_tstrb;
wire [15:0] axism_m_tkeep;
wire        axism_m_tlast;
wire [1:0]  axism_m_tid;
wire [3:0]  axism_m_tdest;
wire [127:0] axism_m_tuser;

reg         axism_s_tvalid;
wire        axism_s_tready;
reg  [127:0] axism_s_tdata;
reg  [15:0] axism_s_tstrb;
reg  [15:0] axism_s_tkeep;
reg         axism_s_tlast;
reg  [1:0]  axism_s_tid;

// DS 回环：axism_m -> axism_s（直连，模拟 DS 交换）
always @(*) begin
    axism_s_tvalid = axism_m_tvalid;
    axism_s_tdata  = axism_m_tdata;
    axism_s_tstrb  = axism_m_tstrb;
    axism_s_tkeep  = axism_m_tkeep;
    axism_s_tlast  = axism_m_tlast;
    axism_s_tid    = axism_m_tid;
    axism_m_tready = axism_s_tready;
end

stb_top #(
    .UR_ADDR_WIDTH             (15),
    .UR_INTERFACE_ADDR_WIDTH   (15),
    .ADDR_WIDTH                (ADDR_WIDTH),
    .DATA_WIDTH                (DATA_WIDTH),
    .BYTE_STRB                 (16),
    .AXI_ID_WIDTH              (3),
    .PARAM_UR_BYTE_CNT         (16),
    .PARAM_OUTSTANDING_INST_NUM(4),
    .PARAM_AXI_EN              (1)
) dut (
    .clk          (clk),
    .rst_n        (rst_n),
    .cru_stb_i    (cru_stb_i),
    .cru_stb_o    (cru_stb_o),
    .cru_stbaxi_i (cru_stbaxi_i),
    .cru_stbaxi_o (cru_stbaxi_o),
    .crd_stb_i    (crd_stb_i),
    .crd_stb_o    (crd_stb_o),
    .crd_stbaxi_i (crd_stbaxi_i),
    .crd_stbaxi_o (crd_stbaxi_o),
    .ur_re        (ur_re),
    .ur_addr      (ur_addr),
    .ur_rdata     (ur_rdata),
    .smc_id       (5'd0),
    .awid         (awid),
    .awvalid      (awvalid),
    .awaddr       (awaddr),
    .awlen        (awlen),
    .awsize       (awsize),
    .awburst      (awburst),
    .awlock       (awlock),
    .awcache      (awcache),
    .awprot       (awprot),
    .awready      (awready),
    .wvalid       (wvalid),
    .wlast        (wlast),
    .wdata        (wdata),
    .wstrb        (wstrb),
    .wready       (wready),
    .bid          (bid),
    .bvalid       (bvalid),
    .bresp        (bresp),
    .bready       (bready),
    .axism_m_tvalid(axism_m_tvalid),
    .axism_m_tready(axism_m_tready),
    .axism_m_tdata (axism_m_tdata),
    .axism_m_tstrb (axism_m_tstrb),
    .axism_m_tkeep (axism_m_tkeep),
    .axism_m_tlast (axism_m_tlast),
    .axism_m_tid   (axism_m_tid),
    .axism_m_tdest (axism_m_tdest),
    .axism_m_tuser (axism_m_tuser),
    .axism_s_tvalid(axism_s_tvalid),
    .axism_s_tready(axism_s_tready),
    .axism_s_tdata (axism_s_tdata),
    .axism_s_tstrb (axism_s_tstrb),
    .axism_s_tkeep (axism_s_tkeep),
    .axism_s_tlast (axism_s_tlast),
    .axism_s_tid   (axism_s_tid),
    .axism_s_tdest (4'd0),
    .axism_s_tuser (128'd0)
);

// ---------------- UR 模型（1 拍读延迟，ramp 数据） ----------------
reg [7:0] ur_mem [0:UR_BYTES-1];
integer ur_off;   // UR 读字节偏移（非 16B 对齐场景）
integer surplus;  // 每轮末注入盈余：1=最后一拍 x3（48B 跨轮残留）

// UR 为 128bit 字寻址：返回地址所在的对齐 16B 块（RTL 的 sort/strb 机制依赖此行为）
wire [14:0] ur_addr_al = {ur_addr[14:4], 4'b0000};
always @(posedge clk) begin
    if (ur_re) begin
        ur_rdata <= {ur_mem[ur_addr_al+15], ur_mem[ur_addr_al+14], ur_mem[ur_addr_al+13], ur_mem[ur_addr_al+12],
                     ur_mem[ur_addr_al+11], ur_mem[ur_addr_al+10], ur_mem[ur_addr_al+ 9], ur_mem[ur_addr_al+ 8],
                     ur_mem[ur_addr_al+ 7], ur_mem[ur_addr_al+ 6], ur_mem[ur_addr_al+ 5], ur_mem[ur_addr_al+ 4],
                     ur_mem[ur_addr_al+ 3], ur_mem[ur_addr_al+ 2], ur_mem[ur_addr_al+ 1], ur_mem[ur_addr_al+ 0]};
    end
end

// 轮 r 元素 e 的 16bit 值
function automatic [15:0] elem_val(input integer r, input integer e);
    elem_val = {r[3:0], e[11:0]};
endfunction

task automatic fill_ur(input integer r);
    integer e;
    begin
        for (e = 0; e < ROUND_ELEMS; e = e + 1) begin
            ur_mem[ur_off + 2*e  ] = elem_val(r, e) & 8'hFF;        // 低字节
            ur_mem[ur_off + 2*e+1] = (elem_val(r, e) >> 8) & 8'hFF; // 高字节
        end
    end
endtask

// ---------------- HBM / AXI 从机模型 ----------------
reg [7:0] hbm [0:262143];     // 256KB
reg [43:0] aw_queue [0:63];   // {awlen, awaddr}
integer aw_wr, aw_rd;
integer w_beat_cnt;
integer awstall_mode, wstall_mode;
integer stall_cnt;

// AW 与首个 W 拍同拍到达时直接用 awaddr（消除同拍读写 aw_queue 的竞争）
wire [43:0] cur_aw    = ((aw_rd == aw_wr) && awvalid && awready) ? {awlen, awaddr} : aw_queue[aw_rd[5:0]];
wire [39:0] cur_wbase = cur_aw[39:0];
wire [3:0]  cur_wlen  = cur_aw[43:40];

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        aw_wr <= 0; aw_rd <= 0; w_beat_cnt <= 0;
        bvalid <= 1'b0; bresp <= 2'b00; bid <= 3'd0;
        stall_cnt <= 0;
    end else begin
        // AW 通道
        if (awvalid && awready) begin
            aw_queue[aw_wr[5:0]] <= {awlen, awaddr};
            aw_wr <= aw_wr + 1;
            $display("[%0t] AW: addr=%h len=%0d", $time, awaddr, awlen);
        end
        // W 通道
        if (wvalid && wready) begin
            for (int b = 0; b < 16; b = b + 1)
                if (wstrb[b]) hbm[cur_wbase + w_beat_cnt*16 + b] <= wdata[b*8 +: 8];
            if (w_beat_cnt == 0)
                $display("[%0t] W0: base=%h data=%h wlast=%0b", $time, cur_wbase, wdata, wlast);
            if (wlast) begin
                if (w_beat_cnt != cur_wlen)
                    $display("[%0t] WLAST_ERR: base=%h beats=%0d awlen=%0d", $time, cur_wbase, w_beat_cnt+1, cur_wlen+1);
                w_beat_cnt <= 0;
                aw_rd <= aw_rd + 1;
                bvalid <= 1'b1;             // bready=1 (DUT mready=1 -> bready 常高)
            end else begin
                w_beat_cnt <= w_beat_cnt + 1;
            end
        end else if (bvalid && bready) begin
            bvalid <= 1'b0;
        end
        stall_cnt <= stall_cnt + 1;
    end
end

// ready 生成：0=常高；1=每拍翻转(50%)；2=3 拍低/13 拍高；3=伪随机 25% 低
always @(*) begin
    case (awstall_mode)
        0: awready = 1'b1;
        1: awready = stall_cnt[0];
        2: awready = (stall_cnt % 16) < 13;
        default: awready = 1'b1;
    endcase
    case (wstall_mode)
        0: wready = 1'b1;
        1: wready = stall_cnt[0];
        2: wready = (stall_cnt % 16) < 13;
        3: wready = ((stall_cnt * 32'd2654435761) >> 28) > 1;
        default: wready = 1'b1;
    endcase
end

// ---------------- 指令发送 ----------------
integer sent_stb, done_stb, sent_stbaxi, done_stbaxi;

task automatic send_stb(input [14:0] uaddr, input [7:0] line_cnt, input [8:0] line_bytes_m1,
                        input [5:0] stride, input [3:0] iid);
    begin
        @(posedge clk);
        cru_stb_i <= {2'd0, 5'd0, iid, stride, line_bytes_m1, line_cnt, uaddr, 1'b1};
        @(posedge clk);
        cru_stb_i <= 50'd0;
        sent_stb = sent_stb + 1;
    end
endtask

task automatic send_stbaxi(input [39:0] base, input [3:0] iid);
    begin
        @(posedge clk);
        // [0]vld [4:1]first_strb [8:5]last_strb [12:9]brst [52:13]gr_base [92:53]intlv [96:93]iid [101:97]smc_en
        cru_stbaxi_i <= {5'd0, iid, 40'd0, base, 4'd15, 4'd0, 4'd0, 1'b1};
        @(posedge clk);
        cru_stbaxi_i <= 102'd0;
        sent_stbaxi = sent_stbaxi + 1;
    end
endtask

// done 计数（smc_id==smc_id_en==0 -> 直连完成路径）
always @(posedge clk) begin
    if (crd_stb_o[0] && crd_stb_o[1])       done_stb = done_stb + 1;
    if (crd_stbaxi_o[0] && crd_stbaxi_o[1]) done_stbaxi = done_stbaxi + 1;
end

// ---------------- 监控 ----------------
integer n_blind_send;      // o_mwrite 而 saccept=0 的次数（盲发，beat 被 DW 丢弃）
integer n_gif_beats;       // 被 DW 接受的 GIF 写拍数
integer n_axi_wbeats;      // AXI W 通道拍数
integer max_residue;

always @(posedge clk) begin
    if (rst_n) begin
        if (dut.w_gm_mwrite && !dut.w_gm_saccept) begin
            n_blind_send = n_blind_send + 1;
            $display("[%0t] BLIND_SEND: maddr=%h mlen=%0d mdata=%h state=%0d burst_len=%0d residue=%0d",
                     $time, dut.w_gm_maddr, dut.w_gm_mlen, dut.w_gm_mdata,
                     dut.u_stb_ur_axi_conv.r_stbaxi_current_state,
                     dut.u_stb_ur_axi_conv.r_burst_send_len,
                     dut.u_stb_ur_axi_conv.r_axism_s_residue_byte_sum_F);
        end
        if (dut.w_gm_mwrite && dut.w_gm_saccept) n_gif_beats = n_gif_beats + 1;
        if (wvalid && wready)                  n_axi_wbeats = n_axi_wbeats + 1;
        if (dut.u_stb_ur_axi_conv.r_axism_s_residue_byte_sum_F > max_residue)
            max_residue = dut.u_stb_ur_axi_conv.r_axism_s_residue_byte_sum_F;
    end
end

// ---------------- 检查 ----------------
integer err_cnt;
task automatic check_round(input integer r);
    integer i, e, exp_lo, exp_hi, got_lo, got_hi;
    integer first_bad, last_bad, bad_head, bad_tail;
    begin
        first_bad = -1; last_bad = -1; bad_head = 0; bad_tail = 0;
        for (e = 0; e < ROUND_ELEMS; e = e + 1) begin
            exp_lo = elem_val(r, e) & 8'hFF;
            exp_hi = (elem_val(r, e) >> 8) & 8'hFF;
            got_lo = hbm[r*ROUND_BYTES + 2*e];
            got_hi = hbm[r*ROUND_BYTES + 2*e + 1];
            if ((got_lo !== exp_lo) || (got_hi !== exp_hi)) begin
                err_cnt = err_cnt + 1;
                if (first_bad < 0) first_bad = e;
                last_bad = e;
                if (e < 64)          bad_head = bad_head + 1;
                if (e >= ROUND_ELEMS-64) bad_tail = bad_tail + 1;
            end
        end
        if (first_bad < 0)
            $display("[CHECK] round %0d: CLEAN (2048/2048 元素全对)", r);
        else begin
            $display("[CHECK] round %0d: 失配 first=%0d last=%0d, 头64元素坏 %0d 个, 尾64元素坏 %0d 个",
                     r, first_bad, last_bad, bad_head, bad_tail);
            // 打印全部失配元素索引（前 100 个）
            $write("[CHECK] round %0d 失配索引: ", r);
            begin
                integer shown;
                shown = 0;
                for (e = 0; e < ROUND_ELEMS && shown < 100; e = e + 1) begin
                    exp_lo = elem_val(r, e) & 8'hFF;
                    exp_hi = (elem_val(r, e) >> 8) & 8'hFF;
                    got_lo = hbm[r*ROUND_BYTES + 2*e];
                    got_hi = hbm[r*ROUND_BYTES + 2*e + 1];
                    if ((got_lo !== exp_lo) || (got_hi !== exp_hi)) begin
                        $write("%0d(%h/%h) ", e, {got_hi,got_lo}, elem_val(r,e));
                        shown = shown + 1;
                    end
                end
            end
            $display("");
            // 打印头 32 元素实收 vs 期望
            $write("[CHECK] round %0d 头 32 元素实收: ", r);
            for (e = 0; e < 32; e = e + 1)
                $write("%h ", {hbm[r*ROUND_BYTES+2*e+1], hbm[r*ROUND_BYTES+2*e]});
            $write("\n[CHECK] round %0d 头 32 元素期望: ", r);
            for (e = 0; e < 32; e = e + 1) $write("%h ", elem_val(r, e));
            $display("");
            $write("[CHECK] round %0d 尾 16 元素实收: ", r);
            for (e = ROUND_ELEMS-16; e < ROUND_ELEMS; e = e + 1)
                $write("%h ", {hbm[r*ROUND_BYTES+2*e+1], hbm[r*ROUND_BYTES+2*e]});
            $write("\n[CHECK] round %0d 尾 16 元素期望: ", r);
            for (e = ROUND_ELEMS-16; e < ROUND_ELEMS; e = e + 1) $write("%h ", elem_val(r, e));
            $display("");
        end
    end
endtask

// ---------------- 主流程 ----------------
integer r, s, j;
integer t0;
initial begin
    if (!$value$plusargs("AWSTALL=%d", awstall_mode)) awstall_mode = 0;
    if (!$value$plusargs("WSTALL=%d",  wstall_mode))  wstall_mode  = 0;
    if (!$value$plusargs("UR_OFF=%d",  ur_off))       ur_off       = 0;
    if (!$value$plusargs("SURPLUS=%d", surplus))      surplus      = 0;
    $display("=== tb_stb_round: AWSTALL=%0d WSTALL=%0d UR_OFF=%0d SURPLUS=%0d ===",
             awstall_mode, wstall_mode, ur_off, surplus);

    cru_stb_i = 50'd0; cru_stbaxi_i = 102'd0;
    crd_stb_i = 6'd0;  crd_stbaxi_i = 7'd0;
    ur_rdata = 128'd0;
    sent_stb = 0; done_stb = 0; sent_stbaxi = 0; done_stbaxi = 0;
    n_blind_send = 0; n_gif_beats = 0; n_axi_wbeats = 0; max_residue = 0;
    err_cnt = 0;

    rst_n = 1'b0;
    repeat (20) @(posedge clk);
    rst_n = 1'b1;
    repeat (20) @(posedge clk);

    for (r = 0; r < NROUNDS; r = r + 1) begin
        t0 = $time;
        fill_ur(r);                       // VOUT 写入本轮计算结果
        for (s = 0; s < SUBS; s = s + 1) begin
            // 节流：指令 FIFO 深 4
            while ((sent_stb - done_stb) >= 3) @(posedge clk);
            send_stb(ur_off[14:0] + s*SUB_BYTES, 8'd4, 9'd255, 6'd16, r[3:0]);
            for (j = 0; j < STBAXI_PER_SUB; j = j + 1) begin
                while ((sent_stbaxi - done_stbaxi) >= 3) @(posedge clk);
                send_stbaxi(r*ROUND_BYTES + s*SUB_BYTES + j*256, r[3:0]);
            end
        end
        // 注入跨轮盈余：额外一条 STB，stride=0、3 行 x 1 拍 = 本轮最后一拍重读 3 次（48B）
        if (surplus) begin
            while ((sent_stb - done_stb) >= 3) @(posedge clk);
            send_stb(ur_off[14:0] + ROUND_BYTES - 16, 8'd3, 9'd15, 6'd0, r[3:0]);
        end
        // 等本轮所有 store 落盘
        while (done_stbaxi < (r+1)*SUBS*STBAXI_PER_SUB) @(posedge clk);
        repeat (INTER_ROUND_GAP) @(posedge clk);   // compute 空档
        $display("[%0t] round %0d store 完成", $time, r);
    end

    repeat (1000) @(posedge clk);

    $display("=== 统计: blind_send=%0d gif_beats=%0d axi_wbeats=%0d max_residue=%0d ===",
             n_blind_send, n_gif_beats, n_axi_wbeats, max_residue);
    for (r = 0; r < NROUNDS; r = r + 1) check_round(r);

    if (err_cnt == 0) $display("==== TEST PASS: 全部 %0d 轮位精确干净 ====", NROUNDS);
    else              $display("==== TEST FAIL: 共 %0d 元素失配 ====", err_cnt);
    $finish;
end

initial begin
    #50_000_000;
    $display("==== TIMEOUT ====");
    $finish;
end

initial begin
    $dumpfile("tb_stb_round.vcd");
    $dumpvars(1, tb_stb_round);
end

endmodule
