#!/bin/bash
# tb_iq14_jumpend runner — bug#22 q14 unit repro / gatefix verification
# usage: run_tb.sh <base|fix> <feed0|feed1>
# md5 freshness gate: enode NFS may serve stale copies of freshly written files;
# poll until the on-disk md5 matches the dnode-side expectation before compiling.
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

TBDIR=/home/weizhi.zhou/u280_build_20261017/tb_iq14_jumpend
VARIANT=$1     # base | fix
FEED=$2        # feed0 | feed1

# expected md5 (captured on dnode at submit time, passed via env)
if [ "$VARIANT" = fix ]; then
    QUEEN=$TBDIR/queen/smi_iq_inst_queen__gatefix.v
else
    QUEEN=$TBDIR/queen/smi_iq_inst_queen.v
fi
TBFILE=$TBDIR/tb_smi_iq14_jumpend.v
EXP_Q=${EXP_MD5_QUEEN:?}
EXP_T=${EXP_MD5_TB:?}

for i in $(seq 1 60); do
    A=$(md5sum "$QUEEN" | awk '{print $1}')
    B=$(md5sum "$TBFILE" | awk '{print $1}')
    if [ "$A" = "$EXP_Q" ] && [ "$B" = "$EXP_T" ]; then
        echo "MD5_FRESH $VARIANT $A"
        break
    fi
    echo "md5 stale poll $i: queen=$A tb=$B (want $EXP_Q/$EXP_T), sleep 20"
    sleep 20
    if [ "$i" = 60 ]; then echo "MD5_GATE_FAIL"; exit 1; fi
done

FIXV=0; [ "$VARIANT" = fix ] && FIXV=1
FM=0;   [ "$FEED" = feed1 ] && FM=1

WORK=/tmp/tb_iq14_${VARIANT}_${FEED}
rm -rf $WORK && mkdir -p $WORK && cd $WORK

echo "=== vlogan ($VARIANT queen) ==="
vlogan -full64 -sverilog "$QUEEN" "$TBFILE" -l vlogan.log
echo "VLOGAN_OK"

echo "=== elab ==="
vcs -full64 tb_smi_iq14_jumpend -o simv -l elab.log >/dev/null
echo "ELAB_OK"

echo "=== sim FIX=$FIXV FEED_MODE=$FM ==="
./simv +FIX=$FIXV +FEED_MODE=$FM -l sim.log
echo "TB_DONE_${VARIANT}_${FEED}"
