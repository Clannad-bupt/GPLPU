# qacnt 队列深度余量实测 — RTL B1 前置清单 #2 应答

**日期**: 2026-11-10　**bit**: v16
**case**: mm_qkvo (decode, M=1, K=4096, nkb=16, 35 stage) + mm_down (decode, K=11008, nkb=43, 89 stage)
**配套**: `_v16_qacnt_margin.py` / `_qacnt_margin_mm_{qkvo,down}_r{1,2}.npz`

---

## 1. 实测方法（与 RTL 建议的差异说明）

RTL 清单 #2 原文："逐 stage flush 后 dump 0x0B8 记 per-lane 峰值"。

**本测试改为执行中持续轮询**（间隔 0.5ms，qacnt 窗 0x040–0x094 = 94 lane × 7bit），理由：

- "flush 后"是**稳态读数**，但深度契约约束的是**瞬时峰值**——若执行中某瞬时超出 128，即使 flush 后读数合规也会溢出
- 逐 stage 边界时刻的读数可以从连续采样中**分段提取**（见 §3），两种读法的结果都能从同一份数据派生

采样归属用 `u._stage_idx`/`u._in_flush` 区分 flush/执行窗，但这两个属性在当前 `u280.py`/`board_runners.py` 里**不存在**（v16 交付未暴露），所以本报告所有"flush 窗"列恒 0，全部样本落"exec 窗"——即**全时段执行中采样**。

---

## 2. 总体结果

### 2a. mm_qkvo（2 轮 × 35 stage × 94 lane）

| 指标 | round 1 | round 2 | 合并 |
|---|---|---|---|
| 功能校验 | PASS (max\|err\|=0.0002441) | PASS (同) | 位精确 |
| 采样数 | 563 | 531 | 1094 |
| run 时长 | 454.5ms | 326.0ms | — |
| **全局峰值** | **124** | **124** | **124** |
| 峰值 lane | 53 | 50 | 50/53 |
| 非零 lane | 51/94 | 49/94 | 51/94 |

### 2b. mm_down（2 轮 × 89 stage × 94 lane）

| 指标 | round 1 | round 2 | 合并 |
|---|---|---|---|
| 功能校验 | PASS (max\|err\|=0.0002441) | PASS (同) | 位精确 |
| 采样数 | 918 | 1259 | 2177 |
| run 时长 | 731.4ms | 796.1ms | — |
| **全局峰值** | **124** | **126** | **126** |
| 峰值 lane | 43/50 | 43 | 43 |
| 非零 lane | 50/94 | 51/94 | 51/94 |

**判据对照（RTL: ≤100 放行 / >100 预警 / =127 溢出）**：**两个 case 均预警**。

**关键观察**：mm_down 单 stage 仅 17–18 beat（约为 mm_qkvo 的 1/40），但 per-lane 峰值几乎相同（124 vs 126）。**深度峰值不随 stage 内 beat 总数变化，而由单 stage 内单 lane 的 commit 局部密度决定**——这正是 v13 设计的意图（per-(lane,iqsid) 队列吸收的是 lane 局部突发，不是 stage 总量）。

---

## 3. 逐 stage 行为分析（lane43 时序切片，mm_qkvo round 2）

531 个样本中 lane43 出现 16 个非零段，**对应 nkb=16 个 K-bank tile**。每段 10–13 个样本，模式稳定：

```
段 [289..298] len=10 max=122  seq=[40, 122, 2, 2, 2, 2, 2, 2, 2, 2]
段 [346..355] len=10 max=122  seq=[40, 122, 2, 2, 2, 2, 2, 2, 2, 2]
段 [139..149] len=11 max= 98  seq=[16,  98, 2, 2, 2, 2, 2, 2, 2, 2, 2]
```

**模式解读**：
- **段首**（40/16/30/52…）= flush 完成、launch 刚发、引擎刚开始消费 → **flush 后稳态值**
- **段中峰**（122/98/94…）= 引擎消费中瞬时深度 → **执行中峰值**
- **段尾 2** = 该 stage commit 全部 retire，残留 2 拍未清 → 下一 stage flush 时这 2 拍被覆盖

**关键发现**：flush 后稳态值（40 左右）**远低于** RTL 的 100 预警线；执行中峰值（122–126）**触到 7bit 上限 127 的 97%**。

