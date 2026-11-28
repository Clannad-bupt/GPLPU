#!/usr/bin/env bash
set -euo pipefail

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly report_root="$work_root/reports"
readonly artifact_root="$work_root/artifacts"
readonly recovery_job=impl_8smc_ssi_spreadlogic_high
readonly recovery_dir="$report_root/$recovery_job"
readonly source_dcp="$recovery_dir/top_postroute_physopt.dcp"
readonly source_bit="$recovery_dir/aiacc_u280_8smc_100mhz.bit"
readonly job=impl_8smc_finalize
readonly job_log="$report_root/${job}.log"
readonly job_jou="$report_root/${job}.jou"
readonly job_console="$report_root/${job}.console"
readonly job_command="$report_root/${job}.command"
readonly job_exit="$report_root/${job}.exit"
readonly canonical_report_dir="$report_root/impl_8smc"
readonly canonical_bit="$artifact_root/aiacc_u280_8smc_100mhz.bit"
readonly tcl="$work_root/scripts/finalize_full_recovery.tcl"
readonly vivado=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
readonly lock_root="$report_root/impl_recovery_archive"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

require_nonempty() {
    [[ -f "$1" && -s "$1" ]] || die "missing or empty file: $1"
}

record_exit() {
    local status=$1
    local tmp_exit="$job_exit.tmp.$$"
    printf '%s\n' "$status" >"$tmp_exit"
    mv -f -- "$tmp_exit" "$job_exit"
    printf 'END_TIME=%s\nEXIT_STATUS=%s\n' "$(date -Iseconds)" "$status" >>"$job_command"
}

[[ "$(id -un)" == bupt ]] || die "runner must execute as bupt"
cd "$work_root"
require_nonempty "$tcl"
require_nonempty "$source_dcp"
require_nonempty "$source_bit"
require_nonempty "$recovery_dir/SHA256SUMS"
require_nonempty "$report_root/$recovery_job.exit"
require_nonempty "$report_root/$recovery_job.command"
require_nonempty "$report_root/$recovery_job.log"

[[ "$(tr -d '[:space:]' <"$report_root/$recovery_job.exit")" == 0 ]] ||
    die "SSI SpreadLogic-high recovery did not exit successfully"
grep -Fxq 'EXIT_STATUS=0' "$report_root/$recovery_job.command" ||
    die "SSI SpreadLogic-high recovery command record lacks EXIT_STATUS=0"
grep -Fq 'CODEX_ROUTE_REPAIR_OK' "$report_root/$recovery_job.log" ||
    die "SSI SpreadLogic-high recovery log lacks CODEX_ROUTE_REPAIR_OK"

for path in "$job_log" "$job_jou" "$job_console" "$job_command" \
    "$job_exit" "$canonical_report_dir" "$canonical_bit"; do
    [[ ! -e "$path" ]] || die "refusing to overwrite existing path: $path"
done

mkdir -p "$artifact_root" "$lock_root"
exec 8>"$lock_root/.impl_8smc_ssi_spreadlogic_high.lock"
flock -n 8 || die "SSI SpreadLogic-high recovery lock is held"
exec 9>"$lock_root/.impl_8smc_finalize.lock"
flock -n 9 || die "finalization lock is held"

if pgrep -x vivado >/dev/null 2>&1 || pgrep -x vrs >/dev/null 2>&1; then
    pgrep -af 'vivado|vrs' >&2 || true
    die "another Vivado/vrs process is active"
fi

(
    cd "$recovery_dir"
    sha256sum -c SHA256SUMS
) >"$report_root/${job}.source_checksum_validation.txt"

source_dcp_sha=$(sha256sum -- "$source_dcp" | awk '{print $1}')
source_bit_sha=$(sha256sum -- "$source_bit" | awk '{print $1}')
[[ "$source_dcp_sha" =~ ^[0-9a-f]{64}$ ]] || die "invalid DCP digest"
[[ "$source_bit_sha" =~ ^[0-9a-f]{64}$ ]] || die "invalid bitstream digest"

