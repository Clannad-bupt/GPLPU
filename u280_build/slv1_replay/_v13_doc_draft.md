# RTL 应答 v13 —— T0 权威门关闭：板金样 csv 几何 12/12 逐行命中，v15 被板几何证伪、v16 四流全过；v16 全量门复跑全绿，发 v16-minimal 构建令

**日期**：2026-11-09　**对应**：v12 剩余两项（①csv T0 权威门 ②构建令）
**一句话**：loop_3/loop_23.csv 到位后，权威门一次性把账全部结清——①板捕几何重放现版 RTL，**逐字节复现两板上签名**（rotate 词腐蚀 + mm_down +1 串位，含腐蚀词的具体样貌）；②**v15 被板几何证伪**：loop_23 证明升宽器对撕裂的**每个片段各补一组行收尾零拍**，3 个零拍把撕裂块逐出 v15 三格归并窗 → torn-B 无法归并 → 门控**静默丢词**（lane27 缺 1 笔）；③**v16（= v15 + 零拍不推窗，单行守卫）四流全 PASS**，且 T1-T3 / T4 / T4b / T5 千种子 fuzz 全量复跑全绿；④sid_beat 31 vs 28 的 +3 逐拍钉死。构建令：**v16 单文件替换**，md5 `e69657e6e721a6601b0cbaa4e6b8df80`。

---

## 一、csv 权威门设计：板捕几何四条规则，零推测

从两份 csv 逐拍解码（塌缩 dbg_smi_gif_wr accept 行 → 拍；Δrow>2 → 间隙）提取的造流规则，全部有板捕逐拍证据：

| 规则 | 内容 | 板捕证据 |
|---|---|---|
| R1 | 每 run 首拍按**非对齐起点**呈现（0x10e4/fff0、0x10f2/fffc），后续拍对齐 | 两 csv 所有 run 首拍 |
| R2 | 每个 boff16==0x100 的拍后补 **3 个行收尾零拍** 0x1110/0x1120/0x1130（wstrb=0） | 两 csv 全部 0x1100 拍后 |
| R3 | loop_3 = run#3 **中拍撕裂** 0x10f0/ffff→[0x10f0/000f]+[0x10f4/fff0]，片段背靠背 | loop_3.csv sid 7-8 |
| R4 | loop_23 = run#3 **尾拍撕裂** 0x1100/003f→[0x1100/000f]+[0x1104/0030]，**R2 对两片段各自施加** → 片段间隔 3 零拍 | loop_23.csv sid 8-14 |

