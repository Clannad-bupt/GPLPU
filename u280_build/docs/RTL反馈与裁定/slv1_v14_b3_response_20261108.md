# B3 板上 GIF 捕获仲裁应答 — 挂死批 lane27 写拍传输中撕裂实锤（两跑互证，2026-11-08）

**对应**：RTL 应答 v9 §三 B3（板上 GIF 捕获仲裁：数 0x1100 拍数 / 多出那拍前后邻 / 验 0x10f0 byte2 / sid_beat 对账）
**板**：v14 bit（md5=1ff89308）在板，**探针版未重烧**（遵 v9 "v14 就是探针版，勿重烧"）
**方法**：自建**重布防循环 ILA**（`_ila_loop.tcl`）——单次 case-start 触发只能捕到 stage0 首批、够不到逐 launch 掷骰的挂死批；循环每个 LDB 批 0x1100 触发一次、dump 一次、12ms 重布防，配合 repro `LLAMA2_ILA_PACE` 留窗，逐批捕获直至挂死批。
**复现**：**两次独立挂死捕获**（复位后重跑）——run1 挂 LAUNCH 4（0x10f0 首拍撕裂）、run2 挂 LAUNCH 44（0x1100 尾拍撕裂），24 健康批全零幻影、唯二撕裂拍专属两次挂死批（复位重测铁律满足）。

---

## 一、裁定（B3 四项）

| B3 检查项 | 实测（挂死批，两跑互证） | 健康批对照（24 批） | 裁定 |
|---|---|---|---|
| ① 挂死批 lane27 写拍形态 | **run1：0x10f0 wstrb 0xffff→0x000f + 幻影 0x10f4(0xfff0)；run2：0x1100 wstrb 0x003f→0x000f + 幻影 0x1104(0x0030)** | 0x10f0 恒 0xffff、0x1100 恒 0x003f、零幻影 | **一条 16B 写在传输中被撕裂成两拍** |
| ② 多出的那拍前后邻 | run1 幻影 0x10f4 前邻=被截断 0x10f0、后邻=0x1100(trigger)；run2 幻影 0x1104 前邻=被截断 0x1100 | 无此拍 | **孤立幻影拍，粒度 < 单 burst，beat+1** |
| ③ 0x10f0 拍 byte2（lane27 vld） | **0x01**（两跑均写出） | 0x01 | **非 F-C 内容腐蚀 → F-A 结构性** |
| ④ sid_beat 对账 | 见 §四 | 单调 +1 | beats 到 GIF 且被计数 |

**裁定：B3 板上 GIF 实锤（两跑互证）——挂死批 lane27 写拍在传输中被在途撕裂成两拍，拍数 +1，粒度在单 burst 之下。run1 撕首拍 0x10f0、run2 撕尾拍 0x1100（commit 触发拍本体），同一 F-A 机制、不同 burst 内撕裂点。lane27 vld byte2=0x01 两侧完好（排除 F-C 内容腐蚀），病灶为 F-A 结构性 beat 撕裂。病灶段正中 RTL v9 收敛的 XDMA SG burst 内 / AXI 降宽（512b→128b）→ wrapper-slave W 通道。host 计划（E2-A 173/173 bit0=1）与写序（B2 4 pwrite=计划）已双重脱罪，三方齐指病灶在 XDMA SG 执行域 W 通道。**

---

## 二、核心证据：挂死批 vs 健康批 lane27 槽窗逐拍

挂死批 = 本轮挂死的 LAUNCH 4（INT=0x00030401，hw=0x04 sw=0x03，IQ_EN=0xc000000=LDB，0x028=bit3，0x04c=bit27）。loop_1=stage0（健康）、loop_2=stage1（健康）、loop_3=**LAUNCH 4（挂死批）**。

### 健康批（loop_2 / stage1）lane27 首批 run 逐拍

