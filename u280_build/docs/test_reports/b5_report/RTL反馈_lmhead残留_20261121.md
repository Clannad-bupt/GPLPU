# RTL 反馈：lmhead 累加残留缺陷（out = dot + 残留，round ≡1-7 mod 128，残留至 5e36 劫持 argmax）

> **【11-22 重大更新，见 §8】**：残留已从板上消失（x=0 → 0 非零列）、真 x 下板 lmhead 恢复位级正确（argmax=29892 全对、线性 4.77e-5）。**但结构性缺陷（≡1-7 mod 128 轮的读取型残留）推定仍在设计内**——今天垃圾槽内容恰好为 0。§6 修复请求与判据不变。
>
> **【11-22 晚定案，见 §8.7-8.9】**：完整状态机闭环——**写入方 = decode reduce_mean_square 单 case（4 发即 328 列）**，冲刷方 = pf_mm_qkvo_m16（2 tile ~15s，可重复），垃圾源 = 引擎内部（全 8GB host 可见 HBM 无源）。运行侧工作台方案（每 lmhead 前冲刷，`LLAMA2_LMHEAD_FLUSH=1`）已实现，e2e 验证结果见 §8.10。RTL 定位入口：对比 reduce_mean 与 pf_mm 两 case 对引擎内 SRAM 的写足迹。

- 板位：bit#8（`u280_f2fix_b8/`，bit md5 bef6bcbf6b9ddbfb1c9c26000f2cf7d8），e2e 生产接线计时现场。
- 发现路径：F2 N-rows 生产接线 e2e ×2（5.2min/token）时 prefill 首 token 两次运行不同（24742 'pueblo' vs 395 '$'），顺藤摸瓜。
- 铁律：全部判别 ×2 轮以上，逐字节判定；跨进程 3 个独立进程互证。
- 脚本（/home/zwz/）：`_pf_lmhead_probe.py` / `_pf_ref_check.py` / `_pf_scramble_diag.py` / `_pf_stale_slot.py` / `_pf_accum_probe.py` / `_pf_storm_probe.py`；数据 `/tmp/pf_probe_a.npz`、`/tmp/pf_accum.npz`、`/tmp/pf_storm.npz`。

## §1 摘要（一句话）

**lmhead case 的输出 = 正确点积 + 未清累加残留**：好列（31573/32000）与 host f32 参考 |diff|≤1e-3 逐位一致（真首 token 29892 ',' 的 11.1347 板上正确在场）；但 round ≡ 1-7 (mod 128) 的约 380-427 列携带残留（至 **5.082005e+36**），残留稳定跨 launch/进程/matmul 风暴，但历史上随板态漂移过一次（e2e run1 的 24742）——**argmax 被残留劫持，prefill/decode 全部 final token 不可信**。与 F2 无关（F2-free 进程原样复现），至少 11-16（bit#2/3 时代 f1_timing 271 翻转）即存在。

## §2 判别实验链（全部 ×2+，逐字节）

| # | 实验 | 结果 | 排除/坐实 |
|---|---|---|---|
| 1 | e2e ×2（同代码同 prompt 'Hello'） | run1 prefill → 24742 / run2 → 395；decode token 两轮全 395 | prefill 不确定，病灶在 lmhead（prefill 仅 host+lmhead） |
| 2 | 进程内四路：真链路 prefill×2 + 直调 lmhead ×3（同输入 h1） | hidden md5 34e52df6ef0e 两轮相同；5 份 logits **字节级全同** | host 侧与板内确定性；无"读回不稳定" |
| 3 | host f32 参考（h1 @ lm_head.T） | **31573/32000 列 |diff|<1e-3**；真首 token=29892（','，11.1348）；lg1[29892]=11.1347 正确在场 | 计算主体正确，病灶为局部污染 |
| 4 | out 区 0xA5/0x5A 预填再跑 | 坏槽**不**保留预填（0/4000 槽未写）；两次输出 == lg1 全 32000 列 | **排除 STB 漏写**；launch 确实写坏槽 |
| 5 | x=0 跑 lmhead（dot≡0） | **380 列非零** = 纯残留；max 5.082005e+36 @ col 395（r=6,k=1,nl=3）；round 集 {1-7, 129-135, 257-263, 385-391} | **残留 = 读取型常数**（非计算所得：f16×f16 点积理论上限 ~1.8e13，5e36 不可能算出） |
| 6 | 可加性：out(h1) − out(0) vs ref | 好列 max err **0.0010**（f32 舍入级） | **out = dot + 残留** 定律坐实（好列） |
| 7 | 线性：out(2·h1) − out(0) vs 2·ref | 好列成立；坏列 err 至 20.6 | 坏列的 dot 分量本身也有损（≈2×(6 的误差)） |
| 8 | x=0 复跑（其间插过 x≠0 两跑） | 与首次 **字节级相同** | 残留区**只读**：lmhead 自身计算不回写残留 |
| 9 | matmul 风暴（qkvo 旧形+F2 形 + down 旧形）后再 x=0 | 残留 == 基线字节级（380 列、5.082005e+36 不变） | **排除前驱 matmul 污染**；残留区非 matmul 写 |
| 10 | 跨进程（3 个独立进程）x=0 / lg1 | 全部字节级相同 | 当前残留态为不动点 |

