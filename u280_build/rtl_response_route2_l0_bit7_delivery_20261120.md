# RTL 答复：路线二 L0 落地 —— bit#7 交付（bank 窗补丁，2026-11-20）

## 0. 摘要

路线二 bank 足迹探针五项输入（贵方 §4.4 清单 ①-⑤）已全量收讫，L0 形态按贵方推荐实施完毕：

- **零程序改动**：单 tile 流（bit#6 形态）原样重发 LOOP=8 次；
- **单步进 512B**：每次迭代全命中 bank 的地址整体 +512B；
- **bank 条件 {1,4,5} + 条件 {6,7}**（ACC_MODE 门控）；
- **C=8**（K 个 tile 收敛进 8 次 launch 循环）；
- **改动面 4 文件**，dispatcher/queen 链与 bit#6 逐 md5 相同。

**验收语义**：LOOP=8 + F2_BANK_STRIDE=512 + F2_ACC_MODE=1 时，一次 launch 的 8-tile 输出 = concat(ref0..ref7) 逐字节（贵方判据 A）；不写新 CSR 的 launch 与 bit#6 **位级等价**（判据 C 的全回归保证）。

---

## 1. 交付物（bit#7）

构建：bsub enode6 job 7995（normal 队列，16 核），freshness gate 11 文件 md5 全过。

交付目录：`/ic/project/IPSet/public/r2l0_bit7_20261120/`

| 文件 | 说明 |
|---|---|
| `aiacc_u280_8smc_100mhz_debug.bit` | bit#7 位流（md5 65a2efca5b4dc0831b028768669b9b50） |
| `aiacc_u280_8smc_100mhz_debug.ltx` | ILA 探针（与 bit#6 同探针集，无新增；md5 c47d27f0c04042d4a8531da0de19eea5） |
| `README.md` | 交付说明 + CSR 表 + 板测首步 |
| `rtl_response_route2_l0_bit7_delivery_20261120.md` | 本答复 |

基线：bit#6（fix#5 = mode1 循环解禁）。改动 4 文件：
`smi_ctrl_regs.v` / `smi_iq_iic.v` / `smi_iq.v` / `smi_top.v`。

---

## 2. 机制

### 2.1 新 CSR（0x110 / 0x114）

| 地址 | 名称 | 位域 | 语义 |
|---|---|---|---|
| 0x110 | F2_BANK_STRIDE | [15:0] 字节 | 每迭代 bank 窗步进（16B 对齐；**0 = 现状**，默认 0） |
| 0x114 | F2_ACC_MODE | [0] | 0 = K-split（默认）/ 1 = N-rows |

- 写读回、cfg_rst 清默认（KEEP_MASK 不豁免——与 LOOP/STRIDE 组一致）；
- 两 CSR 是**新增段**，不复用任何既有地址；不写 = 位级等价 bit#6。

### 2.2 补丁积（launch 出队沿）

```
f2_bank_patch = iter × F2_BANK_STRIDE     // 16b，随既有 4 组 stride 补丁同时钟加载
```

迭代 0 恒 0；新 launch 出队自动清零。观测面：Gate B B8 已验 512B 步进下三迭代补丁积 0/512/1024 逐界 + 新 launch 归零。

### 2.3 三补丁点（全部在 `smi_iq_iic.v` 微指令组装段）

上轮裁决文档预判的补丁点（"lane27 ldb_ur_axi_conv 写目的地"）经源级核对后**修正**——真实写通路是配对指令流（见 §3）——补丁点定在 iic 微指令组装，一处覆盖 U/AXI 两侧：

| # | lane | 微指令域 | 单位 | bank 判据 |
|---|---|---|---|---|
| ① | 16-23（UR-RD/WR） | micro bits[11:4] | 16B 词（patch[11:4]） | 原指令 bits[3:1] |
| ② | 26（LDB-U 写目的地） | micro bits[15:1] | 字节（patch[14:0]） | addr[14:12] |
| ③ | 24（STB-U 排空源） | micro bits[15:1] | 字节（patch[14:0]） | addr[14:12] |

命中条件（三点同一）：

```verilog
bank ∈ {1,4,5} ∪ (ACC_MODE ? {6,7} : {})
```

- **mode=0（K-split）**：{6,7} 永不命中 → out(b6)/acc(b7)/清拍全部固定 → **bit#6 定律 out=N×H((N−1)×S) 的行为一字不变**（判据 B/C 的回归保证）；
- **mode=1（N-rows）**：{6,7} 命中 → W/zp/scale/acc/out/清拍六类地址全部随迭代步进 → 单 tile 程序零改动、一次 launch 直出 8 tile。

补丁是**加法注入**（命中域 += patch，不命中域原样透传），25/27 既有 HBM 补丁（w_f2_agu_add）分毫未动。

### 2.4 清拍（clear-beat）随 L0 自动就位

stage_0 清拍是 lane-26 LDB-U 指令（bank 在 addr[14:12]）→ mode=1 下按槽位清（每迭代清各自 acc 窗），mode=0 下固定清同一段（清 8 次同址，发生在任何 compute 之前 → K-split 累加不受扰）。**零额外 RTL**。

---

## 3. 关键架构事实（补丁点定位依据）

源级核对修正了上轮文档的一个预判（写目的地不在 lane 27 的 104b 指令里）：

- **load 是配对指令流**：lane 27 LDB-AXI（104b：gr_base/intlv/brst，**纯 DDR→AXI-Stream 泵，无 ur_addr 域**）把 DDR 数据泵过 DS 环回到 ldb conv axism 从口；lane 26 LDB-U（56b：ur_addr[15:1] 字节地址）消费该流并写 UR——**UR 写目的地由 26 的指令决定**；
- **store 对称**：lane 24 STB-U（50b，bits[15:1] = UR 读源）读 UR → lane 25 STB-AXI（102b）写 DDR。

