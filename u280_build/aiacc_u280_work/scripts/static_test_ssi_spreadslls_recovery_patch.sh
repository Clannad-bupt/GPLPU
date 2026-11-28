#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

mode=${1:---bundle}
[[ $# -eq 1 ]] || die "usage: $0 --bundle|--installed"
case "$mode" in
    --bundle)
        base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
        installer="$base/install_or_update_ssi_spreadslls_recovery_patch.sh"
        ;;
    --installed)
        base=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work/scripts
        installer=
        ;;
    *) die "unknown mode: $mode" ;;
esac

tcl="$base/implement_ssi_spreadslls_recovery.tcl"
runner="$base/run_impl_8smc_ssi_spreadslls_recovery.sh"
validator="$base/validate_ssi_spreadslls_recovery_patch.sh"
self="$base/static_test_ssi_spreadslls_recovery_patch.sh"

for path in "$tcl" "$runner" "$validator" "$self"; do
    [[ -f "$path" && -s "$path" ]] || die "missing or empty file: $path"
done
if [[ "$mode" == --bundle ]]; then
    [[ -f "$installer" && -s "$installer" ]] ||
        die "missing or empty installer/updater: $installer"
fi

bash -n "$runner"
bash -n "$validator"
bash -n "$self"
if [[ "$mode" == --bundle ]]; then
    bash -n "$installer"
fi
printf 'BASH_SYNTAX=PASS\n'

command -v tclsh >/dev/null || die "tclsh is required"
tclsh <<TCL
set handle [open {$tcl} r]
set text [read \$handle]
close \$handle
if {![info complete \$text]} {
    puts stderr "incomplete Tcl: $tcl"
    exit 1
}
TCL
printf 'TCL_INFO_COMPLETE=PASS\n'

bash "$runner" --self-test
if [[ "$mode" == --bundle ]]; then
    bash "$installer" --self-test
fi

grep -Fq 'reset_run $impl_run -from_step place_design' "$tcl" ||
    die "SSI recovery does not reset exactly from place_design"
! grep -Fq 'reset_run $impl_run -from_step route_design' "$tcl" ||
    die "SSI recovery incorrectly reuses the old placement"
! grep -Eq 'reset_run[[:space:]]+\$impl_run[[:space:]]*$' "$tcl" ||
    die "full impl_1 reset is forbidden"
grep -Fq 'top_opt.dcp' "$tcl" || die "top_opt.dcp source is missing"
grep -Fq '.opt_design.end.rst' "$tcl" ||
    die "opt_design completion marker gate is missing"
grep -Fq 'open_checkpoint $source_dcp' "$tcl" ||
    die "hashed top_opt.dcp state validation is missing"
grep -Fq 'recovery_sha256 $source_dcp' "$tcl" ||
    die "top_opt.dcp runtime hash validation is missing"
grep -Fq 'source_cell_count' "$tcl" ||
    die "top_opt.dcp non-empty design-state gate is missing"
grep -Fq 'assert_hbm_ref_clock_topology OPTIMIZED_CHECKPOINT' "$tcl" ||
    die "top_opt.dcp HBM topology validation is missing"
grep -Fq 'reset_run changed or removed the canonical optimized checkpoint' "$tcl" ||
    die "post-reset top_opt.dcp immutability gate is missing"

grep -Fq 'set recovery_place_directive SSI_SpreadSLLs' "$tcl" ||
    die "SSI_SpreadSLLs directive is missing"
grep -Fq 'set recovery_pre_route_phys_opt_directive Explore' "$tcl" ||
    die "pre-route Explore directive is missing"
grep -Fq 'set recovery_route_directive AlternateCLBRouting' "$tcl" ||
    die "AlternateCLBRouting directive is missing"
grep -Fq 'set recovery_post_route_phys_opt_directive Explore' "$tcl" ||
    die "post-route Explore directive is missing"
grep -Fq 'STEPS.PLACE_DESIGN.ARGS.DIRECTIVE' "$tcl" ||
    die "place_design property override is missing"
grep -Fq 'STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE' "$tcl" ||
    die "pre-route phys_opt property override is missing"
grep -Fq 'STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE' "$tcl" ||
    die "route property override is missing"
grep -Fq 'STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE' "$tcl" ||
    die "post-route phys_opt property override is missing"
