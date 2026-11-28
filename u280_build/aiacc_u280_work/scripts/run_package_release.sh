#!/usr/bin/env bash
set -u
export LC_ALL=C

readonly work_root=/home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
readonly job=${1:-package_release_embed0_dist_ram}
readonly report_root="$work_root/reports"

cd "$work_root" || exit 1
printf 'STARTED_UTC=%s\nCOMMAND=bash scripts/package_release.sh\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$report_root/$job.command"
set +e
bash scripts/package_release.sh > "$report_root/$job.console" 2>&1
rc=$?
set -e
printf '%s\n' "$rc" > "$report_root/$job.exit"
printf 'EXIT_STATUS=%s\nFINISHED_UTC=%s\n' \
    "$rc" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$report_root/$job.command"
exit "$rc"
