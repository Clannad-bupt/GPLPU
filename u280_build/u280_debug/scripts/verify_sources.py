#!/usr/bin/env python3
"""Fail fast if the portable VIN/VOUT build sources are inconsistent."""

from pathlib import Path
import sys
from typing import List


ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / "aiacc_u280_work"


def require(path: Path, snippets: List[str]) -> None:
    if not path.is_file():
        raise RuntimeError(f"missing file: {path}")
    text = path.read_text(encoding="utf-8")
    for snippet in snippets:
        if snippet not in text:
            raise RuntimeError(f"{path}: missing expected text: {snippet}")


def main() -> int:
    require(
        WORK / "src/SMC/RtoVR/RtoVR.v",
        [
            "OUT_FROM_IN_EN_3  = 64'h0000000000001FDB",
            "OUT_FROM_IN_EN_4  = 64'h0000000000001FDB",
            "OUT_FROM_IN_EN_14 = 64'h00000003C0000000",
            "OUT_FROM_IN_EN_15 = 64'h00000003C0000000",
            "OUT_FROM_IN_EN_16 = 64'h00000000000007FF",
            "OUT_FROM_IN_EN_35 = 64'h0000000030002000",
            "dbg_rtovr_input11",
            "dbg_rtovr_outreg35",
        ],
    )
    require(
        WORK / "src/SMI/smi_ctrl_regs.v",
        [
            "PARAM_RTL_VERSION = 32'h0004_2200",
            "128'h0000_0000_3000_0077_FFFF_FFFF_FFFF_FFFF",
        ],
    )
    require(
        WORK / "src/SMI/smi_top.v",
        [
            "for (bridge_idx = 68; bridge_idx <= 70;",
            "iq_inst_vld[68] ? iq_inst[68][`CRU_VIN_W-1:0]",
            "iq_inst_vld[69] ? iq_inst[69][`CRU_VIN_W-1:0]",
            "iq_inst_vld[70] ? iq_inst[70][`CRU_VOUT_W-1:0]",
            "dbg_smi_iq_inst_vld_68_70",
            "dbg_smi_rdi_start",
        ],
    )
    require(
        WORK / "src/SMC/SMC_ALL.sv",
        [
            "dbg_fp16mul_d0",
            "dbg_fp16mul_s0",
            "dbg_fp16mul_s4567",
            "dbg_addtree8to1_d",
            "dbg_cru_fp16mul",
            "dbg_cru_fp16mul_s0123",
            "dbg_cru_addtree8to1",
            "dbg_ldb_ur_wdata",
            "dbg_shiftdn_s",
            "dbg_shiftup_d",
            "dbg_uvr_wdata0",
            "dbg_stb_awvalid",
            "dbg_stb_awaddr",
            "dbg_stb_wdata",
            "dbg_vout0_d",
            "dbg_fp16mul_s1",
            "dbg_fp16mul_s2",
            "dbg_fp16mul_s3",
        ],
    )
    require(
        WORK / "src/SMC/user_register/user_register.v",
        [
            "dbg_bank3_dina",
            "dbg_bank3_addra",
            "dbg_bank7_dina",
            "dbg_bank7_addra",
            "dbg_bank7_ena",
            "dbg_ur_rdata_1",
        ],
    )
    require(
        WORK / "src/SMC/fpadd/fp_adder_rtl.v",
        ["dbg_fpadd_d"],
    )
    require(
        WORK / "scripts/synth_project.tcl",
        ["USE_RTOVR_SPARSE_MASK"],
    )
    require(
        ROOT / "u280_debug/scripts/probe_spec.tcl",
        [
            # v13 (2026-11-05): SMC 侧探针按用户号令全删（SMC 已验证通过），
            # 清单收敛为 18 组/420bit。此处锚定 v13 实际组名。
            "g_rdi_start",
            "g_smi_gif_wr",
            "g_smi_sid_beat",
            "g_smi_addr_clr",
            "g_smi_lane_dyn",
            "g_iq27_wri",
            "g_iq27_refill",
            "g_iq27_fetch",
            "g_q27_memcnt",
            "g_smi_q27_issue",
            "g_done_bitmap_27_24",
            "g_glue_busy",
            "g_start_cnt",
            "g_smi_cru_ldbaxi_v",
            "g_smi_cru_stbaxi_v",
            "g_smi_iq_vld27",
            "g_smi_iq_vld25",
            "g_smi_cfg_rst_ext",
        ],
    )
    if not (WORK / "build/synth_8smc/aiacc_u280.xpr").is_file():
        raise RuntimeError("portable Vivado project is missing")
    xpr = (WORK / "build/synth_8smc/aiacc_u280.xpr").read_text(encoding="utf-8")
    if 'AutoIncrementalCheckpoint="true"' in xpr or "imports/synth_1/top.dcp" in xpr:
        raise RuntimeError("project still references the stale incremental top.dcp")
    stale_dcp = WORK / "build/synth_8smc/aiacc_u280.srcs/utils_1/imports/synth_1/top.dcp"
    if stale_dcp.exists():
        raise RuntimeError(f"stale incremental checkpoint present: {stale_dcp}")
    print("SOURCE_PREFLIGHT_OK: sparse RtoVR, IQ68-70, probes, and project found")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except RuntimeError as exc:
        print(f"SOURCE_PREFLIGHT_ERROR: {exc}", file=sys.stderr)
        raise SystemExit(2)
