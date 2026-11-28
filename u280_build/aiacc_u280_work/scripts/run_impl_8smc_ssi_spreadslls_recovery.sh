#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly run_dir="$work_root/build/synth_8smc/aiacc_u280.runs/impl_1"
readonly project_file="$work_root/build/synth_8smc/aiacc_u280.xpr"
readonly source_dcp="$run_dir/top_opt.dcp"
readonly canonical_report_dir="$work_root/reports/impl_8smc"
readonly artifact_bit="$work_root/artifacts/aiacc_u280_8smc_100mhz.bit"
readonly release_dir="$work_root/artifacts/aiacc_u280_8smc_100mhz_release"
readonly archive_root="$work_root/reports/impl_recovery_archive"
readonly recovery_job=impl_8smc_ssi_spreadslls
readonly recovery_tcl="$work_root/scripts/implement_ssi_spreadslls_recovery.tcl"
readonly wrapper="$work_root/scripts/run_vivado_job.sh"
readonly timeout_seconds=345600
readonly expected_implement_project_sha=be4feda23b71107be0b7b9e884812e87a2eefb5f7601b3d2b308e0696ebacfb0
readonly expected_wrapper_sha=cbb04e9e91a5caaa8347778f3ccb2b932d8f97c5b8f66acbd9f27e073997b683
readonly expected_recovery_tcl_sha=8d1cb770d9ab677f29037867d1a542911ef61ada6af3a3fcc98d99d9b38369d7
readonly expected_altclb_tcl_sha=3bdfb77fa058dda16c88674372d5981b0fcd22b0f32952b9d3f54bd13dc5a41a
readonly expected_altclb_runner_sha=a39c104dcab30b520b978656a45e5a836fc32b518dbcb4a6258550cdff4ea990
readonly expected_altclb_validator_sha=1633561a9d62cae9785425ca1e4f9bb8e77c06a26c87560a6b678da4aef6ef3c

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

