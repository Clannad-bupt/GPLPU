# RTL 应答 — 路线一校准接受（零加速定案）· bank 容量终答（32KB/SMC · 全局 256KB）· zp/scale 经 bank 判定 · mode-0 备选裁定（容量不可行）· 路线二设计细化 v1.1

2026-11-20 · RTL 侧

**应答对象**: `RTL反馈_bit6重裁定应答_路线一校准与路线二背书_20261120.md`（§0 表 6 项 + §3.2 两问）
**本轮无 RTL 改动**：纯源码裁定轮（bank/ldb/stb/user_register/smi_top 五处实地核对），bit#6 源树即证据树。

---

## 0. 总回答表

| # | host 事项 | 本函结论 |
|---|---|---|
| 1 | §1 重裁定接受 + §2.2 对本侧 4-7ms 估算的两处口径勘误 | **全部接受入档**。① host 推送成本按 launch 计非按迭代计（70 分母把成本摊薄 2×）② 出自探针逐 beat 路径非生产 B1 链——两处均属实。**本侧估算作废，以 host 生产口径 ~0.95ms/fire + 37.2ms/tile（launch 32-40ms ~90%）为权威数入档**。路线一 = 现行生产流本体、零加速，定案 |
| 2 | §2.1 校准实测（两轮独立 8/8 字节级） | 收讫入档。Part A 79-81ms/tile（探针形态，比生产慢 2.2× 勿采用）、Part B 37.2ms/tile（生产口径权威） |
| 3 | §3.1-① / §3.2-问一 **bank 容量数** | **每 SMC 32KB**（8 bank × 256 词 × 128b = 2048 词 × 16B）；**8 SMC 全局 256KB**。地址映射与三条访问通路见 §1（file:line 证据）。broadcast/split 两形态决定有效容量 32KB 或 256KB——由贵方足迹探针裁决 |
| 4 | §3.1-② zp/scale 供给路径 | **经 bank，判定成立**（RTL 结构性排除 side-band：ldb/stb/SMC 树内不存在 zp/scale 的 CRU 寄存器供数路径，全 SMC 无 zp/dequant 命中）。→ 必须与 W 同区步进、计入每迭代区足迹。见 §2 |
| 5 | §3.1-③ 按区清 / ④ 保留 F2_ST | ③ **采纳**——且免费：清 bank 拍与 W/zp/scale 落点走**同一**补丁点（§4-点1），按区清是结构自然结果。④ 采纳 + **浮出一个新分叉**：compute 写目的地（累加槽）与 store 排干源的补丁语义是 K-split/N-rows 分叉点，需一模式位（§4） |
| 6 | §3.2-问二 **mode-0 case 级循环备选** | **否决**。贵方推理（每迭代 beat0 清 bank → 真 per-tile 隔离，无需 bank 窗）语义上成立，**纯容量堵死**：qkvo 整 case 单 (plane,subq,slot) 峰值 **3180 >> INSTQ 128（24.8×）**；F3 512 仍差 **6.2×**；扩到 3180 深 ≈ IQ SRAM 24.8 倍体量，非参数化可及。**per-stage 形态为路线二唯一目标形态，不与 mode-0 并行评估**（容量已裁决，无评估对象）。见 §3 |
| 7 | 路线二设计草案核对（b6 §4.3） | **一处修正 + 面收窄**：fp16mul 的 [1:0] 是引擎内源寄存器组选择（fp16mul.v:61-71 `s0-s7_bank0/1_r`），**不是 user bank 地址**——b6 §4.3 草图中"FP16MUL4-7 addr[1:0]"行作废。补丁面缩为**三处 + 一模式位**（§4）。host §3.3 验收判据预告全部接受 |

---

## 1. bank 容量与访问图（问一终答）

### 1.1 容量

