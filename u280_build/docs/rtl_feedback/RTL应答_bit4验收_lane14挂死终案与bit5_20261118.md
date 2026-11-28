# RTL 应答 — bit#4 验收：lane14 跨 launch 挂死根因终案（VCS 1:1 复现两板签名）+ bit#5 构建交付

2026-11-18 · RTL 侧

**状态**: 请求 1+2 根因闭环（两板签名均在 bit#4 源树 VCS 复现，bit#4 的 root② 修复**不完整**而非未生效）· 修复 A/B 已过全门禁 · **bit#5 构建中（job 7674），完成后交付 public**

---

## 0. 对 bit#4 板测三项判定的总回答

| 板测项 | 本函结论 |
|---|---|
| ① loop>1 核心（B/D 组，lane14 挂死） | **根因定案**（§1-§2）：root② 修复不完整——只回卷 rd 不回卷 wr，keep=1 时驻留数据与 ds_t 并发健康重供交叉产生指针交叉 → 尾词误弹 → fifo_empty 永假 → rdi_done 永不置位。**两板签名（union 0x00010001 / K14 0x00030000）均已在 VCS 用 bit#4 源树 1:1 复现**；bit#5 修复后同一矩阵全绿 |
| ② loop=1 回归 PASS | 与根因一致：单遍无重发/无并发重供，fix#2 的缺陷域不触及 |
| ③ C 组（host 探针 bug 自纠） | 接受撤回；stride 通路 RTL 侧核查干净（§4，Gate H） |
| §2.3 疑点 root② "疑似未生效" | **已生效但设计不完整**（§1.3）：预测的"未修签名"与新缺陷族签名位相同、机制不同——位相同是因为两者都在 iter=1 挂死且 f1_hold 置位，但内部指针状态完全不同（未修=空 FIFO 卡取指；bit#4=**指针交叉** wr<rd 尾词过冲） |

## 1. 请求 1：root② 为何板上"疑似未生效" —— 复现实验定案

### 1.1 Gate I：bit#4 源树 1:1 复现板测两签名

新建 Gate I（`f2_gate/tb_f2_gateI.v`）：真 `smi_ctrl_regs` + 真 `smi_iq`（lane14=EXTRA_DATA 唯一 lane + lane93=CRI 驱动 lane 对照）+ **真 `smi_ds_t`**（板上 lane14 数据源，smi_top 实证 `u_ds_t.data_out → IQ14.wrd`）+ CRI/CRD 回放驱动。这是本轮与此前所有门的本质差异：**lane14 的数据源按板上拓扑建模为并发重供流，而非一次性预推**。

关键洞察（供数拓扑）：lane93 在计算 stage 的 active 掩码内 → 每次 LOOP 迭代/每次 launch 重发，lane93 程序重执行 → CRI 流重放 → ds_t 每**迭代**重新转置供给 64 词。keep=union 时 lane14 与 lane93 同批重发，故 lane14 数据 FIFO 在重发取指的同时**必然**有并发写者。

### 1.2 pre-fix 复现矩阵（bit#4 源树，VCS 2026-11-18）

| 变体 | 供数相位 | 结果 |
|---|---|---|
| **U,SUP=0**（union：keep={14,93}, LOOP=2，**健康全量重供**，快供 LAT=20） | 快 | **挂 @launch1 iter=1，STATUS=0x00010001，f1_hold=1** —— dFIFO{dwr=64, drd=65}：**指针交叉（wr<rd）**，尾词被误弹（rd 过冲 1）＝**union 板签名逐位复现，且供数链完全健康** |
| U,SUP=1（+drain 窗杂散词+短供） | 快 | 挂 @同签名（dwr=33/drd=33，杂散词经 r_data_new_push 回卷计数） |
| U,SUP=3（+卡死会话 T0 无 T1） | 快 | 挂 @同签名（交叉形态 dwr=64/drd=65） |
| **K,SUP=0**（K14：单 lane14 keep_all=TRUE LOOP=2，三连 launch，慢供 LAT=160） | 慢 | **3 launch × 2 iter 全 CLEAN** —— 自愈循环：每迭代 done 后供数尾词把 dwr clobber 到 ~3，下一迭代追新供完成（板上偶发通过的解释） |
| **K,SUP=2**（慢供 + 批间隙 2 词残留） | 慢 | **launch1 完成，launch2 挂 @iter=0，STATUS=0x00030000（busy=1 more=1）** —— dFIFO{dwr=130, drd=65}：残留词+新供叠加 130，尾词在"恰好排空"窗口竞态误弹 ＝ **K14 板签名逐位复现（首过次挂、LOOP 无关）** |