for token in \
    'STEPS.PLACE_DESIGN.ARGS.MORE OPTIONS' \
    'STEPS.PHYS_OPT_DESIGN.ARGS.MORE OPTIONS' \
    'STEPS.ROUTE_DESIGN.ARGS.MORE OPTIONS' \
    'STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.MORE OPTIONS'; do
    grep -Fq "$token" "$tcl" ||
        die "stale strategy option clearing is missing: $token"
done
grep -Fq 'forbidden -tns_cleanup' "$tcl" ||
    die "generated-script -tns_cleanup gate is missing"
grep -Fq 'launch_runs $impl_run -to_step write_bitstream -scripts_only' "$tcl" ||
    die "generated canonical top.tcl preflight is missing"
grep -Fq 'require_completed_run $impl_run write_bitstream' "$tcl" ||
    die "canonical write_bitstream completion gate is missing"
! grep -Fq 'file delete -force $report_dir' "$tcl" ||
    die "SSI recovery must not delete unarchived canonical reports"
printf 'TCL_FLOW_INVARIANTS=PASS\n'

for token in \
    timing_summary_routed.rpt utilization_hierarchical_routed.rpt \
    drc_routed.rpt congestion_routed.rpt power_routed.rpt \
    clock_interaction_routed.rpt clock_utilization_routed.rpt \
    cdc_routed.rpt bus_skew_routed.rpt methodology_routed.rpt \
    route_status.rpt top_routed.dcp aiacc_u280_8smc_100mhz.bit \
    'Timing closure failed' 'Fatal DRC violations remain' \
    CODEX_IMPL_CDC_GATE_OK CODEX_IMPL_BUS_SKEW_GATE_OK \
    'assert_hbm_ref_clock_topology ROUTED' \
    'NUM_SMC=8' 'FP_LATENCY_PROFILE=2/2/1/2/2/2' \
    'IEEE_754=$expected_ieee_754' 'HBM_ENABLED_PORTS=$expected_hbm_enabled_ports' \
    CODEX_SSI_RECOVERY_OK; do
    grep -Fq "$token" "$tcl" || die "required final gate/output token missing: $token"
done
printf 'FINAL_GATE_PARITY=PASS\n'

grep -Fq 'require_marker "$run_dir/.opt_design.end.rst"' "$runner" ||
    die "zero-byte opt_design marker is not checked by existence"
! grep -Eq 'require_file[[:space:]].*[.]rst' "$runner" ||
    die "an .rst marker is incorrectly required to be non-empty"
grep -Fq 'copy_existing_file "$path"' "$runner" ||
    die "zero-byte marker evidence is not archived"
grep -Fq 'impl_8smc_altclb.exit' "$runner" ||
    die "failed AlternateCLBRouting job is not a prerequisite"
grep -Fq 'expected_wrapper_sha=cbb04e9e91a5caaa8347778f3ccb2b932d8f97c5b8f66acbd9f27e073997b683' "$runner" ||
    die "reviewed run_vivado_job.sh hash is not pinned"
grep -Fq 'prior SSI recovery evidence already exists' "$runner" ||
    die "prior SSI job evidence overwrite prevention is missing"
grep -Fq 'find_previous_altclb_archive' "$runner" ||
    die "predecessor archive matching is missing"
grep -Fq 'complete_illegal_log_evidence' "$runner" ||
    die "Route 35-2 and Route 35-77 are not required from one current log"
grep -Fq 'infrastructure_failure' "$runner" ||
    die "timeout/OOM/license/disk route-error exclusion is missing"
grep -Fq 'sha256sum -c RECOVERY_ATTEMPT_SHA256SUMS' "$runner" ||
    die "predecessor failed-attempt checksum verification is missing"
grep -Fq '.impl_8smc_altclb.lock' "$runner" ||
    die "predecessor recovery lock is not acquired"
grep -Fq '.impl_8smc_ssi_spreadslls.lock' "$runner" ||
    die "SSI recovery lock is not acquired"
grep -Fq 'PREVIOUS_RECOVERY_REFERENCE.txt' "$runner" ||
    die "predecessor archive reference evidence is missing"
grep -Fq 'RECOVERY_ATTEMPT_SHA256SUMS' "$runner" ||
    die "SSI failure-attempt checksum archive is missing"