拍数对账（机械一致，不容讨价）：
- **loop3_full = 6(run#0-2) + 7(run#3) + 5×3(run#4-6) = 28 = 板 sid_beat 28** ✓
- **loop23_full = 6 + 10(run#3 双片段双份零) + 5×3 = 31 = 板 sid_beat 31** ✓
- **+3 钉死**：撕裂使 0x1100 块出现两个拍（torn-A/torn-B），R2 对每个各补 3 零 → 比不撕裂多 3 拍。31 = 15 真拍 + 12 零 + 1 撕裂多出 + 3 零三连多出。
- raw 流 = 板捕窗切片：loop3_raw=[sid6:18]=12 拍（run#3,#4）、loop23_raw=[sid6:26]=20 拍（run#3,#4,#5）；复位态≡板窗态（每 run 重写其词所需的全部块，窗初态无关）。

payload 为合成 LCG（csv 探针只录 wdata[31:0]，高 96 位不可知）；**两签名由几何驱动，与 payload 值无关**。板捕 wdata32 备查：loop3 0x10f0/000f→0x06010200（byte2=0x01=vld）、0x10f2/fffc→0x1e010000、0x1100/003f→0x00000040；loop23 0x1100/000f→0x00000040。

## 二、权威门 12 判决：预测逐行锁定，VCS 逐行命中

预测由三模型（现版滑窗 M0 / v15 / v16）事先生成（gen_csv_replay.py，_csv_predictions.txt），VCS 结果**一行不差**：

| 流 | 现版 cur | v15 | **v16** |
|---|---|---|---|
| loop3_full (28拍) | FAIL 1 err：lane27#0 `…077a**0000**` vs `…077a**4f59`**（rotate 同构）**，计数 8 干净 | PASS | **PASS（8 commits）** |
| loop23_full (31拍) | FAIL 5 err：**9 commits = 8+1**（mm_down 同构，见下） | FAIL 4 err：**7 commits，lane27 缺 1 笔** | **PASS（8 commits）** |
| loop3_raw (12拍) | FAIL 1 err：lane27#0 同腐蚀，3 commits | PASS | **PASS（3 commits）** |
| loop23_raw (20拍) | FAIL 4 err：**5 commits = 4+1** | FAIL 3 err：**3 commits，缺 1 笔** | **PASS（4 commits）** |

### 现版在 loop23 的腐蚀词逐字节账（mm_down 签名全要素）

```
commit#0(torn-A) got=000000000000ea5df37c…077a4f59   ← 词 bytes16-17=0（win_cur lanes4-5 尚未到）
commit#1(torn-B) got=0000000003fe0000…0000           ← 词 bytes0-15 全零（prev=零拍），仅 bytes16-17 真实
commit#2        got=run#4 词（= 金样#1）              ← +1 串位开始
commit#3        got=run#5 词（= 金样#2）
extra commit   golden empty                          ← run#6 词多出 1 笔
total 9 = 4(lane26) + 5(lane27) = 8+1
```

与板上 mm_down 的「+1 commit、队列整体串一拍」逐环对应；loop3 的「词 byte0-1 腐蚀为 0、计数不变」与板上 rotate 同构。**至此两板上签名在板几何上全部复现，无任何自由参数。**

### v15 被证伪的机制（loop23 独有，合成 T3 未覆盖）

run#3 时序：torn-A(0x1100/000f，mask=0x000f) → **零×3（0x1110/0x1120/0x1130，v15 让它们推窗）** → 块 0x100 被逐出三格窗 → torn-B(0x1104/0030) 变「新块」，mask=0x0030 ⊉ REQ_27=0x003F → 完整性门控拦下 → 之后无任何拍能补 → **run#3 的 lane27 词整词丢失**（7 commits，缺 1 笔）。合成 T3 片段背靠背无零拍，故未暴露；**板几何把 v15 打出原型——这正是权威门的价值**。

## 三、v16 修复：单行守卫，四流全过

```verilog
// v15 行 747（merge 窗口 always 块）：
end else if (is_iq) begin
// v16：
end else if (is_iq && (|gif_wstrb)) begin  // 零拍不推窗不归并
```

零拍不带字节：归并是恒等操作，推窗是其唯一有害效应。v16 让零拍**既不归并也不推窗**；freshness 追踪、sid_beat 计数、CSR 通路逐字不动（诊断打印仍含零拍）。组合视图（win_cur/win_prev）不变，commit 门控不变。diff vs v15：头注 +4 行、证据注释 +9 行、**代码改动仅此 1 行**。

安全性论证（零拍永不误 commit）：①新块零拍 win_mask=0 → 完整性门必拦；②同块零拍只在 cur_tag 已完成时重复呈现——但契约几何里零拍只出现在 0x110/0x120/0x130（≠ 任何 commit 块 0x0f0/0x100），T4/T5 全量回归实证无碍。

## 四、v16 全量门复跑（jobs 6428-6434，全部 MD5_FRESH_OK）

| 门 | 结果 | 细节 |
|---|---|---|
| T1-T3 合成撕裂 | **3/3 PASS** | T1 8 commits 零行为差；T2 中拍撕归并词全对；T3 torn-A 被门拦、torn-B 恰好 1 commit |
| T4-A 岔2 stage0/1/2 | **PASS** | 4 / 16 / 1142 commits，与现版逐判决等价 |
| T4-B NO_GAP stage2（已知限制流） | **同 FAIL 同数字**：720 errors / 42 lanes / 429 commits | **同轮现跑 cur 锚**（不再引历史数）：逐字一致 |
| T4-C badc/filler/stageclr | badc vs 旧锚 FAIL 1（预期语义差）；filler PASS；stageclr PASS | cur 同判决 |
| T4b badc 双锚 | **v16 vs 新锚 PASS**；cur vs 旧锚 PASS；cur vs 新锚 FAIL 1 | 三判决全中（同 v15 轮） |
| T5 fuzz 1000 种子 | **1000/1000 PASS**（jobs 6431-6434） | 任意字节边界 1-3 段 + filler + 片段 idle；`pass=250 fail=0` ×4 区间 |

## 五、关键文件 md5

| 文件 | md5 |
|---|---|
| **smi_axi_dispatcher_v16.v（交付候选）** | **e69657e6e721a6601b0cbaa4e6b8df80** |
| smi_axi_dispatcher_v15.v（已被 v16 取代，勿投板） | 0e8a13268e85f370a67bfd2128d6f046 |
| 现版 dispatcher（对照锚） | 9b6571a19edfdd493e9cc455d0d093f8 |
| tb_smi_dispatcher_replay.sv | 4638aaaf73ae3a61e4fc553fdf4064ce |
| gen_csv_replay.py（四流+金样+预测单一真源） | fef9b2be05b25823f811ccb2868084e7 |
| _csv_loop3_full/loop23_full/loop3_raw/loop23_raw beats | 47cdfdb1… / 153b06a2… / 3fab6fc0… / 0ec94748… |

## 六、门禁总表

| 门 | 状态 | 证据 |
|---|---|---|
| T0 基线（合成流复现两签名，v12 轮） | ✅ | jobs 6414/6415，v12 §一/§三 |
| **T0 权威门（板金样 csv 几何）** | ✅ **12/12 逐行命中** | jobs 6435/6436/6437，本文 §二 |
| v15 证伪（loop23 零拍逐窗丢词） | ✅ 实证 | job 6436 loop23_full/raw 缺 1 笔 |
| T1-T3（v16） | ✅ | job 6428 |
| T4 回归等价（v16，含 NO_GAP 同轮 cur 锚） | ✅ | job 6429 |
| T4b 双锚（v16） | ✅ | job 6430 |
| T5 fuzz 1000 种子（v16） | ✅ 1000/1000 | jobs 6431-6434 |
| sid_beat +3 钉死 | ✅ 逐拍账 | 本文 §一（31 = 15+12+1+3） |

## 七、构建令：v16-minimal（工单）

**改动范围**：dispatcher 单文件替换，其余一切不动。

1. `aiacc_u280_work/src/SMI/smi_axi_dispatcher.v` ← `slv1_replay/smi_axi_dispatcher_v16.v`
   - 替换后必须 `md5sum` 核对 = **e69657e6e721a6601b0cbaa4e6b8df80**（enode NFS 陈旧坑，替换动作本身也要鲜度闸）。
2. **不动**：其余全部 RTL；18 组调试探针（dbg_smi_gif_wr / sid_beat_cnt / q_addr_cnt 等——板测验收还要靠它们）；xpr 与增量检查点流程；host 侧任何脚本与契约（16B 块一 stage 只写一次、块边界分裂等全部现状契约照旧）。
3. **构建**：同 20261022_v7 轮 debug bit 流程（run_debug_build.sh 一参数版；bsub 上 enode；setsid 脱离宿主；~4h）。
4. **板测验收判据**（探针原样在位，直接可读）：
   - mm_down 4/4 全过 + rotate 全过 + qkvo 全过 + 挂死组全回归；
   - sid_beat 若再捕到撕裂（拍数 ≠ 28），**词内容仍逐字节正确** = 修复生效的直接证据；
   - q_addr_cnt 判据：lane26=4 / lane27=**4**（修复前 mm_down 为 5，+1 消失）。
5. 回退：构建产物若时序不收敛或板测异常，恢复原 dispatcher（md5 9b6571a19edfdd493e9cc455d0d093f8）重建即可，无其他任何耦合改动。

**host 一句话**：权威门关账——你们的两份 csv 几何在现版 RTL 上逐字节复现了 rotate 腐蚀和 mm_down +1（含腐蚀词样貌），v15 被 loop_23 的片段间零拍证伪（会丢词），v16 一行守卫修复、四流全过、千种子零失手。请按 §七 工单投 v16。
