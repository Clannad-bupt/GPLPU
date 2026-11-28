#!/bin/bash
# v12 bit 构建（2026-11-04 §37 版）：v11b 全部内容（§25 CSR + lsu seen_nonempty +
#   §27/§31/§35 探针 143 口 + 修复①-⑦ + err 解沉 CSR 0x028）之上，加 §36.4 定案修复：
#   F1  inst_queen 落地写范围闸（[base, base+wr_cnt)）+ 请求保持（闸挡请求不丢，
#       写落地当拍服务；流自节流到写落地速率，slow-drip 不再死锁/不再读处女槽）
#   F2  w_prog_done 加 wr_cnt!=0（幻影 done 禁）+ hold 未决禁 done（末笔在保持中不早产）
#   F3  rdi_data_valid 按 rdi_iqsid_new 解串台（杀 4 路 OR 跨 lane 串扰，q14 同获益）
#   F4  queen invalid（bit0=0）发射不占 outstanding ×4 分支（§36.4 exec_cnt 卡 1 正解）
#   F5  iic start 挂起锁存 + amount 门控首取指（start 早于写落地=竞速活捉并自愈）
#   探针 §37（4 组/133bit，v11b 143 口全保留，总量 146 组/2922bit < 4096 上限）：
#       g_iq27_wri[22:0]（写口抓 wri_data==0=C1 实锤）
#       g_iq27_refill[70:0]（重填握手全账：首写晚于 start_new=C2 实锤）
#       g_iq27_fetch[26:0]（iic F5 挂起现场）+ g_q27_memcnt[11:0]（queen 收发账）
#   机制判别：C1=SGDMA 下载首批 16B 腐蚀 vs C2=start 弹出先于写落地（附录 J/K）。
cd /home/weizhi.zhou/u280_build_20261017/u280_debug
export VIVADO_BIN=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
export VIVADO_JOBS=16
exec ./run_debug_build.sh all
