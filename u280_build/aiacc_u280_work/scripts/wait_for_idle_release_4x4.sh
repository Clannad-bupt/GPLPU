#!/usr/bin/env bash
set -u
export LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly log_file="$work_root/reports/wait_for_idle_release.log"
readonly exit_file="$work_root/reports/wait_for_idle_release.exit"
readonly release_dir="$work_root/artifacts/aiacc_u280_8smc_xdma4x4_bar64k_100mhz_release"
readonly release_job=package_release_xdma4x4_bar64k_strict_audit

cd "$work_root" || exit 1
printf 'WATCH_STARTED_UTC=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$log_file"

for iteration in $(seq 1 1440); do
    vivado_count=$(pgrep -x vivado | wc -l)
    vrs_count=$(pgrep -x vrs | wc -l)
    available_mb=$(free -m | awk '/^Mem:/ {print $7}')
    printf '%s iteration=%s vivado=%s vrs=%s available_mb=%s\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$iteration" \
        "$vivado_count" "$vrs_count" "$available_mb" >> "$log_file"

    if [[ "$vivado_count" == 0 && "$vrs_count" == 0 && "$available_mb" -ge 30000 ]]; then
        sleep 60
        vivado_count=$(pgrep -x vivado | wc -l)
        vrs_count=$(pgrep -x vrs | wc -l)
        available_mb=$(free -m | awk '/^Mem:/ {print $7}')
        if [[ "$vivado_count" == 0 && "$vrs_count" == 0 && "$available_mb" -ge 30000 ]]; then
            printf 'IDLE_CONFIRMED_UTC=%s available_mb=%s\n' \
                "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$available_mb" >> "$log_file"
            if [[ -e "$release_dir" ]]; then
                printf 'RELEASE_DIR_ALREADY_EXISTS=%s\n' "$release_dir" >> "$log_file"
                printf '2\n' > "$exit_file"
                exit 2
            fi
            scripts/run_package_release_4x4.sh "$release_job"
            rc=$?
            printf 'RELEASE_FINISHED_UTC=%s exit=%s\n' \
                "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$rc" >> "$log_file"
            printf '%s\n' "$rc" > "$exit_file"
            exit "$rc"
        fi
    fi
    sleep 60
done

printf 'WATCH_TIMEOUT_UTC=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$log_file"
printf '124\n' > "$exit_file"
exit 124
