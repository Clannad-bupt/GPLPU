#!/bin/bash
# _ila_snapshot.sh <outbase> [ltx] [probe_py] — 立拍静态波形; 给 probe 则先跑一遍再拍
OUT="$1"; LTX="$2"; PROBE="$3"
cd /home/zwz
rm -f "${OUT}.csv" "${OUT}.ila" "_ila_${OUT}.log"
pgrep -f hw_server >/dev/null || {
  nohup /tools/Xilinx/Vivado/2021.2/bin/hw_server > /home/zwz/_hw_server.log 2>&1 &
  sleep 5
}
if [ -n "$PROBE" ]; then
  echo "先跑 probe: $PROBE"
  python3 "$PROBE" > /home/zwz/_ila_probe.log 2>&1
  grep -E 'run1\]|判定|got|PASS|INT|DONE' /home/zwz/_ila_probe.log | head -6
fi
/tools/Xilinx/Vivado/2021.2/bin/vivado -mode batch -source /home/zwz/_ila_snapshot.tcl -tclargs "$OUT" $LTX > "_ila_${OUT}.log" 2>&1
grep -E 'SAMPLE_COUNT|CAPTURE|SNAPSHOT|CSV err' "_ila_${OUT}.log" | head
ls -la "${OUT}".* 2>/dev/null