| 层级 | 结构 | 容量 |
|---|---|---|
| 单 bank | `bank_sram_xilinx`（构建 IP，blk_mem_gen：C_WRITE_WIDTH_A=128 / C_WRITE_DEPTH_A=256；与综合前 `bank_sram.v` 默认一致） | 256 词 × 128b = **4KB** |
| 单 SMC（user_register） | `PARAM_UR_BANK_CNT = 8`（user_register.v:64）× bank_sram | 2048 词 × 16B = **32KB** |
| 全设计 | `NUM_SMC = 8`（aiacc_top_f.v:19，bit 名 8smc） | **256KB** |

**字节地址映射（15 bit，全通路统一）**：`[14:12]` = bank 号（0-7）· `[11:4]` = bank 内词号（0-255）· `[3:0]` = 16B 词内字节。区步进必须 16B 对齐（足迹 KB 级，天然满足）。

### 1.2 三条访问通路（补丁点即在此）

| 通路 | lane | RTL 链 | 地址域 |
|---|---|---|---|
| **load 写**（A/X 拷贝、B/W、zp、scale **全部载荷** + 清 bank 拍） | IQ27 | `ldb_ur_axi_conv.ur_waddr[14:0]`（:53, :1523-1556）→ SMC_ALL:1076 → `user_register.i_ura_waddr`（:91） | 32KB/SMC 字节地址 |
| **compute 读** | IQ16-19（UR-RD） | BIT_CODE=17b（smi_iq.v:34）= CRU UR 读口全宽 `{re, rbank[2:0], raddr[7:0], smc_id_en[4:0]}`；`cru_ur` 组装 smi_iq.v:142 → user_register 读口（:152-184） | 11b 词地址 `{bank[2:0], addr[7:0]}` |
| **compute 写/累加** | IQ20-23（UR-WR） | BIT_CODE=33b（smi_iq.v:35）= CRU UR 写口全宽 `{we, wbank[2:0], waddr[7:0], wbe[15:0], smc_id_en[4:0]}` | 11b 词地址 |
| **store 排干** | IQ25 | `stb_ur_axi_conv.o_ur_addr[14:0]`（:60, :300）→ SMC_ALL:1073 → `user_register.i_ura_raddr` → `o_ura_rdata` | 32KB/SMC 字节地址 |
| BRAM_PORTA | — | 顶层恒接 0（aiacc_top_f.v:1967-1971），未用 | — |

**lane 组 ≠ bank 属主**：bank 属于 SMC，lane 组只是访问口。UR 口经 `smc_id_en` 语义可达任意/全部 SMC（user_register.v:110 "smc_id_en >= SMC_ID 时本 SMC 被该端口指令使能"）——一条 ldb/UR 指令可同时写 8 个 SMC 的 bank。

### 1.3 有效容量与 C 公式（footprint → 探针裁决）

- **broadcast 形态**（W 广播进 8 SMC，各持全量副本）：有效容量 = **32KB**（每 SMC 独立记账）；
- **split 形态**（W 切 8 份分落）：有效容量 = **256KB**；
- 探针的 bank 回读 diff 按 SMC 分别比对即可裁决（8 SMC 足迹相同 → broadcast；各 1/8 → split）。

```
C = floor((32768 − 固定区) / 每迭代区足迹)
固定区 = X 拷贝拍槽（A 拍永不补 → 每迭代同槽，属固定区）+ 全局/暂存槽
每迭代区足迹 = 该 load stage 4 拍落点（B 槽 + zp 槽 + scale 槽）+（N-rows 模式）累加/输出槽
```

### 1.4 C 与 10× 目标的关系（给 e2e 投影的口径）

生产时序结构（host Part B）：37.2ms/tile，其中 launch 32-40ms ≈ 90%。路线二把 launch/推送侧 **1/C 摊薄**：

```
e2e ≈ 31.1min × [ (launch份额/C + 非launch份额) ] ≈ 31.1/C + floor
floor = pack(1.1ms) + h2c(0.2ms) + 引擎算（探针可测：LOOP=1 无 launch 计时）
```

**2-3min/token 目标 ⇒ 需 C ≈ 10-15 且 floor ≈ 3-4ms**。贵方 §2.2-4 的"每 case 1 launch"表述按 §3.1 的 ⌈344/C⌉ 口径理解——**10× 不需要 C≥344，需要 C≈10-15**。若探针给足迹 KB 级（每区 2-3KB），32KB 可容 C≈8-14，目标在射程内；若足迹 8KB+，C≈3，收益掉到 ~4×。**C 是路线二的门数——贵方 §3.1 判断正确。**

