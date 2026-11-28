# RTL 反馈：bit#7 验收（路线二 L0 bank 窗）——新增 CSR 段未接入 CSR 通路，判据 A FAIL（机制侧全绿）

- 板位：bit#7（`u280_f2fix_b7/`，bit md5 65a2efca5b4dc0831b028768669b9b50，ltx c47d27f0c04042d4a8531da0de19eea5）。
- 烧录：fatal-err 先关（Device control 002b ✓）→ USB-JTAG PROGRAM_OK → remove+rescan 83:00.0 → RTL_VERSION@0x080 = 0x00042200 ✓。
- 铁律：全部判据 ×2 轮，两轮结果逐字节相同才计入。

## §1 摘要（一句话）

**0x110/0x114 两个新 CSR 在 host 可见 CSR 通路里不存在**——写被丢弃、读恒 0、功能零效果；判据 A FAIL。但失败面收敛在 CSR 译码层一处：**bit#6 位级等价 20/20 字节级、LOOP=8 循环机制正常（STATUS iter=7 无挂死）、去重推送 + LOOP=8 墙钟摊薄实测 37.5×**——机制侧无任何障碍迹象，bit#8 只需接通 CSR 段。

## §2 核心证据：新增 CSR 段死路（×2 轮一致）

| CSR | 写 | 读回 | 结论 |
|---|---|---|---|
| 0x0F0 F2_LOOP（对照） | 5 | **0x5** | 既有段正常 |
| 0x0F4 F2_SB（对照） | 0x10000 | **0x10000** | 既有段正常 |
| 0x0E0 KEEP[0]（对照） | 0x12345678 | **0x12345678** | 既有段正常 |
| 0x108 F2_CTRL（对照） | 1 | **0x1** | 既有段正常 |
| **0x110 F2_BANK_STRIDE** | 512 | **0x0** | **死** |
| **0x114 F2_ACC_MODE** | 1 | **0x0** | **死** |

- 512（非对齐值 513 同样）与 1 的写在 0x110-0x17F 全范围读扫描中**无任何落点**（全 0），既有段无数值污染（无别名）。
- reset_smi 后两 CSR 仍读 0（与"cfg_rst 清默认"无法区分——写根本没到寄存器）。
- **定位：新增段在"SGDMA CSR 窗（SLV1_BASE+off）→ 寄存器文件"的顶层地址译码中不存在**。Gate K TB B8 验证的是 smi_ctrl_regs.v 单元内部读写回，验证不到这一层通路（与 1104/1105"配置全绿但 CSR 通路断"同类教训——单元级 TB 不能替代板级 CSR 可见性）。

## §3 功能判别（三重独立证据，全部字节级，×2 轮）

| 形态 | CSR 设置 | 实测 | 若 CSR 活应得 | 定案 |
|---|---|---|---|---|
| E0（0x110 单独） | mode=0 + 0x110=512 + LOOP=2 + SB/SZ/SS=0x10000 + tiles{0,1} | out0==out1==**2×ref1 字节级** | interleave(ref0+ref1) ≠ 2×ref1 | **0x110 零效果** |
| A2（0x114 单独） | 同 E0 但 0x114=1 | 输出与 E0 **逐字节相同** | （见下） | **0x114 零效果** |
| A8（判据 A 主形态） | LOOP=8 + 512 + mode=1 + 8-tile 镜像 @0x10000 + ST=0x100 | 全 8 窗全同 == **8×ref7 字节级** | out_t == ref_t 逐窗 | **两 CSR 全死，精确退化为 b6 定律** |

三形态的实测值全部是 b6 补丁量终值定律 out(LOOP=N)=N×H((N−1)×S) 的精确预测值（E0/A2: N=2→2×ref1；A8: N=8→8×ref7），即**整个运行与 bit#6 + 相同 stride CSR 的行为逐字节等价**——512/1 从未抵达任何逻辑。

## §4 判据 A-E 记分

| 判据 | 结果 | 证据 |
|---|---|---|
| A（LOOP=8 一次 launch == concat(ref0..7)） | **FAIL** | 全 8 窗 == 8×ref7（§3），CSR 死 |
| B（ACC_MODE=0 b6 定律保持） | PASS（限 BANK_STRIDE=0） | b6 全套字节级回归（§5） |
| C（b6 全回归 + 既有功能） | **PASS（位级等价）** | §5 + v16 10/10 ×2 + add 2/2 ×2 |
| D（与 8 次独立 LOOP=1 等价） | 不可判（依赖 A 的 CSR） | D-form refs 本身 == b6 金样 ✓ |
| E（挂死扫描） | PASS | LOOP=2/8 全 35 stage DONE，STATUS iter=LOOP−1，无 WAIT_DRAIN 形态；K14/K14L3 亦过 |

## §5 不回归（bit#7 ≡ bit#6，最强形式）

