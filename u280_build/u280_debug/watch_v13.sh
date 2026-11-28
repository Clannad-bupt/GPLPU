#!/bin/bash
# v13 build watcher (bsub 4699): appends one heartbeat line per minute to
# watch_v13.state. Line = time | job state | newest log mtime | progress marker.
JOB=${1:-4699}
STATE=/home/weizhi.zhou/u280_build_20261017/u280_debug/logs/watch_v13.state
LOGS=/home/weizhi.zhou/u280_build_20261017/u280_debug/logs
while true; do
    js=$(source /ic/ibm/lsf/conf/profile.lsf >/dev/null 2>&1; bjobs -o 'stat' -noheader $JOB 2>/dev/null || echo GONE)
    newest=$(ls -t "$LOGS"/synth.log "$LOGS"/resolve.log "$LOGS"/insert.log "$LOGS"/impl.log "$LOGS"/build_v13.out 2>/dev/null | head -1)
    if [ -n "$newest" ]; then
        mt=$(stat -c '%y' "$newest" | cut -d. -f1)
        prog=$(grep -a "Phase\|WNS\|DBG_IMPL_OK\|DBG_INSERT_OK\|v13-gate\|exit=\|ERROR\|Error" "$newest" 2>/dev/null | tail -1 | cut -c1-120)
        echo "[$(date +%H:%M:%S)] $JOB=${js:-?} | $(basename "$newest") mtime=$mt | $prog" >> "$STATE"
    else
        echo "[$(date +%H:%M:%S)] $JOB=${js:-?} | no logs yet" >> "$STATE"
    fi
    case "$js" in
        DONE|EXIT|GONE) echo "[$(date +%H:%M:%S)] === $JOB final: $js ===" >> "$STATE"; break;;
    esac
    sleep 60
done
