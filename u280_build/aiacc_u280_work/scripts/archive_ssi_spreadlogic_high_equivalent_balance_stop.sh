#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly report_root="$work_root/reports"
readonly job=impl_8smc_ssi_spreadlogic_high_nophys_altclb
readonly output_dir="$report_root/$job"
readonly balance_archive="$report_root/impl_recovery_archive/20260727T045459Z_ssi_balanceslls_nophys_altclb_user_stopped_repeated_congestion"
readonly archive_root="$report_root/impl_recovery_archive"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ "$(id -un)" == bupt ]] || die "archive must execute as bupt"
cd "$work_root"
[[ "$(tr -d '[:space:]' <"$report_root/${job}.exit")" == 143 ]] ||
    die "job exit is not the expected SIGTERM status 143"
[[ -d "$output_dir" ]] || die "missing job output directory"
[[ -s "$balance_archive/SHA256SUMS" ]] || die "missing BalanceSLLs archive"
(
    cd "$balance_archive"
    sha256sum -c SHA256SUMS >/dev/null
)

current_log="$report_root/${job}.log"
balance_log="$balance_archive/job_evidence/impl_8smc_ssi_balanceslls_nophys_altclb.log"
for proof in \
    'Phase 1 Placer Initialization | Checksum: 159e4f352' \
    'Phase 2 Global Placement | Checksum: 1a5e42e25' \
    'Phase 3 Detail Placement | Checksum: 1d46cc7b0' \
    'INFO: [Physopt 32-619] Estimated Timing Summary | WNS=-2.475 | TNS=-21646.105 |'; do
    grep -Fqx "$proof" "$current_log" || die "current log lacks repeat proof: $proof"
    grep -Fqx "$proof" "$balance_log" || die "BalanceSLLs log lacks repeat proof: $proof"
done
grep -Fq 'PLACE_DIRECTIVE=SSI_SpreadLogic_high' "$report_root/${job}.command" ||
    die "command evidence does not prove SSI_SpreadLogic_high"

if pgrep -af 'vivado|vrs' | grep -F "$work_root" >/dev/null 2>&1; then
    pgrep -af 'vivado|vrs' | grep -F "$work_root" >&2 || true
    die "a workspace Vivado/vrs process is still active"
fi

archive="$archive_root/$(date -u +%Y%m%dT%H%M%SZ)_ssi_spreadlogic_high_equivalent_balanceslls_stop"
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
    "$work_root/scripts/run_ssi_spreadlogic_high_nophys_altclb_recovery.sh" \
    "$work_root/scripts/archive_ssi_spreadlogic_high_equivalent_balance_stop.sh" \
    "$archive/"

cat >"$archive/TERMINATION.txt" <<'EOF'
CLASSIFICATION=EQUIVALENT_PLACEMENT_STOP
SIGNAL=SIGTERM
EXIT_STATUS=143
REASON=SSI_SpreadLogic_high produced exactly the same Phase 1/2/3 placement checksums and initial post-placement timing as SSI_BalanceSLLs.
PHASE1_CHECKSUM=159e4f352
PHASE2_CHECKSUM=1a5e42e25
PHASE3_CHECKSUM=1d46cc7b0
INITIAL_POSTPLACE_WNS=-2.475
INITIAL_POSTPLACE_TNS=-21646.105
ROUTE_NOT_STARTED=true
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
