#!/usr/bin/env bash
set -Eeuo pipefail

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly job=impl_8smc_ssi_spreadslls_ff96v2_nophys_altclb
readonly report_root="$work_root/reports"
readonly job_log="$report_root/${job}.log"
readonly job_jou="$report_root/${job}.jou"
readonly job_console="$report_root/${job}.console"
readonly job_command="$report_root/${job}.command"
readonly job_exit="$report_root/${job}.exit"
readonly output_dir="$report_root/$job"
readonly source_attempt="$report_root/impl_recovery_archive/20260723T104401Z_impl_8smc_altclb_failure_for_ssi"
readonly source_dcp="$source_attempt/failure_evidence/run/top_opt.dcp"
readonly source_manifest="$source_attempt/SHA256SUMS"
readonly predecessor_archive="$report_root/impl_recovery_archive/20260727T082701Z_ssi_spreadslls_ff96_preplace_hook_match_failure"
readonly fanout_analysis="$report_root/smi_dispatcher_fanout_analysis.tsv"
readonly fanout_analysis_exit="$report_root/smi_dispatcher_fanout_analysis.exit"
readonly tcl="$work_root/scripts/repair_moreglobal_preserve.tcl"
readonly vivado=/ic/EDAtools/xilinx/Vivado/2023.2/bin/vivado
readonly lock_root="$report_root/impl_recovery_archive"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
require_nonempty() { [[ -s "$1" ]] || die "missing or empty file: $1"; }

[[ "$(id -un)" == bupt ]] || die "runner must execute as bupt"
cd "$work_root"
require_nonempty "$tcl"
require_nonempty "$source_dcp"
require_nonempty "$source_manifest"
require_nonempty "$predecessor_archive/SHA256SUMS"
require_nonempty "$predecessor_archive/FAILURE_CLASSIFICATION.txt"
require_nonempty "$fanout_analysis"
require_nonempty "$fanout_analysis_exit"

(
    cd "$predecessor_archive"
    sha256sum -c SHA256SUMS >/dev/null
)
grep -Fxq 'CLASSIFICATION=PRE_PLACE_HOOK_NAME_PATTERN_MATCH_FAILURE' \
    "$predecessor_archive/FAILURE_CLASSIFICATION.txt" ||
    die "predecessor does not prove the pre-place hook match failure"
[[ "$(tr -d '[:space:]' <"$fanout_analysis_exit")" == 0 ]] ||
    die "fanout analysis did not exit successfully"
[[ "$(sha256sum -- "$fanout_analysis" | awk '{print $1}')" == \
    b95bfa8de8522fc662cac74e6b9d951c914c7d8a810b45a7ca12cede09704b0c ]] ||
    die "fanout analysis digest mismatch"
[[ "$(awk 'END {print NR}' "$fanout_analysis")" == 15 ]] ||
    die "fanout analysis does not contain the expected 14 candidates"

for path in "$job_log" "$job_jou" "$job_console" "$job_command" \
    "$job_exit" "$output_dir"; do
    [[ ! -e "$path" ]] || die "refusing to overwrite existing evidence: $path"
done

mkdir -p "$lock_root"
exec 8>"$lock_root/.impl_8smc_placement_recovery.lock"
flock -n 8 || die "placement recovery lock is held"
exec 9>"$lock_root/.impl_8smc_ssi_spreadslls_ff96v2_nophys_altclb.lock"
flock -n 9 || die "SSI_SpreadSLLs force-fanout recovery lock is held"

if pgrep -af 'vivado|vrs' | grep -F "$work_root" >/dev/null 2>&1; then
    pgrep -af 'vivado|vrs' | grep -F "$work_root" >&2 || true
    die "another aiacc_u280_work Vivado/vrs process is active"
fi

available_bytes=$(df -PB1 "$work_root" | awk 'NR==2 {print $4}')
[[ "$available_bytes" =~ ^[0-9]+$ ]] || die "could not determine free disk"
(( available_bytes >= 30000000000 )) ||
    die "less than 30 GB free disk: $available_bytes"

(
    cd "$source_attempt"
    sha256sum -c "$(basename "$source_manifest")"
) >"$report_root/${job}.source_checksum_validation.txt"
source_sha=$(sha256sum -- "$source_dcp" | awk '{print $1}')
[[ "$source_sha" == 90ba47f2e4a707d5b044d51f16862eea19ac8da09207aa3d2b3f9f5b9d814c7a ]] ||
    die "unexpected immutable source checkpoint digest: $source_sha"

