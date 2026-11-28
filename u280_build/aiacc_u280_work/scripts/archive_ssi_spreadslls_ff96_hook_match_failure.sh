#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly report_root="$work_root/reports"
readonly job=impl_8smc_ssi_spreadslls_ff96_nophys_altclb
readonly output_dir="$report_root/$job"
readonly archive_root="$report_root/impl_recovery_archive"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
[[ "$(id -un)" == bupt ]] || die "archive must execute as bupt"
cd "$work_root"
[[ "$(tr -d '[:space:]' <"$report_root/${job}.exit")" == 1 ]] ||
    die "job exit is not the expected hook failure status 1"
[[ -d "$output_dir" ]] || die "missing output directory"
grep -Fq "CODEX_ROUTE_REPAIR_FAILED ERROR=Expected exactly one force-fanout net" \
    "$report_root/${job}.log" || die "missing hook match failure proof"
grep -Fq "got 0" "$report_root/${job}.log" || die "missing zero-match proof"
! grep -Fq 'Command: place_design' "$report_root/${job}.log" ||
    die "placement unexpectedly started"

if pgrep -af 'vivado|vrs' | grep -F "$work_root" >/dev/null 2>&1; then
    pgrep -af 'vivado|vrs' | grep -F "$work_root" >&2 || true
    die "a workspace Vivado/vrs process is still active"
fi

archive="$archive_root/$(date -u +%Y%m%dT%H%M%SZ)_ssi_spreadslls_ff96_preplace_hook_match_failure"
mkdir -p "$archive/job_evidence" "$archive/output"
for suffix in command console exit jou log nohup runner.pid source_checksum_validation.txt; do
    source="$report_root/${job}.${suffix}"
    [[ -f "$source" ]] || die "missing evidence file: $source"
    cp -p --reflink=auto -- "$source" "$archive/job_evidence/"
done
cp -a --reflink=auto -- "$output_dir/." "$archive/output/"
cp -p --reflink=auto -- \
    "$work_root/scripts/repair_moreglobal_preserve.tcl" \
    "$work_root/scripts/run_ssi_spreadslls_ff96_nophys_altclb_recovery.sh" \
    "$work_root/scripts/archive_ssi_spreadslls_ff96_hook_match_failure.sh" \
    "$work_root/scripts/analyze_smi_dispatcher_fanout.tcl" \
    "$report_root/smi_dispatcher_fanout_analysis.tsv" \
    "$archive/"
cat >"$archive/FAILURE_CLASSIFICATION.txt" <<'EOF'
CLASSIFICATION=PRE_PLACE_HOOK_NAME_PATTERN_MATCH_FAILURE
EXIT_STATUS=1
PLACEMENT_STARTED=false
SOURCE_DCP_REUSED_FOR_NEXT_ATTEMPT=true
REPAIR_FAILURE_DCP_REUSED=false
FIX=Use exact NAME property filter instead of get_nets name pattern containing square brackets.
EOF
printf '%s\n' "$archive" >"$archive/ARCHIVE_PATH.txt"
(
    cd "$archive"
    find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum >SHA256SUMS
    sha256sum -c SHA256SUMS
)
chmod -R a-w "$archive"
printf 'ARCHIVE_OK=%s\n' "$archive"
du -sh "$archive"
