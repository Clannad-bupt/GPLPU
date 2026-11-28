#!/bin/bash
# _ila_run_generic.sh <probe_glob> <compare> <outbase> — 通用捕获编排
PG="$1"; CMP="$2"; OUT="$3"
PROBE="${4:-/home/zwz/_slv1_sentinel_probe.py}"
LTX="$5"
cd /home/zwz
rm -f _ila_armed.flag "${OUT}.csv" "${OUT}.ila" "_ila_${OUT}.log"
pgrep -f hw_server >/dev/null || {
  echo "hw_server 未运行, 启动..."
  nohup /tools/Xilinx/Vivado/2021.2/bin/hw_server > /home/zwz/_hw_server.log 2>&1 &
  sleep 5
}
/tools/Xilinx/Vivado/2021.2/bin/vivado -mode batch -source /home/zwz/_ila_capture_generic.tcl -tclargs "$PG" "$CMP" "$OUT" $LTX > "_ila_${OUT}.log" 2>&1 &
VPID=$!
for i in $(seq 1 180); do
  [ -f _ila_armed.flag ] && break
  kill -0 $VPID 2>/dev/null || break
  sleep 1
done
if [ ! -f _ila_armed.flag ]; then
  echo "ARM 失败:"
  tail -30 "_ila_${OUT}.log"
  kill $VPID 2>/dev/null
  exit 1
fi
echo "ILA armed ($(date +%T)), trigger=$PG==$CMP, 跑 probe ($PROBE)..."
python3 "$PROBE" > /home/zwz/_ila_probe.log 2>&1
echo "probe 完成 ($(date +%T)):"
grep -E 'run1\]|判定|got|PASS|FAIL|INT|DONE' /home/zwz/_ila_probe.log | head -8
for i in $(seq 1 240); do
  kill -0 $VPID 2>/dev/null || break
  sleep 1
done
if kill -0 $VPID 2>/dev/null; then
  echo "看门狗: vivado 超 240s, kill"
  kill $VPID 2>/dev/null
fi
echo "== vivado 关键行 =="
grep -E 'trig probe|SAMPLE_COUNT|CAPTURE|触发|=> ' "_ila_${OUT}.log"
echo "== 产物 =="
ls -la "/home/zwz/${OUT}".* 2>/dev/null
