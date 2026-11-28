# slv1 BAD-A RTL 侧定案回复（2026-11-01）

- 回复对象：`slv1_store_bug_report_20261031.md`（§6 四问 + §13 三候选 + §14 激励复现请求）
- 证据台架：`slv1_iq_tb/`（smi_axi_wrapper + smi_axi_dispatcher + 真实 DW_axi_gs，VCS W-2024.09-SP1）
- 结论方：RTL 侧（weizhi.zhou）

---

## 0. 一句话定案

**RTL 的 ds1→IQ 写通路没有 bug。host 推的 34B / 153B 两段镜像在 Rev4 固定槽位布局下只覆盖字节 [0,153)，即槽位 0–18；STB@[196,209)、STB-AXI@[209,228)、LDB@[228,242)、LDB-AXI@[242,262)、VIN0/VIN1/VOUT0@[502,520) 这些字节从未出现在写流里 —— 访存/路由指令根本没被推进来。队列全空 → dispatcher 无 LDB/STB/VIN/VOUT 可发 → 主口零事务 → 零落点 BAD-A，全部 ILA 观测都是这一件事的必然下游。**

**修复在 host 侧镜像构造**：把每条指令放到它的 Rev4 固定偏移（= packer 时代 IQ 文件里每拍 `ADDR` 的天然布局）再下发，CSR/START 序列与现有完全一致，**不需要任何 commit/doorbell**。单元仿真已给出逐字节金样（§4）。

---

## 1. 机理：Rev4 槽位是固定偏移，不是顺序流

dispatcher（`smi_axi_dispatcher.v`，2026-09-07 起未变，v7/v8 同一份）按**字节区间**译码：窗口偏移 = AXI 地址 − 0x2_0000_1000，plane = 偏移[13:12]（步长 0x1000），槽位命中 = wstrb 覆盖区间与槽位固定区间相交、且当前 16B 块含槽尾字节即 commit。槽位表（由 `smi_iq_cru_widths.vh` 位宽推出，ceil(位/8) 逐槽紧排）：

| 槽 | 名称 | 字节 | 区间 | 槽 | 名称 | 字节 | 区间 |
|---|---|---|---|---|---|---|---|
| 0 | INTADD | 8 | [0,8) | 16–19 | UR-RD ×4 | 8 each | [124,156) |
| 1 | INT8TOFP16 | 6 | [8,14) | 20–23 | UR-WR ×4 | 10 each | [156,196) |
| 2 | FP16MUL | 7 | [14,21) | **24** | **STB** | 13 | **[196,209)** |
| 3 | FP16MUL_S0123 | 6 | [21,27) | **25** | **STB-AXI** | 19 | **[209,228)** |
| 4 | FP16MUL_S4567 | 7 | [27,34) | **26** | **LDB** | 14 | **[228,242)** |
| 5–13 | 其余 compute | 6–7 | [34,96) | **27** | **LDB-AXI** | 20 | **[242,262)** |
| 14 | SHIFTUP | 22 | [96,118) | 28–91 | RtoVR 6B each | 6 | [262+6(r−28),…) |
| 15 | SHIFTDN | 6 | [118,124) | **68/69/70** | **VIN0/VIN1/VOUT0** | 6 each | **[502,508)/[508,514)/[514,520)** |
| | | | | 92/93 | DS / SMI_DS_T | 10/6 | [646,656)/[656,662) |

全图共 662B。**含 VIN/VOUT 的 stage 镜像，其字节覆盖必须延伸到 ≥520；只写 [0,153) 的镜像在物理上不可能编程任何访存/路由槽位。**

对 §11 trace 的两段镜像：

- **34B = 槽 0–4 恰好**（8+6+7+6+7=34，槽 4 尾正好在 34）——所以 stage0 的低槽位 commit 正常，但这是"低槽位恰好连续"的巧合，不代表格式正确；
- **153B 连槽位边界都不是**（槽 18 尾=148、槽 19 尾=156；153 落在槽 19 中间）——它不仅够不到高槽位，连自身尾部都是残缺的：槽 19 会被 commit 成一条缺 3 字节的垃圾指令。

## 2. 为什么 ILA 的"零响应"列恰好全在 blob 覆盖之外

v8-H 全列扫描里零翻转的探针，逐一对照槽位表：

| 探针 | 依赖 | 所需字节 | 在 [0,153) 内？ |
|---|---|---|---|
| `iq_vld25` / `iq_vld27` | 槽 25/27 commit | [209,228) / [242,262) | ✗ |
| `iq_wri_vld_68_70` | 槽 68–70 commit | [502,520) | ✗ |
| `iq_en_68_70` = 0 | host IQ_EN 掩码 | —— | host 掩码与其不完整镜像自洽（68–70 压根没使能） |
| `cru_ldbaxi_v` / `cru_stbaxi_v`（v8-C） | 槽 27/25 指令派发 | 同上 | ✗ |
| `cru_vin0/vin1/vout0`（dicefix #1/#3） | 槽 68/69/70 派发 | [502,520) | ✗ |
| `ldb_arvalid`（v8-D）/ `stb_awvalid`（dicefix #2） | LDB/STB 引擎有令可发 | 同上 | ✗ |
| `err_*` 全 0 | 有事务才有错误 | —— | 从未发事务，自然无错误 |
| DONE/INT 照发 | 完成判据=每个**使能**队列取空；空队列 `addr_cnt(0)≥wr_cnt(0)` 立即完成（`smi_iq_inst_queen.v`） | —— | 设计内行为 |
| `rdi_start` 每 stage 起 | START 触发定序器，不依赖队列内容 | —— | 设计内行为 |

§12 小注说"vld25/27 与 68_70 未必覆盖实际占用槽位，单凭它们为 0 不足定罪"——现在可以升格为**确定性结论**：不是"未必覆盖"，而是**这两段 blob 在槽位表下物理上不可能覆盖**。"写进了门、拿了 B 响应，然后像倒进了空桶"的精确解释：桶是按固定格口分料的，料倒错了格口（只倒了前 19 格），后面 75 格自然是空的。

## 3. 逐条答复 §13（三个候选）

1. **"ds1 的 0x1xxx 窗写译码/转发没接上" —— 否，仿真否证。** 用 §11 实测 beat 形态逐字节重放（34B：2 全拍 + 尾拍 wstrb=0x0003；153B：64+64+25，尾拍 wstrb=0x01FF），wrapper→dispatcher 全部正确 commit（槽 0–4 / 0–19，`q_addr_cnt` 逐槽计数正确）。B 响应正常、无挂死。写通路按规格工作。
2. **"契约缺一环，是否需要 commit/doorbell" —— 不需要任何额外动作；缺的是镜像内容。** 契约就是：**指令字节落在它的 Rev4 固定偏移**。当前 host 镜像缺失全部高偏移段。修法见 §5，半天够。
3. **"槽位 valid 仍等 packer 时代语义" —— 否。** packer 删除后 commit 是当场发生的：wstrb 命中槽位区间 + 拍块含槽尾即 `iq_wri_vld` 拉起（TEST1/2/3 全部是"写即 vld"，无任何 staging 状态机参与）。0xF00–0xF20 已物理消失，CAP 读 0 即是证明。

## 4. 仿真证据（§14 激励复现请求的交付）

台架：`slv1_iq_tb/tb_slv1_iq.sv` + `run_vcs.sh`（wrapper + dispatcher + 真实 DW_axi_gs，非行为模型）。

- **TEST1 = §11 run1 的 34B**：`IQ_WRI_VLD slot=0..4` 依次 commit，与"槽 0–4 恰好 34B"的预测逐拍一致；
- **TEST2 = §11 run2 的 153B**：commit 槽 0–19（槽 19 为残缺 commit，原因见 §1）——**板上能 commit 的就这些，其余 74 个槽位永远空**；
- **TEST3 = Rev4 稀疏金样**（给 host 的验收图样）：
  - 段 `[196,262)`（5 beats @0x10C0，首拍 wstrb=FFF0、末拍 003F）→ **槽 24/25/26/27 全部 commit**；
  - 段 `[502,520)`（2 beats @0x11F0，FFC0/00FF）→ **槽 68/69/70 全部 commit**；
  - plane-1 段 @0x20C0 → 槽 24 再次 commit，`iq_wri_addr={plane1,row1}`，plane/行 寻址正确；
  - 阴性对照：槽 23（[186,196)）被精确 wstrb 排除，**未误 commit** —— 段间 gap 不会误伤邻槽。

完整 log：`slv1_iq_tb/sim.log`（VCS 直接可重跑：`cd slv1_iq_tb && bash run_vcs.sh`）。

## 5. host 侧修法（契约定义）

**每 stage 一轮 push→START→等 DONE 不变；变的只是镜像字节布局：**

1. 对该 stage 程序里的**每条指令**，把它的字节放到 `plane_base + SLOT_OFFSET[槽位]`（SLOT_OFFSET 见 §1 表；这正好就是 packer 时代 IQ 文件里每个 beat 的 `ADDR` 减窗基址 —— **文件本身就是稀疏布局的，按 ADDR 放即是正确答案**）；
2. 每条指令的**全部字节必须写齐**（wstrb 覆盖到槽尾字节），残缺字节会被 commit 成垃圾指令（153B 的槽 19 就是实例）；
3. 未用槽位的字节**不要写**（推荐精确稀疏段下发，段可任意合并 burst）；若要省事全段平铺 [0, max_used_byte)，gap 槽位会被 commit 成垃圾 —— 仅当 IQ_EN 掩码保证排除全部未用槽位时才安全，**不推荐**；
4. IQ_EN 掩码 = 镜像实际编程的槽位集合（当前 v8-H 里 `iq_en_68_70=0` 说明掩码已经与残缺镜像自洽 —— 这本身即是镜像缺段的旁证）；
5. 自检方法：推完后用 ILA 触发 `iq_wri_vld_68_70`（或 `dbg_smi_iq_vld25/27`），应在**推送窗口内**打中；START 后 `cru_ldbaxi_v` 应打中；哨兵探针应 PASS。

## 6. 逐条答复 §6（报告第一部四问）

1. **主口复位/时钟/仲裁来源不变**；dicefix 相对 wrfix 只动了两处：cfg_rst 1 拍→16 拍拉伸（CSR/队列复位域）+ STB residue 缓冲 saccept 门控（重放陈旧字节病，与本案无关）。主口"全向瘫痪"不是被钳死，是**无令可发** —— LDB/STB 指令从未进队列。
2. **DONE 为什么不校验 LDB/STB 完成**：完成判据 = 每个使能队列各自取空（`done = addr_cnt≥wr_cnt & FIFO empty`），空队列在触发后立即完成。设计如此；§7.6 的"DONE 前主口事务计数>0"断言建议采纳，应加在**全系统仿真台架**（ipset smsim）层面，下版 bit 前落地。
3. **`cru_vin0/vin1` 语义**：槽 68/69（VIN0/VIN1）指令被 dispatcher 派发时向 SMC 广播的 CRU 路由脉冲。v7 有是因为 v7 镜像写了 [502,520)；v8/dicefix 无是因为镜像够不到。
4. **端到端仿真**：ipset smsim 有全系统 LDB→compute→STB 用例（五算子回归全 PASS 含 sub/v422）；本次另补了本单元台架按 §14 逐字节重放 host 流。

## 7. 关于 wrfix 1/6 "PASS"（历史疑点的销账）

wrfix 矩阵第 1 烧紧跟在 v7 全好 PASS 之后：HBM out 窗里还是 **v7 刚写下的正确结果**（重烧 bit 不清 HBM），而该矩阵跑在哨兵探针**之前**（老审计脚本不先写哨兵），比对 out 窗 == 期望值 → 假 PASS；第 2 烧起老脚本每次烧后自向 0x2000 写随机字节（已定案的自污染），之后全 BAD。所以从来不存在"配置骰子"：每一次烧录下 host 推的都是同一份缺高段的镜像，BAD-A 是**确定性**结果。dicefix 5/5、v8probe 2/2 与本文机理完全一致。

## 8. 后续（RTL 侧可选项，均不阻塞 host 修复）

- §7.6 断言（DONE 前本 stage 主口事务计数 > 0）加入 ipset 全系统台架 —— 这类"空转 DONE"以后在仿真里直接现形；
- 可选诊断：dispatcher 加"已 commit 槽位 bitmap"只读 CSR，host 推完自检 —— 下版 bit 再议，本版不动 RTL（写通路已被仿真证明无 bug，改它只会引入新风险）。

---

# 附录 A（2026-11-01 晚）：保序追加模型 RTL 验收 + 64B 分块中段续写病（BAD-C）

针对 host 新版 `u280.py`（11-01 17:06，保序队列追加模型）的 RTL 侧复核。追加模型**本身被 RTL 完全接受**（TEST5）；但 `_slv1_flush_iq` 的 **64B 分块会制造"块内续写"，这是 dispatcher 原理上不能处理的唯一一种写形态**（TEST6 实证）。只要任一合并 run 超过 64B，新代码仍会失败。

## A.1 TEST5：追加模型全项通过（paced + 跨事务形态）

| 形态 | 结果 |
|---|---|
| 同址追加（LDB-AXI @0x10F2 两段、VIN0 @0x11F6 两段） | 每段恰好 +1 条队列项，commit 数据各自正确（…1aaaa…/…1bbbb… 分明） |
| 指令跨事务分裂（头拍 @0x10F0 一事务、尾拍 @0x1100 另一事务，中间 idle） | 恰好 1 commit，装配正确 —— **prev_data 跨 idle 保持**（idle 只清 last_gif_addr），整拍边界分裂安全 |
| 事务边界幻影 beat（dispatcher 注释 244-256 行的 wrapper 1 拍滞后） | **不存在**：当前 wrapper/DW_axi_gs 每拍只呈现一次、地址数据同拍对齐，idle 复位 last_gif_addr 无幻影 commit。该注释为陈旧记述 |

结论：追加/同址/整拍分裂/多段合并 —— 全部正确，无误伤、无幻影、无丢项。

## A.2 TEST6：64B 分块中段续写 = 双重垃圾 commit（实证）

`_slv1_flush_iq` 合并 run 后 `seg[pushed:pushed+64]` 从 **run 起点** 切 64B（u280.py:1053-1062）。run 起点几乎从不 16B 对齐（如 0x10C4、0x10F2），故切块边界落在 **16B 块正中间**，边界所跨的块被**写两次**。dispatcher 的装配窗是纯拍序 {当前拍, prev, prev_prev}、**不认地址**，commit 规则是"首个携槽尾块的拍即 commit"——块内续写必然出错：

**LSU 形态**：STB+STB-AXI+LDB+LDB-AXI 四槽紧排 = [196,262) = **66B run** @0x10C4 → 64+2 切块：
- chunk1 末拍 @0x1100 wstrb=**000F**（只覆盖 [256,259]，槽 27 尾字节 [260,261] 尚未写）→ 槽 27 **提前 commit**（row4），实测数据 `…4a1a1…` —— 尾字节取自 wstrb=0 lane 上的总线垃圾（0x04）；
- chunk2 @0x1100 wstrb=**0030** → 槽 27 **再次 commit**（row5），实测数据 `…a1a1…` —— 装配窗 prev_data 指向 chunk1 末拍（idle 不清 prev_data），头字节 [242,255] 取自错误的块。
- **两次 commit 都是垃圾，队列进 2 条错指令**；对照 TEST3 同区间单段写 = 1 次 commit 数据正确。

**RtoVR 形态**：单块槽 38 [322,328) ⊂ 块 0x140，同一块被 003F/0FC0 分两次写 → 槽 38 **commit 两次**（各只有一半 lane 有效），且第二拍 wstrb=0FC0 覆盖 [328,331] **误 commit 邻槽 39**。

## A.3 契约补款（host 必须遵守）

1. **同一 16B 块在一个 stage 装载期内只能写一次** —— 块内续写（先写低半、再写高半）被禁止；
2. 指令允许跨事务分裂，但**只能裂在 16B 块边界**（TEST5 已证安全）；
3. 追加、同址重写、多槽合并 burst —— 均不受限。

## A.4 host 修法（免重打 bit，一处判断）

run 合并封顶 64B，永不让切块循环真切：

```python
# u280.py _slv1_flush_iq 合并循环（1047-1051 行）改为：
for start, payload in img:
    if (runs and start == runs[-1][0] + len(runs[-1][1])
            and len(runs[-1][1]) + len(payload) <= self._slv1_chunk):
        runs[-1][1].extend(payload)
    else:
        runs.append((start, bytearray(payload)))
```

单条指令最长 22B（SHIFTUP）< 64B，封顶永不断指令；每个 run 一次 pwrite 完成，"1422B 挂桥"约束自然满足（run ≤64B）。

## A.5 RTL 可选加固（下版 bit，不阻塞）

- commit 条件加尾覆盖：`wstrb_hi >= (E_i mod 16)` → 消除提前 commit（chunk1 那一条）；
- 窗口加地址标签：存 prev_addr/prev_prev_addr，commit 时校验 `prev_addr == boff16-16`，失配置 `bad_addr` 只读 CSR —— 把块内续写从静默垃圾变成可检测错误。**注意：块内续写在拍序窗口模型下原理上不可纠正（字节已流走），RTL 只能检测，根治必须在 host 守 §A.3。**

## A.6 对 host 注释的两处勘误（不影响其代码结构）

- "Rev4 直推路径按每笔事务×触及槽追加一个队列项" —— 实际规则是**携槽尾块的拍** commit：一事务可 commit 多槽（TEST3：5 拍事务 commit 4 槽），只写槽头的事务 commit 0 次（TEST5 分裂案头拍所在事务无 commit）；
- "段内 ≤64B 分块（…64B 实证安全）" —— 64B 长度安全，**从非 16B 对齐起点切 64B 不安全**（§A.2）。

---

# 附录 B（2026-11-01 深夜）：bug#22 跨 case 挂死 —— 静态审计结论 + 同 bit ILA 判别方案

针对 host bug#22（decode_rsqrt×2 → prefill_rsqrt stage_0 挂起，DONE=0、IQ_EN=0xc000000，复现 2/3，剂量效应）。RTL 侧完成了 DONE 全链路的复位覆盖静态审计；结论是 **host 的"commit/pop 指针跨 reset 残留"假说不成立**（§B.1 逐条证明），残留只可能活在两个非复位域之一，或根本不是残留而是历史相关概率的竞态（§B.2）。判别只需 v8probe 现有探针，不必重打 bit（§B.3）。

## B.1 host 假说的否定：cfg_rst 覆盖全部逻辑状态（逐条枚举）

`smi_rst_n = rst_n & ~cfg_rst_ext`（smi_top.v:244，cfg_rst 已拉伸 16 拍）覆盖：

| 模块 | 关键状态 | 复位 |
|---|---|---|
| smi_axi_dispatcher | q_addr_cnt[93:0]、装配窗 {gif,prev,prev_prev}、last_gif_addr | smi_rst_n ✓（另有 axi_addr_clr 上升沿兜底清 q_addr_cnt） |
| smi_iq_inst_queen ×94 | r_wr_inst_cnt、r_siq_base_addr、r_rdi_start_wr/rd_cnt、指令 RAM 写指针 | smi_rst_n ✓ |
| smi_iq_dly_queen（24-27/92） | r_executing_inst_cnt（outstanding）、r_crd_inst_cnt、err | smi_rst_n ✓ |
| smi_iq_lsu_complete | FSM 状态、rdi_done_out | smi_rst_n ✓ |
| smi_iq_iic / ds_t | fetch/分发状态 | smi_rst_n ✓ |
| smi_ctrl_regs（glue） | start_q、active_en_r/sid、done_bitmap、smi_iq_done_r、glue_busy | cfg_rst_pulse 自清 ✓ |

`smc_rst_n = rst_n & ~o_cfg_rst`（aiacc_top_f.v:1916）覆盖 u_smc/u_smc_more **全部引擎**：LDB/LDB-AXI conv FSM（r_ldb_current_state 等）、字节计数、residue 计数、credit 合并槽（r_upstream/current_smc_ldb_busy[3:0]）、STB 全同。

RAW rst_n 仅有的三处，逐一排除：

1. **smi_axi_wrapper**（必须活着收 CSR）：pending_resp_cnt 失衡的症状是 pwrite 挂死，与"指令已入队、CSR 读回正常、软复位可恢复"矛盾；
2. **CRU 输出寄存器**：每拍自清（`iq_inst_vld ? inst : 0`），无残留可言；
3. **AXI 互联 / HBM 控制器**：在我们 RTL 之外，见 §B.2-R2。

**结论：芯片内不存在任何能跨 reset_smi 累积的 commit/pop/深度/outstanding 计数器。"跑 2 个 case 后判空/判满误判"在逻辑上不可能。**

## B.2 剩余候选机制（按可能性排序）

挂死签名 = DONE=0 + IQ_EN 保持 + 无 err + 软复位可恢复 = **某条使能队列的 credit 永远没回来**（lsu_complete 卡 WAIT_DRAIN）或 **指令根本没被 pop**。三条断链：

- **R1（首选）credit 回传链丢一条** —— 引擎跑完但 dly_queen 的 outstanding 永远清不到 0。已知结构隐患：ldb_ur_axi_conv.v:1515-1519 上游合并槽 0-2 忙时**无条件写槽 3**（槽 3 也忙则旧项被覆盖→配对永远缺一半→credit 永久丢失）；另有 dly_queen dispatch/credit 同拍边界。这是 stage 内竞态，"剂量效应"须解读为**历史相关的时序相移改变命中率**（2/3 复现、强偏置均吻合），而非计数器累积。
- **R2 LDB-AXI 读数据永不返回** —— 引擎卡 LDBAXI_RECV_DATA，gm_mread 已发、gm_svalid 永不来。HBM/互联是唯一**物理上可以**真正携带跨 case 状态的非复位域（如 outstanding 泄漏、复位沿恰有在途读）。case2 DONE→host 复位间隔 ~ms 使在途概率低，故列次席。
- **R3 START/pop 未发生** —— 队列有令但 cru 派发脉冲未出。全链路复位覆盖，最弱；但 ILA 上一眼可排除。

## B.3 判别方案：v8probe 现有探针足够（不重打 bit）

stage_0（mask 0xc000000 = 槽26 LDB + 槽27 LDB-AXI）的整条链路在 v8probe 里全程可见：

| 链路环节 | 探针 | 挂死时的判读 |
|---|---|---|
| 槽27 commit 入队 | probe40 dbg_smi_iq_vld27（推送窗内） | 无脉冲 → 断链 A（推送/dispatcher） |
| START 弹出 | probe4 dbg_smi_rdi_start 上升沿（第 7 个脉冲=case3 stage0） | 无 → ctrl_regs glue |
| CRU 派发 LDB-AXI | probe38 dbg_smi_cru_ldbaxi_v | 无 → 断链 B（queen pop/IIC） |
| 引擎两 FSM | probe57 dbg_ldb_diag = {ldbaxi_state[13:9], ldb_state[8:4], gm_mread[3], gm_saccept[2], gm_svalid[1], axi_err[0]}；编码 IDLE=0x01 / WAIT_SACCEPT=0x02 / RECV_DATA=0x04 / DONE=0x10 | 停 IDLE=cru→引擎断；停 WAIT_SACCEPT=AR 未收；停 RECV_DATA=读数据未回（→R2） |
| AXI 读通道裸信号 | probe43-49 dbg_ldb_arvalid/araddr/arready/rvalid/rready/rlast/rresp | AR 出、R 不全/无 rlast → R2 实锤（fabric/HBM） |
| 槽26 LDB 数据流 | probe56 dbg_ds2ldb_vld + diag[8:4] ldb_state | 同上判读 |
| 完成 | probe5 axi_addr_clr 上升沿（=DONE 置位） | 引擎双 FSM 均到 DONE 而此沿不出 → **断链 C（credit 回传，R1 实锤）** |
| 错误粘滞 | probe0-3 err_ldb/err_ldbaxi/err_stbaxi/ir_err、diag[0] axi_err | 任何置位直接指路 |

**触发配置**：触发 = probe4 上升沿，触发计数 = 7（3 stage × 2 case + case3 stage0），触发位置 ≈25%（前窗收 commit 推送，后窗看派发+引擎+AXI）。窗深 ≥32K 拍 @100MHz ≈ 330μs —— 正常 stage_0 LDB 在 <10μs 内完成，挂死时一片平线即为证据。STB 探针组（probe29/50-55/58）本 stage 无关，可顺带排除串扰。

**零成本先行判别（建议先做，不用 ILA）**：挂死 10s 超时点读 **CSR_INT** —— err 粘滞位置位 → R1/R2 引擎侧；INT=0 → 静默丢 credit 或 pop 未发，再上 ILA。

**若捕获落在断链 C（引擎 DONE、DONE 不出）**：v8probe 看不到 dly_queen outstanding / lsu_complete 状态 / crd_ldb 裸线 / done_bitmap，需下版 bit 补 6 根探针（iq_outstanding_26/27、lsu_complete_state[2:0]、i_crd_ldb、done_bitmap[27:24]、glue_busy、start_cnt）；届时同流程再捕一轮即可定位到具体计数器。

## B.4 对 host 的两点请求

1. 挂死时除了 DONE/IQ_EN，**加读 CSR_INT**（一行代码）；
2. ILA 捕获若显示 R2（AR 出、R 不回），请保留挂死现场不要软复位 —— 那时需要读 HBM 侧状态，软复位会毁掉证据。

---

# 附录 C（2026-11-02）：§27 四问逐条作答 + §25 CSR 窗根因修复（已仿真）+ §28 回应与 v9 bit 计划

## C.1 答 §27①：ldb_diag 全时间线解码

格式 `{ldbaxi_state[13:9], ldb_state[8:4], gm_mread[3], gm_saccept[2], gm_svalid[1], axi_err[0]}`；两 FSM 编码同源：IDLE=0x01 / WAIT_SACCEPT=0x02（仅 ldbaxi）/ RECV_DATA=0x04 / DONE=0x10（one-hot 5b，见 ldb_ur_axi_conv.v:104-111）。

| 捕获值 | ldbaxi_state | ldb_state | 含义 |
|---|---|---|---|
| 0214 | IDLE | IDLE | 空闲原值（saccept=1 是常稳态，非事件） |
| 044c | WAIT_SACCEPT | RECV_DATA | AR 已发出（mread=1）等从机接受；**LDB 侧抢先进 RECV_DATA**——它消费的是 AXI 侧阵列，先到位等数据是正常形态 |
| 0840/0844 | RECV_DATA | RECV_DATA | 16 拍收数 + 数据落 UR 阵列并行进行 |
| 2044 | DONE | RECV_DATA | AXI 侧 16 拍收齐（含末拍握手），**q27 的完成脉冲在此状态发射**（:983-985） |
| 0244 | IDLE | RECV_DATA | LDBAXI FSM 回闲；LDB 侧排干尾部字节 |
| 0304 | IDLE | DONE | **q26 的完成脉冲在此拍发射**（:1470-1472） |
| 0214 | IDLE | IDLE | 双回空闲，此后 ~3000 拍（≈30µs）全静默 |

