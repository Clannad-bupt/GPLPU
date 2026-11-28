#!/usr/bin/env bash
set -u
set -o pipefail

work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
vivado_settings=/ic/EDAtools/xilinx/Vivado/2023.2/settings64.sh
job_dir="${1:?job directory is required}"
mkdir -p "$job_dir"

printf '%s\n' "$$" > "$job_dir/runner.pid"
date -u +%Y-%m-%dT%H:%M:%SZ > "$job_dir/started_utc"
printf '%s\n' RUNNING > "$job_dir/status"

finish() {
    local rc="$1"
    date -u +%Y-%m-%dT%H:%M:%SZ > "$job_dir/finished_utc"
    printf '%s\n' "$rc" > "$job_dir/exit_code"
    if [[ "$rc" -eq 0 ]]; then
        printf '%s\n' PASS > "$job_dir/status"
    else
        printf '%s\n' FAIL > "$job_dir/status"
    fi
    exit "$rc"
}

if [[ ! -r "$vivado_settings" ]]; then
    printf 'Missing Vivado settings: %s\n' "$vivado_settings" > "$job_dir/preflight_error.txt"
    finish 90
fi

cd "$work_root" || finish 91

sha256sum \
    src/SMC/RtoVR/RtoVR.v \
    tests/tb_rtovr_fpmul_to_ur.sv \
    src/SMI/smi_iq_bar_packer.v \
    src/SMI/smi_top.v \
    src/SMI/smi_axi_dispatcher.v \
    src/SMI/smi_axi_wrapper.v \
    src/SMI/smi_ctrl_regs.v \
    src/SMI/smi_rtl.f \
    scripts/synth_project.tcl \
    scripts/finalize_synth_8smc.tcl \
    scripts/implement_project.tcl \
    > "$job_dir/SOURCE_INPUTS.sha256" || finish 92

iverilog -g2012 -DUSE_RTOVR_SPARSE_MASK -Isrc/SMC/define \
    -s tb_rtovr_fpmul_to_ur \
    -o "$job_dir/rtovr_fpmul_to_ur.vvp" \
    tests/tb_rtovr_fpmul_to_ur.sv src/SMC/RtoVR/RtoVR.v \
    > "$job_dir/rtovr_regression_compile.log" 2>&1 || finish 94
vvp "$job_dir/rtovr_fpmul_to_ur.vvp" \
    > "$job_dir/rtovr_regression.log" 2>&1 || finish 95

# Do not compete with another user's Vivado/VRS run.  Require six clean
# 10-second samples and at least 30 GiB MemAvailable before starting.
idle_samples=0
while (( idle_samples < 6 )); do
    vivado_count="$(pgrep -x vivado 2>/dev/null | wc -l)"
    vrs_count="$(pgrep -x vrs 2>/dev/null | wc -l)"
    available_mb="$(awk '/MemAvailable:/ {print int($2/1024)}' /proc/meminfo)"
    printf '%s vivado=%s vrs=%s available_mb=%s idle_samples=%s\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$vivado_count" "$vrs_count" \
        "$available_mb" "$idle_samples" >> "$job_dir/idle_wait.log"
    if [[ "$vivado_count" -eq 0 && "$vrs_count" -eq 0 && "$available_mb" -ge 30000 ]]; then
        idle_samples=$((idle_samples + 1))
    else
        idle_samples=0
    fi
    if (( idle_samples < 6 )); then
        sleep 10
    fi
done

# shellcheck disable=SC1090
source "$vivado_settings"
vivado -version > "$job_dir/vivado_version.txt" 2>&1 || finish 93

run_vivado_stage() {
    local stage="$1"
    local tcl="$2"
    local log="$job_dir/${stage}.log"
    printf '%s\n' RUNNING > "$job_dir/${stage}.status"
    date -u +%Y-%m-%dT%H:%M:%SZ > "$job_dir/${stage}.started_utc"
    NUM_SMC=8 VIVADO_JOBS=8 vivado -mode batch -nojournal -nolog \
        -source "$tcl" > "$log" 2>&1
    local rc=$?
    printf '%s\n' "$rc" > "$job_dir/${stage}.exit_code"
    date -u +%Y-%m-%dT%H:%M:%SZ > "$job_dir/${stage}.finished_utc"
    if [[ "$rc" -ne 0 ]]; then
        printf '%s\n' FAIL > "$job_dir/${stage}.status"
        return "$rc"
    fi
    printf '%s\n' PASS > "$job_dir/${stage}.status"
    return 0
}

run_vivado_stage synth scripts/synth_project.tcl || finish 10
run_vivado_stage synth_finalize scripts/finalize_synth_8smc.tcl || finish 20
run_vivado_stage implement scripts/implement_project.tcl || finish 30

bit=artifacts/aiacc_u280_8smc_100mhz.bit
summary=reports/impl_8smc/implementation_summary.txt
if [[ ! -s "$bit" || ! -s "$summary" ]]; then
    printf 'Missing bitstream or implementation summary\n' > "$job_dir/artifact_error.txt"
    finish 40
fi
if ! grep -q '^RUN_STATUS=write_bitstream Complete!' "$summary"; then
    printf 'Implementation summary lacks successful RUN_STATUS\n' > "$job_dir/artifact_error.txt"
    finish 41
fi

sha256sum "$bit" "$summary" reports/impl_8smc/top_routed.dcp \
    > "$job_dir/ARTIFACTS.sha256" || finish 42
stat --printf='%n %s bytes %y\n' "$bit" reports/impl_8smc/top_routed.dcp \
    > "$job_dir/artifact_stat.txt" || finish 43

finish 0