cat >"$job_command" <<EOF
START_TIME=$(date -Iseconds)
USER=$(id -un)
HOST=$(hostname)
SOURCE_DCP=$source_dcp
SOURCE_DCP_SHA256=$source_sha
PREDECESSOR_ARCHIVE=$predecessor_archive
FANOUT_ANALYSIS=$fanout_analysis
FANOUT_ANALYSIS_SHA256=b95bfa8de8522fc662cac74e6b9d951c914c7d8a810b45a7ca12cede09704b0c
STRATEGY_RATIONALE=Force controlled replication of nine measured SMI dispatcher q_addr_cnt nets using exact NAME filters before the best prior SSI_SpreadSLLs placement baseline
MODE=PLACE
PLACE_DIRECTIVE=SSI_SpreadSLLs
SMI_DISPATCH_FORCE_MAX_FANOUT=96
SMI_DISPATCH_FORCE_MAX_FANOUT_NETS=9
PRE_ROUTE_PHYS_OPT_DIRECTIVE=NONE
ROUTE_DIRECTIVE=AlternateCLBRouting
PRESERVE=false
VIVADO_JOBS=16
COMMAND=$vivado -mode batch -notrace -source $tcl -log $job_log -journal $job_jou
EOF

set +e
CODEX_ROUTE_REPAIR_SOURCE_DCP="$source_dcp" \
CODEX_ROUTE_REPAIR_SOURCE_SHA256="$source_sha" \
CODEX_ROUTE_REPAIR_MODE=PLACE \
CODEX_PLACE_DIRECTIVE=SSI_SpreadSLLs \
CODEX_SMI_DISPATCH_FORCE_MAX_FANOUT=96 \
CODEX_PRE_ROUTE_PHYS_OPT_DIRECTIVE=NONE \
CODEX_ROUTE_DIRECTIVE=AlternateCLBRouting \
CODEX_ROUTE_REPAIR_OUTPUT_DIR="$output_dir" \
VIVADO_JOBS=16 \
    "$vivado" -mode batch -notrace -source "$tcl" \
    -log "$job_log" -journal "$job_jou" 2>&1 | tee "$job_console"
status=${PIPESTATUS[0]}
set -e

tmp_exit="$job_exit.tmp.$$"
printf '%s\n' "$status" >"$tmp_exit"
mv -f -- "$tmp_exit" "$job_exit"
printf 'END_TIME=%s\nEXIT_STATUS=%s\n' "$(date -Iseconds)" "$status" >>"$job_command"

if (( status != 0 )); then
    printf 'CODEX_SSI_SPREADSLLS_FF96V2_NOPHYS_ALTCLB_RUNNER_FAILED status=%s output=%s\n' \
        "$status" "$output_dir" >&2
    exit "$status"
fi

require_nonempty "$output_dir/repair_summary.txt"
require_nonempty "$output_dir/route_status.rpt"
require_nonempty "$output_dir/top_postroute_physopt.dcp"
require_nonempty "$output_dir/aiacc_u280_8smc_100mhz.bit"
require_nonempty "$output_dir/smi_dispatch_force_max_fanout_applied.tsv"
grep -Fq 'CODEX_ROUTE_REPAIR_OK' "$job_log" ||
    die "Vivado exited zero without CODEX_ROUTE_REPAIR_OK"
grep -Fxq 'FINAL_ROUTING_ERRORS=0' "$output_dir/repair_summary.txt" ||
    die "summary does not prove legal routing"
grep -Fxq 'RECOVERY_MODE=PLACE' "$output_dir/repair_summary.txt" ||
    die "summary does not prove replacement placement mode"
grep -Fxq 'PLACE_DIRECTIVE=SSI_SpreadSLLs' "$output_dir/repair_summary.txt" ||
    die "summary does not prove SSI_SpreadSLLs placement"
grep -Fxq 'SMI_DISPATCH_FORCE_MAX_FANOUT=96' "$output_dir/repair_summary.txt" ||
    die "summary does not prove force-max-fanout limit"
grep -Fxq 'SMI_DISPATCH_FORCE_MAX_FANOUT_NETS=9' "$output_dir/repair_summary.txt" ||
    die "summary does not prove the exact force-max-fanout net count"
grep -Fxq 'PRE_ROUTE_PHYS_OPT_DIRECTIVE=NONE' "$output_dir/repair_summary.txt" ||
    die "summary does not prove pre-route phys-opt was skipped"
grep -Fxq 'ROUTE_DIRECTIVE=AlternateCLBRouting' "$output_dir/repair_summary.txt" ||
    die "summary does not prove AlternateCLBRouting"
grep -Fxq 'ROUTE_PRESERVE=false' "$output_dir/repair_summary.txt" ||
    die "summary does not prove full reroute mode"
grep -Fxq 'FATAL_DRC_COUNT=0' "$output_dir/repair_summary.txt" ||
    die "summary does not prove DRC closure"
grep -Fxq 'CDC_CRITICAL_COUNT=0' "$output_dir/repair_summary.txt" ||
    die "summary does not prove CDC closure"

(
    cd "$output_dir"
    sha256sum -- * >SHA256SUMS
    sha256sum -c SHA256SUMS
)

printf 'CODEX_SSI_SPREADSLLS_FF96V2_NOPHYS_ALTCLB_RUNNER_OK output=%s bit=%s\n' \
    "$output_dir" "$output_dir/aiacc_u280_8smc_100mhz.bit"