关键结构事实（回答"完成是否可能发不出"）：LDBAXI_DONE 的**退出条件与完成脉冲发射条件是同一个布尔式**（:849 与 :979 同为 `(tvalid&&tready&&brst≥1)||brst==0`）——FSM 离开 DONE 就必然已发射；LDB_DONE 是进入即无条件发射、单拍退出（:1395, :1468-1473）。窗内双 DONE 均已见 → **SMC0 引擎侧两条完成脉冲（q26→crd_ldb 链、q27→crd_ldbaxi 链）确定无疑已发出**。引擎边界此侧无断点。

## C.2 答 §27②：matmul qkvo stage_0 的期望突发数与 queen 26/27 分工

从 case 文件反汇编（`04_fpga_w4f16_qkvo_dec_t0/case/smi_iq_inst/stage_0/`）：stage_0 恰好 **2 条指令**，期望 AR 突发数 = **恰好 1**。

- **q27 LDB-AXI**（20B @IQ偏移242）：`gr_base_addr=0x40000000`、`brst=15` → AXI LEN 编码 16 拍 = **256B 单突发**；`gr_intlv_addr=0x2000`（=meta slice_stride 8192）；inst_id=0；smc_id_en=7（8 个 SMC 全部参与，SMC7 为链端点）。
- **q26 LDB**（14B @228）：`ur_addr=0x7000`（UR bank7）、`ur_wr_line_cnt=16`、`line_byte_cnt=16B`；inst_id=0；smc_id_en=7。

两者在引擎内经 `r_ur_data_reg_array[16×128b]` 耦合：q27 发 AXI 读、数据进阵列；q26 把阵列数据写 UR（窗内 bank7 we×16、地址 0-15 正是 q26 的 16 行×16B）。**信用各自独立**：q27 完成走 crd_ldbaxi_chain、q26 完成走 crd_ldb_chain，**两条链都到 SMI、两个 dly_queen outstanding 都归零，done_bitmap[27:26] 才齐、batch 才 DONE**（mask 0xc000000）。

对 §27 末段两种读法的裁决：**(b) 成立、(a) 排除**——本 stage 只期望 1 个突发，"第二发 AR 被饿死"无对象（且 outstanding=1<4，信用丢失不阻塞派发，只阻塞 DONE）。断点在引擎边界**下游**。

## C.3 答 §27③：本窗形态 × R1 现场核对 —— 覆盖机制排除，断点二分到链/SMI 尾段

信用链全路径（已逐环源码核实）：SMCk 引擎完成脉冲 → 端点 SMC7 `crd_*_o`（smc_id==en 直发，:1496-1497/:1015-1016）→ 链式合并 SMC6→SMC0（每站把上游信用存 4 深槽、与本站完成按 inst_id 配对、配对成功才转发，:1498-1546/:1017-1069）→ `chain[0]` → smi_top 位重排 `{done,inst_id}`（smi_top.v:520-521）→ dly_queen26/27（crd 到达即 outstanding--，另有序号一致性 err 检查 smi_iq_dly_queen.v:190-196）→ lsu_complete（WAIT_DRAIN 等 outstanding==0 → rdi_done_out）→ ctrl_regs `done_match`（active_en ∧ iqeid==sid）→ done_bitmap → batch_done → DONE+INT。

逐候选核对本窗：

| 候选 | 核对结果 |
|---|---|
| 合并槽 3 无条件覆盖（:1515-1519/:1037-1043，附录 B 首选现场） | **本捕获排除**。覆盖需同站同向 ≥4 笔在途；stage_0 每 SMC 恰好 1 条 LDB + 1 条 LDBAXI，双链各 1 笔，无溢出条件。（大形状多 LDB stage 仍有暴露，机制保留待修。） |
| 端点/合并分支选择竞态（`smc_id==r_u_smc_id_en` 用"最近接收指令"的 en 字段，:1496/:1015） | **本捕获排除**。改 en 需同 SMC 后续 LDB 指令到场；stage_0 单指令、host 又按 DONE 串行化 stage，窗口内 en 恒 7。（host 若日后同 stage 混 en 不同的 LDB 会踩中，列为隐患。） |
| SMC0 引擎完成脉冲未发 | **排除**（C.1：双 DONE 可见 ⇒ 双脉冲必发）。 |
| **SMC1-7 任一引擎未到 DONE**（其合并站配对永不成 → 链停） | **不能排除，且是首选**。v8probe 只接 u_smc=SMC0，SMC1-7 的 diag/AR/R 全盲。某通道 HBM 侧卡顿（AR 不受理/R 不回，err 不置位）在窗内完全隐形，且与 §28"case 形状决定易感性、烧入调制挂率"自洽（多 SMC 广播形态下，任一通道偏斜超阈即断链；烧入改变 HBM 训练边际即改变各通道延迟分布）。 |
| SMI 尾段（dly_queen outstanding 计数、lsu_complete、done_match） | **不能排除**。v8probe 对 chain[0]、outstanding、done_bitmap 同样盲。 |

**结论：断点定位在"SMC0 引擎输出 → done_bitmap"之间，主嫌疑 SMC1-7 合并链单点失效，次嫌疑 SMI 尾段；v8probe 结构上分不开这两段，必须 v9 探针。**

**v9 探针组（一次捕获全程二分）**：

| 探针 | 位宽 | 判读 |
|---|---|---|
| crd_ldb_chain[0:8] | 9×6 | chain[k+1] 有脉冲、chain[k] 无 → 断在 SMCk 合并站；chain[7] 无 → SMC7 端点未发 |
| crd_ldbaxi_chain[0:8] | 9×7 | 同上（q27 链） |
| i_crd_ldb / i_crd_ldbaxi @smi_top | 6+7 | 链末端到 SMI 边界的对拍 |
| dly_queen26/27 r_executing_inst_cnt | 3+3 | 链全通而计数不降 → dly_queen 侧 |
| lsu_complete26/27 state | 1+1 | outstanding 已 0 而不出 rdi_done_out → lsu_complete |
| done_bitmap[27:24] / glue_busy / start_cnt / rdi_done_dispatch[27:26] | 4+1+3+2 | 全通而 bitmap 不立 → done_match（iqeid/sid） |

触发照旧 rdi_start（matmul 首发挂 → count=1，prefill/rotate 专属捕获同配），窗深 4K 足够（断点两侧都是稳态平线）。

## C.4 答 §27④：araddr=0x40000000 是期望读区；全 0xff 是 host setup 漏写零页（独立行动项）

`gr_base_addr=0x40000000` = case `meta_v3.json` 的 **zero_byte_base（1073741824）**——引擎按指令读的就是这个区，**没有读错地址**（q27 指令字段与 meta 完全对拍）。该区数据全 0xff（C2H 直读 255×0xff+1×0xfe）= host setup **从未把 `case/hbm_data/slot_zeros.hex`（256B 零页镜像）写进 zero_byte_base**，读到的是 HBM 上电残留。

定性与挂死**无关**（读数照常完成、信用照常发射），但是独立的**数值隐患**：w4f16 反量化的零点页内容是垃圾 → 该 case 的数值结果不可信。**host 行动项**：setup 流程把 slot_zeros.hex 按 meta zero_byte_base 写落（与 a/b/scale/zp 同批），并在 store_case 金样流程里加一条 0x40000000 全零读回校验。

## C.5 答 §25：CSR 窗四缺陷根因 + 修复（单元仿真已过）+ 新契约

**根因四条（全部源码实证）**：

1. **ctrl_regs `cfg_we_rise` 边沿守卫**：`cfg_reg_we` 连续两拍有效时第二拍被 `~cfg_reg_we_d1` 屏蔽——**背靠背 4B 裸写丢中间字的主犯**（host 4×32b 序列 word1→word2 恰在连续拍）。
2. **dispatcher 单字 lane-mux**：每拍只把 `gif_wdata[addr[3:2]*32+:32]` 一个字连同单 bit we 送出——XDMA 把 4×32b 合并成 16B 拍时 word1-3 结构性丢弃。
3. **写使能不看 wstrb**：XDMA 降宽补的零 wstrb 填充拍照样触发写——填充拍落在 0x20 即**幻影 START**（数据 0）、落在 0x24 即 DONE 误清。
4. **读侧单字+补零**：16B pread 只得 lane0 字、其余为零（"静默说谎"）；host 看到的字节倒序是 XDMA C2H 512b 拼宽特性，非 RTL 行为。

**对 host word2=0x7080 证据的修正**：IQ_EN 写侧有实现位掩码 `0x0000_0000_3000_0077_FFFF_FFFF_FFFF_FFFF`，0x7080 的置位全落在保留槽 71-76 → **写成功读回也恒为 0**，该条板载证据被掩码混淆、不能单独定罪；但缺陷 1 的丢字机制是结构实证（代码 + 修复前仿真复现 4 连拍 CSR_WE 只生效 1 次），定罪不变。

**修复（已入 src，单元仿真全过）**：

- dispatcher：`cfg_reg_we` 改 per-lane strobe `[3:0]`（lane k = CSR 拍 ∧ `|gif_wstrb[k*4+:4]`），`cfg_wdata` 改全 128b 直传；
- ctrl_regs：去边沿守卫，改按 lane 并行写（`wr_iqen0..3` 等 9 根 strobe 独立生效，同拍 16B 合并拍 4 字全落地、连续拍 4 笔 4B 全落地）；wstrb=0 拍零写（幻影 START 根除）；读侧按 beat 基址返回容器内连续 4 字（单字读的目标字仍在原 lane，**host 现有 4B 读代码零改动兼容**）；
- 仿真（slv1_iq_tb + 真 smi_ctrl_regs 全链路）：**TEST7a** 16B 合并拍 iq_en 全 4 字落地 PASS；**TEST7b** 4B 真身+3 填充拍 start_pulse_cnt==1（零幻影）PASS；**TEST7c** 背靠背 4 笔独立 4B 写全落地 PASS（期望经掩码修正为 `..._30000033_22222222_11111111`）；TEST1-6 回归零变化；修复前 7a/7c 挂、7b 幻影 START 复现。

**新契约**：

1. **v9 bit 上板背书前，CSR 访问维持 ≤4B 单事务 + 逐字读回**（现状慢速路径），不要提前切换；
2. **16B CSR 写永久禁令不变**——§24 整机冻结是 SGDMA H2C 通道层死亡，超出本 RTL 修复的作用域，本修复不背书、勿复测；
3. v9 上板后 host 可做：16B 合并写 + 16B 读回统验各一次对拍（留意 C2H 字节倒序），通过即可砍掉逐字读回、CSR 成本减半——这正是 §25 末段提请的形态，RTL 侧已就绪。

## C.6 答 §28：验收标准接受 + prefill/rotate 零推进签名处置

1. **验收标准接受**：R1 修复版 bit 以 host 套件回归 ≥2 次独立重烧、挂组（prefill/rotate、prefill/reduce_mean、matmul×3）清空为准；清不完按残留 case 身份定第二层缺陷。v9 bit 即按此交付。
2. **prefill/rotate_half 的 INT=0 零推进签名**（3/3 确定性）：与 matmul（引擎推进后断信用、intid 非零）**不在同一层**——疑似 START/pop 未起或首 AR 之前即卡（R3 家族形态）。处置：v9 bit 上对该 case 做专属捕获（触发 rdi_start、count=1）——**ILA 超时未触发 → START 未起，查 ctrl_regs glue/dispatch；触发而窗内无 cru_vld → 查 queen pop/IIC**。v9 探针组（start_cnt、glue_busy、rdi_done_dispatch、链探针）已覆盖该路径，一次捕获即可分案。
3. 两成分模型（case 形状定身份 + 烧入调挂率）与 C.3 首选机制（多 SMC 合并链对单点失效敏感、通道偏斜受训练边际调制）自洽，无需引入新成分。

## C.7 v9 bit 交付清单

- RTL：§25 CSR 修复 3 文件（dispatcher/ctrl_regs/smi_top，已完成+仿真）；合并槽 3 覆盖加固（槽满不覆盖 + err 粘滞上报，随 v9 同烧，属防御性修复，非本捕获定罪项）；
- 探针：C.3 表内 24 根新探针（链 18 + SMI 尾段 6），v8probe 既有探针全保留；
- 验收：本 TB（TEST1-7）+ 上板 host 套件 ≥2 次独立重烧回归（§28 标准）+ 16B CSR 单事务对拍（C.5.3）。

---

# 附录 D（2026-11-02 晚）：§30 信用链捕获判读 —— R1 终案 = lsu_complete 早产 done 竞速，已修复（v10）

## D.1 定案

§30 捕获 A（decode/mm_qkvo stage_0）给出逐拍直接证据，断点 **不在** 合并链也 **不在** credit 协议，而在 `smi_iq_lsu_complete.v` 的 WAIT_DRAIN 退出判断：

1. @1029-1030 inst_queen 派遣完成脉冲 → lsu26/27 进 WAIT_DRAIN；
2. @1030-1031 dly_queen 才提交指令，outst 0→1（**比 dispatch 晚 1 拍**，dly_queen:243-256 递增时机）；
3. lsu 在 WAIT_DRAIN 首拍采到 outst==0（递增没落）→ 判"已排空"→ 发 done、退回 IDLE——**lsu_state 只闪 1 拍即此**（旧逻辑 :38-42）；
4. 早产 done 到达 ctrl_regs 时 `rdi_iqeid` 尚未换上本批 sid → `done_match=0`（ctrl_regs:161-163）→ 静默丢弃（done_bitmap 全程 0、intid hw=sw 无中断，与捕获 A 全符）；
5. @1215-1221 两条信用链归还波走完全程、outst 5→1→0 **正常退空**（链路完全健康）——但 lsu 早已退 IDLE，**真排空无人值守** → batch_done 永不发 → host 超时。

**骰子机理（§26/§28 一次解释）**：dispatch-done 与首笔 outst 递增的拍级竞速；竞速倾向由指令 dly/cond 字段与队列状态决定（case 定身份），烧入时序边际微调对齐（掷骰调挂率）。

**近失警告**：早产 done 若晚几拍（eid 已就位）则 done_match 通过 → 引擎在跑即假 batch_done → **静默数据错误**。挂死只是该 bug 的善良面孔。

## D.2 §30.4 四问答复

1. **"第一笔完成=断点"**：不成立。捕获 A 断在**派遣瞬间**（任何完成之前）；B/C 的"crd_ldb 冻结"是端点链**包间空闲保持值** `{last_inst_id,0,0}`（id 寄存器不清零，ldb_ur_axi_conv:1486/default 块），C@3257 `0x3c→0x03→0x00` 正是第二包（inst_id 回绕 15→0、done=1、一拍）——链路健康。
2. **极性疑点**：无极性错误。链上跑 `{inst_id[3:0],done,valid}` 脉冲包（:1512），非"信用池"；0x24=上批遗留 id=9 空闲保持，0x03=`{id0,done1,valid1}` 包，0x00=包后空闲。SMI 端重排 `{done,inst_id}`（smi_top:532-533）账目正确（outst 精确退空、err=0）。
3. **done_bitmap 恒 0**：唯一发过的 done 是早产 done，被 done_match 丢弃；真排空时无人值守。
4. **支路解耦**：两链分离属实，但三案中两条链均健康（A 全程走完、B/C 正常振荡）；断点唯一 = lsu_complete。

## D.3 修复（smi_iq_lsu_complete.v，+6 行，五个实例同获益 24/25/26/27/92）

WAIT_DRAIN 增加 `seen_nonempty` 守卫：**必须先观察到非零 outstanding，才接受 0 为"排空"**。物理约束：credit 回路 ≥100 拍，"arm 后首拍即排空"不可达，守卫无死锁路径。

## D.4 仿真验证（slv1_iq_tb TEST8，真实 lsu_complete 实例）

- TEST8a 捕获A 对齐（commit 晚 1 拍）：旧 RTL **复现早产 done**（@391 ≤ 排空 @431）→ 修复版 done 只在真排空后 ✓
- TEST8b armed 对齐（B 形态）：新旧均正常 ✓
- TEST8c 多笔增减 0→2→3→1→0：旧 RTL 早产、修复版恰一次 done 在最终排空 ✓
- TEST1-7 回归零变化，ALL_DONE err_cnt=0

## D.5 v10 bit

= v9 全部内容（§25 CSR 修复 + 17 组探针 + 槽3加固）+ lsu_complete 守卫。bsub 3403 构建中。验收不变（§28：≥2 次独立重烧挂组清空）；v10 上板后捕获 A 同触发点应见 lsu_state 持续 1 至真排空、done_bitmap[27:26] 置位、batch_done+INT。

---

# 附录 E：§31 v10 回归复盘 —— 修复在版且对其机制生效；挂组是多机制家族（2026-11-02）

## E.1 先答 host：v10 确实含 R1 修复，且编进了 bit

- `u280_debug/src` 是指向 `aiacc_u280_work/src` 的**符号链接**，构建原地编译，无暂存副本；
- `smi_iq_lsu_complete.v` mtime = 11-02 **18:17**（含 seen_nonempty 守卫，6 处），bsub 3403 提交 **18:19**、综合启动 18:20+ → 编译的必是修复版；
- v10 ltx 与 v9 逐字节一致（探针集未动）而 bit md5 变化（逻辑重编），与"纯 RTL 功能修复"自洽。

**结论：22:18 版含修复意图且修复在版。**

## E.2 §31 数据的正确读法：一个阳性对照 + 四个未定罪

- **decode/mm_qkvo 2/2 逃脱（348.6/279.8ms）**：这是四轮烧入以来**唯一被捕获定罪的 case**（§30 捕获A）首次全过。它正是 lsu 修复的靶子——修复对它生效。host 称"骰子全正面"：不能排除运气，但"定罪机制被修 + 该 case 两轮全过"与修复生效严格一致，继续回归会继续出证据。
- **其余 4 个挂 case 从未被捕获定罪为同一机制**。"prefill 同药"当时是外推假设，§31 已证伪——这是信息不是失败：**挂死是 ≥2 机制的家族，v10 杀了被定罪的那一个**。
- 按签名重新分组：
  - **prefill/rotate_half（INT=0×3，零推进）**：§28 早已另列 **flavor-B**（START 路径/pre-first-AR 层），v10 本来就不期望治它；
  - **prefill/reduce_mean、prefill/mm_qkvo_m16、decode/mm_down（intid 非零，推进后停）**：credit **真实未归**（lsu 守卫只是如实等待）——机制在引擎/合并链，不在 lsu。

## E.3 源码审计新发现（stb_ur_axi_conv.v / ldb_ur_axi_conv.v）

1. **STB/STBAXI 合并站槽3 仍是无条件覆盖**（stb_ur_axi_conv.v:840-845、stbaxi 同构 :1210-1218）——v9 只加固了 LDB/LDBAXI。覆盖=吃掉未配对旧项 → credit 静默丢失 → outstanding 永非零 → 挂。
2. **v9 的槽3"加固"是诊断不是治疗**：槽满改为**丢弃新项**——credit 照样丢、照样挂，只是多了粘滞 err 旗标（且未入探针、未接 CSR，板上不可见）。
3. **配对 for 循环存在同拍多匹配丢包结构**（ldb:1549-1574 / stb:851-871 同构）：两个 current 槽同拍各配中一个 upstream 槽时，busy 全清但 `crd_o` 末写胜出 → 丢一条合并 credit。**但**：端点串行完成 + 逐级配对保序 ⇒ 各链流严格按 inst_id 有序，论证下同拍双配**不可达**；该结构不改动，留待捕获裁决。
4. 可达性边界：dly_queen 发射闸 `cnt<4 || (cnt==4 && crd_done)`（smi_iq_dly_queen.v:244）封顶在途 ≤4 ⇒ 槽3 满+新到的"第 5 笔"在有序假设下也不可达——**除非有序假设在某处破裂**。这正是要靠捕获验证的。

## E.4 v11 bit（3499 纯观测版已撤销，升级为修复+探针版，未构建——等 §32 判读）

**状态（2026-11-03）**：bsub 3499（纯观测版）已杀。应"构建一次 bitfile 太贵、不要频繁重建"的要求，v11 升级为**修复+探针一把出**，源码树已含功能修复①②，构建挂起等 host 的 §32 判读数据（见附录 F）定修复③是否同建：

- 修复①（已落树）：四链合并站 `crd_o` 排除态冻结清除——`smc_id > en` 分支原无赋值、`crd_*_o` 保持，陈旧包可能永久挂线被下游重复记账；补 else 清 `[1:0]`（ldb/ldbaxi/stb/stbaxi 四处）；
- 修复②（已落树）：stb/stbaxi 合并槽3 对称加固 + 粘滞 `dbg_err_crd_stb[baxi]_ovf`（与 ldb v9 对齐）；
- 修复③（设计已定未落笔）：dly_queen 5 处 `r_executing_inst_cnt` 减计数加零守卫 + `r_err_underflow` 粘滞旗标（需拆 err 单驱动为 `inorder|underflow` 两源或）；
- 探针 18 组/302bit 不变（下述）。

= v10 全部 + 补齐 prefill 观测盲区：
- `dbg_crd_stb_chain[53:0]` / `dbg_crd_stbaxi_chain[62:0]` / `dbg_crd_ds_chain[53:0]`（aiacc_top_f 拍平，判读同 v9：chain[k] 无脉冲而 chain[k+1] 有 → 断在 SMCk）；
- SMC1-7 `dbg_stb_diag[13:0]`（v8 起只有 SMC0）；
- `dbg_smi_crd_stb/stbaxi/ds[6:0]`、`dbg_smi_iq_outst_25_24_92[5:0]`、`dbg_smi_rdi_done_disp_92_25_24[2:0]`、`u_lsu_complete_24/25/92/dbg_lsu_state`。

## E.5 host 捕获配方（v10 上今天就能做两个，不依赖 v11）

**① decode/mm_down（v10 探针已够，最高优先）**
- 触发：`dbg_smi_rdi_start` 上升沿，trigger count = 挂死 stage 的 START 序号（intid 非零说明已过多 stage，按 host 侧 stage 计数设）；
- 判读：`lsu_state_26/27` 卡 1 且 `iq_outst_26_27` 非零冻结 → credit 未归；`crd_ldb_chain`/`crd_ldbaxi_chain` 找首个 chain[k+1] 有脉冲而 chain[k] 无的 k → 断在 SMCk 合并站；对照该站 `smc<k>_ldb_diag`：FSM 未到 DONE=引擎未完，到 DONE=合并站丢弃。
- 若 `lsu_state=0` 且无 `rdi_done_disp` → 断在派遣前（另一层）。

**② prefill/rotate_half（flavor-B，v10 可判层）**
- 触发：`dbg_smi_rdi_start` 上升沿，count=1；
- **整窗不触发** → START 从未发出 → host/cfg 层，不是 RTL 挂死；
- 触发后：`start_cnt`/`glue_busy`/`done_bitmap[25:24]`/`iq_vld25`/SMC0 `stb_diag` 定 START 路径断点。

**③ prefill/reduce_mean、prefill/mm_qkvo_m16（等 v11）**：同 ① 触发法，看 stb/stbaxi/ds 链 + lsu 24/25/92。

捕获沿用 capture_hw_ila.tcl，位置 25%，`LLAMA2_NO_AUTO_RESET=1` 保现场。

## E.6 关于"重写"的立场

不建议重写 SMI。本战役每个被判死刑的 bug 都死在捕获下、都是小手术（lsu 6 行、CSR 窗 4 缺陷各几行、BAD-C 在 host）；SMI 现状=五个月板级修复的堆叠，重写=重交全部学费且对未定罪机制同样盲。v11 点亮最后三条链后**全链路无盲区**；下一轮捕获定罪后若修不好，再谈重写不迟。

---

# 附录 F：§32 排查结果答复（2026-11-03，RTL 侧）

## F.1 §32 已确认的正面结论

1. **START 层完全健康**：§32.1 rotate 的 INT=0 签名重判为跨 case 残留污染（非 flavor-B 本征）后，§31 余下 4 挂（rotate_half / reduce_mean / mm_qkvo_m16 / mm_down）**统一为一个家族**：mask `0xc000000` = queen26/27（LDB+LDBAXI）子批推进后停摆。观测盲区收敛到一条链。
2. **v10 lsu 修复波形级实证**：§32.3 mm_qkvo 窗内信用链双链全程完整（包/空闲交替、无坍缩签名）+ mm_qkvo 2/2 逃脱 = 阳性对照成立。seen_nonempty 守卫如实工作（§32.3 中 lsu_state_26/27 持续 1 = 在等真排空）。
3. per-pulse 导出法（§32.2）有效，p8 窗抓住了挂死现场。

## F.2 §32.4 的"闸门卡死（cnt 恒 4）"读法算术上不成立

outst 探针是 **2bit 饱和显示**（`(cnt==4)?3:cnt[1:0]`，每链独立）。冻结值 0x5 = `{q27:01, q26:01}` = **两链原始 cnt 各=1**。本 stage 从 0 爬坡（0→5→a→f 是双链打包值），窗内恰好 4 笔真减计数（4 信用包 ↔ 4 AR 一一对应、波形干净），无任何幻影减计数证据 → 下溢到 raw=5 的读法被同一波形排除。raw cnt=1 < 4 ⇒ **发射闸开着**，dly_queen 无罪。"cnt 恒 4"需要先证 4 次幻影减计数，而链上波形恰恰否定它。

## F.3 断点锁定：引擎出口之后、GM/AXI 边界

源码三环审计（本轮新做，全部排除丢指令）：

| 环节 | 证据 | 结论 |
|---|---|---|
| dly_queen 已发射第 5 条 | outst 冻结=1/链 | ✔ 发射事实成立 |
| CRU 广播丢包 | `o_cru_ldb_r` 每拍**无条件**赋值（smi_top.v:834，`iq_inst_vld[26] ? inst : 0`，无使能端），下游为 plain wire 直连全部 SMC（aiacc_top_f.v:2044） | ✔ 1 拍脉冲不可能被吞 |
| 引擎阵列丢失 | 阵列写**无过滤**（ldb_ur_axi_conv.v:272-279，`cru_ldb_i[0]` 即写，en 不查）；SMC0 弹出过滤 `smc_id_en >= smc_id` 对 smc_id=0 **恒真**（:1401/:829 双查 empty+en+valid） | ✔ 指令必然入 SMC0 阵列且必被弹出 |

