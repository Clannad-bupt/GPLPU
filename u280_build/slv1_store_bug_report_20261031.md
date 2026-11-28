# slv1 bit store 失效 — ILA 定案报告（2026-10-31）

- 对象 bit：`aiacc_u280_8smc_100mhz_debug_20261031_dicefix.bit`（md5 `53a5407a3be6b47059c25acdae59f85e`，当前在板，BAD-A 配置）
- 对照 bit：`aiacc_u280_8smc_100mhz_debug_20261022_v7.bit`（健康，同日同板同 case 位精确 PASS）
- 撰写方：host 侧（llama2_demo）
- 捕获产物包：服务器 `/home/zwz/ila_bada_20261031/`（csv + .ila + 脚本 + 本文档）

---

## 0. 一句话结论（ILA 实锤）

**不是"store 写被半路吞掉"，而是 SMI AXI master 全向瘫痪：BAD-A 配置下，定序器照常逐级启动、按时发 DONE/INT（host 看到与 v7 逐位相同的 `CFG=0x1/INT=0x30300/DONE=0x1`），但从第一拍 LDB 读 LUT 起，master 口未发出过任何一笔 AXI 事务（读 LDB、写 STB 全死），整条流水线在第一次访存处饿死，引擎全程"空转"跑完程序。**

对同事三行判据的直接回答：

| 判据 | 结果 |
|---|---|
| `awvalid` 全程不起 → STB/GM 没发写 | ✅ **就是这条**（armed 窗口含完整 probe 执行，2 分钟未触发） |
| `awvalid` 起 + `awaddr==0x2000` → 写发出被吞 | ❌ 未发生（v7 健康对照：`awaddr=0x0000002000` 单拍写 16B） |
| `awvalid` 起 + `awaddr≠0x2000` → 地址污染 | ❌ 未发生 |

且故障面比"只坏写"更大：**读方向（LDB 取 LUT 进 UR）同样零活动**。

## 1. ILA 捕获清单（7 轮，全部同一实验：decode_rsqrt x=1.98047，期望 0.710449）

| # | bit | 触发 | 结果 | 产物 |
|---|---|---|---|---|
| 1 | dicefix | `dbg_smi_cru_vout0==eq6'bXXXXX1` | **超时未触发**（4 min，probe 在 armed 窗口内跑完） | `_ila_capture2.log` |
| 2 | dicefix | `dbg_stb_awvalid==eq1'b1` | **超时未触发**（2 min，SC=820/WAITING FOR TRIGGER） | `_ila_capture3.log` |
| 3 | dicefix | `dbg_smi_cru_vin0==eq6'bXXXXX1` | **超时未触发**（2 min） | `_ila_cru_vin0.log` |
| 4 | dicefix | `dbg_smi_rdi_start==eq1'b1` | ✅ 触发（自证 ILA 机制正常） | `rdi_start.csv/.ila` |
| 5 | dicefix | `run_hw_ila -trigger_now`（跑后静态快照） | ✅ | `snap_dicefix.csv/.ila` |
| 6 | v7 | `dbg_stb_awvalid==eq1'b1` | ✅ 触发（store 现场） | `v7_awvalid.csv/.ila` |
| 7 | v7 | `dbg_smi_cru_vout0==eq6'bXXXXX1` | ✅ 触发（CRU 命令现场） | `v7_cruvout0.csv/.ila` |
| 8 | v7 | `dbg_smi_rdi_start==eq1'b1` | ✅ 触发（启动现场，与 #4 同窗位） | `v7_rdi_start.csv/.ila` |
| 9 | v7 | `-trigger_now` 静态快照 | ✅ | `snap_v7.csv/.ila` |

捕获参数全部一致：ILA `hw_ila_1`，DATA_DEPTH=4096，TRIGGER_POSITION=820，时钟 100MHz（1 窗 ≈ 41µs）。触发判别：`CORE_STATUS≠"WAITING FOR TRIGGER"` 且 SAMPLE_COUNT=4096（2021.2 的 `wait_on_hw_ila` 超时**静默正常返回**，820 预触发样本不算触发；`refresh_hw_ila` 命令在该版本不存在）。

## 2. 关键波形时间线（样本号 = 窗内 index，触发点在 820）

### 2.1 v7 健康 — store 现场（#6，awvalid 触发）

```
dbg_stb_awvalid : @820 0->1, @821 1->0        ← 单拍
dbg_stb_awaddr  : 全程 0000002000             ← 地址预载好, 正是期望 out 窗
dbg_stb_wdata   : @820 0->39af39af39af39af39af39af39af39af, @821 复 0
dbg_vout0_d     : 全程 39af×8                  ← 结果已在输出寄存器
dbg_smi_cru_vout0: 全程 00                    ← CRU 脉冲是更早的阶段
```
健康 STB = **1 个 AXI beat**：awvalid 单拍 + 同拍 128bit wdata（8 lane f16 0x39AF=0.710449）@0x2000。与 host 观测"健康 STB 恰好写 16B"一致。

### 2.2 v7 健康 — CRU 命令现场（#7，cru_vout0 触发）

```
rdi_start        : @778 0->1->0                     ← 某 stage 启动
iq_inst_vld_68_70: @786 0->3, @792 3->7, @895 7->0  ← 指令流有效
cru_vin0/vin1    : @787 00->3f …                    ← CRU 输入广播 (6bit 全 1)
cru_vout0        : @820 00->3f, @827->00, @855->3f, @861->00, @889->3f, @895->00
                 ← vin 后 33 拍出 vout; 共 3 个脉冲簇 (周期 ~34 拍) = 3 个 stage
rdi_done_68_70   : @885 0->4->0, @891 0->3->0       ← 读指令完成
iq_en_68_70      : 全程 7 (静态使能)
```
`cru_vout0` 是**每 stage 命令路由完成**的脉冲，不是 store 本身。

### 2.3 启动现场 A/B（dicefix #4 vs v7 #8，同触发同窗位）

| 样本 | v7（健康） | dicefix（BAD-A） |
|---|---|---|
| @820 | `rdi_start` 0→1→0 | `rdi_start` 0→1→0（**起点相同**） |
| @871–885+ | `ldb_ur_wdata` 17 次跳变：`3fec…→3e00…→3800…→0001…→59bb…`（**LDB 把 rsqrt LUT 写进 UR**，正是 f16 LUT 值） | `ldb_ur_wdata` **全程 0**（LDB 从未落数） |
| @826/@1170 | `axi_addr_clr` 0→1 后保持 | 同（@826 升起后保持）——**两版一致，属正常** |
| 之后整个窗口 | （流水线继续运转，见 2.2/2.1） | **全部 41 个探针再无一次跳变** |

### 2.4 静态快照 A/B（跑完数秒后 trigger_now）

| | snap_v7（健康 PASS 后） | snap_dicefix（BAD-A 后） |
|---|---|---|
| `axi_addr_clr` | 4096/4096 全 1 | 4096/4096 全 1 |
| 其余 40 探针 | 全 0 | 全 0 |

→ `axi_addr_clr` 跑后保持高是**两版共同行为，红鲱鱼，排除**（曾疑似"STB 地址通路被钳在清零"）。

### 2.5 错误标志

`err_stbaxi / err_ldbaxi / err_ldb / ir_err` 在 dicefix 全部捕获中**全程 0**——与"一笔事务都没发"自洽（没发事务自然没有错误响应）。

## 3. 故障图景（host+ILA 联合定案）

```
host IQ 推送(从口) ──OK──> IQ RAM ──OK──> 定序器取指执行 ──OK──> DONE/INT 按时发 (host 见 0x30300)
                                              │
                          首个访存需求: LDB 读 LUT (HBM 0x10000000)
                                              │
                                    SMI AXI master ──✗── 零事务 (arvalid/awvalid 全不起)
                                              │
                     UR 无 LUT → compute/CRU/STB 全程死寂 → out 窗哨兵原样 (host 见 BAD-A)
```

- 从口（host→SMI）完好：程序被正确取走执行（INT/DONE 签名与 v7 逐位一致）。
- **主口（SMI→BMC）读写全向瘫痪**：LDB 无数据落 UR（#4 窗内 3275 拍零活动，v7 第 51 拍就动工），STB 全程无 AW（#2 两轮共 6 分钟 armed 未触发）。
- 定序器完成判据不依赖任何 AXI 事务完成 → DONE 照发不误（v7 上它显然等真完成；此 bit 上"空转"也能走完时序，疑似完成判据/握手被旁路或恒真）。
- 配置间行为：wrfix 同现象 5/6 烧（1/6 全好位精确 PASS，证明设计在好配置下全链路能工作），dicefix 5/5 连坏——主口复位释放/仲裁路由类"配置时定生死"的病；dicefix 若改的是这条路径，则把骰子改成了确定输。

## 4. host 侧观测事实（ILA 前的独立证据，全部仍然成立）

1. 控制面全好：CSR 读写、IQ 推送、3 stage DONE 依次发、`PROGRAM_OK`、`VER=0x42200`。
2. 跑完签名 `CFG=0x1/INT=0x30300/DONE=0x1` 与 v7 PASS 后逐位相同；耗时相当（0.04s vs 0.05s）。
3. 8G HBM counter 全量 diff：引擎写零落点（9 处差异恰为 9 个 host 自写区）。
4. prefill 形态（8 SMC×256B store）同样 8/8 窗零落点——与 store 形态无关。
5. v7 同日同板同 case 位精确 PASS（板/HBM/驱动/host 代码无恙）。
6. host↔HBM 经 XDMA 双向正常。
7. 坏配置内逐位确定，软复位/rescan/重载驱动不改，唯重烧重掷（wrfix）。

## 5. 已排除项

| 排除项 | 证据 |
|---|---|
| 写被 BMC/HBM 吞（H2） | ILA：awvalid 从未起（#2） |
| 地址污染 | ILA：无 AW 发（#2）；v7 健康 awaddr=0x2000（#6） |
| 仅写通路坏 | LDB 读同样零活动（#4 vs #8），主口全向瘫痪 |
| ILA 探针/时钟/方法坏 | dicefix 上 rdi_start 触发照样命中 4096 样本（#4）；v7 同方法三触发全中 |
| `axi_addr_clr` 钳死 STB | v7 快照同样全程高（§2.4），红鲱鱼 |
| IQ 流损坏/程序错 | 定序器取指执行、INT/DONE 签名与 v7 逐位一致 |
| compute 数据通路 | 无从受损——它从未被喂过数据（LDB 先死） |
| 历史"BAD-B 错值" | 系 host 脚本自污染，已回撤（见 git 历史/状态文档） |

## 6. 请 RTL 回答的问题

1. **SMI AXI master（LDB 读 + STB 写）的复位/时钟/仲裁来源是什么？** dicefix 相对 wrfix 改的"骰子"是否在这条路径上？BAD-A 配置下它表现为从未发一笔事务——像被永久钳在复位，或从未拿到 BMC 侧 grant。
2. 定序器的 stage 完成判据为什么不校验 LDB/STB 完成？（DONE 照发 + 零事务 ⇒ 判据被旁路/恒真/超时吞掉。）
3. `dbg_smi_cru_vin0/vin1` 的语义是不是"LDB 数据到达 CRU 输入"？（v7 上 vin0/vin1 与 vout0 同拍起 0x3f，dicefix 全 0。）
4. 仿真里 SMI master 口对 HBM 的读+写是否有端到端用例？

## 7. 下版 bit 仿真验收清单（建议全过再交付）

1. SGDMA 口单拍 32bit 写 → BVALID（fix bit 写死病复现）；
2. SGDMA 口长连续 IQ 写带背压不挂死（背压病复现）；
3. 完整 decode_rsqrt：**LDB 把 LUT 写进 UR**（本次病的第一死点）→ compute → STB 写 0x2000 在 HBM 模型可见且数据正确；
4. 复位释放随机化 100+ 次，每次 LDB/STB 主口都有真实事务（wrfix 掷骰子病复现）；
5. ≥8G 地址双向（XDMA 主口 + SMI 主口）读写无回绕（首版回绕病复现）；
6. **断言：DONE 发出前，本 stage 的 LDB/STB AXI 事务计数 > 0**（防"空转 DONE"）。

## 8. 复现与捕获资产

服务器 `/home/zwz/`（产物包 `ila_bada_20261031/`）：

| 文件 | 用途 |
|---|---|
| `_slv1_sentinel_probe.py` | 哨兵法 probe，一条命令 100% 复现 BAD-A（`sudo python3 …`） |
| `_ila_run_generic.sh` + `_ila_capture_generic.tcl` | 通用 ILA 捕获编排：`<probe_glob> <compare> <outbase> [probe_py] [ltx]` |
| `_ila_snapshot.sh/.tcl` | `-trigger_now` 静态快照 |
| `_reflash_dicefix.sh` / `_reflash_v7.sh` | JTAG 重烧 + rescan 83:00.0 + 验证 |
| `ila_bada_20261031/*.csv / *.ila` | 本文 §1 全部捕获产物（.ila 可 Vivado GUI 打开） |
| `_slv1_hbm_diff8g.py` / `_slv1_sentinel_prefill.py` / `_v7_window_dump.py` | host 侧 T1/T3/T4 证据脚本 |

当前板状态：**dicefix 第 6 烧，BAD-A（哨兵 probe 验证），留给 RTL attach/复现**。host 如需干活回烧 v7 即可随时无损切回。rescan 只碰 `83:00.0`（Xilinx 10ee:903f），**勿碰 `04:00.*`**（算能卡）。

---

# 第二部份：v8probe（20261101 bit）新增 26 组探针定案 — 断点定位到 IQ 装填口

> 本节为 2026-11-01 在 v8probe bit 上的续测。结论**前移了一整段**：dicefix 的"SMI AXI master 全向瘫痪"不是 master 本身坏，而是**程序根本没进 IQ**——断点在 ds1 门口到 IQ 写/槽位 valid 逻辑之间。

## 9. 一句话结论（v8 定案）

**host 把 IQ 流推到了 SMI 门口且每笔都被 ACK，但 SMI 内部 IQ 写通路零响应：槽位永不 valid → dispatcher 无令可发 → 定序器空转 → DONE 照发。** 写通道在门口是通的（握手完整），死在门内第一级。

## 10. v8 五候选裁决表（RTL 同事命题，全部落地）

| 候选 | 探针 | 实测 | 判定 |
|---|---|---|---|
| ① dispatcher 未发出 | `cru_ldbaxi_v` / `cru_stbaxi_v` / `ds2ldb_vld` / `ldb_arvalid` 全局触发（armed 覆盖推送+执行全程） | **全部从未打中**（SC=820 WAITING，probe 照常 BAD-A） | **实锤 = 根因方向** |
| ② conv FSM 停摆 | `dbg_ldb_diag` / `dbg_stb_diag` | 静态 0x0214，从不动（命令从未到达，停摆无从谈起） | 被①吸收 |
| ③ GM 卡死 | `arready/awready/wready/rready` 快照 | **全 1** —— AXI 基础设施活着且就绪 | **排除** |
| ④ BMC 不受理 | ds1 门口 AW/W/B | 握手完整（见 §12），B 响应正常返回 | **排除（门口段）** |
| ⑤ HBM 无回数 | —— | 从未发读，无从谈回数 | 被①吸收 |
| （附加）复位 | `dbg_top_smc_rst_n`=1，`dbg_smi_cfg_rst_ext`=0 | 复位干净 | **排除** |

## 11. 决定性捕获 H（2026-11-01 15:09）：IQ 流推窗口

触发 `ds1_awaddr==eq16'b0001XXXXXXXXXXXX`（任何 0x1xxx IQ 窗写），probe 用带 `os.pwrite/pread` shim 的哨兵探针，host 写流全程落日志。

**host 侧（`/home/zwz/_sg_trace.log`，71 写 139 读，两次 run 各一段）：**

```
run1: W 0x200000000 CFG → W 0x200000010/14/18/1c IQ_EN×4 → W 0x200000024 DONE清
      W 0x200001000 len=34            ← stage0 IQ 流 (34B 单块)
      W 0x200000000 CFG=1 → IQ_EN×4 → W 0x200000020 START → 等 DONE ...
run2: ... W 0x200001000 len=64, W 0x200001040 len=64, W 0x200001080 len=25   ← 153B stage 镜像, 与预期一致
```

**板侧（同一窗口，67 探针全列活性扫描）：**

| 信号 | 实测 |
|---|---|
| `ds1_awvalid/wvalid/bvalid/awaddr` | @820 AW **0x1000** → @828 AW **0x1020**（XDMA 把 34B 拆成 32+2），AW/W/B 握手全部完整 |
| **其余 63 列全部零翻转** | `iq_wri_vld_68_70` / `iq_en_68_70` / `iq_inst_vld_68_70` / `iq_vld25` / `iq_vld27` 全 0；`cru_vin0/vin1/vout0` 全 0；`err_*` 全 0；SMC 数据面全 0 |

写进了门、拿了 B 响应，**然后就像倒进了空桶**。

## 12. 完整证据链（每环都有捕获编号）

1. host 发流正确：chunk 64/64/25B @0x200001000+（§11 trace）；
2. 门口收到且 ACK：ds1 AW/W/B @0x1000/0x1020（§11 ILA）；
3. IQ 写/valid 逻辑零响应：§11 全列扫描 + `iq_vld25/27` 全局触发两轮从未打中（v8-E/F，armed 贯穿推送+执行）；
4. dispatcher 全局静默：v8-C/D 三轮从未打中；
5. 定序器空转：`rdi_start` 每 stage 起，DONE/INT 按时发（v8-A，与 dicefix/v7 同签名）；
6. AXI 基础设施活着：readys 全 1，复位干净（v8-B 快照）；
7. 结果 BAD-A：哨兵原样，2/2（每轮 armed 窗口内都复现）。

小注：vld25/27 与 68_70 组未必覆盖 decode_rsqrt 实际占用槽位，单凭它们为 0 不足定罪；但叠加 ④⑤⑦ 后"程序未进 IQ"是唯一自洽读法。

## 13. 请 RTL 核查的三个具体机制（按嫌疑排序）

1. **ds1 的 0x1xxx 窗写译码/转发没接上**：packer 删除后，直推写应在 SMI 内产生 IQ RAM 写 + 槽位 valid；实测写被 ACK 但无任何内部反应——像被译码逻辑丢弃（ACK 由门内互连默认返回）。检查 ds1→IQ RAM 的写通路例化与地址译码。
2. **契约缺一环（host 也可能有错，如实列出）**：新 RTL 是否需要 host 在流推后补一笔 commit/长度/doorbell 写？当前 host（u280.py slv1 模型）每次 launch 只发 `IQ流 + CFG + IQ_EN×4 + START`，别的什么都没有（§11 trace 即全部）。若需要额外动作，给出定义，host 侧半天可改。
3. **槽位 valid 仍等 packer 时代语义**（commit 计数/stage_valid），直推路径下永远等不到。

## 14. 给仿真的精确激励（字节级复现条件）

host 侧全部刺激就是 §11 的 pwrite 序列（34B 或 64+64+25B @0x200001000，后接 CFG=1/IQ_EN/START）。仿真台架对 SGDMA 口重放这段流，然后看 IQ RAM 内容与槽位 valid——**若仿真里 valid 能起而板上不起，就是实现/约束问题；若仿真也不起，就是设计缺环**。验收仍按 §7，尤其第 6 条断言（DONE 前 LDB/STB 事务计数>0）——本次病在那一层会直接现形。

## 15. v8 捕获资产（服务器 `/home/zwz/`，本地 `ila_bada_20261031/`）

| 捕获 | 触发 | 结果 |
|---|---|---|
| v8-A `v8_rdi_start.csv` | `rdi_start==1` | 打中：START 写 (0x20) 门口完好，rdi_start @820 |
| v8-B `snap_v8.csv` | trigger_now | 快照：readys 全 1、复位干净、diag=0x0214 |
| v8-C `v8_cruldbaxi` | `cru_ldbaxi_v==1` | **从未打中**（dispatcher 实锤） |
| v8-D `v8_ldb_arvalid` | `ldb_arvalid==1` | **从未打中** |
| v8-E/F `v8_iqvld25/27` | `iq_vld25/27==1` | **从未打中** |
| v8-G `v8_ds1push.csv` | `ds1_awvalid==1` | 打中：CFG 写 @0x00（窗内仅一笔，python 写间隔 ms 级 ≫ 41µs 窗） |
| v8-H `v8_iqpush.csv` + `_sg_trace.log` | `ds1_awaddr==0x1xxx` | **打中：IQ 流到门口被 ACK，SMI 内部零响应（定案）** |
| `_slv1_trace_probe.py` | —— | host 写流追踪探针（os.pwrite/pread shim + 哨兵） |

板当前状态：**v8probe 在烧，BAD-A 可 100% 复现（`sudo python3 /home/zwz/_slv1_sentinel_probe.py`），ILA 空闲**。host 写流日志 `_sg_trace.log` 与所有 csv 在 `/home/zwz/`。

---

# 第三部份：根因定案与修复验证（2026-11-01 晚，host 侧两层 bug）

> RTL 定案（slv1_bada_rtl_verdict_20261101.md）：根因在 host 镜像布局，不在 RTL。host 侧对拍验证**全部坐实**，并发现**第二层 bug**（镜像模型本身）。修复后板上 **GOOD 位精确 2/2**——slv1 bit 首次全通。