- b6 全套（C/K14/K14L3/B/B3/Ds/D/L3s0 + 金样 ref0-2）：R1↔R2 **17/17 逐字节相同**；bit#6↔bit#7 **20/20 逐字节相同**（`_b6_artifacts_bit6/` 对照）。
- 判据 D 预备金样：8 tile LOOP=1 refs（`_b7_ref{0..7}.npy`），ref0-2 == `_b6_ref{0,1,2}` 字节级。
- v16_decode_selftest **10/10 PASS ×2**；add 族 **2/2 PASS ×2**（位精确）。
- 全程无挂死、无 wedge。

## §6 LOOP=8 机制 + 摊薄计时（CSR 修复后的收益预告）

- A8 全推（25072 beat）：35 launch × LOOP=8 全 DONE，STATUS=0x00000007（iter=7, more=0）。
- **A8D 去重推送（1897 beat）：16.8ms / 8 tile = 2.1ms/tile launch 侧**（探针路径），输出与全推 A8 逐字节相同（keep 驻留重放在 LOOP=8 下同样成立）。
- 对照 D-form：78.9ms/tile（探针路径全推）→ **墙钟摊薄 37.5×**。
- 生产路径模型核对：csr 8.16 + push 2.0 + 8×engine 1.52 + fixed 0.33 ≈ 12ms/case ≈ **1.5ms/tile**，与 e2e 投影 t_tile(C=8)≈3.2ms（含 pack/h2c/read 每tile不变量）自洽。
- **结论：RTL 侧只差 CSR 接线；判据 A 在 bit#8 上预计直接过。**

## §7 bit#8 请求（改动面最小）

1. **把 0x110/0x114 接进 SGDMA CSR 窗 → 寄存器文件的顶层译码**（大概率是 CSR 窗地址译码宽度/段表未扩到新偏移；以 bit#7 为基，改动应只在译码层）。
2. **交付自测必须含一条板级/host 可见判据**：写 0x110=512 读回 512、写 0x114=1 读回 1（单元级 TB 不作数——本次教训）。
3. 机制侧（三补丁点/补丁积 iter×stride/清 beat/mode 门控）无需改动，待 CSR 通后按 §8 判据复验。

## §8 bit#8 验收判据（host 预备好，精确预测值）

| 形态 | 设置 | 预测（CSR 活） |
|---|---|---|
| CSR 读写回 | 0x110=512 / 0x114=1 | 读回 512 / 1；reset_smi 清 0 |
| E0'（0x110 单独） | mode=0 + 512 + LOOP=2 + SB/SZ/SS=0x10000 + tiles{0,1} | out0==out1 ≈ ref0+ref1 @5e-4（**≠2×ref1**；{1,4,5} 两 mode 都补丁） |
| A2（fail-fast） | mode=1 + 512 + LOOP=2 + tiles{0,1} | out0==ref0 ∧ out1==ref1 **字节级** |
| A8（判据 A） | LOOP=8 + 512 + mode=1 + 8-tile @0x10000 + ST=0x100 | 8 窗逐窗 == ref_t **字节级** ×2 轮 |
| B（b6 定律） | reset 后（0x110=0）LOOP=2/3/4 | 与 bit#6 逐字节相同（§5 已锚定） |

注：README"mode=0 + 512 残留也无妨 → b6 定律保持"的预期**不成立**——{1,4,5} 命中与 mode 无关，512 残留 + 非零 HBM stride 的 mode=0 形态输出是 interleave 求和形态（≈ref0+ref1），不是 N×H((N−1)×S)。b6 定律只在 BANK_STRIDE=0（reset 默认）下保持。

## §9 文件清单（/home/zwz/）

| 文件 | 内容 |
|---|---|
| `RTL反馈_bit7验收_L0bank窗CSR未接_20261121.md` | 本篇 |
| `_f2_b7_l0.py` | 验收主脚本（D/E0/A2/A8/A8D + 判别 + 计时） |
| `_b7_ref{0..7}.npy` | 8 tile LOOP=1 金样（ref0-2 == b6 金样） |
| `_b7_r{1,2}_{E0_out0,A2_out0,A2_out1,A8_out0..7}.npy` | 各形态原始输出 ×2 轮 |
| `/tmp/b7_b6_r{1,2}.log` | b6 回归日志 |
| `_b6_artifacts_bit6/` | bit#6 npy 产物备份（跨 bit 对照用） |
| `pgm_1121bit7_usb.tcl` / `_flash_bit7.log` | 烧录 |

## §10 板位与回退

板 = bit#7 在位（RTL_VERSION 0x42200），无 wedge，交付末态 KEEP_MASK=0、F2_LOOP=1。回退位 = f2fix_bit6_20261119（`u280_f2fix_b6/`，md5 299681f7）。
