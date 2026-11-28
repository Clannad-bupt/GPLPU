#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly expected_canonical_sha=be4feda23b71107be0b7b9e884812e87a2eefb5f7601b3d2b308e0696ebacfb0
readonly expected_wrapper_sha=cbb04e9e91a5caaa8347778f3ccb2b932d8f97c5b8f66acbd9f27e073997b683
readonly expected_altclb_tcl_sha=3bdfb77fa058dda16c88674372d5981b0fcd22b0f32952b9d3f54bd13dc5a41a
readonly expected_altclb_runner_sha=a39c104dcab30b520b978656a45e5a836fc32b518dbcb4a6258550cdff4ea990
readonly expected_altclb_validator_sha=1633561a9d62cae9785425ca1e4f9bb8e77c06a26c87560a6b678da4aef6ef3c
readonly expected_recovery_tcl_sha=8d1cb770d9ab677f29037867d1a542911ef61ada6af3a3fcc98d99d9b38369d7
readonly expected_runner_sha=09e96f46aca7a1a7548e047d0a68f0f06efb134908cc9e7fc391c2d14cd2f736
readonly expected_static_test_sha=ea105e3d2fd4d570b494aec0caa47d6b9e9733df92016d63835de23c309d70f9

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

sha_of() {
    sha256sum -- "$1" | awk '{print $1}'
}

mode=${1:-bundle}
[[ $# -le 1 ]] || die "usage: $0 [--installed]"
if [[ "$mode" == --installed ]]; then
    base="$work_root/scripts"
    static_mode=--installed
elif [[ "$mode" == bundle ]]; then
    base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
    static_mode=--bundle
else
    die "unknown mode: $mode"
fi

tcl="$base/implement_ssi_spreadslls_recovery.tcl"
runner="$base/run_impl_8smc_ssi_spreadslls_recovery.sh"
validator="$base/validate_ssi_spreadslls_recovery_patch.sh"
static_test="$base/static_test_ssi_spreadslls_recovery_patch.sh"

for path in "$tcl" "$runner" "$validator" "$static_test"; do
    [[ -f "$path" && -s "$path" ]] || die "missing or empty file: $path"
done

if [[ "$mode" == bundle ]]; then
    [[ -f "$base/SHA256SUMS" && -s "$base/SHA256SUMS" ]] ||
        die "bundle SHA256SUMS is missing"
    (
        cd "$base"
        sha256sum -c SHA256SUMS
    )

    actual_tcl_sha=$(sha_of "$tcl")
    actual_runner_sha=$(sha_of "$runner")
    actual_validator_sha=$(sha_of "$validator")
    actual_static_test_sha=$(sha_of "$static_test")
    installer="$base/install_or_update_ssi_spreadslls_recovery_patch.sh"
    [[ -f "$installer" && -s "$installer" ]] ||
        die "bundle installer/updater is missing"
    grep -Fx "readonly expected_recovery_tcl_sha=$actual_tcl_sha" \
        "$runner" >/dev/null ||
        die "runner embedded Tcl hash is stale"
    for literal in \
        "readonly expected_recovery_tcl_sha=$actual_tcl_sha" \
        "readonly expected_runner_sha=$actual_runner_sha" \
        "readonly expected_static_test_sha=$actual_static_test_sha"; do
        grep -Fx "$literal" "$validator" >/dev/null ||
            die "validator embedded hash is stale: $literal"
    done
    for literal in \
        "readonly expected_recovery_tcl_sha=$actual_tcl_sha" \
        "readonly expected_runner_sha=$actual_runner_sha" \
        "readonly expected_validator_sha=$actual_validator_sha" \
        "readonly expected_static_test_sha=$actual_static_test_sha"; do
        grep -Fx "$literal" "$installer" >/dev/null ||
            die "installer embedded hash is stale: $literal"
    done
    printf 'EMBEDDED_HASH_DAG=PASS\n'
fi

bash "$static_test" "$static_mode"

if [[ "$mode" == --installed ]]; then
    canonical="$base/implement_project.tcl"
    wrapper="$base/run_vivado_job.sh"
    manifest="$base/.ssi_spreadslls_recovery_patch.installed.sha256"
    altclb_tcl="$base/implement_altclb_recovery.tcl"
    altclb_runner="$base/run_impl_8smc_altclb_recovery.sh"
    altclb_validator="$base/validate_impl_recovery_patch.sh"

    for path in "$canonical" "$wrapper" "$manifest" "$altclb_tcl" \
        "$altclb_runner" "$altclb_validator"; do
        [[ -f "$path" && -s "$path" ]] ||
            die "missing installed prerequisite: $path"
    done

    [[ "$(sha_of "$canonical")" == "$expected_canonical_sha" ]] ||
        die "canonical implement_project.tcl hash mismatch"
    [[ "$(sha_of "$wrapper")" == "$expected_wrapper_sha" ]] ||
        die "run_vivado_job.sh hash mismatch"
    [[ "$(sha_of "$altclb_tcl")" == "$expected_altclb_tcl_sha" ]] ||
        die "installed AlternateCLBRouting Tcl hash mismatch"
    [[ "$(sha_of "$altclb_runner")" == "$expected_altclb_runner_sha" ]] ||
        die "installed AlternateCLBRouting runner hash mismatch"
    [[ "$(sha_of "$altclb_validator")" == "$expected_altclb_validator_sha" ]] ||
        die "installed AlternateCLBRouting validator hash mismatch"
    [[ "$(sha_of "$tcl")" == "$expected_recovery_tcl_sha" ]] ||
        die "installed SSI recovery Tcl hash mismatch"
    [[ "$(sha_of "$runner")" == "$expected_runner_sha" ]] ||
        die "installed SSI recovery runner hash mismatch"
    [[ "$(sha_of "$static_test")" == "$expected_static_test_sha" ]] ||
        die "installed SSI static-test hash mismatch"

    (
        cd "$base"
        sha256sum -c "$(basename "$manifest")"
    ) || die "installed SSI manifest verification failed"

    grep -Fq 'if {![info exists ::codex_impl_library_only]}' "$canonical" ||
        die "canonical library-mode guard is missing"
    command -v tclsh >/dev/null || die "tclsh is required"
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
foreach required_proc {
    require_completed_run
    assert_project_configuration
    assert_hbm_ref_clock_topology
    timing_metric
    fatal_drc_violations
    implementation_main
} {
    if {[llength [info procs \$required_proc]] != 1} {
        puts stderr "missing canonical helper proc: \$required_proc"
        exit 1
    }
}
TCL
    printf 'TCL_LIBRARY_MODE_SOURCE_implement_project=PASS\n'
fi

printf 'SSI_SPREADSLLS_RECOVERY_VALIDATION=PASS\n'
printf 'MODE=%s\n' "$mode"
