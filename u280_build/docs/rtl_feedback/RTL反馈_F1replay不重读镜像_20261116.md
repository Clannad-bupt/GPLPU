# RTL 反馈 — F1 replay 能力边界定案：免推重放不重读 HBM 镜像，e2e 逐 tile 场景不可用（3.12× 收益上限已实测）

**发**：host 集成（llama2_demo 侧）
**收**：周炜智（RTL）
**日期**：2026-11-16
**性质**：F1 e2e 接线定案（性能 3.12× 但结果错）+ 形态鉴别实验定案根因 + 出路二选一请求裁定
**实验环境**：F2 bit #2（md5 `56a0ed52…`）默认 CSR 态（loop=1/stride=0/phase=0/keep=0 = 位级等价 F1，11-16 上午两轮 10/10 + add 2/2 回归已验证）；全部独立进程 + `LLAMA2_NO_AUTO_RESET=1`

---

## 0. 一页结论

**F1 按验收口径（同数据重放）无缺陷；但接进 e2e 实测发现：keep=1 的免推 replay 只重放指令流，不重发 LDB AXI 读——换 tile 镜像后重放的是驻留在 queen 数据 RAM 里的旧数据（max|err|=0.83）。**

e2e 接线（burst 首 tile 全推 + 其余 tile 免推 replay）实测 **3.12×（56.53 → 18.10s/层）**，收益上限真实存在，但层输出错误。host 侧无中间形态可用（每 tile 全推 ≡ baseline 零收益）。

**出路二选一**：路 A = RTL 小改（replay 时重发 LDB 读）→ F1 直接吃到 3.12×；路 B = 等 F2 loop>1 修复（stride 机制本为"一次推流、硬件逐 tile 换地址"设计，收益 ~10×）。**请裁定"不重读"是设计使然还是可改；若可改请评估改动量。**

## 1. 背景：F1 的提出动机与预期用法

e2e decode 的成本解剖（11-12 快档探针 + 本次实测）：

- 每 token ≈ 43,500 次 tile 发射（每层 1328 tiles × 32 层 + lmhead 1000）；
- 每 tile ≈ 43ms = **IQ 指令流重推 ~37-39ms（88%）** + tile 镜像 3×h2c + host 打包 ~5-6ms（12%）；
- 每 tile 的 IQ 流**逐字节相同**（同 case 同布局，镜像在固定 HBM 地址），唯一变化的是镜像内容。

F1 的预期用法即由此而来：**burst 首 tile 全推（IQ 流驻留），其余 tile 只推镜像（h2c）+ 免推重发（replay），replay 重新执行驻留指令流时重发 LDB AXI 读、从 HBM 拿到新镜像**。11-15 验收的 PASS-B（同数据 replay 逐字节一致）验证了"重放"本身，但"换数据后 replay"这一形态当时未覆盖——本次接线实验暴露了该缺口。

## 2. e2e 接线实验（性能 3.12×，正确性 FAIL）

**接法**（`_f1_layer_timing.py --mode f1`，monkey-patch `MatmulW4Runner.run`，生产文件零改动）：

- burst = 一次 run 调用（7 burst/层：qkvo×4、gate_up×2、down×1）；
- burst 首 tile：置 KEEP_MASK=case union → 全推（`_launch_case_tb`）；
- 其余 tile：推 3× 镜像 h2c → 逐 stage 免推重发（`launch_only_stage`：DONE 清 + CFG=1 + IQ_EN + START + wait，= `_f1_keep1_v2.py` 验收协议）；
- burst 末（含异常）清 KEEP_MASK；小算子全程 keep=0。

**结果**（单层 decode，layer0，每模式独立进程各跑 2 次取平均）：

| 模式 | run1 | run2 | 平均 | 层输出校验和 |
|---|---|---|---|---|
| baseline（生产路径） | 56.67s | 56.39s | **56.53s/层** | 8.8509 |
| F1 接线 | 18.11s | 18.09s | **18.10s/层（3.12×）** | **0.5212 ❌** |

外推整 token（32 层，不含 lmhead）：30.2 min → 9.7 min。进程内两次一致（确定性错乱，非随机）。

## 3. 形态鉴别实验（根因定案）

`_f1_replay_dice.py`，qkvo 单 case（128 tiles，union_mask=0x20000074fffffc0fff9ec3ff，35 stage，subq=0），keep=0 基准全推 tile0/1/2 全 PASS（0.0001221）后，keep=1 下四形态：

