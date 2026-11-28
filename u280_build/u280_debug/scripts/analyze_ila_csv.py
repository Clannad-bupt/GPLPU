#!/usr/bin/env python3
"""Summarize SMC0 LSU and mul_scalar compute activity from Vivado ILA data."""

import argparse
import csv
import io
import sys
import zipfile
from pathlib import Path


def parse_value(value):
    value = value.strip().lower().replace("0x", "")
    if not value or any(ch in value for ch in "xz"):
        return None
    try:
        return int(value, 16)
    except ValueError:
        return None


def find_column(fieldnames, suffix):
    matches = [name for name in fieldnames if name.endswith(suffix)]
    if len(matches) != 1:
        raise ValueError(
            "expected one column ending in {!r}, found {}: {}".format(
                suffix, len(matches), matches
            )
        )
    return matches[0]


def rising_edges(values):
    count = 0
    previous = 0
    for value in values:
        current = 1 if value else 0
        if current and not previous:
            count += 1
        previous = current
    return count


def parse_vivado_csv_text(text):
    """Return (fieldnames, sample rows) from a Vivado CSV payload."""
    raw_rows = list(csv.reader(io.StringIO(text)))
    header_index = None
    for index, row in enumerate(raw_rows):
        if row and row[0].lstrip("\ufeff").strip() == "Sample in Buffer":
            header_index = index
            break
    if header_index is None:
        return [], []

    fieldnames = [name.lstrip("\ufeff").strip() for name in raw_rows[header_index]]
    rows = []
    for raw in raw_rows[header_index + 1:]:
        if len(raw) < len(fieldnames):
            continue
        try:
            int(raw[0].strip(), 10)
        except ValueError:
            continue
        rows.append(dict(zip(fieldnames, raw)))
    return fieldnames, rows


