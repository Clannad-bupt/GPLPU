#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly run_dir="$work_root/build/synth_8smc/aiacc_u280.runs/impl_1"
readonly project_file="$work_root/build/synth_8smc/aiacc_u280.xpr"
readonly source_dcp="$run_dir/top_physopt.dcp"
readonly canonical_report_dir="$work_root/reports/impl_8smc"
readonly artifact_bit="$work_root/artifacts/aiacc_u280_8smc_100mhz.bit"
readonly release_dir="$work_root/artifacts/aiacc_u280_8smc_100mhz_release"
readonly archive_root="$work_root/reports/impl_recovery_archive"
readonly recovery_job=impl_8smc_altclb
readonly recovery_tcl="$work_root/scripts/implement_altclb_recovery.tcl"
readonly wrapper="$work_root/scripts/run_vivado_job.sh"
readonly timeout_seconds=345600
readonly expected_implement_project_sha=be4feda23b71107be0b7b9e884812e87a2eefb5f7601b3d2b308e0696ebacfb0
readonly expected_recovery_tcl_sha=3bdfb77fa058dda16c88674372d5981b0fcd22b0f32952b9d3f54bd13dc5a41a

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

require_file() {
    local path=$1
    [[ -f "$path" && -s "$path" ]] || die "missing or empty required file: $path"
}

require_marker() {
    local path=$1
    [[ -f "$path" ]] || die "missing required marker: $path"
}

sha_of() {
    sha256sum -- "$1" | awk '{print $1}'
}

copy_file() {
    local source=$1
    local destination=$2
    require_file "$source"
    mkdir -p -- "$(dirname -- "$destination")"
    cp -p --reflink=auto -- "$source" "$destination"
}

copy_existing_file() {
    local source=$1
    local destination=$2
    [[ -f "$source" ]] || die "missing evidence file: $source"
    mkdir -p -- "$(dirname -- "$destination")"
    cp -p --reflink=auto -- "$source" "$destination"
}

hash_tree() {
    local directory=$1
    local output_name=$2
    (
        cd "$directory"
        find . -type f ! -name "$output_name" -print0 |
            sort -z |
            xargs -0 -r sha256sum >"$output_name"
        [[ -s "$output_name" ]]
        sha256sum -c "$output_name" >/dev/null
    )
}

[[ $# -eq 0 ]] || die "usage: $0"
[[ -d "$work_root" ]] || die "work root does not exist: $work_root"
cd "$work_root"
[[ ! -e "$release_dir" ]] ||
    die "release directory already exists; implementation recovery is forbidden: $release_dir"

require_file "$project_file"
require_file "$source_dcp"
require_marker "$run_dir/.phys_opt_design.end.rst"
require_file "$run_dir/runme.log"
require_file "$wrapper"
require_file "$recovery_tcl"
require_file "$work_root/scripts/implement_project.tcl"
require_file "$work_root/reports/impl_8smc.exit"
require_file "$work_root/reports/impl_8smc.command"

[[ "$(sha_of "$work_root/scripts/implement_project.tcl")" == "$expected_implement_project_sha" ]] ||
    die "canonical implement_project.tcl hash is not the installed recovery baseline"
[[ "$(sha_of "$recovery_tcl")" == "$expected_recovery_tcl_sha" ]] ||
    die "recovery Tcl hash mismatch"

original_exit=$(tr -d '[:space:]' <"$work_root/reports/impl_8smc.exit")
[[ "$original_exit" =~ ^[0-9]+$ ]] ||
    die "canonical implementation exit is not numeric: '$original_exit'"
(( original_exit != 0 )) ||
    die "canonical implementation already succeeded; recovery is forbidden"
grep -Eq "^EXIT_STATUS=${original_exit}$" \
    "$work_root/reports/impl_8smc.command" ||
    die "canonical command record does not match exit=$original_exit"

active_processes=$(pgrep -af \
    '[r]un_vivado_job.sh impl_8smc( |$)|[r]un_vivado_job.sh impl_8smc_altclb( |$)|[i]mplement_project.tcl|[i]mpl_1/runme.sh|[i]mpl_1/top.tcl' || true)
[[ -z "$active_processes" ]] ||
    die "implementation process(es) are still active; do not recover in parallel: $active_processes"
project_vivado_processes=
while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    process_comm=$(cat "/proc/$pid/comm" 2>/dev/null || true)
    case "$process_comm" in
        vivado|vivado.bin|loader|java) ;;
        *) continue ;;
    esac
    process_cwd=$(readlink -f "/proc/$pid/cwd" 2>/dev/null || true)
    if [[ "$process_cwd" == "$work_root" ||
        "$process_cwd" == "$work_root/"* ]]; then
        process_args=$(ps -p "$pid" -o args= 2>/dev/null || true)
        project_vivado_processes+="pid=$pid cwd=$process_cwd args=$process_args"$'\n'
    fi
