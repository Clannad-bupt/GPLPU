# 附录 P 板上实测应答 — host 侧三件事（2026-11-06）

**数据基础**：1105(v13) bit，mm_down / prefill_rotate 挂死瞬（NO_AUTO_RESET 保现场）P.6 修正读单 + P.5 计数器活证对照
**采集工具**：`/home/zwz/_p13_collect.py`（P.6 读单 + XDMA 状态）、`/home/zwz/_slv1_ila_repro2.py`（复现探针）、`/home/zwz/_ila_capture_v13.tcl` + `_ila_run_v13.sh`（gif_wr 触发捕获）

---

## P.5 计数器活证 —— 关键前置，结果出人意料

**结论：v13 CSR 账计数器在健康路径上也不累计，挂死瞬的"非零"才是有效证据。**

| case | 结果 | 0x02C(sid0) | 0x030(sid1) | 0x058-060(qacnt) |
|---|---|---|---|---|
| decode/rsqrt（小下载流） | PASS | 0 | 0 | — |
| decode/reduce_mean（大下载流 9983 写） | PASS | 0 | 0 | 0 |

健康 case 跑完后 ⑦/⑦b **全 0**。两种解读：
- **(a) 计数器没接线/不工作** → 挂死瞬的读数无证据力（但 RTL_VERSION 回绕镜像证明读口映射正确，此解读存疑）
- **(b) 计数器在 batch-done（axi_addr_clr_rise）即清零** → 健康 case 正常完成被清零，挂死 case 停在半空故保留累计值

**挂死瞬 mm_down 的 0x02C=3164 非零** 支持 (b)：计数器是活的，只是健康路径跑完被清了。这同时**修正 P.1 的判读**——"⑦=0"不能单独作为"beats 消失"的证据，必须看挂死瞬（半空态）的绝对值。

---

## P.6 修正读单 —— mm_down 挂死瞬（决定性，推翻"全 0"）

**此前（11-05 回归路径，软复位后读）全 0 是假象；本次 NO_AUTO_RESET 保现场读，真实账全出：**

| 账 | 值 | 判读 |
|---|---|---|
| ⑦ 0x02C sid0 beat | **0x00000C5C = 3164** | **beat 大量到达 dispatcher**（推翻"beats 消失"） |
| ⑦ 0x030 sid1 beat | 0 | sid1 未用 |
| ⑧ 0x034/038/03C inorder | 全 0 | 无 inorder |
| ⑧ 0x040/044/048 underflow | 全 0 | 无 underflow |
| ⑧ 0x04C/050/054 invalid | 全 0 | 无 invalid |
| ⑦b qacnt lane 0-17,23 | 非零（0x00908204~0x0A54A000） | 这些 lane 装配了 |
| **⑦b qacnt lane 18-22** | **全 0** | **§38 挂死 stage 的 lane 子集零装配** |
| 0x004 INT | 0x00020200 | intr=0 err=0 hw=sw=0x02 |
| 0x080 RTL_VERSION | 0x00042200 | 读口映射自检通过 |

**核心定案（修正 P.1）**：mm_down 的 beats **没有消失**——3164 拍到达 dispatcher，无 err，但 **lane 18-22 的 qacnt 全 0**（挂死 stage 工作集的一半：q56-63, q66, q68-70, q93 无数据）。病灶在 **dispatcher 装配**：beat 到了，但特定 lane 子集没被装配/分发，队列饿死死锁。不是 SGDMA 写通路整段丢失，是**部分 lane 的装配缺失**。

---

## P.3 可证伪预测验证 —— prefill_rotate 证伪"同源同粘滞"

**P.3 预测**：若 err_ldbaxi(bit3) 当且仅当 inorder|underflow|invalid 之一置位，则 prefill_rotate 挂死瞬 0x034 bit27 应非零。

**实测（prefill_rotate 挂死瞬）**：

| 项 | 值 |
|---|---|
| ⑧ 0x034 inorder | **0x00000000（bit27 未置位）** |
| ⑧ underflow/invalid | 全 0 |
| ⑦ 0x02C sid0 beat | 14（beat 到达） |
| 0x004 INT | 0x000B0C01（intr=1 hw=0x0c sw=0x0b，**与回归 hw=sw+1 不同**） |
| 0x028 err_agg（回归路径） | 0x00000008 |

**判定：P.3 证伪。** err_ldbaxi 置位但 inorder/underflow/invalid 全 0 → err_ldbaxi 的置位条件**不等于** err_detail 三路 OR。它不是"同源同粘滞"的考古层，是**独立事件**（dly_queen 信用链事件，与 rotate 写零的 invalid 拦截不同类型）。prefill_rotate 与 mm 家族**不共享同一最终死因**——mm 是装配缺失，prefill_rotate 是信用链 err。

---

## P.4 gif_wr 双触发捕获 —— 完成（4 脉冲全收，决定性）

