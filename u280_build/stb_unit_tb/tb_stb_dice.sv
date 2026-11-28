//=========================================================================
// tb_stb_dice.sv  (2026-10-31, 基于 tb_stb_round.sv)
// 单元仿真：wrfix 配置骰子根因修复的复现/验证
//
// 机制（板上签名 BAD-A 零落点 / BAD-B 值错 / C 挂死，同 bit 逐配置随机）:
//   STBAXI_RECV_BUFFER 输出块推进 tail/r_burst_send_len/o_mwrite 不门控
//   i_saccept，而 residue 组合记账有门控 → saccept=0 命中 RECV_BUFFER 拍
//   一次，residue 虚增 16B（head/tail 与 residue 脱钩）→ 缓冲假盈余 →
//   后续 burst 读陈旧字节 / tready 提前关堵死 DS。修复 = 输出+次态对齐
//   RECV_DATA 的 saccept 门控，并补 r_burst_send_len/axism_s_tready 复位。
//
// 黄金不变式（逐拍断言）: residue_F === (head - tail) mod 64
//   修复前: saccept=0 命中 RECV_BUFFER → 下一拍不变式破（自动定位）
//   修复后: 任意 WSTALL 模式下永真
//
// plusarg: AWSTALL/WSTALL/UR_OFF/SURPLUS 同 tb_stb_round;
//          CFGRST=1 → 每轮 store 完成后拉 rst_n 16 拍（模拟修复后
//          smc_rst_n = rst_n & ~cfg_rst_ext 的轮间数据面复位）
//
// 2026-10-31 第四轮（BAD-A 零落点定案，host 板测 dicefix 5/5 BAD-A）：
//   SINGLE=1  → 单 beat store（brst=0，64×16B/sub）= decode_rsqrt 板上真实
//               形态，此前所有用例全是 brst=15，单 beat 从未测过。
//   DECERR=1  → 模拟"H2 写被路由进洞吞掉"：AW/W 正常握手但不写 HBM，
//               B 回 DECERR。观测：DONE 是否照发（预期是，不等 B）、
//               crd_stbaxi_o[6](d_err) 是否上报（GM sresp→axi_err 采样窗）。
//   AWHANG=1  → awready 恒 0（H1 对照：BMC 对 SMI 主口 AW 不服务）。
//               预期：reqb 满 → saccept=0 → FSM 卡死 → TIMEOUT。
//               板上 DONE 正常 ⇒ 若此场景挂死则排除"AW 挂死"。
//   BHANG=1   → AW/W 正常、B 永不回。观测 GM 是否被 B 积压拖死。
//=========================================================================
`timescale 1ns/1ps
module tb_stb_dice;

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

// STBAXI one-hot 状态编码（与 RTL localparam 一致）
localparam ST_IDLE        = 5'b0_0001;
localparam ST_RECV_BUFFER = 5'b0_0010;
localparam ST_RECV_DATA   = 5'b0_0100;
localparam ST_DONE        = 5'b1_0000;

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

// v8 诊断口（2026-10-31）：{stbaxi_state[13:9], stb_state[8:4], gm_mwrite[3],
//   gm_saccept[2], gm_svalid[1], axi_err_sticky[0]}
wire [13:0] dbg_stb_diag;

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
    .axism_s_tuser (128'd0),
    .dbg_stb_diag  (dbg_stb_diag)
);

// ---------------- UR 模型（1 拍读延迟，ramp 数据） ----------------
reg [7:0] ur_mem [0:UR_BYTES-1];
integer ur_off;
integer surplus;

wire [14:0] ur_addr_al = {ur_addr[14:4], 4'b0000};
always @(posedge clk) begin
    if (ur_re) begin
        ur_rdata <= {ur_mem[ur_addr_al+15], ur_mem[ur_addr_al+14], ur_mem[ur_addr_al+13], ur_mem[ur_addr_al+12],
                     ur_mem[ur_addr_al+11], ur_mem[ur_addr_al+10], ur_mem[ur_addr_al+ 9], ur_mem[ur_addr_al+ 8],
                     ur_mem[ur_addr_al+ 7], ur_mem[ur_addr_al+ 6], ur_mem[ur_addr_al+ 5], ur_mem[ur_addr_al+ 4],
                     ur_mem[ur_addr_al+ 3], ur_mem[ur_addr_al+ 2], ur_mem[ur_addr_al+ 1], ur_mem[ur_addr_al+ 0]};
    end
end

function automatic [15:0] elem_val(input integer r, input integer e);
    elem_val = {r[3:0], e[11:0]};
endfunction

task automatic fill_ur(input integer r);
    integer e;
    begin
        for (e = 0; e < ROUND_ELEMS; e = e + 1) begin
            ur_mem[ur_off + 2*e  ] = elem_val(r, e) & 8'hFF;
            ur_mem[ur_off + 2*e+1] = (elem_val(r, e) >> 8) & 8'hFF;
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
integer wlow_len;             // plusarg WLOW: wlast 握手后强制 wready 低的拍数
integer wlow_cnt;             // WLOW 倒数
integer alow_len;             // plusarg ALOW: AW 握手后强制 awready 低的拍数
integer alow_cnt;             // ALOW 倒数 —— 板上 BMC 排队致 reqb 滞留的等效注入:
                              // 下一 burst 首拍 reqb 满 → saccept=0 命中 RECV_BUFFER
integer single_mode;          // plusarg SINGLE: brst=0 单 beat store（decode_rsqrt 形态）
integer decerr_mode;          // plusarg DECERR: 写被吞（不写 HBM）+ B 回 DECERR
integer awhang_mode;          // plusarg AWHANG: awready 恒 0
integer bhang_mode;           // plusarg BHANG: B 永不回
integer n_err_resp;           // crd_stbaxi_o[6](d_err) 上报次数

// 2026-10-31: W-等-AW 保护。TB 从机用 aw_queue 队头关联 W 拍，若 GM 在
// AW 握手前先发出 W（AXI 合法），cur_aw 会取到旧队头 → 假失配（新旧 RTL
// 同现 184 个，与修复无关）。真实 HBM/BMC 有独立 AW/W 缓冲，这里用 wready
// 反压让 W 必在 AW 落袋后再收，等效且安全。
wire aw_avail = (aw_rd != aw_wr) || (awvalid && awready);

wire [43:0] cur_aw    = ((aw_rd == aw_wr) && awvalid && awready) ? {awlen, awaddr} : aw_queue[aw_rd[5:0]];
wire [39:0] cur_wbase = cur_aw[39:0];
wire [3:0]  cur_wlen  = cur_aw[43:40];

reg wready_mode;              // WSTALL 模式产生的 base ready

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        aw_wr <= 0; aw_rd <= 0; w_beat_cnt <= 0;
        bvalid <= 1'b0; bresp <= 2'b00; bid <= 3'd0;
        stall_cnt <= 0;
        wlow_cnt <= 0;
        alow_cnt <= 0;
    end else begin
        if (awvalid && awready) begin
            aw_queue[aw_wr[5:0]] <= {awlen, awaddr};
            aw_wr <= aw_wr + 1;
            $display("[%0t] AW: addr=%h len=%0d", $time, awaddr, awlen);
            if (alow_len > 0) alow_cnt <= alow_len;
        end else if (alow_cnt > 0) begin
            alow_cnt <= alow_cnt - 1;
        end
        if (wvalid && wready) begin
            // DECERR=1：模拟"BMC 把写路由进洞"——握手照走、数据吞掉不写 HBM、
            // B 回 DECERR。复现 BAD-A 签名（DONE 照发 + 零落点）并观测 d_err。
            if (!decerr_mode) begin
                for (int b = 0; b < 16; b = b + 1)
                    if (wstrb[b]) hbm[cur_wbase + w_beat_cnt*16 + b] <= wdata[b*8 +: 8];
                if (w_beat_cnt == 0)
                    $display("[%0t] W0: base=%h data=%h wlast=%0b", $time, cur_wbase, wdata, wlast);
            end
            if (wlast) begin
                if (w_beat_cnt != cur_wlen)
                    $display("[%0t] WLAST_ERR: base=%h beats=%0d awlen=%0d", $time, cur_wbase, w_beat_cnt+1, cur_wlen+1);
                w_beat_cnt <= 0;
                aw_rd <= aw_rd + 1;
                if (!bhang_mode) begin
                    bvalid <= 1'b1;
                    bresp  <= decerr_mode ? 2'b11 : 2'b00;   // DECERR / OKAY
                end
                // WLOW: burst 尾拍后强制 wready 低 wlow_len 拍 → wb 滞留
                // → saccept=0 跨 burst 覆盖下一 burst 的 RECV_BUFFER 首拍
                // (物理上等价板上 8 SMC 共享 BMC 排队导致的 wb 未排空)。
                if (wlow_len > 0) wlow_cnt <= wlow_len;
            end else begin
                w_beat_cnt <= w_beat_cnt + 1;
            end
        end else if (bvalid && bready) begin
            bvalid <= 1'b0;
        end
        if ((wlow_cnt > 0) && !(wvalid && wready && wlast && (wlow_len > 0)))
            wlow_cnt <= wlow_cnt - 1;
        stall_cnt <= stall_cnt + 1;
    end
end

reg awready_mode;             // AWSTALL 模式产生的 base ready

// ready 生成：0=常高；1=每拍翻转(50%)；2=3 拍低/13 拍高；3=伪随机 25% 低
always @(*) begin
    case (awstall_mode)
        0: awready_mode = 1'b1;
        1: awready_mode = stall_cnt[0];
        2: awready_mode = (stall_cnt % 16) < 13;
        default: awready_mode = 1'b1;
    endcase
    awready = !awhang_mode && awready_mode && (alow_cnt == 0);
    case (wstall_mode)
        0: wready_mode = 1'b1;
        1: wready_mode = stall_cnt[0];
        2: wready_mode = (stall_cnt % 16) < 13;
        3: wready_mode = ((stall_cnt * 32'd2654435761) >> 28) > 1;
        default: wready_mode = 1'b1;
    endcase
    wready = wready_mode && aw_avail && (wlow_cnt == 0);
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

task automatic send_stbaxi(input [39:0] base, input [3:0] iid, input [3:0] brst);
    begin
        @(posedge clk);
        cru_stbaxi_i <= {5'd0, iid, 40'd0, base, brst, 4'd0, 4'd0, 1'b1};
        @(posedge clk);
        cru_stbaxi_i <= 102'd0;
        sent_stbaxi = sent_stbaxi + 1;
    end
endtask

always @(posedge clk) begin
    if (crd_stb_o[0] && crd_stb_o[1])       done_stb = done_stb + 1;
    if (crd_stbaxi_o[0] && crd_stbaxi_o[1]) done_stbaxi = done_stbaxi + 1;
    // d_err 上报计数（crd_stbaxi_o[6] 与 valid 同拍有效）
    if (crd_stbaxi_o[0] && crd_stbaxi_o[6]) n_err_resp = n_err_resp + 1;
end

// ---------------- 监控 ----------------
integer n_blind_send;
integer n_gif_beats;
integer n_axi_wbeats;
integer max_residue;
integer inv_err;        // 黄金不变式 residue_F == (head-tail)%64 违规拍数
integer n_rb_starve;    // RECV_BUFFER && !saccept && residue 够 的有害窗口拍数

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

        // 黄金不变式：residue 记账必须恒等于 head-tail（mod 64）。
        // 修复前 saccept=0 命中 RECV_BUFFER → tail 走 residue 不走 → 破。
        if (dut.u_stb_ur_axi_conv.r_axism_s_residue_byte_sum_F !==
            ((dut.u_stb_ur_axi_conv.r_array_head_post - dut.u_stb_ur_axi_conv.r_array_tail_post) & 6'h3f)) begin
            if (inv_err < 10)
                $display("[%0t] INV_ERR: residue=%0d head=%0d tail=%0d state=%0d saccept=%b bsl=%0d tready=%b tvalid=%b",
                         $time,
                         dut.u_stb_ur_axi_conv.r_axism_s_residue_byte_sum_F,
                         dut.u_stb_ur_axi_conv.r_array_head_post,
                         dut.u_stb_ur_axi_conv.r_array_tail_post,
                         dut.u_stb_ur_axi_conv.r_stbaxi_current_state,
                         dut.w_gm_saccept,
                         dut.u_stb_ur_axi_conv.r_burst_send_len,
                         dut.u_stb_ur_axi_conv.axism_s_tready,
                         dut.u_stb_ur_axi_conv.axism_s_tvalid);
            inv_err = inv_err + 1;
        end

        // 有害窗口计数：RECV_BUFFER 拍 saccept=0 且 residue 够（修复前每拍=虚增16B）
        if ((dut.u_stb_ur_axi_conv.r_stbaxi_current_state == ST_RECV_BUFFER) &&
            !dut.w_gm_saccept &&
            (dut.u_stb_ur_axi_conv.r_axism_s_residue_byte_sum_F >= dut.u_stb_ur_axi_conv.w_axi_send_byte_sum))
            n_rb_starve = n_rb_starve + 1;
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
                if (e < 64)              bad_head = bad_head + 1;
                if (e >= ROUND_ELEMS-64) bad_tail = bad_tail + 1;
            end
        end
        if (first_bad < 0)
            $display("[CHECK] round %0d: CLEAN (2048/2048 元素全对)", r);
        else begin
            $display("[CHECK] round %0d: 失配 first=%0d last=%0d, 头64元素坏 %0d 个, 尾64元素坏 %0d 个",
                     r, first_bad, last_bad, bad_head, bad_tail);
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
integer cfgrst_mode;
integer insts_per_sub;        // SINGLE: 64×16B ; 默认: 4×256B
integer bytes_per_inst;
initial begin
    if (!$value$plusargs("AWSTALL=%d", awstall_mode)) awstall_mode = 0;
    if (!$value$plusargs("WSTALL=%d",  wstall_mode))  wstall_mode  = 0;
    if (!$value$plusargs("UR_OFF=%d",  ur_off))       ur_off       = 0;
    if (!$value$plusargs("SURPLUS=%d", surplus))      surplus      = 0;
    if (!$value$plusargs("CFGRST=%d",  cfgrst_mode))  cfgrst_mode  = 0;
    if (!$value$plusargs("WLOW=%d",    wlow_len))     wlow_len     = 0;
    if (!$value$plusargs("ALOW=%d",    alow_len))     alow_len     = 0;
    if (!$value$plusargs("SINGLE=%d",  single_mode))  single_mode  = 0;
    if (!$value$plusargs("DECERR=%d",  decerr_mode))  decerr_mode  = 0;
    if (!$value$plusargs("AWHANG=%d",  awhang_mode))  awhang_mode  = 0;
    if (!$value$plusargs("BHANG=%d",   bhang_mode))   bhang_mode   = 0;
    $display("=== tb_stb_dice: AWSTALL=%0d WSTALL=%0d UR_OFF=%0d SURPLUS=%0d CFGRST=%0d WLOW=%0d ALOW=%0d SINGLE=%0d DECERR=%0d AWHANG=%0d BHANG=%0d ===",
             awstall_mode, wstall_mode, ur_off, surplus, cfgrst_mode, wlow_len, alow_len,
             single_mode, decerr_mode, awhang_mode, bhang_mode);

    cru_stb_i = 50'd0; cru_stbaxi_i = 102'd0;
    crd_stb_i = 6'd0;  crd_stbaxi_i = 7'd0;
    ur_rdata = 128'd0;
    sent_stb = 0; done_stb = 0; sent_stbaxi = 0; done_stbaxi = 0;
    n_blind_send = 0; n_gif_beats = 0; n_axi_wbeats = 0; max_residue = 0;
    inv_err = 0; n_rb_starve = 0; n_err_resp = 0;
    err_cnt = 0;
    insts_per_sub = single_mode ? 64 : STBAXI_PER_SUB;   // 64×16B = 4×256B = 1024B
    bytes_per_inst = single_mode ? 16 : 256;

    rst_n = 1'b0;
    repeat (20) @(posedge clk);
    rst_n = 1'b1;
    repeat (20) @(posedge clk);

    for (r = 0; r < NROUNDS; r = r + 1) begin
        t0 = $time;
        fill_ur(r);
        for (s = 0; s < SUBS; s = s + 1) begin
            while ((sent_stb - done_stb) >= 3) @(posedge clk);
            send_stb(ur_off[14:0] + s*SUB_BYTES, 8'd4, 9'd255, 6'd16, r[3:0]);
            for (j = 0; j < insts_per_sub; j = j + 1) begin
                while ((sent_stbaxi - done_stbaxi) >= 3) @(posedge clk);
                send_stbaxi(r*ROUND_BYTES + s*SUB_BYTES + j*bytes_per_inst, r[3:0],
                            single_mode ? 4'd0 : 4'd15);
            end
        end
        if (surplus) begin
            while ((sent_stb - done_stb) >= 3) @(posedge clk);
            send_stb(ur_off[14:0] + ROUND_BYTES - 16, 8'd3, 9'd15, 6'd0, r[3:0]);
        end
        while (done_stbaxi < (r+1)*SUBS*insts_per_sub) @(posedge clk);
        repeat (INTER_ROUND_GAP) @(posedge clk);
        $display("[%0t] round %0d store 完成 (done_stbaxi=%0d)", $time, r, done_stbaxi);
        if (cfgrst_mode) begin
            // 模拟修复后的 smc_rst_n：轮间 host cfg_rst → 数据面 16 拍复位
            rst_n = 1'b0;
            repeat (16) @(posedge clk);
            rst_n = 1'b1;
            repeat (20) @(posedge clk);
            $display("[%0t] round %0d 后注入 cfg_rst (rst_n 低 16 拍)", $time, r);
        end
    end

    repeat (1000) @(posedge clk);

    $display("=== 统计: blind_send=%0d gif_beats=%0d axi_wbeats=%0d max_residue=%0d rb_starve=%0d inv_err=%0d err_resp=%0d ===",
             n_blind_send, n_gif_beats, n_axi_wbeats, max_residue, n_rb_starve, inv_err, n_err_resp);
    for (r = 0; r < NROUNDS; r = r + 1) check_round(r);

    if (decerr_mode) begin
        // DECERR 场景 = 模拟"H2 写被路由进洞吞掉"。预期 BAD-A 精确签名：
        // done 全部照发 + HBM 零落点（err_cnt 全量）。
        // 2026-10-31 判据修复后（AXI_DECERR_W 3'd6→3'd7）新增断言：B 回 DECERR
        // 必须被 sticky err 捕获（dbg_stb_diag[0]==1）；crd err 位（err_resp）
        // 采样窗只盖 FSM 活动期、单 beat 场景 B 常在 FSM 退后才到，可为 0。
        if ((done_stbaxi == NROUNDS*SUBS*insts_per_sub) && (err_cnt == NROUNDS*ROUND_ELEMS)
            && dbg_stb_diag[0])
            $display("==== TEST PASS (BAD-A 签名复现: DONE 照发 + 零落点 + sticky_err=1 + err_resp=%0d) ====", n_err_resp);
        else if ((done_stbaxi == NROUNDS*SUBS*insts_per_sub) && (err_cnt == NROUNDS*ROUND_ELEMS) && !dbg_stb_diag[0])
            $display("==== TEST FAIL (DECERR 未被捕获: sticky_err=0, 判据修复未生效) ====");
        else
            $display("==== TEST NOTE: done=%0d/%0d err_cnt=%0d/%0d err_resp=%0d sticky=%0d ====",
                     done_stbaxi, NROUNDS*SUBS*insts_per_sub, err_cnt, NROUNDS*ROUND_ELEMS, n_err_resp, dbg_stb_diag[0]);
    end else if (bhang_mode) begin
        // BHANG：观测 GM 是否被 B 积压拖死。数据应全落（AW/W 正常）。
        if (err_cnt == 0)
            $display("==== TEST NOTE (BHANG: 数据全落, done=%0d/%0d — GM 不等 B 即 DONE) ====",
                     done_stbaxi, NROUNDS*SUBS*insts_per_sub);
        else
            $display("==== TEST FAIL (BHANG): err_cnt=%0d ====", err_cnt);
    end else if (surplus) begin
        // IQ 侧盈余属 host 契约层场景（problemA 已定性）：数据重放失配可预期，
        // 但 RTL 记账不变式必须保持（证明 RTL 不再自产盈余）。
        if (inv_err == 0)
            $display("==== TEST PASS (SURPLUS 场景: 记账不变式保持, err_cnt=%0d 为契约层重放) ====", err_cnt);
        else
            $display("==== TEST FAIL: SURPLUS 下 inv_err=%0d (RTL 自产盈余) ====", inv_err);
    end else begin
        if ((err_cnt == 0) && (inv_err == 0))
            $display("==== TEST PASS: 全部 %0d 轮位精确 + 记账不变式保持 ====", NROUNDS);
        else
            $display("==== TEST FAIL: err_cnt=%0d inv_err=%0d ====", err_cnt, inv_err);
    end
    $finish;
end

initial begin
    #5_000_000;
    $display("==== TIMEOUT (done_stbaxi=%0d) ====", done_stbaxi);
    $finish;
end

initial begin
    $dumpfile("tb_stb_dice.vcd");
    $dumpvars(1, tb_stb_dice);
end

endmodule