```
win= 62 addr=0x10e4 wstrb=0xfff0
win= 63 addr=0x10f0 wstrb=0xffff  dlo=0x06010200  byte2=0x01   ← 整 16B 一拍
win= 64 addr=0x1100 wstrb=0x003f  (trigger)
win= 65 addr=0x1110 wstrb=0x0000
win= 66 addr=0x1120 wstrb=0x0000
win= 67 addr=0x1130 wstrb=0x0000
```
0x10f4 幻影拍 = **0**；0x10f0 wstrb 集合 = {0xffff}。

### 挂死批（loop_3 / LAUNCH 4）lane27 首批 run 逐拍

```
win= 57 addr=0x10e4 wstrb=0xfff0
win= 58 addr=0x10f0 wstrb=0x000f  dlo=0x06010200  byte2=0x01   ← 只剩低 4B
win= 63 addr=0x10f4 wstrb=0xfff0  dlo=0x00000000               ← 幻影第二拍
win= 64 addr=0x1100 wstrb=0x003f  (trigger)
win= 65 addr=0x1110 wstrb=0x0000
win= 66 addr=0x1120 wstrb=0x0000
win= 67 addr=0x1130 wstrb=0x0000
```
0x10f4 幻影拍 = **1**；0x10f0 wstrb 集合 = {0x000f}；accept 拍数 11 → **12（+1）**。

### 判读

- 健康的 `0x10f0/wstrb=0xffff`（单拍覆盖 0x10f0–0x10ff 全 16 字节）在挂死批被撕成 `0x10f0/wstrb=0x000f`（lane0-3，即字节 0x10f0–0x10f3）+ `0x10f4/wstrb=0xfff0`（lane4-15，即字节 0x10f4+4=0x10f8 起）**两拍**。**一条 16B 写在 byte-4 边界被在途撕开，beat 数 +1。**

**统计对照（撕裂拍专属于挂死批）**：跨两次独立捕获共扫描 **24 个健康 LDB 批**（run1 loop_1/loop_2 + run2 loop_1…loop_22），**全部 0x10f0 wstrb=0xffff、0x1100 wstrb=0x003f、0x10f4/0x1104 幻影拍 = 0**；出现撕裂拍的**仅有两次挂死批**——run1 loop_3（LAUNCH 4，0x10f4 幻影、首拍撕裂）与 run2 loop_23（LAUNCH 44，0x1104 幻影、尾拍撕裂，见 §六）。**撕裂拍与挂死一一对应，健康批零撕裂。**
- 多出的 0x10f4 拍前邻 = 被截断的 0x10f0(wstrb 0x000f)、后邻 = 0x1100(trigger)。**孤立幻影拍，粒度 < 单 burst**——与 RTL v9"额外拍必须是孤立拍、粒度在 burst 之下"的预判逐字吻合。
- lane27 vld byte2（0x10f2 = 0x10f0 拍 byte-lane2）两拍合成后仍 = **0x01**（0x10f0 拍 dlo=0x06010200，byte2=0x01 写出）→ **vld 字节未被腐蚀成 0，排除 F-C 内容腐蚀亚型**；病灶是 **F-A 结构性 beat 撕裂**，与 E2-A 的"挂死批 lane27 qacnt=计划+1"（多 commit 一拍）互为因果——一拍 16B 写被撕成两拍，commit 触发（携 0x1100 尾块即 commit）据此多计一拍。

---

## 三、为何需要循环捕获（方法学说明）

- 单次 `download_addr 0x1100` 触发只能捕到 **case 首个 LDB 批（stage0）** 的 0x1100；挂死批逐 launch 掷骰（两跑分别 LAUNCH 4 / LAUNCH 44，历史上 9/11/12/21 都出现过），case-start 单次触发**够不到挂死批**。这正是首捕 `download_addr_capture.csv`（只有 10 拍、stage0 后总线冻结）的根源——**那不是挂死批，是 stage0 健康批**。
- 正解 = 重布防循环 ILA：每个 LDB 批的 0x1100 各触发一次、dump 一次、立即 12ms 重布防下一批，逐批推进直至挂死批。配合 repro 的 `LLAMA2_ILA_PACE`（每 launch 前 sleep 给重布防留窗）。
- 关键参数：`per_wait_ms(25s) > PACE(4s)+compute(~1s)`，否则 compute 批间隙空转 idle-out 漏批；MAXL≥LDB 批数（mm_down≈44）。

