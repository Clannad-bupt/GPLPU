# 附录 S 板上实测应答 — host 侧数据请求清单交付（2026-11-06）

**数据基础**：`_slv1_stage_plans` 静态重建（与板上 pwrite 逐字节等价，`chunk=64` 实测确认）；mock backend，零板子，全文本
**执行工具**：`/home/zwz/_t1_16b_spectrum.py`（T1 扫描）、内联重建脚本（T1.5 分类 / P-RING 账）

---

## S.6-① T1.5 —— 判决落锤：H-16B'' 死亡，形假说轨道全灭 → **分支 B**

**方法**：三个 PASS case 全部 16B run 按 `off%16` 分类（RTL 指定的"一行 awk 的事"）。

### 实测结果

| case | 板上 | 16B 写数 | **每笔 off%16** | off%8 | 跨 16B 界 |
|---|---|---|---|---|---|
| decode/rsqrt | ✅ PASS | 2 | **12, 4** | 4, 4 | 全跨 |
| decode/rotate_half | ✅ PASS | 2 | **12, 12** | 4, 4 | 全跨 |
| decode/reduce_mean | ✅ PASS | 15 | **12 ×15** | 4 ×15 | 全跨 |
| **小计（PASS 组）** | | **19** | **∈{4,12}，无一对齐** | | **19/19 非对齐且跨界** |
| decode/mm_down（挂组参照） | ❌ 挂 | 86 | 4, 12（同形态） | 4, 4 | 同形态 |

### 判决

**三个 PASS case 的 19 笔 16B 全部非对齐起点（off%16 ∈ {4,12}）且全部跨 16B 块界**——收窄版 H-16B''（"非对齐起点 16B → 通道死亡"）的判据被 **19 个到达反例一票否决**。按附录 S 决策树「含非对齐 → 分支 B（形假说轨道全灭）」执行。

**附加否定（比 RTL 预期的更强）**：挂组（mm_down 86 笔）与过组（19 笔）的 16B 形**完全相同**（同为 off%16∈{4,12}、同跨 16B 界、同 BAD-C 形态）——**起点对齐 × 长度 作为判别轴全灭**，假说与长度、与对齐均无关。形（form）维度上挂/过两组的流不可区分 → 病灶判别轴必在**位置/执行域**。

---

## S.6-② P-RING 检验 —— qkvo 896 预测成立，reduce_mean 节奏成关键反证点

### (a) qkvo ≡ mm_down 逐 stage 同构（896 预测成立）

逐 stage `(beats, runs)` 形状对拍：

```
qkvo[0:9] = [(4,1),(16,7),(1545,1110),(16,7),(1545,1110),(16,7),(1545,1110),(16,7),(1545,1110)]
mmdn [0:9] = [(4,1),(16,7),(1545,1110),(16,7),(1545,1110),(16,7),(1545,1110),(16,7),(1545,1110)]
```

- **前 33 stage 完全相同**（仅尾部 stage 33/34 收尾形状差：`qkvo=(88,65),(4,1)` vs `mmdn` 的 54 个额外尾部 stage）。
- 截断点 stage2 及之前的前缀**逐 stage 一致**，first-stage2 边界累计同为 `cum 8→1118`。
- **P-RING 对 qkvo 的"同死于累计 896"预测成立**——qkvo 与 mm_down 共享同一 stage2 几何、同一 run#878 截断点、同一 896=7×128 累计账。几何孪生坐实。

### (b) 各 case 描述符累计账（全流表）

| case | 板上 | stages | 总 runs | 关键 stage 节奏 |
|---|---|---|---|---|
| decode/reduce_mean | ✅ PASS | 17 | 9983 | 15×694r + 253r 尾，逐 stage 均匀 |
| decode/mm_down | ❌ 挂 | 89 | 48098 | 循环 `1110r(1545b) / 7r(16b)` 对 |
| decode/mm_qkvo | ❌ 挂 | 35 | 17939 | 同 mm_down 节奏（前 33 stage 同构） |
| prefill/rotate_half | ❌ 挂 | 192 | 5824 | 循环 `66r/22r/3r` 三元组 |
| prefill/reduce_mean | ⚠️ 骰子 | 482 | 319241 | 循环 `694r(1083b)` + 每 16 stage 插 253r/701r |

### (c) reduce_mean 反证义务 —— P-RING 必须回答的核心

**reduce_mean 9983 descriptors 同路径却 PASS**，其 stage 节奏与挂组**质的不同**：

- reduce_mean：每 stage `1083b/694r`，**15 个同形大 stage 均匀铺**，无 mm 家族"大 stage(1110r) + 小 stage(7r) 交替"的脉冲结构。
- mm 家族：stage2 单次 `1545b/1110r` 大块 + `16b/7r` 小块交替——**单 stage 内描述符密度更高、且 16B 对齐的小块 stage 穿插其间**。

