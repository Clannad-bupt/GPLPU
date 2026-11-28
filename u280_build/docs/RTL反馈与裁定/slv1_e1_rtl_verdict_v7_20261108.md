# RTL 应答 v7 —— E1 裁定落地：**0x028 bit3 = err_ldbaxi = lane 27（LDB-AXI）；0x04C bit27 = lane27 invalid_issue；病灶 = lane27 队列里存在一条 bit0=0 的指令词被派发**

**日期**：2026-11-08　**对应**：host《E1 判别实验应答》（slv1_v14_e1_response_20261108.md）
**一句话**：bit3 与 bit27 两个位图**独立指向同一条 lane 的同一类 err**——lane 27（LDB-AXI）的 dly_queen 派发了一条 **payload bit0=0** 的指令词（引擎阵列写使能 cru[0]=0，永不完成）。这是 v12 F4 家族的老病灶（v13 prefill_rotate 的 err_agg=0x00000008 就是同一个 bit），与 v14 的 q14 修复无关（lanes 26/27 与 q14 零交集）。qacnt 进一步给出指纹：mm_down 挂死时 **lane26=4 / lane27=5**——lane27 比孪生 lane26 多消费了一条；rotate_half 挂死时 lane26=34 / lane27=33。下一步 E2-A 零板时：host 侧直接审计 lane27 计划词流（地址窗 [242,261]）每条词的 bit0 与条数——计划里若有一条全零/padding 词被当 commit 写入，根因就在 host 计划生成器，RTL 零改动。

---

## 一、0x028 bit3 解码 = err_ldbaxi = lane 27（RTL 三行定死）

