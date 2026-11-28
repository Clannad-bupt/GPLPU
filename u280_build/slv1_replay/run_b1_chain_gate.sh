#!/bin/bash
# B1 链挂死流 × v16 dispatcher —— 单次重放门（2026-11-11）
# 用法：bsub -q normal -o b1chain_gate.log < run_b1_chain_gate.sh
# （stdin 提交 = 脚本本体免 NFS 陈旧；beats 文件 base64 内联同理）
# 预测（gen_b1_chain_replay.py 逐行锁定）：
#   lane26: 5 commits（金样 4）→ extra commit ×1（幻影词 bit0=0 = invalid）
#   lane27: 3 commits（金样 4）→ commit#2 数据不符（字节16-18 清零）+ 缺 1 笔
#   总计 REPLAY FAIL: 3 errors —— 任何 PASS 或错误数不符都说明模型/证据链断裂
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_replay

B64='@@B1CHAIN_B64@@'
echo "$B64" | base64 -d > ./_b1_chain_beats.hex
echo "beats md5: $(md5sum _b1_chain_beats.hex)"
# 鲜度闸：解码后 md5 必须等于 dnode28 侧生成值
EXPECT=2d5f6a378c01d77baeeee87f4585b9e9
for i in 1 2 3 4 5 6; do
    got=$(md5sum _b1_chain_beats.hex | cut -d' ' -f1)
    [ "$got" = "$EXPECT" ] && { echo "MD5_FRESH_OK (try $i)"; break; }
    echo "MD5 stale ($got), sleep 20 (try $i)"; sleep 20
    echo "$B64" | base64 -d > ./_b1_chain_beats.hex
    [ "$i" = 6 ] && { echo "MD5_FRESH_FAIL"; exit 1; }
done

echo "=== sim v16 b1_chain ==="
./simv_gate_v16 +BEATS=_b1_chain_beats.hex +GOLD=_t_golden.hex \
    -l sim_gate_v16_b1chain.log
/bin/grep -E "\[ERR\]|\[TB\]" sim_gate_v16_b1chain.log || true
echo ALL_DONE
