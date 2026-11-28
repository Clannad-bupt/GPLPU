# CDC/复位审计: wrfix routed DCP (job 2918 产物)
open_checkpoint /home/weizhi.zhou/u280_build_20261017/u280_debug/build/impl_ila/top_routed_ila.dcp
report_cdc -details -file /home/weizhi.zhou/u280_build_20261017/cdc_audit_wrfix_cdc.rpt
report_methodology -file /home/weizhi.zhou/u280_build_20261017/cdc_audit_wrfix_methodology.rpt
report_control_sets -verbose -file /home/weizhi.zhou/u280_build_20261017/cdc_audit_wrfix_ctrlsets.rpt
puts "CDC_AUDIT_DONE"
exit
