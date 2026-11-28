# RTL 反馈：bit#5 验收（挂死治愈 / 核心发现=迭代累加语义 + stride 补丁只破坏 iter1）

2026-11-18 · host 验收（板：U280，bit#5 已烧录在位）

---

## 0. 交付物与环境

- bit#5：md5 `a09cbdefca51fc5e24fe81b92643e040`（71,516,842 B），ltx `c47d27f0`（与 v16/F1/bit#2/3/4 相同），目录 `/home/zwz/u280_f2fix_b5/`。
- 修复内容（README）：fix#3 `smi_iq_inst_queen.v`（47d90872）dwr 在 rdi_start 一并回卷 0（launch 级双指针 GC）；fix#4 `smi_ds_t.v`（26946c6b）新增 `session_abort` 丢弃半开 session；`smi_top.v`（5d58a4a8）接 `.session_abort(csr_rdi_start && rdi_active_en[14])`。
- README 提及的应答文档 `u280_build_20261017/RTL应答_bit4验收_lane14挂死终案与bit5_20261118.md` 在板上服务器未找到（`u280_build_20261017/` 目录不存在）——如需我方核对请另发。
- 验收 case：matmul_w4_qkvo（N=128，K=4096，35 stage）；镜像布局 B@0x10000000 / scale@0x20000000 / zp@0x30000000 每 tile 各 64KB，SB=SZ=SS=0x10000、ST=0x100；金样 = keep=0+LOOP=1 逐 tile 全推（ref0/ref1）。
- 全部结论 ≥2 轮复跑且逐字节一致（铁律满足）。

## 1. 结论总览

| 验收项 | 判定 | 摘要 |
|---|---|---|
| ③ loop=1 回归 | **PASS** | v16_decode_selftest 10/10 + add 2/2，×2 轮，误差位与 v16/F1 金样逐数字相同 |
| ② 单 lane14 定向 | **PASS** | keep=1<<14 + LOOP=2/3，35 stage 全部 launch DONE ×2 轮，out0==ref0 **字节级精确**（bit#4 挂死 stage_4 痊愈，fix#3/#4 板上生效） |
| ① loop>1 核心：挂死部分 | **PASS** | B/B3/D/Bp1/X1 全完成 0.29-0.50s，STATUS 终态=0x00000001 / 0x00000002（=LOOP−1，与 README 预测一致），无 drain_wait |
| ① loop>1 核心：数据部分 | **FAIL** | 两个独立根因：**(A) 迭代累加语义**（零 stride 下 out==2×ref0 字节级精确，LOOP=3 → 3×ref0）+ **(B) stride 补丁只破坏 iter1**（out==ref0+G，G≠ref1 0/32） |
| ④ stride 重测 | **FAIL（立新案）** | 镜像布局已被 C 组排除（PASS ×2），病灶收敛到 iter1 补丁机制本身（§4 排除清单） |
| ⑤ C 组（keep=0+LOOP>1） | **PASS** | out0==ref0 ×2 轮（32/32） |

## 2. 挂死治愈（判据①挂死部分 + 判据② 全过）

| 配置 | LOOP | 结果 |
|---|---|---|
| union（56 lanes）全 stride | 2 | 完成 0.32s，STATUS 终态 0x00000001，INT=0x2301（bit#4 挂 stage_2 ×2） |
| union | 3 | 完成 0.48s，STATUS 终态 0x00000002（bit#4 挂 stage_2） |
| union 零 stride（ST=0 或 0x100） | 2 | 完成（bit#3 时代 drain_wait live-lock / bit#4 时代 0x00010001 全消失） |
| 仅 lane14 | 2 | **35 stage 全 DONE ×2 轮**，out0==ref0 字节级精确（bit#4 挂 stage_4 ×3） |
| 仅 lane14 | 3 | 35 stage 全 DONE，同上（bit#4 挂 stage_4 ×2） |
| union−14（51 lanes） | 2 | 完成（同 bit#4） |
| union+PHASE=1 | 2 | 完成（PHASE=1 实测=重发抑制，见 §6） |

- fix#3（dwr 回卷）板上验证生效的直接证据：bit#4 时代 iter1 计算被 wr 指针 bug 静默丢弃（零 stride 下 out==单遍值，见 §5），bit#5 起 iter1 真实参与计算（零 stride → 精确 2×ref0）。
- fix#4（session_abort）路径随判据②通过（lane14 二次发射不再挂）。
- STATUS 全程无 drain_wait 位（bit18）；INT 正常 0x2301。