| # | 形态 | 结果 | 判读 |
|---|---|---|---|
| ① | 全推 tile0（PASS-A） | ✅ ==基准 | keep=1 首推正确 |
| ② | replay tile0 **不换镜像**（PASS-B） | ✅ ==基准 | 同数据重放正确 |
| ③ | **换 tile1 镜像 + replay**（= e2e 每 tile 形态） | ❌ max\|err\|=**0.8263**，==基准(N) | **重放驻留旧数据** |
| ④ | 换 tile2 镜像 + 全推（= e2e burst 间 tile0 形态） | ✅ ==基准 | keep=1 下二次全推覆盖生效（dispatcher 从 RAM 0 重写） |

对照：keep=0 回推 tile1 仍 PASS（场景健康）。**错误全部来自形态③**——e2e 接线版层输出错即因 tiles 1..N-1 的 replay 全部用了上一个 tile 的驻留数据。

## 4. 根因定性

- **指令流重放成立**：keep=1 下 r_rd 计数每次 rdi_start_new 清零，读侧从 queen RAM 0 重新取指令流重放（F1-① 答复所述，形态② 佐证）；
- **数据面驻留不重放**：LDB AXI 已读回的数据驻留 queen 数据 RAM，replay 不重发 AXI 读 → 镜像 h2c 推的新数据对 replay 无效；
- F1-① 答复的"读侧重放天然成立"覆盖的是指令面；**数据面（重发 LDB 读）未包含**——这是需求文档未写死、实现取窄义的缺口（host 侧规格责任同样存在，非单方问题）。

## 5. 能力边界结论

- F1 replay 的语义 = **同数据重放**（checkpoint / 失败重试类场景可用）；
- e2e matmul 逐 tile 换数据 = 边界外；
- host 无中间形态：形态④（keep=1 每 tile 全推）实测正确但每 tile 37ms ≡ baseline，零收益。

## 6. 出路二选一

| 路 | 改动 | 收益（实测/推算） | 依赖 |
|---|---|---|---|
| **A：RTL 让 replay 重发 LDB 读** | RTL 侧（若读侧本就重发、仅数据 RAM 未失效，量级小） | **3.12×**（56.53→18.10s/层，已实测；18.10s 构成 = 7×全推 0.26s + 1321×replay ~8ms + 1328×镜像 ~5.5ms） | 周炜智确认可改 |
| **B：等 F2 loop>1 修复** | 进行中 | **~10×**（每 case 一次发射，1328 次 → 7 次/层；stride 本为逐 tile 换地址设计） | loop>1 修复 + stride + W 常驻（P0 v2.0） |

**host 建议**：若路 A 改动量小，值得先出——host 接线脚本已备好且全流程验证过（bit 到手当天出 18.1s/层数字）；若改动不小或有风险，跳过 F1、全力保 loop>1 修复（F1 到 F2 落地后不再需要）。

## 7. 请 RTL 行动

1. **裁定**：keep=1 replay "不重读" 是设计使然（请在文档写明"replay 仅同数据重放"）还是可改；
2. 若可改：**评估改动量与风险**（是否涉及 keep=1 时数据 RAM 失效 / LDB 重发的门控）；
3. （沿用前函）loop>1 修复进度 + F2_STATUS busy 位收尾行为确认。

## 8. 附录：e2e 首发射逐 launch 掷骰挂死（本次计时测量中的附带发现）

F2 bit #2 上 e2e 全流程 3 次中 2 次卡死在 **token1 layer0 qkvo 中段 tile**（第 5 个 DONE 后停 30s 超时，`INT=0x00040400`，err=0），1 次通过；同参数裸 qkvo 循环（`_f2_qkvo_dice.py`，N=4096=128 tiles）**5/5 PASS**（34s/轮）。同代码同配置随机挂/过 = 逐 launch 掷骰（11-04 定案家族形态），触发场景收敛"板闲置 ~160s（prefill 全 host）+ lmhead 500 轮上传后的首个 matmul 发射"。修 loop>1 时可一并排查。

## 9. 脚本与日志（均在服务器 /home/zwz/）

| 文件 | 用途 | md5 |
|---|---|---|
| `_f1_layer_timing.py` | 单层 A/B（--mode baseline/f1） | 86584933 |
| `_f1_replay_dice.py` | 形态鉴别（①②③④） | d709848e |
| `_f1_decode_timing.py` / `_f1_decode_timing2.py` | e2e 全流程计时（v1 挂死现场 / v2 逐算子打印） | — |
| `_f2_qkvo_dice.py` | 裸 qkvo 循环 5/5 PASS | — |
| `f1_timing_v1_hang_20261116.log` | v1 挂死现场（INT=0x40400） | — |
| `f1_timing2_partial_20261116.log` | v2 部分跑（token1=1864.1s 完整） | — |

---
*引用：《RTL修改需求_F1F2F3_20261114.md》F1-①、《RTL反馈_F1验收通过_F2开工_20261115.md》PASS-A/B、_f1_keep1_v2.py 验收记录、《RTL反馈_F2验收_loop大于1失效_20261116.md》。*
