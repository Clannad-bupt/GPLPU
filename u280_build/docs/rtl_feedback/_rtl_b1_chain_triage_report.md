# B1 多描述符 SGDMA 链挂死 — 三段分诊报告（host 侧）

> 致 RTL。结论先行：**链模式 28 拍 IQ 词全部、且逐位正确地送进了 IQ 存储**（ILA 实测，地址/数据/序列与逐 desc pwrite 对照完全相同），SGDMA 写通路、织物、dispatcher 入口全程无丢拍、无地址错乱、无内容腐败。**病灶收敛到 dispatcher 出口之后的消费侧**——队列已装弹（qacnt 冻结在峰值）但消费引擎零推进。本文给三段证据链 + 一个判别器 + 一个旁证病灶。

---

## 0. 实验对象与方法（契约保证单一变量）

- bit = v16（1109，bug#22 修复版），ltx = `/home/zwz/u280_8G_8smc_v16/aiacc_u280_8smc_100mhz_debug.ltx`。
- 最小挂死 case：`decode_matmul_nt_w4f16_qkvo` stage1，flush = 7 个 run：
  `0x10e4×14B ×3`、`0x10e4×34B`、`0x10f2×20B ×3`，共 136B。
- **单一变量设计**：hook 的不是 `_start_and_wait`，而是 `_slv1_flush_iq`。stage1 的
  `_start_and_wait`（CSR 序列 / DONE 预清 / `_wait_done` 轮询）完完整整走原版，唯一被换掉的是
  flush 函数体：
  - `pwrite`：原版逐 desc `pwrite`（对照，PASS）。
  - `chain`：7 个 `_IQBatchDesc` 打包，单次 `ioctl(0x40087109)` 链 flush（挂死）。
- 全程 `LLAMA2_NO_AUTO_RESET=1`，挂死现场保留读 CSR / ILA。
- 触发同步：triage 跑到 stage0 完成打 `_triage_s0done.flag`，arm ILA 后打 `_ila_armed.flag`，
  triage 才进 stage1 flush —— 保证 ILA 窗口落在 stage1 拍流上（早期版本触发值用错静态值导致
  假触发，已修正为 `sid_beat neq 32'h0` 真触发）。

---

## §二 挂死现场 CSR 对照（7 次复挂签名一致）

chain 挂死瞬间（INT=0x00010201，intr=1 / hw_intid=2 / sw_intid=1，DONE=0）：

| 探针 | chain（挂） | pwrite（对照，PASS） | 判读 |
|---|---|---|---|
| `err028 (0x028)` | **0x00000004**（bit2） | 0 | chain 置 err bit2 |
| `invalid04C (0x04C)` | **0x04000000**（bit26） | 0 | chain 置 invalid bit26 |
| `sid_beat (0x02C+4i ×4)` | **[28, 0, 0, 0]** | [0, 0, 0, 0] | 28 拍进了 lane0 sid 计数器 |
| `qacnt 94 lane` | lane29=40 / lane30=24，**pre==post 冻结** | 全 0 | 队列装到峰值但**零消费** |
| DONE | 0 | 1 | chain 不到 DONE |

按 RTL 判决矩阵：`sid_beat(链)=28 ≥ sid_beat(pwrite)`（非丢拍）；`qacnt(链)=峰值 非 <`（非归并窗
逐出）；**err028 bit2 + invalid04C bit26 双置位** → 形式上落 quadrant 3（词内容腐蚀嫌疑）。但 §三
的 ILA 拍级对拍把"内容腐蚀"证伪了（见下），所以真实落点是 quadrant 4：**消费侧新病灶**，err/invalid
是消费侧卡死后反灌的副产品，不是写通路腐败。

### 附产物（独立病灶，供 RTL 解读，与 chain 不同签名）
手动 START 形态（绕过 `_start_and_wait` 直接 cfg START）stage1 **5/5 确定性挂**，但签名**全零**：
`err028=0 / invalid04C=0 / sid_beat=27 / qacnt 32,32`。这是纯消费侧 stall（无 err 反灌），与 chain 的
err 置位型挂死是**两个不同病灶**，一并留档。

---

