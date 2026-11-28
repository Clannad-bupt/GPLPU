#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
MODE=${1:-}
if [[ "$MODE" != "load" && "$MODE" != "compute" && "$MODE" != "store" && "$MODE" != "start" ]]; then
    echo "用法: $0 load|compute|store|start [输出目录]" >&2
    exit 2
fi

OUT_DIR=${2:-"$ROOT/out/${MODE}_$(date +%Y%m%d_%H%M%S)"}
VIVADO_BIN=${VIVADO_BIN:-vivado}
HW_SERVER_URL=${HW_SERVER_URL:-localhost:3121}
ILA_TIMEOUT_MIN=${ILA_TIMEOUT_MIN:-3}
RUNNER_DIR=${RUNNER_DIR:-/home/zwz/aiacc_u280_case_pkg}
XDMA_TOOLS_DIR=${XDMA_TOOLS_DIR:-/home/zwz/RTL_FPGA/Jianyuan-host_xdma/linux-kernel/tools}
if [[ -z "${LTX_FILE:-}" ]]; then
    LTX_FILE=$(find "$ROOT/build/impl_ila" -maxdepth 1 -type f -name '*.ltx' \
        -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -1 | cut -d' ' -f2-)
fi
RUNNER_ARGS=()
if [[ -n "${AIACC_RUNNER_ARGS:-}" ]]; then
    read -r -a RUNNER_ARGS <<<"$AIACC_RUNNER_ARGS"
fi

mkdir -p "$OUT_DIR"
OUT_DIR=$(cd "$OUT_DIR" && pwd)
VIVADO_LOG="$OUT_DIR/vivado_capture.log"
RUNNER_LOG="$OUT_DIR/runner.log"

command -v "$VIVADO_BIN" >/dev/null || {
    echo "找不到 Vivado: $VIVADO_BIN；请设置 VIVADO_BIN=/path/to/vivado" >&2
    exit 2
}
[[ -f "$LTX_FILE" ]] || {
    echo "找不到匹配的 LTX: $LTX_FILE" >&2
    exit 2
}
[[ -x "$RUNNER_DIR/run_one_case.sh" ]] || {
    echo "找不到 runner: $RUNNER_DIR/run_one_case.sh" >&2
    exit 2
}

# Cache sudo credentials before arming. A password prompt after arming can make
# the short hardware event occur outside the intended experiment window.
sudo -v

echo "[ILA] mode=$MODE out=$OUT_DIR"
echo "[ILA] ltx=$LTX_FILE"
"$VIVADO_BIN" -mode batch -nolog -nojournal \
    -source "$ROOT/scripts/capture_hw_ila.tcl" \
    -tclargs "$MODE" "$OUT_DIR" "$HW_SERVER_URL" "$LTX_FILE" "$ILA_TIMEOUT_MIN" \
    >"$VIVADO_LOG" 2>&1 &
VIVADO_PID=$!

cleanup() {
    if kill -0 "$VIVADO_PID" 2>/dev/null; then
        kill "$VIVADO_PID" 2>/dev/null || true
    fi
}
trap cleanup INT TERM EXIT

armed=0
for _ in $(seq 1 180); do
    if grep -q 'AIACC_ILA_ARMED:' "$VIVADO_LOG" 2>/dev/null; then
        armed=1
        break
    fi
    if ! kill -0 "$VIVADO_PID" 2>/dev/null; then
        echo "[ERR] Vivado 在 ILA armed 前退出：" >&2
        tail -80 "$VIVADO_LOG" >&2
        wait "$VIVADO_PID" || true
        exit 3
    fi
    sleep 1
done

if [[ "$armed" -ne 1 ]]; then
    echo "[ERR] 180 秒内没有看到 ILA armed" >&2
    tail -80 "$VIVADO_LOG" >&2
    exit 3
fi

echo "[ILA] armed，开始运行一次 v3 runner"
set +e
(
    cd "$RUNNER_DIR"
    XDMA_TOOLS_DIR="$XDMA_TOOLS_DIR" ./run_one_case.sh "${RUNNER_ARGS[@]}"
) 2>&1 | tee "$RUNNER_LOG"
runner_status=${PIPESTATUS[0]}
set -e

echo "[ILA] runner exit=$runner_status，等待波形上传"
set +e
wait "$VIVADO_PID"
vivado_status=$?
set -e
trap - INT TERM EXIT

if [[ "$vivado_status" -ne 0 ]]; then
    echo "[ERR] ILA 未完成，Vivado exit=$vivado_status" >&2
    tail -100 "$VIVADO_LOG" >&2
    exit "$vivado_status"
fi

CSV_FILE="$OUT_DIR/${MODE}_capture.csv"
python3 "$ROOT/scripts/analyze_ila_csv.py" --mode "$MODE" "$CSV_FILE" \
    | tee "$OUT_DIR/analysis.txt"

echo "[ILA] 完成"
echo "  CSV:      $CSV_FILE"
echo "  native:   $OUT_DIR/${MODE}_capture.ila"
echo "  analysis: $OUT_DIR/analysis.txt"
echo "  runner:   $RUNNER_LOG"
echo "  vivado:   $VIVADO_LOG"

# The runner result and protocol capture are intentionally reported separately.
exit "$runner_status"