## 16. host 侧对拍验证（RTL 定案的每条都有字节级证据）

| RTL 断言 | host 侧证据 |
|---|---|
| 34B/153B blob 只覆盖槽 0-18 | 逐 stage 求和：stage_0=Σ(END−START+1)=**34**、stage_1=**153**、stage_2=**32**，与 trace 三段 blob 精确吻合 |
| 访存/路由槽在更高偏移 | 交付文件头部：STB(24)=[196,209)、STB-AXI(25)=[209,228)、LDB(26)=[228,242)、LDB-AXI(27)=[242,262)、VIN0/1/VOUT0(68-70)=[502,520)——与 RTL 槽位表逐字节一致 |
| Rev4 固定槽位布局 = beat ADDR 原值 | 修复①（稀疏分段推真址）后 BAD-A→BAD-B：store 落数、LDB 读通路全活（arvalid/rvalid×16/ds2ldb_vld 齐跳） |

**bug①（压实）**：`_slv1_flush_iq` 把稀疏镜像按地址序**压实**成连续流从 0x1000 推入，指令全部错位到 [0,len)。

## 17. bug②（last-write-wins 镜像丢指令）——RTL 定案之外的新发现

修复①后 BAD-B（全 0 输出）。ILA 对照 v7 基线：UR 只写入 x（0x3FEC×8），**LUT 从未加载**。根因：

- 同一槽位可灌多条指令 = **队列追加**（packer 时代 q_addr_cnt 逐 commit 自增；SPEC §8.2）。decode_rsqrt stage_1 共 **215 条指令**（单槽最多 26 条）；stage_0 的 LDB-AXI 有 2 条：INST0=LUT@0x10000000、INST1=x@0x1000，**ADDR 完全相同**。
- 10-30 的"镜像 last-write-wins"模型把同槽多指令**覆盖成只剩末条**：x 加载覆盖 LUT 加载，stage_1 每槽只剩 1/9 微指令 → compute 出 0。
- 证据链：交付文件 INST0/INST1 同 ADDR 不同 DATA；板上只见 x 突发（16 beat@0x1000）不见 LUT 突发；修复②后 LUT 加载恢复、输出位精确。

**RTL 槽位表推断的一处修正**（不影响其定案）：`iq_en_68_70=0` 并非"host 掩码与残缺镜像自洽"——host stage_1 掩码实际**含** 68-70 位（0x00007080001d87b0172181，按交付 vld 推导）。我们此前 ILA 只抓到 stage_0 窗口（掩码仅 26/27）。但这给出旁证：68-70 使能却未装载时 DONE 仍照发 → DONE 判据空转坐实（支持其 §8 断言加固）。

## 18. 修复（host 侧，已验证）

`_packer_write_beat` slv1 分支 + `_slv1_flush_iq`（u280.py，双端已同步）：

1. ~~压实连续流~~ → 按 beat ADDR 原值稀疏分段（修 bug①）；
2. ~~last-write-wins 镜像~~ → **保序队列追加**：beat 段严格按交付顺序，仅合并前向相邻段（同槽多指令地址回绕自然断段 = 一事务一指令；跨槽连续合并合法——RTL TEST3 单事务跨槽 [196,262) commit 4 槽已证），逐段 ≤64B 分块推真址（修 bug②）。

推流形态（decode_rsqrt）：221 条指令 → 209 笔写，最大 34B。契约不变：CFG+IQ_EN×4+START，无 doorbell。

## 19. RTL 自检三件套结果

| 自检项 | 结果 |
|---|---|
| 哨兵探针 PASS | **GOOD 位精确 2/2**（got=want=0.710449） |
| START 后 `cru_ldbaxi_v` 打中 | **打中**（FULL 4096；同窗 iq_vld27 起、arvalid/rvalid×16/ds2ldb_vld 齐跳，读数据=正确的 x） |
| 推送窗口 `iq_wri_vld_68_70` 打中 | **打中**（v8fix_wrivld，FULL 4096；同窗哨兵 GOOD 2/2） |

## 20. 信息完整性评估（host 视角）

修复所需信息**已完备**——交付 beat 自带 ADDR（天然布局），无需额外表。遗留两个非阻塞问题（影响大算子，不影响本 case）：

1. **事务粒度上限**：单条指令 >64B 时（桥约束必须分块）块边界是否安全？（本 case 最大 34B 未触及；matmul 族需要答案。）
2. **逐槽字节序保序是否充分**：多指令槽的队列追加按"事务×触及槽"，跨槽连续合并已证安全；若某 case 存在同槽 beat 乱序（交付未见），需 RTL 确认追加键是事务而非地址序。

另请 RTL 把定案文档 `slv1_bada_rtl_verdict_20261101.md` 与 `slv1_iq_tb/` 台架放到 /home/zwz（目前只有截图里的摘要，§8 加固清单与全槽位表想存档对拍）。

## 21. RTL 附录 A（2026-11-01 晚）采纳记录 —— BAD-C 封堵

**RTL 结论**：追加模型本身 TEST5 全项验收（同址追加 / 跨事务分裂 / 事务边界幻影 beat 全部正确）；但仿真 TEST6 实证了第三层潜伏病 **BAD-C**：run 起点几乎从不 16B 对齐（0x10C4/0x10F2），host 若从 run 起点切 64B 块，切块边界落在 16B 块中间 → 骑跨块被两笔事务"先低半后高半"续写 → dispatcher（纯拍序装配窗、地址盲、携槽尾块首拍即 commit）双重垃圾 commit。TEST6 两形态：LSU 4 槽 [196,262) 66B@0x10C4 被 64+2 劈开（槽 27 提前 commit 一次 + 错窗 commit 一次）；RtoVR 单块槽 38 被 003F/0FC0 两写（双 commit + 误 commit 邻槽 39）。

**A.4 修法（已采纳，u280.py 双端同步 md5 e937d0d3）**：`_slv1_flush_iq` 合并循环加封顶 `len(runs[-1][1]) + len(payload) <= self._slv1_chunk`（64B）→ 每 run 一笔 pwrite 发完，切块循环永远真切不下去。单条指令最长 22B（SHIFTUP）< 64B，封顶永不断指令；"1422B 挂桥"桥约束自然满足。

**A.6 注释勘误（已落实两处）**：
1. ~~"每笔事务 × 触及槽追加一个队列项"~~ → commit 触发 = **携槽尾块的拍**；一事务可 commit 多槽（TEST3：5 拍事务 commit 4 槽），只写槽头的事务 commit 0 次；
2. ~~"段内 ≤64B 分块……64B 实证安全"~~ → 64B **长度**安全；从非 16B 对齐起点**切** 64B 不安全（BAD-C）。

**host 侧验证**：
- 干跑（`_slv1_a4_dryrun.py`，mock backend 全量 6 case / 703 stage）：OLD（无封顶+切块）与 NEW（A.4）写计划**逐笔相同**；三口径字节数吻合；两版均无"续写点落非 16B 对齐"指纹；无 >64B 单笔。即 A.4 对现有全部交付是**恒等变换**——旧切块路径从未被真切过，BAD-C 此前 100% 潜伏，A.4 从结构上永久封死该路径。
- 板上回归：哨兵 **GOOD 位精确 2/2**（got=want=0.710449，与修复前逐比特一致）；SG trace 418 笔 IQ 写 = 209×2 run，无 >64B。

**§20 遗留问题 1 已由附录 A 回答**（>64B 不得从非对齐起点切；>64B 单指令不存在，最长 22B）。

**残留（不阻塞，提请 RTL 定夺）**：
1. **封顶断点的理论残余**：A.4 断点落在"放不下的段边界"而非块边界——若某大算子的断点恰落在两槽共享 16B 块的段边界（如 LDB/LDB-AXI 的 0x10F0 形态），仍构成跨事务同块两写。现有交付 703 stage 无此形态；若仿真确认有害，host 可把断点回退到 64B 内最后一个块边界（改动局部，已预研可行）。
2. **§A.3.1 字面与实证的偏差**：契约字面"同一 16B 块一个 stage 只写一次"在**已通过**的 decode_rsqrt 推流中即被违反（块 0x10F0 被 run A 0003 与 run B FFFF 先后写，板上 GOOD）——可见真实必要条件比字面窄（每次携尾块 commit 时装配窗内该槽字节完整正确即可）。建议 RTL 用 TEST7 变体钉死真实边界，或按 A.5 加 `prev_addr == boff16-16` 校验把块内续写从静默垃圾变可检测错误（host 无法根治已流走的字节，支持该加固进下版 bit）。

## 22. 新 bug：case 边界队列污染（decode_rsqrt×2 → 后续 case stage_0 挂起）—— 待 RTL 排查

2026-11-01 launch 计时实测中发现，与 store 无关、与推流形状无关的**跨 case 污染**：

**现象**：同进程按序跑 `decode_rsqrt → decode_rsqrt → prefill_rsqrt`（轮间 `reset_smi`），第三个 case 的 **stage_0（mask 0xc000000，LDB/LDB-AXI load）挂死**——DONE 永不置位，10s 超时，自动软复位可恢复。复现率 2/3（非确定但强偏置）。同进程 `decode_rsqrt×2 → decode_reduce_mean` 同样挂。

**已排除（host 侧证据链）**：
1. **形状无关**：prefill_rsqrt stage_0 的 8 拍推流（地址/掩码/3 run）与**通过的** decode_rsqrt stage_0 **逐字节相同**（`_st0_shape_diff.py`）——不是"首拍即携尾块"类装配窗问题。
2. **隔离全过**：两 case 各自在 fresh init+reset 后单跑均 PASS（`_slv1_single_case.py`）。
3. **剂量效应**：前导 decode_rsqrt 跑 **1 次** → 后续 OK；跑 **2 次** → 污染。挂起与 tile_rst 无关（两 case 的 tile_rst 类属不同，均中招）。
4. **挂起形态**：超时读回 DONE=0、IQ_EN=0xc000000（与发射时写入一致）——指令已进队列、执行器未启动或未出 DONE。

**host 侧假说（供 RTL 参考）**：队列的 commit/pop 指针在 case 边界失衡——cfg_rst/reset_smi 未完全清空的某个计数器（commit 侧 vs pop 侧深度计），累积 2 个 case 后使后续 stage_0 的判空/判满逻辑误判。decode_rsqrt 每 case = 3 stage × 316 beat × 3 run，commit 次数少而规整，是"每次 case 残留固定量"的理想候选。

**复现**：`sudo python3 /home/zwz/_slv1_seq_probe.py decode_rsqrt decode_rsqrt prefill_rsqrt`（v8probe bit，同进程，轮间 reset_smi）。

**影响**：阻塞 slv1 上的朴素 e2e 序列（32 层连跑必然踩中）；单算子回归不受影响。**请求 RTL**：用同一 bit 在仿真/ILA 下看挂死时执行器侧的队列深度、pop 指针、IQ_EN 采样值与 stage_0 首拍的去向。

## 23. RTL 附录 B 定案（2026-11-01）—— host 假说被驳，候选收敛 R1/R2/R3

RTL 静态审计结论（附录 B.1）：§22 的 commit/pop 计数器假说**不成立**——`cfg_rst`（smi_rst_n，16 beat 展宽）覆盖 dispatcher 的 q_addr_cnt 与装配窗、全部 94 个 iq_inst_queen、dly_queen 的 outstanding/credit、lsu_complete FSM、iic/ds_t、ctrl_regs 粘合逻辑；smc_rst_n 覆盖全部引擎；RAW rst_n 三处单独排除。"跑 2 个 case 后判空/判满误判在逻辑上不可能"。host 接受此反驳，§22 假说作废。

附录 B.2 候选排名：
- **R1（首选）credit 归还链丢失**：`ldb_ur_axi_conv.v:1515-1519` 上游合并槽 0-2 忙时**无条件写槽 3 覆盖旧条目** → 配对永久丢一半 → credit 永不归还。剂量效应解释为**历史相关的时序相位移动**（与 2/3 复现率一致），非累积。
- **R2**：LDB-AXI 读数据永不返回（引擎卡 `LDBAXI_RECV_DATA`；HBM/互联是唯一真正的跨 case 物理域）。
- **R3（最弱）**：START/pop 未发出。

host 侧已落实附录 B.4 两条请求：
1. **挂死时读 CSR_INT**：`_abort_wedged_batch` 诊断本就读出并解码 INT/DONE/CFG/IQ_EN×4/PACKER 全量（§22 挂起形态条即出自此处）；后续复现跑会把该诊断串完整保留进异常消息供 RTL 比对。零成本判别：INT err sticky 置位 → R1/R2 引擎侧；INT=0 → 静默 credit 丢失/pop 未发。
2. **禁自动复位现场保护**：新增环境变量 `LLAMA2_NO_AUTO_RESET=1`——置位时 `_abort_wedged_batch` **跳过软复位**直接抛异常，保留引擎/HBM 侧现场供 ILA 与 CSR 取证（软复位会毁掉 R2 的 HBM/AXI 侧证据）。复现配方：`LLAMA2_NO_AUTO_RESET=1 sudo -E python3 /home/zwz/_slv1_seq_probe.py decode_rsqrt decode_rsqrt prefill_rsqrt`。

**待协调（B.3 ILA 计划）**：v8probe 现有探针即可判别，触发=probe4（dbg_smi_rdi_start）上升沿、count=7（第 7 个脉冲=case3 stage0）、position ≈25%、深度 ≥32K@100MHz≈330µs；关键探针 probe40（iq_vld27 commit）、probe38（cru_ldbaxi_v）、probe57（ldb_diag 状态机）、probe5（axi_addr_clr=DONE）、probe0-3（err sticky）。板卡恢复后 host 侧随时可配合跑复现序列。

## 24. 事故存档：CSR 区 16B 单笔写挂死整机（2026-10-31）

launch 优化③的合法性探针向 CSR 区 `SLV1_BASE+0x010`（IQ_EN0..3，4 个连续 32b 寄存器）发了**单笔 16B pwrite**（SGDMA H2C 通道），结果 H2C 通道立即挂死，且**整机 userspace 冻结**：sshd banner 不再响应、TCP 建连无回，仅 ICMP echo 存活（内核协议栈在线、用户态失去调度——PCIe 挂起→xdma D-state/软锁死典型形态）。物理重启后才可恢复。

**结论**：slv1 的 CSR 窗只接受 **≤4B 单事务**写；跨寄存器宽写（16B）不被译码器接受且直接挂通道（与 1422B HBM 桥挂死前科同类）。优化③改为回退形态：IQ_EN 4×32b 裸写（免逐字 settle/读回）+ 末尾单笔 16B **读**回统验（读完成推平前序 posted write，语序安全），16B 批**写**形态永久禁用、勿复测。

**§24 补遗（2026-11-01 深夜）**：
1. **烧录 SOP 铁律**：JTAG 烧录前必须 `pcie_disable_fatal_err.sh 0000:83:00.0`，否则重配掉链路 = PCIe fatal error = **整机被触发重启**（首次恢复时配置白烧一次）；烧完 `pcie_hot_reset.sh 0000:83:00.0` 恢复枚举。hot_reset 重枚举后监控位回默认，同 boot 再烧需重新关。
2. **二次冻机**：恢复后跑回归探针，`bench_writev`（HBM 8B pwrite×1600 + **pwritev**）两轮都死在起点（jsonl 0 字节），第二轮再次冻死整机（ping 活 ssh 死）。**pwritev 走 xdma `write_iter` 内核路径，与 read/write 路径不同且从未验证**——与 16B 写同教训：未验证的 syscall 形态永不进长流水。该微基准已永久移除，回归前改以 HBM 64B 单写读回 sanity 背书。

## 25. 优化③（CSR 批量化/快档）判死定案（2026-11-02）——CSR 窗 ≤4B 双向约束 + 裸写丢字

回退形态（4×32b 裸写 + 末尾单笔 16B 读回统验）板上 bisect 三连跑（`_slv1_seq_probe.py decode_rsqrt`，v8probe 重烧后）：

| Run | 配置 | 结果 |
|---|---|---|
| B | 全旧路径（`LLAMA2_SLV1_NO_PLANCACHE=1`，③关） | **PASS 19.1ms** → 重烧本身无恙 |
| A | 仅 ① plan 缓存 | **PASS 17.4ms** → ① 板上背书（小 case 省 ~9% launch） |
| C | 仅 ③ fast_csr | **FAIL：stage_1 统验失配**，写 `…871d008070…` 读 `812117b0+全零`；补写 8 轮逐位相同仍失配 |

Run C 失配的确定性形态（补写修复不了）指向读侧。最小安全实验（≤4B 写 + 三种读，板载实测）：

```
4×4B 裸写 IQ_EN = [b0172181, 80001d87, 7080, 0]，睡 2ms 后:
4B reads : ['0xb0172181', '0x80001d87', '0x0', '0x0']   ← word2 真丢
16B read : 812117b0 00000000 00000000 00000000          ← word1 明明非零却读 0
4B after : ['0xb0172181', '0x80001d87', '0x0', '0x0']   ← 16B 读无清寄存器副作用
```

**三条定案**：
1. **16B 单笔 pread 读 CSR 区是坏的**：静默返回"word0 正确 + 其余清零"。CSR 窗 ≤4B 单事务约束**读写双向成立**（写向致命、读向静默说谎）。stage_0 此前"统验通过"是 vacuous pass（其掩码高 3 字本为 0，坏读形恰好与期望一致）。
2. **背靠背 4B 裸写会静默丢中间字**（word2=0x7080 丢失，word0/1 落地）。慢速路径逐字"写+读回"不是保险是**必须**——读回既验证也提供必要间隔。
3. **③ 无任何可省形态**：canary（只验最高非零字）不成立——从机丢字不破坏后续到达，末字落地推不出前序全落；逐字验证 = 慢速路径本身（6W+6R 对 6W+6R，零收益）。fast_csr 分支已从 u280.py 移除（`_slv1_fast_csr` 留墓碑属性恒 False）。

**原探针 stage_0 挂死归因修正**：bisect 旁证——Run C 的 stage_0 在 fast_csr 下完整跑过（verify+执行+DONE 全过），原探针挂死发生在 `rsqrt_data_check`（同进程连跑 4 次同 case，超 §22 安全剂量 2 次）的后续调用，属 **§22 跨 case 污染（R1/R2/R3）**，与 ③ 无关。

**对 launch 成本的影响**：⑪ 的实测基线（csr 1.45ms/stage、prefill ≈21min、decode ≈5.5h/token）本就是慢速 CSR 路径数字，③ 之死不改变基线；③ 曾期望省的 4 次读回（~57µs/stage，~4% stage 成本）确认不可得。剩余可行优化 = ①（已落地）+ ④ settle 调参（待测）。**提请 RTL**：CSR 窗若能在下版 bit 支持 ≥16B 单事务读写（或至少背书背靠背写不丢），host 侧 CSR 成本可立减半。

## 26. §22 污染全量回归修订：非持续状态而是逐 launch 掷骰，挂率 case 相关（2026-11-02）

子进程隔离回归（`_slv1_opt_probe.py` 重组版：父进程逐 case 派生全新子进程，挂死自动软复位后换新进程重试 ≤3 次）完整矩阵：

| 子进程 | 结果 |
|---|---|
| datacheck ×2（各 2× decode_rsqrt launch） | **4/4 数据精确**（1→1, 0.25→2, 4→0.5, 16→0.25） |
| decode/rsqrt | 2/2 PASS 18.0/17.3ms（209 writes；push 2.6 csr 1.1 wait 0.8ms） |
| decode/rotate_half | 2/2 PASS 34.4/33.1ms（182 writes） |
| prefill/rotate_half | **3/3 全挂** stage_0（IQ_EN=0xc000000 DONE=0 INT=0） |
| decode/reduce_mean | **2/2 PASS** 206.5/183.0ms（9983 writes；push 144-146ms） |
| prefill/reduce_mean | a1 挂（**INT=0x4c4c00 非零**，后期大掩码 stage）→ **a2 PASS 6747ms**（319241 writes；push 4.59s csr 154ms wait 126ms） |
| decode/mm_qkvo | **3/3 全挂** stage_0（INT intid 各次不同：0x05/0x1b/0x09） |
| decode/mm_down | **3/3 全挂** stage_0（intid 0x01/0x01/0x0f） |
| prefill/mm_qkvo_m16 | **3/3 全挂** stage_0（intid 0x09/0x09/0x01） |

**修订定案（取代 §22 的"剂量 2 次"与本文早前"跨进程持续"的读法）**：
1. **逐 launch 掷骰，非持续状态**：decode/reduce_mean 在 prefill/rotate 三连挂之后立刻 2/2 全过；prefill/reduce_mean 挂一次后同 case 重试即过 6.7s 大件。挂死后的自动软复位+全新进程既不保证清除也不保证继续挂。
2. **挂率 case 强相关**：matmul 三 case 今烧 9/9 全挂；prefill/rotate 3/3 挂；rsqrt/rotate_decode/reduce_mean 合计 8/9 过。**同进程/跨进程完全无关**——子进程隔离对本 bug 无效，a2/a3 连挂只是高挂率下的统计必然。
3. **挂死形态**：绝大多数挂在 stage_0（LDB/LDB-AXI，mask 0xc000000）；err 恒 0；部分挂死 **INT 非零**（intid 0x01-0x4c 各异，hw=sw 一致）——引擎在该 launch 内曾推进过若干 stage 才卡住（或残留前次中断，待 ILA 区分）。
4. **烧间差异**：11-01 下午的 v8probe 烧入上同 6 case×2 轮**全过**（`_slv1_launch_timing.jsonl`）；今烧（11-01 23:25）matmul 全挂——同一 bitfile 不同烧入挂率迥异，wrfix/dicefix 的"配置时定生死"模式在 §22 上重现。**尚待重烧对照实验区分"烧入骰子"与"case 相关 RTL 缺陷"两个成分。**
5. host 侧结论：① plan 缓存收益稳定（rsqrt 17.3ms）；reduce_mean 计时补齐（decode 183ms / prefill 6.75s，push 占比 70-79%，write 单价 ≈14.4µs 与 14.2µs 底一致）；e2e 预测（prefill ≈21min / decode ≈5.5h）不变。