done < <(pgrep -f '[V]ivado/.*/bin/[v]ivado|[v]ivado' || true)
[[ -z "$project_vivado_processes" ]] ||
    die "Vivado process(es) still have a cwd inside the work root: $project_vivado_processes"

grep -Fq 'Command: route_design' "$run_dir/runme.log" ||
    die "runme.log does not prove that route_design started"
[[ ! -e "$run_dir/.write_bitstream.end.rst" ]] ||
    die "write_bitstream already has a success marker"

# Vivado can return Tcl success from route_design while explicitly reporting
# that the routed database is illegal.  In that case .route_design.end.rst may
# exist even though the router left overlaps/unrouted resources and a later
# DRC or write_bitstream step failed.  Classify that shape from immutable job
# evidence; do not confuse it with a legal route followed only by timing, CDC,
# bus-skew, or unrelated DRC failure.
route_evidence_files=("$run_dir/runme.log")
for candidate in \
    "$canonical_report_dir/route_status.rpt" \
    "$run_dir/top_route_status.rpt"; do
    if [[ -f "$candidate" && -s "$candidate" ]]; then
        route_evidence_files+=("$candidate")
    fi
done

illegal_route_35_2=0
illegal_route_35_77=0
positive_node_overlaps=0
nonzero_route_status=0
if grep -Ehi '\[Route 35-2\].*Design is not legally routed' \
        "${route_evidence_files[@]}" >/dev/null; then
    illegal_route_35_2=1
fi
if grep -Ehi '\[Route 35-77\].*Router completed with failures' \
        "${route_evidence_files[@]}" >/dev/null; then
    illegal_route_35_77=1
fi
if grep -Ehi '[1-9][0-9,]*[[:space:]]+node overlaps' \
        "${route_evidence_files[@]}" >/dev/null; then
    positive_node_overlaps=1
fi
if grep -Ehi \
        '(nets with routing errors|nets with some unrouted pins|unrouted nets|partially routed nets|nodes with overlaps)[^0-9]*[1-9][0-9,]*' \
        "${route_evidence_files[@]}" >/dev/null; then
    nonzero_route_status=1
fi

route_error_marker=0
route_end_marker=0
if [[ -e "$run_dir/.route_design.error.rst" ]]; then
    route_error_marker=1
fi
if [[ -e "$run_dir/.route_design.end.rst" ]]; then
    route_end_marker=1
fi

if (( route_end_marker == 1 )); then
    if (( illegal_route_35_2 == 1 && illegal_route_35_77 == 1 &&
            (positive_node_overlaps == 1 || nonzero_route_status == 1) )); then
        route_failure_class=route_design_tcl_success_but_illegal
    else
        die "route_design end marker exists without complete illegal-route evidence: route_35_2=$illegal_route_35_2 route_35_77=$illegal_route_35_77 positive_overlaps=$positive_node_overlaps nonzero_route_status=$nonzero_route_status; refusing recovery after a potentially legal route with only timing/CDC/DRC failure"
    fi
elif (( route_error_marker == 1 )); then
    route_failure_class=route_design_error_marker
elif (( illegal_route_35_2 == 1 && illegal_route_35_77 == 1 &&
        (positive_node_overlaps == 1 || nonzero_route_status == 1) )); then
    route_failure_class=illegal_route_log_without_end_marker
else
    die "route failure is not proven: end_marker=$route_end_marker error_marker=$route_error_marker route_35_2=$illegal_route_35_2 route_35_77=$illegal_route_35_77 positive_overlaps=$positive_node_overlaps nonzero_route_status=$nonzero_route_status; refusing recovery after a potentially legal route with only timing/CDC/DRC failure"
fi

available_bytes=$(df -B1 --output=avail "$work_root" | tail -n 1 | tr -d '[:space:]')
[[ "$available_bytes" =~ ^[0-9]+$ ]] ||
    die "could not determine available disk bytes"
