# U280 mul_scalar compute ILA capture

This flow diagnoses SMC0 without changing functional RTL. The 66-probe image
must be programmed with its matching LTX before capture.

## Observed path

```text
CRU UR read (probe43..50)
  -> RtoVR FPMUL inputs (probe51..54)
  -> FPMUL valid/result (probe55..58)
  -> RtoVR UVR_WDATA0 return (probe59..60)
  -> CRU UR writeback (probe61..65)
```

The compute trigger is `probe43`, SMC0 CRU UR read-port 0 enable. LDB uses a
different URA port, so this event belongs to the compute stage rather than the
load stage.

## Run on the U280 server

```bash
cd /home/zwz/u280_debug_auto

VIVADO_BIN=/tools/Xilinx/Vivado/2021.2/bin/vivado \
HW_SERVER_URL=127.0.0.1:3121 \
LTX_FILE=/home/zwz/aiacc_u280_8smc_100mhz_debug_66p_20260825.ltx \
RUNNER_DIR=/home/zwz/aiacc_u280_case_pkg \
XDMA_TOOLS_DIR=/home/zwz/RTL_FPGA/Jianyuan-host_xdma/linux-kernel/tools \
AIACC_RUNNER_ARGS='--csr-settle-s 0.1' \
ILA_TIMEOUT_MIN=3 \
./run_ila_capture.sh compute
```

The runner may return failure because the final HBM output is still wrong.
That does not invalidate a completed ILA capture. Inspect the output directory:

```text
compute_capture.csv
compute_capture.ila
analysis.txt
runner.log
vivado_capture.log
```

## Interpretation

| First failing boundary | Meaning |
|---|---|
| no CRU UR read | compute IQ/CRU was not issued or gated off |
| UR read, all data zero | wrong UR bank/address or LDB did not populate compute UR |
| UR data nonzero, no RtoVR k3/k4 | RtoVR operand control is missing |
| RtoVR enabled, no FPMUL input valid | valid alignment/gating into FPMUL is wrong |
| FPMUL input valid, no output valid | FPMUL pipeline/IP did not complete |
| FPMUL result nonzero, no k35/UVR | RtoVR return selection is wrong |
| UVR data nonzero, no CRU UR write | UR write control is missing |
| UR write complete, HBM remains zero | compute path worked; inspect STB source bank/address |

If the capture times out with no `probe43` trigger, repeat once with `start`
mode to confirm the runner issued all three RDI stages, then inspect stage 1 IQ
loading and trigger logs.