⇒ 第 5 条指令（q26、q27 各一）**必然到达 SMC0 引擎并进入 FSM**，但 AR#5 未出现、信用未归、24.5µs 死寂。FSM 结构（ldbaxi: IDLE→WAIT_SACCEPT→RECV_DATA，:826-858；ldb: IDLE→RECV_DATA 直达，:1397-1403）下只剩两个停点：

- **WAIT_SACCEPT 卡死**：引擎已举 `gm_mread`，GM 永不 `saccept`（GM 队列楔死 / AXI 互联不接受）；
- **RECV_DATA 卡死**：AR 被接受但读数据永不返回（HBM/互联丢读）。

q26（吃 DS 流）与 q27（自发 AR）**同 stage 双死**正是共享 GM/AXI 读通路停摆的指纹——两者不同 FSM 却同拍冻结，交叉互锁解释不了双死，公共物理层可以。此即 bug#22 审计时的 R2 候选（HBM/互联=唯一可真正跨 case 残留的物理域），§32 证据使其升为**当前首选机制**；烧入边际变时序→变命中 case（骰子效应）也自洽。

## F.4 裁决数据已在 p8.csv 里——零构建，请 host 判读

p8.csv（板侧 /home/zwz/）冻结时刻（死寂段任一拍即可）读 `g_ldb_diag`（SMC0）+ `g_smc1..7_ldb_diag` 各站字段 `{ldbaxi_state[1:0], ldb_state[1:0], gm_mread, saccept, svalid, axi_err}`，编码 IDLE=01 / WAIT_SACCEPT=02 / RECV_DATA=04 / DONE=10：

| 判读 | 含义 | 下一步 |
|---|---|---|
| 某站 ldbaxi_state=**02** 且 gm_mread=1 且 saccept=0 | GM 接受口停摆（AR 卡在引擎→GM 边界） | 查 GM 内部队列/AXI 互联；v11 加 GM 层探针 |
| 某站 ldbaxi_state=**04**（或 ldb=04） | AR 已被接受、读数据未归（互联/HBM 丢读） | 坐实物理层，走时序/互联修复路线 |
| 全部 IDLE | 指令未达引擎——与 F.3 三环审计矛盾，需重查模型 | 回来重审 |

同时请顺带做两个零成本核对：
1. **TV/指令镜像 decode** mm_down 挂死 stage 的全部 q26/q27 指令，确认 `smc_id_en`（q26 的 [55:51]、q27 的 [101:97]）**恒为 7**——源码确认存在 en<smc_id 头阻+环形覆盖假设（阵列写无过滤 vs 弹出有 en 过滤，排除指令永久占位、写满后覆盖活体），但需 en<7 才触发；若 TV 恒 7 则该假设本组 case 排除（修复①仍保留，防未来）。
2. p8 各脉冲的**精确 trigger count 表**（stage#8 = 第几个 rdi_start 脉冲），供 v11 复捕对齐。

## F.5 v11 处置

构建继续挂起（遵"给你测试结果之后再修改构建"）。F.4 判读落地后：若落 WAIT_SACCEPT/RECV_DATA（GM/AXI 层），v11 = 修复①②③ + 探针 18 组 + **GM 层补探针**（mread/saccept/rvalid 计数或 GM 队列水位）一把出；若意外落 IDLE，先重审 F.3 再定。修复③（dly_queen 下溢守卫）无论判读结果都随建——零风险加固，防幻影信用下溢家族。

---

# 附录 G：§33 判读修正——diag 位段补注 + 断点改判（2026-11-03 午）

## G.1 dbg_ldb_diag 位段补注（host §33.1 点名请求）

[ldb_top.v:148-150](SMC/ldb/ldb_top.v)：

```
dbg_ldb_diag[13:0] = { w_dbg_ldbaxi_state[4:0],   // [13:9] 一热
                       w_dbg_ldb_state[4:0],       // [ 8:4] 一热
                       w_gm_mread,                 // [3]
                       w_gm_saccept,               // [2]
                       w_gm_svalid,                // [1]
                       w_dbg_axi_err_sticky }      // [0]
```

状态一热：`state[0]=IDLE`、`state[1]=WAIT_SACCEPT`（仅 ldbaxi 有）、`state[2]=RECV_DATA`、`state[4]=DONE`。两个关键值：

| 值 | ldbaxi_state[13:9] | ldb_state[8:4] | flags[3:0] | 含义 |
|---|---|---|---|---|
| **0x214** | IDLE | **IDLE**（bit4） | saccept=1 | 真闲（健康休整） |
| **0x244** | IDLE | **RECV_DATA**（bit6） | saccept=1 | **q26 卡在收数据** |

## G.2 §33.1 判读修正：不是"全 IDLE 饿死"，是 q26 数据流断供

host 的位段映射（bit9/10/11/13 整体当状态位）只对了 ldbaxi 一半；**bit6 vs bit4 = LDB FSM 的 RECV_DATA vs IDLE**。修正后冻结图景：

- **q27(LDBAXI) 链：8 站引擎全部做完归零**（IDLE；4 AR 全清洁、rlast 齐）；
- **q26(LDB) 链：8 站 FSM 全部卡在 RECV_DATA**——最后一笔指令（本跑 stage_7 的 q26 id0；波形 id 序列 13/14/15 三包齐、id0 包从未出现、链末态 0x3c=id15 空闲保持自洽）的**数据流断供**：完成条件 `r_axism_s_residue_byte_sum_F >= w_ur_send_byte_sum && line_cnt == line_sum-1`（ldb_ur_axi_conv.v:1407）永不满足；
- "+16 拍梯次"= 第 4 突发的 16 拍按序分发 8 站、各站收完自己那份后流**干了**——不是"就绪等下一 AR"，是**等永远不来的字节**；
- q26 outst=1 = **真未归**（FSM 未到 DONE，信用确未发）。queen 闸门、配对层、en 头阻、CRU 通路就此全部脱罪，§33.4"压力全汇聚到 queen 发射闸门/配对层"的结论相应改判。

## G.3 断点改判：q26 = residue/字节账断供（主嫌疑），q27 = 末笔信用断链（次级开放线索）

**两条链是数据耦合的**：q27(LDBAXI) 是 AXI 读主（4 指令=4 AR），产流；q26(LDB) 消费该流经 WR_ARRAY/residue 账写入 UR。同一 stage 双死 = 同一条数据通路的上下游。

**q26 主嫌疑 R-RES：residue/字节账泄漏累积**（ldb_ur_axi_conv.v:1228-1256）：
- `r_axism_s_residue_byte_sum_F` 跨指令、**跨 stage 累积**（仅 smc_rst_n 清零，case 内 44 个 LDB 子批一直滚）；
- `axism_s_tready <= (residue < ARRAY_DEPTH-16)` 是**寄存器流控**：账虚增 → tready 提前关 → 流被节流；账欠记 → 完成条件等不到足够字节。两个方向都终止于 RECV_DATA 卡死；
- 收/发扣减分支（"receiving while sending" vs "only receive" vs "only send"）的选择是**拍级时序敏感**的 → 泄漏率随烧入时序边际变化 → **挂死 stage 漂移（5/17/27/19/13/7）+ 骰子效应**天然自洽；
- 挂点恒在**本 stage 最后一笔指令**：流尽了（4 AR 全消费）、账上字节不够最后一行 → 永等。与已知 residue 虚增 bug 家族（wrfix-dice 审计证实为真 bug）同代码结构。
- 次嫌疑 R2：AXI 读数据物理丢拍（但 4 AR 的 rvalid 全 OKAY、rlast 齐，权重低于 R-RES）。

**q27 次级线索：末笔信用断链**（与 q26 机制不同源）：引擎到 DONE（=信用已注入合并站，不可跳过），但 queen27 outst=1 —— 末笔包消失在 [合并站 → SMI tap → remap → queen 减计数] 区段。crd_ldbaxi 末态 0x0c=id3 保持；queen 各状态分支减计数代码已逐行审计闭合（含发射分支 keep=+1−1），唯一无减计数的路径是 default 分支（X 态/非法态——时序边际可致，与骰子自洽但不可直接证）。

## G.4 零构建验证（host 今天可做，按优先级）

1. **字节账算术定案（最强判别）**：从 TV/指令镜像 decode 挂死 stage 第 4 条 q26 指令，算**每站期望字节** = `line_sum × send_sum`（4 条合计）；与 ILA 实测交付比对：**每站 4 AR × 16 拍 × 16B = 1024B**。
   - 期望 > 1024B → 流本身断供（DS/q27 侧或程序字节预算），R2/程序层；
   - 期望 = 1024B → **字节到了但账上丢了 = R-RES 实锤**，修 residue 账。
2. **挂死现场读 CSR_INT**（`LLAMA2_NO_AUTO_RESET=1` 保现场）：queen26/27 的 err 粘滞 = 乱序/幻影信用标志。err=1 → 合并配对层乱序（q27 线索坐实到合并站）；err=0 → q27 的断点在 remap/queen 输入段。
3. 若重捕：同 `_ila_capture_e5.tcl`，冻结段任一拍读 `g_ldb_diag` 值应为 **0x244**（=RECV_DATA 断供签名）——作为后续 run 的快速识别码。

## G.5 v11 探针增补（随修复①②③一把构建）

在 v11（18 组/302bit）基础上补 **2 组/26bit**，把 G.3 的两个开放段点亮：

1. `g_smc0_ldb_residue`：SMC0 `u_ldb/r_axism_s_residue_byte_sum_F[5:0]` + `w_ur_send_byte_sum` + `r_wr_ur_line_cnt` + `r_wr_ur_line_sum`（断供现场的账目快照；G.4.1 若已实锤 R-RES 则此组作修复验证用）；
2. `g_queen26_27_raw`：queen26/27 的 `r_executing_inst_cnt[2:0]`×2 + `inst_valid`×2 + `crd_i[4]`×2（raw cnt 绕开饱和显示；crd_i[4]=queen 输入端的 done——若 SMI tap 有包而 crd_i[4] 无脉冲 = remap 断；都有而 cnt 不减 = queen 核）。

修复①（四链 crd_o 冻结清除）②（stb 槽3 加固）③（dly_queen 下溢守卫+err 拆分）按原样随建；**residue 账的修复等 G.4.1 的算术定案后定内容**，不抢跑——若实锤，修一处（收/发账对齐）治全族（mm_down/rotate/reduce_mean/mm_qkvo_m16 四挂 case 同家族）。

---

# 附录 H：§34.2 字节账修正——判别式翻转：需求 1088B > 供给 1024B（2026-11-03 午二）

## H.1 host §34.2 的字段误读与 RTL 真值

host 判别式"期望=交付=1024B"建立在两个松动处上：把 **b3 当行数**（"b3=0F ⇒ line_sum=16"）+ 把 add_residual 的"逐指令步进 0x10"外推到 mm_down。按 conv 自己的字段抽取线（ldb_ur_axi_conv.v:287-295）：

| 字段 | 位置 | stage_7 四条镜像值 |
|---|---|---|
| ur_addr | [15:1]={b1,b0}>>1 | 0 / 0x1000 / 0x4000 / 0x5000（步进**不均匀**） |
| **ur_wr_line_cnt** | **[23:16]=b2** | **4 / 32 / 16 / 16（不恒定）** |
| line_byte_cnt | [32:24]={b4[0],b3} | 全 0x00F=15 → 16B/行 ✓ |
| line_stride | [38:33]=b4[7:1] | 全 1 |
| pre/post_fill | [45]/[46] | 全 0 |
| en | [55:51]=b6[7:3] | 全 7 ✓ |

语义（:301-304、:1136-1152）：`sum_per_line = (ur_addr[3:0]+line_byte_cnt)[8:4]+1`（A=0 → 1）；`line_sum = ur_wr_line_cnt × sum_per_line`；每行发 16B（A=0 时 first/last_sum=16）；完成条件 line_cnt==line_sum−1（:1408）。

## H.2 修正后的字节账：需求 > 供给，缺口 64B = 恰 4 行

- **需求** = 16B × ΣN = 16×(4+32+16+16) = **1088B/stage_7**
- **供给** = 4 AR × 16 拍 × 16B = **1024B**（ILA 实测，无疑义）
- **缺口 64B** → 第 4 条指令差 4 行永远凑不齐 → RECV_DATA 卡死 ✓ 与 0x244 签名一致

**判别式翻转为"需求>供给"**：不是字节到达后账上丢失，而是 **q26 程序需求 > q27 流供给**。R-RES（residue 账泄漏）权重降；**程序级字节预算错（host 程序/tvgen 层或字段语义理解错）权重升**。RTL 侧 residue 账自查无罪：收/发 1:1 同条件闭合（:1245-1252 vs :1454-1455）、参数锁存同拍同条（:1627-1644）、6bit ≤63 无回绕、tready 滞后一拍不越界。

## H.3 漂移的重新解释（可证伪）

residue 跨 stage 携带（case 内仅 smc_rst_n 清零）。挂死点 = 供需平衡累积首次转负的 stage = f（各 stage 预算序列，**初始 residue**）。**重试/NO_AUTO_RESET 取证模式不清 residue** → 每次 attempt 继承上次的账目尸体 → 挂点表观漂移（§31"重试残留影响推进度"是直接观察）。**预测：全新进程 + 完整 reset_smi + 单跑 mm_down，挂死 stage 恒定。** 若恒定 → 确定性预算缺口；"漂移"=重试污染。

## H.4 给 host 的两个零构建请求（按优先级）

1. **全 44 stage 供需表（一锤定音）**：按 H.1 RTL 字段重算每个 LDB stage 的需求 `Σ_instr 16×ur_wr_line_cnt×sum_per_line` 与 q27 供给 `Σ(brst+1)×16B`，列累积余额；**首个转负 stage = 预测挂死点**，与实跑对照。命中 → 修在程序/tvgen 层（不动 RTL）；处处为正 → 回 RTL 账。
2. **确定性测试**：全新进程 + reset_smi + 单跑 mm_down ×3，挂死 stage 应恒定。

## H.5 LDBAXI m 侧环审计（已结：**对本 case 无泄漏**，初判有误已更正）

初判"读指针每交易 +17 vs 写 +16 相位漂移"**算错**，重数握手：brst=15 → 写侧 +16；读侧 RECV_DATA 内握手 15 次（+15），转 DONE 后**第 16 拍握手发生在 DONE 态**，DONE 分支的 +1 正是该拍计数（:987-990），非额外跳读 → 读侧 +16，**收发平衡**。tready=0 时 tdata 重载同一条目（:955-961 第三分支），hold 安全无重复。唯一真漏洞：**brst==0 单拍交易** DONE 分支无条件 +1 无握手 → rd 每单拍交易多走 1（本案全 16 拍突发不触发，记账备查）。

**结论意义**：GM→环→q26 residue 流路字节无损 → 供给铁定 1024B，缺口铁定在程序层（需求 1088B），H.2 主结论因此更稳。

## H.6 v11 处置不变

探针增补（residue 账目组 + queen26/27 raw cnt 组）与修复①②③照原样；**是否还需要 residue/账修复等 H.4.1 的供需表定案**——若落在程序层，v11 可能完全不需要功能变更（只剩加固+探针）。

# 附录 I：§35 裁决接受 + err-sunk 发现 + V-a′ 首选机制 + v11b 已构建（2026-11-03 晚）

## I.1 §35 三转接受：程序层脱罪，缺陷=q27 AR 序列生成变形

§35 的两项零构建证据全部复核成立，附录 H 的"程序级预算错"假说与"重试污染"漂移说**同时被证伪、正式撤回**：

- H.4.1 供需表：q27 计划 = 5 AR [4,16,16,16,16]（68 拍/1088B），398 对 (brst+1)×(loop+1)≡b2 零例外；健康 stage 实测交付恰为 1088B → **程序/tvgen 全脱罪**。H.2"4 条 q27 指令封顶 1024B"的假设错在把 loop 当指令条数（loop 是 TV 层字段，iic 展开，单指令可产多 AR）。
- H.4.2 确定性测试：3× 全新进程+全复位挂点 {0x01,0x27,0x01} **不恒定** → 每次启动独立掷骰坐实，"确定性预算穿越+residue 尸体"解释作废。
- ILA 实测对比：健康 5 AR vs 挂死 4 AR [16,16,16,16]——**首槽 4 拍小 AR（id0，brst=3）从未作为 AR 存在**，不是发错、不是截断，是"从未发射"。

## I.2 关键发现：queen err 历史上是沉底的——§34.3 的"err=0"什么也没有排除

审计五 LSU queen 的 err 走向（smi_top.v:417-438, :564-567, :638）：

- queen 24-27/92 的 err 接 **err_stb/stbaxi/ldb/ldbaxi/ds** 五线 → `ir_err`（:438）→ `u_ctrl_regs.ir_err_in`（:425）。其余 89 个 queen 的 err 接 `iq_err_sink[N]`，**全芯片无任何读者**（:270 声明、:633 桩tie-off，纯沉底）。
- ir_err 进 ctrl_regs 后**只做一个动作**：边沿事件在 `cfg_en_r` 期间压入中断队列（:291）。它**不置任何粘滞位**。
- host §34.3 读的"err"= ADDR_INT bit1 `int_err_r`，其置位条件只有 start_q_full_evt 与"事件到达时 int_q_full"（:289/:293）——**host 接口中断队列溢出**，与 queen 信用检查完全无关。队列不溢出时 ir_err 事件悄悄入队、读过即无；cfg_en=0 时事件直接丢弃。
- **结论**：§34.3 的"err=0 ⇒ 乱序排除 ⇒ 定位 remap/queen 输入段"推理链**无效**。queen 信用乱序/超发在板上从未被观测过，中段（queen→引擎阵列写）丢发射的可能性从未被排除。这是本轮定位必须重开的根因。

## I.3 字段核对答复（§35.2 四问）

以 ldb_ur_axi_conv.v:306-314 的 104bit 字段真值为准：byte1[4:1]=first_byte_strb、byte1[7:5]=gr_base_addr[2:0]（16B 对齐下恒 0）、byte1[0]=inst[8]=last_byte_strb[0]；**brst=[12:9]，host 的 byte1>>1=brst 读法在 16B 对齐 + first_strb=0 前提下数值等价 ✓**；byte16 **不在** 104bit 引擎指令内（loop 是 TV 层字段，iic :BITS_LOOPS=10 消费展开，正确）；byte8 ⊂ gr_intlv_addr 是地址数据不是拍数（正确）。

## I.4 首选机制 V-a′：queen 输出位0腐蚀——单一事件闭合全部观测

机制：id0 的 104bit 指令字在 **queen 输出寄存器/存储读出**处 bit0 被采成 0（时序边际，逐启动掷骰）。逐条闭合：

1. **outst=1**：queen FSM 发射闸 inst_valid 是独立寄存器（queen :261），不受 payload 影响，照常 cnt+1 占号。
2. **err=0（即使 err 有读者也是 0）**：id 重编号 `if(w_mem_data_tmp[0]) cycle+1`（:248-250 语义）跳过 bit0=0 条目 → 后续 id 连续 → 信用顺序检查自然闭环，r_err_inorder 不起。
3. **4 AR [16×4]**：引擎阵列写闸门 = cru[0] = payload bit0（conv :277-279），八站同一拍采到 0 → **八站同步无声跳写**（八站 0x244 同签名因此成立），id1a 递补占据首槽时刻 → 实测 4 条 16 拍 AR。
4. **骰子+漂移+case 定身份**：存储/输出寄存器采样边际随烧入时序、数据图案、复位相位变。

排除链：V1a（brst 误读+尾丢=两事件，违奥卡姆）；4-issue 变体（id0 的 4 拍 AR 必须存在或 id0 整体消失，与"id 重编号跳过"矛盾）；阵列污染（破坏 err 或 AR 图案）；纯尾段信用丢失（任一信用到达闸门重开，id3 会补发第 5 条 AR，与 4 AR 实测矛盾）。运输段 queen→引擎已逐链验证静态无丢（:467-468 切片 → :835 无条件寄存 → :277 写闸，单时钟无 CDC）→ 丢损必是动态边际，V-a′ 是唯一单事件解。

## I.5 v11b 已构建（bsub 3523）：修复①-⑦ + 定段探针一把

修复（全部随版）：
- ① 四链 crd_o 排除态冻结清除；② stb/stbaxi 槽3 对称加固+粘滞（v11-tree 已有，本版入探针=修复⑦）。
- ③ **queen outstanding 下溢守卫 ×6**：cnt==0 来信用原会回绕成 7 永久锁门（发射闸 `cnt<4` 永假），现置 r_err_underflow 并保持 0。
- ④ **err 解沉**：CSR 0x028 新字 ADDR_DIAG_ERR，{ds,ldbaxi,ldb,stbaxi,stb} 五路逐位粘滞，int_clr(wdata_l1[7]) 清、cfg_rst 清。**挂死时先读 0x028——五路 err 从此板上可见**。
- ⑤ queen err 拆分三路：r_err_inorder（原语义）| r_err_underflow | **r_err_invalid_issue**（派发 payload bit0=0 条目——V-a′ 的 queen 侧直接探针）。
- ⑥ 引擎侧四粘滞：q27/q26 pop_invalid（弹出 entry bit0=0：q27 走 else 静默吞 :909-924、q26 本就无 valid 检查 :1440）+ 双阵列 array_full（4 深环满写覆盖）。
- ⑦ 槽3 ovf 粘滞 28 路入探针（SMC1-7 × 四链）。

探针（142 组/2789bit，< 4096）：
- **§35.5① 逐 AR 记录（最高优先）**：g_smi_q27_issue[17:0] = {inst_vld(FSM闸), payload bit0, first/last strb, brst, 重编号 id}——**[17]=1 而 [16]=0 同拍出现 = V-a′ 实锤**；g_smc0_ldbaxi_ar[18:0]/g_smc0_ldb_pop[13:0] 引擎侧 pop→AR 对拍（pop_evt/entry_vld/o_mread/o_mlen/id/rd/wr）。
- G.5：queen26/27 三路 err + 原始 3bit cnt + **id 重编号计数 r_inst_cnt_cycle**（健康 5AR→5；V-a′→5 发射 4 递增）层级探针（generate 块已命名 g_credit_queen 锚定路径）+ g_smi_crd_iq_27_26（queen 输入信用包）；g_smc0_ldb_residue 降权为证伪组保留。

判读速查（挂死捕获一次定段）：
| 观测 | V-a′(queen输出) | 引擎阵列/指针 | 信用链 |
|---|---|---|---|
| g_smi_q27_issue [17]vs[16] | 1∧0 同拍 | 恒等 | 恒等 |
| g_q27_err_invalid | **1** | 0 | 0 |
| g_q27_id_cycle 末值 | 4（5 发射 4 递增） | 5 | 5 |
| g_smc0_ldbaxi_ar pop_invalid/array_full | 0 | **1** | 0 |
| g_smc*_ovf_* 任一 | 0 | 0 | **1** |

## I.6 对调实验背书（host 侧，零 RTL 成本）

tvgen 变体对调 id0↔id1（小 AR 移到流中 [16,16,16,4,16]）：判别"首槽位置脆弱"vs"小 AR 内容脆弱"。V-a′（首槽输出寄存器边际）预测对调后**首槽 16 拍 AR 丢发**（挂法变为 [4,16,16,16] 缺 16 拍）；"小 AR 内容脆弱"预测仍缺 4 拍。建议与 v11b 捕获并行做。

## I.7 给 host 的 v11b 上板动作

**v11b 交付（2026-11-03 15:55 构建完成，bsub 3526 DONE，WNS setup +0.031 / hold +0.009 全收敛）**：

- 路径：`/ic/project/IPSet/public/v11b_bit_20261103/`
  - `aiacc_u280_8smc_100mhz_debug.bit` MD5 `ff90653051ded5514355822629f05976`
  - `aiacc_u280_8smc_100mhz_debug.ltx` MD5 `b11a1ebb8c24ed3043dfeca1b9ac75da`
  - `MD5SUM.txt`（同上两行存档）
- ILA：**143 探针口 / 2788 bit**（resolve 143 found / 0 missing；ltx 实测复核：修复③⑤ err 三分 q26/q27 各 3 路（`g_credit_queen.` 扁平名）、`dbg_smi_q27_issue[17:0]`、`dbg_ldbaxi_ar[18:0]`、ovf 28 路全数在片）。

1. 烧 v11b（路径/MD5 如上）→ 任意挂死复现后**先读 CSR 0x028**（五路 queen err 位图，首次可见），再读 0x004。0x028 写 bit7=1 清零。
2. ILA 触发沿用 rdi_start 上升沿 + 挂死 stage 序号；挂死态一捕按 I.5 表判读。
3. 对调实验（I.6）独立跑，结果与 ILA 互证。

---

# 附录 J：§36.4 应答——零拍指令来源定案（2026-11-04，RTL 侧）

## J.0 结论先行

挂窗首笔 0x20001 不是 queen 内部腐蚀，也不是信用链泄漏。**queen 发射的"零拍指令"逐环追溯至 inst_queen 的程序槽内容本身为零**——queen（存什么发什么）、iic（取什么展什么）、引擎（cru[0]=0 全站跳写）三段全部照章办事、集体脱罪；病灶在**每 stage 重填下载通路**：stage 首条指令的 16B（指令字+数据字）以全零落地。两个候选 pinpoint（C1 写通路数据腐蚀 / C2 重填握手竞速），v12 一次构建内同捆判别探针 + 类杀修复。

## J.1 §36.4.3 四问逐答

**Q1 `dbg_smi_q27_issue[17:0]` 位段**（smi_top.v 镜像定义）：

| 位 | 内容 | 挂窗首笔 0x20001 | 健康窗首笔 0x3003c |
|---|---|---|---|
| [17] | `iq_inst_vld[27]` = queen FSM 发射闸（inst_valid） | 1 | 1 |
| [16] | `iq_inst[27][0]` = 指令 payload bit0（有效位） | **0** | 1 |
| [15:12] | first_byte_strb | 0 | 0 |
| [11:8] | last_byte_strb | 0 | 0 |
| [7:4] | brst（AR 拍数−1） | **0** | 3（=4 拍小 AR ✓） |
| [3:0] | inst_id = **queen 重编号**（`r_inst_cnt_cycle` 发射时现值，dly_queen:186 将 [96:93] 整字段替换）——**非 host 字段、非 slot 指针** | 1 | 12 |

低 8 位不是 slot 指针：健康窗 c,d,e,f,0 是重编号跨 stage 连续缠绕（mod 16）；挂窗 1,**1**,2,3,4 中**两个 1** = invalid 拍不消耗 id（`if(bit0) cycle+1` 语义板上按设计工作 ✓）。挂窗首笔=**控制段全零的条目**（brst/strb/bit0 全 0），仅重编号活着。