**两板签名全部在 bit#4 源树确定性复现。root② 已在 bit 内（构建时 pin md5 已验），问题是修复设计本身不完整。**

### 1.3 根因机制（pre-fix）

bit#4 fix#2 的三件事：① done 清零改 keep 门控；② **只 rd 在 rdi_start 回卷**；③ r_data_new_push 覆盖写。它修好了 v16 时代"每 done 无条件清零导致重发时 FIFO 恒空卡取指"的病，但**顺手拆掉了 v16 每 done 清零隐式承担的垃圾回收容差**，却没有补回来：

```
重发取指：rd→0，重消费驻留词（wr 保持 64）
同时 ds_t 并发健康重供：首个新词命中 r_data_new_push（上个 rdi_done 置位）
  → wr 由 64 跳到 1（写槽 0）——驻留词被孤儿化在 wr/rd 交叉区
→ w_data_mem_empty = (wr==rd) 恒假
→ 服务门的尾词豁免只豁免"空 FIFO"不豁免"交叉"→ 尾词照弹 → rd=65 过冲
→ w_siq_jump_end_drain（要求 fifo_empty）永不满足 → rdi_done 永不置位
```

供数相位（供数时延 vs 取指速度）决定落点形态，这解释了板测形态分布：
- **快供**：首个重发即交叉挂死 → union 形态（stage_2 挂 @iter=1，全 52 lane 并发时供数相位快）；
- **慢供无残留**：自愈循环全过（偶发通过的板次）；
- **慢供+批间残留词**：下一发射尾词竞态挂死 → K14 形态（单 lane14 时供数相位慢，首过完成、次挂 @iter=0，与 LOOP 计数无关——残留按 **launch** 累积）。

板上 ILA 静息现场（q27_issue=0x100fb 等、全探针零翻转）与此吻合：挂死点 lane14 取指 FSM 停滞，无新词供给也无 done。

### 1.4 为什么预测签名与实测一致

README 预测的"root② 未修形态"（iter=1 挂）与 bit#4 新缺陷族签名位相同——两者都停在 iter=1、f1_hold=1，但内部完全不同：未修=空 FIFO 卡取指（v16 病灶）；bit#4=**指针交叉**（wr<rd）。签名不可区分，Gate I 靠 dFIFO 指针值区分定案。

## 2. 请求 2：lane14 跨 launch 残留累积 —— 修复设计（bit#5 改动面）

### 修复 A（`smi_iq_inst_queen.v` fix#3，主修复）：launch 级双指针垃圾回收

dwr 也在 rdi_start 回卷 0（drd 已有）——每次 launch/迭代重发脉冲把 wr/rd 一并归零：

- 取指与重供都从槽 0 干净起步，**指针交叉在结构上不可能**；
- 批间/迭代间残留词按 launch 粒度回收（恢复 v16 每 done 清零的容差语义，但粒度放宽到 launch，不破坏 keep 跨迭代 W 常驻——迭代内驻留配对语义不变）；
- keep=0 路径 wr 本已在 rdi_done 清零，新分支冗余无害，**v16 单遍行为逐位不变**；
- r_data_new_push 从此完全冗余（保留作护栏）。

**配对契约（已在 TB 修正后写入门禁）**：lane14 数据源 = ds_t 并发重供（每迭代 64 词全量），非 host 驻留数据。Gate E/G 的 lane14 模型已从"一次性预推"（bit#3 时代无 ds_t 抽象）升级为按 rdi_start 重供的板上拓扑模型——**这两个门的 lane14 原模型在 fix#3 下必挂，属模型伪影非 RTL 回归**（详见 §3 门禁说明）。

### 修复 B（`smi_ds_t.v` + `smi_top.v` 接线 fix#4，卫生加固）

ds_t 新增 `session_abort` 端口，绑 `csr_rdi_start && rdi_active_en[14]`：上一 launch 中断留下的半开会话（T0 已发 T1 未发，slot_en 已占）在 lane14 重发时丢弃——否则下一个 T0 误配成旧组的 T1，**8 个陈旧 beat 交织进新流**（数据新鲜度破坏，非独立挂死源）。健康流中会话在 hi_out_last_beat 早已关闭（早于 rdi_done），abort 恒为空操作。

### post-fix Gate I 矩阵（修复后全绿）

