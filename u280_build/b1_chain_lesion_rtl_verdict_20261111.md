# RTL 终裁 — B1 链挂死病灶定位（2026-11-11）

**对应**：`_rtl_b1_chain_triage_report.md`（host 三段分诊）
**一句话**：**病灶在描述符链构建/取指域（host 驱动侧或 XDMA 链引擎），不在 RTL。**
板捕 chain 流与 pwrite 流**并不逐位相同**——host 的"28 拍全对"结论只对照了前 2 拍；
完整 28 拍机械解析显示送达流被重排（幻影写对 + 尾拍撕裂清零 + 整 run 丢失），
v16 dispatcher 把这条流**严格按设计**处理成 "lane26 多 1 笔 invalid 词 + lane27
缺 1 词且 1 词尾清零"，与板上 err 签名逐位吻合。VCS 重放已三方互证闭合。

---

## 一、host"逐位相同"结论为何站不住

host 的 pwrite 对照窗只装下 **2 拍**（逐 desc ioctl 拍间隔 µs 级），"28 拍逐位相同"
的实际证据 = 前 2 拍相同。我们把 chain csv 全部 4096 样本按 bit62=1（探针
`dbg_smi_gif_wr = {gif_valid&&gif_write, addr[13:0], wstrb, wdata[31:0]}`，
smi_top.v:369，bit62=0 行为陈旧地址空转）机械过滤，得 **28 有效拍**
（= 板 sid_beat=28 ✓），其中 **16 数据拍 + 12 零拍**。

计划 7 写 `[14B×3@0x10e4, 34B@0x10e4, 20B×3@0x10f2]` 的干净流 = **15 数据拍**。
chain 实测 16 数据拍，且后段几何偏离计划——三处异常：

| # | 样本 | 异常 | 计划应为 |
|---|---|---|---|
| A | 3099-3100 | **幻影写对** `(0x10e4/fff0)` + `(0x10f0/00ff, data=0x0040000e)`：第 5 个写落在 **0x10e4**（desc3 的地址）而非 0x10f2 | 20B @ **0x10f2** |
| B | 3115, 3123 | 末 run 的 0x1100 块被**撕开**：`(0x1100/0003, 0x40)` + 4 拍后 `(0x1102/003c, 数据全零)`——bytes2-5 分离且**清零** | `(0x1100/003f, 完整数据)` |
| C | — | **第 3 个 20B run（run6）整体消失** | `(0x10f2/fffc)+(0x1100/003f)` |

**字节守恒对账**：8 个写簇有效字节 = 14+14+14+34+20+20+16+4 = **136 = 计划 136**
——链没丢字节，是把字节**重新排布**了：一拍不少地送进了错误的地址/错误的形态。

### 数据 provenance 实锤（幻影对 = run4 的数据、desc3 的地址）

若幻影对是"desc4 以 desc3 地址错投"，则其 block-0x0F0 bytes0-7 应 = run4 payload[12:20]，
其中 byte2 应 = run4 payload[14] = run4 真实 `0x1100` 拍 byte0 = **0x40**。
幻影拍实采 byte2 = **0x40** ✓（`0x0040000e`）。这不是巧合能解释的——
**幻影对装的就是 run4 自己的 20B 数据，套着 desc3 的地址 0x10e4**。

## 二、VCS 三方互证（终锤）

重建流 = `make_runs()` 金样 payload + 上述三处异常原样注入
（`_b1_chain_beats.hex`，md5 `2d5f6a378c01d77baeeee87f4585b9e9`；
几何断言：28 拍 (addr,wstrb) 与 csv **逐拍一致**，不符拒出）。
灌入**真 v16 dispatcher RTL**（simv_gate_v16 = T0 权威门同一二进制），
对照 T1 金样（`_t_golden.hex` = 8 commits：lane26×4 + lane27×4）：

**模型预测（gen_b1_chain_replay.py 先行锁定）**：
- lane26 = **5 commits**（金样 4）：#0-3 全对，#4 = 幻影词（块0x0E0 高12字节×0 ++
  `0x000e`）→ **词 bit0 = 0 = invalid**
- lane27 = **3 commits**（金样 4）：#0/#1 全对，#2 词字节 16-18 被清零
  （= 块 0x100 bytes2-5，零片段所致），run6 丢失 → 金样剩 1 笔
- 合计 FAIL 3 errors

**VCS 实测（job 7007，MD5_FRESH_OK try 1）逐行命中**：
```
[ERR] @555000 lane 26: extra commit, golden empty
[ERR] @835000 lane 27 commit#2: data mismatch
      got=00000000000000008947f8fa458d7332be2bffa20d8e1995
      exp=0000000000aed36c8947f8fa458d7332be2bffa20d8e1995
[ERR] lane 27: 缺 1 笔 commit（金样剩余）
[TB] REPLAY FAIL: 3 errors
```

**板上签名对照**：invalid04C = 0x04000000（**仅 bit26**）+ err028 = 0x00000004
（bit2 = err_ldb = lane26 引擎）+ DONE=0 —— 与仿真逐点吻合：