stage_report_dir="$report_root/.impl_8smc.finalize.$$"
stage_bit="$artifact_root/.aiacc_u280_8smc_100mhz.bit.finalize.$$"
[[ ! -e "$stage_report_dir" && ! -e "$stage_bit" ]] ||
    die "staging path collision"

cat >"$job_command" <<EOF
START_TIME=$(date -Iseconds)
USER=$(id -un)
HOST=$(hostname)
RECOVERY_JOB=$recovery_job
SOURCE_DCP=$source_dcp
SOURCE_DCP_SHA256=$source_dcp_sha
SOURCE_BITSTREAM=$source_bit
SOURCE_BITSTREAM_SHA256=$source_bit_sha
STAGE_REPORT_DIR=$stage_report_dir
STAGE_BITSTREAM=$stage_bit
CANONICAL_REPORT_DIR=$canonical_report_dir
CANONICAL_BITSTREAM=$canonical_bit
COMMAND=$vivado -mode batch -notrace -source $tcl -log $job_log -journal $job_jou
EOF

set +e
CODEX_FINAL_SOURCE_DCP="$source_dcp" \
CODEX_FINAL_SOURCE_DCP_SHA256="$source_dcp_sha" \
CODEX_FINAL_SOURCE_BIT="$source_bit" \
CODEX_FINAL_SOURCE_BIT_SHA256="$source_bit_sha" \
CODEX_FINAL_OUTPUT_DIR="$stage_report_dir" \
CODEX_FINAL_STAGED_BIT="$stage_bit" \
CODEX_FINAL_CANONICAL_REPORT_DIR="$canonical_report_dir" \
CODEX_FINAL_CANONICAL_BIT="$canonical_bit" \
    "$vivado" -mode batch -notrace -source "$tcl" \
    -log "$job_log" -journal "$job_jou" 2>&1 | tee "$job_console"
status=${PIPESTATUS[0]}
set -e

if (( status != 0 )); then
    record_exit "$status"
    printf 'CODEX_IMPL_RECOVERY_FINALIZE_RUNNER_FAILED status=%s stage=%s\n' \
        "$status" "$stage_report_dir" >&2
    exit "$status"
fi

trap 'rc=$?; if (( rc != 0 )); then record_exit "$rc"; fi' EXIT

grep -Fq 'CODEX_IMPL_RECOVERY_PROMOTION_OK' "$job_log" ||
    die "Vivado exited zero without promotion success marker"
for required in \
    implementation_summary.txt \
    timing_summary_routed.rpt \
    utilization_hierarchical_routed.rpt \
    drc_routed.rpt \
    congestion_routed.rpt \
    power_routed.rpt \
    clock_interaction_routed.rpt \
    clock_utilization_routed.rpt \
    cdc_routed.rpt \
    bus_skew_routed.rpt \
    methodology_routed.rpt \
    route_status.rpt \
    top_routed.dcp; do
    require_nonempty "$stage_report_dir/$required"
done
require_nonempty "$stage_bit"

(
    cd "$stage_report_dir"
    find . -type f ! -name SHA256SUMS -print0 |
        sort -z |
        xargs -0 sha256sum |
        sed 's|  \./|  |' >SHA256SUMS
    sha256sum -c SHA256SUMS
)

mv -- "$stage_bit" "$canonical_bit"
mv -- "$stage_report_dir" "$canonical_report_dir"

(
    cd "$canonical_report_dir"
    sha256sum -c SHA256SUMS
)
[[ "$(sha256sum -- "$canonical_bit" | awk '{print $1}')" == "$source_bit_sha" ]] ||
    die "canonical bitstream hash mismatch"
[[ "$(sha256sum -- "$canonical_report_dir/top_routed.dcp" | awk '{print $1}')" == "$source_dcp_sha" ]] ||
    die "canonical checkpoint hash mismatch"

record_exit 0
trap - EXIT
printf 'CODEX_IMPL_RECOVERY_FINALIZE_RUNNER_OK reports=%s bit=%s\n' \
    "$canonical_report_dir" "$canonical_bit"