## 3. 核心发现 A：迭代是"累加"不是"隔离"（字节级铁证）

零 stride（两遍读同一 tile0 镜像）+ keep=union + LOOP=2：

| 变体 | ST | 输出 |
|---|---|---|
| Ds | 0x100 | **out0 == out1 == 2×ref0，f16 字节级精确**（32/32 列） |
| D | 0 | out0 == 2×ref0 字节级精确，out1=POISON（双写同窗） |
| L3s0（LOOP=3） | 0x100 | out0 == out1 == out2 == 3×ref0（31/32 列 @5e-4，第 32 列为 f16 三遍求和舍入次序差异；2× 因翻倍即指数+1 无舍入故字节级精确） |

结论与机制：
1. **LOOP=N 把每个 stage 的 keep lane 程序连发 N 遍（stage 内先后），而 35 个 stage 由 host 逐个 launch**——stage_0 清 bank 的 N 遍全部跑在任何计算 stage 之前，故 N 遍计算的 K 切片 partial 全部累进同一组 bank，store 的 N 遍排干的是**同一个终值**（这就是所有 strided 变体 out_i 彼此全同、Ds 双窗同值的原因）。
2. 这与设计意图（store+i×0x100 输出区、gate_up 344 tile 每迭代独立窗口）**冲突**：N-tile 用途需要每遍隔离输出，当前 per-stage launch + LOOP 机制在结构上无法表达"每迭代清 bank"。**请 RTL 裁定**：是（a）case 级循环（mode-0 整 case 单 launch——注意 bit#2 已记录容量疑点单 (plane,subq,slot) 3180 条 >> INSTQ 128 深）、（b）新增每迭代清 bank 机制，还是（c）LOOP 定位改为 K-split 累加语义（累加即特性）。
3. 金样判定说明：判据①"输出 vs 金样误差与单遍同量级"在两种配置下都不成立——零 stride 输出=2×ref0（vs 单遍金样差一个 ref0 量级），全 stride 输出=ref0+G（差 |G|~0.25 量级）。

## 4. 核心发现 B：stride 补丁只破坏 iter1（iter0 干净），且非"步进到有效替代地址"

keep=union + LOOP=2 + 全 stride（SB=SZ=SS=0x10000，tile1 镜像就位于 +0x10000）：

- **A1（union + LOOP=1 + 全 stride 配置）→ out == ref0（32/32）**：stride 只作用于 iter≥1，iter0 完全干净。
- B/B3/un14：out == ref0 + G（累加语义下 iter1 的贡献为 G）。**G≠ref1（0/32 列 @5e-4）**，逐列差 0.02-0.66 ≫ f16 噪声；|G| 均值 0.250（ref0/ref1 均值 0.167/0.184），corr(G,ref1)=+0.588——是"在错数据上的真实计算"，非 NaN/零/置换。
- **X1 判别（决定性）**：在 0x10000 预放一份与 0x0 逐字节相同的 X 镜像（64KB 全覆盖所有 SMC 段落点）+ tile1 三镜像照常在 +0x10000 → **输出与不放 X 拷贝的 Br 逐字节相同**。⇒ iter1 的执行根本没有正确读取 base+stride 处的有效数据，破坏不在"读地址步进后取到什么"，而在**补丁机制本身**（beat 位置计数落错 / 补丁打到错误字段或写侧 / 程序破坏）。
- 确定性：所有输出 ≥2 轮逐字节相同；G_union ≠ G_un14（corr +0.869，|G_un14| 均值 0.169）——lane14（X 供给）参与与否改变 iter1 的垃圾，计算通路在两种 keep 下都是活的。

**排除清单（已逐项排除，请 RTL 在仿真内定位）**：镜像布局错（C 组 PASS ×2 + bit#4 E1a/E1c）；iter0 被补丁污染（A1 == ref0）；目标地址无有效数据（X1 双镜像就位仍垃圾）；X 读步进到空 DRAM（X 拷贝无效）；非确定性/掷骰（全变体字节级复现）。

## 5. lane14 画像 + bit#4 报告结论修正

lane14 的新证据矩阵（全部零 stride，隔离观察累加贡献）：

| keep | LOOP=2 输出 | iter1 贡献 |
|---|---|---|
| union（含 14） | 2×ref0 字节级 | **+ref0（整遍干净计算）** |
| union−14 | == ref0 字节级 | **逐位 +0** |
| 仅 lane14 | == ref0 字节级 | +0（lane14 重执行单独不产生输出贡献） |