**Q2 invalid 判据与不重试**：判据 = v11 修复⑤ 粘滞，落在 4 个发射分支 `if(!w_mem_data_tmp[0]) r_err_invalid_issue<=1`（dly_queen :267/:319/:350/:392）——与 E.3 的 ≤4 outstanding 闸门（:263 等）**同一 if 同拍但两个独立子句**：闸门决定"何时发"，invalid 自检观察"发了什么"；闸门从未误判（挂窗 outstanding 仅 1）。**不重试 = 结构上无重放路径**：发射即弹出（rd_cnt+1）、占号（exec_cnt+1）、条目不可再得；且这是**症状层**——零内容来自上游，重试一条零指令毫无意义。（结构性副作用：invalid 拍占的 outstanding 名额永不退休——`if(w_crd_inst_done)` 减计数等的是引擎完成，而引擎以 cru[0] 为闸全站跳写、永无完成 → exec_cnt 恒漏 1，即挂窗"双 queue 各卡 1"的正解。v12 F4 修。）

**Q3 err→intr wiring**：queen err → `ir_err`（smi_top.v:451，五路 OR）→ `u_ctrl_regs.ir_err_in`（:436）→ 边沿检测 `ir_err_evt`（ctrl_regs:129）→ **中断事件入队**（携带当前 intid = 当前 launch 序号——hw_intid=sw+1 的正解：异常中断按当前 launch 挂号，sw 不认领完成）→ CSR_INT[0] intr=1。**CSR_INT[1] err 位 = int_err_r = 中断队列溢出位（int_q_full，:131）**，与 queen err 无 wiring——§34.3"err=0 排除 queen 乱序"的推理链在此断点无效（err-sunk，已解沉至 CSR 0x028 五路逐位）。

**Q4 漂移源与 crd 冻结 0x103**：**无泄漏**。0x103 解码（`crd_*_iq_i = {1'b0, i_crd[1], i_crd[5:2]}`，smi_top:559-560；{done,id} 包）：crd_ldbaxi = id=**4**、crd_ldb = id=**2** = **两条信用链各自最后一笔返回的完成 id 的总线保持值**（包间空闲保持末包，§30 已立：保持≠重触发）。账面完美闭合：q27 发出 5 拍（1 invalid+4 valid）→ 引擎 4 AR → 完成 id 1,2,3,4 依序全归（inorder 干净因为 crd 计数起点≡1=重编号起点）；q26 完成 id 0,1,2 依序归、id3 因断供 4 行永不完→各卡 1。**泄漏假说死。** 漂移源 = 下载通路的逐 launch 时序（见 J.2/J.3），与信用归还无关。

## J.2 零拍来源排除法（三段脱罪）

1. **queen 内部竞读排除**：`r_inst_data_mem` 无清零逻辑（dly_queen:134-146 仅 dly_data_valid 写）；mm_down stage 33 时 32 深数组已被 ~165 条指令反复覆写，任何"读到旧条目/读写同拍"读出的都是 bit0=1 的旧合法指令，**不可能读出全零控制段**。queen 存储忠实。
2. **iic 展开逻辑排除**：发射拍 bit0 = `operate_micro[0] & w_valid`，`w_valid = 取回程序字[MSB]`（iic:262/:342）；brst/strb 低 13 位为程序字+数据 FIFO 字直通。**零拍 ⇔ 取回的程序/数据字为零**，展开算术无病。5 拍 = 5 次取指响应（尾拍走 :883 空标记分支），账目=amount=5 闭合。
3. **静态程序洞排除**：同一份镜像重跑换挂点（sw=0x0d/0x09/0x23/0x21）→ 非静态内容。
4. **信用/完成链排除**：J.1-Q4 账面闭合；ovf×28 双窗全 0（槽3 覆盖假说正式安葬）；residue 00210 归平（4/4 AR 数据全收，无挂账）。

**收敛：stage 首条指令在 inst_queen 的程序槽/数据 FIFO 中即为零。** inst_queen 读闸 `(rd_inst_cnt < wr_inst_cnt) && extra_data_exist`（inst_queen:628/:641）**只数个数、不验内容**，组合读 `r_inst[z][rdi_addr]` 如实转发零。

## J.3 两个候选 pinpoint（v12 探针判别）

**C1 = 写通路首批 16B 腐蚀（首选）**：host 每 stage 重填该 lane 指令（done 复位 wr_inst_cnt/base 后 SGDMA 重下）。首批 chunk（尤其非对齐 run 起点的部分块——BAD-C 同一路径）偶发以全零数据落地 → inst@0 槽=零。同族病史：BAD-A 缺段、BAD-C 边界块双写、route2 wrapper 写响应 bug——**同一 SGDMA 下载通道的第四种病**。骰子 = 静态易感性（地址对齐/块长）× 动态触发（DMA/AXI/HBM 状态、烧入边际）。

**C2 = 重填握手竞速**：start 排队弹出的时刻写未落地——响应闸内容盲放行（WAIT_SEND 等到 wr≥1 即放行，不管槽里是不是零）；加剧变体：virgin lane `w_prog_done` 立即为真（0>=0）幻影 done（:413-415）；`rdi_data_valid = |r_rdi_data_valid_tmp`（:150）**四路 OR** 跨 lane 误触发 + `rdi_data` 按 `rdi_iqsid_new` 选路（:151）在 lane 切换时串台。骰子 = host 写/DMA/doorbell 多路径时序差逐 launch 漂移。

**判别探针（v12 同捆，~3 组 <40bit）**：
- `g_iq27_wri`：inst_queen(27) 写口 {wri_vld, wri_addr[3:0], wri_data[12:0], wrd_vld, wrd_data[11:0]} —— **抓到 wri_data=0 写入 = C1 实锤**；5 笔全非零但首笔晚于 start_new = C2 实锤。
- `g_iq27_refill`：{rdi_start_new, rdi_done, rdi_iqsid_new[1:0], r_wr_inst_cnt[2:0]@lane, r_siq_base_addr[3:0]@lane, r_rdi_data_valid_tmp[3:0]} —— 握手时序全相。
- `g_iq27_fetch`：iic(27) {rdi_addr_valid, rdi_addr[3:0], r_inst_siq_cnt[3:0], r_fetch_pending} + queen(27) {r_mem_wr_cnt[5:0], r_mem_rd_cnt[5:0]} —— 取指地址序列与弹推账。

## J.4 v12 修复包（与探针同捆一次构建）

- **F1（内容闸）**：inst_queen 响应条件 += **本 stage 槽已写位图**（rdi_done 清、wri 置位；`written[z][rdi_addr]==1` 才放行）——未写槽永不服务，WAIT_SEND 等真写。⚠️ 不用 valid 位本身做闸：稀疏布局若含合法零 NOP 槽会误杀；位图区分"未写"与"写了零"。C2 类杀。
- **F2（幻影 done 禁）**：`w_prog_done` 追加 `r_wr_inst_cnt[iqsid_new] != 0`——空 lane 不得即 done。C2 变体杀。
- **F3（响应解串台）**：`rdi_data_valid = r_rdi_data_valid_tmp[rdi_iqsid_new]`（一路选一，废四路 OR）。C2 变体杀。
- **F4（queen 名额不漏）**：发射分支 `r_executing_inst_cnt+1` 追加条件 `w_mem_data_tmp[0]`——invalid 拍不占 outstanding（反正永无完成）。挂死后半段账变干净，为将来"错误恢复/重试"留路。
- 探针：J.3 三组 + 保留 v11b 全部 143 口。

**预期判读**：C1 实锤 → 修在写通路（host 自查首批 chunk 路径 + 可选 doorbell 前 readback 校验；RTL 侧可考虑下载完成校验位）；C2 实锤 → F1/F2/F3 已类杀，复发即 err 落 CSR 0x028 可读。

## J.5 host 侧零构建可行动作

1. 挂死复现时 **CSR 0x028 读数**：bit2（ldbaxi invalid_issue）应恒 1——已验证的通道；若新挂组出现其它位（stb/ds 族），队列族无关结论扩证。
2. ~~**下载自检实验**：同一 case 连跑 N 次，每次 doorbell 前 host 对 q27 lane 首批 16B 做 SGDMA readback 比对（如通路支持）——若 readback 即见零而挂死同 stage = C1 实锤零构建定罪；若 readback 恒对而仍挂 = C2 权重升。~~ **【§37.2 勘误：此路线作废】** J.5 实验走了完整"假阳性→反转→裁决"弧线：run1 抓到 34B 全零初判 C1 实锤 → 金丝雀复核发现**未用偏移同样全零** → `_slv1_poison_test.py` 一锤定音：rsqrt 双 PASS（写能落、引擎正确执行）+ 写后读恒零 = **slv1 IQ 窗 host 侧 write-only，任何读回恒零**。读回全零不是腐蚀证据，板子全程健康（11-01 scan 脚本头注释早有预警，当时未入档）。**C1/C2 的零构建判别路线全部关闭，唯一窗口 = v12 写口探针 g_iq27_wri。**
3. 对调实验（I.6）继续有效：V-a′ 已实锤为"首拍零指令"，对调后预测挂法变为缺首槽 16 拍 AR（[16,16,16,4] 形态）——可二次确认"首槽位置脆弱"本质=首批下载脆弱。

# 附录 K：§37 接受——v12 构建号令已发（2026-11-04，RTL 侧）

## K.0 结论先行

host §37 三点全部接受：J.5 读回路线勘误已落（上节 J.5-2 划线作废）；C1/C2 判别唯一窗口 = v12 写口探针；**v12 构建号令已执行并交付：3683 全量流过 resolve/insert/impl、ROUTED_FINAL 差 2ps 被硬门禁掐（ILA 内部发夹线，routed DCP 未存）；3761 impl-only 续跑 16:37 DONE——豁免门禁按设计触发（终点在 u_ila_0 内），DRC/bitgen 全零 Err，bit+ltx+MD5 已交付 `/ic/project/IPSet/public/v12_bit_20261104/`（16:40）**。F1-F5 + 4 组判别探针 + v11b 全部 143 口保留（总量 146 组/2922bit < 4096 上限）。R 通道知会已备案为独立待修项（K.4），不进 v12。

**构建史（两次返工，RTL 逻辑零变化，终版=端口镜像）**：
- **bsub 3666**（02:44）：synth 过（exit=0、0 Error），resolve 闸卡下——`g_iq27_wri`/`g_iq27_refill`（generate 作用域内 wire+assign 镜像）在综合网表中**整组消失**；iic/dly_queen 同写法镜像正常解析。
- **bsub 3669**：脚本执行位缺失秒退（exit 126，无关 RTL）。
- **bsub 3670**（03:46）：改 mark_debug **寄存器**镜像重发——resolve 再卡同两组。Infos 计数指纹（1119 vs wire 版 1124）证明 3670 编的确实是 reg 版源，**排除共享盘陈旧文件**；diag20 查 3670 DCP：F1 寄存器 7373 细胞在、dbg_iq_* 零痕迹。
- **bsub 3679**（05:4x，md5 鲜度闸版 3670）：如预判死于 resolve 闸，自行退出。
- **diag23 杀手证据**（非 OOC 综合 smi_iq）：inst_queen 模块级 mark_debug reg 镜像 cnt=0（连 reg 形态也被扫），iic 线镜像对照 36 网存活——**终案根因：inst_queen 内凡是"纯调试负载"的逻辑锥（无论 wire 还是 reg 形态）都被综合静默扫掉，无警告无日志；存活充要条件=镜像源/通路带功能负载**（iic/dly_queen 镜像分接功能路径信号→活；err_*_ovf reg 带 err 输出口负载→活）。
- **终版形态（屋证防弹型）**：①inst_queen 新增**调试输出口** `dbg_iq_refill_o[70:0]`（assign 直驱）——口驱动锥在层级边界有功能负载，永不可扫；②smi_iq 级 mark_debug **wire** `dbg_iq_refill` 分接该口（dbg_iic_fetch 同款已证形态）；③wri 镜像上移到 **smi_top 级** mark_debug wire `dbg_smi_iq27_wri` 直拍功能总线 `{iq_wri_vld[27], iq_wri_addr[27*9+:9], iq_wri_data_all[OFF_27+:13]}`（dbg_smi_crd_iq_27_26 同位置同款已证形态）。位段布局、组宽（23/71）一字不变。
- **diag24 存活铁证**（非 OOC 综合，PARA_IQ_ID=27，md5 闸 SRC_FRESH after 1 poll）：`dbg_iq_refill[*]` **71/71 网全在且 MARK_DEBUG=1**，iic 对照 33 网如常——与 diag23 的 cnt=0 同一证据强度，反向。
- **bsub 3683**（06:10，md5 闸 SRC_FRESH after 1 poll）：**resolve 闸终破**——`g_iq27_wri`=23 @`u_smi_top/dbg_smi_iq27_wri`、`g_iq27_refill`=71 @`u_iq_27/dbg_iq_refill` 双双 FOUND（端口镜像架构实战成立）；synth 指纹 1184 Infos（独立第三指纹，实锤编的是端口版源）。impl 全流走完（opt→place→physopt→route→post-route physopt→二轮 route），时序收敛弧线 -2.143→-0.399→**-0.002**：**ROUTED_FINAL 硬门禁掐在 setup_ws=-0.002ns**（hold +0.003 净），phys_opt 32-953 明指最差路径经 **u_ila_0**——ILA 采样路 2ps 发夹线，DUT 功能零影响；但门禁先于 `write_checkpoint`，**routed DCP 未存**。
- **bsub 3761**（11:43，impl-only 续跑，**16:37 DONE**）：门禁升级为**自验豁免型**——slack∈[-0.010,0) ∧ 最差路径终点在 u_ila_0 层级内 → 打印 `DBG_TIMING_WAIVED` 放行；终点不在 ILA 内照旧 error（DUT 真路径绝不豁免）。从 3683 的 insert DCP（top_ila.dcp 335MB）起跑，实跑 ~2.9h。轨迹与 3683 逐位复现（首轮 -2.143→-1.612→-1.200/-0.951→-0.860→-0.399、二轮 -0.084→-0.066→**-0.002**），physopt 32-953 三次明指最差网在 **u_ila_0** 不可改善（DUT 干净旁证）；`DBG_TIMING_ROUTED_FINAL setup_ws=-0.002 hold_ws=0.003` → **豁免按设计触发**：终点=u_ila_0/inst/ila_core_inst/u_trig/.../u_srlD/S1/D（ILA 触发匹配 SRL 片），`DBG_TIMING_WAIVED` + `DBG_DRC_OK fatal=0` + routed DCP 落盘（16:31，3683 失去的存档）+ bitgen 8 线程（bit DRC 0 Err）→ **`DBG_IMPL_OK` 16:37**。同一根 2ps 发夹线：3683 = 硬门禁掐死 2.5h 白跑；3761 = 自验豁免 15 分钟 bitgen 收场——豁免门鉴定理成立。
- **v12 bit 已交付（16:40）**：`/ic/project/IPSet/public/v12_bit_20261104/`——bit MD5 `eb89dd9287825b809ac88da957d13dd9`（71,647,978 B）、ltx MD5 `353f6b0764accc614da4dc5a84603438`（784,303 B）、MD5SUM.txt 存档（md5sum -c 双 OK）。ltx 实测：4 组新探针全在且位宽精确（wri 23 / refill 71 / fetch 27 / memcnt 12），v11b 旗舰全保留（q27_issue 18b、crd_iq_27_26 12b、ovf 28 路 × smc_more[1..7] 全列）。**WNS -0.002（ILA 内豁免）/ WHS +0.003 / DRC 0 Err / bitgen 0 Err**。上板动作见 K.5。

## K.1 v12 修复清单（F1-F5，全部落在 SMI 三个文件）

- **F1 落地写范围闸 + 请求保持**（smi_iq_inst_queen.v）：响应条件在计数闸（rd<wr）之外追加**范围闸** `(rdi_addr - base) < wr_cnt`——只有"已落地写覆盖的槽"才服务（连续程序假设早已硬编码在 iic 取指序列 base,+1,+2,... 中，范围闸强度=既有协议假设，无新增约束）。**闸挡请求不丢**：iic 的 rdi_addr_valid 是单拍脉冲而 rd_inst_cnt 请求即计数，被挡请求若丢弃必死锁（**旧设计在慢滴注下本就死锁**，本次一并修复）——新增单条目请求保持（iic 收发锁步 ≤1 在途，1 个保持寄存器足够），写落地当拍重服务，**流自节流到写落地速率**。处女槽（上电全零）自此永不可读。
- **F2 幻影 done 禁**（同文件）：`w_prog_done += wr_cnt[iqsid_new]!=0 && !hold_pending`——start 弹出时零落地写不得即 done；末笔请求在保持中不得早产 done（rd 账记请求不记响应，无此守卫最后一拍会被 hold 吞掉还发 done）。健康协议（写完才 doorbell、被 start 的 lane 必有程序）下两守卫恒满足，零行为变化。
- **F3 响应解串台**（同文件）：`rdi_data_valid = r_rdi_data_valid_tmp[rdi_iqsid_new]`（废 4 路 OR）。plain 分支恒等价；EXTRA_DATA 的 WAIT_SEND 态不再跨 lane 误触发（q14 的 FIFO 弹出配对同步修正）。
- **F4 invalid 不占 outstanding**（smi_iq_dly_queen.v ×4 发射分支）：`exec_cnt+1` 追加 `if(w_mem_data_tmp[0])`；同拍 crd_done 的四种组合逐一正确（valid+done=不变、valid=+1、invalid+done=−1、invalid=不变）——§36.4 挂窗"exec_cnt 卡 1 永漏"正解。invalid 拍自此对信用账完全隐形。
- **F5 iic start 挂起锁存**（smi_iq_iic.v）：start 弹出时 amount==0（写未落地）→ 锁存 pending，等 lane 武装（amount!=0）再发首取指；顺手修复旧 IDLE 在 dly_queen_afull 下**丢 start** 的潜伏洞。健康协议下 amount 弹出时已非零，零行为变化。

**设计复审抓获并已修正的两处自伤**（记录在案）：①保持重服务初版带计数闸——请求已计数，rd==wr 后永挡 = 自 deadlock，已改为仅范围闸；②"已服务"判据初版漏 EXTRA_DATA 的 FIFO 非空条件——q14 会丢请求，已并入（`!EXTRA_DATA || extra_data_exist_data`，参数常数折叠，plain 队列零开销）。

## K.2 探针清单与判读表（4 组/133bit，最终位段）

> **采样说明（3683 终版）**：`g_iq27_wri`=smi_top 级 wire 直拍功能总线、`g_iq27_refill`=inst_queen 调试口 assign 直驱→smi_iq 级 wire——**两组皆为组合分接，零采样延迟**，与 iic/dly_queen 线镜像同拍可比，跨组对拍无需任何修正。（3666 wire 版被扫→3670 reg 版亦被扫，diag23 定案"inst_queen 内纯调试负载锥必被综合静默扫除"；终版端口+父级线形态经 diag24 实证 71/71 存活，详见 K.0 构建史。）

| 组 | 位段（MSB→LSB） | 内容 |
|---|---|---|
| `g_iq27_wri[22:0]` | [22] / [21:13] / [12:0] | wri_vld / wri_addr[8:0]（[21:20]=lane、[19:13]=slot）/ wri_data[12:0]（[0]=指令 valid、[7:4]=brst）——**写口直取** |
| `g_iq27_refill[70:0]` | [70:43] / [42:11] / [10:7] / [6] / [5:4] / [3] / [2] / [1] / [0] | base3..0（各7b）/ wr_cnt3..0（各8b）/ valid_tmp[3:0] / can_send / iqsid_new / rdi_done / start_new / req_hold / req_served |
| `g_iq27_fetch[26:0]` | [26:19] / [18:11] / [10:4] / [3] / [2] / [1] / [0] | iic state / siq_cnt / rdi_addr / rdi_addr_valid / fetch_pending / **start_pending** / amount_nonzero |
| `g_q27_memcnt[11:0]` | [11:6] / [5:0] | queen r_mem_wr_cnt / r_mem_rd_cnt（iic→queen 弹推账） |

**C1/C2 一锤判读**：
| 板上观测 | 裁决 |
|---|---|
| 挂死 stage 的 `g_iq27_wri` 抓到 wri_vld=1 ∧ **wri_data[12:0]==0** | **C1 实锤**——写口数据即零，病灶在 SGDMA 下载通路（修在通道层/host） |
| 5 笔写全非零 ∧ **首笔 wri_vld 晚于 start_new**（refill 组时序） | **C2 实锤**——竞速；且 F5/F1 已自愈，该 stage 应迟而正确地完成 |
| `start_pending=1 ∧ amount_nonzero=0` 持续数拍后放行 | C2 活捉现场 + F5 工作正常 |
| `req_hold` 挂起→写落地→`req_served` 脉冲 | F1 自节流工作正常（slow-drip 自愈） |
| 仍挂死且 wri 5 笔齐、全早于 start、无 hold、无零写 | C1/C2 均脱罪——升级回引擎/链路层（v11b 143 口全量仍在，按 I.5 表续查） |

## K.3 行为变化边界（回归风险评估）

- **健康协议（host 写完→doorbell，既有全部 PASS case）**：弹出时 amount!=0（F5 不挂起）、范围恒真（F1 不挡）、wr!=0（F2 恒过）、plain 分支 F3 恒等价、valid 拍 F4 恒走原路——**逐条零行为变化**。
- **病态流（全是改善，无回归）**：①start 早于写落地：旧=幻影 done 静默跳 stage 或处女槽零指令发射；新=挂起等首写+自节流，stage 迟但**正确完成**。②慢滴注：旧=响应丢失死锁；新=hold 重服务自愈。③invalid 拍：旧=永漏 1 outstanding；新=不占名额。④BAD-A 式空程序 start：旧=假 DONE 静默跳；新=响亮挂死（CSR 0x028 + ILA 全账可查）——**诊断性改善**：静默数据错误变可定位挂死。
- q14（smi_ds_t，EXTRA_DATA）同获 F1/F3/F5 加固；其 FIFO 配对经 F3 修正。

## K.4 待修备案（不进 v12）

**dispatcher R 通道未接线**（host §37.3 知会）：slv1 IQ 窗 host 侧 write-only（§37.2 poison test 实锤写后读恒零）。若设计意图本应可读，读路径接线是**独立待修项**——与挂死根因无关、属新功能，评估要点：slv1 窗在 wrapper 的 R 通道接线/读返回零的真因。待 v12 上板裁决 C1/C2 后另行排期。

## K.5 v12 上板动作（bit 交付后）

1. 烧 bit（SOP：`pcie_disable_fatal_err.sh 0000:83:00.0` → JTAG → `pcie_hot_reset.sh 0000:83:00.0`；只扫 83:00.0）。
2. 回归 4 挂 case + reduce_mean 阳性对照（v11b 已愈，v12 不得复发）。预测：若 C2，4 case 全愈且 ILA 可见 F5/F1 自愈痕迹；若 C1，挂死再现但 `g_iq27_wri` 抓到零写=写通路铁证，修在通道层。
3. 挂死先读 CSR 0x028（v11b 解沉五路 err 粘滞，写 bit7 清）。
4. ILA 触发建议：`g_smi_q27_issue[17]`（发射闸）上升沿，窗位 25%，判读按 K.2 表。

## K.6 下次构建：探针删减预案（host 2026-11-04 提出，RTL 侧接受并定闸）

**背景**：host 问"-0.002 未收敛是否探针加太多，已验证的探针可否删减"。答：①-0.002 不是 DUT 未收敛——唯一负裕路径在 **u_ila_0 触发匹配单元 #69 的 SRL 检测链内**（纯调试布，3683/3761 两建逐位复现=确定性；DUT 全路径干净，hold +0.003）；②但"探针总量推高 ILA 触发逻辑规模→发夹线概率上升"的因果成立（146 组/2922bit → 匹配单元已排到 69 号），删减原则接受。

**删减时点闸**：**C1/C2 板上裁决 + 4 挂 case 机制闭环之后**执行，不得提前——v11b 143 口是 K.2 判读表末行（C1/C2 均脱罪→升级回引擎/链路层）的续查火力，裁决前删减=缴械。

**删减候选清单**（按"机制已闭环"置信度排序，执行前逐条对照板上结果确认）：
1. **residue 证伪组**（附录 H/J 字节账算术已闭环，期望值最低）；
2. **CRD 链拍平镜像大组**（`dbg_crd_ldb_chain` 53b + `dbg_crd_ldbaxi_chain` 62b，v9 为定罪 lsu 运输段所设；若 CSR 0x028 五路 err 粘滞 + ovf 28 路已覆盖链路诊断可退）；
3. **lsu_state_26/27**（R1 已修，v10 板上 mm_qkvo 2/2 逃脱部分验证）；
4. **stb/stbaxi/ds 三链镜像**（STB 族挂死痊愈确认后可退）。

**不删探针的等效替代**（若删减评估成本高）：豁免门禁已自验化（slack∈[-0.010,0) ∧ endpoint∈u_ila_0 才放行），同类 ILA 发夹线今后自动放行；2ps 违约最坏后果=触发比较器某拍误配，**不影响捕获数据与 DUT 功能**。删减的真实收益是降布局拥塞与 impl 时长，不是"修时序"。

# 附录 L：§38 接受 + SMI SPEC 长度/识别层核对终案（2026-11-04，RTL 侧）

> **⚠️ 勘误（2026-11-04 §39，详见附录 M）**：L.0 的"C1 整段丢失实锤"判词**作废**——挂死 stage2 的 IQ_EN=0xf09ec3ff 中 bits[27:24]=0，q24-27 整组禁用，p3 的 q27 静默=设计使然（冻结值=p2 终点），本就不该有流量。L.3 的"24,720B 单 DMA 跨 6×4KB=7 子 burst"几何**不成立**——实测 stage2 下载=1110 笔 ≤64B pwrite/8864B/零 4KB 跨界，1545 beat≈WSTRB 展开。L.1（SPEC 识别层核对）与 L.2（beat 坐标推导）作为**方法学结论仍然成立**，但其应用前提（该 stage 使用 q24-27）不存在。

## L.0 §38 验收接受：C1 终判（写通路整段丢失）与双签名同根

host v12(1104) 验收收官，基础项全过（reduce_mean 188.1ms 保持治愈、34 launch 前段全过），回归分裂为双签名：

- **mm_down ×3 + qkvo = 写丢失变体**（新签名 0x00020200）：F1 停摆**正确**（范围闸如实挡住从未写落地的槽）、intr=0、3/3 确定、节拍免疫。ILA 三窗：p1/p2 健康节律（位图预置→rdi_start@1024→refill 翻→@1031 首发→done 清图）俱在；**p3 挂窗 q27 写口 30µs 零 strobe**（iq27_wri 恒 0x300000={vld=0, sid=3, cnt=0}——cnt=0 与 axi_addr_clr 跨 stage 清零自洽；queen_mem_cnt 冻结 0x186={6,6}=p1+p2 的 1+5 笔）。**compute stage 的 q27/q26 程序段一笔写 strobe 都未到 queen**。
- **rotate = 写零变体**（旧签名 0x00212201）：strobe 落地但内容全零 → F1 内容盲放行 → invalid-issue 照旧、intr=1。