| 变体 | pre-fix | post-fix |
|---|---|---|
| U,SUP=0（union 健康快供） | 挂 0x00010001（交叉 64/65） | **CLEAN**（iter=1 done=1 hold=0，dwr=64/drd=64） |
| U,SUP=1（杂散词+短供） | 挂（dwr=33） | 挂（**dwr=32——杂散词已被回收**；残余挂=纯欠供 32 词，RTL 不能无中生有，诚实挂。板上 fabric 每 iter 固定 64 词，此形态板上不存在） |
| U,SUP=3（卡死会话） | 挂 | **CLEAN + stale_cnt=0**（fix B 生效，会话擦除后配对干净） |
| K,SUP=0（慢供自愈） | CLEAN | CLEAN |
| K,SUP=2（批间残留） | 挂 0x00030000（130/65） | **CLEAN ×3 launch，residue_cnt=0**（残留全回收） |

## 3. 全门禁回归（bit#5 源树，2026-11-18 全绿）

| 门 | 内容 | 结果 |
|---|---|---|
| Gate A | iic 单元金样 | TB_PASS ✓ |
| Gate B | ctrl_regs 单元（含 keep/LOOP/iter 语义） | TB_PASS ✓ |
| Gate C | 全系统 elaboration（含 smi_top 新接线 + ds_t 新端口，101 文件） | 0 Error ✓ |
| Gate D | loop 系统级 VARIANT=1（当前树） | TB_PASS ✓（VARIANT=0 为冻结前缀 `pref/smi_ctrl_regs_pref.v` 对照源演示，非当前树门） |
| Gate E | 52-lane drain_wait 活锁门 | GATE_E_NO_REPRO ✓（lane14 已升级为按迭代重供模型：原一次性预推模型在 fix#3 下必挂——按约定每次 launch 回收 FIFO，模型伪影非回归） |
| Gate F | 冻结前缀 queen 对照 | N/A（冻结快照，非当前树门） |
| Gate G | K14/union2 多 launch ×3 | 双模式 GATE_G_NO_REPRO ✓（lane14 重供模型 + keep=0 lane 每次 launch 前重推：原 K14 模式挂点是 lane15 程序被消费且 TB 只重推一次的 host 契约违例伪影，pre/post-fix 同签名，与 lane14 机制无关） |
| Gate H | stride 补丁链 3 变体 | GATE_H_PASS ×3 ✓ |
| Gate I | 板签名复现/修复矩阵 | pre-fix 2/2 复现 → post-fix 4/5 CLEAN（U1=合成欠供诚实挂）✓ |

**Gate E/G 修改说明**（诚实披露）：两门的 lane14 数据模型从"一次性预推 65 词"升级为"每次 rdi_start 后重供 65 词"（板上 ds_t 拓扑）。原模型下 fix#3 必挂（launch 回收后无供数）——这不是回归，而是 fix#3 契约的直接推论；模型修正后两门全绿。Gate G K14 模式同时补了 keep=0 lane（lane15）的每 launch 程序重推（host 契约：keep=0 lane 程序被消费须重推）。

## 4. 请求 3：SB/SZ/SS 加法落点 —— RTL 补丁链逐词核查干净（Gate H）

Gate H（真 qkvo 65 拍流 + 双 launch × LOOP=2 + lane27 双独立地址探针逐词对账）三变体全 PASS：

- 探针 A（iic 提交拍，取补丁后微地址）+ 探针 B（引擎口 cru27 gr_base）双通道；
- 4 个迭代槽（L1it0/L1it1/L2it0/L2it1）× 81 词/迭代逐词吻合：地址 = min(beat) + fire×INC + it×stride[组]，组 = (beat-1)%4（A 不补 / B 补 SB / zp 补 SZ / scale 补 SS）；
- **跨 launch 归零**：launch B 的迭代 0 全部回落 base+0（无跨 launch 泄漏）；
- 三变体：SB=SZ=SS=0x10000 全档 / 三值互异（0x10000/0x4000/0x2000）/ REPUSH=0，全 PASS。

**结论：RTL 侧 stride 补丁链干净**——补丁按迭代号线性步进、加在 A 之外的 B/zp/scale 组微地址上、launch 边界正确归零。板测"非零即全错、两遍同值、非步进"形态在补丁链之外。结合板测零 stride 全对（loop 机制本体+store 步进正常），bit#5 板测建议先验 lane14 修复（loop=2 全 mask 应过），**lane14 修复过桥后 stride 需在干净复位的 55-lane（union−14）形态重测**——若仍错，再立新案查镜像布局与读通路（host §3 的错值身份判别已排除寻址置换类，指向读数据被带坏，需结合 B/zp/scale 镜像实际摆放对账）。

