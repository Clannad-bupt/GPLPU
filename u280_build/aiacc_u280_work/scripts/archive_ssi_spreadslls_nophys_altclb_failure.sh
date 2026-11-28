#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly report_root="$work_root/reports"
readonly job=impl_8smc_ssi_spreadslls_nophys_altclb
readonly output_dir="$report_root/$job"
readonly archive_root="$report_root/impl_recovery_archive"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[[ "$(id -un)" == bupt ]] || die "archive must execute as bupt"
cd "$work_root"

[[ -f "$report_root/${job}.exit" ]] || die "missing job exit file"
[[ "$(tr -d '[:space:]' <"$report_root/${job}.exit")" == 1 ]] ||
    die "job exit is not the expected failure status"
[[ -d "$output_dir" ]] || die "missing job output directory"
[[ -s "$output_dir/route_status_after_route.rpt" ]] ||
    die "missing authoritative post-route status"
grep -Eq '# of nets with routing errors[.[:space:]]*:[[:space:]]+[1-9][0-9]*[[:space:]]*:' \
    "$output_dir/route_status_after_route.rpt" ||
    die "post-route status does not prove nonzero routing errors"
grep -Fq 'CRITICAL WARNING: [Route 35-2] Design is not legally routed.' \
    "$report_root/${job}.log" ||
    die "job log does not prove illegal routing"

if pgrep -af 'vivado|vrs' | grep -F "$work_root" >/dev/null 2>&1; then
    pgrep -af 'vivado|vrs' | grep -F "$work_root" >&2 || true
    die "a workspace Vivado/vrs process is still active"
fi

archive="$archive_root/$(date -u +%Y%m%dT%H%M%SZ)_ssi_spreadslls_nophys_altclb_congestion_failure"
[[ ! -e "$archive" ]] || die "archive destination already exists: $archive"
mkdir -p "$archive/job_evidence" "$archive/output"

for suffix in command console exit jou log nohup source_checksum_validation.txt; do
    source="$report_root/${job}.${suffix}"
    [[ -f "$source" ]] || die "missing evidence file: $source"
    cp -p --reflink=auto -- "$source" "$archive/job_evidence/"
done

cp -a --reflink=auto -- "$output_dir/." "$archive/output/"
cp -p --reflink=auto -- \
    "$work_root/scripts/repair_moreglobal_preserve.tcl" \
    "$work_root/scripts/run_ssi_spreadslls_nophys_altclb_recovery.sh" \
    "$archive/"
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
