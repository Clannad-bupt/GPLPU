// Paths are relative to this file's directory (data_engine/).
+incdir+./stb_ldb/stb
+incdir+./noc/rtl/include

SMC_ALL.sv
noc/rtl/nds_sync_fifo_afe.v
noc/rtl/atcbmc300.v
noc/rtl/atcbmc300_us_write_addr_ctrl.v
noc/rtl/atcbmc300_us_wdata_ctrl.v
noc/rtl/atcbmc300_us_resp_ctrl.v
noc/rtl/atcbmc300_us_read_addr_ctrl.v
noc/rtl/atcbmc300_us_axi.v
noc/rtl/atcbmc300_internal_slave.v
noc/rtl/atcbmc300_ds_wdata_bresp_ctrl.v
noc/rtl/atcbmc300_ds_rdata_ctrl.v
noc/rtl/atcbmc300_ds_axi.v
noc/rtl/atcbmc300_ds_addr_ctrl.v

// ds
ds/rtl/reshape/ds_reshape_engine.v
ds/rtl/transpose/ds_transpose_engine.v
ds/rtl/top/ds_stream_router.v
ds/rtl/control/ds_inst_decoder.v
ds/rtl/control/ds_inst_manager.v
ds/rtl/top/data_shuffle.v
ds/rtl/transpose/ram_wrapper.v

// stb side
stb_ldb/stb/stb_top.v
stb_ldb/stb/stb_ur_axi_conv.v
stb_ldb/stb/DW_axi_gm_core.v
stb_ldb/stb/DW_axi_gm_bcm65.v
stb_ldb/stb/DW_axi_gm_bcm06.v
stb_ldb/stb/DW_axi_gm_bcm57.v
stb_ldb/stb/DW_axi_gm.v
stb_ldb/stb/DW_axi_gm-undef.v

// ldb side
stb_ldb/ldb/ldb_top.v
stb_ldb/ldb/ldb_ur_axi_conv.v
