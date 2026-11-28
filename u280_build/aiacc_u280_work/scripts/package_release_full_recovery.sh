#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
export LC_ALL=C

# Fixed release layout for the final NUM_SMC=8, 100 MHz U280 SSI
# SpreadLogic-high placement and MoreGlobalIterations route recovery.
readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly vivado_root=/ic/EDAtools/xilinx/Vivado/2023.2
readonly release_name=aiacc_u280_8smc_100mhz_release
readonly implementation_job=impl_8smc_ssi_spreadlogic_high
readonly finalization_job=impl_8smc_finalize
readonly artifact_root="$work_root/artifacts"
readonly release_dir="$artifact_root/$release_name"
readonly bitstream="$artifact_root/aiacc_u280_8smc_100mhz.bit"
readonly impl_report_dir="$work_root/reports/impl_8smc"
readonly routed_dcp="$impl_report_dir/top_routed.dcp"
readonly metadata_tcl="$work_root/scripts/collect_recovery_release_metadata.tcl"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

require_file() {
    local path=$1
    [[ -f "$path" && -s "$path" ]] || die "missing or empty required file: $path"
}

copy_required() {
    local source=$1
    local destination=$2
    require_file "$source"
    install -D -m 0644 -- "$source" "$destination"
}

[[ $# -eq 0 ]] || die "usage: $0"
[[ -d "$work_root" ]] || die "work root does not exist: $work_root"
[[ -x "$vivado_root/bin/vivado" ]] || die "Vivado executable is missing: $vivado_root/bin/vivado"
[[ -f "$vivado_root/settings64.sh" ]] || die "Vivado settings are missing: $vivado_root/settings64.sh"

cd "$work_root"
mkdir -p -- "$artifact_root"
[[ ! -e "$release_dir" ]] || die "release directory already exists: $release_dir"
if pgrep -x vivado >/dev/null 2>&1 || pgrep -x vrs >/dev/null 2>&1; then
    pgrep -af 'vivado|vrs' >&2 || true
    die "another Vivado/vrs process is active"
fi

stage_dir=$(mktemp -d "$artifact_root/.${release_name}.stage.XXXXXX")
cleanup() {
    if [[ -n ${stage_dir:-} && -d "$stage_dir" ]]; then
        rm -rf -- "$stage_dir"
    fi
}
trap cleanup EXIT

mkdir -p -- \
    "$stage_dir/bitstream" \
    "$stage_dir/checkpoint" \
    "$stage_dir/reports/impl_8smc" \
    "$stage_dir/evidence/build_job" \
    "$stage_dir/evidence/release_audit" \
    "$stage_dir/evidence/source_inputs"

# Both the SSI SpreadLogic-high implementation and the independent
# canonicalization audit must have completed successfully before any release
# evidence is accepted.
for build_job in "$implementation_job" "$finalization_job"; do
    for extension in command exit log jou console; do
        require_file "$work_root/reports/$build_job.$extension"
    done
    job_exit=$(tr -d '[:space:]' < "$work_root/reports/$build_job.exit")
    [[ "$job_exit" == 0 ]] ||
        die "$build_job exit status is '$job_exit', expected 0"
    grep -Eq '^EXIT_STATUS=0$' "$work_root/reports/$build_job.command" ||
        die "$build_job command record does not contain EXIT_STATUS=0"
done
grep -Fq 'CODEX_ROUTE_REPAIR_OK' \
    "$work_root/reports/$implementation_job.log" ||
    die "$implementation_job log lacks CODEX_ROUTE_REPAIR_OK"
grep -Fq 'CODEX_IMPL_RECOVERY_PROMOTION_OK' \
    "$work_root/reports/$finalization_job.log" ||
    die "$finalization_job log lacks promotion success marker"

require_file "$impl_report_dir/SHA256SUMS"
(
    cd "$impl_report_dir"
    sha256sum -c SHA256SUMS >/dev/null
)

copy_required "$bitstream" "$stage_dir/bitstream/$(basename "$bitstream")"
copy_required "$routed_dcp" "$stage_dir/checkpoint/top_routed.dcp"
for required_report in \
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
    route_status.rpt; do
    require_file "$impl_report_dir/$required_report"
done

# Copy every canonical report/evidence file except the routed DCP, which has
# a dedicated checkpoint location in the package.
while IFS= read -r -d '' report; do
    relative_report=${report#"$impl_report_dir"/}
    [[ "$relative_report" != top_routed.dcp ]] || continue
    copy_required "$report" "$stage_dir/reports/impl_8smc/$relative_report"
done < <(find "$impl_report_dir" -maxdepth 1 -type f -print0 | sort -z)

for build_job in "$implementation_job" "$finalization_job"; do
    for extension in command exit log jou console; do
        copy_required \
            "$work_root/reports/$build_job.$extension" \
            "$stage_dir/evidence/build_job/$build_job.$extension"
    done
    for optional in nohup runner.pid source_checksum_validation.txt; do
        optional_path="$work_root/reports/$build_job.$optional"
        if [[ -f "$optional_path" && -s "$optional_path" ]]; then
            copy_required "$optional_path" \
                "$stage_dir/evidence/build_job/$build_job.$optional"
        fi
    done
done

# Reopen the canonical routed checkpoint and independently repeat the live
# timing/DRC/CDC/bus-skew/methodology/route/HBM release gates.
readonly metadata_file="$stage_dir/release_metadata.env"
# shellcheck disable=SC1091
. "$vivado_root/settings64.sh" >/dev/null 2>&1
"$vivado_root/bin/vivado" \
    -mode batch -notrace \
    -log "$stage_dir/evidence/release_audit/collect_release_metadata.log" \
    -journal "$stage_dir/evidence/release_audit/collect_release_metadata.jou" \
    -source "$metadata_tcl" \
    -tclargs "$metadata_file" \
    >"$stage_dir/evidence/release_audit/collect_release_metadata.console" 2>&1
require_file "$metadata_file"
grep -Fxq 'RELEASE_GATE=PASS' "$metadata_file" ||
    die "Vivado recovery release metadata gate did not pass"
grep -Fxq 'IMPLEMENTATION_MODE=RECOVERY_SSI_SPREADLOGIC_HIGH' \
    "$metadata_file" || die "release metadata does not identify SSI SpreadLogic-high recovery"

# Snapshot and hash all maintained RTL, FPGA/IP configuration and build scripts.
mapfile -d '' source_inputs < <(find src fpga scripts -type f -print0 | sort -z)
(( ${#source_inputs[@]} > 0 )) || die "no source inputs found"
: > "$stage_dir/SOURCE_INPUTS.sha256"
for source in "${source_inputs[@]}"; do
    [[ "$source" != *$'\n'* ]] || die "source filename contains a newline: $source"
    require_file "$work_root/$source"
    sha256sum -- "$source" >> "$stage_dir/SOURCE_INPUTS.sha256"
    install -D -m 0644 -- "$source" "$stage_dir/evidence/source_inputs/$source"
done
require_file "$stage_dir/SOURCE_INPUTS.sha256"
sha256sum -c "$stage_dir/SOURCE_INPUTS.sha256" >/dev/null
(
    cd "$stage_dir/evidence/source_inputs"
    sha256sum -c "$stage_dir/SOURCE_INPUTS.sha256" >/dev/null
)

created_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
manifest="$stage_dir/MANIFEST.txt"
{
    printf 'PACKAGE_FORMAT=AIACC_U280_RELEASE_V1\n'
    printf 'RELEASE_NAME=%s\n' "$release_name"
    printf 'CREATED_UTC=%s\n' "$created_utc"
    printf 'WORK_ROOT=%s\n' "$work_root"
    printf 'IMPLEMENTATION_MODE=RECOVERY_SSI_SPREADLOGIC_HIGH\n'
    printf 'BITSTREAM=bitstream/%s\n' "$(basename "$bitstream")"
    printf 'ROUTED_DCP=checkpoint/top_routed.dcp\n'
    printf 'SOURCE_INPUT_HASHES=SOURCE_INPUTS.sha256\n'
    printf '\n[RELEASE_METADATA]\n'
    cat "$metadata_file"
    printf '\n[PAYLOAD_FILES]\n'
    while IFS= read -r -d '' payload; do
        relative_path=${payload#"$stage_dir"/}
        [[ "$relative_path" != MANIFEST.txt && "$relative_path" != SHA256SUMS ]] || continue
        payload_hash=$(sha256sum -- "$payload" | cut -d ' ' -f 1)
        payload_bytes=$(stat -c '%s' -- "$payload")
        printf '%s %s %s\n' "$payload_hash" "$payload_bytes" "$relative_path"
    done < <(find "$stage_dir" -type f -print0 | sort -z)
} > "$manifest"
require_file "$manifest"

# SHA256SUMS covers every release file except itself, including MANIFEST.txt.
(
    cd "$stage_dir"
    find . -type f ! -name SHA256SUMS -print0 |
        sort -z |
        xargs -0 -r sha256sum |
        sed 's|  \./|  |' > SHA256SUMS
)
require_file "$stage_dir/SHA256SUMS"
(
    cd "$stage_dir"
    sha256sum -c SHA256SUMS >/dev/null
)

mv -- "$stage_dir" "$release_dir"
stage_dir=

(
    cd "$release_dir"
    sha256sum -c SHA256SUMS
)

printf 'RELEASE_PACKAGE_OK=%s\n' "$release_dir"
printf 'MANIFEST=%s/MANIFEST.txt\n' "$release_dir"
printf 'SHA256SUMS=%s/SHA256SUMS\n' "$release_dir"