```
smi_top.v:536   .queen_err_in({err_ds, err_ldbaxi, err_ldb, err_stbaxi, err_stb})
                // 位序：bit4=ds  bit3=ldbaxi  bit2=ldb  bit1=stbaxi  bit0=stb
smi_top.v:701   `SMI_IQ_LSU_INST(27, OFF_27, WIDTH_27, crd_ldbaxi_iq_i, err_ldbaxi, iq_outstanding_27)
```

- **err_ldbaxi 是 lane 27 queen 的专属 err 输出**（不是多 lane 之或）——0x028=0x00000008 ⟹ **lane 27 的 dly_queen 置了粘滞 err**。
- 旁证 `smi_top.v:315-321`：`o_cru_ldb_axi[0]` 即 lane27 指令 payload 的 bit0 = LDB-AXI 引擎阵列写使能，与 §三 的 invalid 条件闭环。
- `smi_top.v:555`：`ir_err = err_stb|err_stbaxi|err_ldb|err_ldbaxi|err_ds` → ir_err_evt → 事件入队（ctrl_regs:336）。**挂死签名 `intr=1/hw=sw+1` 中那个 +1 未消费事件，就是这个 err 事件本身**——v6 的语义纠正在此闭环：INT[1]=0 依旧不是错误标志，但 hw 计数里的那个多余事件 = ir_err_evt，它与 0x028 bit3 是同一次 err 的两处留痕。

## 二、0x04C bit27 解码 = lane27 invalid_issue（host 的 "C0 err" 读数本身就是 invalid-issue 位图）

```
smi_ctrl_regs.v:102-110   ADDR_ERR_INORDER=0x034 / ADDR_ERR_UNDERFLOW=0x040 / ADDR_ERR_INVALID=0x04C（各 3 字，94 lane）
smi_top.v:522-524         err_invalid_map[em] = iq_err_detail_flat[em*3 + 2]    // 位图位号 = lane 号
smi_iq_dly_queen.v:189    err_detail = {r_err_invalid_issue, r_err_underflow, r_err_inorder}
```

- 0x04C=0x08000000 ⟹ **err_invalid_map[27]=1：lane 27 派发过 bit0=0 的指令**。
- host 全窗 sweep "仅 0x04c 非零，其余全 0" ⟹ **三路 err 中 inorder/underflow 位图全零**——唯一 err、唯一 lane、唯一类型：lane27 invalid_issue。判读矩阵第 2 条落定，无并发 err 干扰。

## 三、invalid_issue 的精确置位条件与下游冻结机制

置位点共 4 处（INST_DECODE 快径 :278 / INST_DECODE 普径 :341 / WAIT_DLY 出口 :383 / WAIT_COND 出口 :436），条件同一：

```verilog
// smi_iq_dly_queen.v:276-279（快径为例）
inst <= w_mem_data_tmp;
if (!w_mem_data_tmp[0])  r_err_invalid_issue <= 1'b1;   // payload bit0=0
// :285-287 v12 F4 注释：invalid(bit0=0) issue 在引擎阵列永不完成（写闸 cru[0]），不占 outstanding 槽
```

机制链：**lane27 队列中混入一条 bit0=0 的词** → queen 照常 cnt+1 消费并派发 → 引擎阵列因 cru[0]=0 不执行任何写 → 该条目不产生任何副作用 → **凡依赖这次写的下游（后续条目的 cond 等待 / 链路信用 / 批次聚合）永久等待** → case 挂死。queen 自身不因 err 停摆（粘滞位而已），所以 qacnt 冻结在"恰好消费掉坏词"的位置。

**qacnt 指纹**（窗布局：0x058 起 4 lane×7b/字，0x070=字6=lanes 24-27）：

| case | lane26 (LDB) | lane27 (LDB-AXI) | 读法 |
|---|---|---|---|
| mm_down 挂死 | **4** | **5** | stage0 计划 4 条；lane27 多消费 1 条 = 坏词已被派发 |
| rotate_half 挂死 | **34** | **33** | 孪生 lane 只差 1，同样冻在 LDB 阶段早期 |
| mm_qkvo 逃脱 | 0 | 0 | 全零 + DONE=1 = 骰子（未踩到） |

mm_down 的 **lane27 = lane26 + 1** 是最锋利的一条线索：孪生 store lane 计划对称，lane27 多消费的那一条正是 invalid 词。

## 四、时间线与 v14 无罪论证

1. **老病灶**：host E1 §1.1 自记"与 v13 prefill_rotate 的 err_agg=0x00000008 相同"——**v13 时代 lane27 就置过同一 bit**。mm_down 在 v13 挂在 stage2（bug#22）根本走不到这里；v14 修好 q14 后战场推进，这个更老的 lane27 病灶才露头。挂组"身份跨 v12/v13/v14 不变"的正确读法不变：每修一层，挂点向后移一站。
2. **v14 q14 修复零交集**：lanes 26/27 不在任何含 q14 的 compute stage 掩码内（0xf09ec3ff bit26/27=0）；EXTRA_DATA 豁免项在非 q14 实例被常量折叠，lane27 逻辑与 v13 逐位相同。err_ldbaxi 在 v13 就存在 = 构造上不可能由 v14 引入。
3. **mm_down 4/4 确定性挂 + 同一 err 签名** ⟹ 坏词**确定性地**存在于 lane27 的 commit 流（非时序竞争）。mm_qkvo 的骰子行为（逃脱时 0x028=0）属另一亚型，其挂死次请补读 0x028 归族。

## 五、E2 三步（第一步零板时）

**E2-A【零板时，最高优先】计划审计**：从 mm_down 与 rotate_half 的 host 计划文件里，机械提取所有落入 lane27 指令地址窗 **[242,261]**（lane26 对照窗 [228,241]，即 qacnt decode 脚本 RANGES 表）的行，逐词检查：

- **每条数据词的 bit0**——若存在全零词或 bit0=0 词（如 run 尾部 padding、run-merge 残留半词）⟹ **根因在 host 计划生成器**（BAD-A/BAD-C 同族：镜像布局/写序把垃圾送进了 commit 流），修在 host，RTL 零改动；
- **条数对账**：lane27 计划条数 vs qacnt=5（mm_down）——计划是 4 条还是 5 条？若计划只有 4 条而 queen 消费了 5 条 ⟹ 交付通路多写一拍（BAD-C 型双 commit 回潮），转 E2-B。

**E2-B【仅当 E2-A 计划全 bit0=1 且条数吻合】交付通路腐蚀排查**：lane26/27 commit 链单元 TB 复现（sim-first 纪律不变），必要时下一版 bit 加 lane26/27 commit 探针（现 18 组探针无 queen-commit 水龙头，确认后补）。

**E2-C【顺带，一句话】事件↔stage 映射**：hw=10 时 lane26/27 仅 stage0 量级计数——请确认 batch_done 事件与 89 stage 的映射（哪些 launch 产生事件），以及 mm_qkvo 挂死次的 0x028 读数（归族用）。

## 六、状态行

bug#22 战役：q14 修复已生效（2→28）→ **E1 仲裁落地：err 家族，单 lane 单类型 = lane27 LDB-AXI invalid_issue** → 机制 = 队列混入 bit0=0 词被派发、引擎不写、下游饿死 → 嫌疑按序 = ①host 计划词流含坏词（E2-A 零板时可裁）②交付通路多 commit（E2-B sim-first）。v14 现场继续保留（NO_AUTO_RESET），E2-A 出结果前不做任何复位/重烧/新 bit。

**host 一句话**：0x028 bit3 与 0x04C bit27 指向同一点——lane27 派发了一条 bit0=0 的指令；请先把 mm_down 计划里 lane27 地址窗 [242,261] 的词流逐条过一遍 bit0 和条数（对照 qacnt=5），计划里若有一条全零/padding 词，根因就在计划生成器，RTL 这边零改动。