minimum_free_bytes=$(( $(stat -c '%s' -- "$source_dcp") + 20 * 1024 * 1024 * 1024 ))
(( available_bytes >= minimum_free_bytes )) ||
    die "insufficient free disk for archived DCP plus recovery: available=$available_bytes required=$minimum_free_bytes"

post_route_directive=${CODEX_POST_ROUTE_DIRECTIVE:-Explore}
case "$post_route_directive" in
    Explore|ExploreWithHoldFix) ;;
    *) die "CODEX_POST_ROUTE_DIRECTIVE must be Explore or ExploreWithHoldFix" ;;
esac

mkdir -p -- "$archive_root"
exec 9>"$archive_root/.impl_8smc_altclb.lock"
flock -n 9 || die "another implementation recovery is already active"

stamp=$(date -u +%Y%m%dT%H%M%SZ)
archive_dir="$archive_root/${stamp}_impl_8smc_failure"
[[ ! -e "$archive_dir" ]] || die "archive path already exists: $archive_dir"
mkdir -p -- \
    "$archive_dir/failure_evidence/build_job" \
    "$archive_dir/failure_evidence/canonical_reports" \
    "$archive_dir/failure_evidence/run" \
    "$archive_dir/failure_evidence/project" \
    "$archive_dir/failure_evidence/scripts" \
    "$archive_dir/failure_evidence/artifacts"

source_dcp_sha=$(sha_of "$source_dcp")

for extension in command exit log jou console; do
    path="$work_root/reports/impl_8smc.$extension"
    if [[ -f "$path" && -s "$path" ]]; then
        copy_file "$path" \
            "$archive_dir/failure_evidence/build_job/impl_8smc.$extension"
    fi
done
if [[ -f "$work_root/reports/impl_8smc.nohup" ]]; then
    mv -- "$work_root/reports/impl_8smc.nohup" \
        "$archive_dir/failure_evidence/build_job/impl_8smc.nohup"
fi

if [[ -d "$canonical_report_dir" ]]; then
    mv -- "$canonical_report_dir" \
        "$archive_dir/failure_evidence/canonical_reports/impl_8smc"
fi
if [[ -f "$artifact_bit" ]]; then
    mv -- "$artifact_bit" \
        "$archive_dir/failure_evidence/artifacts/$(basename "$artifact_bit")"
fi

for name in \
    runme.log vivado.jou top.vdi top.tcl gen_run.xml \
    route_design.pb tight_setup_hold_pins.txt \
    .phys_opt_design.end.rst phys_opt_design.pb \
    .route_design.begin.rst .route_design.end.rst \
    .route_design.error.rst \
    .post_route_phys_opt_design.begin.rst \
    .post_route_phys_opt_design.end.rst \
    .post_route_phys_opt_design.error.rst \
    top_routed.dcp top_routed_error.dcp \
    top_postroute_physopt.dcp top_route_status.rpt \
    top_timing_summary_routed.rpt \
    top_timing_summary_postroute_physopted.rpt \
    top_bus_skew_routed.rpt \
    top_bus_skew_postroute_physopted.rpt; do
    path="$run_dir/$name"
    if [[ -f "$path" ]]; then
        copy_existing_file "$path" \
            "$archive_dir/failure_evidence/run/$name"
    fi
done
copy_file "$source_dcp" \
    "$archive_dir/failure_evidence/run/top_physopt.dcp"
copy_file "$project_file" \
    "$archive_dir/failure_evidence/project/aiacc_u280.xpr"
for name in implement_project.tcl connect_debug_hub.tcl \
    run_vivado_job.sh implement_altclb_recovery.tcl \
    run_impl_8smc_altclb_recovery.sh; do
    path="$work_root/scripts/$name"
    if [[ -f "$path" && -s "$path" ]]; then
        copy_file "$path" "$archive_dir/failure_evidence/scripts/$name"
    fi
done

archived_source_dcp="$archive_dir/failure_evidence/run/top_physopt.dcp"
[[ "$(sha_of "$archived_source_dcp")" == "$source_dcp_sha" ]] ||
    die "archived top_physopt.dcp hash mismatch"

