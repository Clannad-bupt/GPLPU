# U280 mul_scalar ILA 定位指南

> **⚠ 2026-10-17 探针已改版（probe_spec v4，w4f16 排错用）**
> 本文下文中的 probe 编号/探针组对应旧版 104 探针构建，已全部失效。
> 新构建只有 22 组 / 227 bit，以 `build/synth_ila/probe_map.txt` 为准；
> 四个阶段的触发源改为稳定命名的 mark_debug 网：
> load=`dbg_smi_cru_vin0[0]`、compute=`dbg_cru_fp16mul[0]`（fp16mul vld）、
> store=`dbg_smi_cru_vout0[0]`、start=`dbg_smi_rdi_start`。
> 触发语义与下文描述一致（按阶段单抓、独占板子、干净状态），仍然适用。

本文用于定位当前 `mul_scalar` 三阶段上板测试中的两个现象：

- stage 0 每次出现额外完成/中断事件；
- stage 2 有时完成、有时超时，但 SMC0 输出始终没有变成 golden。

调试版本只增加 post-synthesis ILA，不修改功能 RTL。一次抓波只分析一个阶段，
每次实验必须独占 U280，并从相同的干净状态开始。

## 1. 使用的文件

```text
bit: build/impl_ila/aiacc_u280_8smc_100mhz_debug.bit
ltx: build/impl_ila/aiacc_u280_8smc_100mhz_debug.ltx
probe map: build/synth_ila/probe_map.txt
```

SHA256：

```text
2e4289d887c32ac9e69a11a0ccc24ba9eee3e61c190c2eae84e8033be448b40c  aiacc_u280_8smc_100mhz_debug.bit
1325d56dfa2165acc42c1d1fbadea047079f01ab9dd1c3413e226b04b47b60fc  aiacc_u280_8smc_100mhz_debug.ltx
```

bit 与 ltx 必须成对使用。Hardware Manager 中选择用户 ILA `u_ila_0`，不要选
HBM 自带的调试核 `u_hbm_0`。

## 2. 当前 case 的预期地址

当前 v3 单 case 是 8-SMC、FP32、每个有效 SMC 最多 255 个 16B line：

```text
input  DDR byte base: 0x0000
scalar DDR byte base: 0x1000
output DDR byte base: 0x2000
SMC0 valid output:    255 lines = 4080 bytes
```

ILA 只观察 SMC0 的 ds2/HBM 通道。这个范围足以定位问题，因为 SMC0 是有效输出
SMC，并且当前 SMC0 的 output compare 已失败。

## 3. 上板前检查

1. 确认没有其他用户运行 runner、Vivado 编程或访问 `/dev/xdma0_*`。
2. 用 debug bit 编程 U280，并在 Program Device 对话框中同时指定匹配的 ltx。
3. 按现有已验证流程恢复 PCIe/XDMA 枚举；确认 `/dev/xdma0_user`、H2C、C2H 存在。
4. 打开 Hardware Manager，确认能看到 `u_ila_0` 和 probe0..probe42。
5. 每次完整 runner 只执行一次。第二次实验前重新建立干净板卡状态，不能依赖当前
   SMI soft reset 清除所有 SMC 内部状态。

runner 命令：

```bash
cd /home/zwz/aiacc_u280_case_pkg
XDMA_TOOLS_DIR=/home/zwz/RTL_FPGA/Jianyuan-host_xdma/linux-kernel/tools \
  ./run_one_case.sh 2>&1 | tee run_ila_$(date +%Y%m%d_%H%M%S).log
```

## 4. 实验 A：定位 load 额外事件

### 触发设置

```text
ILA:              u_ila_0
trigger:          probe14 g_lsu26_state == 1
trigger position: 256（保留少量启动前活动，主要观察完整 load）
depth:            4096
```

先 Arm ILA，再运行一次 runner。该触发点表示 IQ26/LDB 已进入执行状态；即使没有
发出 HBM AR 请求，也能保留现场。`ir_err` 仅适合作为单独错误抓取条件，不适合作为
正常 load 的主触发。

### 先看控制信号

```text
probe0  g_err_ldb
probe1  g_err_ldbaxi
probe3  g_ir_err
probe8  g_done26       # LDB
probe9  g_done27       # LDBAXI
probe13 g_lsu27_state  # LDBAXI outstanding 等待状态
probe14 g_lsu26_state  # LDB outstanding 等待状态
```

判定：

| 波形 | 结论 |
|---|---|
| `g_err_ldb=1` | IQ26/LDB 路径报错 |
| `g_err_ldbaxi=1` | IQ27/LDBAXI 路径报错 |
| `g_ir_err=1`，probe0/1/2 都为 0 | `err_stb` 或 `err_ds`；发生在 stage 0 时优先检查 DS/load 公共路径 |
| done26/done27 过早或多次脉冲 | 完成计数/回传闭合问题，不是 HBM 数据 compare 问题 |
| state 长时间为 1、done 不来 | outstanding 没有排空 |