| 板上现象 | 仿真机制 |
|---|---|
| invalid04C **bit26 单独**置位 | lane26 第 5 词 bit0=0 被派发 → invalid_issue；lane27 无 invalid 词（词有效但内容错/缺）→ **bit27 不置位** ✓ |
| err028 bit2 | lane26 invalid 派发触发该 lane 引擎 err ✓ |
| qacnt 冻结 + DONE=0 | lane26 invalid → 门控；lane27 程序等第 4 条指令（队列只有 3 词）→ 永久 stall ✓ |
| sid_beat=28 | 链送达 28 拍 ✓（拍没丢，内容错了） |

**v16 dispatcher 脱罪**：同一条流，把幻影/撕裂/丢失三处异常拿掉（= pwrite 干净流，
27 拍），v16 在 T0 权威门 12/12 PASS；加上异常，v16 的输出**精确等于**板上队列状态。
dispatcher 没有制造任何一笔错误 commit——它只是忠实接收了被重排的流。

## 三、给 host 的排查清单（驱动/引擎域，按嫌疑排序）

异常 A/B/C 全部落在 **desc #4-#6**（前 4 个 desc 逐拍正确），且形态是
"desc4 地址错投 + desc6 数据段丢失/清零"——请沿链构建 → 链取指顺序查：

1. **链构建侧（u280.py / .ko ioctl handler）**：printk/dump 驱动实际收到的 7 个
   `_IQBatchDesc`（ep_addr/len/data 前 16B md5），与打包前对照——desc4 的 ep_addr
   进驱动时是 0x10f2 还是已经是 0x10e4？nents 是 7 还是 8？
2. **引擎描述符表**：dump 驱动转译后的 32B XDMA 引擎描述符链——第 5 条的
   ep_addr/len 是什么？（用户态 88B/条的 `_IQBatchDesc` 到引擎 32B/条的转译
   是 B1 patch 新代码，重点。）
3. **struct 布局复核**：userspace `struct.pack("<QI I 8x64s")` = **88B**/条 vs
   内核 `sizeof(struct xdma_iq_desc)` = **80B**/条。前 4 desc 正确说明两边布局
   实际一致（否则 desc1 就乱了），但请 `printk(sizeof)` 留证一次。
4. **"64B 对齐拆分仍挂"不奇怪**：病灶不是地址对齐，是描述符内容/取指——
   对齐实验不改变 desc 表内容，挂死复现符合预期。
5. **建议加链自检**：每次链 flush 后读 sid_beat（0x02C 起）——本 case 干净流
   = 27，链病态流 = 28，**一读即辨**，零新探针。

### 板上终锤（可选，一读即证）

下次复挂时读 **lane26/lane27 的 qacnt**（0x040+26×4, 0x040+27×4）：
预测 **lane26=5, lane27=3**。命中即队列状态与仿真完全同一。
（原报告读的 lane29=40/lane30=24 是 stage0 残留——stage1 的 136B 只覆盖
字节 228-261 = lane 26/27，够不到 29/30。）

## 四、B1/B2 路线判定

- **RTL 侧无罪、零改动需求**：写通路（SGDMA→升宽→dispatcher→队列）对
  back-to-back 链拍的吸收完全符合 §5 放行裁定；病灶在描述符域。
- **B1 救回路径在 host 侧**：修好链构建/取指后重测即可（仍免新 bit）；
  验收建议加上 §三.5 的 sid_beat 自检 + 本案例 7-desc 场景回归。
- **B2 降级为备胎**：不再"必须"；若 host 侧修复触到 XDMA 黑盒壁垒再启用。

## 五、附产物留档（与链挂死不同签名，独立病灶，暂不追）

manual-START 形态 5/5 挂：err028=0 / invalid04C=0 / **sid_beat=27（= 干净流拍数）**
/ qacnt 32,32。送达干净 + 无 err + 不消费 = 真·消费侧 stall——但 manual-START
绕过 `_start_and_wait`（CSR 序列 / DONE 预清缺失），大概率是**流伪影**而非 RTL 新
病灶。若 host 要用 manual-START 做调试手段，请先补齐 CSR 序列再复测。

## 六、文件与指纹

| 文件 | md5 / 说明 |
|---|---|
| `v16b4ch_p1.csv` | e4c22ead4a317a1a84c88efd753a359a（host 供） |
| `v16b4pw_p1.csv` | 3f08cc60ec5418461d974e8ac86fffa0（host 供，仅前 2 拍有效） |
| `slv1_replay/gen_b1_chain_replay.py` | 生成器（csv 机械解析 + 几何断言 + 模型预测） |
| `slv1_replay/_b1_chain_beats.hex` | 2d5f6a378c01d77baeeee87f4585b9e9（28 拍重放向量） |
| `slv1_replay/sim_gate_v16_b1chain.log` | job 7007 VCS 输出（REPLAY FAIL: 3 errors） |
| `slv1_replay/run_b1_chain_gate.sh` | bsub 脚本模板（beats base64 内联 + md5 鲜度闸） |

复现：`cd slv1_replay && python3.12 gen_b1_chain_replay.py`（生成+预测），
`bsub -q normal -o b1chain_gate.log < <(sed "s|@@B1CHAIN_B64@@|$(base64 -w0 _b1_chain_beats.hex)|" run_b1_chain_gate.sh)`（VCS）。