require_file() {
    local path=$1
    [[ -f "$path" && -s "$path" ]] ||
        die "missing or empty required file: $path"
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

path_is_within() {
    local root child normalized_root normalized_child
    root=$1
    child=$2
    normalized_root=$(readlink -m -- "$root")
    normalized_child=$(readlink -m -- "$child")
    [[ "$normalized_child" == "$normalized_root/"* ]]
}

classify_route_failure_flags() {
    local route_end_marker=$1
    local route_error_marker=$2
    local illegal_route_35_2=$3
    local illegal_route_35_77=$4
    local positive_node_overlaps=$5
    local nonzero_route_status=$6

    if (( route_end_marker == 1 )); then
        if (( illegal_route_35_2 == 1 && illegal_route_35_77 == 1 &&
                (positive_node_overlaps == 1 || nonzero_route_status == 1) )); then
            printf '%s\n' route_design_tcl_success_but_illegal
            return 0
        fi
        return 1
    fi
    if (( route_error_marker == 1 )); then
        if (( illegal_route_35_2 == 1 && illegal_route_35_77 == 1 &&
                (positive_node_overlaps == 1 || nonzero_route_status == 1) )); then
            printf '%s\n' route_design_error_marker
            return 0
        fi
        return 1
    fi
    if (( illegal_route_35_2 == 1 && illegal_route_35_77 == 1 &&
            (positive_node_overlaps == 1 || nonzero_route_status == 1) )); then
        printf '%s\n' illegal_route_log_without_end_marker
        return 0
    fi
    return 1
}

find_previous_altclb_archive() {
    local search_root=$1
    local current_log=$2
    local current_sha candidate candidate_sha archive
    local -a matches=()

    current_sha=$(sha_of "$current_log")
    while IFS= read -r -d '' candidate; do
        candidate_sha=$(sha_of "$candidate")
        [[ "$candidate_sha" == "$current_sha" ]] || continue
        archive=${candidate%/recovery_attempt_failed/build_job/impl_8smc_altclb.log}
        matches+=("$archive")
    done < <(find "$search_root" -mindepth 4 -maxdepth 4 -type f \
        -path '*/recovery_attempt_failed/build_job/impl_8smc_altclb.log' \
        -print0 2>/dev/null || true)

    (( ${#matches[@]} == 1 )) || return 1
    printf '%s\n' "${matches[0]}"
}

assert_no_active_implementation() {
    local active_processes project_vivado_processes pid process_comm
    local process_cwd process_args

    active_processes=$(pgrep -af \
        '[r]un_impl_8smc_altclb_recovery.sh|[r]un_vivado_job.sh impl_8smc( |$)|[r]un_vivado_job.sh impl_8smc_altclb( |$)|[r]un_vivado_job.sh impl_8smc_ssi_spreadslls( |$)|[i]mplement_project.tcl|[i]mplement_altclb_recovery.tcl|[i]mplement_ssi_spreadslls_recovery.tcl|[i]mpl_1/runme.sh|[i]mpl_1/top.tcl' || true)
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
        process_args=$(ps -p "$pid" -o args= 2>/dev/null || true)
        if [[ "$process_cwd" == "$work_root" ||
            "$process_cwd" == "$work_root/"* ||
            "$process_args" == *"$work_root"* ]]; then
            project_vivado_processes+="pid=$pid cwd=$process_cwd args=$process_args"$'\n'
        fi
    done < <(pgrep -f '[V]ivado/.*/bin/[v]ivado|[v]ivado' || true)
    [[ -z "$project_vivado_processes" ]] ||
        die "Vivado process(es) still have a cwd inside the work root: $project_vivado_processes"
}

runner_self_test() {
    local actual fixture_root found

    actual=$(classify_route_failure_flags 1 0 1 1 1 0) || return 1
    [[ "$actual" == route_design_tcl_success_but_illegal ]] || return 1
    actual=$(classify_route_failure_flags 1 1 1 1 0 1) || return 1
    [[ "$actual" == route_design_tcl_success_but_illegal ]] || return 1
    ! classify_route_failure_flags 1 0 1 1 0 0 >/dev/null || return 1
    ! classify_route_failure_flags 1 1 0 0 0 0 >/dev/null || return 1
    actual=$(classify_route_failure_flags 0 1 1 1 1 0) || return 1
    [[ "$actual" == route_design_error_marker ]] || return 1
    ! classify_route_failure_flags 0 1 0 0 0 0 >/dev/null || return 1
    actual=$(classify_route_failure_flags 0 0 1 1 1 0) || return 1
    [[ "$actual" == illegal_route_log_without_end_marker ]] || return 1
    actual=$(classify_route_failure_flags 0 0 1 1 0 1) || return 1
    [[ "$actual" == illegal_route_log_without_end_marker ]] || return 1
    ! classify_route_failure_flags 0 0 0 0 0 0 >/dev/null || return 1

    path_is_within /tmp/root /tmp/root/child || return 1
    ! path_is_within /tmp/root /tmp/root2/child || return 1

    fixture_root=$(mktemp -d)
    trap 'rm -rf -- "$fixture_root"' RETURN
    mkdir -p -- "$fixture_root/a/recovery_attempt_failed/build_job"
    printf 'fixture-log\n' >"$fixture_root/current.log"
    cp -- "$fixture_root/current.log" \
        "$fixture_root/a/recovery_attempt_failed/build_job/impl_8smc_altclb.log"
    found=$(find_previous_altclb_archive "$fixture_root" "$fixture_root/current.log") || return 1
    [[ "$found" == "$fixture_root/a" ]] || return 1
    mkdir -p -- "$fixture_root/b/recovery_attempt_failed/build_job"
    cp -- "$fixture_root/current.log" \
        "$fixture_root/b/recovery_attempt_failed/build_job/impl_8smc_altclb.log"
    ! find_previous_altclb_archive "$fixture_root" "$fixture_root/current.log" >/dev/null || return 1
    rm -f -- "$fixture_root/a/recovery_attempt_failed/build_job/impl_8smc_altclb.log" \
        "$fixture_root/b/recovery_attempt_failed/build_job/impl_8smc_altclb.log"
    ! find_previous_altclb_archive "$fixture_root" "$fixture_root/current.log" >/dev/null || return 1
    trap - RETURN
    rm -rf -- "$fixture_root"

    printf 'SSI_RUNNER_BRANCH_SELF_TEST=PASS\n'
}

main() {
    local canonical_exit altclb_exit
    local illegal_route_35_2 illegal_route_35_77 positive_node_overlaps
    local nonzero_route_status route_error_marker route_end_marker
    local route_failure_class infrastructure_failure
    local complete_illegal_log_evidence available_bytes
    local minimum_free_bytes previous_recovery_archive stamp archive_dir
    local source_dcp_sha source_dcp_bytes_before source_dcp_mtime_before
    local archived_source_dcp recovery_status failed_dir path extension name
    local source temporary exit_temporary previous_attempt_dir
    local report_moved artifact_moved
    local rollback_failure incomplete_archive
    local -a primary_route_logs route_evidence_files
    local -a promotion_extensions

    [[ $# -eq 0 ]] || die "usage: $0 [--self-test]"
    [[ -d "$work_root" ]] || die "work root does not exist: $work_root"
    cd "$work_root"
    [[ ! -e "$release_dir" ]] ||
        die "release directory already exists; implementation recovery is forbidden: $release_dir"

    require_file "$project_file"
    require_file "$source_dcp"
    require_marker "$run_dir/.opt_design.end.rst"
    require_file "$run_dir/runme.log"
    require_file "$wrapper"
    require_file "$recovery_tcl"
    require_file "$work_root/scripts/implement_project.tcl"
    require_file "$work_root/scripts/implement_altclb_recovery.tcl"
    require_file "$work_root/scripts/run_impl_8smc_altclb_recovery.sh"
    require_file "$work_root/scripts/validate_impl_recovery_patch.sh"
    require_file "$work_root/reports/impl_8smc.exit"
    require_file "$work_root/reports/impl_8smc.command"
    require_file "$work_root/reports/impl_8smc_altclb.exit"
    require_file "$work_root/reports/impl_8smc_altclb.command"
    require_file "$work_root/reports/impl_8smc_altclb.log"
    for extension in command exit log jou console; do
        [[ ! -e "$work_root/reports/${recovery_job}.$extension" ]] ||
            die "prior SSI recovery evidence already exists; archive and design an explicit next attempt instead of overwriting: $work_root/reports/${recovery_job}.$extension"
    done

    [[ "$(sha_of "$work_root/scripts/implement_project.tcl")" == \
        "$expected_implement_project_sha" ]] ||
        die "canonical implement_project.tcl hash is not the reviewed library-mode baseline"
    [[ "$(sha_of "$wrapper")" == "$expected_wrapper_sha" ]] ||
        die "run_vivado_job.sh hash is not the reviewed wrapper baseline"
    [[ "$(sha_of "$recovery_tcl")" == "$expected_recovery_tcl_sha" ]] ||
        die "SSI recovery Tcl hash mismatch"
    [[ "$(sha_of "$work_root/scripts/implement_altclb_recovery.tcl")" == \
        "$expected_altclb_tcl_sha" ]] ||
        die "installed AlternateCLBRouting Tcl changed"
    [[ "$(sha_of "$work_root/scripts/run_impl_8smc_altclb_recovery.sh")" == \
        "$expected_altclb_runner_sha" ]] ||
        die "installed AlternateCLBRouting runner changed"
    [[ "$(sha_of "$work_root/scripts/validate_impl_recovery_patch.sh")" == \
        "$expected_altclb_validator_sha" ]] ||
        die "installed AlternateCLBRouting validator changed"

    canonical_exit=$(tr -d '[:space:]' <"$work_root/reports/impl_8smc.exit")
    [[ "$canonical_exit" =~ ^[0-9]+$ ]] ||
        die "canonical implementation exit is not numeric: '$canonical_exit'"
    (( canonical_exit != 0 )) ||
        die "canonical implementation already succeeded; SSI recovery is forbidden"
    grep -Eq "^EXIT_STATUS=${canonical_exit}$" \
        "$work_root/reports/impl_8smc.command" ||
        die "canonical command record does not match exit=$canonical_exit"

    altclb_exit=$(tr -d '[:space:]' <"$work_root/reports/impl_8smc_altclb.exit")
    [[ "$altclb_exit" =~ ^[0-9]+$ ]] ||
        die "AlternateCLBRouting recovery exit is not numeric: '$altclb_exit'"
    (( altclb_exit != 0 )) ||
        die "AlternateCLBRouting recovery already succeeded; SSI recovery is forbidden"
    grep -Eq "^EXIT_STATUS=${altclb_exit}$" \
        "$work_root/reports/impl_8smc_altclb.command" ||
        die "AlternateCLBRouting command record does not match exit=$altclb_exit"

    assert_no_active_implementation
    grep -Fq 'Command: route_design' "$run_dir/runme.log" ||
        die "runme.log does not prove that AlternateCLBRouting started"
    [[ ! -e "$run_dir/.write_bitstream.end.rst" ]] ||
        die "write_bitstream already has a success marker"

    primary_route_logs=(
        "$run_dir/runme.log"
        "$work_root/reports/impl_8smc_altclb.log"
    )
    if [[ -f "$work_root/reports/impl_8smc_altclb.console" &&
        -s "$work_root/reports/impl_8smc_altclb.console" ]]; then
        primary_route_logs+=("$work_root/reports/impl_8smc_altclb.console")
    fi
    route_evidence_files=("${primary_route_logs[@]}")
    for path in "$run_dir/top_route_status.rpt"; do
        if [[ -f "$path" && -s "$path" ]]; then
            route_evidence_files+=("$path")
        fi
    done

    illegal_route_35_2=0
    illegal_route_35_77=0
    positive_node_overlaps=0
    nonzero_route_status=0
    complete_illegal_log_evidence=0
    for path in "${primary_route_logs[@]}"; do
        if grep -Ehi '\[Route 35-2\].*Design is not legally routed' \
                "$path" >/dev/null &&
            grep -Ehi '\[Route 35-77\].*Router completed with failures' \
                "$path" >/dev/null; then
            complete_illegal_log_evidence=1
            break
        fi
    done
    if (( complete_illegal_log_evidence )); then
        illegal_route_35_2=1
        illegal_route_35_77=1
    fi
    grep -Ehi '[1-9][0-9,]*[[:space:]]+node overlaps' \
        "${route_evidence_files[@]}" >/dev/null && positive_node_overlaps=1 || true
    grep -Ehi \
        '(nets with routing errors|nets with some unrouted pins|unrouted nets|partially routed nets|nodes with overlaps)[^0-9]*[1-9][0-9,]*' \
        "${route_evidence_files[@]}" >/dev/null && nonzero_route_status=1 || true

    route_error_marker=0
    route_end_marker=0
    [[ -e "$run_dir/.route_design.error.rst" ]] && route_error_marker=1
    [[ -e "$run_dir/.route_design.end.rst" ]] && route_end_marker=1

    infrastructure_failure=0
    case "$altclb_exit" in
        124|137|139|143) infrastructure_failure=1 ;;
    esac
    if grep -Ehi \
            'std::bad_alloc|cannot allocate memory|out of memory|license checkout failed|no valid license|valid license was not found|failed to acquire a license|no space left on device|disk quota exceeded|fatal error:.*killed|segmentation fault|core dumped|permission denied|input/output error|read-only file system' \
            "${primary_route_logs[@]}" >/dev/null 2>&1; then
        infrastructure_failure=1
    fi
    (( infrastructure_failure == 0 )) ||
        die "AlternateCLBRouting failed because of timeout, termination, memory, license, or disk infrastructure evidence; placement recovery is not authorized"

    if ! route_failure_class=$(classify_route_failure_flags \
            "$route_end_marker" "$route_error_marker" \
            "$illegal_route_35_2" "$illegal_route_35_77" \
            "$positive_node_overlaps" "$nonzero_route_status"); then
        die "AlternateCLBRouting failure is not proven or may be a legal route followed by timing/CDC/DRC failure: end_marker=$route_end_marker error_marker=$route_error_marker route_35_2=$illegal_route_35_2 route_35_77=$illegal_route_35_77 positive_overlaps=$positive_node_overlaps nonzero_route_status=$nonzero_route_status"
    fi

    previous_recovery_archive=$(find_previous_altclb_archive \
        "$archive_root" "$work_root/reports/impl_8smc_altclb.log") ||
        die "could not identify exactly one verified predecessor archive for the failed AlternateCLBRouting job"
    path_is_within "$archive_root" "$previous_recovery_archive" ||
        die "predecessor archive escaped the recovery archive root: $previous_recovery_archive"
    require_file "$previous_recovery_archive/SHA256SUMS"
    previous_attempt_dir="$previous_recovery_archive/recovery_attempt_failed"
    require_file "$previous_attempt_dir/RECOVERY_ATTEMPT_SHA256SUMS"
    (
        cd "$previous_recovery_archive"
        sha256sum -c SHA256SUMS >/dev/null
    ) || die "predecessor archive root checksum verification failed"
    (
        cd "$previous_attempt_dir"
        sha256sum -c RECOVERY_ATTEMPT_SHA256SUMS >/dev/null
    ) || die "predecessor AlternateCLBRouting attempt checksum verification failed"

    available_bytes=$(df -B1 --output=avail "$work_root" | tail -n 1 | tr -d '[:space:]')
    [[ "$available_bytes" =~ ^[0-9]+$ ]] ||
        die "could not determine available disk bytes"
    minimum_free_bytes=$(( $(stat -c '%s' -- "$source_dcp") + 20 * 1024 * 1024 * 1024 ))
    (( available_bytes >= minimum_free_bytes )) ||
        die "insufficient free disk for archived top_opt.dcp plus recovery: available=$available_bytes required=$minimum_free_bytes"

    mkdir -p -- "$archive_root"
    exec 8>"$archive_root/.impl_8smc_altclb.lock"
    flock -n 8 || die "AlternateCLBRouting recovery lock is still held"
    exec 9>"$archive_root/.impl_8smc_ssi_spreadslls.lock"
    flock -n 9 || die "another SSI_SpreadSLLs recovery is already active"
    assert_no_active_implementation

    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    archive_dir="$archive_root/${stamp}_impl_8smc_altclb_failure_for_ssi"
    [[ ! -e "$archive_dir" ]] || die "archive path already exists: $archive_dir"
    mkdir -p -- \
        "$archive_dir/failure_evidence/altclb_job" \
        "$archive_dir/failure_evidence/canonical_job" \
        "$archive_dir/failure_evidence/canonical_reports" \
        "$archive_dir/failure_evidence/run" \
        "$archive_dir/failure_evidence/project" \
        "$archive_dir/failure_evidence/scripts" \
        "$archive_dir/failure_evidence/artifacts"

    source_dcp_sha=$(sha_of "$source_dcp")
    source_dcp_bytes_before=$(stat -c '%s' -- "$source_dcp")
    source_dcp_mtime_before=$(stat -c '%Y' -- "$source_dcp")
    report_moved=0
    artifact_moved=0
    rollback_prelaunch() {
        local status=${1:-$?}
        trap - EXIT INT TERM
        set +e
        rollback_failure=0
        chmod -R u+w -- "$archive_dir" 2>/dev/null || true
        if [[ ! -e "$canonical_report_dir" &&
            -d "$archive_dir/failure_evidence/canonical_reports/impl_8smc" ]]; then
            mv -- "$archive_dir/failure_evidence/canonical_reports/impl_8smc" \
                "$canonical_report_dir" || rollback_failure=1
        elif (( report_moved )); then
            rollback_failure=1
        fi
        if [[ ! -e "$artifact_bit" &&
            -f "$archive_dir/failure_evidence/artifacts/$(basename "$artifact_bit")" ]]; then
            mv -- "$archive_dir/failure_evidence/artifacts/$(basename "$artifact_bit")" \
                "$artifact_bit" || rollback_failure=1
        elif (( artifact_moved )); then
            rollback_failure=1
        fi
        incomplete_archive="${archive_dir}.prelaunch_incomplete"
        if [[ -d "$archive_dir" && ! -e "$incomplete_archive" ]]; then
            mv -- "$archive_dir" "$incomplete_archive" || rollback_failure=1
        fi
        if (( rollback_failure )); then
            printf 'PRELAUNCH_ARCHIVE_ROLLBACK=FAILED archive=%s\n' "$archive_dir" >&2
            exit 125
        fi
        printf 'PRELAUNCH_ARCHIVE_ROLLBACK=PASS incomplete_archive=%s\n' \
            "$incomplete_archive" >&2
        exit "$status"
    }
    trap 'rollback_prelaunch $?' EXIT
    trap 'rollback_prelaunch 130' INT
    trap 'rollback_prelaunch 143' TERM
    for extension in command exit log jou console; do
        path="$work_root/reports/impl_8smc_altclb.$extension"
        if [[ -f "$path" && -s "$path" ]]; then
            copy_file "$path" \
                "$archive_dir/failure_evidence/altclb_job/impl_8smc_altclb.$extension"
        fi
        path="$work_root/reports/impl_8smc.$extension"
        if [[ -f "$path" && -s "$path" ]]; then
            copy_file "$path" \
                "$archive_dir/failure_evidence/canonical_job/impl_8smc.$extension"
        fi
    done
    if [[ -f "$work_root/reports/impl_8smc_altclb.nohup" ]]; then
        copy_existing_file "$work_root/reports/impl_8smc_altclb.nohup" \
            "$archive_dir/failure_evidence/altclb_job/impl_8smc_altclb.nohup"
    fi

    if [[ -d "$canonical_report_dir" ]]; then
        mv -- "$canonical_report_dir" \
            "$archive_dir/failure_evidence/canonical_reports/impl_8smc"
        report_moved=1
    fi
    if [[ -f "$artifact_bit" ]]; then
        mv -- "$artifact_bit" \
            "$archive_dir/failure_evidence/artifacts/$(basename "$artifact_bit")"
        artifact_moved=1
    fi

    for name in \
        runme.log vivado.jou top.vdi top.tcl gen_run.xml \
        opt_design.pb place_design.pb phys_opt_design.pb route_design.pb \
        post_route_phys_opt_design.pb tight_setup_hold_pins.txt \
        .opt_design.end.rst \
        .place_design.begin.rst .place_design.end.rst .place_design.error.rst \
        .phys_opt_design.begin.rst .phys_opt_design.end.rst \
        .phys_opt_design.error.rst \
        .route_design.begin.rst .route_design.end.rst \
        .route_design.error.rst \
        .post_route_phys_opt_design.begin.rst \
        .post_route_phys_opt_design.end.rst \
        .post_route_phys_opt_design.error.rst \
        .write_bitstream.begin.rst .write_bitstream.end.rst \
        .write_bitstream.error.rst \
        top_placed.dcp top_physopt.dcp top_routed.dcp \
        top_routed_error.dcp top_postroute_physopt.dcp \
        top_route_status.rpt top_timing_summary_routed.rpt \
        top_timing_summary_postroute_physopted.rpt \
        top_bus_skew_routed.rpt top_bus_skew_postroute_physopted.rpt; do
        path="$run_dir/$name"
        if [[ -f "$path" ]]; then
            copy_existing_file "$path" \
                "$archive_dir/failure_evidence/run/$name"
        fi
    done
    copy_file "$source_dcp" \
        "$archive_dir/failure_evidence/run/top_opt.dcp"
    copy_file "$project_file" \
        "$archive_dir/failure_evidence/project/aiacc_u280.xpr"
    for name in implement_project.tcl connect_debug_hub.tcl \
        run_vivado_job.sh implement_altclb_recovery.tcl \
        run_impl_8smc_altclb_recovery.sh validate_impl_recovery_patch.sh \
        implement_ssi_spreadslls_recovery.tcl \
        run_impl_8smc_ssi_spreadslls_recovery.sh \
        validate_ssi_spreadslls_recovery_patch.sh; do
        path="$work_root/scripts/$name"
        if [[ -f "$path" && -s "$path" ]]; then
            copy_file "$path" "$archive_dir/failure_evidence/scripts/$name"
        fi
    done

    archived_source_dcp="$archive_dir/failure_evidence/run/top_opt.dcp"
    [[ "$(sha_of "$archived_source_dcp")" == "$source_dcp_sha" ]] ||
        die "archived top_opt.dcp hash mismatch"

    {
        printf 'RECOVERY_MODE=SSI_SPREADSLLS_FROM_CANONICAL_OPT\n'
        printf 'CANONICAL_IMPL_EXIT=%s\n' "$canonical_exit"
        printf 'PREVIOUS_ALTCLB_EXIT=%s\n' "$altclb_exit"
        printf 'PREVIOUS_ROUTE_FAILURE_CLASS=%s\n' "$route_failure_class"
        printf 'ROUTE_ERROR_MARKER_PRESENT=%s\n' "$route_error_marker"
        printf 'ROUTE_END_MARKER_PRESENT=%s\n' "$route_end_marker"
        printf 'ROUTE_35_2_ILLEGAL_PRESENT=%s\n' "$illegal_route_35_2"
        printf 'ROUTE_35_77_FAILURE_PRESENT=%s\n' "$illegal_route_35_77"
        printf 'COMPLETE_ILLEGAL_ROUTE_LOG_PRESENT=%s\n' \
            "$complete_illegal_log_evidence"
        printf 'POSITIVE_NODE_OVERLAPS_PRESENT=%s\n' "$positive_node_overlaps"
        printf 'NONZERO_ROUTE_STATUS_PRESENT=%s\n' "$nonzero_route_status"
        printf 'INFRASTRUCTURE_FAILURE_PRESENT=%s\n' "$infrastructure_failure"
        printf 'SOURCE_DCP=%s\n' "$source_dcp"
        printf 'SOURCE_DCP_SHA256=%s\n' "$source_dcp_sha"
        printf 'PLACE_DIRECTIVE=SSI_SpreadSLLs\n'
        printf 'PRE_ROUTE_PHYS_OPT_DIRECTIVE=Explore\n'
        printf 'ROUTE_DIRECTIVE=AlternateCLBRouting\n'
        printf 'POST_ROUTE_PHYS_OPT_DIRECTIVE=Explore\n'
        printf 'PREVIOUS_RECOVERY_ARCHIVE=%s\n' "$previous_recovery_archive"
        printf 'ARCHIVED_UTC=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$archive_dir/RECOVERY_ARMED.env"

    {
        printf 'PREVIOUS_RECOVERY_ARCHIVE=%s\n' "$previous_recovery_archive"
        printf 'PREVIOUS_ROOT_SHA256SUMS_SHA256=%s\n' \
            "$(sha_of "$previous_recovery_archive/SHA256SUMS")"
        printf 'PREVIOUS_ATTEMPT_SHA256SUMS_SHA256=%s\n' \
            "$(sha_of "$previous_attempt_dir/RECOVERY_ATTEMPT_SHA256SUMS")"
        printf 'CURRENT_ALTCLB_LOG_SHA256=%s\n' \
            "$(sha_of "$work_root/reports/impl_8smc_altclb.log")"
        printf 'MATCHED_ARCHIVED_ALTCLB_LOG_SHA256=%s\n' \
            "$(sha_of "$previous_attempt_dir/build_job/impl_8smc_altclb.log")"
    } >"$archive_dir/PREVIOUS_RECOVERY_REFERENCE.txt"

    {
        printf 'PREVIOUS_ROUTE_FAILURE_CLASS=%s\n' "$route_failure_class"
        printf 'ROUTE_EVIDENCE_FILE_COUNT=%s\n' "${#route_evidence_files[@]}"
        for path in "${route_evidence_files[@]}"; do
            printf '\n===== %s =====\n' "$path"
            grep -Ehi \
                '\[Route 35-(2|77)\]|Design is not legally routed|Router completed with failures|[1-9][0-9,]*[[:space:]]+node overlaps|nets with routing errors|nets with some unrouted pins|unrouted nets|partially routed nets|nodes with overlaps|SLL|congestion' \
                "$path" || true
        done
    } >"$archive_dir/ROUTE_FAILURE_EVIDENCE.txt"

    hash_tree "$archive_dir" SHA256SUMS
    chmod -R a-w -- "$archive_dir/failure_evidence" \
        "$archive_dir/RECOVERY_ARMED.env" \
        "$archive_dir/PREVIOUS_RECOVERY_REFERENCE.txt" \
        "$archive_dir/ROUTE_FAILURE_EVIDENCE.txt" \
        "$archive_dir/SHA256SUMS"
    trap - EXIT INT TERM

    set +e
    env \
        VIVADO_JOBS="${VIVADO_JOBS:-8}" \
        CODEX_IMPL_RECOVERY_ARMED=SSI_SPREADSLLS_FROM_CANONICAL_OPT \
        CODEX_FAILURE_ARCHIVE="$archive_dir" \
        CODEX_PREVIOUS_RECOVERY_ARCHIVE="$previous_recovery_archive" \
        CODEX_SOURCE_DCP_SHA256="$source_dcp_sha" \
        CODEX_RECOVERY_JOB_NAME="$recovery_job" \
        CODEX_ROUTE_FAILURE_CLASS="$route_failure_class" \
        bash "$wrapper" "$recovery_job" \
            scripts/implement_ssi_spreadslls_recovery.tcl "$timeout_seconds"
    recovery_status=$?
    set -e
    assert_no_active_implementation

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
            opt_design.pb place_design.pb phys_opt_design.pb route_design.pb \
            post_route_phys_opt_design.pb tight_setup_hold_pins.txt \
            .place_design.begin.rst .place_design.end.rst \
            .place_design.error.rst \
            .phys_opt_design.begin.rst .phys_opt_design.end.rst \
            .phys_opt_design.error.rst \
            .route_design.begin.rst .route_design.end.rst \
            .route_design.error.rst \
            .post_route_phys_opt_design.begin.rst \
            .post_route_phys_opt_design.end.rst \
            .post_route_phys_opt_design.error.rst \
            .write_bitstream.begin.rst .write_bitstream.end.rst \
            .write_bitstream.error.rst \
            top_placed.dcp top_physopt.dcp top_routed.dcp \
            top_routed_error.dcp top_postroute_physopt.dcp \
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
        die "SSI_SpreadSLLs recovery failed with status=$recovery_status; evidence=$archive_dir"
    fi

    for extension in command exit log jou console; do
        require_file "$work_root/reports/${recovery_job}.$extension"
    done
    [[ "$(stat -c '%s' -- "$source_dcp")" == "$source_dcp_bytes_before" &&
        "$(stat -c '%Y' -- "$source_dcp")" == "$source_dcp_mtime_before" &&
        "$(sha_of "$source_dcp")" == "$source_dcp_sha" ]] ||
        die "canonical top_opt.dcp bytes, mtime, or hash changed during SSI recovery"
    [[ "$(tr -d '[:space:]' <"$work_root/reports/${recovery_job}.exit")" == 0 ]] ||
        die "SSI recovery wrapper returned success but its exit record is not zero"
    grep -Eq '^EXIT_STATUS=0$' "$work_root/reports/${recovery_job}.command" ||
        die "SSI recovery command record lacks EXIT_STATUS=0"
    grep -Fq 'CODEX_SSI_RECOVERY_OK' "$work_root/reports/${recovery_job}.log" ||
        die "SSI recovery log has no CODEX_SSI_RECOVERY_OK marker"
    ! grep -Fq 'CODEX_SSI_RECOVERY_FAILED' \
        "$work_root/reports/${recovery_job}.log" ||
        die "SSI recovery log contains a failure marker"

    for name in \
        implementation_summary.txt timing_summary_routed.rpt \
        utilization_hierarchical_routed.rpt drc_routed.rpt \
        congestion_routed.rpt power_routed.rpt \
        clock_interaction_routed.rpt clock_utilization_routed.rpt \
        cdc_routed.rpt bus_skew_routed.rpt methodology_routed.rpt \
        route_status.rpt top_routed.dcp recovery_generated_top.tcl; do
        require_file "$canonical_report_dir/$name"
    done
    require_file "$artifact_bit"
    grep -Eq '^RUN_STATUS=write_bitstream Complete!' \
        "$canonical_report_dir/implementation_summary.txt" ||
        die "implementation summary does not prove canonical write_bitstream completion"
    grep -Fx 'RECOVERY_MODE=SSI_SPREADSLLS_FROM_CANONICAL_OPT' \
        "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
        die "implementation summary has the wrong recovery mode"
    grep -Fx 'RECOVERY_PLACE_DIRECTIVE=SSI_SpreadSLLs' \
        "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
        die "implementation summary has the wrong place directive"
    grep -Fx 'RECOVERY_PRE_ROUTE_PHYS_OPT_DIRECTIVE=Explore' \
        "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
        die "implementation summary has the wrong pre-route phys-opt directive"
    grep -Fx 'RECOVERY_ROUTE_DIRECTIVE=AlternateCLBRouting' \
        "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
        die "implementation summary has the wrong route directive"
    grep -Fx 'RECOVERY_POST_ROUTE_PHYS_OPT_DIRECTIVE=Explore' \
        "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
        die "implementation summary has the wrong post-route directive"
    grep -Fx "RECOVERY_PREVIOUS_ROUTE_FAILURE_CLASS=$route_failure_class" \
        "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
        die "implementation summary has the wrong previous route-failure class"
    grep -Fx "RECOVERY_SOURCE_DCP_SHA256=$source_dcp_sha" \
        "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
        die "implementation summary has the wrong top_opt.dcp hash"
    grep -Fx "RECOVERY_PREVIOUS_ARCHIVE=$previous_recovery_archive" \
        "$canonical_report_dir/implementation_summary.txt" >/dev/null ||
        die "implementation summary has the wrong predecessor archive"

    # Pre-copy and validate every promotion input.  The canonical exit remains
    # nonzero until all other evidence is ready and promoted.
    promotion_extensions=(log jou console command)
    for extension in "${promotion_extensions[@]}"; do
        source="$work_root/reports/${recovery_job}.$extension"
        temporary="$work_root/reports/.impl_8smc.$extension.ssi_recovery.$$"
        cp -p -- "$source" "$temporary"
        require_file "$temporary"
    done
    exit_temporary="$work_root/reports/.impl_8smc.exit.ssi_recovery.$$"
    cp -p -- "$work_root/reports/${recovery_job}.exit" "$exit_temporary"
    require_file "$exit_temporary"
    [[ "$(tr -d '[:space:]' <"$exit_temporary")" == 0 ]] ||
        die "temporary canonical exit evidence is not zero"
    grep -Eq '^EXIT_STATUS=0$' \
        "$work_root/reports/.impl_8smc.command.ssi_recovery.$$" ||
        die "temporary canonical command evidence lacks EXIT_STATUS=0"

    for extension in "${promotion_extensions[@]}"; do
        temporary="$work_root/reports/.impl_8smc.$extension.ssi_recovery.$$"
        mv -f -- "$temporary" "$work_root/reports/impl_8smc.$extension"
    done
    mv -f -- "$exit_temporary" "$work_root/reports/impl_8smc.exit"

    # No gate is allowed after the exit rename: canonical success is visible.
    set +e
    printf 'CODEX_SSI_RECOVERY_PROMOTED=1\n'
    printf 'CANONICAL_IMPL_STATUS=write_bitstream Complete!\n'
    printf 'RECOVERY_JOB=%s\n' "$recovery_job"
    printf 'FAILURE_ARCHIVE=%s\n' "$archive_dir"
    printf 'PREVIOUS_RECOVERY_ARCHIVE=%s\n' "$previous_recovery_archive"
    printf 'BITSTREAM=%s\n' "$artifact_bit"
    printf 'ROUTED_DCP=%s/top_routed.dcp\n' "$canonical_report_dir"
    return 0
}

if [[ "${1:-}" == --self-test ]]; then
    [[ $# -eq 1 ]] || die "usage: $0 [--self-test]"
    runner_self_test
elif [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