⇒ **lane14 = X（激活）供给 lane**：其程序重执行为 iter1 重新喂 X；无它则 iter1 计算贡献逐位为零。与 RTL 指认的 `iq_f1_hold[14]`（ILA 0x200000000 = **bit 33**，我 bit#4 报告误写 bit 37，系 16 进制零数错读，此处更正）一致——lane14 正是挂死病灶与 X 供给的同一队列。

**bit#4 报告（ccf73330）§3 结论修正**（我方误读，以本函为准）：
- ~~"零 stride 双遍位精确 = loop 机制本体全对（每遍完整计算）"~~ —— **错**。bit#4 的 un14 测试 lane14 未进 keep，iter1 贡献逐位为零；两窗显示的都是单遍值。bit#5 的 Ds（含 lane14）给出字节级 2×ref0 才是 iter1 真实参与的第一份证据。
- ~~"非零即坏、连第一遍都错"~~ —— **框架错**。out0 从来不是"iter0 单独的输出"，是累加终值；strided 变体的错 = iter0 干净值 + iter1 垃圾的累加污染（A1 证明 iter0 本身 stride 干净）。
- ~~"两遍写同一错值是异常形态"~~ —— **结构性行为**：store 的 N 遍排干同一累加终值（Ds/L3s0 全同铁证）。
- 仍然成立的部分：非零 stride → iter1 破坏（bit#5 上原样复现，字节级确定）。

## 6. F2_STATUS / PHASE 实测行为（请确认语义）

- 循环完成的 launch（该 stage 全活跃 lane 均 keep + PHASE=0）结束后：iter=LOOP−1、busy=0、more=0（B→0x00000001，B3/L3s0→0x00000002）。
- 最后一个 launch 的 stage 未循环（末 stage 的 lane 不在 keep，如 K14/Cr；或 PHASE=1）：0x00020000（iter=0、busy=0、**more=1**）。
- **PHASE=1 实测=重发抑制**：union+LOOP=2+PHASE=1 → 单遍计算、单次 store（out1=POISON）、out0==ref0、iter 恒 0。即 PHASE=1 不能用于 stride 相位判别（bit#4 时代 PHASE=1 挂 stage_4 的现象已随 fix 消失）。
- F2_STATUS 呈现"最近一次 launch 的循环结果"语义；bit#4 记录的"静息态恒显示 LOOP−1"疑为 F2_LOOP 配置写入后的残显。请确认 iter/more 字段定义。

## 7. 板上现状与资产

- 板：bit#5 在位，无 wedge，KEEP_MASK 已清 0；F2 CSR（0x0F0-0x108）写读回全正常；RTL_VERSION@0x080=0x00042200。
- 判别脚本（/home/zwz/，本地同步）：`_f2_loop2_probe.py`（R1 四连发）、`_f2_b5_deep.py`（R1 B/B3/D/K14/un14）、`_f2_b5_r2.py`（A1/Br/Bp1/B3r/Ds/Dr/un14r/un14s0/K14r/K14L3/Cr）、`_f2_b5_r3.py`（X1/X1b/L3s0）。
- 数据（/home/zwz/）：`_b5_ref0.npy`/`_b5_ref1.npy`（金样）、`_b5_*.npy`/`_b5r2_*.npy`/`_b5r3_*.npy`（各变体输出字节档）。
- 回退位：f2fix_bit4_20261117（README 指定，未动）。

## 8. 请求汇总

1. **裁定累加语义 vs 每迭代隔离**（§3）：N-tile 用途（store+i×0x100 设计）需要隔离机制——case 级循环 / 每迭代清 bank / 或明示 LOOP 定位为 K-split 累加语义，请给出路线。
2. **仿真定位 iter1 补丁破坏**（§4 排除清单已收敛）：keep=union+LOOP=2+SB/SZ/SS=0x10000 qkvo，检查重发时补丁打在哪些 beat/字段、是否波及写侧/累加器地址。
3. 确认 lane14=X 供给 lane 画像（§5）与 iq_f1_hold[14] 的对应关系。
4. 确认 F2_STATUS iter/more 字段与 PHASE=1（重发抑制）语义（§6）。
5. bit#4 报告 §3/§3.1 的结论以本函 §5 修正为准（ILA bit 33 更正一并入档）。
