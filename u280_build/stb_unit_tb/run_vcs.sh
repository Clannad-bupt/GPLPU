#!/bin/bash
# tb_stb_round: 单元仿真验证 store 轮边界丢数（问题 A）
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/stb_unit_tb
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

echo "=== VCS compile ==="
vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMC/stb \
    $SRC/SMC/stb/stb_top.v \
    $SRC/SMC/stb/stb_ur_axi_conv.v \
    -F $SRC/DW_axi_gm/DW_axi_gm.f \
    tb_stb_round.sv \
    -o simv_stb -l compile.log

echo "=== sim WSTALL=0 (AXI 常 ready) ==="
./simv_stb +WSTALL=0 +AWSTALL=0 -l sim_w0.log
echo "=== sim WSTALL=1 (wready 50%) ==="
./simv_stb +WSTALL=1 +AWSTALL=0 -l sim_w1.log
echo "=== sim WSTALL=2 (wready 3/16 低) ==="
./simv_stb +WSTALL=2 +AWSTALL=0 -l sim_w2.log
echo "=== UR 非对齐扫描 (WSTALL=0) ==="
for off in 2 4 8 12; do
  echo "=== sim UR_OFF=$off ==="
  ./simv_stb +WSTALL=0 +AWSTALL=0 +UR_OFF=$off -l sim_off$off.log
done
echo "=== 合成盈余: 每轮末最后一拍 x3 注入 (WSTALL=0) ==="
./simv_stb +WSTALL=0 +AWSTALL=0 +SURPLUS=1 -l sim_surplus.log
echo "=== 合成盈余 + 反压 (WSTALL=1) ==="
./simv_stb +WSTALL=1 +AWSTALL=0 +SURPLUS=1 -l sim_surplus_w1.log

echo "ALL_DONE"