## §3 残留的指纹结构

- **round 位置**：{1-7, 129-135, 257-263, 385-391} —— 全部 **≡ 1-7 (mod 128)**，四簇周期精确 128。500 轮中第 5 簇（513-519）越界截断。
- **列位置**：x=0 下 k(n%64//8) 分布 **[32, 140, 32, 32, 32, 32, 32, 48]** —— SMC1 显著重灾（140 列），其余 SMC 各 ~32 列（≈每坏 round 4 列）。
- **值结构**：同一 (k,nl) 在四个 128 簇的值**逐位相同**（如 col 395/8587/16779/24971 全 = 5.082005e+36）——周期性签名。
- 与参考差>1e-3 的全集 427 列：在 380 巨值列之外另有 ~44 散布列（温和误差，至 ~10），round 散布全轮（1,12,18,26,41,43,49,56,79,95,116,119,122,138,144,156,171,172,182,198,201,207,229,246,253,267,269,322,330,345,366,370,407,409,419,423,426,433,441,445,449,457,459,469,483）。
- **128 = 2^7**：若 case 内 per-round 清零/播种逻辑的 round 计数器位宽 7 bit（[6:0]），回卷周期正好 128 —— 与"每 128 轮边界后的第 1-7 轮不清"完全吻合。请 RTL/交付侧沿此计数器追：**累加链播种/清零未覆盖 ≡1-7 (mod 128) 的轮**。

## §4 run1 漂移（24742）的解释与不可复现性

- 残留区为只读不动点（§2 #8/#9/#10）→ run1 时残留必处于**另一个历史态**（本会话前最后一次 lmhead 系活动远在 11-16 及更早；run1 是其后首次 lmhead launch）。run1 的 lmhead 写入新残留态后，run2+ 全部收敛到当前不动点（395 = 残留并列首位 artifact：5.08e36 在 col 395/8587/24971/16779 四列并列，np.argmax 取首 idx=395）。
- '395 ($)' 不是模型预测——真首 token 是 **29892 (',')**（host 参考在场、板好列 dot 也在场）。**11-16 f1_timing 的 271 ('at') 同族**（同日另一跑 29892 正确 = 残留尚小的窗口）。11-12 v16 时代 e2e×2 per-step md5 全同（ALL PASS）与"残留当时为稳定小值未劫持 argmax"相容。
- 置信度：run1 机制（旧残留态）为**推断**（不可回放）；其余结论全部板上 ×2+ 可复现。

## §5 影响面

| 项 | 影响 |
|---|---|
| prefill / decode 的 final token（argmax） | **全部不可信**（残留 5e36 > 任何真 logit，劫持必胜） |
| lmhead 板上算子本身 | 98.7% 列正确；累加残留是 case/RTL 侧缺陷，host 无法清（残留区非 HBM 可写路径） |
| F2 / matmul_w4 族 | **无关**（F2-free 进程原样复现；matmul 风暴前后不变） |
| e2e 计时 | 无影响（计时不含 argmax 正确性） |
| host 兜底 | 已加 `LLAMA2_LMHEAD_HOST=1` 开关（llama2_hybrid._final_token 走 host f32，~0.1s/token），待 RTL 修复后撤 |

## §6 请求（RTL/交付侧）

1. 定位 lmhead case 的 per-round 累加器清零/播种逻辑：为什么 ≡1-7 (mod 128) 的轮不清（建议先查 round 计数器位宽 [6:0] / 128 回卷）。
2. 坏列的 dot 分量在残留之外还有 ~10 量级损失（§2 #7），同源或次生一并看。
3. 修复判据建议（板级，全部 ×2）：x=0 跑 lmhead → **32000/32000 列 |out|<1e-6**；x=真 hidden → 与 host f32 参考 32000/32000 |diff|<1e-3；跨进程 ×3 字节级一致；再跑 matmul 风暴后复测 x=0 仍全零。
4. 复现入口：`env LLAMA2_IQ_BATCH=1 LLAMA2_TB_SETTLE=1e-4 python3 /home/zwz/_pf_accum_probe.py`（x=0 残留直接可见，W 上传 1.3s，全程 ~3min）。

## §7 附带：F2 N-rows 生产接线 e2e 计时（本缺陷的发现现场）

- 生产接线：`MatmulW4Runner._run_nrows`（LLAMA2_F2_NROWS=1 启用，A8/A8D 形态原样进生产流：LOOP=8 + BANK_STRIDE=512 + ACC_MODE=1 + 镜像 PITCH 步进 + 去重推送 compute 只在 stage_2 推 + keep-mask 生命周期管理 + run 末态复原）。
- 单 case 对拍：**28/28 PASS 字节级**（7 proj × layer 0/31 × 2 轮，新旧形式同进程交替），6.0-6.3×/case。
- e2e ×2：**309.4s / 310.2s = 5.2 min/token**（vs 31.1min 基线 **6.0×**），层耗时 9.07s/9.09s 均值复现，decode matmul 全走 F2 N-rows。
- e2e token 序列（395/395）为 lmhead 残留 artifact，不代表模型输出；`LLAMA2_LMHEAD_HOST=1` 后即恢复真实序列。

## §8 （2026-11-22）残留指纹精化、残留消失、板 lmhead 恢复正确

新脚本（两机同步，/home/zwz/llama2_demo/）：`_lmhead_src_probe.py`（残留源定位，md5 3d0dbb90）、`_lmhead_ok_probe.py`（恢复正确性判别，md5 f9945b75）、`_lmhead_e2e_check.py`（全板 e2e 对拍，md5 f18b4935）。数据：`/tmp/lmh_src.npz`、`/tmp/lmh_ok.npz`、`/tmp/lmh_e2e.npz`；日志 `/tmp/lmh_ok_r1/r2.log`、`/tmp/lmh_e2e_r1/r2.log`。

### 8.1 残留指纹精化（11-21 /tmp/pf_accum.npz 离线重分析）

- 坏 round = 28 个 = {1-7, 129-135, 257-263, 385-391}，四簇每轮命中列数**逐字节相同**：**[64, 7, 5, 4, 7, 5, 3]**（round≡1→64 列、≡2→7、≡3→5、≡4→4、≡5→7、≡6→5、≡7→3）。
- **round ≡ 1 (mod 128)**：全部 64 列携带**小 G**（|G| 0.8-2.2），按 nl 周期 8、跨 k 同值；这些列 dot 完好（dmg ~1e-4）= 纯加性。
- **round ≡ 2-7 (mod 128)**：几乎全部 k=1（SMC1）**巨值**（至 5.082005e+36 = 0x7C74B08C，高 16 bit 呈 f16 NaN 位样）；dot 分量损伤至 10.3。
- **G = (round mod 128, k, nl) 的确定函数**，跨四簇完全复现 = 内部 round 计数器 **[6:0] 回卷读表**指纹；8192 列（128 轮）周期完美（285/285 列重现）。
- §3 的"~44 散布温和列"重分类为**良性**：误差 1.2-1.7e-3 ≈ 好列 f32 加树舍尾（1.0e-3），非缺陷（8.3 复测确认：真 x 下仅 46 列 >1e-3、max 1.65e-3、argmax 不受影响）。

### 8.2 残留消失（`_lmhead_src_probe.py`，11-22）

- x=0 → **0/32000 非零列**（11-21 为 380）；进程内两次自等；**与 11-21 输出字节级不同**。
- 全 HBM 4GB（16×256MB c2h 分块）搜 26 个巨值唯一 4B 模式：**0 命中**——host 可见 HBM 已无巨值源内容（若源在引擎内部 SRAM 则本就不可见，两种情况不可区分）。
- W 区 500 轮整段写 0x41 再 x=0：仍 0 非零列（残留与 W 内容无关；upload_weights 本就每进程全量重写 W，亦排除 W 区残留）。
- 11-21 深夜→11-22 判别前的板活动：e2e 计时 R1/R2（各 2 次真 x 板 lmhead launch）+ **prefill standalone 全算子扫描**（rsqrt / mul×5 / rotate / reduce_mean / add×2 / matmul m16×3，各独立进程）。11-21 的 matmul 风暴只打过 decode 形（qkvo 旧形+F2 形+down 旧形），**没打过 prefill 形**——残留态在此期间被清。具体哪一步清的不可回放（板已净）。与 §4 run1 漂移同性质：**残留是易失板态，随 launch 历史变化，两次被观测到改变**。

### 8.3 恢复正确的判别（`_lmhead_ok_probe.py` ×2 独立进程，逐项相同）

- **AXI 表审计（修正）**：`_case_entry` 返回 rebase 前原地址，正确坐标系 = x 流 [0, 0x80000) / W 流 [0x10000000, +500×0x80000)。实测 LDB 读 16000 条 = x 流 8000（16 tile × 500 轮，每 tile 500 条）+ W 流 8000（16 条/轮），**越界 0**；好/坏 round 每轮均 16 条；28 个坏 round 的 W tile 序列全为 0..15 正常。**读指令流完全均匀——缺陷不在 LDB 程序侧，在引擎内累加链**。
- x=0 ×2（进程内）：0 非零列。
- **x=h1（11-21 真 prefill hidden）×2**：argmax **29892 (',') = host ref**；**>1e-2 列 = 0**；max|diff| 1.65e-3（舍尾级）；>1e-3 仅 46 列（散布列 = 本输入自然 f32 加树舍尾，与 11-21 温和列家族 0 重叠）；**11-21 的 104 巨值列今日误差 max 仅 5.75e-4（全部 <1e-3，反而优于平均）**；427 坏列中仅 6 列 >1e-3（[95..100]，值 1.3-1.65e-3，舍尾级）——**380 巨值列 + dot 损伤全数归位**。
- x=2h1：>1e-2 列 0，max 3.31e-3（= 2× 舍尾，随幅度线性，769 列 >1e-3 同因）。
- **线性 |o(2h1) − 2·o(h1)| max 4.77e-5**（11-21 同项坏列至 20.6）——累加链完全干净。

### 8.4 全板 e2e：板 decode + 板 lmhead（`_lmhead_e2e_check.py` ×2）

F2 N-rows 生产形态、板 lmhead（不设 LLAMA2_LMHEAD_HOST）、prompt 'Hello'、prefill + 3 decode token，`_final_token` 对拍 patch 逐 token 打印板 vs host f32 ref（同一 hidden、同一 ftz 语义）：

**R1（板初始为净态——上承 8.2/8.3 探针）**：

| launch | max\|diff\| | >1e-2 列 | argmax 板 vs ref | token |
|---|---|---|---|---|
| prefill lmhead | **4.9e-05** | 0 | **29892 = 29892 一致** | **29892 (',') —— 真首 token！** |
| decode 1 | 5.082e+36 | 372 | 395 vs 306 **不一致** | 395 ('$') 被劫持 |
| decode 2 | 5.082e+36 | 380 | 395 vs 306 **不一致** | 395 ('$') 被劫持 |
| decode 3 | 5.082e+36 | 376 | 395 vs 395 一致* | 395 ('$') 被劫持 |

\* ref 也是 395：劫持 token 被喂回后轨迹分叉，板/host 对同一 hidden 仍可比（对拍口径不受影响）。

末态 x=0 探针：**384 非零列 ×2 —— 残留在 e2e 内复生**。decode 每 token 302-313s ≈ 5.1min/token（与 11-21 一致）。

**R2（板初始为 R1 decode 留下的脏态）**：prefill lmhead 首发即**脏读**（5.082e+36、376 列、板 395 vs ref 29892 **不一致**，首 token 即错）→ 3 个 decode token 全劫持 → 末态 x=0 = 396 列 ×2。R1 与 R2 合并证明：

- **写入方 = decode 层内板活动**（F2 N-rows matmul / decode 算子 / host 注意力 KV 写之一或组合——净板进入 e2e，prefill 干净，32 层 decode 后残留全形态复生）；
- **残留态跨进程持久**（R2 读到 R1 decode 留下的脏态）；lmhead launch 本身不冲刷（R2 prefill 首发读脏）；reset_smi + 256MB W 上传不冲刷（R2 启动序列均含）；
- 复生残留与 11-21 不动点**同签名**：巨值列稳定 104、max 5.082005e+36、巨值 4B 模式 25/26 重合；结构定律同构（r≡1 mod 128 → 64 小 G 列/轮、r≡2-7 → k=1 巨值族，launch 间小 G 族 ±4 列抖动 380/388/384/396）；
- **净态是暂态**：今日上午的净板（8.2/8.3）被本 e2e 的 decode 阶段重新写脏——净/脏两态都是易失板态，方向 = decode 写脏、（11-22 日间某活动，疑似 prefill standalone 扫描）冲净。

### 8.5 结论与请求状态

### 8.5 结论与请求状态

- **全链结论**：lmhead 累加残留的垃圾源在**引擎内部**（非 host 可见 HBM，见 8.6）；**写入方 = decode reduce_mean_square 单 case**（8.8）；冲刷方 = pf_mm_qkvo_m16（8.7）；净/脏两态都是易失板态，完整状态机已闭环（8.9）。结构性缺陷（≡1-7 mod 128 轮读取残留并加入累加）**推定一直在设计内**——净板只是垃圾槽内容恰为 0。
- **§6 修复请求与判据全部不变**，并新增第 5 条：垃圾源 = 引擎内部态（累加链/SRAM/bank），写入方 = `reduce_mean_lcs_fpga_decode` —— RTL 侧对比该 case 与 `prefill_matmul_nt_w4f16_qkvo_m16` 对引擎内 SRAM 的写足迹即可锁定共享结构（见 8.9）。
- 运行侧：RTL 修复前有两条等效出路——① `LLAMA2_LMHEAD_HOST=1` host 兜底（~0.1s/token）；② **每 token 冲刷工作台方案（8.9，`LLAMA2_LMHEAD_FLUSH=1`，+15s/token，全板）**。

### 8.6 脏板取证（`_lmhead_dirty_bisect.py`，e2e 后立即，板为脏态）

- **P0 基线**：x=0 → **396 非零列 = 11-21 不动点 380 列的全超集**（交集 380）+ 16 列小 G 族抖动；非字节级同（小 G 族值有抖动，巨值族稳定）。e2e 复生的残留与 11-21 不动点**同一定点内容**。
- **P1 全 4GB HBM 扫**（16×256MB c2h，搜 26 个巨值唯一 4B 模式）：**104 命中全部位于 lmhead out 区 [0x70000220, 0x70018730)**（round 2/6/130-132 的 0x20-0x3C 槽）——这是 x=0 运行时**引擎写出的残留副本**（out 区每次 launch 被引擎重写），**不是源**；4GB 其余部分 0 命中。→ **垃圾源不在低 4GB host 可见 HBM**。
- **P2 零化 out 区命中段**（1 段 100KB）→ x=0 仍 396 列：零化副本无效，源在别处（引擎内部）。
- **P3 prefill add**（64 轮 standalone）→ x=0 仍 396 列：prefill add **非冲刷方**。

### 8.7 冲刷方 sweep 与状态机验证（`_lmhead_flush_sweep.py`）

- **S0**：x=0 → 396 列（脏态确认，承接 8.6）。
- **S1 [4GB,8GB) 补扫**：**0 命中**。脏态下全 8GB host 可见 HBM 已扫尽，唯一巨值命中始终只有 out 区副本（8.6 P1）→ **垃圾源 = 引擎内部态实锤**（SRAM/累加链/bank，host 不可写不可见）。
- **S2 冲刷方 sweep**（候选按引擎周期量排序，**首个候选即命中**）：`prefill_matmul_nt_w4f16_qkvo_m16` 跑 2 tile（~15s，4166 stage/tile）→ x=0 → **0 列**。**冲刷方 = prefill matmul m16 形**——今晨净板之谜解开：11-22 上午 prefill standalone matmul 扫描把 11-21 不动点冲净。
- **S3 decode matmul F2 单独风暴**（3 case × 2 次全 N run ≈ 1900 发 ≈ 3 层发射量）→ x=0 **仍 0 列——decode matmul 单独不写脏**。e2e decode 写脏者另有其人（elementwise 算子 / 组合 / 交错效应，见 8.8）。
- **S4 冲刷可重复**：pf_mm 再冲 → x=0 = 0, 0。
- 净/脏状态机（当前已完整）：`净 --(e2e decode 32 层)--> 脏`；`脏 --(pf_mm_qkvo 2 tile)--> 净`（可重复）；decode matmul 单独、prefill add 单独、lmhead launch、reset_smi、进程切换均不改变态。

### 8.8 写入方 sweep（`_lmhead_writer_sweep.py`，11-22 晚）

净态下逐 decode 算子各跑 4 次后 x=0（首个变脏即停）：

| 候选 | x=0 非零列 | 结论 |
|---|---|---|
| dec_rsqrt | 0 | 非写入方 |
| dec_mul_mul_gate | 0 | 非写入方 |
| dec_mul_rmsnorm_mul_rsqrt | 0 | 非写入方 |
| dec_mul_rmsnorm_mul_weight | 0 | 非写入方 |
| dec_mul_rope_mul_cos | 0 | 非写入方 |
| dec_rotate_half | 0 | 非写入方 |
| **dec_reduce_mean（`reduce_mean_lcs_fpga_decode`）** | **328** | **写入方！** |

- **写入方 = decode reduce_mean_square**（rmsnorm 的 mean-square 算子，decode 每层跑 2 次 × 32 层 = 64 次/token，写脏效率极高——单算子 4 发即 328 列）。
- W2 稳定性：再跑 1 发 → 328 列复现；pf_mm_qkvo_m16 2 tile 冲刷 → 0, 0。**完整循环闭合：`净 --(dec_reduce_mean)--> 脏(328) --(pf_mm_qkvo 2 tile)--> 净`，写/冲均确定性可重复。**
- 328 列（单算子）与 e2e 复生 372-396 列同族（e2e 为 64 次/token 累积 + 小 G 族抖动）。

### 8.9 完整状态机与工作台方案（11-22 晚定案）

**状态机（全参数化）**：

```
净 --(decode reduce_mean_square, 每次 launch)--> 脏    ← e2e decode 32 层必脏
脏 --(prefill_matmul_nt_w4f16_qkvo_m16 2 tile, ~15s)--> 净    ← 可重复
```
其余全部不改态：decode matmul F2 风暴（~1900 发）、lmhead launch、reset_smi、256MB W 上传、prefill add 64 轮、rsqrt/mul×4/rotate/add、进程切换。

**工作台方案（运行侧规避，RTL 修复前可用）**：每次 lmhead launch 前插一次 pf_mm_qkvo_m16 2 tile 冲刷（`LLAMA2_LMHEAD_FLUSH=1`，`_lmhead_e2e_check.py` 已实现）。布局核查：pf_mm 只写 A [0,2MB) / B 0x10000000 / scale 0x20000000 / zp 0x30000000 各 2MB / st0 [0x40000000,+32KB) / out 0x70000000 16KB —— 与 lmhead W 常驻区 [0x40400000,+256MB) **零重叠**；A/out 区 lmhead 每 launch 重传重写，安全。开销 +15s/token。

**RTL 定位请求（更新）**：写入方已精确到 **`reduce_mean_lcs_fpga_decode` 单 case**——请检查该 case 引擎侧对累加链 SRAM/bank 的写足迹（为何把垃圾写进 lmhead 累加链读的槽），以及为何 `prefill_matmul_nt_w4f16_qkvo_m16` 的引擎活动会把这些槽清零。两者对比应能直接锁定被共享的 SRAM 结构。

### 8.10 工作台方案 e2e 验证（`LLAMA2_LMHEAD_FLUSH=1` ×2，11-22 晚）

全板（F2 N-rows decode + 板 lmhead + 每 lmhead launch 前冲刷），prompt 'Hello'，两轮逐数字完全一致：

| launch | max\|diff\|（两轮同值） | >1e-2 列 | argmax 板=ref | token |
|---|---|---|---|---|
| prefill lmhead | 8.583e-06 | 0 | 29892 = 29892 | **29892 (',')** |
| decode 1 | 6.676e-06 | 0 | 306 = 306 | **306 ('I')** |
| decode 2 | 5.722e-06 | 0 | 626 = 626 | **626 ('am')** |
| decode 3 | 8.583e-06 | 0 | 8852 = 8852 | **8852 ('interested')** |

- **真实 token 序列 "Hello, I am interested"，decode + lmhead 全板产出**。max|diff| 全部 ≤8.6e-06（f32 加树舍尾级），argmax 板=host ref 逐 token 一致；末态 x=0 ×2 = 0, 0——残留全程不出场。
- 冲刷开销：首次 ~164s（含 pf_mm IQ 目录 1.9GB 冷盘读，一次性），稳态 **13.7-14.0s/token**；e2e 总时长 1665s / 1655s（vs 不冲刷 ~5.2min/token，+4%）。
- 与 8.4 无冲刷序列（prefill 后 395 '$' 劫持 ×3）对比即为修复前后判据。RTL 修复后冲刷可撤。