双签名同根：**C1 从"首 chunk 腐蚀"升级为"整段丢失"实锤**，断点在 H2C→SGDMA 写通路（1545 beats=全 case 最大下载，3/3 锁定=静态易感性×动态触发）。F1/F4 设计有效性由干净停摆签名板上验证。

## L.1 SMI SPEC 核对：长度/识别层无 bug（应 host "微指令长度不一、是否一直在修识别"之问）

**SPEC 模型**（SMI Spec V0.0.1 已提取核对）：微指令变长 6B~22B、跨 1-3 个 16B beat；控制字 41bit（普通 ID）/50bit（LSU ID 24-27，INC 域 4→13bit）；`WR_INST_WIDTH = 41/50 + BIT_CODE`（BIT_CODE：STB 50、STB_AXI 102、LDB 56、LDB_AXI 104、SHIFTUP 135、RtoVR 7、INTADD 18、FP16MUL 8、FPADD 10）。

**逐条核对结果**：dispatcher 静态槽位图与 SPEC 全部吻合——IQ24[196,208]=13B=⌈100/8⌉、IQ25[209,227]=19B=⌈152/8⌉、IQ26[228,241]=14B=⌈106/8⌉、IQ27[242,261]=20B=⌈154/8⌉、IQ28-91 RtoVR [262+6r,267+6r]=6B=⌈48/8⌉、IQ92[646,655]=10B、IQ93[656,661]=6B（46b 余 2bit）；`smi_iq_cru_widths.vh` 30 个 ID 宽逐字段一致。

**关键澄清**：dispatcher **不是运行期"识别"指令**——它是编译期静态槽位图：host 预摆指令到 ID 固定区间，dispatcher 只做 384bit 滑窗拼装 + 常量 BOFF_i/BS_i 判齐 + 固定位抽取。**运行时不存在长度解析，识别层不可漂移**。F1-F5 修的是下游 inst_queen 重填握手，从未动识别。

**识别层脱罪三证**：①v12 同 bit 同 run 内 stage1/2 q27 写口 6 次正常提交（静态表错必每次同挂）；②BAD-A 当年 host 偏移表 196/228/502 与 RTL 槽位逐一对上；③mm_down 前 34 launch 全过。

## L.2 长度视角的真实着力点：beat 坐标指纹

由槽位图推出各指令提交的 GIF beat 坐标（beat n 装字节 [16n,16n+15]）：

| 指令 | 槽位 | 首拍 | 提交拍 BOFF | 共享性 |
|---|---|---|---|---|
| IQ24 | [196,208] | 192 | **208** | 208 与 IQ25 共享 |
| IQ25 | [209,227] | 208 | **224** | — |
| IQ26 | [228,241] | 224 | **240** | **240 与 IQ27 共享**（q26 末字节+q27 前 14B） |
| IQ27 | [242,261] | 240 | **256** | — |
| IQ28 RtoVR | [262,267] | 256 | **256** | 256 与 IQ27 共享 |

**一个 [192..256] 连续 beat 洞即精确产生"LSU 簇+RtoVR 全静默"签名**。但 v12 实测更狠：1545 beats ≈ 37 趟全平面布局，每趟都扫 q27 字节一次，零提交 = **整段 burst 消失**（逐拍概率丢失必留幸存趟的部分提交，与实测矛盾；per-pass 定位重复丢失物理上不可信）。

## L.3 wrapper 拍级审计（smi_axi_wrapper.v 通读）

数据通路 = DW_axi_gs 直通 assign（gif_valid=mread|mwrite 等，L99-103），拍级无丢拍结构；响应账 per-command（gif_mlast 计数，2026-10-30 route2 修）；host DMA 正常完成 + 门铃响 = B 响应账平。**整段消失的最简物理解释在 XDMA 描述符/地址层**（24,720B 跨 6 个 4KB 边界 = 7 子 burst 描述符链），主战场在 host 驱动/XDMA 配置，RTL 拍处理不是首嫌。

## L.4 v13 输入（host §38 ①-⑤ 照收 + RTL 侧两条）

1. 修 SGDMA 写通路（大 burst 边界，BAD-A/BAD-C 同管区）——主战场 host 驱动/XDMA；
2. 保留 F1-F4（板上已验证）；3. 保留全部探针；4. 窗口 RAM 内容读回探针（照加）；5. 双签名同查。
- **⑥ GIF 口探针**（dispatcher 输入边界：gif_valid & gif_write & addr[13:0] & wstrb[15:0] + 首 32b 数据 + beat 计数）——一刀切三分：beat 没到 GIF=host/XDMA/互联丢；到而地址/wstrb 错=wrapper/DW；到且对而无 commit=dispatcher。比 ④ 更上游，两者并加。
- **⑦ 下载完整性对账**（可选，治病根类）：per-sid beat 计数 + doorbell 时比对，不一致→err 中断。host→queen 全链零完整性反馈（IQ 窗 write-only 无回读、dispatcher 丢拍无告警、$display 仅仿真）是 C1 藏四轮的结构原因。

**host 侧零构建实验（v12 在板今天可跑）**：①stage3 下载拆两个半尺寸 DMA——挂点动/消=尺寸/边界触发，不动=地址/内容相关；②rotate 在 DMA 前打印下载源 buffer——先查"全零"是否源头即零。

**板态警示**（host §38 留档）：v12 在板 + stage3 挂死现场保留中（NO_AUTO_RESET；exec_cnt=0, outst=0, mem_cnt=0x186, INT=0x00020200）——下次板上操作前需 reset_smi 或重烧。

# 附录 M：§39 接受——§38 勘误（C1 判词作废）+ 病灶再定位 + v13 设计（2026-11-04 晚，RTL 侧）

## M.0 勘误链与失误认领

host §39 实验①流记账牵出互锁证据，§38/L.0 核心判词被推翻，RTL 侧接受并逐条勘误：

1. **掩码误读（根）**：挂死 stage2 的 IQ_EN=**0xf09ec3ff**，bits[27:24]=0x0 → **q24-27（STB/STBAXI/LDB/LDBAXI）整组禁用**。低位掩码解码使能集 = q0-9, q14, q15, q17-20, q23, q28-31（21 条）+ 高位字（q68-70 等，host 计 ~40 条计算侧队列）。stage2 下载流 1110 笔与 q26/q27 槽**零重叠（0 笔 0 字节）**——ILA p3 的 q27 全静默=**设计使然**，冻结值（wri 总线 0x300000、mem_cnt 0x186={6,6}）恰为 p2 终点保持。§38/L.0 盯的是一条本就不该有流量的队列。
2. **第二重否定**：p3 存量计算探针复核——q68-70 refill 正常完成（inst_vld/rdi_done 0→0x7）、fp16mul/addtree/shiftup/shiftdn/uvr/fpadd 全动、bank3_addra 满扫 0x00-0x1f。**下载实质送达、计算启动后短脉冲冻结**。"整段丢失"双杀。
3. **RTL 侧失误认领**：L.0 的"零 strobe=beats 未到"推断裂在未把 **stage 的 IQ_EN 掩码叠加到探针预期**上——v11b 时代挂窗确为 q27 invalid-issue（rotate 类），便把"挂死 stage 用 q27"的假设带进了 mm_down 判读。**立规（今后所有 ILA 判读第一步）：先用该 stage IQ_EN 掩码回答"这条队列在这个 stage 本该有流量吗"，无掩码叠加的静默判词一律无效。**
4. **L.1/L.2 仍成立**：SPEC 识别层核对（静态槽位图=⌈W/8⌉ 逐条吻合、非运行期解析）与 beat 坐标推导方法学不受影响；rotate stage12 的 q26/q27 invalid-issue 仍是真实现象（该 stage 确实使能 q26/q27）。

## M.1 实验判读吸收与几何勘误

- **实验①（stage2 拆半 671/439 笔 + 2ms 间隔）**：挂点纹丝不动（0x00020200、CSR=0，与对照逐字一致）→ **地址/内容相关**，与"大 burst 边界/描述符链切分"互斥。**几何勘误**：stage2 下载实测=**1110 笔 ≤64B pwrite / 共 8864B / 零 4KB 跨界**；§38 的 1545 beat ≈ XDMA 512b→128b + 稀疏写 **WSTRB 展开**（~1.4 GIF beat/笔），非单一连续大 burst。L.3 的"24,720B/7 子 burst"模型作废；XDMA 描述符层嫌疑存活形态=**1110 个微描述符的数量/索引/竞态**，非边界切分。
- **实验②（rotate srcdump）**：挂 stage12 的 q26×30+q27×9 源 buffer 全 0x01 头、字段规整**非零**；板上同 stage q27 invalid-issue（bit0=0）→ **rotate 写零=传输/落盘环节造零实锤**，host/tvgen/case 层全脱罪。
- **旁证**：实验① run1 骰子中 stage1 写零（CSR=0x8）→ mm_down 的**写零变体仍活**，与 rotate 同族。

## M.2 病灶模型：H-A vs H-B，及 RTL 侧三分细化

host 二元假设：**H-A**=计算侧某队列部分写丢失→数据流死锁；**H-B**=F1-F5 族逻辑回归。两者同符合"确定性 5/5 + pacing 免疫 + CSR=0（~40 条计算队列 v12 全盲、err 全沉）"。

RTL 侧补第三格，判别表升为三岔（⑥⑦⑨ 组合一刀切）：

| 观测 | 判定 | 指向 |
|---|---|---|
| ⑦ GIF 口 per-sid beat 账**亏** | **传输丢失** | XDMA 微描述符跳项；⑥逐拍捕获直接点名丢哪笔 |
| ⑦ GIF 账**平** 但 ⑨ 某 queen wr_cnt **短** | **dispatcher 装配缺** | beat 到了没 commit——wstrb/BOFF/乱序违 SPEC L394 顺序假设（1110 微 pwrite 使乱序/稀疏 strobe 首次成为活嫌疑，BAD-C 同族） |
| ⑦ 平 ∧ ⑨ 全满 | **H-B 逻辑回归** | F1-F5 族；⑨ 闸态 + ⑧ err 位图定位 |

**统一嫌疑（write-loss 与 write-zero 的单根候选）**：XDMA 驱动微描述符表**索引/竞态**——跳项=丢失（H-A）、src 错指零页=交付零（write-zero），天然解释确定性（表布局静态）、pacing 免疫（非时序）、尺寸无关（实验①拆半挂点不动）。RTL 修不了这一层，但 ⑥⑦ 让它**可见**：GIF 口拍到零内容 beat=芯片边界坐实交付零；per-sid 账亏=跳项坐实。

## M.3 v13 设计（备好待号令，不构建）

**保留**：F1-F5 全量；q27 旗舰探针组（q27_issue/iq27_wri/refill/fetch/memcnt/crd_iq_27_26/err 三分/CSR 0x028 五路）；ovf 28 路（28b，便宜，store 类 case 仍需）。

**新增**：
- **⑥ dbg_gif_wr**（wrapper→dispatcher 边界）：流式 `{gif_valid&gif_write&saccept, gif_addr[13:0], gif_wstrb[15:0], gif_wdata[31:0]}`=62b + ILA 深窗（触发=下载期首拍；深度内装不下 1110 拍则以 ⑦ 账为主、ILA 抓尾段）+ 末拍快照寄存器。
- **⑦ 下载完整性账**：per-sid **beat 计数**（gif_valid&write&saccept 按 addr[13:12] 分桶，4×16b）+ per-sid **commit 计数**（wri_vld 按提交时 dec_sid 分桶，4×16b）→ **CSR 只读**（新诊断字 0x02C/0x030；IQ 窗 write-only 不影响 CSR 读）+ 32b ILA 镜像。host 下载后软件比对 manifest，**不做 RTL 侧 doorbell 硬比对**（零风险）。rst/axi_addr_clr 清零。
- **⑧ 计算 queen err 解沉**：v11b 三路 err（inorder|underflow|invalid_issue）粘滞从 {24-27,92} 扩到**全 94 lane**——3 类型 × 4×32b 位图 = 12 个 CSR 字（0x034-0x060 区）+ int_clr 清 + 汇总位入 0x028  spare + 中断事件。**前置审计**：计算 lane 的 queen 包装与 LSU 不同，err 信号可能不存在——缺则**在发射处补 bit0-valid 检查**（计算 lane 的零内容发射当前完全不可见，这本身就是诊断空洞）。成本=wiring + 少量校验逻辑。
- **⑨ 计算队列状态探针**：挂死 stage 使能集并集（mm_down stage2：低字 21 条+q68-70；rotate stage12 掩码**待 host 提供**；q26/q27 已覆盖）× 每 lane `{wr_cnt[6:0], rd_cnt[6:0], f1_gate_hold, inst_vld}`=16b，~30 lane ≈ **480b**。**铁律合规**：inst_queen 内部信号一律调试输出 PORT 引出 + 父级 mark_debug wire（v12 两连翻车教训，diag23/24 实证形态），禁 wire/reg 镜像。

**删减资助**（K.6 预案激活——所监视机制已闭环或降优先级）：residue 证伪组、CRD 链拍平镜像 115b、lsu_state_26/27、stb/stbaxi/ds 三链镜像 + SMC1-7 stb_diag（两挂 stage 掩码均不含 store lane）。预计释放 ~500-700b ≈ 新增量，**ILA 总量持平**（~2900b），时序发夹线风险不升。

## M.4 host 侧残余零构建动作

1. **XDMA 描述符表 dump**（最直接）：挂死 stage 下载的 1110 项描述符逐条列 src/dst/count——src 指零页=写零实锤、跳项=写丢实锤，一刀到传输层真相。
2. rotate stage12 的 **IQ_EN 掩码**（⑨ 探针并集需要）。
3. 挂死现场读 **CSR 0x028**（v11b 五路粘滞已在板）：rotate stage12 现场若在 q27 粘 invalid_issue=写零变体 err 现形；mm_down 现场 CSR=0 与"err 全沉在盲 lane"自洽。
4. 板态：v12 在板 + rotate stage12 写零挂死现场保留（NO_AUTO_RESET）——下次板操作前 reset_smi 或重烧。

## M.5 状态

v13 构建号令**未发**；⑥⑦⑧⑨ 设计就绪待令。~~报告 §39 文件尚未同步到 dnode28~~（**已到位**：20:56 md5 da9f917f ✓，逐行复核见附录 N）。

# 附录 N：§39/§40 逐行复核接受 + v13 终版设计（构建令就绪级）（2026-11-04 深夜，RTL 侧）

## N.0 §39/§40 接受 + 附录 M 三处微修

报告已到位（20:56，md5 `da9f917f32c73c0c06ee090b2516717c` ✓ 双端一致），§39/§40 逐行复核完毕，全部接受。对附录 M（基于 host 聊天摘要先行写成）微修三处：

1. **stage2 精确使能集 = 52 条**（M.0.1 的"~40"作废）：word0 `0xf09ec3ff` = q0-9,14,15,17-20,23,28-31（21 条）+ word1 = q32-35,42-63（26 条）+ word2 = q66,68,69,70,93（5 条）；v12 仅覆盖 68-70，**盲 49 条**。
2. **§38 观测本身即空（独立于掩码的第二作废理由）**：§39.1 第三组证据——wri_vld 在**健康窗 p1/p2 同样零命中**，因下载先于 doorbell 完成、ILA 触发在 rdi_start 根本拍不到写拍。故 p3"零 strobe"连"观测"都算不上：0x300000 只是末笔显示器残值。**v13 ⑥ 的触发因此必须放下载期（stage 首写拍），不得再放 rdi_start。**
3. **F1/F4 设计验证存续**：rotate 写零仍被 F4 invalid 拦截（rotate stage12 与 mm_down run1 stage1 两现场 `CSR_0x028=0x8` 为证）——F4 的自检+粘滞链路在板上按设计工作，这是 v11b/v12 诊断基建的第二次实战立功（第一次=0x20001 捕获）。

§39.6 对 H-A/H-B 的表述、§40 几何五要点、内核静默事实、host 可见性边界（真实 SGDMA 环在内核态，⑦ 补的正是这段盲区）全部照收。

## N.1 三岔表几何更新（§40 供证吸收）

| 岔 | §40 后状态 |
|---|---|
| 岔1 账亏=传输丢失 | 待 ⑥⑦ 裁决；内核静默（1110/1110 成功、dmesg 无错）与"跳项/src 错指"无声腐败相容，XDMA 微描述符仍是首嫌 |
| 岔2 账平但 commit 短=装配缺 | **乱序成分压低**（单 fd 顺序 pwrite，乱序只能出在驱动/引擎内部）；**稀疏 wstrb 几何确认但健康 stage 同形** → 残余成分=特定稀疏几何触发的装配边界（wstrb=0 拍移窗/BOFF 边角）——**可用仿真零板裁决**（N.3-a） |
| 岔3 全平=H-B 逻辑回归 | 待 ⑥⑦⑦b 裁决；确定性+pacing 免疫最贴合 |

附带一行检查（host 有表现成 awk）：**per-dst push 数 max**——q_addr_cnt 7bit/queen 128 深，若某 lane 单 stage push>128 则计数回绕→F1 范围闸基数失真（确定性、pacing 免疫、stage2 专属=全 case 最大写量，形式上恰是 H-B 族候选）。先验低（1110/52 均摊 ~21），但一行可查，查掉即安葬。

## N.2 v13 终版设计（构建令就绪级）

**关键架构修正：账目放 CSR，不放 ILA。** ILA 只留动态，计数全走 CSR 只读——CSR 读在挂死现场可用（0x028 已证）、NO_AUTO_RESET 保持、零 ILA 成本、host 软件对账无 RTL 硬比对风险。

- **⑥ dbg_gif_wr**（wrapper→dispatcher 边界）：`{gif_valid&gif_write&saccept, gif_addr[13:0], gif_wstrb[15:0], gif_wdata[31:0]}` = 62b；**存储限定**（仅 accept 拍入 FIFO，1545 拍下载流可整段装下）+ **触发=stage 下载首拍**（非 rdi_start，N.0.2 教训）。
- **⑦ per-sid beat 账**（新小逻辑）：4×16b，gif_valid&write&saccept 按 addr[13:12] 分桶 → CSR 只读（0x02C/0x030）+ 32b ILA 镜像；rst/axi_addr_clr 清零。
- **⑦b per-lane commit 账（零新逻辑）**：dispatcher 既有 `q_addr_cnt[93:0]×7b` **直接引出**至 CSR 只读（4 lane/32b 字 × 24 字，0x040-0x094 区）。每 stage 落账 = 该 lane 本 stage commit 数，host 对 manifest 逐 lane 点名；**BAD-C 式双 commit 也会以 count>预期显形**。
- **⑧ err 解沉扩 94 lane**：三路（inorder|underflow|invalid_issue）× 4×32b 位图 = 12 字（0x034-0x060 区）+ 聚合位入 0x028 spare + 中断事件 + int_clr 清。**lane-class 审计已收口（结论=纯接线，无需补逻辑）**：`smi_iq` 是 per-lane 模块，每 lane 一个 `u_smi_iq_dly_queen`，v11b 三路 err（smi_iq_dly_queen.v:181-183）在**共享模块内 → 全 94 lane 早已具备三路检查（含计算 lane 的 bit0-valid invalid 自检）**；`err` 口经 smi_iq:352 到 smi_top `iq_err_sink[93:0]` 向量（名即史：沉底）。v11b 只接了 5 lane 到 0x028。⑧ = dly_queen 加 [2:0] err_detail 口 → smi_iq 口 → smi_top 向量扩展 → ctrl_regs 位图，**零新检查逻辑**（铁律合规：err reg 本带 mark_debug+keep 且驱动 err 口=功能负载，PORT 扩展同形态安全）。
- **⑨ 计算队列动态探针（瘦身为 3b/lane）**：mm_down52 ∪ rotate-compute13 − 68-70 已覆盖 = **53 lane × {inst_vld, f1_gate_hold, rdi_done} = 159b**。计数全在 ⑦b，ILA 只看闸态动态。**合规铁律**：queen 内部信号一律 PORT 引出+父级 mark_debug（v12 两连翻车形态）。
- **删减资助（K.6 激活）**：residue 证伪组、CRD 链镜像 115b、lsu_state_26/27、stb/stbaxi/ds 三链 + SMC1-7 stb_diag（两挂 case 的挂 stage 掩码均无 store lane）。新增 ⑥62+⑦32+⑨159 ≈ 253b < 删减 ~500-700b → **ILA 总量净降**，时序发夹线风险下行。
- 保留：F1-F5 全量、q27 旗舰组、ovf 28 路、CSR 0x028 五路。豁免门禁照旧。

## N.3 构建令时序：两个零构建动作先行（改变构建**内容**，非仅时间）

- **(a) 岔2 几何 replay 仿真**：dispatcher 单测（TEST5/6/7 基建在）按 `_kexp_stage2_desc_table.txt` 的 1110 笔 (off,len) 几何重放 GIF 拍流（wstrb 由 off/len 合成），比对 per-lane commit 账 vs manifest——装配缺若存在，零板复现+定位。**需要该表中继到 dnode28**（当前不在盘）。
- **(b) ⑧ lane-class err 审计** ~~（纯源码，进行中）~~ **已收口**：纯接线（N.2 ⑧），不再门控构建令。
- ~~两者~~ (a) 预计 1 天内收口 → **收口即发构建令**。若 (a) 定罪装配 bug，修复随 v13 同建，省一轮 bit。

## N.4 写零变体的 LDB 专属性 = 可观测性保留

目前全部写零观测都在 LDB stage（rotate stage12/33、mm_down run1 stage1）——但这**可能是可观测性假象**：⑧ 审计证实全 94 lane 的 invalid 自检**早已存在**（共享 dly_queen 模块），只是 89 条 lane 的 err 沉在 `iq_err_sink` 未接线。⑧ 正是判别器：若 v13 上线后 compute lane 也撞 invalid → 写零是全程性传输腐蚀，面更大；若仍只 LDB 撞 → 造零机制对 q26/q27 下载流有选择性。两种答案都直接塑形修复靶心。

## N.5 中继请求与板态

- 报告腿已通（✓ 致谢中继）；**待中继：`_kexp_stage2_desc_table.txt`**（+ `_kexp_split3.log` 若便）→ dnode28 任意路径，我侧用于 N.3-(a)。
- 板态：v12 + rotate stage12 写零现场保留（NO_AUTO_RESET；INT=0x000c0d01，CSR 0x028=0x8）——动板前 reset_smi。

---

# 附录 O：§41-43 全收 + q_addr_cnt 语义裁定 + 岔2 replay 终判 + v12 构建时长归因 + v13 发车（2026-11-05，RTL 侧）

## O.0 §41/§42/§43 全收登记

- **§41**：N.0/N.1/N.2 照收确认；push max=81（@0x108c/@0x1094）<128 登记；beat 粒度翻案（162/132/130 破 128 ×3）→ O.1 裁定；文件中继已抵达并被 replay 消费。
- **§42**：N.0-N.5 照收互认；⑦b 账放 CSR 已按 N.2 落地（O.5）；N.4 可观测性保留随 v13 ⑧ 上线即闭。
- **§43**：方法学验证 PASS（host-only 复演 == 板上实测，1110 runs/8864B/len_hist 逐字节一致）——replay 向量可信度的独立佐证；qkvo_m16 ≡ mm_down **几何孪生**（全数字逐字一致）→ 一张 replay 表覆盖两个确定性挂死 case，已照此执行；rotate LDB 原型 beat max=69 <128 → 回绕假说对 rotate 家族不适用（与写零骰子变体的机制分野一致）；beat 账订正接受（1545 IQ 逻辑拍 → 1110 pwrite → 1517 AXI 拍，Δ28=同格合并，账平无悬账）；p3 冻结点=排空级联而非齐停 → H-A 饥饿族形态，与 v13 ⑥⑦ 判别设计兼容。

## O.1 q_addr_cnt 语义裁定：push（commit），非 beat —— 回绕假说双粒度安葬

§41.0.3 请 RTL 一行裁定，裁定如下：

- **语义 = push（commit）**。`smi_axi_dispatcher.v:600`：`if (iq_wri_vld[k]) q_addr_cnt[k] <= q_addr_cnt[k] + 1'b1;`——`iq_wri_vld[k]` 是 lane k 向 queen 的**落写 strobe**，每装配满一个 16B 格脉冲一次，与地址相位 beat 无关。`gen_addr`（:617-623）post-increment 采样，首 vld 对应 addr 0。
- **结论一（语义安葬）**：beat 粒度 162/132/130 与本计数器无关（它从不按 beat 递增）；push 粒度 max=81 < 128 → 7bit 不回绕，F1 闸基数失真的 H-B 族候选安葬。
- **结论二（实证协同安葬）**：M0 replay 把含最坏 lane（81 push）的完整 stage2 几何（1517 拍）打进真 dispatcher RTL，1142/1142 commit 逐字节全对——任何 lane 计数回绕/地址别名必以 commit 错序、缺笔或数据错显形。全对即无回绕。
- **附带澄清（v13 ⑦b 语义同源）**：q_addr_cnt 清零锚 = `axi_addr_clr_rise`（stage 起点，= smi_iq_done_r 上升沿），与 ⑦ sid_beat_cnt 同锚。⑦b 直接引出该**既有**计数器，零新逻辑，host 按 push=commit 对 manifest 即可。

## O.2 岔2（dispatcher 装配）几何 replay 终判：板上形态全对，安葬

- **输入**：`_mm_down_stage{0,1,2}_runs_local.txt`（文件真值 68B/272B/8864B，3/15/1110 runs；展开 beats 7/31/1517）。golden = case 文件 per-lane 期望 commit 序列。TB 在 run 边界（= SGDMA pwrite 命令间隙）插 3 拍 idle —— 即板上 AXI 真形态（M0）；`+define+NO_GAP` 去 idle 为 M1 压力变体。
- **M0（板上形态）**：stage0 **PASS**（2 lane/4 commit）、stage1 **PASS**（2 lane/16 commit）、**stage2 PASS（52 lane / 1142 commit 逐字节全对）**。
- **M1（NO_GAP 拍背靠背）**：stage2 FAIL 720 错 = 7 笔 commit#0 数据错（同槽第二写高字节被吞：got 高位清零 vs exp 有数）+ 36 lane 缺 713 笔 commit（仅 42/52 lane 有产出）。机制 = 无间隙下同格吞并（same-cell boundary collision）。
- **判定：潜伏脆弱属实，但板上不可达。** SGDMA 每 pwrite 命令自带间隙，M1 几何永不上 AXI 线；M0 全对即板上装配无 bug。**岔2 安葬。** 该脆弱登记为已知边角——v13 ⑦b per-lane commit 账即其板上判官：若间隙假设在任何 case 破裂，账必缺。
- **剩余岔**：H-A（GIF 之上传输丢失）vs H-B（F1-F5 回归）。v13 ⑥ gif_wr 是第一判别器：gif 层 wdata 已零 → H-A 坐实；gif 层非零而 queen 写口（g_iq27_wri）零 → dispatcher→queen 段。

