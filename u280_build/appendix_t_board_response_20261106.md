# 附录 T 板上实测应答 — host 侧三件事交付（2026-11-06）

**数据基础**：1105(v13) bit，mm_down 确定性挂死（INT=0x00020200）NO_AUTO_RESET 保现场；T-SUBMIT syscall 轨迹插桩
**采集工具**：插桩版 `u280.py`/`board_runners.py`（`_apply_tsubmit_patch.py`，备份 `.bak_presubmit`）、`_slv1_ila_repro2.py`、静态重建

---

## T.2 T-SUBMIT —— 判决落锤：分支 (b)，提交完整，病灶回到 FPGA 数据面

**实验**：`LLAMA2_TSUBMIT` 门控插桩 `u280._slv1_flush_iq` 两处 pwrite（preplan 直推 + 非 preplan 合并），逐笔记录 `(stage, run_idx, offset, len, pwrite_ret)`，复现 mm_down 到挂死。

### 轨迹收据（/tmp/tsubmit_mmdown.log，1118 行）

| 判据 | 实测 | 判读 |
|---|---|---|
| 总提交 | s0×1 + s1×7 + s2×1110 = **1118** | 三 stage 全发射 |
| **s=2 提交数** | **1110/1110**（run=0..1109 全到） | 挂死 stage 完整提交 |
| **run#878** | `off=0x1084 len=16 ret=16` | 截断段第一笔**已提交且成功** |
| **run#959** | `off=0x108c len=16 ret=16` | 第二笔 16B 同样成功 |
| **尾部段最后一笔** | `s=2 run=1109 off=0x10ba len=10 ret=10` | 0x10ba lane 槽 commit 已提交 |
| **ret≠len 行数** | **0** | 1110/1110 全部完整返回，无短写/错误 |
| 提交截断 | **无** | 日志不停在 878、#878 无 short/error |

### 判决（按附录 T.2 判词）

**1110/1110 全 ret==len** → 驱动认为 1110 个 SG transfer 全部完成（SG 完成 = IRQ + 描述符状态写回，write() 才返回 len）→ **丢失段在"引擎声称完成"与"GIF 见到写"之间 = XDMA M_AXI → NoC → wrapper → GIF 数据面**。

**含义反转成立**：提交完整 + 完成 IRQ 齐全 + 线上无写（Q.2 收据 lane 18-22 qacnt=0）= **病灶回到 FPGA 数据面（XDMA IP/互连层），不再是 host 域**。

**按 T.2 规定，(b) 之后必须先跑 T3 再下任何结论**（见 T.3 节前置受阻）。

---

## T.1.② pacing 旋钮定性 —— P-WINDOW 生死关答案：**stage 间节拍，脉冲内洪峰未变**

**精确定义**（`_slv1_ila_repro2.py:34`）：`LLAMA2_ILA_PACE` patch 的是 `U280._start_and_wait`，sleep(PACE) 发生在**每 stage 的使能/启动点**——前一 stage 下载流已发完之后、下一 stage START 之前。

**关键事实**：下载流（`_slv1_flush_iq` 的 pwrite 序列）**在 pace 下完全不被节流**——每个 stage 内的 1110 笔 pwrite 仍背靠背连续发射，洪峰（单 stage 描述符洪峰）不变。

**按附录 T.1 决策树**："pace 免疫的降速若是 stage 间 sleep → 脉冲内洪峰未变 → P-WINDOW（队列深度型）仍活"。**答：是 stage 间 sleep，洪峰未变 → P-WINDOW 仍活**。

---

## T.1.② 驱动 grep 清单 —— libxdma 描述符环语义

源码树 `/home/zwz/Jianyuan-host_xdma/linux-kernel/xdma/`（libxdma.c/h），`xdma.ko` 已加载（5.15.0-139-generic）。

