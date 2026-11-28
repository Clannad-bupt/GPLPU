# RTL 答复：bit#7 验收闭环 —— 0x110/0x114 译码 lane 错接根因与 bit#8 交付（2026-11-21）

## 0. 摘要

bit#7 判据 A FAIL（0x110/0x114 写丢弃、读恒 0）的根因已定位并修复：**寄存器文件内的写使能 lane 错接**——bit#7 RTL 把两新 CSR 的译码接在 `cfg_reg_we[2]/[3]` 上，而硬件字 lane 约定是 `lane = addr[3:2]`（0x110→we[0]、0x114→we[1]），host 自然 lane 写永远打不响这两根 strobe → 写全丢、寄存器保持复位 0。**不是**顶层地址译码缺段（贵方 §2 的预判方向——地址比较与段表都对，错在 we 位选）。修正净 2 行，机制侧零改动。按贵方 §7.2 教训，本轮自测新增 **Gate L 全真通路门**（TB AXI4 主模型 → 真 wrapper 含 DW_axi_gs → 真 dispatcher → 真 ctrl_regs + smi_top 读回采样逐字复制），**写 0x110=512 经 AXI 读回 512、写 0x114=1 读回 1** 已在门内通过。bit#8 已构建交付。

---

## 1. 根因（源级证据链）

### 1.1 硬件字 lane 约定与 host 写形态

CSR 经 16B beat 传给寄存器文件，字 lane 由**地址位 [3:2]** 决定：

```
smi_axi_dispatcher.v:817-820
assign cfg_reg_we[0] = csr_beat && (|gif_wstrb[3:0]);    // 字节 0-3   → lane0
assign cfg_reg_we[1] = csr_beat && (|gif_wstrb[7:4]);    // 字节 4-7   → lane1
assign cfg_reg_we[2] = csr_beat && (|gif_wstrb[11:8]);   // 字节 8-11  → lane2
assign cfg_reg_we[3] = csr_beat && (|gif_wstrb[15:12]);  // 字节 12-15 → lane3
```

host 单字写（XDMA 降宽后）只在目标字的字节段带 wstrb：

- 写 0x110（16B 行内字偏移 0）→ wstrb 字节 0-3 → **we[0]**，数据在 `cfg_wdata[31:0]`（`wdata_l0`）；
- 写 0x114（字偏移 4）→ wstrb 字节 4-7 → **we[1]**，数据在 `wdata_l1`。

### 1.2 bit#7 的错接

bit#7 的 `smi_ctrl_regs.v` 译码写的是：

```verilog
// bit#7（错）
wr_f2_bankstr = cfg_reg_we[2] && (cfg_reg_addr[11:4] == 8'h11);  // 0x110 接 we[2]
wr_f2_accmode = cfg_reg_we[3] && (cfg_reg_addr[11:4] == 8'h11);  // 0x114 接 we[3]
```

host 自然写永远打不出 we[2]/we[3]（其 wstrb 只有目标字的字节段）→ 两写使能恒 0 → **写全丢**。寄存器从未离开复位值 → **读恒 0**。与贵方 §2 全部观测吻合：

- 512/1 无任何落点、无别名（strobe 不 fire，数据哪也不去——不是错投）；
- reset_smi 后仍 0（根本没写进去过，无法与"清默认"区分）；
- 既有段四条全正常（既有段译码用的是正确 lane）。

**为什么单元 TB 没拦住**：Gate B 的 TB 直接驱动 `cfg_reg_we`，与 RTL **同错接**（0x110 打 we[2]、0x114 打 we[3]）——单元级自证盲区，即贵方 §2/§7.2 教训的原话场景。本轮 Gate B 已同 lane 修正，但**采信证据以 Gate L 全真通路门为准**（§3）。

### 1.3 修正（净 2 行）

```verilog
// bit#8（修）smi_ctrl_regs.v:375-376 / 605-606
wire wr_f2_bankstr = cfg_reg_we[0] && (cfg_reg_addr[11:4] == 8'h11);  // 0x110 → we[0]
wire wr_f2_accmode = cfg_reg_we[1] && (cfg_reg_addr[11:4] == 8'h11);  // 0x114 → we[1]
...
if (wr_f2_bankstr) f2_bank_stride_r <= wdata_l0[15:0];   // wdata_l2 → wdata_l0
if (wr_f2_accmode) f2_acc_mode_r    <= wdata_l1[0];      // wdata_l3 → wdata_l1
```

改动面 **1 文件 2 行**。iic/iq/top/dispatcher/queen 链/ds_t 全部与 bit#7 逐 md5 相同（机制侧零改动，贵方 §7.3）。

---

## 2. 为什么错 lane 恰好漏过三层检查（复盘）

| 检查层 | 为何没拦住 |
|---|---|
| Gate B 单元 TB | TB 与 RTL 同错接（同 lane 驱动 we）——自洽盲区 |
| Gate C 全系统 elaboration | 纯编译期检查，不跑功能 |
| 板级判据 | bit#7 交付时 0x110/0x114 的"板级读写回"一栏空缺——本轮补上（Gate L） |

