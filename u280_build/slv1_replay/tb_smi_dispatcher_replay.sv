/*****************************************************************************
** tb_smi_dispatcher_replay — 岔2 几何 replay：把 host pwrite 物理拍流重放给
** smi_axi_dispatcher RTL，逐 lane 比对 commit 笔数/数据/写地址 vs case 金样。
**
** 拍级形态（镜像 wrapper 实测模式，dispatcher 头注 :244-258）：
**   每拍 2 周期：c1 gif_addr=上一拍地址（陈旧）/ c2 gif_addr=本拍地址，
**   wdata/wstrb 两周期稳定；run 边界插 idle（valid=0, addr=FFFF_FFFF，
**   tracker 复位 → 下一拍为新鲜）。+define+NO_GAP 去掉 idle（M1 压力）。
**
** 输入文件（gen_replay_vectors.py 产物，+BEATS/+GOLD plusarg 指定）：
**   beats : 每行 "addr(8h) wstrb(4h) wdata(32h) gap_after(1d)"
**   golden: 每行 "lane(2h) payload(48h=192b，已掩 W_i)"
******************************************************************************/
`timescale 1ns/1ps

module tb_smi_dispatcher_replay;

`include "replay_defs.vh"

localparam int MAX_BEATS = 4096;

logic         clk = 0;
logic         rst_n;
logic         axi_addr_clr;
logic         gif_valid;
logic [31:0]  gif_addr;
logic [127:0] gif_wdata;
logic [15:0]  gif_wstrb;
logic         gif_write;
wire          gif_ready;
wire [3:0]    cfg_reg_we;
wire [11:0]   cfg_reg_addr;
wire [127:0]  cfg_wdata;
wire [93:0]   iq_wri_vld;
wire [94*9-1:0] iq_wri_addr;
wire [REPLAY_TOTAL_W-1:0] iq_wri_data_all;

always #5 clk = ~clk;

smi_axi_dispatcher dut (
    .clk(clk), .rst_n(rst_n), .axi_addr_clr(axi_addr_clr),
    .gif_valid(gif_valid), .gif_addr(gif_addr), .gif_wdata(gif_wdata),
    .gif_wstrb(gif_wstrb), .gif_write(gif_write), .gif_ready(gif_ready),
    .cfg_reg_we(cfg_reg_we), .cfg_reg_addr(cfg_reg_addr),
    .cfg_wdata(cfg_wdata),
    .iq_wri_vld(iq_wri_vld), .iq_wri_addr(iq_wri_addr),
    .iq_wri_data_all(iq_wri_data_all)
);

// ---- stimulus storage ----
logic [31:0]  b_addr  [0:MAX_BEATS-1];
logic [15:0]  b_wstrb [0:MAX_BEATS-1];
logic [127:0] b_wdata [0:MAX_BEATS-1];
int           b_gap   [0:MAX_BEATS-1];
int           n_beats = 0;

logic [191:0] goldq [int][$];      // lane -> 期望 commit 队列
int           commit_cnt [int];
int           err_cnt = 0;

task automatic load_beats(string fn);
    int fd, code, gap;
    logic [31:0] a; logic [15:0] s; logic [127:0] d;
    fd = $fopen(fn, "r");
    if (fd == 0) $fatal(1, "cannot open %s", fn);
    n_beats = 0;
    while (!$feof(fd)) begin
        code = $fscanf(fd, "%h %h %h %d\n", a, s, d, gap);
        if (code == 4) begin
            b_addr[n_beats] = a; b_wstrb[n_beats] = s;
            b_wdata[n_beats] = d; b_gap[n_beats] = gap;
            n_beats++;
        end
    end
    $fclose(fd);
    $display("[TB] loaded %0d beats from %s", n_beats, fn);
endtask

task automatic load_gold(string fn);
    int fd, code, lane;
    logic [191:0] p;
    fd = $fopen(fn, "r");
    if (fd == 0) $fatal(1, "cannot open %s", fn);
    while (!$feof(fd)) begin
        code = $fscanf(fd, "%h %h\n", lane, p);
        if (code == 2) goldq[lane].push_back(p);
    end
    $fclose(fd);
    $display("[TB] loaded golden: %0d lanes", goldq.num());
endtask