| 项 | 实测 | 判读 |
|---|---|---|
| `struct xdma_desc` 大小 | **32B**（control+bytes+src/dst 各 lo/hi+next lo/hi，`__packed`） | 32B SG 描述符，与 RTL 钉死一致 |
| 每 4KB 页描述符数 | `XDMA_PAGE_SIZE=0x1000`，"number of descriptors in a page is **128**"（libxdma.c:642 注释） | **128 个/4KB 页** |
| `XDMA_PERF_NUM_DESC` | 128（libxdma.c:55，perf 测试用） | 环/块粒度 128 |
| `desc_idx` 循环索引 | 有：`struct xdma_transfer.desc_index`（首个 desc 索引）+ `engine->desc_used`（累计用/减） | 逐 transfer 跟踪 desc 索引 |
| transfer 队列深度上限 | `XDMA_ENGINE_XFER_MAX_DESC=0x800`(2048) / `CREDIT_XFER_MAX_DESC=0x3FF`(1023) | 单 xfer 最多 2048 desc |
| write() 返回与完成 IRQ 耦合 | **`xdma_xfer_submit` 同步**：等待 `TRANSFER_STATE_COMPLETED`（= 引擎 IRQ + 描述符状态写回）后 `done += xfer->len`，返回 `done`（字节数） | **write() 返回 len ⇔ 引擎 IRQ 已发 + 状态已写回** |

**T-SUBMIT 判据的驱动级支撑**：`write() 返回 len` 意味着 SG transfer 完成（IRQ + 状态写回）已发生——所以 1110/1110 ret==len 证明**引擎层面 1110 个 transfer 全部"声称完成"**，丢失必在其后（M_AXI→NoC→wrapper→GIF）。

---

## T.3.② P-WINDOW 文本验证 —— 全 8 case 逐 stage 脉冲表（一行 awk 的事）

| case | 结果 | maxpulse | 挂 stage 脉冲 | 顶 3 脉冲 |
|---|---|---|---|---|
| decode/rsqrt | ✅ PASS | 205 | s1 | s1:205 |
| decode/rotate_half | ✅ PASS | 66 | s3 | s3:66 |
| decode/reduce_mean | ✅ PASS | **694** | s14 | s14:694 ×15 同形 |
| prefill/reduce_mean | ⚠️ DICE | **701** | s436 | s436:701 等（贴 ~694 边界） |
| prefill/rotate_half | ❌ HANG | **66** | s189 | s189:66（**与 PASS 的 decode/rotate 同脉冲**） |
| decode/mm_qkvo | ❌ HANG | **1110** | s32 | s32:1110 等 |
| decode/mm_down | ❌ HANG | **1110** | s86 | s86:1110 等 |

### P-WINDOW 判读（分家族）

- **mm 家族（qkvo/down）**：maxpulse=**1110 > 694**（reduce_mean 最大值）——"挂点 stage 脉冲全 >694"**成立**，P-WINDOW 对 mm 家族仍是唯一兼容读法。
- **⚠️ prefill/rotate_half 反例**：maxpulse=**66**，与 PASS 的 decode/rotate_half（66）**完全相同**——**脉冲长度无法区分这两个同 pulse 一挂一过的 case**。纯"长脉冲压垮"模型对 rotate 家族死亡。
- **prefill/reduce_mean（骰子）**：maxpulse=**701**，贴 ~694 边界（比 decode/reduce_mean 大 7）——骰子可解：701 略超 694 死点边界，处于临界，逐 launch 状态决定是否越界。

**综合**：P-WINDOW **对 mm 家族存活**（1110 唯一兼容），**对 rotate 家族本就另列病灶**（附录 P.3 已证 err_ldbaxi 独立信用链事件，非队列深度型）。脉冲长度作为统一判别轴**部分作废**——mm 家族由脉冲门控，rotate 家族由 LDB 信用链门控，两家族判别轴不同。

---

## T.3 T3（download_addr 0x1090）—— 前置受阻，待 RTL 交付捕获脚本

**按 T.2 规定**：T-SUBMIT (b) 分支后必须跑 T3 线级终审（download_any 正控 + download_addr 0x1090 跑 mm_down 到挂死，0x1090 是否触发 = 尾部是否到 GIF）。

