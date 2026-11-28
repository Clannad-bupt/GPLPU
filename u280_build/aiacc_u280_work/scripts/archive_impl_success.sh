#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
export LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly job=impl_8smc_embed0_dist_ram_performance_explore
readonly archive_root="$work_root/reports/impl_recovery_archive"
readonly stamp=$(date -u +%Y%m%dT%H%M%SZ)
readonly final_dir="$archive_root/${stamp}_embed0_dist_ram_performance_explore_success"
readonly stage_dir="${final_dir}.stage.$$"

[[ ! -e "$final_dir" && ! -e "$stage_dir" ]]
mkdir -p "$stage_dir/reports" "$stage_dir/scripts" "$stage_dir/artifacts" \
    "$stage_dir/source_provenance"

cleanup() {
    [[ ! -d "$stage_dir" ]] || rm -rf -- "$stage_dir"
}
trap cleanup EXIT

(
    cd "$work_root/reports/impl_8smc"
    find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 | sort -z |
        xargs -0 -r sha256sum | sed 's|  \./|  |' > SHA256SUMS
    sha256sum -c SHA256SUMS >/dev/null
    sha256sum -c SHA256SUMS >/dev/null
)

cp -a "$work_root/reports/impl_8smc" "$stage_dir/reports/"
for extension in command console exit jou log nohup runner.pid; do
    source_file="$work_root/reports/$job.$extension"
    [[ -f "$source_file" ]]
    cp -a "$source_file" "$stage_dir/reports/"
done
cp -a "$work_root/artifacts/aiacc_u280_8smc_100mhz.bit" "$stage_dir/artifacts/"
for script in implement_project.tcl connect_debug_hub.tcl package_release.sh \
    collect_release_metadata_embed0.tcl; do
    cp -a "$work_root/scripts/$script" "$stage_dir/scripts/"
done
cp -a "$work_root/src/SMI/smi_iq_iic.v" "$stage_dir/source_provenance/"
cp -a "$work_root/reports/U280_8SMC_BUILD_RUNBOOK.md" "$stage_dir/"

cat > "$stage_dir/ARCHIVE_MANIFEST.txt" <<EOF
ARCHIVE_KIND=IMPLEMENTATION_SUCCESS
IMPLEMENTATION_JOB=$job
IMPLEMENTATION_EXIT=0
IMPLEMENTATION_MARKER=CODEX_IMPL_OK
SYNTHESIS_PROJECT=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work/build/synth_8smc/aiacc_u280.xpr
SYNTHESIS_TOP_DCP_SHA256=163d03fb617cf08ce441a15dc57fcf6ebab56395cdc95679f23d631cb1ef067d
RTL_SMI_IQ_IIC_SHA256=877e08a9762bfe5a994b94e313b4923cab960d6a34ce8659c71cfd2b3d508e12
FAILED_OR_ARCHIVED_DCP_REUSED=NO
EOF

(
    cd "$stage_dir"
    find . -type f ! -name SHA256SUMS -print0 | sort -z |
        xargs -0 -r sha256sum | sed 's|  \./|  |' > SHA256SUMS
    sha256sum -c SHA256SUMS >/dev/null
    sha256sum -c SHA256SUMS >/dev/null
)

mkdir -p "$archive_root"
mv -- "$stage_dir" "$final_dir"
trap - EXIT
chmod -R a-w "$final_dir"
(
    cd "$final_dir"
    sha256sum -c SHA256SUMS >/dev/null
    sha256sum -c SHA256SUMS >/dev/null
)
file_count=$(find "$final_dir" -type f | wc -l)
byte_count=$(du -sb "$final_dir" | awk '{print $1}')
printf 'CODEX_IMPL_ARCHIVE_OK path=%s files=%s bytes=%s\n' \
    "$final_dir" "$file_count" "$byte_count"
