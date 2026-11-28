#!/usr/bin/env bash
set -u

if [[ $# -lt 2 || $# -gt 3 ]]; then
    echo "usage: $0 <job-name> <tcl-script> [timeout-seconds]" >&2
    exit 2
fi

job_name="$1"
tcl_script="$2"
timeout_seconds="${3:-7200}"
work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
vivado_root=/ic/EDAtools/xilinx/Vivado/2023.2

if [[ ! "$timeout_seconds" =~ ^[1-9][0-9]*$ ]]; then
    echo "timeout-seconds must be a positive integer, got '$timeout_seconds'" >&2
    exit 2
fi

cd "$work_root" || exit 2
rm -f "reports/${job_name}.exit" "reports/${job_name}.log" \
      "reports/${job_name}.jou" "reports/${job_name}.console" \
      "reports/${job_name}.command"

{
    printf 'UTC_START=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'PWD=%s\n' "$PWD"
    printf 'NUM_SMC=%s\n' "${NUM_SMC:-}"
    printf 'VIVADO_JOBS=%s\n' "${VIVADO_JOBS:-8}"
    printf 'TIMEOUT_SECONDS=%s\n' "$timeout_seconds"
    printf 'ARGV='
    printf '%q ' "$0" "$@"
    printf '\n'
} >"reports/${job_name}.command"

# shellcheck disable=SC1091
. "$vivado_root/settings64.sh" >/dev/null 2>&1

set +e
timeout --signal=TERM --kill-after=600s "$timeout_seconds" \
    "$vivado_root/bin/vivado" \
    -mode batch -notrace -source "$tcl_script" \
    -log "reports/${job_name}.log" \
    -journal "reports/${job_name}.jou" \
    >"reports/${job_name}.console" 2>&1
status=$?
set -e

printf '%s\n' "$status" >"reports/${job_name}.exit"
{
    printf 'UTC_END=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'EXIT_STATUS=%s\n' "$status"
} >>"reports/${job_name}.command"
exit "$status"
