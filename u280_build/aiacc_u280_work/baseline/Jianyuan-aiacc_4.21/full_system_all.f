// AIACC design-only source list.
// Paths are relative to this file's directory.
// Nested lists use -F so their entries resolve relative to each .f file.

// 1. SMI infrastructure
-F smi/smi_rtl.f

// 2. SMC modules
-F smc/smc_rtl_f.f

// 3. Data engine, NoC, STB/LDB and SMC integration
-F data_engine/data_engine.f

// 4. Synthesizable integration top
data_engine/aiacc_top_f.v