**B.3 ILA 复现简化**：matmul 今烧 ≈100% 首发即挂 → 无需 3-case 处方掷骰，单 case 一发即现场，触发计数=1。且构成天然判别：**ILA 打中挂死 stage_0 的 rdi_start → 定序器已起（R1/R2，窗内看 cru_ldbaxi_v/ldb_diag/err 判到环）；探针挂而 ILA 超时未触发 → 定序器根本未起（R3，START/pop 未发）**。资产：`_slv1_ila_repro.py`（每 stage 前睡 1s 保重布防窗口，NO_AUTO_RESET 现场保护）+ `_ila_capture_b3.tcl`（N 脉冲计数重布防，depth 32K→4K 逐级回退，pos 25%）+ `_ila_run_b3.sh`。

## 27. B.3 ILA 捕获定案：matmul 首发挂死现场 —— R3/R2 双双证伪，R1（信用/完成归还链）确认到环（2026-11-02）

§26 的天然判别落地：单 case `decode_matmul_nt_w4f16_qkvo:0`，触发 `dbg_smi_rdi_start==1`、计数=1、depth 回退至 4096（32K/16K/8K 本 ILA 均不支持）、pos 1024。探针 `_slv1_ila_repro.py`（每 stage 前睡 1s 保 JTAG 重布防窗口；`LLAMA2_NO_AUTO_RESET=1` 挂死不软复位保现场）。

**首跑基建翻车存档**（2026-11-02 01:14，未触板）：`_ila_capture_b3.tcl` 参数 off-by-one —— `lindex $argv 3` 越界返回空串，Tcl expr 对 `"1" <= ""` 退化为字符串比较得假 → for 循环**零迭代静默不布防**（无任何报错，尾部还打出 `CAPTURE_OK`），wrapper 等不到 flag 以 ARM 失败退出，探针从未运行。修复：`lindex 2` + `BAD_COUNT` 正整数守卫（坏值直接 exit 1）；双端 md5 `340b3bfd`/`5ce1d7c4`。教训：Tcl expr 的双类型比较会把空串错误吞成"条件为假"，计数类参数必须显式守卫。

**重跑（02:30）CAPTURE_OK**：探针如预期挂死（`FAIL decode_matmul_nt_w4f16_qkvo:0`，execute 超时 10s，`INT=0x00050500`（intid 0x05，hw=sw），`DONE=0`，`err=0`，`IQ_EN=[0xc000000,0,0,0]`，NO_AUTO_RESET 现场保留）；同一 launch 的 stage_0 `rdi_start` 打中 ILA（`SAMPLE_COUNT=4096 CORE_STATUS=FULL`）。

**窗内时间线**（样本号，触发点 1024）：

| @样本 | 事件 |
|---|---|
| 1024 | **`rdi_start` 触发 → 定序器确已启动，R3（START/pop 未发）证伪** |
| 1031 | `iq_vld27` 脉冲 —— 指令 commit 进 queen 27 |
| 1032 | `cru_ldbaxi_v` 脉冲 —— 路由发出 LDB-AXI 命令；`axi_addr_clr` 同拍升高（既往已证红鲱鱼） |
| 1035 | `ldb_arvalid` @ `araddr=0x40000000`；`ldb_diag` 0214→044c→0840→0844 |
| 1069-1084 | **`rvalid`×16（恰好一个 16 拍突发 = 256B），`rresp=00` 全 OKAY，`rlast` 落在第 16 拍 → R2（AXI 读数据永不返回）证伪** |
| 1075-1090 | `ds2ldb_vld`×16；UR bank7 写使能×16、地址 0-15 —— 读回数据**落进了 UR** |
| ~1090 起 | `ldb_diag` 0844→2044→0244→0304→**回到 0214（idle 原值）**；窗内剩余 ~3000 拍（≈30µs）：**无第二发 AR、无 STB、无 DONE，err 恒 0** |

**窗内旁证**：err_ldb/err_ldbaxi/err_stbaxi/ir_err 全 0；`smc_rst_n` 恒高、`cfg_rst_ext` 恒 0（无复位干扰）；`stb_diag` 恒 0214、`stb_awvalid=0`（STB 从未启动，挂死在 store 之前）；`cru_vout0` 全程 0（路由**完成**脉冲未归）；`ds1_awaddr` 窗内 0x1c（IQ_EN3）→0x20（START）——CSR 门铃序列完整、START 确已送达。

**定案**：引擎恰好完成**一个** 16 拍 LDB-AXI 读突发（数据完好落 UR）后回 idle，此后无信用/无完成信号推进 stage —— 与 **R1（credit/完成归还链丢失，RTL 附录 B 首选现场 `ldb_ur_axi_conv.v:1515` 合并槽覆盖→配对丢半→credit 永不还）完全吻合**。两种读法待 RTL 按 stage_0 期望突发数裁决：(a) stage_0 需多突发 → 第二发 AR 的信用在首发之后被饿死；(b) 本 stage（mask 0xc000000 = queen 26+27）需双 queen 完成，queen 26（无 vld 探针暴露）的完成/信用未归 —— 与 §22 逐 launch 掷骰（此前 case 污染不被 cfg_rst 清）同族。

**提请 RTL**：① 解码 `ldb_diag` 各值（idle 0214 / AR 发 0840 / 等数 0844 / 尾部 2044/0244/0304）对应 FSM 状态；② 给出 matmul qkvo stage_0 的期望 AR 突发数与 queen 26/27 分工；③ 用本窗形态核对 R1 现场；④ 突发数据全 0xff 已对拍为**内存实况**：host 侧 C2H 直读 `0x40000000` 256B 实测 255 字节 0xff + 1 字节 0xfe（与 ILA 窗内 `bank7_dina`/`ldb_ur_wdata` 恒全 1 一致，非总线假象）——剩下的问题是 **`araddr=0x40000000` 是否 stage_0 期望读区、该区该不该是全 ff**（若期望读区是 store_case 写过的权重/LUT 区，则引擎读错了地址，这本身也是 R1 家族的侦查线索）。

产物：服务器 `/home/zwz/b3_mm1.{ila,csv}` + `_ila_b3_mm1.log` + `_ila_probe.log`；本地 `ila_bada_20261031/b3_mm1.csv`。分析脚本 `_ila_b3_analyze.py`。

## 28. 重烧对照实验定案：挂死 case 身份跨烧稳定 —— case 相关 RTL 缺陷是主成分，烧入骰子只调挂率（2026-11-02）

§26 第 4 条留下的二选一（"烧入骰子 vs case 相关 RTL 缺陷"）本节收官。方法：SOP 全流程重烧（`pcie_disable_fatal_err.sh` → JTAG 烧 v8probe → `pcie_hot_reset.sh` → xdma 节点验证，`_reburn_control.sh`，03:37:40 点火、PROGRAM_OK 03:38:44）后立刻跑 `_slv1_opt_probe.py` 全量回归（①plan 缓存+慢速 CSR，子进程隔离，挂死换进程重试 ≤3），03:54:45 收工，`WRAP_RC=0`、`REBURN_CONTROL_RC=4`。

**回归矩阵并排**（烧B = 11-01 23:25 烧入，§26 回归；烧C = 11-02 03:37 烧入，本节。另烧A = 11-01 下午烧入同套件 6 case×2 轮全过，§26 已录——该 bitfile 存在全好烧入）：

| case | 烧B | 烧C | 跨烧身份 |
|---|---|---|---|
| datacheck rsqrt ×4 | 4/4 过 | 4/4 过 | 稳定过 |
| decode/rsqrt | 2/2 过 | 2/2 过（20.2/19.3ms） | 稳定过 |
| decode/rotate_half | 2/2 过 | 2/2 过（35.1/33.7ms） | 稳定过 |
| decode/reduce_mean | 2/2 过 | 2/2 过（189.7/164.3ms） | 稳定过 |
| prefill/rotate_half | 3/3 挂 | **3/3 挂** | **稳定挂** |
| prefill/reduce_mean | a1 挂 / a2 过 | **3/3 挂** | 挂族（挂率升） |
| decode/mm_qkvo | 挂（§27 B.3 捕获对象） | a1 挂 → **a2 过**（357.9ms） | 挂族（本烧逃脱一次） |
| decode/mm_down | 挂（matmul 9/9 组） | **3/3 挂** | **稳定挂** |
| prefill/mm_qkvo_m16 | 挂（matmul 9/9 组） | **3/3 挂** | **稳定挂** |

**定案**：

1. **case 相关 RTL 缺陷 = 主成分，坐实**。挂死 case 的**身份**跨两次独立重烧完全重合：prefill/rotate、prefill/reduce_mean、matmul 族永远在高挂组；datacheck/decode/rsqrt/decode/rotate/decode/reduce_mean 永远在稳定过组。若挂死是纯烧入骰子（配置时定生死、case 无关），重烧后挂组身份应重新洗牌；实测两轮烧入挂组零变化 → 缺陷由 **case 形状**触发。与 §27 R1 定案合并读：大形状 launch（prefill 级 beat 量 / matmul 多 N-tile / mask 0xc000000 双 queen 形态）反复踩中 credit/完成归还链（`ldb_ur_axi_conv.v:1515` 家族）。
2. **烧入骰子成分仍存在，但只调制挂率、不决定身份**：decode/mm_qkvo 烧B 全挂（B.3 捕获现场）而烧C a2 完整逃脱（357.9ms 含 17939 writes 全过）——同 case 不同烧入挂率迥异（烧B≈100% vs 烧C≈半场），烧A 更是全组通过。骰子决定"这批易感 case 挂多狠"，不决定"哪些 case 易感"。
3. **prefill/rotate_half 新挂死签名（提请 RTL 重点看）**：烧C 三次挂死 `INT=0x00000000` **逐位相同**（intid 0x00，hw=sw=0，`IQ_EN=[0xc000000,0,0,0]` 已装载、`DONE=0`、`err=0`）——与 matmul 挂死的非零 intid（引擎曾推进）形态不同，疑似**零推进即卡**（R3 家族形态：START/pop 未发，或首个 AR 之前信用即缺），且同烧内三次确定性复现。prefill/rotate stage_0 与 matmul stage_0 的挂点可能不在同一层。
4. 旁证记录（不强解读）：decode/mm_down 三次重试 intid 递减（0x1f→0x1d→0x1b），疑似前次挂死残留影响后次推进度（cfg_rst 每 launch 均发）；prefill/mm_qkvo_m16 intid 0xcc/0x4a/0x8b 无单调规律。
5. host 侧结论不变：通过 case 的计时与 §26 一致（decode/rsqrt 19.3-20.2ms、decode/rotate 33.7-35.1ms、decode/reduce_mean 164-190ms、write 单价 ~14.4µs）——①plan 缓存+慢速 CSR 路径在健康 launch 上稳定可复现，全部挂死归因引擎侧，host 无新嫌疑。

**RTL 修复验收标准（合并 §27 四问）**：R1 修复版 bit 以本套件回归 ≥2 次独立重烧，挂组（prefill/rotate、prefill/reduce_mean、matmul×3）应清空；若只清一部分，按残留 case 身份直接定位第二层缺陷。

产物：服务器 `/home/zwz/reburn_control_20261102.log`（/tmp 原件已归档）+ `/home/zwz/_slv1_opt_probe.jsonl`（逐 case 记录）；脚本 `_reburn_control.sh`（双端 md5 `6704bd7e`）。

## 29. 新 bit（1101 交付）回归定案：挂组逐位照旧 —— §22/§28 缺陷未修复或未包含（2026-11-02）

RTL 新交付 bit/ltx（用户转发，`aiacc_u280_8smc_100mhz_debug.bit` md5 `2e3acebc…` / `.ltx` md5 `c3e000f7…`，与 v8probe bit md5 `9abd7129…` 确属不同构建）按 SOP 烧录（`pgm_1102_usb.tcl`：`pcie_disable_fatal_err` → USB-JTAG PROGRAM_OK → `pcie_hot_reset` → xdma 节点 + chmod 666）后：哨兵 GOOD 2/2 位精确（板活着、基本通路好），随即跑 §28 验收套件同一回归（①plan 缓存+慢速 CSR，子进程隔离，挂死重试 ≤3）。

**回归矩阵（新 bit vs 烧C）**：

| case | 烧C（v8probe） | 新 bit（1101） | 变化 |
|---|---|---|---|
| datacheck rsqrt ×4 | 4/4 过 | 4/4 过 | 无 |
| decode/rsqrt | 2/2 过 | 2/2 过（18.3/19.5ms） | 无 |
| decode/rotate_half | 2/2 过 | 2/2 过（34.7/33.4ms） | 无 |
| decode/reduce_mean | 2/2 过 | 2/2 过（179.2/155.0ms） | 无 |
| prefill/rotate_half | 3/3 挂 INT=0 | **3/3 挂 INT=0x00000000 逐位相同** | **零变化** |
| prefill/reduce_mean | 3/3 挂 | **3/3 挂**（intid 0x78/0xc4/0x88） | **零变化** |
| decode/mm_qkvo | a1 挂 a2 过 | **a1 挂 → a2 过**（340.5/297.8ms） | 同形态（骰子再逃脱） |
| decode/mm_down | 3/3 挂 | **3/3 挂**（intid 0x27/0x29/0x01） | **零变化** |
| prefill/mm_qkvo_m16 | 3/3 挂 | **3/3 挂**（intid 0x93/0x83/0x42） | **零变化** |

`REG_WRAP_RC=4`，失败项 `['prefill/rotate_half','prefill/reduce_mean','decode/mm_down','prefill/mm_qkvo_m16']` 与烧C 完全重合。

**定案**：

1. **§28 验收标准不满足**：挂组未清空（4 case 全挂、签名同族、连 prefill/rotate 的 INT=0 确定性签名都逐位复现），"≥2 次独立重烧挂组清空"的第一烧即失败，二烧复核无意义。**R1 修复未生效或未包含在此 bit 中**；缺陷跨 bit 版本稳定（烧B→烧C→1101 三烧挂组身份零变化，case 相关 RTL 缺陷主成分进一步加强）。
2. **新 .ltx 是重大正面信息：RTL 已按 §24 链C 请求布全信用链探针**。新探针清单（相对 v8probe 全增量）：`dbg_crd_ldb_chain[53:0]`、`dbg_crd_ldbaxi_chain`、`dbg_smi_crd_ldb`、`dbg_smi_crd_ldbaxi`（= 请求的 `i_crd_ldb` 通路）、`dbg_smi_iq_outst_26_27`（= 请求的 `iq_outstanding_26/27`）、`dbg_smi_rdi_done_disp_27_26`（queen26/27 派遣完成）、`dbg_lsu_state`×2（`u_lsu_complete_26`/`u_lsu_complete_27`，= 请求的 `lsu_complete_state`）、`dbg_done_bitmap_27_24`（= 请求的 `done_bitmap[27:24]`）、`dbg_glue_busy`、`dbg_start_cnt`；B.3 触发探针 `dbg_smi_rdi_start` 保留。**§24 链C 六项请求（iq_outstanding_26/27、lsu_complete_state、i_crd_ldb、done_bitmap[27:24]、glue_busy、start_cnt）全部落实**。本 bit 定位 = R1 调试构建（功能同 v8probe + 信用链深探针），无论其是否含修复尝试，正确用法是**用它直接捕获信用链断点**（§30）。
3. host 侧不变：通过 case 计时与 §28 一致，全部挂死仍归因引擎侧。

产物：bit/ltx 双端在 `/home/zwz/u280_8G_8smc_1101/`（md5 已核对）；烧录脚本 `pgm_1102_usb.tcl`（本地仓库+服务器）；回归日志服务器 `/tmp/newbit_1102_reg1.log`（易失，关键数据已录本节）。

## 30. 1101 信用链 ILA 捕获：R1 断点直接波形 —— 归还波走完整条链、抵达 SMI 端瞬间信用池崩塌归零（2026-11-02）

§29 的新探针组立即投入使用。捕获法同 §27 B.3（`dbg_smi_rdi_start==1` 触发、depth 4096、`_slv1_ila_repro.py` 慢速探针 1s/stage、NO_AUTO_RESET 保现场），ltx 换 1101 新版（`_ila_run_nb.sh`）。两发全中（CAPTURE_OK，`SAMPLE_COUNT=4096 FULL`）。

### 30.1 捕获 A：decode/mm_qkvo 首发挂死（nb_mm1）—— 信用链断点的完整波形

探针如期挂死（execute 超时 10s，`INT=0x000b0b00` intid 0x0b hw=sw，DONE=0，err=0，IQ_EN=[0xc000000,0,0,0]）。AXI 侧与 §27 逐拍一致（单发 16 拍突发 @0x40000000、rresp 全 OKAY、数据落 UR、此后无第二发 AR）。**8 个 `dbg_ldb_diag`（8 SMC 各一）对称走完全程**：044c→0840→0844→0846→2044→0244→0304→0214，逐 lane 错 1 拍，各自回 idle——全 SMC 同形态单突发后停摆。

**新信用链探针读出的死亡序列**（样本号，触发点 1024）：

| @样本 | 事件 |
|---|---|
| 0-1023 | 稳态：`crd_ldb=0x24`（池 36）、`crd_ldbaxi=0`、`outst_26_27=0`、done_bitmap=0 |
| 1024 | rdi_start；`start_cnt` 0→1（@1023）；`glue_busy` 1（1024-1032） |
| 1029-1030 | `rdi_done_disp_27_26=3` 一拍 —— queen26/27 派遣完成脉冲**发出过** |
| 1030-1031 | `lsu_state[26]=[27]=1` 各一拍回 0；`iq_vld27` 指令 commit；`outst` 0→5 |
| 1042 | `crd_ldb_chain` 高段竖起 `0x00900000000024` —— 信用从链顶借出（池本身此时不减） |
| 1069-1084 | 唯一一发 16 拍突发数据全回、全 OKAY、落 UR（§27 同） |
| **1201-1215** | **`crd_ldbaxi_chain` 归还波**：单拍脉冲逐 2 拍下移一段（0x6→0xc→0x18→0x30→0x60→0xc0→0x180→0x3），@1215 抵达 LSB |
| **1206-1220** | **`crd_ldb_chain` 归还波**：同形态脉冲流（0xc/0x30/0xc0/0x3 循环下移），@1220 抵达 LSB |
| 1215 | `crd_ldbaxi` 0→3→0（一拍）—— AXI 侧归还抵达 SMI 寄存器 |
| 1216-1221 | `outst` 5→1→0 —— 队列**全部退空**（指令都被收走了） |
| **1220-1221** | **`crd_ldb` 0x24→0x03→0x00 —— 归还波抵达瞬间，信用池不升反塌，归零锁死** |
| 1222-4095 | 两链全 0、池 0、outst 0、**`done_bitmap_27_24` 全程 0**、STB 从未启动（stb_diag 恒 0214）、`cru_vout0` 全程 0、err 全 0 —— ~28.7µs 死寂 |

**定案**：R1 的直接波形证据。归还**发生了**（两链脉冲波走完全程），队列也退空了（outst 5→0），但归还抵达 SMI 信用寄存器时池从 36 被打成 3 再打成 0 —— **归还在 SMI 端以错误极性/错误配对入账（归还变扣减）**，引擎永久断粮；done_bitmap 因完成链同断永不置位，DONE 中断永不发，host 超时。与 RTL 附录 B 首选现场 `ldb_ur_axi_conv.v:1515`（合并槽覆盖→配对丢半→credit 永不还）完全互洽，且把断点从"1515 家族"进一步钉到 **SMI 信用入账端**。

### 30.2 捕获 B：prefill/rotate_half（nb_rot1）—— 健康环流参考波形 + `crd_ldb` 冻结先兆

本跑签名被 1s/stage 慢速探针调成推进型（intid 0x21，非回归的 INT=0 —— §26 骰子的时序调制又一例）。窗内（41µs）引擎**健康环流**，是 RTL 梦寐以求的对照组：

- arvalid 41 发 / rvalid 384 拍 / rlast 全配对 / rresp 全 OKAY；araddr 双交织流（0x00/0x80 基 + 0x100 步进）@3097 切入 0x10000000 新区继续推进至窗尾 0x10000800；iq_vld27 43 拍，~64 拍一拍节律稳定到窗尾（@4087）。
- **信用健康形态**：`crd_ldb`/`crd_ldbaxi` 以 +4/突发爬升、过 0x3f 回绕（6bit 池），两链保持分布式在途值（如 `…4104104104`）——与捕获 A 的单波后归零天壤之别。
- `outst_26_27` 0→5→0xa→0xf（队满），稳态反压正常。