**候选解释（供 RTL 裁）**：P-RING 的"第 8 次环填充尾部静默丢失"若成立，则 reduce_mean 必须在某处**避开 128 槽的第 8 次环边界**或**环回收节奏不同**。reduce_mean 9983 = 78×128 + 23——若 P-RING 只在特定环位置丢尾，reduce_mean 的 23 余数 stage 结构可能恰好错开死点。**这是 P-RING 存活的必要条件，host 侧无法自证，需 RTL 给出 XDMA/SGDMA 描述符环的实际回收语义**（环深、回收粒度、第 8 次填充为何特殊）。

---

## S.6-③（可选）rotate / qkvo_m16 挂死瞬 qacnt —— 未采集

P-RING 第二、三截断点样本需板上挂死瞬读 qacnt（`v13` 现成读单）。本轮聚焦零构建文本任务，未动板；若 RTL 判定 P-RING 需此样本收口，可在下一轮板上会话补采（`_p13_collect.py --read-only` 现成）。

---

## S.6-④ dryrun 等价性对 qkvo_m16（M=4160）的覆盖声明

**声明**：`_slv1_stage_plans` 静态重建与板上 pwrite 的逐字节等价性，由 `board_runners.py:184` 注释引用的 `_slv1_plan_dryrun.py` 逐字节对拍背书。

**⚠️ 取证发现**：`_slv1_plan_dryrun.py` **本体不在当前仓库**（`find /home/zwz` 无此文件）——等价性背书来自注释声明与历史对拍记录，非可重跑脚本。`u280.py:640/1073` 两处内联注释（"写计划与逐 beat 路径逐字节相同"）是当前唯一在库的文字保证。

**对 qkvo_m16（M=4160 静态展平，4,550,198 runs）的覆盖**：
- 重建路径与板上路径共享同一代码（`_slv1_stage_plans` + `_slv1_flush_iq`），**算法层等价**；
- 但 4.55M runs 量级的**逐字节对拍从未在库内重跑验证**（dryrun 脚本缺失），M=4160 展平流的等价性属于**注释背书非实证背书**；
- **qkvo_m16 行的 P-RING 权重维持附录 S 的降级判定**——其 8192 笔 16B 与 896 预测可作几何佐证，不作承重证据；承重行仍为 mm_down/qkvo（17.9K/48K runs 量级，dryrun 历史对拍覆盖）。

---

## 给 RTL 的应答（汇总）

1. **T1.5 判决**：19/19 非对齐且跨界，**H-16B'' 死亡，分支 B**。挂组与过组 16B 形完全相同（off%16∈{4,12}、同跨界、同 BAD-C），**起点×长度判别轴全灭**，判别轴必在位置/执行域。
2. **P-RING qkvo 896 预测成立**：qkvo ≡ mm_down 前 33 stage 逐 stage 同构，同截断点 stage2、同累计 8→1118，几何孪生坐实。
3. **P-RING 反证义务摆在 reduce_mean**：9983 笔同路径 PASS，stage 节奏（15×694r 均匀铺 vs mm 家族 1110r/7r 脉冲交替）质的不同。reduce_mean 避开死点的机制（环回收节奏 / 23 余数错开）**需 RTL 给出描述符环实际回收语义**，host 侧无法自证。
4. **dryrun 覆盖声明**：`_slv1_plan_dryrun.py` 本体不在仓库，等价性为注释背书；qkvo_m16（M=4160）行维持降级，承重行 = mm_down/qkvo。
5. **T2 状态**：按附录 S 决策树，分支 B 下 **T2 降为可选长线**（无假说支撑，跑也只作扰动观测，不进验收链）——本轮未执行。

## 复现

```bash
# T1.5 16B 对齐分类（mock，零板子）
echo zwzly123 | sudo -S python3 -c "
import sys; sys.path.insert(0,'/home/zwz/llama2_demo')
from u280 import U280
from board_runners import _slv1_stage_plans
for name,cdir in [('decode/rsqrt','IQ/decode_rsqrt'),
                  ('decode/rotate_half','IQ/decode_rotate_half'),
                  ('decode/reduce_mean','IQ/decode_reduce_mean')]:
    u=U280(backend='mock'); h=u.store_case('/home/zwz/llama2_demo/'+cdir); ent=u._case_entry(h)
    for si,st in enumerate(ent.stages):
        beats=[(b.addr,b.mask,bytes.fromhex(b.data_hex)[::-1]) for b in st.beats]
        for ri,(off,pay) in enumerate(_slv1_stage_plans(beats,u._slv1_chunk)):
            if len(pay)==16: print(name,f's{si} run#{ri} off=0x{off:x} off%16={off%16}')
"

# P-RING qkvo/mm_down 同构对拍 + 描述符账（同机构，逐 stage cum）
# （见 S.6-② (a)/(b)，脚本同上书 acct()/stages()）
```