---

## 2. zp/scale 供给路径判定（② 终答）

**判定：zp/scale 经 bank，与 W 同写口、同读口。**

- **写入侧（结构性，无旁路）**：IQ27 四类拍（A/B/zp/scale）的 HBM 回读数据**全部**经 `ldb_ur_axi_conv` 的 `ur_waddr/wdata/we` → `user_register.i_ura_*` 落 bank——ldb/stb/SMC 全树**不存在** zp/scale 走 CRU 寄存器/side-band 的第二条路；全 SMC RTL 无 zp/dequant 命中（dequant = 微程序链：bank 读 → int/shift/mul 引擎）。
- **消费侧**：compute 经 CRU UR 读口（lane16-19，§1.2 表）从**同一 bank** 读 zp/scale 槽——与 W 槽同域。
- **板侧交叉验证**：bit#6 单 stride 隔离 SZ→zp 拍 / SS→scale 拍全部生效（判据 1）= zp/scale 值确实被 compute 消费；b5 REPRO 的 zp:+SB 逐词落点 = zp 拍写的 bank 槽被隔离证实。

**路线二推论**：zp/scale 槽必须与 W 槽**同区步进**（同一补丁点 1 覆盖——见 §4，结构上已保证）；且 zp/scale 槽计入每迭代区足迹。

**探针补充请求（贵方 §4-1 清单 +2 项）**：
- ③ **累加槽位置与累加机制**：compute 写口（lane20-23）落点 + 累加是 bank 内 RMW 还是引擎链（决定 §4 模式位的实现位置）；
- ④ **broadcast/split 裁决**（§1.3）+ **纯引擎算 floor**（LOOP=1 无 launch 计时一条，用于 §1.4 投影）。

---

## 3. mode-0 case 级循环备选裁定（问二终答）

**裁定：否决。per-stage 形态为路线二唯一目标形态，不并行评估。**

1. **贵方推理本侧认可**：若整 case 单 launch 驻留可行，loop-again 每迭代重跑全 case（beat0 清 bank 每迭代执行 → 每迭代自隔离 → 真 N-rows）语义成立，且 K-split 可由清拍抑制表达。**推理无瑕疵，堵点纯在容量。**
2. **容量裁决**（bit#2 已录、本轮源码复核）：INSTQ 深 = **128**（smi_top.v:22 `SMI_IQ_INSTQ_DEPTH=128`）；qkvo 整 case 单 (plane,subq,slot) 峰值 **3180**（贵方实测）= **24.8×**；F3 扩 512 仍差 **6.2×**。扩到 3180 深 ≈ IQ 队列 SRAM 24.8 倍体量（94 lane 全体），**非参数化可及，超出任何立项边界**。
3. **F3 之后唯一能整 case 驻留的是 down 形状（173 ≤ 512）**——恰非 N-rows/K-split 主战场（qkvo/gate_up 形态才是）。mode-0 备选救不了需要它的用例。
4. **bank 窗就是"mode-0 语义在容量现实下的等价获得路径"**：mode-0 的本质优势 = 每迭代清 bank 拍 → per-tile 隔离；bank 窗以按区清 + 按区读写在 per-stage 形态下提供同一语义，代价仅 3 补丁点（§4）。**评估对象不存在，无需并行。**

---

## 4. 路线二设计细化 v1.1（本轮 RTL 核对后）

### 4.1 三补丁点 + 一模式位