**但窗内已见两处先兆**：① @3172（首笔完成=outst f→e 的同一拍）**`crd_ldb` 冻结在 0x3c 此后再无更新**（crd_ldbaxi 继续振荡到窗尾）——UR 侧归还在**第一笔完成**时即断，引擎靠余粮又转了 ~900 拍；② `lsu_state[26/27]` @1062-1063 进 1 后**卡住不回**（捕获 A 是 1 拍即回）。`done_bitmap_27_24` 同样全程 0。

### 30.3 捕获 C：prefill/rotate_half 后移窗（nb_rot2，TRIGGER_POSITION=64）—— 断流瞬间全程在窗

B 的窗外断流用 pos=64 后移窗（`_ila_capture_nb2.tcl`，覆盖触发后 ~40.3µs）补抓。本跑 intid 0x18（骰子再变）。断流全程在窗：

- 健康段同 B：AR 步进 0x10000400→0x10000f00、rvalid/rlast 全配对、`crd_ldbaxi` 振荡到窗尾（@4020=0x34）、vld27 节律稳定到 @3765。
- **断点锚定（跨 B/C 两跑逐拍一致）**：`outst` 首降（f→e，**首笔完成**）的同一拍，`crd_ldb` 环流**冻结在 0x3c**（B@3172 / C@2209）——UR 侧信用归还在第一笔完成时即断流。
- **崩塌**：C 窗内第二笔完成（@3257，outst e→d）：`crd_ldb` 0x3c→0x03→0x00；第三~六笔完成（@4020，outst d→9）：池守 0 不动。而 `crd_ldbaxi` 此刻仍健康振荡 —— **断的是 UR 侧归还支路，AXI 侧支路无恙**。
- 池归零后 AR 仍在发（@4022）、数据仍在回（@4017）——引擎靠 AXI 侧余粮续命，楔死点在窗外（intid 止步 0x18，DONE=0）。
- `done_bitmap_27_24` 恒 0、`lsu_state[26/27]` 卡 1（@103 起）、`glue_busy` 卡 1、STB 恒 0214 未启动 —— 与 A/B 全同。

### 30.4 三案合读（提请 RTL 重点核四件事）

1. **断点条件确定性**：UR 侧信用环流（`crd_ldb`）在 **outst 首降那一拍** 冻结（B/C 两跑同拍同值 0x3c），此后仅随完成事件单步蠕动（C@3257 一步、@4020 零步）直至归零 —— **第一笔完成 = 断点**，与 case 无关（A 的 mm_qkvo 是首突发归还波即死，同一家族更早出手）。
2. **极性疑点**：归还波走完整条链（A: 1201-1221 两链脉冲流抵达 LSB）抵达 SMI 端时，池**不升反降**（36→3→0 / 60→3→0）——请核对 SMI 信用入账端的配对/极性（`ldb_ur_axi_conv.v:1515` 合并槽家族的下游表现）。
3. **done_bitmap[27:24] 全形态恒 0**：队列退空（A）或完成 24-33 笔（B/C）都不置位 —— done 位生成在断点下游，永不触发 DONE 中断，host 只能超时。
4. **健康参考**：B/C 前 2000 拍证明信用机制本体可工作（+4/突发爬升、0x3f 回绕、双链分布在途值），缺陷在归还入账路径而非设计性枯竭；`crd_ldb`/`crd_ldbaxi` 两支路解耦（UR 死 AXI 活）请按此二分定位。

产物：服务器 `/home/zwz/nb_mm1.{csv,ila}`、`/home/zwz/nb_rot1.{csv,ila}`、`/home/zwz/nb_rot2.{csv,ila}`；本地 `ila_nb_20261102/`；分析脚本 `_ila_nb_analyze.py`；后移窗脚本 `_ila_capture_nb2.tcl`/`_ila_run_nb2.sh`（服务器）。

## 31. 1102 bit（22:18 构建）回归：挂组第四次照旧 —— 修复未生效；e2e 配置绕行定案（2026-11-02 晚）

> **勘误（2026-11-02 深夜，RTL 附录 E 复盘）**：本节"修复未生效"的框架**不成立**。RTL 证据链（`smi_iq_lsu_complete.v` mtime 18:17 含 seen_nonempty 守卫×6 + bsub 3403 提交 18:19 + ltx 与 v9 逐字节同而 bit 重编译）证明 22:18 版**含 lsu 修复且在版生效**：decode/mm_qkvo（§30 捕获 A 唯一定罪 case）本烧 2/2 全过 = 修复对其机制生效，不是骰子。**挂组是多机制家族**：rotate_half INT=0 = §28 flavor-B（START 路径层，本就不该被 lsu 修复治）；reduce_mean/mm_qkvo_m16/mm_down（intid 非零推进后停）= 引擎/合并链 credit 真未归，机制不在 lsu。详见 §32。

1101 验收失败（§29）当日晚 RTL 再交付一版（同路径同名文件置 `/home/zwz/u280_8G_8smc_1102/`，bit md5 `d9fdaf59…` 头时间戳 **2026-11-02 22:18:00**，ltx 与 1101 逐字节相同）。按 SOP 烧录（`pgm_1102v2_usb.tcl`，PROGRAM_OK 22:34）+ 哨兵 GOOD 2/2 位精确后跑 §28 验收回归。

**结果（REG_WRAP_RC=4）**：挂组**第四次**照旧 —— prefill/rotate_half INT=0×3 确定性；prefill/reduce_mean 3/3（intid 0xe2/0x00/0x4c）；decode/mm_down 3/3（intid 0x05→0x11→0x1b 递增，重试残留影响推进度旧形态再现）；prefill/mm_qkvo_m16 3/3（0x4e/0x0d/0x11）。decode/mm_qkvo 本烧**两轮全逃脱**（348.6/279.8ms，骰子全正面）；通过组计时与 §28/§29 一致。**挂组身份跨 4 次烧入（烧B/烧C/1101/1102）零变化** —— 若 RTL 本意此版含 R1 修复，则修复无效；22:18 构建在 §30 波形（17:10 落盘）之后 5 小时，时间上本可包含针对性修复，提请 RTL 确认此版是否含修复意图。

**e2e 配置绕行定案（用户 2026-11-02 晚指示）**：prefill 全 host（挂组 4 case 中 3 个在 prefill，整体避开）；decode 有 IQ 交付的全留板上（rsqrt/mul×4/rotate/reduce_mean/mm_qkvo/mm_gate_up/lmhead 均位精确 PASS 交付）；**唯一例外 decode/mm_down**（有交付但本烧仍 3/3 挂）暂 host，`LLAMA2_MMDOWN=board` 待修复后切回。落地：`llama2_hybrid.py` BACKENDS 重写 + `host_ops.py` 补 rsqrt host 实现（spec 第二输入为板上 LUT，host 按 golden 忽略）——host_ops 16/16 全覆盖达成。

产物：bit/ltx `/home/zwz/u280_8G_8smc_1102/`（md5 已核）；烧录脚本 `pgm_1102v2_usb.tcl`；回归日志 `/tmp/reg_1102v2_run1.log`（关键数据已录本节）；`llama2_hybrid.py` md5 `2c9127e8`、`host_ops.py` md5 `fdcbb7ed`（双端一致）。

## 32. RTL 附录 E 交付捕获（v10 上）：②rotate START 判别 + ①mm_down 挂死 stage 窗口 —— 信用池修复波形佐证在版，残存断点在闸门/配对层（2026-11-03 凌晨）

按 RTL 附录 E.5 两个不依赖 v11 的配方在 1102(v10) bit 上执行完毕。探针 `_slv1_ila_repro2.py`（`LLAMA2_ILA_PACE` 可调节拍 + 每次 launch 打 `[LAUNCH k] mask=` 日志 + NO_AUTO_RESET 保现场）。

### 32.1 配方② prefill/rotate_half（count=1，无节拍快探针）——"START 未发"分支证伪

`LLAMA2_ILA_PACE=0` 快探针（复现回归的快速上下文）：**`dbg_smi_rdi_start` 一发即中**（CAPTURE_OK nb2_rot0）——RTL 判别树"全窗未触发=START 未发=host/cfg 层"的分支**不成立**，挂死在引擎侧。

**INT=0 形态未复现，且获得重要修正**：孤立跑（新进程、probe 起手 reset_smi）rotate 不再现回归的 INT=0 零推进签名，而是**推进 51 stage 后挂在 #52**（intid 0x33，mask=0xc000000 的 queen26/27 子批），与 mm_qkvo/mm_down 挂点同族（都挂在 26/27 LDB 子批）。结合节拍二分性（1s 节拍时挂 intid 0x21/0x18），**回归中 rotate 的 INT=0×3 不是本 case 内禀形态，疑似跨 case 序列污染（前序挂死残留）的产物**——§28"疑 R3 家族"的读法应修正：rotate 孤立形态 = 推进后停，归引擎/闸门家族。

count=1 窗口顺带建立 **26/27 queen 组健康基线**（LAUNCH 1 全窗口）：rdi_start@1024 → outst 0→f@1031-33 → 43 个 iq_vld27 脉冲、41 个 AR 连续流出（间隔 ~64 拍）；**信用池早期 0x04→0x00 下探后由归还波回填（@1218 +4），之后每突发净 +4 循环爬升至 0x3f 回绕**——池触零本身正常，"归还波到达即崩塌不归"（§30 捕获 A）才是病态。

### 32.2 配方①方法修正：定点 count=k 追不上挂点漂移，改"每脉冲导出"法

mm_down 挂死 stage 逐跑漂移：回归 0x05/0x11/0x1b → 本次发现跑 0x13（挂 #20）→ count=20 捕获跑挂 #14（intid 0x0d），ILA 数到 14 脉冲后 pulse 15 永不到来，TIMEOUT 空收。**定点计数法对移动目标失效**。

改法（`_ila_capture_e5.tcl` + `_ila_run_e5.sh`，双端）：ILA 布防上限 64 脉冲，**每个 rdi_start 脉冲打中都导出一份窗口**（`e5_ddown_p<i>.{csv,ila}`），探针挂死后不再有新脉冲 → wait 超时即收尾，**最后一个导出的窗口 = 挂死 stage**，一次运行必中，与挂点漂移无关。配套探针节拍 PACE=20s（>上传+写盘+重布防周期）。

### 32.3 mm_down 挂死 stage 窗口（e5_ddown_p8，本跑挂 #8，intid 0x07）

本跑 launch 序列：#1/#2=0xc000000、#3 起 big-mask(0x20000074fffffc0ff09ec3ff，不含 26/27) 与 0xc000000 交替，**挂于 #8 = 第 4 个 26/27 LDB 子批**。p7（#7 big-mask 计算批）26/27 探针静默、正常完成，作对照。

p8 窗口时间线（pos=1024，窗 41µs）：

| @拍 | 事件 |
|---|---|
| 1024 | rdi_start 打中（触发点）；glue_busy→1（此后恒 1） |
| 1031-1033 | outst_26_27 0→5→a→**f**（15 条指令派发）；rdi_done_disp 27_26 正常脉冲(1→2→0) |
| 1033-1034 | lsu_state_26/27 →1（**此后恒 1 至窗口末**） |
| 1036-1516 | **恰好 4 个 AR 突发**（@1036/1090/1217/1370，各 16 拍 rvalid 全 OKAY、rlast 齐、ds2ldb 落 UR×4） |
| 1193-1648 | 双链归还波 **3 波完整走链到达 SMI 端**：crd_ldb 0x30→37→34→3b→38→3f→**3c**、crd_ldbaxi 0x3c→(AR3 消费至 0x00)→回填至 **0x0c**（每波 +4，两步 +7/−3） |
| 1488-1648 | outst f→e→a→9→**5**（10/15 完成）后冻结 |
| ~1650-4096 | **死寂 ~24.5µs**：零 AR、零链活动、零 outst 变化；crd_ldb=0x3c / crd_ldbaxi=0x0c（**信用充裕**）；done_bitmap 恒 0、stb_diag 恒 0214(idle) |

### 32.4 读法（对照 RTL E.5① 判定表）

1. **"lsu_state 卡 1 且 iq_outst 非零冻结 → credit 未归"成立**（两项都中）——但**断点不在 LDB/LDBAXI 信用链**：两条链的归还波逐拍走完所有链位、足额到达 SMI 池（无 §30 的"到达即崩塌"；无 chain[k+1] 有脉冲而 chain[k] 无的断链签名）。**v10 的 lsu 池记账修复在波形层面获独立佐证**（1101 捕获 A 的崩塌签名在本窗完全消失）。
2. **残存断点形态 = "恰好 4 个 AR 后闸门关闭"**：池内信用充裕（0x3c/0x0c）却零新 AR，与 E.3 审计的 dly_queen 在飞 ≤4 发射闸门（`cnt≤4 || (cnt==4 && crd_done)`，smi_iq_dly_queen.v:244）卡死形态精确吻合——4 突发在飞、某笔完成/配对丢失 → `crd_done` 永不脉冲 → cnt 恒 4 → 第 5 个 AR 永发不出；信用照常归还（链是通的）但闸门不知道。与 E.3 的合并站 slot3 无条件覆盖（stb_ur_axi_conv.v:840-845 / ldb 同构）丢配对假设方向一致。
3. iq_vld27 仅 2 脉冲（vs 健康基线 43）：引擎取指同样被闸门顶死，非取指上游断。

### 32.5 给 RTL 的定点建议与待 v11 项

- 本窗已把断点夹到"链到达 SMI 池（好）→ dly_queen 发射闸门（卡）"之间；建议优先核对 26/27 queen 的 `crd_done` 产生条件与配对 RAM（E.3 两嫌疑点），或在 v11 加 `dly_queen cnt/crd_done` 探针一锤定音。
- 附录 E.4 的 v11（bsub 3499）其余链（STB/STBAXI/DS + 各 SMC stb_diag + lsu_24/25/92）仍按原计划用于 ③ prefill/reduce_mean 与 prefill/mm_qkvo_m16——mm_down 本窗显示 LDB 链已无需再等 v11。
- INT=0 的 rotate 回归形态建议 RTL 侧暂降级为"跨 case 残留"线索（32.1），孤立复现请用无节拍探针。

产物（服务器 /home/zwz/）：`nb2_rot0.{csv,ila}`（rotate 健康基线+START 判别）、`e5_ddown_p1..p8.{csv,ila}`（p8=挂死 stage、p7=big-mask 对照、p1-6 各健康前驱）、`_e5_ddown_run.log`、`_ila_capture_e5.tcl`/`_ila_run_e5.sh`/`_slv1_ila_repro2.py`；本地 `ila_nb_20261102/` 存 nb2_rot0 + p7/p8。方法资产：每脉冲导出法对一切挂点漂移 case 通用，③ 可直接复用。

## 33. RTL 附录 F 三项零构建核查：8 站全 IDLE（ starvation 非 wedge）+ en 恒 7（346 条全扫）+ 脉冲对齐表（2026-11-03 凌晨）

按 RTL 附录 F 交付三个结果，均基于 §32 已有数据，零构建。

### 33.1 F.1 — p8 冻结段 8 站 ldb_diag 判读：**全 IDLE，走"回来重审"分支，但形态是饿死不是楔死**

diag 状态位 = **bit[13:9] 一热**（健康时间线反推 + RTL 编码互证）：bit9=IDLE(01)、bit10=WAIT_SACCEPT(02)、bit11=RECV_DATA(04)、bit13=DONE(10)。冻结段（@2000/@3000/@4095 抽样 + @1650 vs @4095 全列比对 = 绝对静态）：

| 探针 | 冻结值 | 状态 | 末次跳变 |
|---|---|---|---|
| SMC0 ldb_diag | 0244 | **IDLE** | @1520 |
| SMC1..7 ldb_diag | 0244 | **IDLE** | @1536/@1552/@1568/@1584/@1600/@1616/@1632（严格 +16 拍梯次） |
| SMC0 stb_diag | 0214 | IDLE | 全程（load stage STB 未启动） |

- 无站 02（GM 接受口楔死排除——gm_mread/saccept 无需再分）；无站 04（读数据未归排除——每个收到的突发都干净走完 DONE→IDLE）；**全 IDLE → RTL 判定树第 ③ 支（与三环审计矛盾，回来重审）**。
- 给重审的关键 nuance：冻结值是 **0244 不是 0214**。健康流里站间休整 = 0214，而 0244 只出现在"突发刚完成、准备发下一 AR"的瞬态（如 @1367-1369：2044(DONE)→0244→044c(WAIT_SACCEPT)）。**8 站是齐刷刷停在"就绪等下一 AR"的姿势上饿死的**——末次跳变 +16 拍梯次 = 第 4 个突发的 16 拍数据按序分发 8 站、各站写 UR 收尾完毕，然后上游再无声息。断点在站的上游（queen 发射闸门/配对层），与 §32.4 的 dly_queen cnt≤4 闸门卡死读法互相印证。flags 低字节 0x44 vs 0x14 的 bit6/bit4 含义请 RTL 对照自家字段表补注。

### 33.2 F.2 — 挂死 stage q26/q27 指令 en 字段：**恒 7（全局 346/346），en<smc_id 头阻假设排除**

按 u280.py 装载语义（DATA 高字节在前 = beat 字节 i 取 hex pair (15−i)；指令值 = IQ RAM [0x1000+BYTE_START..BYTE_END] 小端拼接）解 `decode_matmul_nt_w4f16_down` **全部 44 个 LDB 子批 stage**（0,1,3,5,…,85 共 346 条指令）：q26 en=[55:51]、q27 en=[101:97] **全部 = 7，无一例外**（en≠7 计数 = 0）。挂死 stage_7 的 4+4 条亦在其中。**"en<7 头阻"假设对全 case 排除，不止挂死 stage。** stage_7 镜像原文已在手（4×2 beat 两文件），需要可贴。

### 33.3 F.3 — e5_ddown 各脉冲 trigger count 对齐表（v11 复捕对位用）

布防：depth=4096 pos=1024（触发点 @1024，窗 [−10.24µs, +30.72µs]），触发 = `dbg_smi_rdi_start` 上升沿，探针 PACE=20s。脉冲 i ⇔ 探针 `[LAUNCH i]` ⇔ `stage_{i-1}` ⇔ `e5_ddown_p<i>.{csv,ila}`：

| pulse | stage | mask | 墙钟 | 窗口判读 |
|---|---|---|---|---|
| 1 | stage_0 | 0xc000000 | 00:25:49 | 健康 |
| 2 | stage_1 | 0xc000000 | 00:26:09 | 健康 |
| 3 | stage_2 | 0x20000074fffffc0ff09ec3ff | 00:26:29 | 健康（big-mask 计算批，26/27 探针静默） |
| 4 | stage_3 | 0xc000000 | 00:26:49 | 健康 |
| 5 | stage_4 | big（同上） | 00:27:09 | 健康 |
| 6 | stage_5 | 0xc000000 | 00:27:29 | 健康 |
| 7 | stage_6 | big | 00:27:49 | 健康 |
| **8** | **stage_7** | **0xc000000** | 00:28:09 | **挂死**（§32.3 全时间线；DONE 永不置位，intid 停 0x07） |
| 9 | — | — | — | 脉冲永不到来（探针 10s 超时退出，ILA 等 3min 超时收尾） |

**v11 复捕对齐须知**：stage 程序序列是确定的（stage_0..88，LDB 子批 = 偶/奇交替中的 0,1,3,5,…），但**挂死 stage 序号逐跑漂移**——五跑观测 intid 0x05/0x11/0x1b/0x13/0x0d/0x07 ⇔ 挂死 stage_5/17/27/19/13/7，**清一色 LDB(0xc000000) 子批**（rotate 挂 #52 同 mask，mm_qkvo §30 捕获 A 同族）。建议 v11 仍用每脉冲导出法（`_ila_capture_e5.tcl`），脉冲 i 与 stage_{i-1} 的对应由探针 `[LAUNCH i]` 日志自证，无需预设 count。

### 33.4 汇总给 RTL 的一句话

冻结形态 = **8 站 IDLE(0244) 就绪姿态饿死 + 双信用链归还足额到账 + 池有裕量 + en 全 7 无头阻** —— 所有下游环节（站、链、池、指令过滤）逐一脱罪，压力全部汇聚到 queen 发射闸门/完成配对层（E.3 审计的 slot3 覆盖 / crd_done 路径），等 v11 的 dly_queen/配对探针或 RTL 重审定夺。

> **【2026-11-03 勘误】§33.1/§33.4 已被 RTL 附录 G 推翻并由 §34 取代**：0x244 ≠ 全 IDLE——[8:4] 是 ldb FSM 一热，0x244 = q26 卡 **RECV_DATA**（数据流断供），非"就绪姿态饿死"。queen 闸门/配对层压力结论作废。以下 §34 为准。

---

## §34 附录 G 落地：位段勘误 + G.4 零构建验证双结果（2026-11-03）

### 34.1 §33.1 勘误（接受 RTL 附录 G.1/G.2 位段补注）：断点改判 = q26 数据流断供

