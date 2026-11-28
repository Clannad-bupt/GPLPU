#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
export LC_ALL=C

# Fixed release layout for the final NUM_SMC=8, XDMA 4+4, 100 MHz U280 build.
readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly vivado_root=/ic/EDAtools/xilinx/Vivado/2023.2
readonly release_name=aiacc_u280_8smc_xdma4x4_bar64k_100mhz_release
readonly release_bit_name=aiacc_u280_8smc_xdma4x4_bar64k_100mhz.bit
readonly implementation_job=impl_8smc_xdma4x4_bar64k_performance_explore
readonly artifact_root="$work_root/artifacts"
readonly release_dir="$artifact_root/$release_name"
readonly bitstream="$artifact_root/aiacc_u280_8smc_100mhz.bit"
readonly impl_report_dir="$work_root/reports/impl_8smc"
readonly routed_dcp="$impl_report_dir/top_routed.dcp"
readonly metadata_tcl="$work_root/scripts/collect_release_metadata_4x4.tcl"
readonly runbook="$work_root/reports/U280_8SMC_4X4_BUILD_RUNBOOK.md"
readonly xdma_late_xdc="$work_root/build/synth_8smc/aiacc_u280.gen/sources_1/bd/design_1/ip/design_1_xdma_0_0/ip_0/synth/design_1_xdma_0_0_pcie4c_ip_late.xdc"
readonly audit_stamp=$(date -u +%Y%m%dT%H%M%SZ)
readonly audit_dir="$work_root/reports/release_audit/${audit_stamp}_xdma4x4_bar64k"
readonly generated_xdma_xci="$work_root/build/synth_8smc/aiacc_u280.srcs/sources_1/bd/design_1/ip/design_1_xdma_0_0/design_1_xdma_0_0.xci"
readonly generated_design_bd="$work_root/build/synth_8smc/aiacc_u280.srcs/sources_1/bd/design_1/design_1.bd"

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
[[ ! -e "$release_dir" ]] || die "release directory already exists; inspect and remove it before retrying: $release_dir"
if pgrep -x vivado >/dev/null 2>&1 || pgrep -x vrs >/dev/null 2>&1; then
    pgrep -af 'vivado|vrs' >&2 || true
    die "another Vivado/vrs process is active; wait for an idle server before the release audit"
fi
mkdir -p -- "$audit_dir"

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
    "$stage_dir/docs" \
    "$stage_dir/reports/impl_8smc" \
    "$stage_dir/evidence/build_job" \
    "$stage_dir/evidence/release_audit" \
    "$stage_dir/evidence/generated_config" \
    "$stage_dir/evidence/source_inputs"

# The implementation job must have completed successfully before any release
# evidence is accepted.
for extension in command exit log jou console; do
    require_file "$work_root/reports/$implementation_job.$extension"
done
impl_exit=$(tr -d '[:space:]' < "$work_root/reports/$implementation_job.exit")
[[ "$impl_exit" == 0 ]] || die "implementation job exit status is '$impl_exit', expected 0"
grep -Eq '^EXIT_STATUS=0$' "$work_root/reports/$implementation_job.command" || \
    die "implementation command record does not contain EXIT_STATUS=0"
grep -Fq 'CODEX_IMPL_OK NUM_SMC=8' \
    "$work_root/reports/$implementation_job.log" || \
    die "implementation log lacks CODEX_IMPL_OK NUM_SMC=8"

require_file "$impl_report_dir/SHA256SUMS"
(
    cd "$impl_report_dir"
    sha256sum -c SHA256SUMS >/dev/null
)

copy_required "$bitstream" "$stage_dir/bitstream/$release_bit_name"
copy_required "$routed_dcp" "$stage_dir/checkpoint/top_routed.dcp"
copy_required "$generated_xdma_xci" \
    "$stage_dir/evidence/generated_config/design_1_xdma_0_0.xci"
copy_required "$generated_design_bd" \
    "$stage_dir/evidence/generated_config/design_1.bd"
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

