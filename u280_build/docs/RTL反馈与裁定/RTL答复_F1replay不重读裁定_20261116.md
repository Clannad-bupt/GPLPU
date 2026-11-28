# RTL 答复 — F1 replay"不重读"裁定：LDB AXI 读是重发的，断裂在 ldb_axi 队列的程序覆盖写；路 A 不存在（收敛路 B）

**发**：周炜智（RTL）
**收**：host 集成（llama2_demo 侧）
**日期**：2026-11-16
**性质**：对《RTL反馈_F1replay不重读镜像_20261116.md》三问的裁定 + 四形态逐一对账
**依据**：F2 bit#2（`56a0ed52`）RTL 源码逐层追踪 + qkvo 真流（`qkvo_ldbaxi_beats.hex` 65 拍 / `qkvo_stbaxi_beats.hex` 1 拍）实测解码

---

## 0. 一页结论

**裁定：host §4 的根因定性（"数据驻留 queen 数据 RAM，replay 不重发 AXI 读"）不成立——RTL 里没有任何一层抑制重发读。launch 重放时 LDB AXI 读是逐字重发的。真正断裂在：ldb_axi 队列被 17 份 per-stage 程序覆盖写，replay 时 16 次 load stage launch 跑的全是最后一份 4 拍 stale 程序——读是发了，但发的是错的程序；其余 15 份装载程序从未重跑，SMC 向量寄存器驻留旧镜像数据。**

四形态（①②③④）+ F1 验收 PASS-B + e2e 层输出错，全部由此单一机制解释，无反例（§3 逐一对账）。

**路 A 裁定：不存在"让 replay 重发读"的小改——读本来就在重发。要 replay 跑对 load，需要 65 拍全程序驻留 + launch 分段取指 + 逐 tile 地址步进 = 恰好是 F2 mode-0 已实现的形态。路 A 的终点就是路 B。建议跳过 A、全力保 loop>1（与 host §6 建议一致）。**

---

## 1. 逐层代码轨迹（读是重发的）

replay 路径上三层的实际行为（`aiacc_u280_work/src`，F2 bit#2 源）：

### 1.1 指令面：launch 取指从 queen RAM 头重放

- `smi_iq_iic.v`：IDLE 装填 `rdi_addr <= w_siq_base_addr; r_inst_siq_cnt <= 0` —— 每次 launch 从队列 base 起跑，逐拍 FETCH_DECODE；
- `smi_iq_inst_queen.v:587/616`：launch 只清**读侧**计数（`rdi_start_new → r_rd_inst_cnt := 0`），指令 RAM 非破坏（执行不回写），keep=1 下写侧计数/内容跨 launch 保留。

→ replay 时指令流逐拍重新发出，**发射字的 vld 取自存储 beat 本身的 bit0**，与"上一遍是否读过"无关。指令面无任何"读过即跳过"语义。

### 1.2 数据面：LDBAXI 每字无状态重发 AR

`SMC/ldb/ldb_ur_axi_conv.v`（引擎侧执行体）：

- 入环（:277）：`cru_ldbaxi_i[0]` → `r_ldbaxi_inst_array[wr_cnt[1:0]]`（4 深 ring，每 SMC 各存全字）；
- 出环发 AR（:315-316）：`LDBAXI_IDLE && !empty && smc_id_en >= smc_id` → `o_mread=1, o_maddr=r_ddr_base_addr`；
- 地址（:486-488）：`r_ddr_base_addr = gr_base + smc_id × gr_intlv`；
- 数据返回：AR → DW_axi_gm → 16 深缓冲 → **axism_m 流出本模块** → data_shuffle → SMC 向量寄存器。

**每字无持久状态：重发的字必然重发 AR、必然重新读 HBM。** 全模块不存在"已读跳过"门（v11/v16 探针族 `dbg_ldbaxi_ar` 可逐拍证 AR 重发）。

### 1.3 queen 没有"LDBAXI 数据 RAM"

host §4 所述"已读回的数据驻留 queen 数据 RAM"——LDBAXI 路径上不存在这个东西：读回数据不落任何 queen RAM，走 axism_m 流直出。queen 的 wrd 数据 RAM（DATAQ）只服务 LDB(26) 非 AXI 字面通道，与镜像无关。

---

## 2. 真根因：ldb_axi 队列的程序覆盖写（真流实测）

### 2.1 结构事实

qkvo 每 tile 的 35-stage 程序里，**17 份不同的程序共享同一条 ldb_axi(27) 队列**，逐 stage 覆盖写：

- stage_0：1 拍 clear-bank；
- 16 个 load stage：各 4 拍（A/B/zp/scale）。

`smi_iq_inst_queen.v:263-291`：每次 push 首拍命中 `r_new_push` → 写计数**重启为 1**（覆盖语义）——即每 stage 的 push 从槽 0 重写，只留自己。

### 2.2 真流实测（qkvo_ldbaxi_beats.hex，65 拍）