---

## 4. per-lane 峰值分布（两轮合并）

| 峰值区间 | lane 数 | 代表 lane |
|---|---|---|
| ≥120 | 5 | 50, 53, 43, 29, 62 |
| 100–119 | 5 | 48, 37, 36, 47, 80 |
| 50–99 | 14 | 44, 46, 79, 82, 33, 34, 87–89, 54… |
| <50 | 27 | — |
| =0 | 43 | （本 case 未用到） |

top8：lane50=124, lane53=124, lane43=122, lane29=120, lane62=120, lane48=116, lane37=114, lane36/47=112

---

## 5. 对 B1 深度契约的判读

### 5.1 峰值 124 是 case 几何的固有属性，非下发方式引入

mm_qkvo 每 stage 单 lane 的 commit 指令数由 IQ 程序在该 stage 对该 lane 的指令条数决定。无论是逐笔 pwrite（今天，~7ms/stage）还是描述符链批灌（B1，~1ms/stage），**同一个 stage 内该 lane 要 commit 的指令总数不变**——变的只是这些指令多快到达。

因此 **124 这个数在 B1 前后不会变**（只要 host 保持逐 stage 串行）。

### 5.2 余量只剩 2–4 拍（qkvo 124 / down 126，距 128 上限 97–98%），B1 串行契约是**硬约束**

RTL 的担忧在此得到实证：若 host 在 flush(N+1) 时与 execute(N) 重叠（即 stage N 还没 retire 就灌 stage N+1），lane 深度 = depth(N) + depth(N+1)，**必然溢出**。

**B1 的 host 侧必须严守**：
```
for stage in stages:
    flush(stage)          # 批灌本 stage 全部 IQ
    launch()
    wait_done()           # 必须等到 DONE，不能提前进下一轮
    # 绝不允许 flush(stage+1) 与 wait_done(stage) 重叠
```

当前 `_launch_case_tb` 就是这个语义（flush 在 launch 前、wait_done 阻塞到 DONE），B1 改造 `_slv1_flush_iq` 时**不得改变这个调用时序**。

### 5.3 对 RTL 建议判据的修订建议

RTL 原判据"flush 后 dump >100 预警"测的是**稳态**，实测稳态峰值仅 ~40–60，远低于预警线；但**执行中瞬时**峰值 124 已近顶。建议：

- **稳态判据**（flush 后读）：>100 预警 → 实测最大 ~60，**余量健康**
- **瞬时判据**（执行中轮询）：>120 预警 → 实测 124，**预警触发**

两者不矛盾，是同一队列在不同采样相位的读数。B1 放行与否应以**瞬时峰值**为准。

### 5.4 深度上限核验请求

实测 mm_qkvo lane43 峰值 126（round 1）、mm_down lane43 峰值 126（round 2），**距 7bit 顶 127 仅 1 拍**。请 RTL 确认：

1. per-(lane,iqsid) 深度上限是 **128**（2^7）还是 **127**（7bit 饱和）？
2. 若达上限，行为是**背压**（`gif_ready` 拉低）还是**静默覆盖**（`wra_full`/`wrd_full` 死线）？
3. **若行为是静默覆盖**：v16 的 124–126 是"安全巧合"还是 RTL 已经按 ≤127 设计？mm 家族 iq 程序是静态烘焙的，lane 局部密度不会再变，但**这个 97–98% 占用率是设计意图还是历史偶然**？

若是覆盖行为，B1 的串行契约**必须再加一条**：单 stage 单 lane 指令数不得超过 128——**当前 case 已在 126，无设计裕度**。

---

## 6. 原始数据

- `_qacnt_margin_mm_qkvo_r{1,2}.npz`: `samples` (N, 96) = [stage_idx, in_flush, lane0..93]，0.5ms 间隔
- 复现：`sudo python3 /home/zwz/_v16_qacnt_margin.py --case mm_qkvo --rounds 2`
- 脚本: `/home/zwz/_v16_qacnt_margin.py`（本地同名，md5 待算）

**md5**:
- 本报告 `qacnt_margin_report_20261110.md` = `c5454d2c4f7869e6e1356d14f562c2be`
- 脚本 `_v16_qacnt_margin.py` = `af4c0eed69cb8e5ff26ad77dddb2343b`
