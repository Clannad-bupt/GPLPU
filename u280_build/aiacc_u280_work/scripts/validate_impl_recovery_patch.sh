#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly expected_canonical_sha=be4feda23b71107be0b7b9e884812e87a2eefb5f7601b3d2b308e0696ebacfb0
readonly expected_recovery_tcl_sha=3bdfb77fa058dda16c88674372d5981b0fcd22b0f32952b9d3f54bd13dc5a41a
readonly expected_runner_sha=a39c104dcab30b520b978656a45e5a836fc32b518dbcb4a6258550cdff4ea990

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

mode=${1:-bundle}
[[ $# -le 1 ]] || die "usage: $0 [--installed]"

if [[ "$mode" == --installed ]]; then
    base="$work_root/scripts"
    canonical="$base/implement_project.tcl"
else
    [[ "$mode" == bundle ]] || die "unknown mode: $mode"
    base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
    canonical="$work_root/scripts/implement_project.tcl"
fi

if [[ "$mode" == bundle ]]; then
    [[ -f "$base/SHA256SUMS" && -s "$base/SHA256SUMS" ]] ||
        die "bundle SHA256SUMS is missing"
    (
        cd "$base"
        sha256sum -c SHA256SUMS >/dev/null
    )
fi

recovery_tcl="$base/implement_altclb_recovery.tcl"
runner="$base/run_impl_8smc_altclb_recovery.sh"

for path in "$recovery_tcl" "$runner"; do
    [[ -f "$path" && -s "$path" ]] || die "missing or empty file: $path"
done
bash -n "$runner"
command -v tclsh >/dev/null || die "tclsh is required"
tclsh <<TCL
set handle [open {$recovery_tcl} r]
set text [read \$handle]
close \$handle
if {![info complete \$text]} {
    puts stderr "incomplete Tcl: $recovery_tcl"
    exit 1
}
TCL
printf 'TCL_INFO_COMPLETE_implement_altclb_recovery=PASS\n'

grep -Fq 'reset_run $impl_run -from_step route_design' "$recovery_tcl" ||
    die "recovery does not reset specifically from route_design"
grep -Fq 'STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE' "$recovery_tcl" ||
    die "route directive property is missing"
grep -Fq 'AlternateCLBRouting' "$recovery_tcl" ||
    die "AlternateCLBRouting is missing"
grep -Fq 'forbidden -tns_cleanup' "$recovery_tcl" ||
    die "generated-script tns_cleanup gate is missing"
grep -Fq 'launch_runs $impl_run -to_step write_bitstream -scripts_only' \
    "$recovery_tcl" || die "scripts-only preflight is missing"
grep -Fq 'require_completed_run $impl_run write_bitstream' "$recovery_tcl" ||
    die "canonical write_bitstream completion gate is missing"
! grep -Fq 'open_checkpoint' "$recovery_tcl" ||
    die "recovery must use canonical project run, not standalone open_checkpoint"
! grep -Eq 'reset_run[[:space:]]+\$impl_run[[:space:]]*$' "$recovery_tcl" ||
    die "full impl_1 reset is forbidden"
! grep -Fq 'file delete -force $report_dir' "$recovery_tcl" ||
    die "recovery must not delete unarchived canonical reports"
grep -Fq 'require_marker "$run_dir/.phys_opt_design.end.rst"' "$runner" ||
    die "zero-byte phys-opt marker is not checked by existence"
! grep -Eq 'require_file[[:space:]].*[.]rst' "$runner" ||
    die "an .rst marker is still incorrectly required to be non-empty"
grep -Fq 'copy_existing_file "$path"' "$runner" ||
    die "zero-byte evidence files are not preserved"
zero_byte_marker=$(mktemp)
[[ -f "$zero_byte_marker" && ! -s "$zero_byte_marker" ]] ||
    die "zero-byte marker fixture is invalid"
rm -f -- "$zero_byte_marker"
printf 'ZERO_BYTE_RST_MARKER_FIXTURE=PASS\n'

for token in \
    timing_summary_routed.rpt utilization_hierarchical_routed.rpt \
    drc_routed.rpt congestion_routed.rpt power_routed.rpt \
    clock_interaction_routed.rpt clock_utilization_routed.rpt \
    cdc_routed.rpt bus_skew_routed.rpt methodology_routed.rpt \
    route_status.rpt top_routed.dcp aiacc_u280_8smc_100mhz.bit \
    'Timing closure failed' 'Fatal DRC violations remain' \
    CODEX_IMPL_CDC_GATE_OK CODEX_IMPL_BUS_SKEW_GATE_OK \
    'assert_hbm_ref_clock_topology ROUTED' CODEX_IMPL_RECOVERY_OK; do
    grep -Fq "$token" "$recovery_tcl" || die "required token missing: $token"
done

for token in \
    illegal_route_35_2 illegal_route_35_77 positive_node_overlaps \
    nonzero_route_status route_design_tcl_success_but_illegal \
    'Design is not legally routed' 'Router completed with failures' \
    'potentially legal route with only timing/CDC/DRC failure' \
    '.write_bitstream.end.rst' ROUTE_FAILURE_EVIDENCE.txt; do
    grep -Fq "$token" "$runner" ||
        die "route-failure classifier token missing: $token"
done
! grep -Fq 'route_design has a success marker' "$runner" ||
    die "runner still rejects every route_design end marker"

illegal_route_fixture=$'ERROR: [Route 35-2] Design is not legally routed.\nERROR: [Route 35-77] Router completed with failures.\n330923 node overlaps'
grep -Ehi '\[Route 35-2\].*Design is not legally routed' \
    <<<"$illegal_route_fixture" >/dev/null ||
    die "Route 35-2 positive fixture did not match"
grep -Ehi '\[Route 35-77\].*Router completed with failures' \
    <<<"$illegal_route_fixture" >/dev/null ||
    die "Route 35-77 positive fixture did not match"
grep -Ehi '[1-9][0-9,]*[[:space:]]+node overlaps' \
    <<<"$illegal_route_fixture" >/dev/null ||
    die "positive overlap fixture did not match"
route_status_fixture='Nets with routing errors : 42 :'
grep -Ehi \
    '(nets with routing errors|nets with some unrouted pins|unrouted nets|partially routed nets|nodes with overlaps)[^0-9]*[1-9][0-9,]*' \
    <<<"$route_status_fixture" >/dev/null ||
    die "nonzero route-status fixture did not match"
legal_route_fixture='INFO: route_design completed successfully with zero routing errors'
if grep -Ehi '\[Route 35-(2|77)\]' <<<"$legal_route_fixture" >/dev/null; then
    die "legal route negative fixture was misclassified"
fi
printf 'ROUTE_FAILURE_CLASSIFIER_FIXTURES=PASS\n'

if [[ "$mode" == --installed ]]; then
    [[ -f "$canonical" && -s "$canonical" ]] || die "missing canonical script"
    [[ "$(sha256sum -- "$canonical" | awk '{print $1}')" == "$expected_canonical_sha" ]] ||
        die "canonical script hash mismatch"
    [[ "$(sha256sum -- "$recovery_tcl" | awk '{print $1}')" == "$expected_recovery_tcl_sha" ]] ||
        die "recovery Tcl hash mismatch"
    [[ "$(sha256sum -- "$runner" | awk '{print $1}')" == "$expected_runner_sha" ]] ||
        die "recovery runner hash mismatch"
    grep -Fq 'if {![info exists ::codex_impl_library_only]}' "$canonical" ||
        die "canonical library-mode guard is missing"
    tclsh <<TCL
set handle [open {$canonical} r]
set text [read \$handle]
close \$handle
if {![info complete \$text]} {
    puts stderr "incomplete Tcl: $canonical"
    exit 1
}
set ::codex_impl_library_only 1
set ::env(VIVADO_JOBS) 8
source {$canonical}
unset ::codex_impl_library_only
foreach required_proc {require_completed_run implementation_main} {
    if {[llength [info procs \$required_proc]] != 1} {
        puts stderr "missing helper proc after library-mode source: \$required_proc"
        exit 1
    }
}
TCL
    printf 'TCL_LIBRARY_MODE_SOURCE_implement_project=PASS\n'
fi

printf 'IMPL_RECOVERY_STATIC_VALIDATION=PASS\n'
printf 'MODE=%s\n' "$mode"
