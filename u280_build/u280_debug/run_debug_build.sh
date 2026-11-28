#!/bin/bash
# run_debug_build.sh — 可迁移 U280 稀疏 RtoVR + VIN/VOUT 调试构建
#
# 用法:
#   ./run_debug_build.sh preflight # 只检查源码、稀疏矩阵、IQ68-70 和探针
#   ./run_debug_build.sh copy      # 拷贝综合 DCP 到本地（需 bupt 已开放 synth_8smc 读权限）
#   ./run_debug_build.sh copyproj  # 拷贝工程副本（排除旧 impl_1，~950M；insert/impl 需要）
#   ./run_debug_build.sh resolve   # 探针解析演练（快，验证 probe_spec.tcl 全中）
#   ./run_debug_build.sh insert    # 工程上下文内插 ILA（需先 copyproj）
#   ./run_debug_build.sh impl      # 实现（数小时）-> bit + ltx
#   ./run_debug_build.sh all       # resolve 通过后的一把梭
#
# 环境变量:
#   U280_SRC_DCP    覆盖综合 DCP 来源（默认 build/synth_8smc 下的 top.dcp）
#   U280_ILA_DEPTH  ILA 深度（默认 4096，可选 8192）
#   VIVADO_JOBS     实现并行度（默认 8）
#   VIVADO_BIN      Vivado 路径（默认 bupt 机器上的 2023.2）
#   U280_REHEARSE=1 演练模式（pre_ctrlfix 自包含 DCP，不开工程；仅调试脚本用）

set -euo pipefail
SCRIPT_PATH=$(readlink -f "${BASH_SOURCE[0]}")
WORK=${U280_DEBUG_WORK:-$(cd "$(dirname "$SCRIPT_PATH")" && pwd)}
SCRIPTS=$WORK/scripts
BUILD=$WORK/build
LOGS=$WORK/logs
VIVADO=${VIVADO_BIN:-vivado}
WORK_ROOT=${U280_WORK_ROOT:-$(cd "$WORK/../aiacc_u280_work" && pwd)}
SRC_DCP=${U280_SRC_DCP:-$WORK_ROOT/build/synth_8smc/aiacc_u280.runs/synth_1/top.dcp}
SRC_PROJ=$WORK_ROOT/build/synth_8smc/
DST_PROJ=$BUILD/project_synth_8smc/

mkdir -p "$BUILD/synth_orig" "$LOGS"

stage=${1:-help}
case "$stage" in
  preflight)
    python3 "$SCRIPTS/verify_sources.py"
    ;;

  copy)
    echo "[copy] $SRC_DCP -> $BUILD/synth_orig/top.dcp"
    rsync -a --progress "$SRC_DCP" "$BUILD/synth_orig/top.dcp"
    echo "[copy] done"
    ;;

  copyproj)
    echo "[copyproj] $SRC_PROJ (排除 impl_1) -> $DST_PROJ"
    mkdir -p "$DST_PROJ"
    rsync -a --exclude 'aiacc_u280.runs/impl_1/' "$SRC_PROJ" "$DST_PROJ"
    echo "[copyproj] done: $(du -sh "$DST_PROJ" | cut -f1)"
    ;;

  synth)
    mkdir -p "$BUILD/synth_orig" "$LOGS"
    "$VIVADO" -mode batch -nojournal -notrace \
        -source "$SCRIPTS/resynth_top.tcl" 2>&1 | tee "$LOGS/synth.log"
    rc=${PIPESTATUS[0]}
    if [[ $rc -eq 0 ]]; then
      rsync -a "$DST_PROJ/aiacc_u280.runs/synth_1/top.dcp" "$BUILD/synth_orig/top.dcp"
    fi
    echo "[synth] exit=$rc"
    exit $rc
    ;;

  resolve)
    cd "$BUILD/synth_orig"
    "$VIVADO" -mode batch -nojournal -notrace \
        -source "$SCRIPTS/resolve_only.tcl" 2>&1 | tee "$LOGS/resolve.log"
    rc=${PIPESTATUS[0]}
    echo "[resolve] exit=$rc (0=全中, 2=有缺失; 详情 $LOGS/resolve.log)"
    exit $rc
    ;;

  insert)
    mkdir -p "$BUILD/synth_ila"; cd "$BUILD/synth_ila"
    "$VIVADO" -mode batch -nojournal -notrace \
        -source "$SCRIPTS/insert_ila.tcl" 2>&1 | tee "$LOGS/insert.log"
    echo "[insert] exit=${PIPESTATUS[0]} (看 DBG_INSERT_OK / $LOGS/insert.log)"
    ;;

  impl)
    mkdir -p "$BUILD/impl_ila"; cd "$BUILD/impl_ila"
    "$VIVADO" -mode batch -nojournal -notrace \
        -source "$SCRIPTS/implement_debug.tcl" 2>&1 | tee "$LOGS/impl.log"
    echo "[impl] exit=${PIPESTATUS[0]} (看 DBG_IMPL_OK / $LOGS/impl.log)"
    ;;

  all)
    "$0" preflight
    "$0" copyproj
    "$0" synth
    "$0" resolve
    "$0" insert
    "$0" impl
    ;;

  *)
    echo "usage: $0 preflight|copy|copyproj|synth|resolve|insert|impl|all" >&2
    exit 64
    ;;
esac