---

## 四、B3④ sid_beat / qacnt 对账

挂死批现场（NO_AUTO_RESET 保留，未复位）CSR 读数：

| 地址 | 值 | 解码 |
|---|---|---|
| INT 0x004 | 0x00030401 | intr=1 err=0 **hw=0x04 sw=0x03**（hw=sw+1） |
| errQ 0x028 | 0x00000008 | **bit3**（与 E1/v13 同 err 源） |
| C0err 0x04c | 0x08000000 | **bit27 = lane27 invalid_issue** |
| qacnt 0x070 | 0x00810000 | lane24-27 区非零 |
| **sid_beat 0x02C** | **0x0000001c** | beats 到 GIF 且被 dispatcher 计数（非零推进） |

- ILA 侧挂死批内 sid_beat 逐拍 **单调 +1**（0x06→0x11 跨整个 loop_3 窗口），dispatcher 全程计数推进，**排除"beats 未到 GIF / dispatcher 未启动"**（v13 mm 家族 ⑦=0 型）——beats 确实到 GIF，且结构被撕裂。
- 0x028=bit3 + 0x04c=bit27 与 E1（mm_down/rotate 同签名）一致 → 同一 err 源 lane27 invalid_issue，**板上 GIF 撕裂拍即其物理根源**。

---

## 五、F-A / F-C 定案

| 亚型 | RTL v9 定义 | 本捕实证 | 判定 |
|---|---|---|---|
| **F-A** | 孤立重复尾拍，+1 commit，粒度 < burst | **0x10f0 撕成 0x10f0+0x10f4 两拍，beat+1，孤立幻影拍，byte2=0x01 完好** | **坐实** |
| **F-C** | 0x10f0 byte2 在途翻 0（lane27 独占跨边界字节） | byte2=0x01 两侧完好，未翻 0 | **本例排除**（rotate 待单独捕） |

**mm_down 挂死 = F-A 亚型实锤：lane27 0x10f0 16B 写在 XDMA SG→降宽→wrapper W 通道被撕裂成两拍，导致 commit 多计一拍（qacnt=计划+1），多出的 vld=0 半词入队 → 引擎 cru[0]=0 永不完成 → 下游饿死 → 挂死（hw=sw+1, 0x028 bit3, 0x04c bit27）。**

---

## 六、第二挂死批独立复现（复位重测铁律：≥2 次同签名）

遵"板上测试勿只做一次"铁律，**第二跑独立复挂**（复位后重跑，逐 launch 掷骰本轮落在 LAUNCH 44）。run2 = `/home/zwz/b3_v14_loop/loop_*.csv`（24 dumps），挂死批 = **loop_23**（LAUNCH 44，INT=0x002b2c01，hw=0x2c=44 sw=0x2b=43，IQ_EN=0xc000000=LDB）。

### 挂死批 #2（loop_23 / LAUNCH 44）vs 健康紧邻批（loop_22 / LAUNCH 42）逐拍

两批同为 4 指令 LDB 批、首批 run 结构完全平行，唯一差异在 **0x1100 尾拍本体被撕裂**：

```
              健康批 loop_22 (LAUNCH42)          挂死批 loop_23 (LAUNCH44)
  win= 63   0x10f0 wstrb=0xffff byte2=0x01    0x10f0 wstrb=0xffff byte2=0x01   ← 首拍本体两侧完好
  win= 64   0x1100 wstrb=0x003f (整拍 trigger) 0x1100 wstrb=0x000f (只剩 lane0-3) ← 尾拍被截断
  win= 72      — 无此拍 —                      0x1104 wstrb=0x0030 (幻影 lane4-5) ← 撕出的第二拍
```