{
    printf 'RECOVERY_MODE=ALTCLB_FROM_CANONICAL_PHYSOPT\n'
    printf 'ORIGINAL_IMPL_EXIT=%s\n' "$original_exit"
    printf 'ORIGINAL_ROUTE_FAILURE_CLASS=%s\n' "$route_failure_class"
    printf 'ROUTE_ERROR_MARKER_PRESENT=%s\n' "$route_error_marker"
    printf 'ROUTE_END_MARKER_PRESENT=%s\n' "$route_end_marker"
    printf 'ROUTE_35_2_ILLEGAL_PRESENT=%s\n' "$illegal_route_35_2"
    printf 'ROUTE_35_77_FAILURE_PRESENT=%s\n' "$illegal_route_35_77"
    printf 'POSITIVE_NODE_OVERLAPS_PRESENT=%s\n' "$positive_node_overlaps"
    printf 'NONZERO_ROUTE_STATUS_PRESENT=%s\n' "$nonzero_route_status"
    printf 'SOURCE_DCP=%s\n' "$source_dcp"
    printf 'SOURCE_DCP_SHA256=%s\n' "$source_dcp_sha"
    printf 'ROUTE_DIRECTIVE=AlternateCLBRouting\n'
    printf 'POST_ROUTE_PHYS_OPT_DIRECTIVE=%s\n' "$post_route_directive"
    printf 'ARCHIVED_UTC=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} >"$archive_dir/RECOVERY_ARMED.env"

{
    printf 'ORIGINAL_ROUTE_FAILURE_CLASS=%s\n' "$route_failure_class"
    printf 'ROUTE_EVIDENCE_FILE_COUNT=%s\n' "${#route_evidence_files[@]}"
    for evidence_file in "${route_evidence_files[@]}"; do
        printf '\n===== %s =====\n' "$evidence_file"
        grep -Ehi \
            '\[Route 35-(2|77)\]|Design is not legally routed|Router completed with failures|[1-9][0-9,]*[[:space:]]+node overlaps|nets with routing errors|nets with some unrouted pins|unrouted nets|partially routed nets|nodes with overlaps' \
            "$evidence_file" || true
    done
} >"$archive_dir/ROUTE_FAILURE_EVIDENCE.txt"

hash_tree "$archive_dir" SHA256SUMS
chmod -R a-w -- "$archive_dir/failure_evidence" \
    "$archive_dir/RECOVERY_ARMED.env" \
    "$archive_dir/ROUTE_FAILURE_EVIDENCE.txt" \
    "$archive_dir/SHA256SUMS"

set +e
env \
    VIVADO_JOBS="${VIVADO_JOBS:-8}" \
    CODEX_IMPL_RECOVERY_ARMED=ALTCLB_FROM_CANONICAL_PHYSOPT \
    CODEX_FAILURE_ARCHIVE="$archive_dir" \
    CODEX_SOURCE_DCP_SHA256="$source_dcp_sha" \
    CODEX_RECOVERY_JOB_NAME="$recovery_job" \
    CODEX_ROUTE_FAILURE_CLASS="$route_failure_class" \
    CODEX_POST_ROUTE_DIRECTIVE="$post_route_directive" \
    bash "$wrapper" "$recovery_job" \
        scripts/implement_altclb_recovery.tcl "$timeout_seconds"
recovery_status=$?
set -e

if (( recovery_status != 0 )); then
    failed_dir="$archive_dir/recovery_attempt_failed"
    mkdir -p -- "$failed_dir/build_job" "$failed_dir/output" \
        "$failed_dir/run"
    for extension in command exit log jou console; do
        path="$work_root/reports/${recovery_job}.$extension"
        if [[ -f "$path" && -s "$path" ]]; then
            copy_file "$path" \
                "$failed_dir/build_job/${recovery_job}.$extension"
        fi
    done
    if [[ -d "$canonical_report_dir" ]]; then
        mv -- "$canonical_report_dir" "$failed_dir/output/impl_8smc"
    fi
    if [[ -f "$artifact_bit" ]]; then
        mv -- "$artifact_bit" \
            "$failed_dir/output/$(basename "$artifact_bit")"
    fi
    for name in \
        runme.log vivado.jou top.vdi top.tcl gen_run.xml \
        route_design.pb tight_setup_hold_pins.txt \
        .route_design.begin.rst .route_design.end.rst \
        .route_design.error.rst .post_route_phys_opt_design.begin.rst \
        .post_route_phys_opt_design.end.rst \
        .post_route_phys_opt_design.error.rst \
        top_routed.dcp top_routed_error.dcp \
        top_postroute_physopt.dcp \
        top_timing_summary_routed.rpt \
        top_timing_summary_postroute_physopted.rpt \
        top_bus_skew_routed.rpt \
        top_bus_skew_postroute_physopted.rpt top_route_status.rpt; do
        path="$run_dir/$name"
        if [[ -f "$path" ]]; then
            copy_existing_file "$path" "$failed_dir/run/$name"
        fi
    done
    hash_tree "$failed_dir" RECOVERY_ATTEMPT_SHA256SUMS
    chmod -R a-w -- "$failed_dir"
    die "AlternateCLBRouting recovery failed with status=$recovery_status; evidence=$archive_dir"
fi

for extension in command exit log jou console; do
    require_file "$work_root/reports/${recovery_job}.$extension"
done
[[ "$(sha_of "$source_dcp")" == "$source_dcp_sha" ]] ||
    die "canonical top_physopt.dcp changed during recovery"
[[ "$(tr -d '[:space:]' <"$work_root/reports/${recovery_job}.exit")" == 0 ]] ||
    die "recovery wrapper returned success but its exit record is not zero"
grep -Fq 'CODEX_IMPL_RECOVERY_OK' "$work_root/reports/${recovery_job}.log" ||
    die "recovery log has no CODEX_IMPL_RECOVERY_OK marker"
! grep -Fq 'CODEX_IMPL_RECOVERY_FAILED' \
    "$work_root/reports/${recovery_job}.log" ||
    die "recovery log contains a failure marker"

for required in \
    implementation_summary.txt timing_summary_routed.rpt \
    utilization_hierarchical_routed.rpt drc_routed.rpt \
    congestion_routed.rpt power_routed.rpt \
    clock_interaction_routed.rpt clock_utilization_routed.rpt \
    cdc_routed.rpt bus_skew_routed.rpt methodology_routed.rpt \
    route_status.rpt top_routed.dcp recovery_generated_top.tcl; do
    require_file "$canonical_report_dir/$required"
done
require_file "$artifact_bit"
grep -Eq '^RUN_STATUS=write_bitstream Complete!' \
    "$canonical_report_dir/implementation_summary.txt" ||
    die "implementation summary does not prove canonical write_bitstream completion"
grep -Fx 'RECOVERY_ROUTE_DIRECTIVE=AlternateCLBRouting' \
    "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
    die "implementation summary has the wrong route directive"
grep -Fx "RECOVERY_ORIGINAL_ROUTE_FAILURE_CLASS=$route_failure_class" \
    "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
    die "implementation summary has the wrong original route-failure class"
grep -Fx "RECOVERY_POST_ROUTE_PHYS_OPT_DIRECTIVE=$post_route_directive" \
    "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
    die "implementation summary has the wrong post-route directive"

# Promote the independent successful job evidence to the canonical names.
# The exit record is copied last, so observers cannot see canonical success
# before all other evidence files are in place.  Independent originals remain.
for extension in log jou console command; do
    source="$work_root/reports/${recovery_job}.$extension"
    temporary="$work_root/reports/.impl_8smc.$extension.recovery.$$"
    cp -p -- "$source" "$temporary"
    mv -f -- "$temporary" "$work_root/reports/impl_8smc.$extension"
done
temporary="$work_root/reports/.impl_8smc.exit.recovery.$$"
cp -p -- "$work_root/reports/${recovery_job}.exit" "$temporary"
mv -f -- "$temporary" "$work_root/reports/impl_8smc.exit"

[[ "$(tr -d '[:space:]' <"$work_root/reports/impl_8smc.exit")" == 0 ]] ||
    die "canonical recovery evidence promotion failed"
grep -Eq '^EXIT_STATUS=0$' "$work_root/reports/impl_8smc.command" ||
    die "canonical command record lacks EXIT_STATUS=0"

printf 'CODEX_IMPL_RECOVERY_PROMOTED=1\n'
printf 'CANONICAL_IMPL_STATUS=write_bitstream Complete!\n'
printf 'RECOVERY_JOB=%s\n' "$recovery_job"
printf 'FAILURE_ARCHIVE=%s\n' "$archive_dir"
printf 'BITSTREAM=%s\n' "$artifact_bit"
printf 'ROUTED_DCP=%s/top_routed.dcp\n' "$canonical_report_dir"