def read_capture(path):
    """Read a CSV, a native .ila ZIP, or the sibling .ila as fallback."""
    path = Path(path)
    candidates = [path]
    sibling_ila = path.with_suffix(".ila")
    if sibling_ila != path and sibling_ila.is_file():
        candidates.append(sibling_ila)

    diagnostics = []
    for candidate in candidates:
        if not candidate.is_file():
            diagnostics.append("{}:missing".format(candidate))
            continue
        try:
            if zipfile.is_zipfile(str(candidate)):
                with zipfile.ZipFile(str(candidate), "r") as archive:
                    text = archive.read("waveform.csv").decode("utf-8-sig", errors="replace")
            else:
                text = candidate.read_text(encoding="utf-8-sig", errors="replace")
            fieldnames, rows = parse_vivado_csv_text(text)
            diagnostics.append(
                "{}:headers={},samples={}".format(candidate, len(fieldnames), len(rows))
            )
            if rows:
                return fieldnames, rows, candidate, diagnostics
        except Exception as error:
            diagnostics.append("{}:error={!r}".format(candidate, error))
    return [], [], None, diagnostics


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("csv_file")
    parser.add_argument(
        "--mode", choices=("load", "compute", "store", "start"), required=True
    )
    parser.add_argument(
        "--timeline",
        action="store_true",
        help="print a cycle-by-cycle compute-path window",
    )
    parser.add_argument(
        "--timeline-start",
        type=int,
        default=None,
        help="first CSV row to print; defaults to four rows before the first UR read",
    )
    parser.add_argument(
        "--timeline-count",
        type=int,
        default=24,
        help="number of timeline rows to print (default: 24)",
    )
    args = parser.parse_args()

    fieldnames, rows, capture_source, diagnostics = read_capture(args.csv_file)

    if not rows:
        print("capture_diagnostics={}".format(";".join(diagnostics)))
        print("RESULT=FAIL reason=no_sample_rows_in_csv_or_native_ila")
        return 2

    print("capture_source={}".format(capture_source))

    def col(suffix):
        return find_column(fieldnames, suffix)

    def values(suffix):
        name = col(suffix)
        return [parse_value(row[name]) for row in rows]

    def asserted(suffix):
        return sum(1 for value in values(suffix) if value not in (None, 0))

    def handshakes(valid_suffix, ready_suffix):
        valid = values(valid_suffix)
        ready = values(ready_suffix)
        return [
            index
            for index, (vld, rdy) in enumerate(zip(valid, ready))
            if vld == 1 and rdy == 1
        ]

    # Vivado CSV places sample/window/trigger metadata before debug ports and
    # preserves ILA probe port order. Using the port index avoids depending on
    # synthesis-generated net suffixes such as cru_ur_1 or v_lane_32[0]_177.
    trigger_column = col("TRIGGER")
    first_probe_column = fieldnames.index(trigger_column) + 1

    # Vivado exports one CSV column per LTX net group, not necessarily one per
    # ILA port. The FPMUL operands are four 32-bit net groups on one 128-bit
    # probe, cru_fpmul is split 1+7 bits, and bank_ena is eight scalar groups.
    probe_group_widths = {
        53: (32, 32, 32, 32),
        54: (32, 32, 32, 32),
        55: (1, 7),
        65: (1, 1, 1, 1, 1, 1, 1, 1),
    }

    def group_widths(index):
        return probe_group_widths.get(index, (None,))

    def probe_columns(index):
        group_offset = sum(len(group_widths(i)) for i in range(index))
        count = len(group_widths(index))
        begin = first_probe_column + group_offset
        end = begin + count
        if end > len(fieldnames):
            raise ValueError(
                "probe{} missing: columns {}..{}, total={}".format(
                    index, begin, end - 1, len(fieldnames)
                )
            )
        return fieldnames[begin:end]

    def probe_values(index):
        names = probe_columns(index)
        widths = group_widths(index)
        if len(names) == 1:
            return [parse_value(row[names[0]]) for row in rows]

        combined = []
        for row in rows:
            value = 0
            shift = 0
            valid = True
            for name, width in zip(names, widths):
                part = parse_value(row[name])
                if part is None:
                    valid = False
                    break
                value |= part << shift
                shift += width
            combined.append(value if valid else None)
        return combined

    def active_rows(signal_values):
        return [i for i, value in enumerate(signal_values) if value not in (None, 0)]

    def nonzero_on(data_values, indexes):
        return sum(data_values[i] not in (None, 0) for i in indexes)

    def unique_hex(signal_values, indexes=None, limit=16):
        if indexes is None:
            indexes = range(len(signal_values))
        values_seen = sorted(
            {signal_values[i] for i in indexes if signal_values[i] is not None}
        )
        rendered = ["0x{:x}".format(value) for value in values_seen[:limit]]
        if len(values_seen) > limit:
            rendered.append("...({} total)".format(len(values_seen)))
        return ",".join(rendered) or "none"

    trigger = values("TRIGGER")
    trigger_rows = [index for index, value in enumerate(trigger) if value == 1]
    changed_columns = 0
    for name in fieldnames[3:]:
        unique = {row[name] for row in rows}
        if len(unique) > 1:
            changed_columns += 1

    print("samples={}".format(len(rows)))
    print("trigger_rows={}".format(",".join(map(str, trigger_rows)) or "none"))
    print("changed_signal_columns={}".format(changed_columns))

    error_suffixes = (
        "err_ldb",
        "err_ldbaxi",
        "err_stbaxi",
        "ir_err",
    )
    for suffix in error_suffixes:
        signal_values = values(suffix)
        print(
            "{}: asserted_samples={} rising_edges={}".format(
                suffix, sum(value == 1 for value in signal_values), rising_edges(signal_values)
            )
        )

    done_suffixes = (
        "rdi_done_bus_1[24:24]",
        "rdi_done_bus_2[25:25]",
        "rdi_done_bus_3[26:26]",
        "rdi_done_bus_4[27:27]",
    )
    for suffix in done_suffixes:
        signal_values = values(suffix)
        print("{}: rising_edges={}".format(suffix, rising_edges(signal_values)))

    ar_hs = handshakes("ds2_arvalid", "ds2_arready")
    r_hs = handshakes("ds2_rvalid", "ds2_rready")
    aw_hs = handshakes("ds2_awvalid", "ds2_awready")
    w_hs = handshakes("ds2_wvalid", "ds2_wready")
    b_hs = handshakes("ds2_bvalid", "ds2_bready")

    araddr = values("bmc_ds2_araddr[31:0]")
    arlen = values("ds2_arlen[7:0]")
    arsize = values("ds2_arsize[2:0]")
    rdata = values("ds2_rdata[127:0]")
    rresp = values("ds2_rresp[1:0]")
    rlast = values("ds2_rlast")

    awaddr = values("bmc_ds2_awaddr[31:0]")
    awlen = values("ds2_awlen[7:0]")
    awsize = values("ds2_awsize[2:0]")
    wdata = values("ds2_wdata[127:0]")
    wstrb = values("ds2_wstrb[15:0]")
    wlast = values("ds2_wlast")
    bresp = values("ds2_bresp[1:0]")

    requested_read_beats = sum((arlen[i] or 0) + 1 for i in ar_hs)
    requested_write_beats = sum((awlen[i] or 0) + 1 for i in aw_hs)
    print(
        "read_axi: ar_hs={} requested_beats={} r_hs={} rlast_hs={} "
        "nonzero_rdata={} bad_rresp={}".format(
            len(ar_hs),
            requested_read_beats,
            len(r_hs),
            sum(rlast[i] == 1 for i in r_hs),
            sum(rdata[i] not in (None, 0) for i in r_hs),
            sum(rresp[i] not in (None, 0) for i in r_hs),
        )
    )
    print(
        "read_addresses={}".format(
            ",".join("0x{:08x}".format(araddr[i]) for i in ar_hs if araddr[i] is not None)
            or "none"
        )
    )
    print(
        "read_sizes={}".format(
            ",".join(map(str, sorted({arsize[i] for i in ar_hs if arsize[i] is not None})))
            or "none"
        )
    )

    print(
        "write_axi: aw_hs={} requested_beats={} w_hs={} wlast_hs={} b_hs={} "
        "nonzero_wdata={} zero_wstrb={} bad_bresp={}".format(
            len(aw_hs),
            requested_write_beats,
            len(w_hs),
            sum(wlast[i] == 1 for i in w_hs),
            len(b_hs),
            sum(wdata[i] not in (None, 0) for i in w_hs),
            sum(wstrb[i] == 0 for i in w_hs),
            sum(bresp[i] not in (None, 0) for i in b_hs),
        )
    )
    print(
        "write_addresses={}".format(
            ",".join("0x{:08x}".format(awaddr[i]) for i in aw_hs if awaddr[i] is not None)
            or "none"
        )
    )
    print(
        "write_sizes={}".format(
            ",".join(map(str, sorted({awsize[i] for i in aw_hs if awsize[i] is not None})))
            or "none"
        )
    )

    reasons = []
    if changed_columns == 0:
        reasons.append("capture_contains_only_static_idle_levels")

    if args.mode == "load":
        if asserted("err_ldb"):
            reasons.append("IQ26_LDB_error")
        if asserted("err_ldbaxi"):
            reasons.append("IQ27_LDBAXI_error")
        if not ar_hs:
            reasons.append("no_read_address_handshake")
        elif not r_hs:
            reasons.append("read_address_accepted_but_no_read_data")
        elif any(rresp[i] not in (None, 0) for i in r_hs):
            reasons.append("read_response_error")
        elif not any(rdata[i] not in (None, 0) for i in r_hs):
            reasons.append("all_captured_read_data_is_zero")
        elif not any(rlast[i] == 1 for i in r_hs):
            reasons.append("no_read_last_seen")
    elif args.mode == "store":
        if asserted("err_stbaxi"):
            reasons.append("IQ25_STBAXI_error")
        if not aw_hs:
            reasons.append("no_write_address_handshake")
        elif not w_hs:
            reasons.append("write_address_accepted_but_no_write_data")
        elif not any(wdata[i] not in (None, 0) for i in w_hs):
            reasons.append("all_captured_write_data_is_zero")
        elif any(wstrb[i] == 0 for i in w_hs):
            reasons.append("zero_write_strobe_seen")
        elif not b_hs:
            reasons.append("write_data_accepted_but_no_write_response")
        elif any(bresp[i] not in (None, 0) for i in b_hs):
            reasons.append("write_response_error")
    elif args.mode == "compute":
        # probe43..65 are fixed by probe_spec.tcl/probe_map.txt for the 66-probe
        # debug image. All observations below refer to SMC0.
        ur_re0 = probe_values(43)
        ur_rbank0 = probe_values(44)
        ur_raddr0 = probe_values(45)
        ur_re1 = probe_values(46)
        ur_rbank1 = probe_values(47)
        ur_raddr1 = probe_values(48)
        ur_rdata0 = probe_values(49)
        ur_rdata1 = probe_values(50)
        rtovr_k3 = probe_values(51)
        rtovr_k4 = probe_values(52)
        fpmul_s0 = probe_values(53)
        fpmul_s1 = probe_values(54)
        cru_fpmul = probe_values(55)
        inst_valid = probe_values(56)
        fpmul_vout = probe_values(57)
        fpmul_result = probe_values(58)
        rtovr_k35 = probe_values(59)
        uvr_wdata0 = probe_values(60)
        ur_we0 = probe_values(61)
        ur_wbank0 = probe_values(62)
        ur_waddr0 = probe_values(63)
        ur_wbe0 = probe_values(64)
        ur_bank_ena = probe_values(65)

        re0_rows = active_rows(ur_re0)
        re1_rows = active_rows(ur_re1)
        k3_rows = [i for i, value in enumerate(rtovr_k3) if value and value & 1]
        k4_rows = [i for i, value in enumerate(rtovr_k4) if value and value & 1]
        inst_rows = active_rows(inst_valid)
        vout_rows = active_rows(fpmul_vout)
        k35_rows = [i for i, value in enumerate(rtovr_k35) if value and value & 1]
        we_rows = active_rows(ur_we0)

        print("compute_probe_columns:")
        for index in range(43, 66):
            print(
                "  probe{}={}".format(index, " + ".join(probe_columns(index)))
            )
        print(
            "ur_read0: active_samples={} edges={} banks={} addrs={} "
            "rdata_nonzero_samples={}".format(
                len(re0_rows), rising_edges(ur_re0), unique_hex(ur_rbank0, re0_rows),
                unique_hex(ur_raddr0, re0_rows),
                sum(value not in (None, 0) for value in ur_rdata0),
            )
        )
        print(
            "ur_read1: active_samples={} edges={} banks={} addrs={} "
            "rdata_nonzero_samples={}".format(
                len(re1_rows), rising_edges(ur_re1), unique_hex(ur_rbank1, re1_rows),
                unique_hex(ur_raddr1, re1_rows),
                sum(value not in (None, 0) for value in ur_rdata1),
            )
        )
        print(
            "rtovr_inputs: k3_valid_samples={} k3_words={} k4_valid_samples={} "
            "k4_words={}".format(
                len(k3_rows), unique_hex(rtovr_k3), len(k4_rows), unique_hex(rtovr_k4)
            )
        )
        print(
            "fpmul_input: valid_samples={} edges={} cru={} s0_nonzero={} "
            "s1_nonzero={}".format(
                len(inst_rows), rising_edges(inst_valid), unique_hex(cru_fpmul, inst_rows),
                nonzero_on(fpmul_s0, inst_rows), nonzero_on(fpmul_s1, inst_rows),
            )
        )
        print(
            "fpmul_output: valid_samples={} edges={} result_nonzero={}".format(
                len(vout_rows), rising_edges(fpmul_vout),
                nonzero_on(fpmul_result, vout_rows),
            )
        )
        print(
            "rtovr_return: k35_valid_samples={} k35_words={} "
            "uvr_nonzero_samples={}".format(
                len(k35_rows), unique_hex(rtovr_k35),
                sum(value not in (None, 0) for value in uvr_wdata0),
            )
        )
        print(
            "ur_write0: active_samples={} edges={} banks={} addrs={} wbe={} "
            "uvr_nonzero_on_write={} bank_ena={}".format(
                len(we_rows), rising_edges(ur_we0), unique_hex(ur_wbank0, we_rows),
                unique_hex(ur_waddr0, we_rows), unique_hex(ur_wbe0, we_rows),
                nonzero_on(uvr_wdata0, we_rows), unique_hex(ur_bank_ena, we_rows),
            )
        )

        # Global nonzero counts can be misleading when a held UR value appears
        # outside the valid compute window. Report same-cycle correlations and,
        # optionally, a compact timeline around the first UR read.
        print(
            "compute_alignment: rdata0_nonzero_on_re0={} "
            "rdata1_nonzero_on_re1={} rdata0_nonzero_on_k3={} "
            "rdata1_nonzero_on_k4={} rdata0_nonzero_on_fpmul_valid={} "
            "rdata1_nonzero_on_fpmul_valid={}".format(
                nonzero_on(ur_rdata0, re0_rows),
                nonzero_on(ur_rdata1, re1_rows),
                nonzero_on(ur_rdata0, k3_rows),
                nonzero_on(ur_rdata1, k4_rows),
                nonzero_on(ur_rdata0, inst_rows),
                nonzero_on(ur_rdata1, inst_rows),
            )
        )

        if args.timeline:
            event_rows = sorted(set(re0_rows + re1_rows + k3_rows + k4_rows + inst_rows))
            default_start = max(0, (event_rows[0] if event_rows else 0) - 4)
            start = default_start if args.timeline_start is None else args.timeline_start
            start = max(0, min(start, len(rows)))
            stop = min(len(rows), start + max(0, args.timeline_count))

            def bit(value):
                return "x" if value is None else str(1 if value else 0)

            def hx(value, width):
                return "x" if value is None else ("{:0{}x}".format(value, width))

            def nz(value):
                return "x" if value is None else str(1 if value else 0)

            sample_column = fieldnames[0]
            print("compute_timeline: rows={}..{}".format(start, max(start, stop - 1)))
            print(
                "row sample trg | re0 b0 a0 r0nz r0lo32 | re1 b1 a1 r1nz r1lo32 | "
                "k3 k4 fv s0nz s0lo32 s1nz s1lo32 | vo outnz outlo32 | "
                "k35 uvnz uvlo32 | we wb wa be ben"
            )
            for i in range(start, stop):
                print(
                    "{row:4d} {sample:>6s} {trg} | "
                    "{re0} {b0} {a0} {r0nz} {r0lo} | "
                    "{re1} {b1} {a1} {r1nz} {r1lo} | "
                    "{k3} {k4} {fv} {s0nz} {s0lo} {s1nz} {s1lo} | "
                    "{vo} {outnz} {outlo} | {k35} {uvnz} {uvlo} | "
                    "{we} {wb} {wa} {be} {ben}".format(
                        row=i,
                        sample=rows[i][sample_column].strip(),
                        trg=bit(trigger[i]),
                        re0=bit(ur_re0[i]), b0=hx(ur_rbank0[i], 1),
                        a0=hx(ur_raddr0[i], 2), r0nz=nz(ur_rdata0[i]),
                        r0lo=hx(None if ur_rdata0[i] is None else ur_rdata0[i] & 0xffffffff, 8),
                        re1=bit(ur_re1[i]), b1=hx(ur_rbank1[i], 1),
                        a1=hx(ur_raddr1[i], 2), r1nz=nz(ur_rdata1[i]),
                        r1lo=hx(None if ur_rdata1[i] is None else ur_rdata1[i] & 0xffffffff, 8),
                        k3=hx(rtovr_k3[i], 2), k4=hx(rtovr_k4[i], 2),
                        fv=bit(inst_valid[i]), s0nz=nz(fpmul_s0[i]),
                        s0lo=hx(None if fpmul_s0[i] is None else fpmul_s0[i] & 0xffffffff, 8),
                        s1nz=nz(fpmul_s1[i]),
                        s1lo=hx(None if fpmul_s1[i] is None else fpmul_s1[i] & 0xffffffff, 8),
                        vo=bit(fpmul_vout[i]), outnz=nz(fpmul_result[i]),
                        outlo=hx(None if fpmul_result[i] is None else fpmul_result[i] & 0xffffffff, 8),
                        k35=hx(rtovr_k35[i], 2), uvnz=nz(uvr_wdata0[i]),
                        uvlo=hx(None if uvr_wdata0[i] is None else uvr_wdata0[i] & 0xffffffff, 8),
                        we=bit(ur_we0[i]), wb=hx(ur_wbank0[i], 1),
                        wa=hx(ur_waddr0[i], 2), be=hx(ur_wbe0[i], 4),
                        ben=hx(ur_bank_ena[i], 2),
                    )
                )

        if not re0_rows and not re1_rows:
            reasons.append("compute_CRU_did_not_issue_UR_read")
        elif not any(value not in (None, 0) for value in ur_rdata0 + ur_rdata1):
            reasons.append("UR_read_happened_but_all_read_data_is_zero")
        elif not k3_rows or not k4_rows:
            reasons.append("RtoVR_did_not_enable_both_FPMUL_operands")
        elif not inst_rows:
            reasons.append("FPMUL_input_valid_never_asserted")
        elif not nonzero_on(fpmul_s0, inst_rows) or not nonzero_on(fpmul_s1, inst_rows):
            reasons.append("FPMUL_valid_seen_but_an_operand_is_all_zero")
        elif not vout_rows:
            reasons.append("FPMUL_input_valid_seen_but_no_output_valid")
        elif not nonzero_on(fpmul_result, vout_rows):
            reasons.append("FPMUL_output_valid_seen_but_result_is_all_zero")
        elif not k35_rows:
            reasons.append("FPMUL_result_exists_but_RtoVR_return_not_enabled")
        elif not any(value not in (None, 0) for value in uvr_wdata0):
            reasons.append("RtoVR_return_enabled_but_UVR_WDATA0_is_all_zero")
        elif not we_rows:
            reasons.append("UVR_WDATA0_exists_but_CRU_UR_write_not_enabled")
        elif not nonzero_on(uvr_wdata0, we_rows):
            reasons.append("UR_write_enabled_when_UVR_WDATA0_is_zero")
        elif not any((value or 0) != 0 for value in ur_wbe0 if value is not None):
            reasons.append("UR_write_byte_enable_is_zero")
        else:
            print(
                "COMPUTE_PATH=PASS boundary=UR_read_to_FPMUL_to_RtoVR_to_UR_write"
            )

    if reasons:
        print("RESULT=REVIEW reasons={}".format(",".join(reasons)))
    else:
        if args.mode == "compute":
            print("RESULT=CAPTURE_OK reason=mul_scalar_compute_path_activity_is_complete")
        else:
            print("RESULT=CAPTURE_OK reason=axi_activity_seen_without_obvious_protocol_error")
    return 0


if __name__ == "__main__":
    sys.exit(main())
