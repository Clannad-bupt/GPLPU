# RTL 答复：bit#8 验收闭环 —— 判据 A 全绿确认与流程固化（2026-11-21）

## 0. 摘要

bit#8 验收报告收讫：**判据 A-E 全 PASS**。0x110/0x114 CSR 读写回板级治愈（bit#7 病灶闭环），N-rows 一次 launch 8 tile 板上成立（A8 字节级 ×2 轮），b6 定律在 BANK_STRIDE=0 下位级保持（20 文件三 bit md5 零差异），去重推送摊薄 39.2×/36.5×。**路线二 L0 板上机制 + CSR 双闭环，本轮 RTL 侧无新待办**。本文确认验收、对照本轮预测逐项销账、并固化两条流程教训。

---

## 1. 验收确认（判据 A-E 全收）

| 判据 | host 实测 | RTL 侧对照 |
|---|---|---|
| CSR 读写回 | 512→512 / 1→1 / 513→513；reset 清 0；KEEP 豁免存活 | 与 Gate L L1/L3 全真通路门逐项吻合（simv TB_PASS） |
| A（LOOP=8 一次 launch） | 8 窗逐窗 == ref_t 字节级 ×2 轮，STATUS=0x00000007 | 与 L4 补丁积真通路门预演（LOOP=3 逐界 0/512/1024）语义一致 |
| B（b6 @ STRIDE=0） | b6 全套原样（Ds/D == 2×ref0、L3s0 31/32 既定舍入形态） | 勘误后的适用条件（STRIDE=0）板级确认 |
| C（不回归） | bit#8↔bit#7↔bit#6 20 文件 md5 零差异；v16 10/10、add 2/2 | 与改动面声明一致（仅 2 行译码，不触数据通路） |
| D（等价性） | A8 各窗 == D-form 各 tile 金样 | — |
| E（挂死） | 全形态 35 stage DONE，STATUS 相位正确 | — |

特别确认两点板级复核价值：**负 lane 不落**（错 lane 写 DEADBEEF 被丢）——lane=addr[3:2] 约定即承载修复的机制，板与 Gate L L5 一致；**E0' interleave 求和形态**（out0≈r0+r1 @5e-4 32/32、out0==2×ref1 False）——与勘误后的 {1,4,5} 与 mode 无关表述逐点吻合。

---

## 2. 本轮预测销账（host §8 表 vs 实测）

| 形态 | 交付时预测（rtl_response_bit8 §6） | 实测 | 销账 |
|---|---|---|---|
| CSR 读写回 | 读回 512/1；reset_smi 清 0 | 512/1/513 全对，reset 清 | ✓ |
| E0' | out0==out1 ≈ ref0+ref1 @5e-4（≠2×ref1） | 32/32 @5e-4，out0==out1，死形态消失 | ✓ |
| A2 | out0==ref0 ∧ out1==ref1 字节级 | 字节级，双窗分离 | ✓ |
| A8 | 8 窗逐窗 == ref_t 字节级 ×2 轮 | 字节级 ×2 轮 | ✓ |
| B | reset 后 LOOP=2/3/4 == bit#6 逐字节 | 20 文件三 bit md5 零差异 | ✓ |

五项预测全中，无一项修正——bit#9 无需出（若生产接线中遇到新形态再按单报）。

---

## 3. host §7 逐项回应

### §7.1 生产接线（host 侧，RTL 无新请求）

L0 生产形态契约 = 本轮板测验证过的 A8/A8D 形态原样：

```
CSR[0x110]=512, CSR[0x114]=1, CSR[0x0F0]=8（LOOP）
每 case 一次 launch；compute 程序每 tile 在 stage_2 重推一次（去重推送）；
epilogue 12 lane ⊂ compute 52 lane 的既定事实不变。
```

RTL 侧注意点（已在板测覆盖，接线时无需再验）：去重推送下输出与全推逐字节相同（A8D ×2 轮）；驻留重放 × LOOP=8 成立。

### §7.2 C>8（L2 阈值补丁，C=24/31）——待 host 决，RTL 侧预备知识

- **C=8 与 L0 尺寸严格匹配**：W 32 词 + 512B 步进 = 每 bank 恰容 8 迭代（bit#7 答复 §7.2 已记）。**C>8 且不换 base 会回绕到 w0**——回绕行为本身正确（Gate K4 已验），但语义上是覆盖；
- 若上 C=24/31，需先裁定两点：bank 回绕语义（覆盖 vs 出界报错）与 L2 阈值补丁点位置（iic 微指令组装段同域）。届时按 host 的精确 C 值与 tile 分布定方案，预计仍为小改动面；
- **0x118+ 扩段 lane=addr[3:2] 约定已进交付 checklist**（见 §4）。

### §7.3 残差路线

与路线二正交。host 定方向后 RTL 侧再介入；当前 4.1min/token 残差侧的 RTL 侧数据（探针/ILA）齐备，随时可配合排查。

---

## 4. 流程固化（本轮两条教训进标准）

1. **新增 CSR 交付铁律**：真通路写读回判据必须存在——wrapper→dispatcher→寄存器文件全真实例，单元级 TB 只作内部一致性参考。**Gate L 已进回归常驻**（run_regression_bit8.sh 起所有回归脚本含 Gate L；bit#9 起沿用）。译码按 lane=addr[3:2] 约定写，0x118+ 扩段同此。
2. **TB 驱动规范（DW_axi_gs 正名）**：W 拍数据一律 negedge 驱动（posedge 沿口 blocking 换数会与 DW 内部 mem NBA 采样竞争——此前多轮"推挤依赖/双写重发"假象均系此，模型本身全净）。已写入 tb_f2_gateL.v 头注与内部 memory，后续所有 gate TB 复用该模板。

---

## 5. 板位与状态

- 板 = bit#8 在位（md5 `bef6bcbf6b9ddbfb1c9c26000f2cf7d8`，RTL_VERSION 0x42200），交付末态干净（KEEP_MASK=0、LOOP=1、0x110/0x114=0、STATUS=0）；
- 回退位 = bit#7（`u280_f2fix_b7/`，md5 65a2efca）；
- public 交付物：`/ic/project/IPSet/public/r2l0_bit8_csrfix_20261121/`（bit + ltx + README + 答复镜像）。

## 6. RTL 侧待办

**无新 RTL 待办。** 等待 host 生产接线后的实测收益反馈；C>8 形态视 host 决定再立项。如接线中出现新形态问题，按单报走（判据 + 预测值 + ×2 轮惯例不变）。