**⚠️ 前置受阻**：附录 R.4 声明"capture_hw_ila.tcl 新增 download_addr 模式"**未同步到服务器**——

- 服务器现有 `capture_hw_ila.tcl`（`/home/zwz/u280_debug_auto/scripts/` 与 `u280_debug_pkg_verify/scripts/`，md5 同为 `1ed66daa597e32698200336cd950f200`）只支持 `load|compute|store|start` 四种模式，**无 download/download_any/download_addr**（grep 无匹配，argc 校验只 5 参无地址位）。
- 现有 `_ila_capture_v13.tcl` 只支持 `neq`/`eq` 全 63 位比较，无 region 限定/bit62=1 ∧ addr[13:0]==0x1090 触发支持。

**给 RTL 的请求**：交付含 `download_addr` 模式的更新版 capture_hw_ila.tcl（附录 R.4 语法：`vivado -mode batch -source capture_hw_ila.tcl -tclargs download_addr OUT_DIR HW_SERVER_URL LTX_FILE TIMEOUT_MIN 0x1090`，触发 = gif_wr bit62=1 ∧ addr[13:0]==0x1090）。到位后 T3 ~15 分钟可跑。

---

## 给 RTL 的应答（汇总）

1. **T-SUBMIT 终判（分支 b）**：mm_down s=2 **1110/1110 全 ret==len**（run#878/959 在内，尾部 run=1109 成功），提交完整无截断 → **丢失段在"引擎声称完成"与"GIF 见到写"之间 = XDMA M_AXI→NoC→wrapper→GIF 数据面**。含义反转成立：**病灶回到 FPGA 数据面（XDMA IP/互连层），不再是 host 域**。
2. **pacing 旋钮定性**：stage 间 sleep（patch `_start_and_wait`），下载流内洪峰未变 → **P-WINDOW 仍活**。
3. **驱动清单**：32B desc、128/4KB 页、desc_idx 循环索引、xfer 深度 2048/1023、write() 同步（完成=IRQ+状态写回才返回 len）——T-SUBMIT 判据的驱动级支撑完备。
4. **P-WINDOW 脉冲表**：mm 家族 maxpulse=1110>694 成立；prefill/rotate maxpulse=66 与 PASS 同脉冲 → 纯脉冲长度模型对 rotate 家族死亡（其病灶本属 LDB 信用链，附录 P.3）；prefill/reduce_mean 701 贴 694 边界 → 骰子可解。**脉冲门控仅适用 mm 家族，非统一判别轴**。
5. **T3 前置受阻**：download_addr 模式 capture 脚本未同步（服务器现有版本无该模式），请 RTL 交付更新版 capture_hw_ila.tcl。到位后 T3（0x1090 线级终审）~15 分钟可跑。

**当前病灶坐标**：XDMA SG 引擎执行层 → M_AXI → NoC → wrapper → GIF 数据面。T3 是把"引擎声称完成"与"GIF 见到写"之间这最后一哩钉死的唯一实验。

## 复现

```bash
# T-SUBMIT 插桩复现 mm_down 到挂死
echo zwzly123 | sudo -S env LLAMA2_TSUBMIT=/tmp/tsubmit_mmdown.log \
    LLAMA2_NO_AUTO_RESET=1 LLAMA2_ILA_PACE=0 \
    python3 -u /home/zwz/_slv1_ila_repro2.py decode_matmul_nt_w4f16_down:0

# 判决: ret≠len 行数(应空) / run878/959 / s=2 提交数
awk '{l=0;r=0;for(i=1;i<=NF;i++){if($i~/^len=/)l=substr($i,5);if($i~/^ret=/)r=substr($i,5)};if(l!=r)print}' /tmp/tsubmit_mmdown.log
grep -E 'run=(878|959) ' /tmp/tsubmit_mmdown.log
grep -c '^s=2 ' /tmp/tsubmit_mmdown.log   # =1110

# 软复位释放现场
echo zwzly123 | sudo -S python3 /home/zwz/_p13_collect.py --reset
```