grep -Fq 'assert_no_active_implementation' "$runner" ||
    die "post-wrapper live-process gate is missing"
grep -Fq 'CODEX_SSI_RECOVERY_PROMOTED=1' "$runner" ||
    die "canonical evidence promotion marker is missing"
grep -Fq "trap 'rollback_prelaunch \$?' EXIT" "$runner" ||
    die "transactional pre-launch archive rollback trap is missing"

command_move_line=$(grep -n 'mv -f -- "$temporary" "$work_root/reports/impl_8smc.$extension"' \
    "$runner" | tail -n 1 | cut -d: -f1 || true)
command_gate_line=$(grep -nF 'reports/${recovery_job}.command' \
    "$runner" | tail -n 1 | cut -d: -f1 || true)
process_gate_line=$(grep -nF '    assert_no_active_implementation' \
    "$runner" | tail -n 1 | cut -d: -f1 || true)
wrapper_status_line=$(grep -nF 'recovery_status=$?' \
    "$runner" | tail -n 1 | cut -d: -f1 || true)
exit_move_line=$(grep -n 'mv -f -- "$exit_temporary" "$work_root/reports/impl_8smc.exit"' \
    "$runner" | tail -n 1 | cut -d: -f1 || true)
return_line=$(awk -v start="$exit_move_line" \
    'NR > start && /^[[:space:]]*return 0$/ {print NR; exit}' "$runner" || true)
[[ "$command_move_line" =~ ^[0-9]+$ &&
    "$command_gate_line" =~ ^[0-9]+$ &&
    "$process_gate_line" =~ ^[0-9]+$ &&
    "$wrapper_status_line" =~ ^[0-9]+$ &&
    "$exit_move_line" =~ ^[0-9]+$ && "$return_line" =~ ^[0-9]+$ &&
    "$command_gate_line" -lt "$exit_move_line" &&
    "$process_gate_line" -gt "$wrapper_status_line" &&
    "$process_gate_line" -lt "$exit_move_line" &&
    "$exit_move_line" -gt "$command_move_line" ]] ||
    die "canonical exit evidence is not promoted last"
if sed -n "$((exit_move_line + 1)),$((return_line - 1))p" "$runner" |
        grep -Eq 'die |require_file|sha_of|grep -|\[\['; then
    die "a potentially failing gate remains after canonical exit promotion"
fi
printf 'RUNNER_SAFETY_INVARIANTS=PASS\n'

if [[ "$mode" == --bundle ]]; then
    grep -Fq -- '--install' "$installer" ||
        die "installer mode is missing"
    grep -Fq -- '--update' "$installer" ||
        die "updater mode is missing"
    grep -Fq 'state=$target_state' "$installer" ||
        die "partial installed-state rejection is missing"
    grep -Fq 'installed SSI manifest does not match current files' "$installer" ||
        die "update ownership/hash gate is missing"
    grep -Fq 'rollback_install' "$installer" ||
        die "installer/updater rollback is missing"
    grep -Fq 'trap - ERR INT TERM' "$installer" ||
        die "rollback does not clear recursive traps"
    grep -Fq '.rollback.$$' "$installer" ||
        die "rollback does not use same-directory atomic restore files"
    grep -Fq 'SSI_%s_ROLLBACK=FAILED' "$installer" ||
        die "rollback failure is not surfaced"
    grep -Fq 'CANONICAL_IMPLEMENT_PROJECT_UNCHANGED' "$installer" ||
        die "canonical non-modification evidence is missing"
    printf 'INSTALL_UPDATE_INVARIANTS=PASS\n'
fi

placeholder_pattern='__''[A-Z0-9_]+''__|TO''DO|FIX''ME'
if grep -RInE "$placeholder_pattern" \
        "$tcl" "$runner" "$validator" "$self" \
        ${installer:+"$installer"}; then
    die "placeholder or unfinished marker found"
fi

for path in "$tcl" "$runner" "$validator" "$self" \
        ${installer:+"$installer"}; do
    if LC_ALL=C grep -q $'\r' "$path"; then
        die "CRLF found in text file: $path"
    fi
done
printf 'PLACEHOLDER_AND_LF_SCAN=PASS\n'
printf 'SSI_SPREADSLLS_STATIC_TEST=PASS\n'
printf 'MODE=%s\n' "$mode"
