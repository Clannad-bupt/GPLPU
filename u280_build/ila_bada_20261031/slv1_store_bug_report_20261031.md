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