### 再看 AXI read

```text
probe15 l_arvalid   probe16 l_arready
probe17 l_araddr    probe18 l_arlen
probe19 l_arsize    probe20 l_arburst
probe22 l_rvalid    probe23 l_rready
probe24 l_rdata     probe25 l_rresp
probe26 l_rlast
```

判定顺序：

| 波形 | 结论 |
|---|---|
| 从未出现 `ARVALID` | LDB/LDBAXI 没有发出 HBM read 请求 |
| `ARVALID=1, ARREADY=0` 持续 | read address 通道被下游阻塞 |
| AR 握手后始终没有 `RVALID` | HBM/read return 路径没有返回 |
| `RRESP != 2'b00` | HBM AXI read 明确报错 |
| 返回拍数不等于 `ARLEN+1` 或最后没有 `RLAST` | burst 闭合错误，会造成 outstanding/done 卡住 |
| `RDATA` 全零或与 0x0000/0x1000 输入不符 | 地址映射、初始化内容或 read 数据路径错误 |
| AXI read 完整正确，但 done/error 异常 | LDB/LDBAXI 内部完成计数或 SMI 回传逻辑问题 |

AXI 每拍为 16B，因此正常情况下 `ARSIZE` 应表示 16B beat（值 4）。多 burst 时，
逐个 AR 握手累计 `ARLEN+1`，并与实际 `RVALID && RREADY` 拍数核对。

## 5. 实验 B：定位 store 不闭合/输出不变

实验 B 必须重新建立干净状态并重新 Arm，不能直接在实验 A 后重复运行 runner。

### 触发设置

首选：

```text
trigger:          probe11 g_lsu24_state == 1
trigger position: 20%
```

如果确认 store 会发 AW，也可用：

```text
trigger:          probe27 s_awvalid == 1
trigger position: 20%
```

### 控制信号

```text
probe2  g_err_stbaxi
probe3  g_ir_err
probe6  g_done24       # STB
probe7  g_done25       # STBAXI
probe11 g_lsu24_state
probe12 g_lsu25_state
```

### AXI write 信号

```text
probe27 s_awvalid   probe28 s_awready
probe29 s_awaddr    probe30 s_awlen
probe31 s_awsize    probe32 s_awburst
probe34 s_wvalid    probe35 s_wready
probe36 s_wdata     probe37 s_wstrb
probe38 s_wlast
probe39 s_bvalid    probe40 s_bready
probe41 s_bresp
```

判定顺序：

| 波形 | 结论 |
|---|---|
| state 已启动但无 `AWVALID` | STB/STBAXI 没有发起 HBM write |
| `AWVALID=1, AWREADY=0` 持续 | write address 通道阻塞 |
| AW 已握手但无 `WVALID` | STB 没提供写数据 |
| `WVALID=1, WREADY=0` 持续 | write data 通道阻塞 |
| `WSTRB=0` 或掩码错误 | 总线事务存在，但目标字节不会被写入 |
| `WDATA` 全零 | store 通路可能正常，根因更靠前，需回查 load/compute/UR |
| 最后一拍没有 `WLAST` | write burst 未闭合 |
| W 已完整握手但无 `BVALID` | HBM write response 没返回 |
| `BRESP != 2'b00` | HBM AXI write 明确报错 |
| B 完成但 done25 不来 | STBAXI 完成回传/计数错误 |
| AXI 全部正常但 HBM 0x2000 不变 | 优先核对 `AWADDR` 是否为输出地址及 SMC 地址映射 |

正常写拍应为 16B beat（`AWSIZE=4`），SMC0 输出目标从本通道局部地址 `0x2000`
开始，最多 255 line。

## 6. 最短定位决策树

```text
stage0 有 ir_err？
  是 -> err_ldb / err_ldbaxi 是否拉高？
       是 -> 对应 IQ26/IQ27
       否 -> 检查 DS 公共路径，再看 AR/R 是否闭合
  否 -> AR/R 数据是否正确进入？
       否 -> load/HBM read 问题
       是 -> 检查 done26/done27 与 compute 输入

stage2 输出不变？
  没有 AW -> STB/STBAXI 未发请求
  有 AW、没有 W -> STB 数据侧问题
  有 W、WDATA 全零 -> load/compute/UR 上游问题
  W 完成、没有 B -> HBM response/闭合问题
  B 正常、done 不来 -> STBAXI 完成回传问题
  全正常、地址不是 0x2000 -> store 地址生成/映射问题
```

## 7. 需要保存并回传的材料

每个实验保存：

```text
1. runner 完整日志
2. u_ila_0 波形导出的 CSV 或 .ila/.wcfg 数据
3. Hardware Manager 中 bit 和 ltx 文件路径截图
4. 当次是否为干净启动、是否有其他用户访问板卡
```

不要只截图触发点。CSV 至少应覆盖触发前后的完整 4096 个采样点，这样才能核对
burst 拍数、RLAST/WLAST 和完成信号的先后关系。