## 5. 请求 4：ILA bit37 与 F2_STATUS iter 语义

- **`dbg_smi_lane_dyn[158:0]=0x200000000` 是 bit 33 置位**（hex 数位误读：0x2_0000_0000 = 2^33，非 bit 37）。**bit33 = `iq_f1_hold[14]`** —— lane14 的 f1 取指保持标志。与挂死病灶 lane14 完全自洽：**该位置位本身就是"lane14 挂在取指保持"的直接证据**，不是 lane37 或额外异常。
- **F2_STATUS[15:0] iter 字段 = 最后一次完成迭代的 0 基序号**（= 完成迭代数−1）。DONE 后驻留 LOOP−1 是正常收尾读数（LOOP=2 完成后 iter=1），不是异常。挂死时读数即"已完成迭代数−1"：union 挂 @iter=1 = 第 1 遍完成、第 2 遍进行中；K14 挂 @iter=0 = 该发射第 1 遍未完成。与 §1.2 复现值逐位一致。

## 6. bit#5 构建与交付（已完成）

- **job 7674**（enode6，`f2fix_bit5`，2026-11-18 14:52→18:42，~3h50m）：**setup_ws=+0.033 / hold_ws=+0.003，DRC 0 Errors**；11 文件 md5 鲜度闸一次过（防 NFS 陈旧白跑），构建脚本 `u280_debug/run_build_f2_fix3.sh`
- **改动面（vs bit#4）仅 3 文件**：
  - `smi_iq_inst_queen.v`（fix#3：dwr rdi_start 回卷）md5 `47d90872…`
  - `smi_ds_t.v`（fix#4：session_abort 端口+会话擦除）md5 `26946c6b…`
  - `smi_top.v`（u_ds_t 接 `.session_abort(csr_rdi_start && rdi_active_en[14])`）md5 `5d58a4a8…`
  - dispatcher/dly_queen/iic/smi_iq/ctrl_regs 保持 bit#4 逐 md5 相同（e69657e6/7265e735/054748ec/434bb8cd/88886c1e）
- **已交付 `/ic/project/IPSet/public/f2fix_bit5_20261118/`**：
  - bit **md5 `a09cbdefca51fc5e24fe81b92643e040`**（71,516,842 B）
  - ltx **`c47d27f0…`** 与 v16/F1/F2/bit#2-#4 逐字节同（探针集未动，调试视图不变）
  - README（根因/改动面/验收判据/回退）
- routed_dcp 在 `u280_debug/build/impl_ila/top_routed_ila.dcp`（体积未入 public）
- 回退位：`f2fix_bit4_20261117/`

## 7. bit#5 验收判据建议

1. **loop>1 核心（原 B/D 组四连发）**：keep=union + LOOP=2 qkvo N=128 → 期望 DONE、STATUS 终态 0x00000001、输出 vs 金样误差与单遍同量级；重点看原挂点 stage_2（union 形态，bit#4 挂在首个 loop 发射）；
2. **单 lane14 定向（原 K14 判别脚本）**：keep=1<<14 + LOOP=2/3 连发 → 期望全部 launch DONE（bit#4 挂在第二次发射 stage_4 @0x00030000）；
3. loop=1 回归：v16_decode_selftest 10/10 + add 2/2（预期不变，改动面 keep=1 生效域）；
4. stride：lane14 过桥后在干净复位板上重测 55-lane（union−14）非零 stride 档（若仍错立新案，RTL 补丁链已证干净）；
5. C 组干净板复测（bit#4 验收时已 PASS，保持观察）。

## 8. 请求 3 之外的板上数据再解读（bit#4 报告数据自洽性核查）

- K14 "首过次挂、LOOP 无关"：与残留按 launch 累积（而非迭代）一致——Gate I K,SUP=2 launch2 挂（dwr=130=64+64+2 残留叠加）逐位复现；
- union "PHASE=1 使挂点从 stage_2 漂到 stage_4"：PHASE 改变 pacing → 供数相位变化 → 落点从快供形态（交叉挂死）漂到慢供形态（残留挂死），与根因机制的相位依赖自洽；
- union LOOP=3 轨迹 0x00000002→0x00030001：先按迭代自愈推进到 iter=2 再交叉挂死，同族。

---
*RTL 侧 · 2026-11-18*