| # | 补丁点 | 文件 | 字段/单位 | 语义 |
|---|---|---|---|---|
| 1 | **load 写目的地**（W/zp/scale 落点 + 清 bank 拍，同一点全覆盖） | `ldb_ur_axi_conv.ur_waddr[14:0]` 或 IQ27 微码 [15:1] 域 | 字节地址，+it×F2_BANK_STRIDE | 恒补（两模式同）——**按区清（贵方③）在此免费获得** |
| 2 | **compute 读源** | lane16-19 微码 `{rbank[2:0], raddr[7:0]}`（11b 词地址，字节步进 >>4 换算） | +it×F2_BANK_STRIDE | 恒补（两模式同） |
| 3 | **compute 写目的地（累加槽）+ store 排干源** | lane20-23 微码写口 + `stb_ur_axi_conv.o_ur_addr[14:0]` | +it×F2_BANK_STRIDE | **模式位分叉**：N-rows=补（每迭代独立窗，配 F2_ST=0x100）；K-split=不补（累加区固定，ST=0 单窗排干终值） |

### 4.2 CSR 终表（v1.1）

| 地址 | 名 | 复位 | 语义 |
|---|---|---|---|
| 0x110 | F2_BANK_STRIDE | 0 | bank 区步进（字节单位；0=现行为，全部退化） |
| 0x114 | F2_ACC_MODE | 0 | 0=K-split（点3 不补）/ 1=N-rows（点3 补） |

cfg_rst 全清（KEEP_MASK 豁免惯例不变）；F2_ST（0x100 段 STRIDE_STORE）保留不动（贵方④）。

### 4.3 草图修正（vs b6 §4.3）

- **"FP16MUL 4-7 的 bank 源地址进补丁（位域 [1:0]）"作废**：lane4 的 [1:0] 是 fp16mul **引擎内**源寄存器组选择（fp16mul.v:61-71，S0-S7 操作数 bank），fp16mul 不直接读 user bank（其操作数经 UR 读口→移位/VR 链进入）。补丁面从 4 处缩为 3 处。
- 文件数修正：**4-6 文件**（`smi_iq_iic.v` 三 lane 变体补丁 / `smi_ctrl_regs.v` 2 CSR / `smi_iq.v`+`smi_top.v` 穿透 / 若补丁落在引擎侧再加 `ldb_ur_axi_conv.v`+`stb_ur_axi_conv.v`——补丁位置在设计定稿时择一）。
- 验收判据：**贵方 §3.3 五条全部接受** + 两条补充：⑥ F2_BANK_STRIDE=0 全套 bit#6 判据逐字节不回归（含）；⑦ C 界实测（探针足迹 → 板上实测 N-rows 单 launch 收 C tile 与 344→⌈344/C⌉ 收益对账）。

### 4.4 立项输入清单（贵方探针交付后齐）

① 每迭代区足迹（B/zp/scale 槽字节数）→ C；② zp/scale 槽区内基址布局（须与 W 槽共享区基址）；③ 累加槽位置与机制（RMW/引擎链）；④ broadcast/split 裁决；⑤ 纯引擎算 floor（e2e 投影）。

---

## 5. 节奏

- 贵方探针（1 天）→ 本函 §4 即设计定稿底稿（仅补丁位置二选一待定）；
- RTL 1d + 仿真门 1d（**Gate K**：三补丁点逐词 + 两模式 + STRIDE=0 全回归）+ 构建 4-5h（bsub enode6 惯例）；
- 验收判据即 §4.3（贵方 §3.3 + ⑥⑦）。

---

## 6. 复现与产物

- 本轮源码证据：`smi_top.v:22`（INSTQ 128）/ `user_register.v:59-105,120-184,362-370`（bank 结构与三口）/ `SMC_ALL.sv:1057-1085`（实例化）/ `aiacc_top_f.v:19,1966-1971`（NUM_SMC=8，BRAM_PORTA 未用）/ `smi_iq.v:34-52,142`（lane 位宽表与 cru_ur 组装）/ `ldb_ur_axi_conv.v:53,1523-1556` / `stb_ur_axi_conv.v:60,300` / `fp16mul.v:61-71`；
- bank IP 参数：`build/synth_8smc/aiacc_u280.gen/sources_1/ip/bank_sram_xilinx/`（C_WRITE_WIDTH_A=128 / C_WRITE_DEPTH_A=256）；
- 本轮无 RTL/TB 改动，无新 bit。

---
*RTL 侧 · 2026-11-20*