因此补丁点取 ①②③（见 §2.3）即可覆盖读/写/清三类 UR 足迹 + 持久 out 落点；lane 25/27 的 DDR 侧地址由既有 HBM 补丁继续负责（两者正交：HBM 补丁改 DDR 物理地址，bank 补丁改 UR 槽位）。

---

## 4. 仿真门（dnode28 VCS，2026-11-20，regression_bit7 21/21 全绿）

| 门 | 内容 | 结果 |
|---|---|---|
| A | 25/27 HBM 补丁金样（qkvo + gate_up 双流） | TB_PASS ×2 |
| B | ctrl_regs B0-B8（**新增 B8**：0x110/0x114 写读回 + 512B 三迭代补丁积 0/512/1024 逐界 + 新 launch 出队清零 + acc_mode 透传 + cfg_rst 清） | TB_PASS |
| C | 全系统 elaboration（源树含 4 文件改动） | 0 Error |
| D | 排空安全重发链（VARIANT=1） | TB_PASS |
| E | 52-lane drain_wait | NO_REPRO |
| G | K14/union2 重发契约 | NO_REPRO ×2（norepush = 板签名复现门，按设计 REPRODUCED） |
| H | mode0 整 case 流 stride 三变体（位级不变） | PASS ×3 |
| I | U0/U3/K0/K2 | CLEAN ×4 |
| J | fix1 / reg0 / l3fix（补丁量生成定律） | PASS ×3 |
| **K（新）** | **三补丁点单元 TB**（IQ17/20 UR + IQ24/26 字节域 × 6 launch 逐词位级） | **TB_PASS** |

**Gate K 覆盖明细**（tb_f2_gateK.v，激励全部 TB 内构造，非 hex 回放）：

- K0 STRIDE=0 两模式恒等（现状等价门）；
- K1 mode0 + 512B：{1,4,5} 补（词+32 / 字节+512），{0,2,3,6,7} 原样；
- K2 mode1 + 512B：{1,4,5,6,7} 补，{0,2,3} 原样；
- K3 mode1 + 1024B：补丁积翻倍（词+64 / 字节+1024）——验证 patch[11:4] 切片不是移位错位；
- K4 mode0 + 1536B：非二次步进（词+96 / 字节+1536）；
- 边界拍逐字节：UR 256 词回绕不侵入 bank 位（w0xE0+32→w0x00；w0xFF+32→w0x1F）、SU bank 进位（0x5E00+512→0x6000）与 32KB 回绕（0x7F00+512→0x0100）。

---

## 5. 板测用法（判据 A-E 执行序列）

在 bit#6 host 流基础上**仅新增两行 CSR**（launch 前写）：

```
CSR[0x110] = 512      // F2_BANK_STRIDE（字节，16B 对齐）
CSR[0x114] = 1        // F2_ACC_MODE = N-rows
CSR[0x0F0] = 8        // LOOP=8（既有）
// 其余 CSR（strides 0x0F4-0x100、keep、iq_en）与 bit#6 完全一致
```

| 贵方判据 | 映射 |
|---|---|
| A | LOOP=8 + 512 + mode1 → 一次 launch 8-tile 输出 == concat(ref0..ref7) 逐字节 |
| B | ACC_MODE=0（含 STRIDE=512 残留也无妨——{6,7} 不命中）→ b6 定律 LOOP=2/3/4 保持 |
| C | b6 全回归（不写 0x110/0x114 = 位级等价；STRIDE=0 也等价） |
| D | 等价性：与 8 次独立 LOOP=1 launch 的输出逐 tile 对比 |
| E | 挂死扫描（qacnt / mm_down 等既有判据不变） |

**首板 sanity（建议第一步）**：只写 0x110=512、不写 0x114（mode=0）跑一个 LOOP=2 launch——此时 {6,7} 不补、W/zp/scale 走 bank 窗步进。若输出 = 对应 tile 镜像（读侧步进生效）则三补丁点通；再写 0x114=1 跑判据 A 全量。

---

## 6. 构建与 md5

- bsub job 7995，enode6，16 核，2026-11-20 16:21 提交 → **20:14 完成**（3h52m，CPU 50085s / 峰值内存 24.5GB）；
- freshness gate：11 文件 md5（4 改动 + 7 不动）全对上才开工；
- 门禁：DBG_IMPL_OK，0 Error。

| 项 | 值 |
|---|---|
| bit md5 | `65a2efca5b4dc0831b028768669b9b50` |
| ltx md5 | `c47d27f0c04042d4a8531da0de19eea5` |
| WNS(setup/hold) | **+0.018 / +0.009**（双正收敛，route Explore） |
| 构建耗时 | 3h52m |

---

## 7. 风险与边界（如实陈述）

1. **acc(b7) 依赖模式位**：mode=1 下 acc 窗随迭代步进——这是 L0 设计本意（每 tile 独立累加段），但 host 若在 mode=1 下期望 acc 复用同段（K 语义），不会得到该行为。判据 A 的 ref 生成须按 N-rows 语义（每 tile 独立 zp 累加）。
2. **UR 256 词/bank 界**：W(32 词) + 512B 步进 = 每 bank 恰容 8 迭代；LOOP>8 且不换 base 会回绕到 w0（Gate K4 已验回绕行为本身正确，但语义上是覆盖）。C=8 与 L0 尺寸严格匹配，无越界。
3. **25/27 DDR 地址与 bank 窗正交**：本 bit 不改 DDR 侧步进——若贵方后续要让 DDR 读取也按 tile 窗移动，走既有 4 组 stride CSR（0x0F4-0x100），两者叠加即可。

---

（本答复与 public 交付镜像同步；bit md5 回填后两处同时更新。）