# Copy every implementation report/evidence file except the routed DCP, which
# has a canonical location above.
while IFS= read -r -d '' report; do
    relative_report=${report#"$impl_report_dir"/}
    [[ "$relative_report" != top_routed.dcp ]] || continue
    copy_required "$report" "$stage_dir/reports/impl_8smc/$relative_report"
done < <(find "$impl_report_dir" -maxdepth 1 -type f -print0 | sort -z)

for extension in command exit log jou console; do
    copy_required \
        "$work_root/reports/$implementation_job.$extension" \
        "$stage_dir/evidence/build_job/$implementation_job.$extension"
done
for optional in nohup runner.pid; do
    optional_path="$work_root/reports/$implementation_job.$optional"
    if [[ -f "$optional_path" ]]; then
        install -D -m 0644 -- "$optional_path" \
            "$stage_dir/evidence/build_job/$implementation_job.$optional"
    fi
done
copy_required "$runbook" "$stage_dir/docs/U280_8SMC_BUILD_RUNBOOK.md"

# Run the read-only Vivado release gate and retain its log/journal/console as
# release evidence.  A failed assertion stops packaging immediately.
readonly metadata_file="$stage_dir/release_metadata.env"
# shellcheck disable=SC1091
. "$vivado_root/settings64.sh" >/dev/null 2>&1
"$vivado_root/bin/vivado" \
    -mode batch -notrace \
    -log "$audit_dir/collect_release_metadata.log" \
    -journal "$audit_dir/collect_release_metadata.jou" \
    -source "$metadata_tcl" \
    -tclargs "$metadata_file" \
    >"$audit_dir/collect_release_metadata.console" 2>&1
require_file "$metadata_file"
grep -Eq '^RELEASE_GATE=PASS$' "$metadata_file" || die "Vivado release metadata gate did not pass"
grep -Fxq 'IMPLEMENTATION_MODE=XDMA4X4_BAR64K_PERFORMANCE_EXPLORE' \
    "$metadata_file" || die "release metadata identifies the wrong implementation mode"
grep -Fxq 'XDMA_H2C_CHANNELS=4' "$metadata_file" || die "release metadata H2C mismatch"
grep -Fxq 'XDMA_C2H_CHANNELS=4' "$metadata_file" || die "release metadata C2H mismatch"
grep -Fxq 'XDMA_USER_BAR_BYTES=65536' "$metadata_file" || die "release metadata User BAR mismatch"
grep -Fxq 'AXIL_SMI_BASE=0x80000000' "$metadata_file" || die "release metadata SMI base mismatch"
copy_required "$metadata_file" "$audit_dir/release_metadata.env"
for audit_file in "$audit_dir"/*; do
    [[ -f "$audit_file" && -s "$audit_file" ]] || continue
    copy_required "$audit_file" \
        "$stage_dir/evidence/release_audit/$(basename "$audit_file")"
done
copy_required "$xdma_late_xdc" \
    "$stage_dir/evidence/release_audit/design_1_xdma_0_0_pcie4c_ip_late.xdc"

# Snapshot and hash all maintained RTL, FPGA/IP configuration and build scripts.
# Paths in SOURCE_INPUTS.sha256 are relative to work_root and therefore remain
# directly comparable with the original project tree.
mapfile -d '' source_inputs < <(find src fpga scripts -type f -print0 | sort -z)
(( ${#source_inputs[@]} > 0 )) || die "no source inputs found"
: > "$stage_dir/SOURCE_INPUTS.sha256"
for source in "${source_inputs[@]}"; do
    [[ "$source" != *$'\n'* ]] || die "source filename contains a newline: $source"
    [[ -f "$work_root/$source" ]] || die "missing source input: $work_root/$source"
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
    printf 'PACKAGE_FORMAT=AIACC_U280_RELEASE_V2\n'
    printf 'RELEASE_NAME=%s\n' "$release_name"
    printf 'CREATED_UTC=%s\n' "$created_utc"
    printf 'WORK_ROOT=%s\n' "$work_root"
    printf 'IMPLEMENTATION_MODE=XDMA4X4_BAR64K_PERFORMANCE_EXPLORE\n'
    printf 'BITSTREAM=bitstream/%s\n' "$release_bit_name"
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
chmod -R a-w "$release_dir"

# Verify again from the final path so relocation/path assumptions are covered.
(
    cd "$release_dir"
    sha256sum -c SHA256SUMS >/dev/null
    printf 'RELEASE_SHA256SUMS_PASS_1\n'
    sha256sum -c SHA256SUMS >/dev/null
    printf 'RELEASE_SHA256SUMS_PASS_2\n'
)

printf 'RELEASE_PACKAGE_OK=%s\n' "$release_dir"
printf 'MANIFEST=%s/MANIFEST.txt\n' "$release_dir"
printf 'SHA256SUMS=%s/SHA256SUMS\n' "$release_dir"