`dbg_ldb_diag[13:0]` 正确位段（ldb_top.v:148-150）：**[13:9]=ldbaxi_state 一热 / [8:4]=ldb_state 一热** / [3]=gm_mread / [2]=gm_saccept / [1]=gm_svalid / [0]=axi_err_sticky。状态一热编码：state[0]=IDLE、state[1]=WAIT_SACCEPT（仅 ldbaxi 有）、state[2]=RECV_DATA、state[4]=DONE。§33.1 把 [8:4] 误读为 flags 整体（bit6/bit4 当标志位），判读翻转：

| 值 | ldbaxi[13:9] | ldb[8:4] | saccept | 含义 |
|---|---|---|---|---|
| 0x214 | IDLE | IDLE（bit4） | 1 | 真闲（健康休整） |
| 0x244 | IDLE | **RECV_DATA（bit6）** | 1 | **q26 卡在收数据** |

修正后冻结图景（同 G.2）：q27(LDBAXI) 8 站引擎全部做完归零（4 AR 全清洁、rlast 齐）；**q26(LDB) 8 站 FSM 全部卡在 RECV_DATA**——最后一笔（stage_7 q26 id0；波形 id 序列 13/14/15 三包齐、id0 包从未出现、链末态 0x3c=id15 空持自洽）数据流断供：完成条件 `residue_byte_sum_F >= send_byte_sum && line_cnt == line_sum-1`（ldb_ur_axi_conv.v:1407）永不满足。"+16 拍梯次"= 第 4 突发的 16 拍按序分发 8 站、各站收完自己那份后流干——不是"就绪等下一 AR"。**§33.4 作废**：queen 发射闸门/完成配对层/en 头阻/CRU 通路就此全部脱罪；断点改判 **q26 = residue/字节账断供（主嫌疑 R-RES，ldb_ur_axi_conv.v:1228-1256 收/发账跨指令跨 stage 累积泄漏）**，q27 = 末笔信用断链（次级开放线索，机制不同源）。

### 34.2 G.4.1 字节账算术定案：**期望 = 1024B = 实测交付 ⇒ R-RES 实锤**

方法（零构建，数据已在手）：跨 case 对照定位 q26 位段——以 u280.py 装载语义重建 **decode 全库 29692 条 q26 指令**（`llama2_demo/IQ/*/stage_*/iq_inst_ldb_subq0.txt`，含 mm_down 全 44 LDB stage 346 条）：

| 字段 | 值 | 分布 | 判读 |
|---|---|---|---|
| b0 | 01 | 29690/29692 | 唯二例外 = reduce_mean 两 case 各 1 条 b0=0x41（bit6，疑模式位，请 RTL 补注） |
| **b3** | **0F** | **29692/29692 全中** | **= line_sum−1 ⇒ line_sum = 16 行/指令** |
| b4 / b8 / b13 | 02 / 04 / 02 | 全中 | 恒定（功能未逐个认定） |
| b6[7:3] | 00111 | 全中 | en=7（§33.2 结论在全库尺度再次成立） |
| b1/b2 | 变 | — | UR 行地址：add_residual 逐指令步进 **0x10 = 16 行/指令**，与 b3=line_sum−1 互证 |
| bits[50:47] | 0/1(+bit47)/5 | mm_down stage_0/7/85 | 功能未定，请 RTL 补注 |

字节账：**line_sum=16 行 × 16B/行（UR 行 = AXI beat = 16B，STB 时代定案）= 256B/指令**，跨全部算子统一（shape 不随 case 变，变的只是指令条数）。挂死 stage_7 = 4 条 × 256B = **期望 1024B/站**；ILA 实测交付 = 4 AR × 16 拍 × 16B = **1024B/站**（p8 窗 @1036/1090/1217/1370 四突发全 OKAY、rlast 齐）。

**判别式落定：期望 = 交付 ⇒ 字节物理到达、residue 账上丢失 ⇒ R-RES 实锤。** 按 G.5：修一处（收/发账对齐）治全族（mm_down / rotate / reduce_mean / mm_qkvo_m16 四挂 case 同家族）；挂点漂移 + 骰子效应由收/发扣减分支的拍级时序敏感性天然解释（§34.1 引 G.3）。stage_7 q26 四条重建镜像（LE 字节序）：`01 00 04 0f 02 80 39 00 04 00 00 00 00 02`、`01 20 20 0f 02 80 39 …`、`01 80 10 0f …`、`01 a0 10 0f …`。

待 RTL 一句话确认：b3=line_sum−1 的位段认定（若实际位段在别处请以 RTL 数值重算判别式；但 4×256=1024 与交付精确相等，其他读法落不到"期望=1024"支）。分析脚本 `_q26_field_probe.py`（本地+服务器）可复跑。

> **【2026-11-03 二勘】本节判别式已被 RTL 附录 H + §35 推翻**：b3 ≠ line_sum−1，b3 = line_byte_cnt 低 8 位（=15 ⇒ 16B/行）；行数在 **b2=ur_wr_line_cnt**（stage_7 = 4/32/16/16）。于是"期望=1024"是字段误读产物、"交付=1024"是挂死本身的症状——两个错数相等不构成证据，**R-RES 实锤撤回**。正确需求 = 1088B，健康 stage 实测交付 = 1088B 精确相等 ⇒ 逐指令账面对平无泄漏；挂死 = q27 少发一拍组（计划 5 AR 执行 4 AR）。详见 §35。

### 34.3 G.4.2 冻结现场 CSR_INT：**err=0 ⇒ q27 断点在 remap/queen 输入段**

现场自 00:28:39 挂死起冻结 ~13h 未动板，2026-11-03 直读（/dev/xdma0_c2h_0 单发 4B pread ×3，无写无复位，未扰现场）：**CFG=0x00000001 / DONE=0x00000000 / INT=0x00070700**——与探针 FAIL 时刻逐位一致（err 若粘滞应保持，确实保持为 0）。**err=0 ⇒ 合并配对层乱序（err=1 支）排除，q27 末笔信用断链定位到 remap/queen 输入段**——正落在 v11 增补探针 `g_queen26_27_raw` 的覆盖区（SMI tap 有包而 crd_i[4] 无脉冲 = remap 断；都有而 cnt 不减 = queen 核）。

### 34.4 G.4.3 快速识别码 + v11 对齐备忘

- **0x244 = q26 RECV_DATA 断供签名**：后续 run 冻结段任一拍 `g_ldb_diag`=0x244 即断供，不必全量判读；与 0x214（双 IDLE 真闲）区分 = bit6 vs bit4。
- v11（bsub 3499 挂起）：18 组/302bit + G.5 增补 2 组/26bit（`g_smc0_ldb_residue` 账目快照 + `g_queen26_27_raw`）。~~R-RES 既已算术实锤，`g_smc0_ldb_residue` 改作**修复验证用**~~**【2026-11-03 二勘】此句作废**——R-RES 实锤已撤回（§35），v11 探针/修复需求改单见 §35.5；修复①（四链 crd_o 冻结清除）②（stb 槽3 加固）③（dly_queen 下溢守卫+err 拆分）按原样随建。
- 复捕沿用每脉冲导出法（`_ila_capture_e5.tcl` + `LLAMA2_ILA_PACE=20`），对齐见 §33.3；挂死 stage 序号逐跑漂移，勿预设 count。

---

## §35 附录 H 落地：字段二次勘误 + 供需双侧实测 ⇒ 判别式三转——程序层脱罪，缺陷锁定 q27 AR 序列生成（2026-11-03）

### 35.0 结论速览

1. **接受 H.1 字段真值**（§34.2 判读二次勘误）：b3 = line_byte_cnt 低 8 位（{b4[0],b3}=0x00F ⇒ 16B/行），行数在 **b2 = ur_wr_line_cnt**。需求/指令 = 16 × b2 × sum_per_line，且 b0 恒为奇数 ⇒ ur_addr={b1,b0}>>1 恒偶 ⇒ ur_addr[3:0]≡0 ⇒ sum_per_line≡1。mm_down 需求：**stage_0 = 1 条 × 16 行 = 256B；其余 43 个 LDB stage 全同构 4/32/16/16 行 = 64+512+256+256 = 1088B**。
2. **q27 供给计划字段全解（host 侧反推，请 RTL 一句话核对）**：**byte1>>1 = brst**（每 AR 拍数−1），**byte16>>5 = loop−1**（AR 数−1）；计划拍数 (brst+1)×(loop+1) ≡ q26 需求拍数 b2——跨 11 个 decode case × **398 对配对指令 0 例外**（全库 8826 stage 扫描：mm_down 44 stage 指令数逐对全等；不对等仅现于 rotate / lmhead 家族末尾恒多 1 条 q26 无 q27 配对，属另案观察）。**tvgen 程序预算逐字节正确**。
3. **供给侧 ILA 实测**（e5 同 run 自对照，gm_mread 上升沿数 AR、gm_svalid 高拍数交付拍）：健康 stage = **5 AR [4,16,16,16,16] = 68 拍 = 1088B ≡ 需求 ≡ 计划**；挂死 stage_7 = **4 AR [16,16,16,16] = 64 拍 = 1024B**，净缺 4 拍 = 64B = id3 缺的 4 行。逐指令完成时间线逐拍对平（§35.3）。
4. **判别式第三次翻转**：H.2"程序级字节预算错（tvgen/host floor/ceil）"**证伪**——"4 条 q27 封顶 1024B"这一供给假设被健康 stage 的 5 AR/68 拍实测直接否定；§34.2 的"R-RES 实锤"同步撤回（期望 1024 是字段误读、交付 1024 是挂死症状，两个错数相等）。缺陷定位 = **q27 AR 序列生成变形：计划 [4,16,16,16,16] → 执行 [16,16,16,16]**（首槽 4 拍小 AR 丢发；或 brst=3 误读为 15 且 id1 少发一 AR——FIFO 顺序消费下两者数据等价，v11 逐 AR 探针可区分）。
5. **H.4.2 仲裁结果**：3× 全新进程 + 完整 reset_smi + 单跑 mm_down:0 → 挂点 intid **{0x01, 0x27, 0x01} 不恒定** ⇒ H.3 的"residue 跨 stage 携带 + 确定性预算缺口"解释**证伪**；**逐 launch 骰子坐实**（§32"case 相关 RTL 缺陷主成分、骰子只调挂率"在 reset 层级再确认）。err=0 三跑全部复现，与 G.4.2 冻结现场一致 ⇒ **remap/queen 输入段升为本案唯一主线**。
6. **v11 影响**：H.6"若落程序层则 v11 可能完全不需要功能修复"的前提**不成立**——程序层已脱罪，缺陷在 RTL q27 AR 生成路径 ⇒ **v11 需要功能修复**；探针需求改单（§35.5）。

### 35.1 §34.2 勘误（接受 H.1）+ 需求侧落实（H.4.1 交付物）

stage_7 四条 q26 按 H.1 正确解（LE 字节序，ur_addr={b1,b0}>>1，cnt=b2）：

| id | 镜像（前 6 字节） | ur_addr | cnt(b2) | 需求 |
|---|---|---|---|---|
| 0 | `01 00 04 0f 02 80` | 0 | 4 | 64B |
| 1 | `01 20 20 0f 02 80` | 16 | 32 | 512B |
| 2 | `01 80 10 0f 02 80` | 64 | 16 | 256B |
| 3 | `01 a0 10 0f 02 80` | 80 | 16 | 256B |

全 44 LDB stage 供需表（脚本 `_h41_supply_demand.py`，本地）：stage_0 = 256B（单指令 cnt16），stage_1/3/5/…/85 全同构 = 1088B，逐 stage 需求**恒定**。若按"4 条 q27 封顶 1024B"的供给假设，stage_1 累积余额即转负 ⇒ 预测挂 stage_1，与干净初始实跑挂 stage_7（且 stage_1/3/5 ILA 实测健康）**矛盾** ⇒ 该供给假设本身存疑，供给侧必须用 ILA 实测仲裁（§35.3），而非按假设推算——这正是 H.4.1 要求全表的意义。

### 35.2 q27 供给计划字段反推 + 全库验证

mm_down stage_7 的 4 条 q27 中两个变化字节的解读（byte1 = 2×brst，byte16 = 32×(loop−1)）：

| id | byte1 | brst | byte16 | AR 数 | 计划 | q26 需求 |
|---|---|---|---|---|---|---|
| 0 | 0x06 | 3 → 4 拍 | 0x00 | 1 | 4 拍 = 64B | 4 行 = 64B ✓ |
| 1 | 0x1e | 15 → 16 拍 | 0x20 | 2 | 32 拍 = 512B | 32 行 = 512B ✓ |
| 2 | 0x1e | 15 → 16 拍 | 0x00 | 1 | 16 拍 = 256B | 16 行 = 256B ✓ |
| 3 | 0x1e | 15 → 16 拍 | 0x00 | 1 | 16 拍 = 256B | 16 行 = 256B ✓ |

stage 计划 AR 序列 = **[4,16,16,16,16] 共 68 拍 = 1088B**。跨 case 抽验：add_residual / mul_gate / rms_w 全指令 byte1=0x1e、byte16=0xe0 → 8 AR × 16 拍 = 2048B/指令 ✓；rsqrt 尾指令 byte1=0x02 → 2 拍 = 32B ✓（cnt=2）；rotate byte1=0x0e → 8 拍 = 128B ✓（cnt=8）；stage_0 单指令 byte1=0x1e、byte16=0x00 → 1 AR × 16 拍 = 256B ✓（与 p1 窗实测 1 AR × 16 拍一致）。**全库 11 case × 398 对指令逐条核验 (brst+1)×(loop+1) ≡ b2，0 例外。** 待 RTL 一句话确认字段认定（byte1[0]、byte1[7:5]、byte16[4:0] 功能未认定）；byte8=0x10 恒定但**不是**逐指令拍数（否则全部指令同拍数，与 id0=4 拍矛盾），其功能请 RTL 一并补注。

### 35.3 供给侧 ILA 实测（e5 同 run，脚本 `_ila_ar_count.py` + svalid 段计数）

| 窗 | stage | AR 数 | 拍型 | 总拍 | 字节 | 判定 |
|---|---|---|---|---|---|---|
| p1 | stage_0 | 1 | [16] | 16 | 256 | = 需求 ✓ 健康 |
| p2 | stage_1 | **5** | **[4,16,16,16,16]** | **68** | **1088** | = 需求 ✓ 健康 |
| p4 | stage_3 | 5 | [4,16,16,16,16] | 68 | 1088 | = 需求 ✓ 健康 |
| p6 | stage_5 | 5 | [4,16,16,16,16] | 68 | 1088 | = 需求 ✓ 健康 |
| p7 | stage_6 | 0 | — | 0 | — | big-mask 计算批（无 LDB，探针静默属正常） |
| p8 | **stage_7** | **4** | **[16,16,16,16]** | **64** | **1024** | **缺 4 拍 = 64B 挂死** |

AR↔指令配对（健康 p2）：AR1(4 拍)→id0，AR2+AR3→id1，AR4→id2，AR5→id3；完成点 @1078/1280/1432/1584，stage 末 0x214 双 IDLE 收官。挂死 p8 逐拍对账（FIFO 顺序消费）：AR1(16 拍 @1035) → id0 取前 4 拍 +6 拍延迟完成 @1079，余 12 拍入 id1；AR2(@1197) 16 拍全入 id1（28/32）；AR3(@1349) → id1 取 4 拍完成 @1359，余 12 拍入 id2；AR4(@1501) → id2 取 4 拍完成 @1511，余 12 拍入 id3 → **id3 收 12/16 行，差 4 行 = 64B，@1520 起 0x244 永卡**。与健康窗逐拍对齐：缺口恰 = 首槽应有的 4 拍小 AR 从未出现（p8 首 AR @1035 ≈ 健康首 AR @1034 同槽位，引擎在 id0 槽位直接跳发 16 拍 AR）。两 micro-variant（id0 的 AR 整笔丢发 vs brst=3 误读 15 且 id1 少发一 AR）在 FIFO 消费下产生完全相同的 64 拍分布，现有数据不可区分，v11 逐 AR 探针区分。**注**：§30/§32 早已观测"mm_down 挂死窗 = 恰好 4 AR 后死寂"——当时不知计划是 5 AR，今计划侧解码后完全自洽。

### 35.4 H.4.2 确定性测试：骰子坐实

协议（严格按 H.4.2）：全新进程 + init_device 完整 reset_smi + 单跑 mm_down:0，×3，NO_AUTO_RESET=1 保留各现场（e5 旧现场全部价值已提取，主动牺牲）。

| run | hw_intid | err | 挂点 |
|---|---|---|---|
| 1 | 0x01 | 0 | stage_1 |
| 2 | 0x27 | 0 | stage_39 |
| 3 | 0x01 | 0 | stage_1 |

**挂点不恒定 ⇒ H.3"residue 携带 + 确定性缺口 ⇒ 挂点恒定"的可证伪预测失败 ⇒ 该解释证伪；逐 launch 骰子坐实。** 三跑 err=0 与 G.4.2 一致（remap/queen 输入段）。累计 9 次 mm_down 挂点 {1,1,5,7,13,17,19,27,39} 全部落在 4 指令形态 stage（奇数 ≥1）；单指令形态 stage_0 零观测——与"首槽小 AR 变形"家族一致（首槽 vs 小 AR 两变量在现有数据中共变，v11 探针或 §35.5 判别实验区分）。三个冻结现场未进一步利用（err=0 无新信息），下次上板即复位。

### 35.5 v11 对齐（修订 §34.4 探针/修复单）

- **功能修复需要**：缺陷 = q27 AR 序列生成（首槽小 AR 丢发 / brst 段误消费），位于 remap/queen 输入段（err=0 主线 + G.3 q27 末笔信用断链汇合）。H.6 的程序层出口已关闭。
- **探针改单**：①**逐 AR 发射记录**（queen27 输出 / remap 输入两侧：instr id + brst + 发射时刻 + 丢弃原因）——本案最高优先，可直接区分两 micro-variant 并定位丢发点；②`g_queen26_27_raw`（G.5 已增补）保留；③`g_smc0_ldb_residue` 降权保留（次级假说证伪用，非修复验证用）；④修复①②③按原样随建。
- **可选判别实验（零 RTL 成本，tvgen 一次性变体）**：把 stage 内 id0↔id1 顺序对调（UR 地址各自显式、FIFO 消费语义不变），AR 序列变 [16,16,16,4,16] 小 AR 移到流中——若挂死消失 ⇒ "首槽位"支实锤；若仍挂 ⇒ "小 AR"支实锤。供 RTL 定夺，不动主线程序。
- mm_qkvo_m16 健康 stage 的 AR 数可用同一方法（mread 沿 + svalid 段）从既有捕获回读补验——若其健康供给 > 4 AR 而挂死窗恰 4 AR，则全族同构再证。

---

## §36 v11（1103 bit）落地：部分生效——reduce_mean 治愈；残余签名 = 完成中断已发 / DONE 未置位（2026-11-03 晚）

### 36.1 交付、烧录与探针确认

- 交付 `u280_8G_8smc_1103/`：bit md5 **ff906530** / ltx md5 **b11a1ebb**（MD5SUM 双端一致）；按 SOP 烧录（disable_fatal_err → USB-JTAG **PROGRAM_OK** → hot_reset → chmod 666）；烧后哨兵 **GOOD 位精确 ×2**（可用配置）。
- **§35.5 探针改单已落实**（ltx 单核 143 pin 全清单核对）：`dbg_smi_q27_issue`（q27 AR 发射记录）、`u_iq_26/27 g_credit_queen` 五件套 ×2（`r_err_inorder` / `r_err_underflow` / `r_err_invalid_issue` / `r_executing_inst_cnt` / `r_inst_cnt_cycle`）、SMC0 `dbg_ldbaxi_ar` / `dbg_ldb_pop` / `dbg_ldb_residue`、SMC1-7 四链 `dbg_err_crd_*_ovf` ×28、`dbg_done_bitmap_27_24`、`dbg_smi_rdi_done_disp_27_26` / `_92_25_24` 等——完成派发/信用/AR 发射三层全覆盖。

### 36.2 挂组回归（每 run 全新进程 + 完整 reset_smi）

| case | 结果 | INT | 读法 |
|---|---|---|---|
| mm_down run1 | FAIL 超时 | 0x000d0e01 | intr=1 err=0 hw=0x0e **sw=0x0d** |
| mm_down run2 | FAIL 超时 | 0x00090a01 | hw=0x0a **sw=0x09** |
| mm_down run3 | FAIL 超时 | 0x00232401 | hw=0x24 **sw=0x23** |
| prefill_rotate_half | FAIL 超时 | 0x00111201 | hw=0x12 **sw=0x11**（IQ_EN=0x3000000，24/25 队列族） |
| **reduce_mean_lcs_fpga_decode** | **PASS 193.5ms** | — | **挂组 −1，四烧以来首次治愈** |
| prefill_matmul_nt_w4f16_qkvo_m16 | FAIL 超时 | 0x00c8c901 | hw=0xc9 **sw=0xc8** |

### 36.3 残余签名定读：完成中断已发、DONE 未置位