**触发**：`neq63'b0`（accept-only 等效，不依赖 accept/addr 位索引——v13 探针 RTL 源码未交付）。
**探针**（v13gifB_p1-4.csv，32768 深、pos=depth/4）：`gif_wr[62:0]` + `sid_beat[31:0]` + `addr_clr` + `lane_dyn[158:0]` + q27 全链（iq27_wri/iic_fetch/queen_mem_cnt/issue/done_bitmap）+ cru_ldbaxi/stbaxi + iq_vld27/25。

### 4 脉冲时间线（mm_down 单 case 内）

| 脉冲 | gif_wr 形态 | sid_beat | 判读 |
|---|---|---|---|
| p1 | 1027 拍 0 → 触发拍 0080… → 3069 拍恒 0080… | **恒 0** | **下载 burst 在跑**（触发后 3069 拍连续非零=burst 主体），但 **beat 计数器不累计** |
| p2 | 1027 拍 0 → 0010/0020/0030（3 拍）→ 0 | 0 | burst 收尾，**lane_dyn 全 0**（无 lane 活动） |
| p3 | 同 p2（0010/0020/0030 3 拍） | 0 | 同上 |
| p4 | **4096 拍恒 0024…**（全窗非零） | 0 | **写口被恒置位**——写零变体（§39 rotate 写零同族） |

### 三个硬结论

1. **beats 确实到达 GIF 口**（p1 burst 3069 拍连续非零）——传输侧送达，**再次推翻"beats 消失"**。
2. **sid_beat 计数器在 burst 中恒 0**——⑦账是**事件沿计数**（batch-done 清零型），不是电平累计。挂死瞬 0x02C=3164 是"已完成批次数"，**不是"已收拍数"** → 不能反推"装配了 3164 拍"。
3. **p4 写口恒置位 + lane_dyn 全 0 + q27 全链静默** = **写零变体实锤**：写口被钉死、数据面全零、无任何队列消费。与 §39 rotate 写零同根（C1 传输侧造零）。

### 综合定案（P.4 + P.6）

mm_down 挂死 = **写零变体**（p4 签名）：GIF 写口恒置位、数据面全零、dispatcher 下游全静默。P.6 的"lane 18-22 零装配"与 P.4 的"lane_dyn 全 0"**一致**——不是"部分 lane 不装配"，是**全 lane 无数据可装配**（写零）。病灶在 **SGDMA→GIF 写通路的造零**（C1 家族），非 dispatcher 装配逻辑。

**修正 P.6 判读**：lane 18-22 qacnt=0 不是"装配缺失"，是"写零的自然结果"（全 lane 都零）。dispatcher 脱罪，**病灶回到 SGDMA 写通路**（与 §38 靶心一致，v13 修复未生效）。

### 给 RTL 的修正（覆盖前文 P.6 节结论）

- **病灶回归 SGDMA 写通路造零**（p4 写口恒置位+数据面全零+下游静默），dispatcher/装配逻辑脱罪。
- **⑦账是事件沿计数非电平累计**（sid_beat 恒 0 证），挂死瞬 0x02C=3164 是完成批次数，勿当拍数用。
- **p1 burst 3069 拍证明传输能送达**（健康 burst 存在），造零是 burst 级事件（p4 整窗恒置位），非逐拍随机。

---

## 给 RTL 的修正结论（汇总）

1. **P.1 判读再修正（P.4 后终版）**：mm 家族 = **SGDMA 写通路造零**（p4 写口恒置位+数据面全零+下游全静默），非"beats 消失"（p1 burst 3069 拍证传输能送达）、非"dispatcher 装配缺失"（lane_dyn 全 0 证全 lane 无数据可装配，dispatcher 脱罪）。修 SGDMA 写通路造零治全族。
2. **⑦账口径**：sid_beat 是事件沿计数（batch-done 清零），非电平累计。挂死瞬 0x02C=3164 是完成批次数，勿当拍数。
3. **P.3 证伪**：err_ldbaxi ≠ err_detail 三路 OR，是独立信用链事件。prefill_rotate 与 mm 家族不同死因。
4. **P.5 口径**：CSR 账计数器健康路径被 batch-done 清零，诊断必须用挂死瞬（半空态）读数，不能用跑完后读数。

## 复现

```bash
# mm_down 挂死瞬 P.6 读单
echo zwzly123 | sudo -S python3 /home/zwz/_slv1_ila_repro2.py decode_matmul_nt_w4f16_down:0   # NO_AUTO_RESET 保现场
echo zwzly123 | sudo -S python3 /home/zwz/_p13_collect.py --read-only                          # 读 32 字账
echo zwzly123 | sudo -S python3 /home/zwz/_p13_collect.py --reset                              # 软复位释放

# P.4 gif_wr 捕获（补 sudo 版，已跑）
cd /home/zwz && bash _ila_run_v13.sh '*gif_wr*' neq v13gifB decode_matmul_nt_w4f16_down:0
# 产物：v13gifB_p1-4.csv（p1=下载 burst 3069 拍，p4=写口恒置位写零签名）
```
