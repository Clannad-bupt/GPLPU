#!/bin/bash
# f2fix_bit6 (job 7791) 5 分钟心跳监视
OUT=/home/weizhi.zhou/u280_build_20261017/u280_debug/logs/build_f2fix_bit6.out
IMPL=/home/weizhi.zhou/u280_build_20261017/u280_debug/logs/impl.log
LOG=/home/weizhi.zhou/u280_build_20261017/u280_debug/logs/watch_f2fix_bit6.log
echo "[$(date '+%F %T')] monitor start, job7791" >> "$LOG"
while true; do
  ST=$(/ic/ibm/lsf/10.1/linux3.10-glibc2.17-x86_64/bin/bjobs 7791 2>/dev/null | tail -1 | awk '{print $3}')
  [ -z "$ST" ] && ST=DONE_or_EXIT
  PROG=""
  [ -f "$OUT" ] && PROG=$(tail -1 "$OUT" | cut -c1-80)
  IMPL_PROG=""
  [ -f "$IMPL" ] && IMPL_PROG="impl:$(tail -1 "$IMPL" | cut -c1-60) mtime=$(stat -c %y "$IMPL" | cut -c1-19)"
  echo "[$(date '+%F %T')] job7791=$ST out_mtime=$([ -f "$OUT" ] && stat -c %y "$OUT" | cut -c1-19 || echo none) $IMPL_PROG $PROG" >> "$LOG"
  if [ "$ST" = "DONE_or_EXIT" ] || echo "$ST" | grep -qE "DONE|EXIT"; then
    echo "[$(date '+%F %T')] job 7791 ended, final check:" >> "$LOG"
    grep -E "DBG_IMPL_OK|FATAL|ERROR|Checksum" "$OUT" 2>/dev/null | tail -5 >> "$LOG"
    echo "[$(date '+%F %T')] monitor exit" >> "$LOG"
    exit 0
  fi
  sleep 300
done
