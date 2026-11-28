#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly report_root="$work_root/reports"
readonly job=impl_8smc_ssi_balanceslls_nophys_altclb
readonly output_dir="$report_root/$job"
readonly archive_root="$report_root/impl_recovery_archive"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[[ "$(id -un)" == bupt ]] || die "archive must execute as bupt"
cd "$work_root"

[[ -f "$report_root/${job}.exit" ]] || die "missing job exit file"
[[ "$(tr -d '[:space:]' <"$report_root/${job}.exit")" == 143 ]] ||
    die "job exit is not the expected SIGTERM status 143"
[[ -d "$output_dir" ]] || die "missing job output directory"
grep -Fq 'PLACE_DIRECTIVE=SSI_BalanceSLLs' "$report_root/${job}.command" ||
    die "command evidence does not prove SSI_BalanceSLLs"
grep -Fq 'PRE_ROUTE_PHYS_OPT_DIRECTIVE=NONE' "$report_root/${job}.command" ||
    die "command evidence does not prove skipped pre-route phys-opt"
grep -Fq 'ROUTE_DIRECTIVE=AlternateCLBRouting' "$report_root/${job}.command" ||
    die "command evidence does not prove AlternateCLBRouting"
grep -Fq 'Number of Nodes with overlaps = 419879' "$report_root/${job}.log" ||
    die "job log does not contain the terminal observed overlap count"

if pgrep -af 'vivado|vrs' | grep -F "$work_root" >/dev/null 2>&1; then
    pgrep -af 'vivado|vrs' | grep -F "$work_root" >&2 || true
    die "a workspace Vivado/vrs process is still active"
fi

archive="$archive_root/$(date -u +%Y%m%dT%H%M%SZ)_ssi_balanceslls_nophys_altclb_user_stopped_repeated_congestion"
[[ ! -e "$archive" ]] || die "archive destination already exists: $archive"
mkdir -p "$archive/job_evidence" "$archive/output"

for suffix in command console exit jou log nohup runner.pid source_checksum_validation.txt; do
    source="$report_root/${job}.${suffix}"
    [[ -f "$source" ]] || die "missing evidence file: $source"
    cp -p --reflink=auto -- "$source" "$archive/job_evidence/"
done

cp -a --reflink=auto -- "$output_dir/." "$archive/output/"
cp -p --reflink=auto -- \
    "$work_root/scripts/repair_moreglobal_preserve.tcl" \
    "$work_root/scripts/run_ssi_balanceslls_nophys_altclb_recovery.sh" \
    "$work_root/scripts/archive_ssi_balanceslls_nophys_altclb_user_stopped.sh" \
    "$archive/"

cat >"$archive/TERMINATION.txt" <<'EOF'
CLASSIFICATION=USER_REQUESTED_STOP
SIGNAL=SIGTERM
EXIT_STATUS=143
REASON=Repeated severe congestion curve; user authorized strategy change before authoritative route failure.
LAST_COMPLETED_PHASE=Phase 4.2 Global Iteration 1
LAST_NODE_OVERLAPS=419879
ROUTE_STATUS_AFTER_ROUTE=NOT_AVAILABLE
VIVADO_ROUTE_FAILURE=NOT_CLAIMED
EOF
printf '%s\n' "$archive" >"$archive/ARCHIVE_PATH.txt"

(
    cd "$archive"
    find . -type f ! -name SHA256SUMS -print0 |
        sort -z |
        xargs -0 sha256sum >SHA256SUMS
    sha256sum -c SHA256SUMS
)

chmod -R a-w "$archive"
printf 'ARCHIVE_OK=%s\n' "$archive"
du -sh "$archive"