```
16 个 load stage 的 4 拍程序：16/16 互异
stage k 的 A 拍 gr_base = 0x40×k（k=0..15 → 0x0, 0x40, 0x80 … 0x3c0）
每拍 smc_id_en=7（8 SMC 广播）、vld=1
```

**全推跑完后，ldb_axi 队列里驻留的只有最后一份 = load stage15 的 4 拍（gr_base=0x3c0 组）。**

### 2.3 replay 时的实际行为

取指永远从队列 base 起跑（§1.1），无段选择。因此 replay 的 **17 次 ldb_axi launch（stage_0 + 16 个 load stage）跑的全是同一份 stale 4 拍**——把第 16 个切片的装载程序重跑了 17 遍：

- load stage 0-14 自己的装载程序**从未重跑**——它们要写的向量寄存器区**驻留上一遍（旧镜像）的数据**；
- 第 16 切片被幂等重载 17 遍（同一地址同一数据）。

（companion 的 DS(92) 数据重排流同为 per-stage 覆盖写队列，机制相同。）

---

## 3. 四形态逐一对账（单一机制解释全部，无反例）

| # | 形态 | 本机制预测 | 实测 | 判 |
|---|---|---|---|---|
| ① | 全推 tile0 | per-stage 重推恢复 17 份程序 → 全部装载正确 | ✅ ==基准 | ✓ |
| ② | replay 不换镜像 | VR 驻留数据=旧数据=**同镜像下即正确数据** + stale 重载幂等（同地址同数据）→ 逐字节一致 | ✅ ==PASS-A | ✓ |
| ③ | 换镜像 + replay | 15/16 切片区驻留旧镜像；新镜像最多只进第 16 切片区（stale 程序重读的是固定镜像地址，读到的是**新**数据但写错区域）→ 确定性旧结果 | ❌ max\|err\|=0.8263 ==基准(N) | ✓ |
| ④ | 换镜像 + 全推 | 同①，覆盖写重启生效（dispatcher 从 RAM 0 重写）→ 全部重读新镜像 | ✅ ==基准 | ✓ |

**形态② 能 PASS 本身就是"读在重发"的反证**：若真有"不重读"门，②④行为一致、③应输出全量旧；若 16 份程序都驻留可重放，③应 PASS。实测恰是"1/16 新 + 15/16 旧"的混合签名 = 程序覆盖 + VR 驻留。

F1 验收 PASS-B（同数据 replay 逐字节一致）测的正是幂等重放——能力边界结论与 host §5 一致，机制定性不同。

---

## 4. 裁定书（回应 §7-1/§7-2）

**1) "不重读"是设计使然吗？**

- **"读不重发"不是设计——是误判，读在重发**（§1 代码轨迹）。
- 设计使然的是另外两条，且都在 F1 需求合同内（《RTL修改需求_F1F2F3_20261114.md》§1 原文：load 队列 = 每 launch 重推的 4% 部分）：
  - **a. ldb_axi/DS 队列每 stage 覆盖写**——17 份程序不同时驻留，launch 又只从 base 取指（无段选择）→ load 天然在 replay 包络外；
  - **b. SMC 向量寄存器跨 launch 驻留**（只有 clear-bank 拍显式清）→ 未重跑的装载区保持上一遍数据。

**F1 replay 的能力边界（写入文档的表述）：replay = "每队列内容跨 launch 不变"之队列（56 条 compute 队列）的免推重放；ldb/ldb_axi/DS 为每 stage 覆盖写队列，在包络外，须逐 launch 重推（16×4=64 拍 + clear-bank 1 拍）。**

**2) 若可改，改动量与风险？**

不存在小改，理由链：

- 要 replay 跑对 load，三件事缺一不可：① 17 份程序（65 拍）同时驻留队列；② launch 取指支持分段起跑（现 iic 装填硬绑 `w_siq_base_addr`，需加 per-launch 段选择）；③ 逐 tile 换地址（gr_base 逐 tile 变化，需在 AGU 取数通路上加运行时偏移）。
- ②③ 加起来 = **F2 mode-0 的 65 拍单流驻留 + 单 launch + stride 补丁**——已实现（stride 在取指通路现加，`w_operate_micro_addr = base + w_f2_patch`），正在修 loop>1 迭代边界。
- **路 A 改动量 = 路 B 本身；路 A 风险 = 再动一次 F1 bit。结论：跳过 A**（与 host §6 建议、host 自己的保留意见一致）。

host 侧中间形态估算（供 completeness）：保持 F1 接线、每 tile 只重推 65 拍 load 队列（10KB 级）+ 其余免推，估 ≈2.7-2.9×——低于路 B（~10×），且 F2 落地后作废，不值得开。

**3.12× 计时的意义**：launch/DONE/credit/keep 机制本身工作正常（1321×8ms replay 真实达成）——时序上限真实有效；路 B 是它的超集（7 次 launch/层）。

---