- **健康的 `0x1100/wstrb=0x003f`（单拍覆盖尾拍 6 字节 lane0-5）在挂死批被撕成 `0x1100/wstrb=0x000f`（lane0-3）+ `0x1104/wstrb=0x0030`（lane4-5）两拍：`0x000f | 0x0030 = 0x003f` = 健康单拍 wstrb。beat +1。**
- **本轮撕裂拍正中 0x1100 尾拍本体（commit 触发拍）**——"重执行一拍 → +1 commit"在挂死批 #2 是**直接撕裂 commit 拍**，无需经首拍间接推断，机制链更直白。
- 0x10f0 首拍 wstrb=0xffff、byte2=0x01 两侧完好 → 再次**排除 F-C 内容腐蚀**。

### 全批统计（撕裂拍专属于挂死批，两跑互证）

| 跑 | 健康批 | 挂死批 | 撕裂签名 |
|---|---|---|---|
| run1 | loop_1/loop_2（0x10f4=0，0x1104=0） | **loop_3**（LAUNCH 4） | **0x10f4 幻影 +1**（首拍 0x10f0 撕） |
| run2 | loop_1…loop_22（22 批全 0x1104=0，0x10f4=0，0x1100wstrb 恒 0x3f，0x10f0wstrb 恒 0xffff） | **loop_23**（LAUNCH 44） | **0x1104 幻影 +1**（尾拍 0x1100 撕） |

**两跑共 24 个健康批全零幻影；唯二的幻影撕裂拍分别出现在两次挂死批，且撕裂位互补（run1 撕首拍 0x10f0、run2 撕尾拍 0x1100）——同一 F-A 在途撕裂机制、不同 burst 内撕裂点，与"逐 launch 掷骰 + 粒度 < burst"完全自洽。复位重测铁律满足（2 次独立挂死同签名）。**

---

## 七、产物

| 文件 | 说明 |
|---|---|
| `/home/zwz/b3_v14_loop_hang1/loop_3.csv` | **挂死批 #1 GIF 捕获**（LAUNCH 4，0x10f4 幻影拍，首拍撕裂） |
| `/home/zwz/b3_v14_loop/loop_23.csv` | **挂死批 #2 GIF 捕获**（LAUNCH 44，0x1104 幻影拍，尾拍撕裂） |
| `/home/zwz/b3_v14_loop/loop_1…22.csv` | run2 健康批对照（22 批全净） |
| `/home/zwz/b3_v14_loop_hang1/loop_1.csv` `loop_2.csv` | run1 健康批对照（stage0/stage1） |
| `/home/zwz/_ila_loop.tcl` | 重布防循环捕获 tcl（可复用） |
| `/home/zwz/_b3_loop_run.sh` | 循环捕获编排脚本 |
| `/home/zwz/_b3_slot.py` `_b3_hangdetail.py` | 槽窗字节重建 / 逐拍明细分析 |
| `slv1_v14_b3_response_20261108.md` | 本报告（本地 + 服务器 `/home/zwz/`） |

**现场**：挂死批 #2（LAUNCH 44）现场 NO_AUTO_RESET 保留中（未复位未重烧），可随时补捕 rotate（F-C 亚型）或按 RTL 指示处置。

---

*B3 一锤定音（两跑互证）：挂死批 lane27 写拍在 XDMA SG→降宽→wrapper W 通道被在途撕裂成两拍——run1 撕首拍 0x10f0（wstrb 0xffff→0x000f + 幻影 0x10f4）、run2 撕尾拍 0x1100（wstrb 0x003f→0x000f + 幻影 0x1104），均 beat+1、byte2=0x01 完好。24 健康批全零幻影，唯二撕裂拍专属两次挂死批。F-A 结构性实锤（2 次独立复现），F-C 排除。host 计划/写序双脱罪后，三方齐指病灶在 XDMA SG 执行域 W 通道。*