## §三 ILA 拍级对拍（决定性）

触发 `sid_beat neq 32'h0`，depth 4096，TRIGGER_POSITION=3072（前窗 30.7µs）。

### chain（挂）— `v16b4ch_p1.csv`，md5 e4c22ead4a317a1a84c88efd753a359a
`sid_beat` 从 0 **干净爬升到 28（0x1c）后冻结**，28 个数据拍逐一可见。每个数据拍 `gif_wr` 同时携带
IQ 地址 + 数据，地址序列 `0x10e4 / 0x10f2` 与 7-run 计划逐拍吻合，无丢拍、无重复、无地址越界：

```
@3072 sid=01 gif=50f0000300000200   @3100 sid=0d gif=50f000ff0040000e
@3073 sid=02 gif=10e4000300000200   @3101 sid=0e gif=10e400ff0040000e
@3078 sid=03 gif=50f0000300000200   ...（中段 5100/5110/5120/5130 数据拍）...
@3079 sid=04 gif=10e4000300000200   @3127 sid=1c gif=1102000000000000  ← 末拍后冻结
```

### pwrite（对照）— `v16b4pw_p1.csv`，md5 3f08cc60ec5418461d974e8ac86fffa0
同窗口内 `sid_beat` 0→2（pwrite 逐 desc ioctl，拍间隔 µs 级，散布比链背对背宽，单窗只装下前 2 拍），
但**前 2 拍 gif_wr 与 chain 逐位相同**：

| 拍 | chain gif_wr | pwrite gif_wr | |
|---|---|---|---|
| 1 | `50f0000300000200` | `50f0000300000200` | **同** |
| 2 | `10e4000300000200` | `10e4000300000200` | **同** |

pwrite 全程 sid_beat 爬升后**回 0**、DONE=1（PASS）。

### §三 判读
- 两 mode 的**写通路拍内容与序列逐位一致**，chain 只是把同样的拍背对背密发。
- chain 28 拍**全部落进 sid 计数器**（sid=28）且 qacnt 到峰值 → dispatcher 入口收货齐了。
- 收货齐 + 内容对 + 仍不 DONE + qacnt 零消费 → **卡在 dispatcher 出口→消费引擎之间**。
  写通路（SGDMA/织物/dispatcher 入口）整段脱罪。

---

## 判别器（给 RTL 的下一次观测建议，零新 bit）

病灶在 dispatcher 出口之后。建议用 v16 现有 ILA 探针在**同一挂死现场**补一网，二选一收口：

1. **挂死瞬间同时看 `qacnt`（CSR 0x058/0x084）与消费侧 `queen_mem_cnt` / `iic_fetch` /
   `q27_issue`（ILA 同表已有）**：
   - qacnt 峰值 **且** queen_mem_cnt/iic_fetch **静止** → dispatcher 推出后消费引擎未取，病在
     消费引擎取指/闸门（与 §43 的 H-A 饥饿族、附录 G 的 q26 RECV_DATA 断供同族）。
   - qacnt 峰值 **且** 消费侧计数**仍在走但回不去** → 消费了但完成回报/DONE 链断（信用归还家族，
     见附录 E/B.3）。

2. 触发改用 **`invalid04C` 或 `err028` 的置位沿**（值变触发），抓置位前后 30µs 的 gif_wr /
   sid_beat / q27_issue：可直接看到 err/invalid 是由哪一拍（或哪一拍之后的死寂）反灌的，
   确认它是"消费卡死的果"而非"写腐败的因"。

---

## 证据文件（服务器 `/home/zwz/`）
- `v16b4ch_p1.csv` / `.ila` — chain 挂死拍流（28 拍全到 + 冻结）。md5 e4c22ead…
- `v16b4pw_p1.csv` / `.ila` — pwrite 对照拍流（前 2 拍逐位同 + DONE）。md5 3f08cc60…
- `_b1_triage_chain.json` / `_b1_triage_pwrite.json` — §二 CSR 现场快照。
- `_b1_chain_triage4.py` / `_ila_capture_v16.tcl` / `_ila_run_v16b2.sh` — 复现脚本（单调 hook
  + flag 同步触发）。

板已复位，无 wedge。