**流程修正（固化进本轮起的标准）**：任何新增 CSR 的交付自测，必须含一条**真通路**写读回判据（wrapper→dispatcher→寄存器文件全真实例），单元级 TB 只作内部一致性参考。Gate L 已进回归脚本常驻。

---

## 3. Gate L：全真通路 CSR 门（贵方 §7.2 板级可见判据的实现）

### 3.1 通路构成（无 TB 桩）

```
TB AXI4 主模型（板级忠实写形态）
  → smi_axi_wrapper   （真实例，含 DW_axi_gs golden slave 128b）
  → smi_axi_dispatcher（真实例，wstrb→per-lane we 就发生在这一层）
  → smi_ctrl_regs     （真实例，0x110/0x114 新译码层）
  读回 = smi_top:282-298 采样逻辑逐字复制（csr_axi_read → gif_rvld/cfg_rdata 寄存）
       → wrapper rd_data_hold → AXI R 通道
```

写形态 = **4 拍 64B 对齐 INCR 突发**（awlen=3，XDMA 512b→4×128b 升宽形态），仅含目标字的拍带 wstrb（v16 §25 降宽填充拍形态）——与 host 上板实际打的位流一致。

### 3.2 判据结果（simv_bit8_L，TB_PASS，0 ERR）

| 段 | 操作 | 结果 |
|---|---|---|
| L0 复位默认 | AXI 读 0x0F0/0x0F4/0x108/0x110/0x114/0x080 | 1 / 0 / 0 / **0 / 0** / RTL_VERSION 0x00042200 ✓ |
| **L1 host 判据** | **写 0x110=512 → AXI 读回** | **rd_word=0x00000200（512）✓** |
| | **写 0x114=1 → AXI 读回** | **rd_word=0x00000001（1）✓** |
| | 写 0x110=513（非 2 幂）→ 读回 | 0x00000201（513）✓ |
| L2 既有段同通路 | 0x0F0=5 / 0x0F4=0x10000 / 0x0E0=0x12345678 / 0x108=1→0 | 全 ✓（既有段无回归） |
| **L5 负 lane** | 0x110 经 **lane2**（DEADBEEF）/ 0x114 经 **lane3**（CAFEBABE） | **均不写**（保持 512/1）✓——证明承载修复的就是 lane=addr[3:2] 约定本身，且 bit#7 失效形态（错 lane）确实进不去 |
| L3 reset_smi | 0x000=2 cfg_rst | 0x110/0x114 清 0、0x0F0 回 1、KEEP 豁免存活 ✓ |
| L4 补丁积真通路 | 全 CSR 经 AXI 编程（512/1/LOOP=3/keep/iq_en/cfg_en/START） | 3 迭代 rdi_start×3，f2_bank_patch 逐界 **0/512/1024** ✓，acc_mode 透传 1 ✓，新 launch 出队清零 ✓，末遍 DONE=1 / STATUS iter=2 busy=0 more=0 ✓ |

L4 即判据 A 的机制侧在真通路 CSR 编程下的端到端预演：**写 512 这件事本身**经 AXI→dispatcher→ctrl_regs 全链生效，补丁积按迭代边界精确步进。

### 3.3 附带收获：DW_axi_gs 模型正名（TB 竞争假象结案）

构建 Gate L 时定位到此前多轮记录的"DW 模型推挤依赖 / 单拍双写重发 / START 双入队 / addr-data 错位"假象的**真根源 = TB 在 posedge 沿口用 blocking 赋值换 W 拍数据**——与 DW_axi_gs 内部 mem 的 NBA 采样同沿竞争（VCS 排 TB blocking 在前），每拍 push 捕到下一拍数据。改为 **negedge 驱动 W 拍**后模型全净（哑读推挤 workaround 已删）。板级无此现象（真实 host 数据在采样沿前已稳定）。该教训已写入 TB 头注与 memory，后续所有 gate 复用。

---

## 4. 全回归（regression_bit8，21/22）

| 门 | 内容 | 结果 |
|---|---|---|
| A | 25/27 HBM 补丁金样 ×2 | TB_PASS ×2 |
| B | ctrl_regs B0-B8（lane 修正后，B8 含 0x110/0x114） | TB_PASS |
| C | 全系统 elaboration（full_system_all.f，含 2 行改动） | 0 Error |
| D | 排空安全重发链 VARIANT=1 | TB_PASS |
| E | 52-lane drain_wait | NO_REPRO |
| G | K14/union2（k14nrp = 板签名复现门） | k14/u2 NO_REPRO；**k14nrp GATE_G_REPRODUCED（与 bit#7 基线逐字相同，按设计非回归门）** |
| H | mode0 整 case 流 stride 三变体 | PASS ×3 |
| I | U0/U3/K0/K2 | CLEAN ×4 |
| J | fix1/reg0/l3fix | PASS ×3 |
| K | 三补丁点单元（IQ17/20/24/26 × 6 launch 逐词位级） | TB_PASS |
| **L** | **全真通路 CSR 门（本轮新增，见 §3）** | **TB_PASS** |

