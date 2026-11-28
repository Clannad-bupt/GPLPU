#!/usr/bin/env bash
set -uo pipefail

# Diagnose the SMC0 mul_scalar compute path with the existing 66-probe image.
# Usage:
#   ./run_xilinx_fpmul_check.sh RUNNER_DIR [LTX_FILE]

ROOT=$(cd "$(dirname "$0")" && pwd)
RUNNER_DIR=${1:-}
LTX_FILE=${2:-/home/zwz/aiacc_u280_8smc_100mhz_debug_66p_20260825.ltx}
VIVADO_BIN=${VIVADO_BIN:-/tools/Xilinx/Vivado/2021.2/bin/vivado}
HW_SERVER_URL=${HW_SERVER_URL:-127.0.0.1:3121}
XDMA_TOOLS_DIR=${XDMA_TOOLS_DIR:-/home/zwz/RTL_FPGA/Jianyuan-host_xdma/linux-kernel/tools}
ILA_TIMEOUT_MIN=${ILA_TIMEOUT_MIN:-3}

if [[ -z "$RUNNER_DIR" || ! -x "$RUNNER_DIR/run_one_case.sh" ]]; then
    echo "usage: $0 RUNNER_DIR [LTX_FILE]" >&2
    echo "RUNNER_DIR must contain executable run_one_case.sh" >&2
    exit 2
fi
if [[ ! -f "$RUNNER_DIR/case/meta_v3.json" ]]; then
    echo "missing case metadata: $RUNNER_DIR/case/meta_v3.json" >&2
    exit 2
fi
if ! grep -Eq '"op"[[:space:]]*:[[:space:]]*"[^"]*mul_scalar' \
        "$RUNNER_DIR/case/meta_v3.json"; then
    echo "the selected case is not mul_scalar:" >&2
    grep -E '"op"|"dtype"|"out_bank"|"out_words"' \
        "$RUNNER_DIR/case/meta_v3.json" >&2 || true
    exit 2
fi
if [[ ! -f "$LTX_FILE" ]]; then
    echo "missing matching LTX: $LTX_FILE" >&2
    exit 2
fi

STAMP=$(date +%Y%m%d_%H%M%S)
OUT_DIR="$ROOT/out/xilinx_fpmul_${STAMP}"
mkdir -p "$OUT_DIR"

echo "===== CASE ====="
grep -E '"op"|"dtype"|"out_bank"|"out_words"|"store_byte_base"' \
    "$RUNNER_DIR/case/meta_v3.json" || true
echo "runner=$RUNNER_DIR"
echo "ltx=$LTX_FILE"
echo "out=$OUT_DIR"

set +e
VIVADO_BIN="$VIVADO_BIN" \
HW_SERVER_URL="$HW_SERVER_URL" \
LTX_FILE="$LTX_FILE" \
RUNNER_DIR="$RUNNER_DIR" \
XDMA_TOOLS_DIR="$XDMA_TOOLS_DIR" \
AIACC_RUNNER_ARGS='--csr-settle-s 0.1' \
ILA_TIMEOUT_MIN="$ILA_TIMEOUT_MIN" \
"$ROOT/run_ila_capture.sh" compute "$OUT_DIR"
capture_status=$?
set -e

CSV="$OUT_DIR/compute_capture.csv"
ANALYSIS="$OUT_DIR/analysis.txt"
TIMELINE="$OUT_DIR/compute_timeline.txt"

if [[ ! -f "$CSV" ]]; then
    echo "RESULT=FAIL capture_status=$capture_status reason=no_compute_capture" >&2
    echo "See $OUT_DIR/vivado_capture.log" >&2
    exit 3
fi

python3 "$ROOT/scripts/analyze_ila_csv.py" \
    --mode compute --timeline --timeline-count 80 "$CSV" | tee "$TIMELINE"

echo "===== XILINX FPMUL VERDICT ====="
if grep -q 'compute_CRU_did_not_issue_UR_read\|UR_read_happened_but_all_read_data_is_zero\|RtoVR_did_not_enable_both_FPMUL_operands\|FPMUL_input_valid_never_asserted\|FPMUL_valid_seen_but_an_operand_is_all_zero' "$ANALYSIS"; then
    echo "VERDICT=UPSTREAM_FAIL"
    echo "The Xilinx IP has not received two valid nonzero operands. Check UR/RtoVR/CRU first."
elif grep -q 'FPMUL_input_valid_seen_but_no_output_valid' "$ANALYSIS"; then
    echo "VERDICT=XILINX_FPMUL_VALID_FAIL"
    echo "The IP accepted valid input but produced no result valid. Check aresetn, clock, IP generation and latency."
elif grep -q 'FPMUL_output_valid_seen_but_result_is_all_zero' "$ANALYSIS"; then
    echo "VERDICT=XILINX_FPMUL_DATA_OR_PRECISION_FAIL"
    echo "The IP result window is valid but the wrapper result is zero. Check IP result data and FP16/FP32 control alignment."
elif grep -q 'FPMUL_result_exists_but_RtoVR_return_not_enabled\|RtoVR_return_enabled_but_UVR_WDATA0_is_all_zero\|UVR_WDATA0_exists_but_CRU_UR_write_not_enabled\|UR_write_enabled_when_UVR_WDATA0_is_zero\|UR_write_byte_enable_is_zero' "$ANALYSIS"; then
    echo "VERDICT=DOWNSTREAM_WRITEBACK_FAIL"
    echo "FPMUL produced data; check RtoVR return and UR writeback."
elif grep -q 'COMPUTE_PATH=PASS' "$ANALYSIS"; then
    echo "VERDICT=FPMUL_PATH_PASS"
    echo "The path from UR through Xilinx FPMUL back to UR is active. Check STB bank/address if HBM still fails."
else
    echo "VERDICT=INCONCLUSIVE"
    echo "Inspect the timeline and analysis manually."
fi

echo "analysis=$ANALYSIS"
echo "timeline=$TIMELINE"
echo "runner_log=$OUT_DIR/runner.log"
echo "vivado_log=$OUT_DIR/vivado_capture.log"
echo "capture_status=$capture_status"