## O.3 stage_0/1 字节真值注记（防后续对账歧义）

host 叙述曾写 stage0=34B / stage1=136B；**文件真值 = 68B/272B**（runs 表逐行求和，3/15 runs），恰为 2×。replay 向量由文件生成、golden 由 case 文件生成，两侧同基准 → replay 结论不受叙述差影响。后续对账一律以 runs 表 / case 文件为准。

## O.4 v12 构建时长归因（"上一次为什么那么久"终答）

单次 impl 明细（elapsed，3761 与 3683 两轮实测几乎逐秒一致）：

| 阶段 | 耗时 | 备注 |
|---|---|---|
| opt_design | 8m54s | |
| place_design | 1h02m49s | |
| phys_opt #1 | 52s | |
| route_design #1 | 1h59m23s | router 主战场 |
| phys_opt #2 | 8m19s | |
| route_design #2 | 1h15m56s | |
| **impl 合计** | **≈4h35m** | +write_bitstream 5m |

- **两次 impl ≈ 9.2h，占全程 ~10.5h 的 88%。**
- **根因一（门禁位置 bug，已修）**：硬门禁原在 write_checkpoint 之前，3683 在 WNS -0.002（2ps，终点在 u_ila_0 内部 SRL，非 DUT）被掐死 → 全量重跑。3761 起门禁移到 write_checkpoint 之后 + 豁免流（slack∈[-0.010,0) 且终点在 u_ila_0 → DBG_TIMING_WAIVED）实战成立：同线 2ps，3683 死、3761 WAIVED 过关（WHS +0.003）。
- **根因二（router 在 ILA 内部打转）**：route 两段合计 3h15m ≈ impl 的 71%；worst path 终点全在 u_ila_0 SRL（触发匹配逻辑），非 DUT。**探针位宽是第一杠杆**（K.6 预案据此定闸）。
- **v13 响应**：2922b → 420b（-86%），SMC 侧探针全删（用户号令：SMC 已验证通过；判读职责由 CSR ⑧/⑦b 接管）。预期 impl 显著低于 4.6h；豁免门禁照旧保留一次 WAIVED 的可能。
- **v13 实测（bsub 4699，2026-11-05 06:44 DONE）——杠杆成立**：opt 5m46s（v12: 8m54s）/ place 54m48s（1h02m49s）/ route#1 1h29m50s（1h59m23s）/ route#2 26m17s（1h15m56s）；**impl ≈3h10m（-31%），全程 wall 3h53m（02:51→06:44）**。WNS **+0.008** / WHS **+0.006** **干净收敛，WAIVED 未触发**，DRC 0 Errors，一次发车即中（无 v12 式两轮）。**撤回**：断线监视期（05:00-12:45 工具通道失效）我曾据 04:58 陈旧数据外推"route 打转、杠杆判词反转"——实测证伪，特此登记作废。

## O.5 v13 终版清单（已发车，bsub 4699）+ 对 N.2 的三处偏离（全登记，无静默）

**实现**（6 RTL 文件 + probe_spec + capture + preflight）：

- dispatcher：⑦ `r_sid_beat_cnt[3:0]×16b`（is_iq 按 dec_sid 分桶，axi_addr_clr_rise 清零）+ `dbg_sid_beat_cnt`；⑦b `dbg_q_addr_cnt` 94×7b 扁平引出（既有计数器，零新逻辑）。
- dly_queen `err_detail[2:0]` = {invalid_issue, underflow, inorder}（既有 sticky reg 直引，零新检查逻辑）；inst_queen `dbg_req_hold_o` = r_req_hold。
- smi_top：94-lane gen_err_map 三位图 + macro/stub/bridge 全接线 + ⑥⑦mirror⑨ mark_debug 线（`dbg_smi_gif_wr[62:0]` / `dbg_smi_sid_beat[31:0]` / `dbg_smi_addr_clr` / `dbg_smi_lane_dyn[158:0]`，53 lane×3b {inst_vld, rdi_done, f1_hold}，k0=q0@[2:0]，k52=q93@[158:156]）。
- ctrl_regs：5 新口 + CSR 0x02C/0x030（sid_beat）、0x034-0x054（三路 err 位图各 3×32b）、0x058-0x07C + 0x084-0x0B8（qacnt 24 字）。0x080 RTL_VERSION 不动。
- 探针 18 组/420bit（新 4 组/255b + 留 14 组/165b）；capture 触发：download/load → gif_wr 首 sid0 IQ 拍（accept=1 ∧ addr[13:12]=01，pos 64）；hang → addr_clr（pos 512）；start → rdi_start（pos 0，不变）。
- 验证：VCS 全 SMI elaborate 0 error；TFIPC 排查收口（未接口仅三项，全为 v13 前既有：`error_inst_queen`×16 / `outstanding_inst_num`×67 / `cfg_en`×1）；preflight 适配 v13 组名后 PASS。

**对 N.2 的偏离**：