- **5/5 挂精确同形**：`INT[0]=intr=1`、`[1]=err=0`、**hw_intid = sw_intid + 1**（无例外）；挂点仍漂移（mm_down sw=13/9/35，复捕 run sw=0x17）——骰子还在。
- u280.py 语义（[u280.py:1167-1192](llama2_demo/u280.py#L1167-L1192)）：wait 循环只认 **CSR_DONE[0]**；`sw_intid` = runner 在 `_ack_interrupt` 写回的"已消费完成 id"镜像；`hw_intid` = 硬件"已派发完成 id"。
- **解读：硬件比软件多派发了一笔完成——当前 launch 的完成中断已在 INT 寄存器挂起（intr=1 未消费），但 DONE[0] 从未置位** → runner 10s ≈ 5 万次轮询全是 DONE=0 → 超时。与 1102 的 intr=0 零推进（引擎楔死在中途，§35 的 4 AR 断供）本质不同：**v11 把数据通路修通了（stage 真的完成了），断的是完成派发的末梢——DONE 锁存丢失**。
- ⚠【§36.4 修订】上述"stage 真完成 / DONE 锁存丢失"读法已被 ILA 推翻：**stage 实质未完成**（末笔指令断供、双 queue 不退休、done_bitmap 恒 0）；intr=1 的正解 = **q27 queen 自判 invalid issue 后上报的异常中断**，非完成派发。DONE 不置位是结果不是病灶。详见 §36.4.2。
- **队列族无关**：rotate 挂点落在 24/25 族 stage 且同签名 → 缺陷在完成派发**公共段**（rdi_done_disp / done_bitmap / CSR DONE 锁存），非 26/27 专有通路。
- reduce_mean 治愈 + 其余三 case 同签名残留：修复对"断供"类有效，残病收敛为单一形态——**完成到达而 DONE 丢失**。
- 与 §35 的衔接：v11 修复（疑含 q27 AR 生成/信用守卫）把"数据断供→零推进"压成了"完成到达→DONE 丢失"；两者是否同一信用归还链的上下游表现，等 §36.4 ILA（done_bitmap / rdi_done_disp / q27_issue / credit_queen 五件套都在窗内）定夺。

### 36.4 v11 ILA 复捕定案：首笔发射被 queen 自判 invalid 吞掉——§35 丢发根因未愈，由隐性变显性

**捕获现场**（干净单实例，三连发事故清场后重跑）：`_ila_run_v11.sh` 单实例守卫版 + `_ila_capture_v11.tcl`（upload 容错）+ `_slv1_ila_repro2.py` mm_down PACE=20，每脉冲导出共 34 窗；**挂死 launch = 34（LDB stage 33），探针 FAIL INT=0x00212201（hw=0x22/sw=0x21）——同签名第 7 次，首个干净仪表化现场**。窗深 4096（40.96µs @100MHz），trigger=rdi_start 上升沿，pos=1024。基线：**p32=健康 LDB launch**（launch 32），**p33=静默 compute launch**（全平），**p34=挂死窗**。

#### 36.4.1 挂窗 vs 健康窗逐层对照

| 层 | 健康窗 p32 | 挂死窗 p34 |
|---|---|---|
| q27_issue 首笔 | 0x3003c（**bit16=1**）@1031 | **0x20001（bit16=0）@1031** |
| q27_issue 后 4 笔 | 0x300fd/fe/ff/f0（@1032-1034+@1124） | 0x300f1/f2/f3 @1032-1034 + **0x300f4 @1216**（发射记录层 5 笔齐） |
| q27 `r_err_invalid_issue` | 恒 0 | **@1031（首笔发射同拍）起恒 1** |
| 其余 err（inorder/undfl ×2 queue、q26 inviss）+ SMC1-7 ovf ×28 | 全 0 | **全 0** |
| RECV 数据段（SMC0 ldb_diag 0846 段） | **5 段 [5,17,17,17,17] 采样 = 4+16×4 = 68 拍** | **仅 4 段**（关闭于 @1087/@1214/@1367/@1534）；首段为 16 拍形态 |
| 逐指令完成 wiggle（0906/0816） | id0..id3 齐 | id0 **@1079** / id1 @1359 / id2 @1526，**id3 无** |
| 8 站 ldb_diag 末态 | 全归 idle 系 | **全 8 站 0244（RECV_DATA 断供签名，同 §34）** |
| q27 / q26 `r_executing_inst_cnt` | 退休归 0（@1717 / @1722） | **各卡 1**（@1663 / @1655 起冻结至窗末） |
| `done_bitmap_27_24` | 0→8 @1719 →0 @1724 | **恒 0** |
| lsu26/27_state | 归 0 | 恒 1（忙） |
| iq_outst_26_27 | 归 0 | 冻 5 |
| crd_iq_27_26 | 归 000 | 冻 0x103 |
| ldb_residue | 归平 | **归平 00210 @1540（已发 4 笔全部收完，无挂账）** |
| rdi_done_disp（stage 首脉冲） | 1→2→0 @1032-1034 | 1→2→0 @1032-1034（同健康窗，派发入口无病） |

挂窗 0846 段总采样 65（flicker 分裂 [11,5,17,11,5,11,5]）vs 健康 73；末 2400 采样全静默（冻结到窗末，无迟到动作）。

#### 36.4.2 定读

1. **§35 的"首槽 4 拍小 AR 丢发"在 v11 上原样存在，但由隐性丢发变为 queen 自检显性判 invalid**：挂窗首笔 issue 记录 0x20001 的 **bit16=0**（健康窗 5 笔全 bit16=1），同拍 `r_err_invalid_issue` 拉起并 sticky 至窗末。即 queen 在发射时刻自己就知道这笔 invalid——记录、置错、然后**吞掉不重试**。后续 4 笔（f1..f4）正常发出，一一对应 4 个 RECV 段。
2. **净效果与 1102 逐拍同形**：4 AR × 16 拍 = 64 拍断供形态——id0 的完成 wiggle @1079 落在**第一个 16 拍段内**（id0 吃别人 AR 的前 4 拍，而非健康窗的 4 拍专段专供），id0(4)+id1(32)+id2(16) 后 id3 只到 12 拍、缺 4 拍 = 64B = 4 行 → 全 8 站 0244。与 §35.3 stage_7 的算术完全一致。
3. **§36.3"stage 真完成、DONE 锁存丢失"读法推翻**（已挂修订签）：stage 实质未完成（末笔断供、双 queue exec_cnt 各卡 1、done_bitmap 恒 0、lsu 恒忙）。intr=1 正解 = **queen 判 invalid issue 后上报的异常中断**；hw_intid = 当前 launch 序号（= sw 镜像 +1）；DONE 不置位是 stage 未完成的**结果**，不是病灶。CSR_INT[1] err 恒 0 → err 位走的是另一条（更老的 AXI 错）路径，queen err 不汇聚到它。
4. **v11 真实收益**：reduce_mean_lcs_fpga_decode PASS（193.5ms，四烧以来挂组首愈）——其挂死变体（信用守卫类）已被根治；残留 4 case 全部是**首笔 invalid 变体**，队列族无关（rotate 落 24/25 族同签名 → 判 invalid 的逻辑在公共发射段）。
5. **骰子仍在**：挂点跨 run 漂移（mm_down sw=0x0d/0x09/0x23/0x21）→ invalid 判定的触发依赖某种逐 launch 变化的状态，不是静态指令内容（同一份 IQ 重跑换挂点）。

#### 36.4.3 给 RTL 的定点问题

1. `dbg_smi_q27_issue` 位段定义：bit16 = valid/accepted？bit17 语义？低 8b（健康 0x3c,0xfd..0xf0 vs 挂 0x01,0xf1..0xf4）= slot / inst 指针？
2. **queen 判 invalid issue 的具体条件**——为何 4 拍小 AR（brst=3）首笔被判 invalid：与 §32 附录 E 的 dly_queen ≤4 闸门（E.3 配对丢失点位）是否同一处？**判 invalid 后为何不 retry / 不恢复，而是吞掉**（q26 侧因此永久断供）？
3. err_inviss → CSR_INT[0] intr 的 wiring 确认；hw_intid 在异常路径上填的是什么（当前 launch 序号？）；为何 CSR_INT[1] err 位不随 queen err 置位？
4. 若 invalid 根因是"首笔发射时 slot/credit 状态未就绪"，该状态为何逐 launch 漂移——上一个 LDB stage 的哪笔归还/释放没到位？挂窗 crd_iq 冻结值 0x103 是否含泄漏信息？

#### 36.4.4 现场资产

- 服务器 `/home/zwz/ila_nb_20261103_v11/`：v11down_p1..p34.csv + .ila 全留档（p32 健康 / p33 compute 静默 / p34 挂死已拉本地）。
- 编排：`_ila_run_v11.sh`（**单实例守卫版**，pgrep 拒绝并发——三连发事故后新增）、`_ila_capture_v11.tcl`（upload 容错，Xicom 50-38/50-41 跳过续抓）、分析器 `_v11_hang_analyze.py`（探针转移表）。

---

## §37 附录 J 落地 + host J.5 判别实验：IQ 窗 write-only 发现——host 读回路线判死，C1/C2 判别移交 v12 写口探针（2026-11-04）

### 37.0 结论速览

1. **附录 J 四问全答整合**（§37.1）：挂窗首笔 0x20001 = queen 如实发射了一条**内容全零的指令**（brst/strb/bit0 全 0，仅重编号活着）；三段（queen/iic/引擎）脱罪，病灶收敛到 **stage 重填下载通路——首条指令 16B 全零落地**；C1（SGDMA 首批 chunk 腐蚀）/C2（重填握手竞速）两候选待 v12 探针一锤定音。crd 冻结 0x103 账面完美闭合，**泄漏假说正式安葬**。
2. **host J.5（doorbell 前首批 16B readback）在 slv1 上不可行**：板上实测 IQ 窗（SLV1_BASE+0x1000..0x5000）**write-only**——写能落（rsqrt 双 PASS 功能闭环证明），**读恒零**（win-RAM 直接写读测试 + 跑后窗扫描双重实证）。读回"全零"不携带任何落地信息（§37.2）。
3. **run1 的"ZERO-LANDING C1 实锤"正式撤回**：读回全零系 write-only 假象，非选择性落零；期间诊断的"IQ 窗 wedge"亦不存在（HBM/CSR 金丝雀均活 + 功能 PASS）。板子全程健康；一次 JTAG 重烧系基于假象的多余动作（无害）。
4. **C1/C2 判别的唯一观测窗口 = v12 同捆写口探针 g_iq27_wri**（抓到 `wri_data=0` 写入 = C1 实锤；5 笔全非零但首笔晚于 start_new = C2 实锤）。**建议发出 v12 构建号令**（F1 内容闸 / F2 幻影 done 禁 / F3 响应解串台 / F4 名额不漏 + 3 组探针 + 保留 v11b 全 143 口）。
5. 给 RTL 的补充知会：J.5 的前提（host 可读 IQ 窗）在 slv1 不成立。若设计意图本应可读，则 dispatcher 的 R 通道未接线是另一个待修项；若本就是 write-only 设计，J.5 类 host 校验永久移交 ILA 探针（v12 写口组已覆盖）。

### 37.1 附录 J 四问与 §36.4.3 的对答整合

- **Q1 位段**（`dbg_smi_q27_issue[17:0]`，smi_top 镜像定义）：[17]=FSM 发射闸 `iq_inst_vld[27]`；[16]=`iq_inst[27][0]` 指令 payload bit0（有效位）；[15:12]/[11:8]=first/last strb；[7:4]=brst（拍数−1）；[3:0]=**queen 重编号 id**（`r_inst_cnt_cycle` 发射时现值，非 slot 指针）。健康窗首笔 0x3003c（bit16=1, brst=3, id=12）；挂窗首笔 0x20001 = **控制段全零条目**（bit0/brst/strb 全 0），id=1。挂窗 id 序列 1,1,2,3,4 中的双 1 = invalid 拍不耗 id（`if(bit0) cycle+1` 按设计工作 ✓ 与窗内观测一致）；健康窗 id c,d,e,f,0 系跨 stage mod-16 缠绕。
- **Q2 invalid 判据与不重试**：判据 = v11 修复⑤粘滞 `if(!w_mem_data_tmp[0])`，落在 4 个发射分支（dly_queen:267/319/350/392）——与 E.3 ≤4 outstanding 闸门同 if 同拍**两个独立子句**：闸门管"何时发"，自检看"发了什么"；闸门从未误判（挂窗 outstanding 仅 1）。不重试 = 结构无重放路径（发射即弹出 rd_cnt+1、占号 exec_cnt+1、条目不可再得）+ 零内容来自上游、重试无意义。**副作用**：invalid 拍占的 outstanding 名额永不退休（`if(w_crd_inst_done)` 减计数等引擎完成，引擎以 cru[0] 为闸全站跳写、永无完成）→ exec_cnt 恒漏 1 —— 即我挂窗"双 queue 各卡 1"的正解。v12 F4 修。
- **Q3 err→intr wiring**：queen err → `ir_err`（smi_top:451，五路 OR）→ `u_ctrl_regs.ir_err_in`（:436）→ 边沿检测 `ir_err_evt`（ctrl_regs:129）→ 中断事件入队（携带**当前 intid** = 当前 launch 序号）→ CSR_INT[0] intr=1。hw_intid=sw+1 正解：**异常中断按当前 launch 挂号，sw 不认领完成**。CSR_INT[1] err 位 = `int_err_r` = **中断队列溢出位**（int_q_full，:131），与 queen err 无 wiring——§34.3"err=0 排除 queen 乱序"的推理链在此断点无效（err-sunk 已解沉至 CSR 0x028 五路逐位）。
- **Q4 crd 冻结 0x103 = 无泄漏**：解码 {crd_ldbaxi=id=4, crd_ldb=id=2} = 两条信用链各自最后一笔返回的完成 id 的**总线保持值**（包间空闲保持末包，§30 已立：保持≠重触发）。账面完美闭合：q27 发 5 拍（1 invalid+4 valid）→ 引擎 4 AR → 完成 id 1,2,3,4 依序全归（inorder 干净因计数起点≡1=重编号起点）；q26 完成 id 0,1,2 依序归、id3 因断供 4 行永不完→各卡 1。**泄漏假说死**。漂移源 = 下载通路的逐 launch 时序（J.2/J.3），与信用归还无关。

### 37.2 J.5 实验全记录与 write-only 发现（教训存档）

- **探针** `_slv1_rb16_probe.py`：doorbell 前整窗读回（64×64B 粒度，板上历史安全先例）vs **字节级 last-write-wins 期望图**（mock 实测 87/89 stage 存在 stage 内同址重写——队列追加语义下读回镜像只剩末写，逐 run 比会海量误报）；附起飞前 + 检出时双金丝雀"通道自证"。本地逻辑干测全过（合并与 `_slv1_plan_dryrun.flush_merge` 逐字节一致）。
- **run1**（捕获挂死后的旧板）：stage 0 报 ZERO-LANDING——stage 0 全程序一笔 34B run（0x10e4..0x1105）15 个非零字节读回全零，50ms 复读仍零 → 初判 C1 实锤，doorbell 阻断。
- **复核第一次反转**：未用偏移 0x1f00 金丝雀写读往返**同样全零**（pwrite 回报成功）→ 改判"IQ 窗全局 wedge"；但 HBM 往返 OK + CSR 读 OK（0x080=0x42200）→"wedge 仅限 IQ 窗"。
- **JTAG 重烧 v11（PROGRAM_OK）后起飞前金丝雀仍失败** → wedge 假说动摇（全新 fabric 不应带病）。
- **决定性实验**（`_slv1_poison_test.py`，全新烧录板上）：rsqrt run1/run2 **双 PASS**（got=want=0.710449 位精确，DONE=1，HBM 输出 af39×8 正确）——**IQ 下载真实落地并被引擎正确执行**；同板同窗读回：跑后 win@0x1000 全零 + win-RAM 直接写 16B 读回全零（"读不回 (FIFO/写only)"）→ **IQ 窗 write-only 板上实锤**。
- **终判**：slv1（20261030+ SGDMA bit）IQ 窗无 host 读路径（写能落/读恒零；CSR 子窗与 HBM 读正常）。run1 "ZERO-LANDING"系 write-only 假象，**撤回**；全程无 wedge，板子健康；重烧多余但无害。旧板（run1 时）是否真有捕获挂死残留 wedge 已不可考且无实际影响。
- **历史回响与教训**：11-01 `_slv1_iq_window_scan.py` 自带预警注释"若 IQ 窗本就 write-only（读回全 0），本预筛无结论，走 ILA"——当时已疑、未入档，今日重踩。**教训：负观测事实（"X 不可观测"）必须作为一等记忆入档**——它会 silently 使未来的实验设计失效。另：本次起飞前金丝雀恰好尽职——没有它 run2 会再报一次假 ZERO-LANDING，C1 错判将被钉死。**任何 readback 校验类设计，先用"已知健康功能行为"标定读路径，再信负读数。**

### 37.3 C1/C2 判别现状与 v12 构建号令建议

- host 侧零构建判别路线**全部关闭**（J.5 死）；C1/C2 一锤定音的唯一窗口 = v12 同捆三组探针（`g_iq27_wri` 写口 {wri_vld, wri_addr[3:0], wri_data[12:0], wrd_vld, wrd_data[11:0]} + `g_iq27_refill` 握手全相 + `g_iq27_fetch` 取指序列，<40bit）。
- **建议发出 v12 构建号令**：F1（内容闸：written 位图放行，不用 valid 位——稀疏 NOP 零槽不误杀，C2 类杀）/ F2（幻影 done 禁：`w_prog_done += r_wr_inst_cnt[iqsid_new] != 0`）/ F3（响应解串台：`rdi_data_valid` 按 `rdi_iqsid_new` 一路选一，废四路 OR）/ F4（invalid 拍不占 outstanding）+ 3 组探针 + 保留 v11b 全 143 口。
- v12 到手后 host 验收照旧 SOP：烧（disable_fatal_err → pgm → hot_reset → chmod）→ 哨兵 → 挂组回归（mm_down×3/rotate/qkvo/reduce_mean）→ 若仍挂：ILA 每脉冲导出复捕（mm_down PACE=20），写口探针当场判 C1/C2。
- 当前板态：全新 v11 烧录 + rsqrt 双 PASS 健康态，单资源空闲。留档：`_slv1_rb16_probe.py`（假阳性案例 + 可复用的 last-write-wins 期望图逻辑）、`rb16_evidence_46516.log`、裁决脚本 `_slv1_poison_test.py`。

---

## §38 v12(1104) 验收：新签名确定性挂 + ILA 直捕 —— SGDMA 下载通路整段丢失实锤（C1 终判）

### 38.0 结论速览

1. **v12 交付基础验收全过**：烧录 PROGRAM_OK（SOP 全步）+ 哨兵 rsqrt 位精确 ×2 + reduce_mean 保持治愈（188.1ms，v11 修复未回退）。
2. **挂组回归分裂为两类签名**：
   - **mm_down ×3 + qkvo_m16 = 新确定性签名 `0x00020200`**（intr=0 / err=0 / hw==sw==2 / DONE=0，IQ_EN=compute 掩码）——首个 compute stage 零推进，**3/3 同点，骰子消失**；
   - **rotate = 旧 invalid-issue 签名 `0x00212201`**（intr=1 / hw=sw+1），F1-F4 未改变其表现。
3. **ILA 每脉冲导出复捕**（mm_down PACE=20）：第 4 脉冲即挂（挂点 launch 3 = 首个 compute stage，与回归同点——**v12 的确定性挂对 pacing 免疫**，与 v11 同法捕到 34 窗才挂的漂移性形成对照）。挂窗 p3 = **q27 指令通路 30µs 全静默**：refill/fetch/写口/issue 零翻转，queen_mem_cnt 冻结在上 stage 终值 0x186={6,6}（+0），写口位图恒 0x300000（F1 的 written 位**从未置位**）。
4. **C1 终判，且从"首 chunk 腐蚀"升级为"整段丢失"**：compute stage 的 q27 程序段**一笔都未落到 queen**——host 已发（doorbell 已响、rdi_start 已触发为证），板上写口零活动。F1 内容闸按设计工作：位图不置 → 重填不放行 → 干净停摆（无异常中断、无完成派发、outstanding 恒 0）——**新签名 0x00020200 的微观正解**。F4 同样按设计可见（双队列 exec_cnt 恒 0，v11"各卡 1"的漏象消失）。
5. **双签名同根**：mm_down/qkvo = **写丢失**变体（无写 strobe → 位图不置 → F1 停摆，intr=0）；rotate = **写零**变体（strobe 在、内容零 → F1 按设计内容盲放行 → queen invalid-issue 照发，intr=1）。两者同一病灶 = **SGDMA 下载写通路**（与 BAD-A 丢段同族）。修复靶心唯一：下载写通路本身；queen/iic/引擎三段第 N 次脱罪。
6. **v13 建议**：修 SGDMA 写通路（重点大 burst 边界——compute stage 1545 beats 是全 case 最大下载，3/3 锁定最大 burst = 静态易感性 × 动态触发的教科书形态）+ 保留 F1-F4 与三组探针 + **加窗口 RAM 内容读回探针**（彻底排除唯一的残余反假说"F1 位图实现吞写"，见 §38.4）。

### 38.1 交付与烧录哨兵

- 交付：`/home/zwz/u280_8G_8smc_1104/aiacc_u280_8smc_100mhz_debug.bit`（71,647,978 B，md5 `eb89dd9287825b809ac88da957d13dd9`）+ 同名 `.ltx`（784,303 B，md5 `353f6b0764accc614da4dc5a84603438`）。纯 bit+探针交付，无附带文档。
- ltx 探针普查：新增四组全部在板——`dbg_smi_iq27_wri[22:0]`（写口）、`dbg_iq_refill[70:0]`（重填握手）、`dbg_iic_fetch[26:0]`（取指）、`dbg_queen_mem_cnt[11:0]`（queen 计数，附录 J 清单外的第四组）；v11b 143 口保留。q26 侧仍无写口/取指探针（视野仅限 q27，q26 靠 queen 五件套+outst 旁证）。
- 烧录 SOP 全步（disable_fatal_err → pgm_1104_usb.tcl PROGRAM_OK → hot_reset → chmod 666）。哨兵：rsqrt ×2 位精确 PASS。
- 注意：`_ila_run_v12.sh` 内探针日志名硬编码为 `_v11_cap_probe.log`（v11 模板残留），v12 捕获已覆盖同名文件——服务器上该日志内容属 v12 run，勿混淆。

### 38.2 挂组回归（v12 板，每 case 独立子进程 + 全程 reset_smi，NO_AUTO_RESET=1）

| case | 结果 | INT | 解读 |
|---|---|---|---|
| decode_matmul_nt_w4f16_down:0 ×3 | **FAIL ×3** | `0x00020200`（intr=0 err=0 hw=2 sw=2）DONE=0 IQ_EN=compute 掩码 | 首个 compute stage 零推进，3/3 逐位同点 |
| prefill_matmul_nt_w4f16_qkvo_m16:0 | **FAIL** | `0x00020200` 同上 | 同签名（多队列 compute stage 同病） |
| prefill_rotate_half:0 | **FAIL** | `0x00212201`（intr=1 hw=0x22 sw=0x21）IQ_EN=`0xc000000` | 旧 invalid-issue 签名依旧（写零变体） |
| reduce_mean_lcs_fpga_decode:0 | **PASS** | 188.1ms | v11 治愈保持 |

签名判读：`0x00020200` = 无异常中断、无完成派发、当前 launch（intid 2）永不完——干净停摆；与 v11 的 `0x00212201`（queen invalid-issue 异常中断）是同一 download 病灶经 F1 改造后的两种临床表现。

### 38.3 ILA 复捕：三窗对比（每脉冲导出法）

- 参数：trigger=`dbg_smi_rdi_start` 上升沿，DATA_DEPTH 4096 @100MHz（窗 40.96µs），trigger pos 1024；探针 `LLAMA2_ILA_PACE=20` 跑 mm_down:0；pulse0 UPLOAD_ERR 跳过，实得 p1/p2/p3 三窗。pulse4 无触发（板已挂）→ 3min 超时收尾。
- 进程序列：launch 0/1（cfg+LDB）→ p1；launch 2（LDB，掩码 `0xc000000`）→ p2；**launch 3（首个 compute stage，掩码 `0x20000074fffffc0ff09ec3ff`）→ p3 = 挂窗**，INT 终态 `0x00020200`。
- 探针列定位（v12 csv 150 列，名字驱动）：7=rdi_start，78=outst_26_27，82=done_bitmap_27_24，103=q27_issue[17:0]，104=crd_iq，105-109=q27 queen 五件套，110-114=q26 五件套，115-117=ldb_axi/pop/residue，**146=iq27_wri[22:0]，147=iq_refill[70:0]，148=iic_fetch[26:0]，149=queen_mem_cnt[11:0]**。

| 探针 | p1 健康（1 条指令） | p2 健康（LDB，5 条） | **p3 挂窗（compute）** |
|---|---|---|---|
| rdi_start | @1024 脉冲 | @1024 脉冲 | @1024 脉冲（**发射请求已发出**） |
| iq27_wri[22:0] | 0x302000 → @1242 清为 0x300000 | 0x308000 → @1725 清为 0x300000 | **0x300000 平线，零翻转** |
| iq_refill[70:0] | @1026 起 6 次翻转 → 收 `7ffffff8…` | @1026 起 8 次翻转 → 收 `7ffffff8…` | **恒 `7ffffff8…`（= 空闲终值）** |
| iic_fetch[26:0] | @1027 起 5 次翻转 | @1027 起 9 次翻转 | **0x0082040 平线（= p2 末值保持）** |
| queen_mem_cnt[11:0] | 0x000→0x041（{1,1}） | 0x041→0x186（{6,6}，+5 与发射数一致） | **0x186 冻结（+0）** |
| q27_issue[17:0] | @1031 发射 300f0 | @1031 起 4 拍发射（30031…300f4，bit17 闸+bit16 有效位正常） | **恒 0x100f5（= p2 末拍保持），零发射** |
| q27 rd_cnt / exec_cnt | 0→1 / 0→1→0 | 1→6 / 0→4→…→0 | **6 冻结 / 恒 0** |
| q26 rd_cnt / exec_cnt | 0→1 / 0→1→0 | 1→5 / 0→4→…→0 | **5 冻结 / 恒 0** |
| outst_26_27 | 0→5→…→0 | 0→f→…→0 | **恒 0** |
| done_bitmap_27_24 | @1236 脉冲 8 | @1719 脉冲 8 | **恒 0** |
| queen err ×6（inorder/undfl/invalid ×q26/q27） | 恒 0 | 恒 0 | **恒 0**（停摆无异常） |
| crd_iq | 收 0x000 | 收 0x543 | **0x144 平线** |
| ldb_axi/pop/residue | —（LDB 闲） | 正常活动 | 0x0bcb6 / 0x046d / 0x00210（账平，闲） |

- 健康窗节律（p1/p2 共有）：**窗开时写口位图已置位**（p1=0x302000、p2=0x308000——host beats 在 doorbell 前已落地，F1 位图先行）→ rdi_start @1024 → @1026 起 refill 握手 → iic 取指 → mem_cnt 逐条 +1 → @1031 首发（bit17 闸 + bit16 有效）→ ~200-700 拍内完成（crd 归、exec 归零、done_bitmap 打拍）→ 位图于 stage 尾清除（rdi_done clears ✓ F1 规范动作）。
- **p3 与上窗无缝衔接却全程静止**：所有保持值恰好 = p2 终值——这个 stage 在 q27/q26 上**从未开始**。

### 38.4 判读：C1 终判与残余反假说

- **微观正解**：host launch 流程完整走到 doorbell（rdi_start 脉冲为证），但该 stage 的 q27/q26 程序段**一笔写 strobe 都未到达 queen 写口**（位图零置位、mem_cnt +0）。beats 消失在 H2C→SGDMA→queen 窗口的写通路上。**= C1（SGDMA 写通路丢失），整段级**。
- **F1/F4 设计验证通过**：F1 把 v11 的"零内容落地→invalid-issue→占号泄漏"乱局改造成"零落地→位图不放行→干净停摆"（intr=0、err=0、outst 恒 0、无双队列卡 1）——v12 的两类挂死签名差异由此解释，诊断价值已兑现（挂死从"骰子+异常中断"变成"确定性+无中断"，ILA 一抓一个准）。
- **双变体同根**：写丢失（无 strobe，F1 停摆）与写零（strobe 带零内容，F1 内容盲放行→invalid-issue）是同一下载通路的两种损坏形态。rotate 在 v12 上保持旧签名 = 写零变体依旧活着；mm_down/qkvo 在 v12 上转新签名 = 写丢失变体被 F1 显形。**修复靶心因此唯一：SGDMA 写通路**。
- **静态易感性**：3/3 锁定全 case 最大下载段（compute stage 1545 beats）——burst 越大、边界越多、丢失概率越高；与 BAD-A（丢段）/BAD-C（边界双写）同族的 burst 边界病。
- **残余反假说**（唯一）：F1 位图实现 bug——beats 其实落地但位图未记录。压低理由：① 同 run 内 stage1/stage2 的位图置位（0x302000/0x308000 窗开即带）与 stage 尾清除完全正常，位图逻辑两度工作、第三次独败需要时序相关缺陷，而位图置位是纯写 strobe 反应；② v11 同 case 34 launch 连过证明这些 stage 的程序内容与 queen 通路健康；③ 与 v11 已实锤的零内容落地（queen invalid 自检 @1031 即亮）一脉相承。**彻底排除法**：v13 加窗口 RAM 内容读回探针（直接看落地字节），或临时撤 F1 保探针重构（若病照旧 = 与 F1 无关）。
- **v13 构建建议**：① 修 SGDMA 写通路（重点审查大 burst 边界/首 chunk 对齐/跨段衔接——BAD-A/BAD-C 的同一管区）；② 保留 F1-F4（诊断价值已验证，且是正确性防线）；③ 保留三组+queen_mem_cnt 探针与 v11b 143 口；④ 加窗口 RAM 内容探针；⑤ rotate 的写零变体随写通路修复应同愈，验收时双签名同查。

### 38.5 资产与板态

- 资产（服务器 `/home/zwz/`）：`v12down_p1.csv` / `v12down_p2.csv` / **`v12down_p3.csv`（挂窗）**；`_ila_run_v12.sh` / `_ila_capture_v12.tcl`（1104 ltx）；`_ila_v12down.log`；`_v11_cap_probe.log`（注意：内容为 v12 run，见 §38.1 警示）；烧录 `pgm_1104_usb.tcl` / `_pgm_1104.log`。
- 当前板态：v12(1104) 在板，mm_down 首个 compute stage 挂死**现场保留中**（NO_AUTO_RESET；双队列 exec_cnt=0、outst=0、queen_mem_cnt=0x186、INT=0x00020200）。下次任何板上操作前需 reset_smi 或重烧。
- 回归原始日志：本地会话任务输出（mm_down×3 / qkvo / rotate / reduce_mean 五行结论已誊入 §38.2 表）。

---

## §39 v12 追加：掩码勘误 · 实验①②判读 · 病灶再定位（2026-11-04）

### 39.0 结论速览

1. **§38 核心判词勘误**：挂死的 stage 2（首个 compute stage）掩码 `0xf09ec3ff` bits[27:24]=0x0——**q24/q25/q26/q27（STB/STBAXI/LDB/LDBAXI）整组禁用**；其下载流（实测 1110 笔）与 q26/q27 槽 `[0x10e4,0x1106)` **零重叠（0 笔 0 字节）**。ILA p3 的 q27 全静默 = **设计使然**（冻结值恰 = p2 终点 wr=6,rd=6），§38.4"q27/q26 程序段整段丢失 = C1 实锤"的判词**作废**——探针当时盯着一条本就不该有流量的队列。
2. **"整段丢失"遭第二重否定**：p3 的存量计算探针显示 stage 2 **下载实质送达且计算已启动**（q68-70 inst_vld 0→0x7、rdi_done 0→0x7；fp16mul/addtree/shiftup/shiftdn/uvr_wdata/fpadd/ur_rdata/bank7_ena 短脉冲；bank3_addra 满扫 0x00-0x1f），随后**冻结**。病灶 = stage 2 使能的计算侧队列（~40 条，除 68-70 外 v12 全盲）中的某处断流：**部分下载丢失致数据流死锁（H-A）** vs **v12 F1-F5 族在计算队列上的逻辑回归（H-B）**——确定性 5/5 + pacing 免疫两者皆符合，v12 探针切不开。
3. **RTL 附录 L 前提更正**：host 侧不存在 24,720B 单 DMA——stage 2 实为 **1110 笔 ≤64B pwrite / 共 8864B / 落窗内 [0,662) / 零 4KB 跨界**（`_kexp_split3.log` 逐笔记账）。1545 beat ≈ 1110 笔的 WSTRB 展开（非 1545 个满载 beat）；附录 L.3"跨 6 个 4KB 边界 / 7 子 burst 描述符链"的几何前提不成立。若 XDMA 描述符层仍可疑，真实形态 = 1110 个微型描述符（每笔一个），可疑点在描述符**数量/索引/对齐**而非边界切分。
4. **实验①（stage 2 下载拆两个半尺寸批，2ms 间隔）**：挂点**纹丝不动**（`INT=0x00020200, CSR_0x028=0`，与对照 run 逐字一致）→ 按 RTL 判读框架 = **地址/内容相关，非尺寸/边界触发**——与"大 burst 描述符链"互斥，与部分丢失/内容腐蚀/逻辑回归相容。
5. **实验②（rotate 每 stage 下载源打印）**：挂死 stage（本跑 stage 12，骰子）的 q26 源 30 笔×14B + q27 源 9 笔×20B **全部 0x01 头、字段规整、非零**；板上同 stage q27 invalid-issue（`CSR_0x028=0x8`）。源清白 ⇒ 板上见到的零指令 = **传输/落盘环节造零 ⇒ rotate 写零变体 = C1（传输侧）实锤**，host/tvgen/case 层脱罪。
6. **v13 判别器背书**：⑥ GIF 口探针 + ⑦ 下载完整性对账 = 切开 H-A/H-B 的一刀；追加建议：计算队列 queen err 解沉（OR 归并到 CSR 0x028 空闲位）+ 计算队列 inst_vld/rd_cnt 状态探针。rotate 写零随 ⑥⑦ 定位同查（两处病灶可能同根于下载通路，但 mm_down 侧须先证明"丢了什么"）。

### 39.1 §38 勘误详表（三组独立证据互锁）

| 证据 | 内容 | 来源 |
|---|---|---|
| 掩码解码 | stage 2 IQ_EN word0=`0xf09ec3ff`：bits[27:24]=0x0 → q24-27 全禁；q26(bit26)=0、q27(bit27)=0 | 挂死现场 FAIL 行原文（回归×3、qkvo、kexp×3 六处一致） |
| 下载流实测 | stage 2 共 1110 笔 pwrite、8864B、地址域 [0x1000,0x1296)；与 q26 槽 [0x10e4,0x10f2)/q27 槽 [0x10f2,0x1106) 重叠 run **0 笔 / 0 字节**；跨 4KB 边界 run 0 | `_kexp_split3.log` 逐笔 wr 记账分析 |
| ILA p3 复核 | q27：mem_cnt 恒 0x186（=p2 终点 {6,6}）、refill 恒空闲终值、req_served/rdi_done 零行、issue 恒 p2 末拍、outst 恒 0、done_bitmap 恒 0；wri_vld 在**健康窗 p1/p2 内同样零命中**（写先于 doorbell 完成，§38 对此的"位图平线"表述一并作废——0x300000 只是末笔显示器，非 F1 内部位图） | `v12down_p3.csv` vs p1/p2 逐探针对比 |

**附带澄清**：stage 0/1 均为纯 LDB stage（mask `0xc000000`）：stage 0 = 34B = 1×q26+1×q27（p1：wr/rd 0→1 ✓）；stage 1 = 136B = 4×q26+4×q27（p2：q26 wr/rd 1→5、q27 wr/rd 1→6 ✓，commit 数与流记账吻合）。pulse↔stage 映射 = p1↔stage0、p2↔stage1、p3↔stage2（挂），与 probe log 三行 LAUNCH 一一对应。

**§38 存废清单**：38.2 回归表/现象学全存；38.3 p1/p2 健康节律全存、p3 数据行全存（判读列作废）；38.4"F1/F4 设计验证"**存**（rotate 写零仍走 F4 invalid 拦截，CSR 0x028 bit3 为证）；"微观正解/静态易感性/残余反假说唯一"**作废或改写**（见 39.6）；38.5 资产存。

### 39.2 p3 计算探针实录：下载实质送达，计算启动后冻结

p3（挂窗，@1024=rdi_start）post-trigger 扫描，对照 p2（健康 LDB 窗）：

| 探针 | p2（LDB 窗） | p3（compute 挂窗） |
|---|---|---|
| fp16mul_d0/s0/s4567 | 平 0 | **动**（uniq 2/2/6，s0 现 0xd800… 操作数） |
| addtree8to1_d / cru_addtree | 平 0 | **动**（0x7fc00000；cru 0→0x47） |
| cru_fp16mul | 平 0 | **动**（0→0x41） |
| bank3_dina / bank3_addra | 平 0 | **动**（addra 满扫 0x00-0x1f） |
| shiftdn_s / shiftup_d | 平 0 | **动**（uniq 6/6） |
| uvr_wdata0 / fpadd_d / bank7_ena / ur_rdata_1 | 平 0 | **动** |
| cru_vin0/vin1/vout0 | 平 0 | **动**（0→0x11 后停） |
| iq68-70：en / inst_vld / rdi_done | 平 0 | **0x7 / 0→0x7 / 0→0x7（refill 完成）** |
| ldb_ur_wdata | **动**（LDB 加载 ✓） | 平（LDB 禁用 ✓ 设计） |
| stb_awvalid/awaddr/wdata | 平 | 平（STB 禁用 ✓ 设计） |
| err_ldb/ldbaxi/stbaxi/ir_err | 0 | 0 |
| axi_addr_clr | 动 | 平 |

**判读**：驱动计算链的队列指令**已落地并开始执行**（若整段丢失，此窗应全平）——§38"整段丢失"判词第二重否定。冻结形态 = 短促活动后停摆、credit 计数（cru_vin/vout=0x11）滞留、err 全 0、无中断——**数据流断供式死锁**：或消费方等不到某条丢失指令的数据（H-A），或某计算队列自身逻辑卡死（H-B）。STB/LDB 的平线均为掩码禁用，**不再作为证据引用**。

### 39.3 RTL 附录 L 前提更正：没有 24,720B 那条 DMA

- host 下载架构（u280.py `_slv1_flush_iq`）：每 stage 的 IQ 影像 = 一串 `os.pwrite(/dev/xdma0_h2c_0, SLV1_BASE+off, ≤64B)`（A.4 合并上限 64B，防 BAD-C）。**全链路无大块 DMA**。
- stage 2 实测（`_kexp_split3.log`）：1110 笔，总 8864B（zero_bytes=6187），地址域 [0x1000,0x1296) = 窗内 [0,662) 单 plane 全槽图；**零笔跨 4KB 边界**；1110/1110 笔 pwrite 返回值 == 请求长度（内核/XDMA 层全部"成功"）。
- 附录 L 的"整段 1545-beat burst"换算：1545 ≈ 1110 笔按 WSTRB 展开后的 GIF/AXI beat 数（平均每笔 ~1.4 beat）；按 1545×16B=24,720B 反推"单条 24,720B DMA 跨 6 个 4KB 边界 = 7 子 burst"的**几何前提不成立**。
- 若 XDMA/描述符层仍列嫌疑（附录 L 的最简物理解释），正确形态 = **每 stage 千余笔微型 H2C 传输、每笔独立描述符**：可疑点 = 描述符数量级/索引回写/状态回读竞态，而非长 burst 边界切分。实验①（39.4）进一步压缩了"尺寸/边界"空间。
- 附录 L 其余全部照收：wrapper 通读结论、beat 坐标指纹方法论、两个 host 实验设计、v13 输入 ⑥⑦。

### 39.4 实验①判读（stage 2 下载拆半）

- 设计（`_slv1_kexp.py`, MODE=split）：hook `_slv1_flush_iq`，stage 2 的 1110 笔 run 按字节中点切成 671+439 两批（前半 4436B / 后半 4428B），批间 sleep 2.0ms，其余 stage 原样；挂死读 CSR 0x028；NO_AUTO_RESET 保现场。
- 三跑实录：
  - run1（`_kexp_split.log`，TARGET 误配 3）：骰子中 **stage 1（LDB）写零**：`INT=0x00010201 hw=2 sw=1 intr=1`，`CSR_0x028=0x8`（q27 invalid-issue）——**mm_down 上写零变体仍活的旁证**（与 rotate 同族，LDB stage 专属）；
  - run2（`_kexp_split2.log`，未拆半对照）：stage 2 正挂 `INT=0x00020200, CSR=0`；
  - run3（`_kexp_split3.log`，拆半+2ms）：stage 2 正挂 `INT=0x00020200, CSR=0`，与 run2 逐字一致。
- **判读（RTL 框架）**：挂点对尺寸/时序扰动**纹丝不动 → 地址/内容相关**。与"大 burst 描述符链"互斥（拆半必改描述符布局而挂点不动）；与 H-A（丢的是特定内容/地址段）/H-B（逻辑回归与时序无关）相容。
- 附带判读 run1：写零变体在 mm_down 的 LDB stage 上以骰子形态存活——v12 的 F1-F5 没有也不可能修复它（F1 内容盲），它等 ⑥⑦ 定位下载通路后同愈。

### 39.5 实验②判读（rotate 下载源打印）——C1 写零变体实锤

- 设计（MODE=srcdump）：每 stage flush 前打印 run 总数/字节/零字节 + q26/q27 ×4 plane 槽字节全 hex；case = prefill_rotate_half:0。
- 实录（`_kexp_srcdump.log`）：stage 周期 = 66 笔/1136B（LDB）+ 22 笔/190B + 3 笔/64B 三拍循环；本跑挂于 **stage 12**（骰子——v12 回归跑挂 stage 33，签名族相同）：`INT=0x000c0d01 hw=0xd sw=0xc intr=1`，`CSR_0x028=0x8`（q27 invalid-issue）。
- 挂 stage 12 源数据：q26 30 笔×14B（hex `0100080f02003800040000000002` 起，首字段 0x00-0x1d 递增）+ q27 9 笔×20B（hex `010e9009…0002` 等）——**byte0 全 0x01（valid）、字段规整、零字节占比正常（~53% 为协议 padding）**。
- **判读**：源清白 ⇒ 板上 q27 queen 自检撞见的零指令是**传输/落盘环节造出来的** ⇒ rotate 写零变体 = **C1（传输侧造零）实锤**，host 源/tvgen/case 层正式脱罪。骰子性（挂 stage 逐跑漂移）与"逐 launch 掷骰"模型（§26/§35 H.4.2）一致。

### 39.6 病灶再定位与 v13 判别器

- **mm_down/qkvo 新签名（确定性 `0x00020200`，5/5，pacing 免疫）**：病灶 = stage 2 使能计算侧队列中的断流。使能集：word0 q0-9,14,15,17-20,23,28-31；word1 q32-35,42-63；word2 q66,68,69,70,93——**v12 探针仅覆盖 68-70（健康完成）**，其余全盲；计算 queen err 全沉（附录 I.2）。
  - H-A（部分下载丢失）：1110 笔中若干 run/beat 黑洞 → 受害队列空转或消费方等数据 → 数据流死锁。支撑：实验①排尺寸/边界； rotate 侧已实锤传输会造零——"丢"与"造零"同管区。
  - H-B（v12 F1-F5 族逻辑回归/既有计算队列缺陷被新时序显形）：确定性+pacing 免疫最贴合；F1 的 range-gate/请求保持若在某计算队列上误挡，外显同为"干净停摆"。
- **判别器（v13）**：⑥ GIF 口探针（gif_valid&write&addr[13:0]&wstrb+首 32b+beat 计数）三刀切——beat 不到 GIF = host/XDMA/互联；到 GIF 地址/wstrb 错 = wrapper/DW；到 GIF 正常未 commit = dispatcher。⑦ 下载完整性对账（per-sid beat 计数 + doorbell 时刻对账 + err 中断）= **H-A/H-B 一刀切**：账平 = 没丢 = H-B；账亏 = 丢哪笔哪队列直接点名。
- **追加建议**：⑧ 计算队列 queen err 解沉（OR 归并进 CSR 0x028 空闲 bit——I.2 的 89 条盲队列至少给一路聚合异常）；⑨ 计算队列轻量状态探针（inst_vld/rd_cnt，仿 68-70 组）；⑩ rotate 写零随 ⑥⑦ 定位同查，验收时双签名同测。
- **§38.4 残余反假说条款更新**：「F1 位图实现 bug 是唯一残余」作废；现残余 = H-A/H-B 双假说，待 ⑥⑦ 裁决。「修复靶心唯一 = SGDMA 写通路」降级为**候选靶心之一**（rotate 侧证据仍指向下载通路；mm_down 侧证据已不允许唯一指认）。

### 39.7 资产与板态

- 新资产（服务器 `/home/zwz/`）：`_slv1_kexp.py`（split/srcdump 双模式 hook）；`_kexp_split.log`（run1 骰子）/`_kexp_split2.log`（对照）/`_kexp_split3.log`（拆半正主，含 1110 行 wr 记账）；`_kexp_srcdump.log`（13 stage 全源 hex）。本地镜像：`_slv1_kexp.py`（仓库根）。
- 板态：v12(1104) 在板，rotate stage 12 写零挂死**现场保留中**（NO_AUTO_RESET；INT=0x000c0d01，CSR_0x028=0x8）。下次板上操作前需 reset_smi。
- 待 RTL 定夺：v13 是否纳入 ⑥⑦⑧⑨；mm_down 侧 H-A/H-B 判别后修复靶心再收敛。

---

## §40 附录 M 应答：描述符表 dump · rotate 掩码表 · host 可见性边界（2026-11-04）

### 40.0 速览

1. **host 侧描述符表已交付**：`_kexp_stage2_desc_table.txt`（双端镜像）——mm_down stage 2 全部 1110 笔 pwrite 逐条列 `seq / dst_axi / off / len / align16 / partial_tail / md5(src)`；dst_axi = 0x2_0000_0000+off，src 以 md5-8 指认内容（host 缓冲区 DMA 总线地址在驱动内核态，用户态不可见，见 40.3）。
2. **几何五要点**：① len ∈ [6,22]B，6/7/8B 占 85%（944/1110）；② **0/1110 笔 16B 对齐满 beat**——稀疏 wstrb 是该 case 下载流的全程常态（健康 stage 0/1 同形），非 stage 2 独有；③ 43 个重复地址 + 10 次回跳 = **队列推港（push-port）语义**（同槽偏移多次 push 即 FIFO 追加），健康 stage 1 同形（@0x10e4×4）——属交付形态常态，不作病灶特征；④ **A.4 合并模拟 1110→1110 零可并**（无一相邻笔）——传输数不可约，"合并减笔"实验判死；⑤ 内核侧零异常：1110/1110 pwrite 返回值==请求长度，dmesg 无 xdma 错误（丢失对内核完全静默，与"跳项/src 错指"无声腐败相容）。
3. **rotate 掩码表（v13 ⑨ 输入）**：prefill_rotate_half 共 192 stage，掩码周期 3——LDB `[0xc000000,0,0,0]`(ids 26,27；134 beats) → compute `[0x132000,0x80001d80,0x70,0]`(ids 13,16,17,20,39,40,42,43,44,63,68,69,70；37 beats) → STB `[0x3000000,0,0,0]`(ids 24,25；8 beats)。本跑挂死 stage 12 ≡ 0 (mod 3) = **LDB，IQ_EN=[0xc000000,0,0,0]**（与 FAIL 行一致）；v12 回归挂点 stage 33 同为 LDB——rotate 两次挂点均在 q26/q27 使能 stage，写零变体的靶队列确认无疑。
4. **host 可见性边界**：xdma 驱动（98304B 内核模块）无 debugfs、无描述符 dump 参数（params 仅 `desc_blen_max=268435455 / h2c_timeout=10s / c2h_timeout=10s / interrupt_mode=0 / poll_mode=0`）。真实描述符环的 src/dst/count 只能驱动插桩（非零构建）或 **v13 ⑦ 双账从板侧反推**——⑦ 的 per-sid beat+commit 对账恰好补的就是 host 看不见的这一段。
5. **对 M.2 三岔的 host 侧供证**：岔 2（账平但 wr_cnt 短 = dispatcher 装配缺）的"乱序到达"成分可预先压低——单 fd 顺序 pwrite，H2C 提交序=发表序，乱序只能发生在驱动/引擎内部；"稀疏 wstrb 违反 SPEC L394"成分则获几何确认（全程无对齐满 beat，1110 笔数量级为全 case 之最）。岔 1/岔 3 待 ⑥⑦ 裁决。
6. **dnode28 同步悬项**：我侧无 dnode28 通路（本端与服务器 ssh config、/etc/hosts 皆无此名）——报告当前双端 md5=`9ed3fe5a2c1fda3ebb6b728b25c8ce45`（本地 + zwzbupt-1021:/home/zwz/），到 dnode28 的一程需 fhj/用户中继。

### 40.1 描述符表统计细节

```
len histogram: 6B×493  7B×224  8B×227  10B×69  12B×25  13B×4  16B×2  18B×1  22B×65
off%16:        0×235 2×81 4×166 5×3 6×94 8×124 10×114 11×41 12×127 13×18 14×89 15×18
(off+len)%16:  0×76 2×55 4×156 5×65 6×284 8×86 10×22 11×3 12×218 13×18 14×61 15×66
16B 对齐满 beat: 0/1110
重复 dst: 43 个（推港语义）；回跳: 10 次（队列交织序）；地址域 [0x1000,0x1296) 单 plane
A.4 相邻合并模拟: 1110→1110（0 可并）→ 传输数不可约
```

### 40.2 rotate 全周期掩码表（store_case 纯 host 推导，与板载 FAIL 行逐项一致）

| stage mod 3 | 角色 | IQ_EN word0-3 | 使能队列 | beats |
|---|---|---|---|---|
| 0 | LDB | `[0xc000000,0,0,0]` | q26,q27 | 134 |
| 1 | compute | `[0x132000,0x80001d80,0x70,0]` | q13,16,17,20,39,40,42,43,44,63,68,69,70 | 37 |
| 2 | STB | `[0x3000000,0,0,0]` | q24,q25 | 8 |

（v13 ⑨ 的计算队列态探针按上表 compute 行使能集布点即可覆盖 rotate 全周期；mm_down stage 2 使能集见 §39.6。）

### 40.3 host 侧可交付与不可交付

- 已交付：1110 项（seq,dst_axi,len,md5）全表 + 几何统计 + rotate 掩码表 + 内核静默事实。
- 不可交付（物理边界）：驱动内核态的真实 SGDMA 描述符环内容（src 总线地址/控制字/环索引）。若 ⑦ 账亏指向"跳项/src 错指"，下一刀 = xdma 驱动插桩（`xdma_xfer` 提交点打印 desc 序号+src+dst+len）——需要内核侧配合，超出 host 零构建范畴。
- 板态：v12 + rotate stage12 写零现场保留中（NO_AUTO_RESET），动板前 reset_smi。

---

## §41 附录 N 应答：per-dst 账 + beat 粒度翻案 + 文件中继（2026-11-04）

### 41.0 速览

1. **N.0/N.1/N.2 全部照收**：§38"零 strobe"无证据资格（wri_vld 健康窗同零命中——§39.1 已录同据，RTL 升格为 v13 ⑥ 触发必须放下载期首拍 + accept 拍存储限定）；⑧ 纯接线收口 → **"写零 LDB 专属性"几乎坐实为可观测性假象**（94 lane 检查本在跑，err 沉 iq_err_sink 未接线）——v13 上线后计算 lane err 若现形，病灶版图将再改一次；⑦b 账放 CSR（q_addr_cnt[93:0] 既有计数器直接引出 24 字只读，零新逻辑，NO_AUTO_RESET 现场可读，BAD-C 式双 commit 以 count>预期显形）——赞同，ILA 净降。
2. **门控①（per-dst push max）按 push 计闭环**：max=81（@0x108c/@0x1094），<128，q_addr_cnt 7bit 回绕假说**按 push 粒度排除**。分布：1-7 次为主，尾 17-81。
3. **⚠ 按 beat 粒度翻案**：同账按"地址相位 beat"聚合（每笔非对齐 push 跨 1-2 beat），**3 条 lane 破 128**：@0x108c=**162**、@0x100e=**132**、@0x1060=**130**（全在 UR-RD/compute 区）。若 q_addr_cnt 按 beat（地址相位）而非按 push（commit）递增，则 7bit 回绕成立 → F1 闸基数失真 → **形式上恰是确定性+pacing 免疫+仅 stage 2（全 case 唯一有 lane 破 128 的 stage）的 H-B 族候选**。stage 0/1 同口径 max ≤4 远低于阈值。请 RTL 查 q_addr_cnt 递增语义定 push/beat 二选一；若 beat 定罪，岔 2 replay 仿真按本表重放应能零板复现，修复随 v13 同建。
4. **文件中继 dnode28**：`_kexp_stage2_desc_table.txt` + `_kexp_split3.log` 均已备好在 zwzbupt-1021:/home/zwz/（本地仓库根亦有镜像）——我侧无 dnode28 通路，**仍需 fhj/用户中继这一程**（报告本体已抵达，同路即可）。
5. stage2 总 beat 账：per-dst 聚合 1517 ≈ RTL 附录 L 的 1545（差 28 = 跨 dst 共享 beat 的口径差），换算自洽。

### 41.1 per-dst 账（门控①全数据）

```
push 粒度:  max=81 (@0x108c,@0x1094)  <128 闭环
            dist: 1×9,2×1,3×7,4×7,5×2,17×4,18×5,20×1,33×2,35×1,36×2,41×1,48×2,64×1,65×4,66×1,81×2
beat 粒度:  @0x108c=162  @0x100e=132  @0x1060=130  (>128 ×3)  其余 ≤82
slot 聚合:  RtoVR28-95=342  compute0-15=302  UR-RD=226  UR-WR=69  SHIFTUP=65  SHIFTDN=48  SMI_DS_T=48  VIN0/1/VOUT0=4/3/3
            RtoVR 8B 桶内 max=66 <128
```

### 41.2 板态与待办

- 板态：v12 + rotate stage12 写零现场保留（NO_AUTO_RESET），动板前 reset_smi。
- 等：RTL 岔 2 replay 仿真结果 + q_addr_cnt 语义裁定 + v13 构建令（预计 1 天内）。

---

## §42 附录 N 照收登记（2026-11-04 深夜）

1. **N.0-N.5 全部照收**：stage2 使能集精确 52 条（v12 盲 49）；§38 观测第二作废理由（wri_vld 触发先天拍不到写拍 → v13 ⑥ 触发=stage 下载首拍+accept 存储限定）；F4 拦截两现场（rotate stage12 / mm_down run1 stage1，CSR=0x8）登记在案；v13 终版架构（账放 CSR：⑦ 0x02C/0x030、⑦b q_addr_cnt 0x040-0x094、⑧ err 位图 0x034-0x060+聚合入 0x028 spare；ILA 净降 253b 增 vs 500-700b 删）；⑨ 53 lane 布点采纳 §40 rotate 掩码表。
2. **per-dst 账终态（N.1 附带检查）**：push 粒度 max=**81**（@0x108c/@0x1094）<128 → **按 N.1 的口径（q_addr_cnt 7bit/queen 128 深，按 push=commit 计）安葬成立**。N.1 揭示 128=queen 深度（指令容量）后，指令数口径即对应度量；§41.0.3 的 beat 变体（162/132/130）仅当 q_addr_cnt 按地址相位拍递增时才相关——RTL 一行语义裁定即可，不影响安葬主结论。slot 聚合：RtoVR 桶 max=66、UR-RD lane 81、compute lane 66，全域安全。
3. **文件中继**：`_kexp_stage2_desc_table.txt` + `_kexp_split3.log` 在 zwzbupt-1021:/home/zwz/ 与本地仓库根双备——报告腿已通（N.5 ✓），请同路中继这两个文件到 dnode28 任意路径（N.3-(a) replay 仿真输入）。
4. **N.4 可观测性保留登记**：写零 LDB 专属性暂按"可观测性假象"持留，v13 ⑧ 上线后 compute lane invalid 若撞 → 全程性传输腐蚀；若仍只 LDB → 造零对 q26/q27 有选择性。两种答案都塑形修复靶心。
5. 板态：v12 + rotate stage12 写零现场保留，动板前 reset_smi。等：N.3-(a) replay 仿真（1 天内）→ 构建令。

---

## §43 replay 仿真全套输入 + 三项新事实 + 一项订正（2026-11-05）

### 43.0 速览

1. **方法学验证 PASS**：纯 host 复演下载 run 流（`store_case` 不碰板 + 同码 `_slv1_stage_plans`）与板上实测（`_kexp_split3.log` 逐 wr 记录）**逐字节一致**（1110 runs / 8864B / len_hist 逐项同）→ qkvo/rotate 描述符表免动板可信，已产出（§43.6 中继清单）。
2. **qkvo_m16 stage2 ≡ mm_down stage2 几何孪生**：IQ拍/runs/bytes/len_hist/push max/beat top3/AXI 总拍**全部数字逐字一致**。两 case 指令内容不同而几何全同 → 实验①"地址/内容相关"再二分：**几何相关、内容无关**。一张 replay 表覆盖两个确定性挂死 case。
3. **rotate LDB 原型**（stage 0）：134 IQ拍→66 runs/1136B，beat max=69 @0x10e4 **<128** → q_addr_cnt beat 回绕对 rotate 家族不适用（与 rotate=写零骰子变体、非确定性冻结的机制分野一致）。
4. **beat 账订正（撤回 §41.0.5 解释）**：1545 = case 文件 **IQ 逻辑拍**数（与 RTL 附录 L "1545 拍"同口径），1517 = **AXI 线上 16B 格拍**数，Δ28 = **两个 IQ 拍共占同一 16B 格**（同格合并）。§41 的"跨 dst 共享 beat"方向说反（共享会让我的数更大而非更小），撤回。三方账平：1545 IQ 逻辑拍 → 1110 笔 pwrite → 1517 AXI 拍。
5. **p3 冻结点定位**：排空级联而非齐停（§43.5）→ 形态偏向 H-A 饥饿族；盲 49 lane 保留项不变，v13 ⑨ 上线即闭。

### 43.1 方法学：host-only 复演 == 板上实测（逐字节）

`_gen_desc_tables.py`（zwzbupt-1021:/home/zwz/ 与本地仓库根）：`store_case` 解析 case 文件（纯 host，不要求 init_device）→ IQBeat→(addr,mask,LE bytes) 按 board_runners.py:135 同式转换 → 同码 `_slv1_stage_plans(beats,64)` 复演 preplan 推送流。对照组 mm_down stage2：

| 口径 | host-only 复演 | 板上实测（_kexp_split3.log） |
|---|---|---|
| runs | 1110 | 1110 |
| 总字节 | 8864 | 8864 |
| len_hist | {6:493,7:224,8:227,10:69,12:25,13:4,16:2,18:1,22:65} | 逐项一致 |

### 43.2 qkvo_m16 stage2 = mm_down stage2 几何孪生（全数字逐字一致）

| 指标 | mm_down stage2 | qkvo_m16 stage2 |
|---|---|---|
| IQ 逻辑拍 | 1545 | 1545 |
| pwrite runs | 1110 | 1110 |
| 总字节（zero_bytes） | 8864（6187） | 8864（6187） |
| len_hist | {6:493,7:224,8:227,10:69,12:25,13:4,16:2,18:1,22:65} | 同 |
| push max | 81 @0x108c | 81 @0x108c |
| beat top3 | 162@0x108c / 132@0x100e / 130@0x1060 | 同 |
| AXI 总拍 | 1517 | 1517 |

两 case 均为确定性挂死（签名 0x00020200，首个 compute stage 零推进）。载荷不同、几何全同、挂点同 → **病灶由流的几何形态触发，与字节内容无关**。对 N.3-(a)：replay mm_down 表即等价覆盖 qkvo，无需双跑。

### 43.3 rotate LDB 原型（stage 0，全部 64 个 LDB stage 同构）

134 IQ拍 → 66 runs / 1136B；len_hist {14:33, 20:32, 34:1}；push max=34 @0x10e4；beat max=69 @0x10e4、64 @0x10f2（**均 <128**）；AXI 总拍 133 ≈ IQ 拍 134（Δ1：14/20B 指令各占独立格，几乎无同格合并）。**beat 回绕假说对 rotate 不适用**——符合 rotate 走写零骰子变体、确定性冻结走 1110 微写几何的机制分野。

### 43.4 beat 账订正

§41.0.5 "1517 vs 1545 差 28 = 跨 dst 共享 beat"——方向说反，撤回。正确口径：**1545 = IQ 逻辑拍**（case 文件 beats 数，RTL 附录 L 同口径）；**1517 = AXI 线上拍**（1110 笔按 16B 格展开，非对齐笔跨 1-2 格）；**Δ28 = 同格合并**（28 对 IQ 拍两两共占一格，AXI 侧只算一拍）。账平：1545 IQ 拍 → 1110 笔 → 1517 AXI 拍，无一拍悬账。

### 43.5 p3 冻结点定位（v12down_p3.csv，trigger=rdi_start@1024，窗口 2048）

各活动探针末次翻转样本号（首翻全在 @1，即触发前已在动）：

| 探针组 | 末次翻转@ | 含义 |
|---|---|---|
| bank3_dina/addra | **1140** | UR bank3 写最先断（触发后仅 ~116 样本） |
| fp16mul_d0/s0 | 1264/1256 | 乘法管线随后枯竭 |
| fp16mul_s4567 / addtree8to1 / shiftdn_s / shiftup_d / uvr_wdata0 | 1358-1373 | |
| cru_fp16mul / cru_addtree / ur_rdata_1 / fpadd_d | 1384-1425 | |
| bank7_ena / cru_vin0/vin1/vout0 | 1565-1580 | |
| **iq68-70 inst_vld / rdi_done** | **1714/1712** | 指令发射/完成最后停 |

**形态判定：跨度 574 样本的排空级联**——写侧先断（1140），消费侧靠存量继续工作 ~570 样本才陆续枯竭，指令发射/完成最后停（1712-1714，末条指令完成态而非悬挂态）。这是**上游断供→下游逐级排空**的形态（H-A 族），不像闸保持齐冻（齐冻应各探针末翻转扎堆同拍、被闸 lane inst_vld 挂高不落）。限定：68-70 仅是 52 lane 的 3 条，真正被断供/被闸的 lane 可能在盲 49 条里——v13 ⑨ 的 53 lane ×{inst_vld, f1_gate_hold, rdi_done} 上线后此题即闭。

### 43.6 dnode28 中继清单（更新为 4 文件，均在 zwzbupt-1021:/home/zwz/）

1. `_kexp_stage2_desc_table.txt`（mm_down stage2，1110 项，板上实测）
2. `_kexp_split3.log`（逐 wr 行，板上实测）
3. `_qkvo_stage2_desc_table.txt`（host-only，几何同 1，replay 可只跑 1）
4. `_rotate_ldb_desc_table.txt`（rotate stage0 LDB 原型，66 项）

我侧无 dnode28 通路，仍需 fhj/用户中继。板态：v12 + rotate stage12 写零现场保留（NO_AUTO_RESET），动板前 reset_smi。等：N.3-(a) replay 仿真 + q_addr_cnt 语义裁定 + v13 构建令。