// ---- commit 检查（c2 采样周期末尾的 posedge）----
always @(posedge clk) begin : p_check
    if (rst_n && gif_valid && gif_write) begin
        for (int i = 0; i < 94; i++) begin
            if (iq_wri_vld[i]) begin
                logic [191:0] got, exp, mask;
                int cnt;
                cnt = commit_cnt.exists(i) ? commit_cnt[i] : 0;
                mask = (192'd1 << REPLAY_W[i]) - 192'd1;
                got = (iq_wri_data_all >> REPLAY_OFF[i]) & mask;
                if (goldq[i].size() == 0) begin
                    $display("[ERR] @%0t lane %0d: extra commit, golden empty", $time, i);
                    err_cnt++;
                end else begin
                    exp = goldq[i].pop_front();
                    if (got !== exp) begin
                        $display("[ERR] @%0t lane %0d commit#%0d: data mismatch got=%h exp=%h", $time, i, cnt, got, exp);
                        err_cnt++;
                    end
                end
                if (iq_wri_addr[i*9 +: 9] !== {2'b0, cnt[6:0]}) begin
                    $display("[ERR] @%0t lane %0d commit#%0d: 写地址 %h != %h",
                             $time, i, cnt, iq_wri_addr[i*9 +: 9], cnt[6:0]);
                    err_cnt++;
                end
                commit_cnt[i] = cnt + 1;
                if (err_cnt > 40) $fatal(1, "too many errors");
            end
        end
    end
end

// ---- 驱动 ----
task automatic drive_beat(int k);
    logic [31:0] stale;
    stale = (k == 0 || b_gap[k-1]) ? 32'hFFFF_FFFF : b_addr[k-1];
`ifdef NO_GAP
    if (k > 0) stale = b_addr[k-1];
`endif
    // c1：陈旧地址 + 本拍数据
    @(negedge clk);
    gif_valid <= 1'b1; gif_write <= 1'b1;
    gif_addr  <= stale;
    gif_wdata <= b_wdata[k]; gif_wstrb <= b_wstrb[k];
    // c2：本拍地址
    @(negedge clk);
    gif_addr <= b_addr[k];
endtask

task automatic drive_idle(int n);
    repeat (n) begin
        @(negedge clk);
        gif_valid <= 1'b0; gif_write <= 1'b0;
        gif_addr  <= 32'hFFFF_FFFF;
        gif_wstrb <= '0; gif_wdata <= '0;
    end
endtask

initial begin
    string fbeats, fgold;
    if (!$value$plusargs("BEATS=%s", fbeats)) fbeats = "_stage0_beats.hex";
    if (!$value$plusargs("GOLD=%s",  fgold))  fgold  = "_stage0_golden.hex";
    load_beats(fbeats);
    load_gold(fgold);

    rst_n = 0; axi_addr_clr = 0;
    gif_valid = 0; gif_write = 0; gif_addr = 32'hFFFF_FFFF;
    gif_wdata = '0; gif_wstrb = '0;
    repeat (8) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);
    axi_addr_clr = 1;            // 清 q_addr_cnt（首 stage 也清一遍对齐）
    @(negedge clk);
    axi_addr_clr = 0;
    repeat (2) @(negedge clk);

    for (int k = 0; k < n_beats; k++) begin
        if (b_addr[k] == 32'hFFFF_FFFF && b_wstrb[k] == 16'hFFFF) begin
            // 操作码：stage 边界 axi_addr_clr 单拍脉冲（T4 跨 stage 重写用）
            @(negedge clk);
            axi_addr_clr <= 1'b1;
            @(negedge clk);
            axi_addr_clr <= 1'b0;
            commit_cnt.delete();   // q_addr_cnt 随 CLR 归零，期望计数器同步复位
        end else begin
            drive_beat(k);
`ifndef NO_GAP
            if (b_gap[k]) drive_idle(3);
`endif
        end
    end
    drive_idle(8);

    // 收尾：金样队列必须全空
    begin
        int total_commits;
        foreach (goldq[l]) begin
            if (goldq[l].size() != 0) begin
                $display("[ERR] lane %0d: 缺 %0d 笔 commit（金样剩余）",
                         l, goldq[l].size());
                err_cnt += goldq[l].size();
            end
        end
        total_commits = 0;
        foreach (commit_cnt[l]) total_commits += commit_cnt[l];
        $display("[TB] ===== lanes committed: %0d, total commits: %0d =====",
                 commit_cnt.num(), total_commits);
    end
    if (err_cnt == 0) $display("[TB] REPLAY PASS");
    else              $display("[TB] REPLAY FAIL: %0d errors", err_cnt);
    $finish;
end

endmodule