1. **0x028 未动**：N.2 的"聚合位入 0x028 spare + 中断事件 + int_clr 清"未实施。理由：0x028 五路位分配自 v8 冻结且 host 侧已有掩码解析（word2=0x7080 掩码混淆教训）；三路 err 在 0x034-0x054 已全量可读，聚合位纯冗余；中断接线引入新软件契约，收益不抵风险。err 位图清零靠 per-case reset_smi（err reg 本就 sticky-until-rst_n）——与 N.2 ⑧ 设计语义一致，仅不额外加 int_clr 路径。
2. **⑦b CSR 地址段微调**：N.2 写 0x040-0x094 → 实为 **0x058-0x07C（word0-9）+ 0x084-0x0B8（word10-23）**。原因：三路 err 位图各占 3 字（94bit→96bit）用满 0x034-0x054；0x080 RTL_VERSION 保留字穿插。qacnt word k = {4'b0, cnt(4k+3), cnt(4k+2), cnt(4k+1), cnt(4k)}，每计数 7b。
3. **新增探针 253b→255b**：gif_wr 63b（accept 限定后）+ sid_beat 32b + addr_clr 1b + lane_dyn 159b = 255b，与 N.2 估算差 2b。总量 420b 远低于 4096 上限。

**发车记录**：`run_build_v13.sh`（9 文件 md5 鲜度闸，20min 超时大声失败，防 3670 型陈旧文件白跑）→ `bsub -q normal -m enode6 -J build_v13` = **job 4699**（2026-11-05 02:51 提交；鲜度闸首检 9/9 即过，synth 起步）。watch_v13.state 每分钟落行 + 5 分钟心跳监视。

**验收记录（06:44 DONE，exit=0）**：synth 0 Err（1176 Infos，新指纹≠v12 1184，证明 v13 RTL 实入）→ resolve 18/18 一次 FOUND（v12 曾 3 轮）→ impl exit=0。交付 `/ic/project/IPSet/public/v13_bit_20261105/`：`aiacc_u280_8smc_100mhz_debug.bit`（md5 `0f0b0ef3df646a683a72380ef9f0efef`）+ `.ltx`（md5 `c47d27f0c04042d4a8531da0de19eea5`）+ MD5SUM.txt；ltx 18 组探针全清点（gif_wr 64 / sid_beat 33 / lane_dyn 160 / iq27_wri 24 / iq27_refill 72 / iic_fetch 28 / queen_mem_cnt 13 / q27_issue 19 / 其余单比特组齐）。

## O.6 bit 交付后的板上协议（预登记）

1. reburn SOP 照旧（pcie_disable_fatal_err → JTAG 烧片 → pcie_hot_reset；只 rescan 83:00.0）；板态现为 v12 + rotate stage12 写零现场，动板前 reset_smi。
2. 捕获：download（gif_wr 首 sid0 IQ 拍）→ C1 判别：gif 层 wdata 零 = H-A 坐实；gif 非零而 queen 写口零 = dispatcher→queen 段。hang（addr_clr 沿，窗居中看下载全程）；start（rdi_start）。
3. 挂死现场 CSR 对账（NO_AUTO_RESET 可读）：0x02C/0x030 sid_beat vs 下载期望拍数；0x058-0x0B8 qacnt vs manifest 逐 lane（多 = BAD-C 式双 commit 显形；少 = 丢失定位到 lane）；0x034-0x054 err 位图（N.4：compute lane 撞 invalid → 写零全程性腐蚀；仍只 LDB → 造零对 q26/q27 有选择性）。
4. rotate LDB 表自动生成留作 bit 后选项（rotate case 目录未定）。

# 附录 P v13 板上验收应答（2026-11-05 回归 + CSR 账首读，host 报告 slv1_pass_fail_analysis_20261105.md）

## P.0 定性纠偏：v13 是纯观测构建，回归结果 = 完美对照

v13 内容物 = CSR 账（⑦⑦b⑧）+ ILA 探针（⑥⑨），**数据通路零功能改动**。8-case 回归挂组身份跨 1101/1102/1104/1105 四次独立烧写零变化，这恰恰证明观测逻辑不扰动功能（对照组成立）——"修复不成立"判词适用于功能修复构建，不适用于本构建。本构建的设计目的是**判别**，而判别已经由 ⑦ 账一读出结果（P.1）。"≥2 次独立重烧挂组清空"的验收规约照旧保留，适用于将来的修复构建。

## P.1 ⑦ 账判决（host 读对的那部分）：丢失在 dispatcher 输入之上，H-A 坐实

mm 三 case 挂死瞬 **0x02C = sid_beat{sid1,sid0} = 0**。语义：自上一 batch-done（axi_addr_clr_rise）清零后，dispatcher 输入**零 sid0/sid1 IQ 拍**。这是 lane 无关的全局账、位于 dispatcher 的第一级 qualify，host 读址正确、结论成立：

**beats 消失在 GIF 输入之上（XDMA 引擎/描述符环/互联路由段）→ H-A（传输丢失）坐实；dispatcher 装配、94 queen、引擎链路对本族全部脱罪。** 岔2 几何 replay（O.2 M0 逐字节全对）+ ⑦=0 互锁：SMI 内部在几何压力最大时仍字字正确，而板上连一拍都没到。

## P.2 ⑦b 读址纠偏（O.5 偏离登记 #2 的板上回声）

v13 的 qacnt 实际地址 = **0x058-0x07C（words 0-9，lane 0-39）+ 0x084-0x0B8（words 10-23，lane 40-93）**，不是 N.2 旧规划的 0x040-0x094。host 按旧址读到的区间实际内容是：

| host 读的 | v13 实际内容 | 本次读数含义 |
|---|---|---|
| 0x040/044/048 | ⑧ underflow 位图 | 全 0 = 无 underflow（有效证据） |
| 0x04C/050/054 | ⑧ invalid 位图 | 全 0 = 无 invalid（有效证据，见 P.3） |
| 0x058-0x07C | ⑦b qacnt words 0-9（lane 0-39） | 真 qacnt，全 0 有效 |
| 0x080 | RTL_VERSION | **应读 0x00042200**；若原始 dump 此处为 0 → 探针寻址整体不可信，先对 0x080 自检 |
| 0x084-0x090 | ⑦b qacnt words 10-13（lane 40-55） | 真 qacnt，全 0 有效 |
| **0x098-0x0B8** | ⑦b qacnt words 14-23（lane 56-93） | **未读** —— mm stage2 工作集的一半（q56-63, q66, q68-70, q93）无数据 |

注意 P.1 的判决不依赖 ⑦b（⑦ 是全局账），但"逐 lane 对账"这一环必须按 P.6 修正读单补全。

## P.3 0x028 bit3 语义终答（host 交接 #2"位图语义待 RTL 解"）

RTL 取证（ctrl_regs:441/320/293/256 + smi_top.v:536 + dly_queen:187-189）：

- 0x028 = {27'd0, `diag_err_queen_r[4:0]`}，位序 **{bit4=err_ds, bit3=err_ldbaxi, bit2=err_ldb, bit1=err_stbaxi, bit0=err_stb}**（smi_top.v:536 `queen_err_in({err_ds, err_ldbaxi, err_ldb, err_stbaxi, err_stb})`）→ **bit3 = err_ldbaxi = q27（LDB-AXI）queen 三路 err 之 OR**。这是 v8 冻结的旧 5-lane 粘滞字，v13 未动其语义。
- 清零路径三条：rst_n / cfg_rst（reset_smi）/ int_clr(wdata_l1[7])。回归流程 attempt 间有软复位 → bit3 = **当次 attempt 内**事件；但 attempt 内跨 stage 粘滞 → 无法单凭它定位到 stage12。
- dly_queen:187-189：`assign err = inorder|underflow|invalid; assign err_detail = {invalid, underflow, inorder};` —— **err 标量 ≡ err_detail 三路之 OR，同源同粘滞**。因此 err_ldbaxi=1 当且仅当 0x034[27]（inorder）| 0x040[27]（underflow）| 0x04C[27]（invalid）。
- host 区间覆盖 0x040（underflow）与 0x04C（invalid）且报 0 → **可证伪预测：prefill_rotate 的 q27 事件类型 = inorder（0x034 bit27），恰在其读取区间之外**。下次挂死读 0x034 即验；若 0x034 亦 0 而 0x028=0x8 → v13 位图接线 bug（纯观测性），RTL 侧认修。
- 解读：inorder = dly_queen 信用回传顺序检查（r_crd_inst_cnt）= **信用链族事件**，与历史上 rotate 写零的 invalid 拦截是不同类型。它与同帧 sid_beat=0 不矛盾：err 是 attempt 内较早 stage 的考古层（粘滞至今），而最终挂死形态（LDB stage 零推进 + ⑦=0）仍是传输丢失。**prefill_rotate 与 mm 家族共享同一最终死因（下载未达），差异仅在 attempt 内是否先触发过一次信用链 err。**

## P.4 下一刀（预登记判别树的 ⑥，一次运行定属主）

在 mm 确定性挂点（如 mm_down）上板执行 gif_wr 双触发捕获：

1. **触发 A（现成 download 模式）**：accept=1 ∧ addr[13:12]=01，pos 64。
   - 触发且 wdata 非零 → GIF 层有拍而 ⑦=0 → 计数器/qualify 逻辑 bug（RTL 可查）；
   - 触发且 wdata=0 → 传输造零直达 GIF 层，H-A 再钉深一层。
2. **触发 A 超时 → 触发 B（accept-only，任意 region）**：compare 改 `eq63'b1` + 62 个 X（capture_hw_ila.tcl 一行改动）。
   - 触发 → beats 到了但**错配路由**（capture 的 addr/wdata 字段点名错配目标）→ 地址解码/sid 错 → **SMI RTL 可修，修一处治全族成立**；
   - 仍超时 → beats 从未离开 XDMA/互联 → 属主 = host 驱动/XDMA IP 域，**SMI RTL 完全脱罪**，修复属主移交（描述符环/驱动插桩或 XDMA IP 配置）。
3. 辅助：挂死瞬读 XDMA 通道状态（busy/描述符指针/完成计数）——stalled-waiting-B（数据链路下方堵）vs completed-happily（搬到别处=错配）vs never-started（驱动环未发）三分，与触发 B 互锁。

**在此之前任何 SMI 侧"功能性修复"都是无靶射击**——⑦=0 已把靶子移到 GIF 输入以上，P.4 是定属主的唯一一刀，成本 = 一次确定性复挂。

## P.5 计数器活证对照（给 ⑦=0 补上最后一环）

健康 case（decode/rsqrt PASS）完成后读 0x02C：预期 sid0 计数 > 0（下载确实流过）→ 证明计数器端到端工作，挂死时的 0 才是有效证据而非死计数器。一行读数，随 P.6 读单同帧执行。

## P.6 修正读单（挂死瞬，一帧 32 字全覆盖）

```
0x02C 0x030                    ⑦ sid_beat 全 4 sid
0x034 0x038 0x03C              ⑧ inorder 位图（lane 0-93）
0x040 0x044 0x048              ⑧ underflow 位图
0x04C 0x050 0x054              ⑧ invalid 位图
0x058..0x07C step4             ⑦b qacnt words 0-9（lane 0-39）
0x080                          RTL_VERSION 自检 = 0x00042200
0x084..0x0B8 step4             ⑦b qacnt words 10-23（lane 40-93）
```

## P.7 prefill/reduce_mean 骰子挂的顺手对账

hw=sw+1 形态挂死时按 P.6 读单：⑦b 某 lane count > manifest 预期 = BAD-C 式双 commit 现形（⑦b 设计目的之二）；⑦=0 则与 mm 家族同型。逐 launch 掷骰特征与"竞态窗口边缘"解读一致，随主修复一并复验即可，不单独开刀。

# 附录 Q 板上账终判（2026-11-06，基于 host appendix_p_board_response）：病灶 = stage2 下载尾部 232 笔整段未到，SMI RTL 三路独立脱罪

## Q.0 数据源分级与三处解读纠偏（先清扫战场）

- **11-05 回归路径读数全部作废**（软复位后读 = 复位态全零，无证据力）；**11-06 NO_AUTO_RESET 挂死瞬 = 唯一有效账**。我的 P.1（基于 11-05 零值）随之正式撤回。
- **纠偏①：0x02C=3164 是 beat 数，不是"完成批次数"**。dispatcher:635-636 `else if (is_iq) r_sid_beat_cnt[dec_sid] <= +1` = per-beat 计数；host 自己的 P.6 初读（"beat 大量到达"）是对的，P.4 的反改（"批次数"）是错的。mm_down 单 case 也没有 3164 个批次可完成（INT hw=sw=2）。
- **纠偏②：P.4 捕获作废，其派生结论（"写零变体实锤""SGDMA 造零""dispatcher 脱罪于写零"）全部不成立**。gif_wr 位段 [62]=gif_valid&&gif_write、[61:48]=addr、[47:32]=wstrb、[31:0]=wdata（O.5 已登记）。p1"3069 拍恒 0080…"= 2^55 → **bit62=0**，addr 泊停 0x80；p4"0024…" → bit62=0，addr 泊停 0x24；p2/p3 同理。**四个窗口内 GIF 写有效位全程为 0 = 一拍真实写活动都没有**，"恒 0080/0024"是空闲总线的泊停地址电平。根因：host 在缺少位段布局时用了 `neq63'b0` 触发，在泊停非零电平上立即误触发。我交付的 download/download_any 模式均要求 bit62=1，对此假象免疫；ILA 窗内 sid_beat 恒 0 也自洽（窗口本就没有 beat——捕获全发生在下载开始前的空闲相）。
- **纠偏③：P.3"证伪"无效**（跨场景比较：0x028=0x8 来自回归路径，0x034=0 来自 11-06 场景，非同帧）。err ≡ OR(err_detail) 是 dly_queen:187-189 的结构等式，不可能被证伪；要判须**同一场景同帧**读 0x028 + 0x034-0x054。

## Q.1 有效硬事实链（mm_down 挂死瞬，NO_AUTO_RESET）

sid0 beat = **3164**（beat 确到 dispatcher）｜ err 三路位图全 0 ｜ qacnt：**lane 0-17、23 非零；lane 18-22 全 0** ｜ INT=0x00020200（hw=sw=2，两批完成已消费，stage2 挂着）。

## Q.2 细胞映射：板上零集与地址细胞精确对齐

SEW 槽位表（与 dispatcher 逐行一致）→ 各 lane commit 细胞（boff = (E/16)*16）：

| 细胞 | lane | 板上 qacnt |
|---|---|---|
| 0x80 | **17** | 非零 ✓ |
| **0x90** | **18, 19** | **全 0** |
| **0xA0** | **20, 21** | **全 0** |
| **0xB0** | **22** | **全 0** |
| 0xC0 | **23** | 非零 ✓ |

板上零集 {18,19,20,21,22} = 恰好且仅是 commit 细胞为 0x90/0xA0/0xB0 的 lane。**丢失按地址细胞过滤，不按 lane、不按时间随机。**

## Q.3 收据：runs 表扫描 —— 尾部 232 笔整段未到

对 host 自己的 1110 笔 runs 表（§43.1 已与板上描述符表逐字节核对一致）全扫：

- **细胞 0x90/0xA0/0xB0 在全表 1110 笔中只被 run#878-1109（最后 232 笔 / 384 beats）写入；头部 run#0-877 从不触碰这三格。**
- lane 18-22 的 golden commit 数 = 82/82/34/18/18，全部押在尾部段；lane 0-17、23 由头部段喂（板上有值；数值 ≈ stage2 残段 + stage3 早期流水推送，如 lane1=68=4+64）。
- M0 replay（同一张表、板上间隙形态）52 lane/1142 commit **逐字节全对** —— 证明这 232 笔**只要到达就必 commit**。

**判词：板上 stage2 下载流的尾部 232 笔 pwrite（384 beats，run#878-1109）整段从未到达 dispatcher。病灶在 GIF 输入之上 = host 下载提交/XDMA 执行域。** sid_beat=3164 与之一致（stage0/1 全到 + stage2 头部 1133 + stage3 早期流水 ≈ 3164；精确恒等式留 host 用各 stage 表闭合）。

## Q.4 dispatcher/SMI RTL 三路独立脱罪

1. **M0 replay 逐字节全对**：同一张表、52 lane 全 commit，含 18-22 —— dispatcher 的译码/装配对这组 lane 无缺陷。
2. **间隙单调性**：M1（全程零间隙 = 最坏情形）下 18/20/21/22 仍全 commit、19 仅丢 81/82 剩 1；M1 零 commit 集 = {0,6,34,44,47,50,52,55,60,63}，与板上 {18-22} **交集为零** —— 任何间隙形态都解释不了板上零集。
3. **签名不可达**：dispatcher 的唯一吞并机制（freshness 同址相邻对滤波）按"同地址相邻拍"作用，不可能产生"三个地址细胞全窗消失"的细胞过滤签名。

## Q.5 统一解释（全挂组一根因）

- mm_qkvo = mm_down stage2 几何孪生（§43 同一 replay 表）→ 同收据同零集；mm_qkvo_m16 同族。
- prefill_rotate = 同型截断打在 LDB 段（q26/q27 口）→ 信用链事件（err_ldbaxi=0x028 bit3）+ LDB stage 挂死 —— **同根（下载流尾部段丢失），不同受害 lane 段**。类型位图的同帧读数仍待补（Q.0③），已降为次要。
- prefill/reduce_mean 骰子 = 其表几何恰好落在截断边界附近，逐 launch 相移决定是否踩中。

## Q.6 给 host 的三件事（全程零构建）

1. **XDMA 执行对账**：挂死瞬读 XDMA 通道完成描述符/字节计数 —— 1110 笔表实际执行了多少？≈878/1133 beats = "提交完整、执行截断"（XDMA IP/驱动环域）；=1110 = "执行完整、地址去错窗"（驱动地址生成域）。一刀分裂两个 host 侧子域。
2. **下载提交路径代码审计**：run#878 处有什么边界？（循环分批/flush 边界/run 合并逻辑/描述符环回绕/BAD-C 式 64B 合并的残留副作用）——收据精确到 run 索引，直接 grep。
3. **（可选）正规捕获**：用交付的 `download`/`download_any` 模式（bit62=1 触发，capture_hw_ila.tcl 已修已同步）在下载相捕获 —— 看流在 ~run878 处断流，或看尾部段去了别的地址窗。prefill_rotate 的 runs 表给我，同脚本 5 分钟出同型收据。

## Q.7 口径登记（免再踩）

- gif_wr[62] = gif_valid && gif_write（**不含 ready 握手**）；空闲时 addr/wdata 泊停最后值 —— 非零 ≠ 有写。触发必须用 bit62=1。
- ⑦ 计数器 = per-beat、batch-done 沿清零；**流水下载下计数值含次 stage 早期拍**，单值不能按 stage 归属，须配合各 stage 表。
- 健康 case 跑完读 0 = 末批 done 清零的正常行为（host P.5-b 解读正确）；诊断只用挂死瞬半空态。

## Q.8 RTL 侧结论

SMI 无功能修复项。v13 观测构建（一次布全 ⑦⑦b⑧⑨ 账）+ 既有 replay 台已把病灶从"全芯片范围"钉到"host 下载流尾部 232 笔"，本轮定位**零新构建**。若 Q.6-① 证实 XDMA 执行层截断，缓解在 host 驱动（分批提交/环参数）或 XDMA IP 配置域 —— 均不需要 SMI 重构建。

---

# 附录 R（2026-11-06）：16B 写触发 SGDMA 通道死亡 —— 全案收敛到单一可证伪实验

**触发**：host 附录 Q 应答（报告 md5=0df614bb）——Q.2 提交路径审计独立复现本收据（run#878 = 唯二 16B run 之一、跨 0x1090 lane 槽界、BAD-C 形态非对齐起点），并点名 run#878 为"尾部段天然截断候选点"；Q.1（XDMA 完成计数）受 BAR 映射阻塞；Q.3 认为捕获脚本缺 region 限定触发（误读，见 R.4）。

## R.0 host Q.2 互证确认 —— 双方独立得出同一收据

| host Q.2 条目 | 本地复扫复核 | 判定 |
|---|---|---|
| 唯二 16B run = #878/#959 | 全表 1110 runs 中 len==16 恰好 {878 @0x1084, 959 @0x108c} | ✅ |
| 0x1090→lane18/19 commit `00000003` @run959 | run#959 data=`0000000000000003‖00000000801a0002`，高半（0x1094-109b）覆 lane19 尾字节 | ✅ |
| 0x10A0→lane20/21 `000300000003` @run1073 | run#1073 data=`00000000000300000003`（0x109c+10，覆 0x10a0-10a5） | ✅ 逐字节一致 |
| 0x10BA→lane22 `000000000003` @run1109 | run#1109 data=`00000000000300000003`（0x10ba+10） | ✅ 逐字节一致 |
| 尾段 878-1109 = 232 runs/384 beats | 本地复算 head=1133 beats / tail=384 beats / total=1517 | ✅ |

两份独立分析（host 按 commit 槽反查、RTL 按地址细胞正扫）收敛到同一段、同一起点、同一分布。**收据本身不再是争议点。**

## R.1 新决定性事实：全长谱排除法（本轮本地复扫 stage0/1/2 三表）

| 流段 | len 谱（去重） | 板上命运 |
|---|---|---|
| stage0（3 runs） | 14, 20, **34** | ✅ 全到（stage 完成） |
| stage1（15 runs） | 14, 20, **34** | ✅ 全到 |
| stage2 head run#0-877（1133 beats） | 6, 7, 8, 12, 13, **22** | ✅ 全到（qacnt lane0-17 非零实证） |
| stage2 tail run#878-1109（384 beats） | 8, 10, **16**, 18 | ❌ 整段未达 |

**尺寸 6~34B 共 12 种里，唯一从未被任何已到达流段验证过的尺寸 = 16**。而它恰好在全 case 历史上第一次出现的位置（run#878）= 截断点本身。22B、34B 都能过的通道，在第一个 16B 上整段死亡——**这不是"越大越危险"的渐进病理，是对 16B 这一特定传输形的定性反应**。

## R.2 假说 H-16B：SGDMA 通道层对 16B pwrite 形死亡（IQ 窗首发）

**判例**：§25 已定案"16B CSR 写 → SGDMA 通道层死亡，超 RTL 作用域"，host 侧永久禁令至今有效。本假说 = 同族病理在 IQ 窗的首次现身——CSR 窗与 IQ 窗共用同一 SGDMA 通道引擎，16B 传输形在引擎内 wedge，**自身及其后全部描述符静默丢弃**（无 err、无中断、无 RTL 可见迹象——与"通道层死亡超 RTL 作用域"的原判词逐项吻合）。

自洽性核查：
- **与三重脱罪完全兼容**：死亡点在 GIF 之上 → SMI 三路脱罪（M0 replay / 间隙单调性 / 细胞过滤不可达）不受影响，反而是其必然推论。
- **解释"零 err 零中断"**：通道死于 SMI 可见性之外，⑧ 三张位图全 0 是必然而非巧合。
- **解释四次烧写挂组零变化**：流内容不变 → 16B 写位置不变 → 截断点不变。
- **解释 pacing 免疫**：非时序竞态，是传输形触发。
- **对 §39 rotate 写零变体的潜在统一**：若通道 wedge 时数据面清零/冻结，下游所见即"写口置位+数据全零"（C1 签名）——rotate 与 mm 家族可能同根于 16B 形，仅 wedge 时的总线姿态不同。**待 T1 确认 rotate 流是否含 16B 写。**

与"host 提交循环截断"（驱动 loop bug）假说的判别 = **T2**（两者都预言尾部缺失，只有 T2 能分开"形触发"与"计数触发"）。

## R.3 三项零构建实验（按序，全部用现有 v13 bit）

**T1 — 流谱对账（5 分钟，纯文本，无需板子，最先做）**
对每个 case 的提交流（runs 表或等价 dump）数 16B 写：
```bash
awk '$2=="10"{n++} END{print FILENAME, n+0}' <各 case 流文件>
```
预测矩阵：

| case | 板上 | 预测 16B 写数 |
|---|---|---|
| decode/rsqrt、decode/rotate_half | ✅ 过 | 0 |
| decode/reduce_mean（9983 写） | ✅ 过 | **0（若 >0，H-16B 当场死亡——最锋利证伪点）** |
| decode/mm_qkvo、mm_qkvo_m16 | ❌ 挂 | >0（几何孪生，应含同型 16B） |
| prefill/rotate_half | ❌ 挂（LDB/写零签名） | >0 → 统一成立；=0 → rotate 单列 |
| prefill/reduce_mean | ⚠️ 骰子 | 待查；若 >0 且逐 launch 流可变（数据相关合并）则骰子可解 |

**T2 — 决定性实验（~15 分钟，v13 现有 bit，兼作修复）**
host 把 stage2 流中两笔 16B 写拆成 8+8（run#878: 0x1084+8 / 0x108c+8；run#959 同理；字节流恒等，M0 已证字节等价 ⇒ commit 等价），重跑 mm_down：
- **PASS → H-16B 成立，且修复同时到手**：host 合并/flush 规则加一条"永不发 16B pwrite"（把现有 CSR 禁令推广到所有 SGDMA 介导窗口），同规则回归 mm_qkvo / mm_qkvo_m16 / prefill_rotate → 预测挂组清空。
- **仍挂 → H-16B 死亡**：转 T3 线级仲裁 + Q.1 驱动插桩计数（判别"提交 878 笔"vs"提交 1110 笔、执行 878 笔"）。

**T3 — 线级仲裁（仅 T2 失败时需要；脚本已交付，见 R.4）**
同一挂死复现流程下两次 capture：① `download_any`（正对照，必触发）② `download_addr 0x1090` 跑到挂死。**0x1090 从未触发 = 尾部从未到达 GIF（线级实证，板上终审）**；触发 = 本收据被证伪（重大反转，回 dispatcher 域）。

## R.4 capture_hw_ila.tcl 已更新（澄清 Q.3 + 新增精确地址触发）

- **Q.3 系误读**：region 限定触发早已在交付脚本中——`download`（accept=1 ∧ addr[13:12]=01）与 `download_any`（accept-only）。缺的只是"任意指定地址"触发。
- **新增 `download_addr` 模式**（已同步 public/v13_bit_20261105/，零构建）：
  ```bash
  vivado -mode batch -source capture_hw_ila.tcl -tclargs \
      download_addr OUT_DIR HW_SERVER_URL LTX_FILE TIMEOUT_MIN 0x1090
  ```
  触发 = gif_wr bit62=1 ∧ addr[13:0]==0x1090（即 lane18/19 commit 细胞的首拍）。BASIC ILA 单比较器，T3 的两个实验分两次跑。
- 提醒（Q.7 口径）：gif_wr 无 ready，空闲泊停非零 ≠ 有写；任何 `neq63'b0` 型触发的捕获一律无效。

## R.5 账注（记录在案，不阻塞主线）

1. **lane23 qacnt 非零 vs 其数据来源全在尾段**：lane23 数据槽（0x10ba-10c3）与 commit 细胞（0x10c0）首触皆 run#1074（尾段），stage0/1 亦不触 lane18-23 任何槽（已扫三表）。在"尾段全丢"判词下 lane23 本阶段 commit 数应亦为 0，其非零读数的确切成因（qacnt 逐 lane 语义/跨 stage 粘性/端口映射）留作账注——**由 T2 终裁**：若拆 16B 后 mm_down PASS，则本账注自动失效（读数语义问题，非数据通路问题）；若 T2 仍挂且 lane23 形态不变，再回查。主证据链（18-22 全零 ⇔ 三细胞全窗缺失，host 已独立复现）不依赖此项。
2. **sid_beat=3164 的精确分解**（stage0/1 全到 + stage2 head 1133 + 次 stage 早期流水）恒等式仍留 host 用各 stage 表闭合，同 Q.7 口径。

## R.6 收敛声明（回应"一次排查出所有问题"）

本 campaign 的成本结构源于病灶位置：SGDMA 通道层 = host 软件可见性之下、SMI RTL 可见性之上的盲区，两侧各自的插桩都够不到，只能靠 v13 一次布全的观测账 + 挂死瞬保现场读数 + replay 收据三方三角测量。现在三角已闭合到一个**纯 host 侧、规则级、零构建**的候选根因上：

- **T2 通过 = 全案收官**：一条合并规则变更（禁 16B pwrite）+ 既有 v13 bit 按既定口径验收（≥2 次独立重烧、挂组 4 case 全清）。
- **下一次重建 bitfile 的唯一触发条件**：证据最终指向 XDMA IP 配置域且 host 规则无法规避。当前无任何证据指向该域。

---

# 附录 S（2026-11-06 续）：T1 裁决 —— H-16B 全称假说死亡登记 + 收窄/位置双轨裁决路径

**触发**：host T1 流谱对账（板上真实发射路径重建，chunk=64；len 谱来自 `_slv1_stage_plans` 静态重建 + `_slv1_plan_dryrun` 等价性背书）——三个 PASS case 全部携带 16B 写，附录 R 预测矩阵被三重证伪，最锋利证伪点（decode/reduce_mean 9983 runs 含 15 笔 16B 仍 PASS）命中。**RTL 侧无保留认领预测错误。**

## S.0 判决

**H-16B（全称：任何 16B 写 → SGDMA 通道死亡）死亡。** 死因：存在反例（rsqrt 2×16B、decode/rotate_half 2×16B、decode/reduce_mean 15×16B，均位精确 PASS = 这些 16B 写全部到达并正确落盘）。

## S.1 不动摇的两件事

1. **Q.2 收据独立成立**：mm_down stage2 尾部 232 runs/384 beats 未达 dispatcher → lane 18-22 零 commit——纯几何事实，不依赖任何 16B 假说。截断点 run#878 的身份（唯二 16B run 之一、跨 lane 槽、BAD-C 形态）也是几何事实。
2. **挂组 16B 计数关联成立**：rotate 64、qkvo 32、mm_down 86、qkvo_m16 8192（>0 ✓ 四行全中）；过组也含 16B（✗ 三行全错）。**⚠️ qkvo_m16 行权重降级**：4.55M runs 疑为 M=4160 静态展平全量，其"符合"依赖 dryrun 等价性覆盖，不作承重证据；承重行 = mm_down/qkvo/rotate。

## S.2 附录 R 自我勘误（两处，登记在案）

1. **R.1"12 种尺寸唯一未验证 = 16"表述错误**。复扫全 len 谱：已验证到达 = {6,7,8,12,13}（stage2 head）∪ {14,20,34}（stage0/1）；未验证 = **{10,16,18} 三种，全部只存在于丢失尾段**（首现序：16B@#878 → 18B@#1040 → 10B@#1041）。截断点选中 16 仅因它是尾段第一笔。形触发解读仍与数据相容，但"唯一性"是错的。
2. **头部 22B 写 65 笔全部为 16B 对齐起点**（off%16==0；跨界但起点对齐，到达无恙）——"跨界写"作为独立致死轴已死。剩余可分辨的形轴 = **起点对齐 × 长度** 的组合。

## S.3 收窄版 H-16B''：非对齐起点（BAD-C 形）16B 写 → 通道死亡

- 判据：off%16 ≠ 0 的 16B 写。run#878（0x1084，%16=4，跨 0x1080→0x1090）与 run#959（0x108c，%16=12）均命中；PASS case 的 19 笔 16B 若全部对齐则假说存活。
- 与 §25 CSR 禁令的关系：原禁令未区分对齐，机制层不自洽——仅作经验类比保留，不作机制证据。
- **死穴检验 = T1.5（纯文本，~10 分钟，零板子）**：三个 PASS case 的全部 16B 写按 off%16 分类。**任一非对齐 → H-16B'' 死亡，形假说轨道全部关闭。**

## S.4 位置型候选 P-RING（本轮新登记，独立于形假说）

run#878 处的累计账（含 stage0/1）：**896 descriptors = 7×128 整**（3+15+878；beats=1171、bytes=7184 均无整特征）。

若 XDMA/SGDMA 描述符环 = 128 槽，"第 8 次环填充的尾部静默丢失"与全部已知硬约束兼容（确定性 ✓ 四烧不变 ✓ pacing 免疫 ✓ 零 err ✓ 死亡点在 SMI 可见性外 ✓）。天然解释 mm 家族为何同一挂点（几何孪生 → 同一累计数）。

**反证与检验义务**（P-RING 要活命必须过这几关）：
1. reduce_mean 9983 descriptors 同路径却 PASS —— 必须解释为何不死它（候选解释：其上游合批/环回收节奏不同；host 查其 dryrun 描述符数与提交节奏）。解释不了 → P-RING 死。
2. qkvo = 几何孪生 → 预测同死于累计 896（host 全流表可验，零板子）。
3. rotate / qkvo_m16 截断点的累计 descriptor 数若也是 128 倍数 → 权重上调（需两 case 挂死瞬 qacnt 收据，v13 现成读单）。

⚠️ 896 的整 128 倍数也可能是巧合（先验不算极低），**登记为候选，不升级为判词**——上次"杠杆反转"教训在案。

## S.5 T2 决策树（回答"跳过 T2 / 无条件下发拆分"）

**两个都不选。** T1 之后 16B 拆分已失去全称依据；无条件改流 = 无假说扰动——流变会重掷截断落点，"换了个地方挂"不算修复，还浪费烧板周期并污染对照。判别先行：

```
T1.5（文本 10 分钟）：PASS case 19 笔 16B 的对齐分类
│
├─ 全对齐 → 分支 A（H-16B'' 存活）
│    └─ T2（拆 #878/#959 为 8+8，15 分钟，v13 现成 bit；拆分流须先过 dryrun 字节等价校验）
│         ├─ PASS → 收窄版定罪+修复同时成立
│         │    → host 合并规则：禁发非对齐 16B（或更保守：禁发一切 16B 合并产物）
│         │    → 挂组 4 case 同规则回归（v13 bit，既定验收口径）
│         └─ FAIL → H-16B'' 死亡 → 转分支 B
│
└─ 含非对齐 → 分支 B（形假说轨道全灭）
     └─ 主线转位置/执行域：
          · T3 download_addr 0x1090 线级仲裁（尾部到没到 GIF）
          · Q.1 驱动提交计数插桩（提交 896 vs 1110 笔）
          → 给出 {提交截断 / 执行截断 / 路由错配} 三分类
          · P-RING 检验清单（S.4 三项）
     （T2 降为可选长线：无假说支撑，跑也只作扰动观测，不进验收链）
```

## S.6 host 数据请求清单（全零构建，按序）

1. **T1.5**：rsqrt / decode/rotate_half / decode/reduce_mean 三流的 16B 写 off%16 分类（共 19 笔，一行 awk 的事）。
2. **P-RING 检验**：reduce_mean dryrun 描述符总数与提交节奏说明；qkvo 全流表（验累计 896 预测）。
3. **（可选）** rotate、qkvo_m16 挂死瞬 qacnt（P.6 读单现成）——给 P-RING 第二、三个截断点样本。
4. dryrun 等价性对 qkvo_m16 行（M=4160 展平）的覆盖声明。

## S.7 RTL 侧不变项

SMI 脱罪结论（附录 Q 三重独立）与零新构建立场不变；验收口径不变（≥2 次独立重烧、挂组 4 case 清空）。本轮 T1 杀死的是一个 RTL 侧提出的假说——这正是 T1 该做的事，收据与脱罪链经此反而更硬。

---

# 附录 T（2026-11-06 二更）：T1.5 终裁吸收 + 环回收语义裁定 + T-SUBMIT 决定性实验

**触发**：host 附录 S 应答（md5=f60722ff）——T1.5 判决、P-RING 检验（qkvo 896 互证 ✓）、reduce_mean 反证义务移交 RTL、dryrun 本体缺席披露、T2 纪律性未跑 ✓。

## T.0 T1.5 终裁：形假说轨道全灭（登记，不复活）

三个 PASS case 的 19 笔 16B 写**全部 off%16∈{4,12}、全部跨界、全部 BAD-C 形态**——与挂组 mm_down 的 86 笔形态完全相同却悉数到达。起点×长度作为判别轴整体作废，H-16B 与收窄版 H-16B'' 一并死亡。判别轴只剩**位置/执行域**——这本身就是 T1.5 的净产出。

## T.1 环回收语义裁定（回答 reduce_mean 反证义务）

**架构事实（源码钉死）**：`smi_top.v:144`——bulk IQ 下载走 **XDMA M_AXI SG 模式**（route-2 后 BAR 只剩控制面+32b 直写）。Xilinx XDMA IP 的 SG 引擎**逐 transfer** 走 host 内存中的描述符链；每笔 pwrite(≤64B) = 1 transfer = 1 描述符。**IP 内没有跨 transfer 的累计描述符状态**——"环"不在 FPGA 里。

因此 host 问的"环回收节奏"是**host 自己内核驱动（libxdma 或定制 fork）的属性**：32B SG 描述符、128 个/4KB 页、块链式分配、transfer 队列。RTL 侧能给的 IP 层事实已全部给出；reduce_mean 反证义务的剩余部分（其提交节奏为何不触发）只能由驱动事实回答。host 侧 grep 清单（驱动源码树，5 分钟）：`struct xdma_desc` 大小、描述符块分配粒度、有无 `desc_idx` 循环索引、transfer 队列深度上限、每 transfer SG nents 上限、write() 返回值与 transfer 完成 IRQ 的耦合关系。

**P-RING 裁定**：
- **纯累计位置版死亡**——我自己用 reduce_mean 执行这刀：9983 笔同路径穿越 78 个 128 块界（页界）无恙，任何与脉冲无关的"第 N 块界即死"规则被它一票否决。896=7×128 登记为 mm 家族的几何巧合（18+878 的必然结果），不再承重。
- **唯一存活形态 = P-WINDOW（脉冲门控）**：只有长脉冲把生产者持续压在引擎前方、跨越块界时才丢——mm stage2 脉冲 1110 vs reduce_mean 最大脉冲 694 是目前唯一兼容读法。
- **P-WINDOW 生死关 = pacing 旋钮定义**（权重极高，请 host 明确回答）：§3.1"pacing 免疫"的降速若是 **stage 间 sleep**，脉冲内洪峰未变 → P-WINDOW（队列深度型）仍活；若是**下载内逐笔节流**，队列深度被直接压平 → 队列深度型死，只剩结构计数型。一句话的差别决定半棵决策树。

## T.2 真正的下一刀：T-SUBMIT（运行时提交轨迹）

host Q.2 的"提交路径审计"是**静态表审计**（dryrun 意图背书——而 ④ 已披露 dryrun 本体缺席）；全案至今**没有运行时 syscall 轨迹**。这是当前信息密度最高的一刀：

- **实验**：u280.py 下载路径插桩，逐笔记录 `(stage, run_idx, offset, len, pwrite_ret)`，复现 mm_down 到挂死。
- **判别**：
  - **(a) 日志停在 878、或 #878 返回 short/error** → 提交侧截断，全案在 host 用户态/syscall 域收口；
  - **(b) 1110/1110 全部 ret==len** → 驱动认为 1110 个 SG transfer **全部完成**（SG transfer 完成 = 引擎 IRQ + 描述符状态写回，write() 才返回 len）→ 丢失段在"引擎声称完成"与"GIF 见到写"之间 = **XDMA M_AXI → NoC → wrapper → GIF 数据面**。
- **(b) 分支的含义反转警告**：提交完整 + 完成 IRQ 齐全 + 线上无写 = 病灶回到 FPGA 数据面（XDMA IP/互连层），不再是"host 域"。因此 **(b) 之后必须先跑 T3 再下任何结论**。
- **(b)+T3(0x1090 从未触发)**：唯一剩余域 = XDMA SG 引擎执行层 → 驱动插桩 dump 引擎完成计数成为不可绕过的内核工作（即原 Q.1，但此时它已升级为唯一路径而非可选）。

## T.3 实验阶梯（更新版，全零构建）

| 序 | 实验 | 成本 | 判别什么 |
|---|---|---|---|
| 1 | **T-SUBMIT**（syscall 轨迹插桩+复现） | ~30 min | 提交截断 vs 执行丢失 |
| 2 | P-WINDOW 文本验证：全 8 case 逐 stage 脉冲长度表 | 一行 awk | 挂点 stage 脉冲是否都 >694（reduce_mean 最大值）；prefill/reduce_mean 骰子脉冲是否贴 ~880 边界 |
| 3 | **T3** download_addr 0x1090（v13 现 bit + 已交付 tcl） | ~15 min | (b) 分支后：尾部到没到 GIF 线级终审 |
| 4 | rotate/qkvo_m16 挂死瞬 qacnt | 下次板上会话 | 位置域第二、三截断点样本 |

## T.4 对 ④ 的处置

dryrun 本体缺席接受登记。承重行不受影响：mm_down stage2 表在附录 Q 已与**板上描述符表逐字节核对**（非 dryrun 背书）；qkvo 逐 stage 同构本轮由 host 自证（前 33 stage 逐 stage 一致）。qkvo_m16 维持降级，待 dryrun 补证或板上收据。

## T.5 状态声明

形轨道关闭（两连死）；位置轨道 P-RING 纯累计版死亡、P-WINDOW 存活（生死关=pacing 旋钮定义+驱动 grep 清单）；执行轨道 T-SUBMIT→T3 推进。SMI RTL 脱罪与零新构建立场不变；v13 bit 继续服役（T3 专用）。**本回合球在 host：T-SUBMIT + pacing 旋钮定义 + 驱动 grep 清单。**

---

# 附录 U（2026-11-06 三更）：T-SUBMIT(b) 吸收 → 病灶回 FPGA 数据面 + wrapper 审计脱罪 + T3 协议升级

**触发**：host 附录 T 应答（md5=157be4e7）——T-SUBMIT 走通分支 (b)（1118 行轨迹，s=2 1110/1110 全 ret==len，#878/#959/尾笔 #1109 全部成功提交）；pacing=stage 间 sleep（P-WINDOW 存活）；驱动 grep 五项完备；P-WINDOW 脉冲表（mm 1110>694 ✓、**prefill/rotate maxpulse=66 → 纯脉冲模型对 rotate 家族死亡**（归 LDB 信用链）、prefill/reduce_mean=701 贴 694 → 骰子可解）；⑤称 download_addr tcl 未同步（**误报，见 U.4**）。

## U.1 判决更新：丢失段 = "引擎声称完成" 与 "GIF 见写" 之间

T-SUBMIT(b) 成立的意义链：write() 阻塞返回 len ⟹ 驱动侧 SG transfer 全部完成（完成=引擎 IRQ+描述符状态写回）⟹ **1110 个 transfer 的写响应全部回流** ⟹ 病灶在 XDMA M_AXI→NoC→wrapper→GIF 数据面。host 域（提交/提交循环）正式脱罪——Q.2 收据的属主域从"host 提交/XDMA 执行"收窄为"**FPGA 数据面（XDMA IP / NoC / wrapper 三子域）**"。

## U.2 wrapper 源码审计（smi_axi_wrapper.v 全 275 行）：无静默丢拍路径，预排

这是 T3 之前必须做的 RTL 侧功课，结论明确：

1. **数据拍只有"保持"没有"丢弃"**：DW_axi_gs 呈现 mwrite/mdata/mwstrb 后，`saccept = gif_ready & gif_mready`，saccept=0 时 DW 内部保持该拍直至被接受——RTL 中不存在任何 skip/flush/timeout 丢拍结构。
2. **B 响应 ⟹ GIF 已接受**：写响应由 fifo_bid 弹出（每命令一次，10-30 修的 mlast 计数），fifo_bid 的推入以命令的 W 拍被 GIF 接受为前提。T-SUBMIT(b) 的 1110 次完成 ⟹ 1110 命令的拍**全部在 GIF 边界被接受**。
3. 响应计数器（pending_resp_cnt 4b + 16 项 wr 队列）受 DW 响应 FIFO（深度 1）门控，pending≤1，无回绕风险窗口。

**推论（重要，改变 T3 先验）**：U.1+U.2 联合 ⟹ 若 T-SUBMIT 的"完成"语义属实（write()=逐 transfer 引擎完成），**尾段拍应当出现在 GIF**——T3(download_addr 0x1090) 预期会**触发**。触发的含义 = 尾段到达 SMI 而 qacnt 18-22 仍零 = 附录 Q 收据与三重脱罪链出现正面冲突（捕获的 addr/wstrb/data 列会给出完整法医学）。**T3 现在是对整个证据体系的压力测试，不只是对尾段收据的。** 不触发也有三种自洽解读（引擎未发射 / 发射到别处 / T-SUBMIT 完成语义比假设松），见 U.3 判别矩阵。

## U.3 T3 协议升级（两次 capture + 一次 CSR 扫描，一个板次 ~40 分钟，全用 v13 现成 bit）

| 序 | 动作 | 触发/读数 | 判别 |
|---|---|---|---|
| 1 | `download_any`（accept-only）跑到挂死 | 触发后读 CSV 的 addr/wstrb/data 列 | 尾段拍若到 GIF：addr 列点名去向——0x1090-0x10c3=收据崩塌进 SMI 域；别的地址=**错路由实锤**（NoC/地址翻译域） |
| 2 | `download_addr 0x1090` 跑到挂死 | 触发=尾段正确到达；超时=未到达 | 与 1 互锁成完整二值判决 |
| 3 | **T4-CSR 扫描**（新，零构建）：挂死瞬 sweep 0x000-0x0FF 全 CSR，diff 预期寄存器图，搜尾段 payload 特征字（`801a0002`/`000300000003` 族） | 特征字出现 = 尾段被**错路由到 CSR 窗**实锤 + 目的地指名 | 与 U.1 完全自洽（引擎完成≠写到 SMI）；若rotate的 LDB 信用链事件由错路由尾段触发，则 rotate 与 mm 家族在此统一 |

读数纪律（Q.7 口径重申）：gif_wr[62]=valid&&write 无 ready，空闲泊停非零≠有写；判读只看 bit62=1 的行。BASIC ILA 单比较器，三次动作分三次跑。

## U.4 ⑤tcl 阻塞澄清（误报）

`download_addr` 版 capture_hw_ila.tcl **已在服务器**：`/ic/project/IPSet/public/v13_bit_20261105/capture_hw_ila.tcl`，md5=`d5a28e7de8e17a762e8f139b27c2f325`（本次复核：文件含 download_addr/download_any，校验行六模式；public 全域无第二份）。host 所见"四模式版"= 本地陈旧副本（v12 时代），请按上路径重取并 md5 核对：

```bash
md5sum /home/zwz/capture_hw_ila.tcl   # 应得 d5a28e7de8e17a762e8f139b27c2f325
```

## U.5 P-WINDOW 现状（吸收 host ②③④）

- 脉冲门控模型存活；阈值区间由脉冲表细化：**确定性死亡 ∈ (701, 1110]**（decode/reduce_mean 694 全过 ↔ mm 1110 全死），prefill/reduce_mean 701 贴界 = 骰子带**；rotate 家族（maxpulse=66）确认不属本模型，维持 LDB 信用链单列。
- 驱动 grep 五项（32B desc/128 每页/desc_idx 循环/xfer 深度 2048·1023/write 同步完成）登记为 T-SUBMIT 判据的驱动级支撑；其中 **xfer 深度 2048/1023 与"第 7 页界"无简单整数关系**，P-RING 纯累计版维持死亡。
- 注意 P-WINDOW 与 U.3 的关系：T3/T4 若证错路由或引擎未发射，P-WINDOW 降级为伴随特征；若 T3 触发且 addr 正确（收据崩塌方向），P-WINDOW 无关。

## U.6 球位

host：重取 tcl（md5 核对）→ 一个板次跑 U.3 三动作（download_any / download_addr 0x1090 / T4 CSR 扫描，NO_AUTO_RESET 保现场）→ 回报三个读数。RTL 侧本回合已完成 wrapper 审计（U.2），T3 后无论哪个分支都有明确下一步。**仍零新构建。**

---

# 附录 V（2026-11-06 四更）：U.3 线级事实翻转 + 收据崩塌前的三个调和检验（全部读盘，零板时）

**触发**：host U.3 应答（md5=5d6c5b4e）——动作2 download_addr 0x1090 **触发**（非超时），12 拍 = 3×[0x1084,0x1090,0x10a0,0x10b0]，commit 细胞精确命中；动作1 正对照成立；动作3 CSR 扫描全空。

## V.0 先登记：前置受阻细节给全部 v13 时代读数打上星号

布防时发现板上 bit **无 debug 核**（PROBE_COUNT=0）但 RTL_VERSION 仍回 0x42200；重烧同一 v13 bit（md5 校验）后 18 探针恢复。推论：重烧前的板载镜像处于**异常态**（debug 核缺失但 CSR 部分应答）——**P.5/P.6/Q 时代的全部读数（含收据基石 qacnt 18-22=0）均来自该异常烧写，可信度降级**。这不是事后找补：debug 核缺失与"镜像其余部分健康"不能同时默认成立。附录 Q 收据的每一块板上基石都需要在确认烧写（md5 校验）的镜像上重取。

## V.1 线级事实与表面冲突

动作 2 触发 ⟹ 至少一拍 accept=1 ∧ addr[13:0]==0x1090 到达 GIF；捕获窗内 12 拍打到 0x1090/0x10a0/0x10b0 三个 commit 细胞。表面上与"尾部 232 拍未达 dispatcher → lane18-22 零 commit"冲突。

## V.2 收据崩塌前的三个调和检验（全部读盘，零板时）

**检验①（同场景仲裁，最优先）——csr_hang.txt 里就有 qacnt。**
动作 3 的扫描覆盖 0x058-0x0B8（当时作为"诊断寄存器"被剔除出 diff，但**数值就在文件里**）。立即读 csr_hang.txt 的 qacnt 24 字：
- **lane18-22 非零** → 本次（确认烧写）run 中尾部 commit 正常发生 → 附录 Q 收据的基石是异常烧写的假象，收据当场死亡，病灶域移出"传输丢失"全部结论链，转向 dispatcher/compute 接收侧——**这是当前最可能的单一答案**；
- **lane18-22 仍零** → 同场景"拍到 + 未 commit"成立 → 真冲突，进检验②③。

**检验②（12 拍法医学）——u3_1090/download_addr_capture.csv 全列读出。**
对 12 拍逐拍报：完整 63b gif_wr（addr/wstrb/wdata）、**sid_beat 列**、lane_dyn 有无翻动、拍间 cycle 间隔、窗口内 12 拍之前/之后的内容。
- **sid_beat 不随 12 拍递增** → 这些拍被 dispatcher 的 is_iq 门拒收 = **高位地址/sid 错配**（addr[13:0] 正确但 sid 错；route2 的 bit33 截断病史同族）→ 收据保住（拍从未算 IQ），病灶 = XDMA/NoC 地址高位处理；
- **wstrb=0 或 wdata=0** → 拍被接受但无可 commit 内容 = 传输造零在 GIF 口实锤 = §39 rotate 写零（C1）同根统一，mm 家族与 rotate 家族合并为同一病灶的不同落点；
- **wstrb/wdata 正常且 sid_beat 递增** → 拍健康到达且被计数却不 commit = dispatcher 域重开（M0 replay 是行为仿真，板上态如 f1_hold 锁存/axi_addr_clr 时序不在其覆盖内）——lane_dyn/⑨账此时成为主证据。

**检验③（场景确认）**：动作 2 的那次 run **挂了还是过了**？若过了（观测者效应），qacnt 对照必须取自同一次 run（检验①的 csr_hang.txt 是否同一场景需先确认）；若挂了，检验①②直接同场景闭合。顺带："3×"的拍间 cycle 间隔会区分"三次独立重复执行"（引擎重取描述符族——§40 微描述符索引嫌疑回魂）vs"窗口内正常流的一段"。

## V.3 分支预案（检验结果 → 下一步）

| 检验① | 检验② | 判词与下一步 |
|---|---|---|
| 18-22 非零 | — | 收据死亡（异常烧写假象）。重基线：在确认烧写上重跑 P.6 读单 + 8 case 回归，挂组签名大概率全变；病灶域转向"下载正常但 compute 不启动"（start_new/doorbell/掩码域，⑨lane_dyn 已有探针） |
| 18-22 零 | sid 不递增 | 高位地址错配实锤 → XDMA/NoC 地址域（查 gif_addr 高位/AWADDR 生成链；route2 bit33 病史复查） |
| 18-22 零 | wstrb/wdata 零 | GIF 口造零实锤 → C1 统一（mm+rotate 同根），病灶 XDMA M_AXI 数据通路 |
| 18-22 零 | 拍健康且计数 | dispatcher 域重开 → ⑨lane_dyn + iq_wri_vld 逐拍对拍（CSV 已有），M0 replay 补板上态变体 |

**四条分支都不需要新构建**；v13 现有 18 组探针 + CSR 账已覆盖全部所需观测。

## V.4 纪律登记

1. 线级触发 ≠ 收据死刑——bit62=1 ∧ addr[13:0]==0x1090 只证明"有拍以该低 14 位地址被 GIF 接受"，不证明 sid/wstrb/data 健康、不证明同场景 commit。判词等检验①②③。
2. **任何烧写后必须 md5 校验 + 探针清点**（本次前置受阻的正面价值：建立了这个闸门）。后续所有板读数只认确认烧写。
3. 本回合 host 动作全在盘上进行（CSV + csr_hang.txt + runner 日志），零板时。

## V.5 本地几何重放修正（同日追加，推翻 V.1 的表面冲突判读）

对 `_mm_down_stage2_runs_local.txt` 重放期望拍流（128b gif 总线，16B 对齐拍；host 寻址模型下首拍携带非对齐 run 偏移），三个硬事实：

1. **0x1090 触发 = 尾段专属，动作 2 触发判读有效**。头部 1133 拍的地址直方图（≥0x1080 部分）：{0x1080:63, 0x1100-0x1200:若干, 0x1290:48}——**头部对 0x1090/0x10a0/0x10b0 的命中数为 0**。触发在 0x1090 点火 ⟹ 确有一拍尾段 beat 以 accept=1 到达 GIF。此点无歧义。
2. **12 拍不是期望流的连续切片**（连续子串搜索 = 空）。期望流前 12 拍应为 [0x1084, 0x1090, 0x108c, 0x1090, …]（0x108c/0x1090 对占绝对多数，0x10a0 首现于 run#1040、0x10b0 首现于 run#1074）。捕获却同时含 0x1084 区与 0x10b0 区的拍 → **到达是稀疏/选择性的，不是连续前缀**。"0x1084" 在全尾段只由 run#878 产生一次——若 CSV 确有 3 拍 0x1084，则 run#878 的描述符被执行了 3 次（§40 微描述符索引/竞态家族回魂的直接签名）；若为分组合并读数则另说。**"尾段整段到达"与"尾段整段未达"两种旧判词同死，当前状态 = 部分到达**。
3. **附录 Q 收据改判为"部分坍塌"**：核心机制（尾段丢失 → lane18-22 零 commit）仍可能成立，但丢失粒度从"232 runs 整段"收窄为"384 拍中 ~12 拍到达、372 拍未达"（若 csr_hang.txt 的 qacnt 18-22=0 在确认烧写上复现）。检验①②③（V.2）全部仍然有效且更尖锐。

## V.6 给 host 的取证读盘清单（零板时，按序执行）

**读数 A（最优先，一锤定音）**：`csr_hang.txt` 里 qacnt 24 字原样贴出（0x058-0x0B8，动作 3 挂死瞬、已确认烧写）。
- lane18-22 对应字非零（哪怕很小，~3-9）→ 拍到达且已 commit → 查 wdata 是否为零（读数 B3）→ C1"传输造零"统一判词成立（commit 了零数据，队列非空但内容全零，与 P.4 写零签名合流）；
- 仍全零 → 拍到达 GIF 但 dispatcher 未 commit → 读数 B2（sid_beat）定域。

**读数 B**：`u3_1090/download_addr_capture.csv` 的 12 拍逐拍原样行（cycle + gif_wr 全 63 位 + 全部伴随探针列），外加触发拍前后各 ~20 行上下文（含 bit62=0 行，看泊停基底）。重点四列：
- B1 addr[13:0] 精确序列（不要分组合并）：是否真有 3×0x1084？拍间 cycle 间隔形态（三次等距重复=重执行；不规则=稀疏到达）；
- B2 **sid_beat 列**：12 拍期间是否递增（不递增=被 is_iq 门拒收=高位地址/sid 错配，收据保住，病灶=XDMA/NoC 地址高位；递增=被计数）；
- B3 wstrb/wdata：wstrb=0 或 wdata=0 → 拍被接受但无可 commit 内容/零内容 → 传输造零在 GIF 口实锤（mm 与 rotate 同根统一）；wstrb/wdata 健康 → dispatcher commit 域重开；
- B4 lane_dyn 列：12 拍期间 lane53-159 位有无翻动。

**读数 C（场景确认）**：动作 2 那次 run 挂了还是过了？以及动作 3 的 csr_hang 与动作 2 的捕获是否同一次 run。若动作 2 过了（观测者效应），qacnt 对照只能取读数 A 同场景值。

四条终局分支不变（V.3 表），全部零新构建。

---

# 附录 W（2026-11-06 五更）：三读数 RTL 裁定——幻影空写拍实锤，"尾段到达/C1 造零"判词作废，完成-线上脱钩立案

host 三读数（md5=3c9ddc44）数据质量极高，但三项关键裁定（位段/lane 归属/拍源）经 RTL 源码与本地 runs 表复核后**全部需要修正**；修正后案情非但没有回到"C1 统一"，反而析出本案迄今最具体的机制画像。

## W.1 位段裁定（答 host 问题③）——是 wstrb 剥离，且 0x1084 拍的 wdata 根本不可见

gif_wr 位段（smi_top.v:369）：bit62=accept、bits[61:48]=addr[13:0]、**bits[47:32]=wstrb[15:0]**、bits[31:0]=wdata[31:0]。据此重解 B0 的 12 拍：

- 0x1084 拍 `50840ff000000000` → **wstrb=0x0FF0**（byte 4-11 使能），wdata[31:0]=0——但这是 byte 0-3，本就不使能；**有效载荷在 wdata[95:32]，探针只接了低 32 位，从未被捕获**。host"0x1084 拍数据面非零"不成立（非零的是 wstrb）。
- 0x1090/0x10a0/0x10b0 三拍 bits[47:0] 全零 → **wstrb=0x0000 = 空写**（accept=1、地址合法、零字节使能）。

裁定：host 的更锐读法（wstrb 剥离）成立；**"wdata=0 传输造零"判词作废**——没有任何一拍的有效载荷被观测到为零，因为有效载荷从未在探针上。罪名改写为"**幻影空写拍**"。

## W.2 12 拍来源裁定——头部写形态 + INCR 几何幻影，触发打在幻影上，"尾段到达"不成立

对 `_mm_down_stage2_runs_local.txt` 复核：

1. **runs 815-877 共 63 笔头部 run 全部是 `0x1084 len 8`**——其单拍形态 = (0x1084, wstrb 0x0FF0)，与观测组首拍**逐比特吻合**。
2. run#878（16B@0x1084）的首拍应为 **wstrb 0xFFF0**（byte 4-15）——观测是 0x0FF0，**观测组不是 run#878**。
3. 三拍"commit 细胞命中"= 以 0x1084 为起点的 INCR 爆发的几何必然续拍（+0xC 对齐 +16 步进），且 wstrb=0。任何 4 拍爆发从 0x1084 出发都必然路过这三址——**"命中 commit 细胞"是算术，不是语义**。
4. 全窗 32768 样点（~131µs）内除 12 拍外**无任何其他 accept 拍**（B5 泊停记录佐证）。

判词：**0x1090 触发打在幻影拍上。V.5/V.6 的"尾段部分到达"判词作废——尾段的有效拍在线上零目击，回到"未上线"，但机制已从"静默丢失"改写为"引擎侧畸形爆发 + 停发"。** host 的"C1 统一判词成立"随之作废；B2（sid 对 12 拍 +1）与 B4（lane_dyn 恒零）两条观测仍然有效，但其适用范围仅是这 12 拍幻影，不覆盖尾段（分支 2 对尾段从未关闭——尾段拍根本没出现，无从被 is_iq 拒收或计数）。

## W.3 ×3 重读——更可能是合法 runs 875-877，而非重执行

- host 的"组间等距 1601/1593"按其自报 smp 列（100→5735→12900）实为 **5635/7164 样点，不等距**；row 列与 smp 列不协（row 编号疑为过滤后行号）。"等距重执行签名"证据不足，作废。
- 干净读法：捕获 = 头部**最后三笔合法写（runs 875/876/877）**，每笔被引擎以**畸形 4 拍爆发**（1 真拍 + 3 幻影）发出，间距 ~22-29µs 合 SGDMA 每描述符节奏；此后引擎再未发出任何拍 = **停摆于 #877→#878 边界**。
- "run#877 重执行 ×3"为备选读法（拍形不可区分，载荷未被捕获）。**两读法下尾段均未上线，结论不变。**

## W.4 qacnt 解包裁定（读数 A 重判）——4 lane/字 × 7b，host 的 lane 归属全错

ctrl_regs.v:416-425：字 k 打包 lane 4k..4k+3，每 lane 7 bit（bits[6:0]=lane 4k, [13:7]=4k+1, [20:14]=4k+2, [27:21]=4k+3）；0x080 是 RTL_VERSION（host 表里的"lane10=0x00042200"即此寄存器）。正确解包全表：

```
q0:4   q1:4   q2:66  q3:4   q4:42  q5:66  q6:66  q7:18
q8:18  q9:18  q10:0  q11:0  q12:0  q13:0  q14:65 q15:48
q16:0  q17:64 q18:82 q19:82 q20:34 q21:0  q22:0  q23:36
q24-27:0      q28:5  q29:5  q30:5  q31:18 q32-35:18
q36-41:0      q42:20 q43:36 q44:18 q45:5  q46:5  q47:4
q48-50:4      q51:66 q52-55:2     q56-59:2      q60:2 q61:2 q62:4 q63:34
q64:0  q65:0  q66:36 q67:0  q68:4  q69:4  q70:4  q71:0
q72-93: 全 0
```

- host"lane18=0x00010204≈3 次 commit"实为 **q68=4,q69=4,q70=4,q71=0**（跨场景拼接的那次吻合也随之失效）；"lane19-22 全零"实为 q72-93 全零。
- **mm_down52 工作集（smi_top.v:380）内的零 commit 队列 = {q13, q16, q39, q40, q93}**；q72-93 整段为零。
- **q93 是 Q.2 裁定的尾段专属队列 = 0 次 commit = 尾段从未 commit 的最干净单点证据**，与 W.2 线上零目击互锁。
- q56-63/q66/q68-70 非零 = 这些队列有头部写者（头尾共写队列）；其计数是否短缺需 M0 金样 per-queue 期望值比对（移交 host 作为读数 D）。
- 63 笔头部 0x1084 写的落点队列应在 q17/18/19（64/82/82 量级）一带——确切 addr→queue 映射以 dispatcher 译码表为准（RTL 侧后续补出）。

## W.5 sid_beat 通胀账——幻影是全程性现象

触发点 sid=0x80e=2062；run#875 处合法拍数 = runs0-814 共 1070 拍 → **通胀 ≈ +990 幻影拍**。按"每笔写 +3 幻影"回推，畸形 onset ≈ run#544 前后（头段中部）。幻影空写不是尾部特有，是整场下载的系统性引擎行为；它无害于 commit（wstrb=0）但提供了畸形爆发的直接线级证据。（注：0x02C 旧读数 3164 来自异常烧写，不再引用。）

## W.6 完成-线上脱钩立案 + T-SUBMIT(b) 必须重答一个问题

现状：T-SUBMIT(b) 报 1110/1110 ret==len（含 #878/#959/#1109）；线上证据 = 引擎发完 #877 后再无一拍。q71-93/q93 零 commit 排除"挂死 10s 内尾段晚到"。只剩两条路：

- **(a) ret==len 认证的是"驱动队列受理"而非"引擎 IRQ 完成"** → 引擎在 #877 后停摆，pwrite#878 实际未完成，全案 = **引擎停摆**（挂死 = 下载停摆 → 10s 超时，INT=0x00020200 全吻合）；
- **(b) ret==len 认证引擎完成** → 引擎声称完成了从未上线的 232 笔传输 = **完成-线上脱钩实锤**，引擎域病变更深。

**host 动作（零板）**：回到 libxdma 代码路径，给出 write() 返回的确切记账点（transfer 完成等待 vs 队列 doorbell 后返回），逐函数引用。这是 (a)/(b) 的唯一判别器，也是下一阶段所有设计的分叉点。附录 T 的"write() 同步完成"记录需要函数级证据背书。

## W.7 新实验 T5（幻影免疫的二值触发，零新构建）

把触发从"addr==0x1090"升级为"**addr==0x1090 ∧ wstrb==0x000F**"——run#878 次拍的独有签名（尾段首笔 16B 的第二个 beat；幻影拍 wstrb=0 天然免疫，头部 1133 拍无此形）：

- **全程阴性**（arm 后跑完整 case 到挂死）→ 尾段有效拍从未上线 = W.6 引擎停摆/脱钩坐实；
- **触发** → 尾段确实流了，捕获窗给出其真实拍形与时间，W.6 重估。

tcl 增量 = 新增 `download_wstrb HEX_ADDR HEX_WSTRB` 模式（第 7 个 tclarg），compare 的 wstrb 段从 X 改为精确值。完整脚本与执行手册见 public/slv1_t5_board_runbook_20261106.md。

配套（可选）：同一脚本 `download_wstrb 0x10c0 0x000f` = run#1109 末拍 = "尾段流完"测试；reduce_mean（PASS）跑一次 download_any 对照 = 幻影是否 mm 特有（若 PASS case 也有幻影 → 幻影是常态引擎开销，注意力全收归停摆/脱钩）。

## W.8 答 host 三个收窄问题（汇总）

1. **lane19-22 粒度**：问题作废——wstrb=0 拍不产生任何 commit，q72-93 零无需解释；真正的队列级问题改写为"工作集零集 {q13,16,39,40,93} + q72-93"（W.4）。
2. **重执行与造零是否同机制**：重执行证据不足作废（W.3）；畸形爆发（1 真 +3 幻影）与尾段停发目前登记为同一引擎病理的两个症状，待 W.6 的 (a)/(b) 裁定后合并或分立。
3. **wstrb/wdata 位段**：已裁定（W.1）——wstrb 剥离实锤，wdata 域无任何观测（探针只接低 32 位），"造零"罪名从数据面改写到使能面。

## W.9 纪律登记

1. **每个 CSR 读数交付时必须附带 RTL 位段/打包定义引用**——本次 lane 归属错误源于"1 字=1 lane"的默认假设，而 RTL 是 4 lane/字；此类错误在 P.6（异常烧写）与 V（读数 A）已连续咬人两次。
2. **触发判决必须过"几何必然性"检查**：命中地址若是 INCR 爆发的算术续拍，不构成语义证据（0x1090 幻影触发即此坑）。
3. **线上零目击 ≠ 未提交；ret==len ≠ 已上线**——T-SUBMIT(b) 的认证强度正式挂起，待 W.6 代码路径裁定。
4. 全程零新构建；v13 bit 继续服役。host 侧下一步全部零板时（W.6 代码路径 + 读数 D 金样比对），板上仅 T5 一次捕获（~20 分钟）。

# 附录 X（2026-11-06 六更）：读数 D RTL 侧闭环——93/94 lane 逐字节全对，唯一病灶 = q93（SMI_DS_T）48→0 饥饿，下载面全案脱罪，挂死机制改写为"DS 程序未装载"

## X.0 闭环声明（host 依赖已解除）

host 指出读数 D 依赖 RTL 侧两份输入（runs 表 + addr→queue 译码表/金样）。本次 RTL 侧全部自供：从 smi_axi_dispatcher.v:38-70 提取槽表与 commit 语义，把 `_mm_down_stage2_runs_local.txt`（1110 runs/1517 beats）逐拍重放进译码逻辑，生成 94 lane 期望值金样，与挂死瞬 qacnt（读数 A 24 字，W.4 正确解包）逐 lane 比对。**host 侧零输入需求，读数 D 就此关闭。**

## X.1 方法与自校

- 槽表摘要（dispatcher.v:38-70）：lane0-27 固定槽（q17-23 = UR 块 [132,139]..[186,195]）；q28-91 = 6B ABI 槽 [262+6r,267+6r]；q92=[646,655]；**q93=[656,661] = SMI_DS_T（最后一槽，plane 止于 661）**。
- commit 条件：iq_hit[i] && (boff16==BOFF_i)，BOFF_i=floor(E_i/16)*16（槽内末拍提交）；q_addr_cnt 7bit，axi_addr_clr_rise 清零。
- 每 run → 16B 单元 beat 切分（INCR，wstrb 由起止对齐决定），逐拍过译码累计期望值。
- 自校：第一版 strobe 端点开闭不一致曾报 q19/q21 假短缺；用分块分解交叉验证（q19 = run#959 + 81×0x1094 = 82 ✓）抓住并修正，修正后 93/94 全等。

## X.2 判决：93/94 lane 逐项全等，差额 48 全在 q93

关键行（exp/obs）：

```
q17  64/64    q18  82/82    q19  82/82    q20  34/34    q23  36/36   ← 尾段 UR 块全满
其余 88 lane  obs == exp 逐项全等（含 W.4 零集 q13/16/39/40 = 期望值本就是 0）
合计 exp 1142 / obs 1094，差额 48 全部落在 q93（exp 48 / obs 0）
```

**铁案级结论：整场 stage2 下载（含 0x1084-0x10c3 尾段 384 拍）逐字节健康。** W.2"尾段线上零目击/引擎停摆于 #877"、W.4 零集病理读法、W.6 完成-线上脱钩立案、Q 收据"232 笔整段未到"——**全部作废**。"引擎停摆"假象的全部成因 = ILA 捕获窗只有 4096 拍（~131µs）：尾段在窗口关闭之后正常流出并逐拍 commit。

## X.3 q93 病灶画像（外科手术式饥饿）

- q93 = SMI_DS_T 描述符 lane。全部 48 个喂食 run = **runs 767-814，清一色 (0x1290, len 6)** → 每笔 1 拍 (addr 0x1290, wstrb 0x003F)，载荷形如 `0000001c0020` / `010000000020` / `000000560020`（6B DS 描述符记录，与 6B ABI 槽自洽）。
- 前后文全部健康：runs 702-766 = 65×(0x1060,22B) 全 commit；runs 815-877 = 63×(0x1084,8B) → q17 64/64 全满。**DS 块正前正后的传输无一受损 → 病灶对 0x1290 块是外科手术式的，非通道级。**
- 位置巧合登记（不恢复 P-RING 全称版，reduce_mean 否决仍有效）：run#767 = 5×128+127 = SG 描述符页 5 最后一笔，#768-814 = 页 6 前 47 笔——**病灶块恰好骑跨 767|768 页界**。
- 挂死机制闭合：48 条 DS 描述符从未 commit → SMI_DS_T 程序从未装载 → 计算拿不到 DS → 10s 超时 INT=0x00020200。**下载完美、计算饿死** = mm 家族挂死的统一机制候选；与"头部计算不启动"（首写晚于 start_new = C2 的历史观察）亦可衔接。

## X.4 幻影拍降格 + sid 账

- 幻影空写拍（1 真+3 幻影畸形爆发，onset ≈run#5xx）仍是线级实锤，但 wstrb=0 不产生任何 commit，与任何 lane 短缺无关 → **降格为无害引擎开销**，注意力全部收归 q93。
- sid 账自洽：触发点 2062 − 合法拍 1129 = +933 = 3×311 整除（幻影 +3/笔模型）；B2"sid 单调 +1"重新读作 dispatcher 输入门对幻影拍照常计数（is_iq 门看 accept 不看 wstrb），不再作为"尾段被计数"的证据。

## X.5 判词作废登记（纪律，防回潮）

1. W.2"尾段未上线/引擎停摆"——作废（捕获窗截断假象）。
2. W.4 零集 {q13,16,39,40} 病理读法——作废（期望值即 0）；q93=0 保留并升格为唯一病灶。
3. W.6 完成-线上脱钩 (a)/(b) 立案——化解：qacnt 满配已为 T-SUBMIT(b) ret==len 背书；host 的 libxdma 记账点问题降级为 optional，不再阻塞主线。
4. **教训登记：捕获窗长度（4096 拍）本身是观测仪器，"窗内无 X"永远不得升级为"全程无 X"**——继 P.4 触发位打在泊停电平、异常烧写读数之后，第三次被观测仪器咬。今后一切"零目击"判词必须先报窗口覆盖区间。

## X.6 下一步实验矩阵（全部零新构建）

| 实验 | 手段 | 判别 |
|---|---|---|
| **T5a** | `download_addr 0x1290`（任意 wstrb） | 超时 = DS 块从未发射（引擎跳笔）；触发且全 wstrb=0 = 发射了但 strobe 被剥；触发含 wstrb=0x003F = 有效拍到达 |
| **T5b** | `download_wstrb 0x1290 0x003F` | 与 T5a 配对分离三态；**T5b 触发而 q93 仍 0 = dispatcher q93 路径本体 bug**（boff16/BOFF_93/is_iq 门，唯一指向 RTL 本体的分支，立刻源码审计） |
| **T6-host**（零板时，最高性价比） | stage2 flush 计划中 48 笔 0x1290 DS push 移到计划最前（index 0-47），其余不动，重跑 mm_down | q93 满/case 过 = 病灶跟随**计划位置**（页界家族）→ 修复 = host 计划排序，零 RTL 改动；q93 仍 0 = 病灶跟随**地址 0x1290**（引擎/NoC 地址域）→ 回 T5 分支 + XDMA SG 插桩 |
| 对照 | reduce_mean（PASS case）挂死对照点读 q93 | 若 PASS case q93 非零（DS_T 正常使用）→ q93 机制健康、mm 计划特有病灶坐实 |

旧 T5（0x1090∧0x000F 尾段 sanity）降级为可选回归确认——尾段健康已是铁案。

## X.7 给 host 的一句话

**读数 D 已由 RTL 侧闭环：下载面无罪（93/94 lane 逐字节全对），唯一病灶 = q93（SMI_DS_T 描述符 lane）48 次期望 commit 全灭——挂死机制改写为"DS 程序从未装载，计算饿死"。** 下一步三板斧：T5a/T5b（0x1290 线级二值触发）、T6-host（DS 块计划重排，零板时）、reduce_mean q93 对照读数。W.6 libxdma 记账点问题降级 optional。执行手册更新版见 public/slv1_t5_board_runbook_20261106.md。