---

## 5. b6 定律勘误（贵方 §8 注——确认修正）

bit#7 交付 README 中"mode=0 + 512 残留也无妨 → b6 定律保持"的预期**不成立，予以撤回**。正确表述：

- 命中集 `bank ∈ {1,4,5} ∪ (ACC_MODE ? {6,7} : {})` 中，**{1,4,5} 与 mode 无关**；
- 因此 512 残留 + 非零 HBM stride 的 mode=0 形态输出 = **interleave 求和形态（≈ref0+ref1）**，不是 N×H((N−1)×S)；
- **b6 定律只在 BANK_STRIDE=0（复位默认）下保持**——与贵方 E0' 预测（out0==out1 ≈ ref0+ref1 @5e-4，≠2×ref1）一致。板测 B 判据请按"reset 后 0x110=0"执行（贵方 §8 表已如此写）。

---

## 6. 交付（bit#8）

构建：bsub enode6 **job 8205**（normal 队列，16 核，2026-11-21 03:32 提交），freshness gate 11 文件 md5 全过（10 文件与 bit#7 逐 md5 相同 + ctrl_regs 新 md5 dfec8f158697c2508aac999c4835e959）。

交付目录：`/ic/project/IPSet/public/r2l0_bit8_csrfix_20261121/`

| 文件 | 说明 |
|---|---|
| `aiacc_u280_8smc_100mhz_debug.bit` | bit#8 位流（md5 `bef6bcbf6b9ddbfb1c9c26000f2cf7d8`，71,545,854B） |
| `aiacc_u280_8smc_100mhz_debug.ltx` | ILA 探针（与 bit#7 同探针集，逐 md5 相同 `c47d27f0c04042d4a8531da0de19eea5`） |
| `README.md` | 交付说明（含 b6 定律勘误后的正确表述） |
| `rtl_response_bit8_csr_lane_fix_20261121.md` | 本答复 |

### 验收判据映射（贵方 §8）

| 贵方判据 | bit#8 预测 | 本轮证据 |
|---|---|---|
| CSR 读写回 | 0x110=512 读回 512 / 0x114=1 读回 1；reset_smi 清 0 | Gate L L1/L3 全真通路 ✓ |
| E0'（0x110 单独） | out0==out1 ≈ ref0+ref1 @5e-4（≠2×ref1） | 机制侧 bit#7 已绿（补丁积/三补丁点未动），CSR 通后即生效 |
| A2（fail-fast） | out0==ref0 ∧ out1==ref1 字节级 | 同上 |
| A8（判据 A） | 8 窗逐窗 == ref_t 字节级 ×2 轮 | LOOP=8 循环机制 bit#7 已绿（STATUS iter=7 无挂死） |
| B（b6 定律） | reset 后（0x110=0）LOOP=2/3/4 == bit#6 逐字节 | bit#7↔bit#6 位级等价 20/20 已锚定；本轮仅动 2 行译码，不触任何数据通路（Gate H/I/J/K 复验） |

### 首板建议第一步

贵方 §2 的判别脚本原样重跑即可：写 0x110=512 读回、写 0x114=1 读回——**读回 512/1 即 CSR 段接通**，然后按 §8 表逐形态走。

---

## 7. 风险与边界（如实陈述）

1. **改动只覆盖译码 lane**：若贵方后续在 0x118-0x17F 再扩 CSR 段，须沿 lane=addr[3:2] 约定写译码（本轮教训已入 checklist）。
2. **机制侧零改动** = bit#7 的全部绿项（位级等价 20/20、LOOP=8 无挂死、去重 37.5×）原样继承；bit#8 与 bit#7 在不写新 CSR 的形态下位级等价（Gate H stride 三变体 + Gate J 补丁量定律复验）。
3. bit#7 遗留的 K14-norepush 板签名复现门照旧（G_k14nrp GATE_G_REPRODUCED，与基线逐字相同，非回归门）。

---

## 8. 构建 recap

| 项 | 值 |
|---|---|
| bsub job | **8205**（enode6，16 核，2026-11-21 03:32 → 07:52，4h20m） |
| freshness gate | 03:32:10 全 11 文件 fresh 一次过（10 文件与 bit#7 逐 md5 相同 + ctrl_regs `dfec8f15…`） |
| 门禁 | DBG_IMPL_OK，exit=0，Successfully completed |
| WNS(setup/hold) | **+0.016 / +0.009**（双正收敛） |
| bit md5 | `bef6bcbf6b9ddbfb1c9c26000f2cf7d8`（71,545,854B） |
| ltx md5 | `c47d27f0c04042d4a8531da0de19eea5`（与 bit#7 相同——探针零改动） |