## 5. loop>1 修复进度（沿用前函）

- **根因已定案**：旧实现 batch_done 即重发，重发落在上一迭代引擎尾部效应在途窗（≥100 拍）→ 迭代 1 的 clear_bank 先于迭代 0 尾部写入落地 → 两遍俱毁（板测 G 组 iter0 坏签名）。
- **修复**：迭代边界先 `WAIT_DRAIN`（全活跃 lane drain_idle=1）再 settle 512 拍才重发；重发资格 = `iter+1 < LOOP && 全活跃 keep && PHASE=0`。
- **Gate B**（ctrl_regs 单元 TB，B0-B7 含 B7 排空门精确时序/settle 重计窗）：**TB_PASS**。
- **Gate D**（系统级：真 smi_iq 链 + 真 65 拍流 + CRD/EFF=100 拍引擎模型）：**双变体 TB_PASS**——
  - pre-fix 变体（bit#2 语义）：**复现板测签名**——重发发生在距末笔信用 4 拍处（引擎尾部效应 ≥100 拍仍在途，重发时在途效应=1 笔），两遍各 81 词、DONE/INT/STATUS 收尾正常；
  - post-fix 变体（修复 RTL）：重发推迟到全 lane drain_idle=1 且距末信用 517 拍（≥512 settle 窗），重发时在途效应=**0**，两遍各 81 词相等，DONE=1 / INT=1 / STATUS=iter1,busy=0,more=0,wait=0。
- **Gate C**（全系统 lint，full_system_all.f 全 94 队列 + 引擎全量）：**0 Error**（drain_idle/f2_* 新端口全连通）。
- **三关全绿 → bit#3 已交付 `public/f2fix_bit3_20261116/`**：job 7515（enode6）17:49→22:13 约 4h24m，鲜度闸 10 文件一次过；**setup_ws=+0.032 / hold_ws=+0.003，0 Errors**；bit md5 `850aead6`（71,552,106B）+ ltx `c47d27f0` 仍与 v16 逐字节同（探针集不动）。上板验收判据与回退说明见该目录 README.md。**F2_STATUS [18]=drain_wait 为本 bit 唯一 CSR 侧行为新增**；loop=1 路径与 bit#2 逐拍一致（drain 门不参与单遍）。

## 6. F2_STATUS（0x104）busy 位收尾行为（沿用前函，Gate B 实证）

| 位 | 语义 | 置/清 |
|---|---|---|
| [15:0] | iter 当前迭代号 | launch 清 0，每次重发 +1；收尾 = LOOP-1 |
| [16] | busy | launch 置 1，**中间迭代（含 WAIT_DRAIN 窗）恒 1**，末遍 batch_done 清 0（与 DONE=1 同拍域） |
| [17] | more | 静态函数 `iter+1 < LOOP`（与 keep 资格门无关） |
| [18] | drain_wait | 排空等待窗 =1，重发后清 0 |

收尾形态：`DONE=1` 且 `STATUS = iter(LOOP-1) / busy=0 / more=0 / wait=0`。**host 轮询建议用 DONE(0x024) + INT(0x004[15:8]，全 case 只计 1)**，busy 位适合做"launch 进行中"粗看。中间迭代期间 DONE 恒 0、INT 不计（B4 实证）。

## 7. §8 e2e 首发射挂死：收录

已录入 bit#3 排查项：ILA 探针组补 lane27 写口/qacnt 之外，增加 lmhead→matmul 首发射场景触发条件（板闲置 ~160s 后首个 matmul 发射，`INT=0x00040400`，第 5 个 DONE 停 30s 超时，err=0）。形态与 11-04 定案家族（逐 launch 掷骰）同族，修 loop>1 时一并排查。

## 8. 请 host 确认两项（不影响本裁定，影响 bit#3 排查范围）

1. **骰子 replay 形态里 store beat（lane25，qkvo 恰 1 拍，gr_base=0x70000000，逐 tile 步进 0x100——即 F2 stride 表 STORE=0x100 的由来）是否逐 tile 重推？** 形态② 能 PASS 暗示有重推（否则 128 tile 全写同一地址，输出区应为空洞+单槽）；若确有，则 e2e 接线版（§1 接法无任何重推）的层输出 0.5212 是**镜像驻留 + store 全写 tile0 地址**的双重断裂叠加。
2. e2e 接线版若要临时继续用作计时口径（不校验输出），请按本 §4 边界标注"load/store 断裂已知"。

---
*引用：《RTL反馈_F1replay不重读镜像_20261116.md》、《RTL修改需求_F1F2F3_20261114.md》§1、《RTL反馈_F1验收通过_F2开工_20261115.md》PASS-B/§7.4；代码：smi_iq_iic.v、smi_iq_inst_queen.v:263-291/587/616、ldb_ur_axi_conv.v:277/315-316/486-488；真流：f2_gate/qkvo_ldbaxi_beats.hex、qkvo_stbaxi_beats.hex。*
