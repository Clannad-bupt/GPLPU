# RTL 反馈：bit#4 验收（loop>1 病灶收敛到 lane14 + 读 stride 通路全错 + C 组污染系 host 布局 bug 自纠）

2026-11-18 · host 验收（板：U280，bit#4 已烧录在位）

---

## 0. 交付物与环境

- bit#4：md5 `3c7949ed330a1fdb2a5101ba1f618c91`，ltx `c47d27f0`（与 bit#2/3 相同），目录 `/home/zwz/u280_f2fix_bit4/`。
- 相对 bit#3 仅 2 文件变更：`smi_top.v`（root①：42-bit drain bus 漏连 `.drain_idle` 补连）、`smi_iq_inst_queen.v`（root②：EXTRA_DATA FIFO 指针清零 keep 门控 + rdi_start rd 回滚 + 覆盖写）。
- 验收 case：matmul_w4_qkvo（N=128，K=4096，35 stage：1 清 bank + 16 装载 + 17 计算 + 1 store；偶数计算 stage mask 均 52 lanes 含 lane14，奇数装载 stage 2 lanes=26/27）。
- 镜像布局（本函已修正）：B@0x10000000 / scale@0x20000000 / zp@0x30000000，**每 tile 三镜像各 64KB（NUM_SMC×S=8×0x2000）**，tile t 落在 +t·0x10000；F2 配置 SB=SZ=SS=0x10000、ST=0x100。

## 1. 结论总览

| 验收项 | 判定 | 摘要 |
|---|---|---|
| ② loop=1 回归 | **PASS** | v16_decode_selftest 10/10 + add 2/2，×2 遍，误差位与 v16/F1 金样逐位相同（qkvo=1.221e-4） |
| ③ C 组（keep=0+LOOP>1） | **PASS** | keep=0+LOOP=2 输出与 LOOP=1 **逐位一致 ×2**。此前判 FAIL 系我方探针 bug，已修正并撤回（§4） |
| ① loop>1 核心（B/D 组） | **FAIL** | 挂死病灶从"drain_wait 死锁"收敛到**唯一 lane14**（§2）；另有独立新发现：**读 stride 通路任何非零值即全错**（§3） |

- **root① 修复板上验证有效**：drain_wait 位彻底消失（bit#3 驻留 0x00050001 → bit#4 全程 0）。
- **root② 修复疑似未生效**：实测 union 挂死签名 0x00010001（iter=1 busy=1 more=0）与 README 中"root② 未修时 lane14 挂在 iter1"的预测签名完全一致（§2.3）。

## 2. loop>1 挂死 = lane14（必要 + 充分 + 特异 + 确定）

### 2.1 判别矩阵（每行 ≥2 次复跑，结果逐次相同）

| keep 配置 | LOOP | 结果 |
|---|---|---|
| union（56 lanes） | 2 | HANG @ stage_2 ×2，STATUS 驻留 **0x00010001**（iter=1 busy=1 more=0 drain_wait=0），INT=0x201 |
| union | 3 | HANG @ stage_2，轨迹 0x00000002（iter=2）→ 0x00030001（iter=1 busy=1 more=1） |
| union，PHASE=1 | 2 | HANG @ **stage_4**，0x00030000（iter=0 busy=1 more=1），INT=0x401 |
| stage_2 全 mask（52 lanes） | 2 | HANG @ stage_2，签名同 union |
| 同上 **去掉 lane14**（51 lanes） | 2 | **全 35 stage 完成 ×3**，INT=0x2301 正常 |
| 单 lane 0 | 2 | 完成 |
| 单 lane 15（对照） | 2 | 完成 |
| **单 lane 14** | 2 | **HANG @ stage_4 ×3**，0x00030000（iter=0 busy=1 more=1），INT=0x401 |
| 单 lane 14 | 3 | HANG @ stage_4 ×2（与 LOOP 计数无关） |

结论：**lane14 必要**（去掉即全过）、**充分**（单 lane14 即挂）、**特异**（lane0/15 对照通过）、**确定**（全部 ≥2 次复现）。

### 2.2 挂死形态：跨 launch 残留累积

单 lane14 + LOOP=2：**首次 loop 发射（stage_2）能完成 DONE，第二次 loop 发射（stage_4）挂死**；LOOP=3 挂点不变。即残留按"同一保留 lane 的 loop 发射次数"累积，与迭代计数无关。全 mask 并发时（52 lanes 同时 loop）首个 loop stage（stage_2）即挂。PHASE=1 使挂点从 stage_2 漂到 stage_4（pacing 改变暴露时机），签名与单 lane14 一致。

### 2.3 请 RTL 复核

1. **root②（EXTRA_DATA FIFO 指针清零 keep 门控 + rdi_start rd 回滚 + 覆盖写）在板上疑似未生效**：实测签名与预测的未修形态完全一致。请仿真复现 keep=1<<14+LOOP=2、连发两个偶数计算 stage 的场景，确认修复逻辑是否真正命中（或存在同签名第三根因）。
2. 挂死相位证据：K14 挂在 iter=0 busy=1（第二次发射的**第一遍迭代**内停），union 挂在 iter=1 busy=1 more=0。
3. F2_STATUS iter 字段语义存疑：静息态恒显示 LOOP−1（首拍即 iter=1/iter=2），与"当前迭代号"直觉不符，请确认定义。

## 3. 读 stride 通路：任何非零 SB/SZ/SS 使两遍计算全错（含第一遍）

为绕开 lane14 挂死，用 keep=union&~(1<<14)（55 lanes）+ LOOP=2 + 双 tile 镜像（tile1 在 +0x10000）：

| SB/SZ/SS | ST | out0@base | out1@base+0x100 |
|---|---|---|---|
| **0/0/0** | 0x100 | **== ref0 位精确** | **== ref0 位精确** |
| 0x10000×3 | 0x100 | X（全 32 列错） | X（**与 out0 完全相同**，32/32 列 @5e-4） |
| 0x4000×3（/4） | 0x100 | X′（全错） | X′（与 out0 全同） |
| 0x1000×3（/16） | 0x100 | X″（全错） | X″（与 out0 全同） |

- **零 stride：loop 机制本体全对**——每遍完整计算一遍正确结果、双遍位精确、store 双地址步进生效（base 与 base+0x100 两笔分别写入且值正确；此前"store beat 不步进"的顾虑可撤——ST 通路在板上工作正常）。
- **非零 stride：连第一遍（out0）都错**；两遍写出的值**完全相同**；X/X′/X″ 互不相同（随 stride 取值变）。即 SB/SZ/SS 的作用形态是"**非零即坏、与迭代号无关、非步进**"。字节/字(×4)/beat(×16) 单位换算假说均被 /4、/16 探针排除。
- 错值身份判别（ATOL=5e-4）：不匹配 ref0、ref1、ref0±ref1、2×ref0、2×ref1、列移位、镜像 f16 字节流重解读——是"读地址被带坏后的真实计算"而非寻址置换。
- 请 RTL 排查 SB/SZ/SS 的加法落点：疑似加到了不该步进的地址类（X 激活读 / 内部 UR 地址 / 全部读 beat 统一加），或加法路径与迭代计数解耦（写成常量偏移）。注意 lane14 未进 loop（只跑 1 遍）时零 stride 下双遍结果均完整正确——说明 lane14 单遍结果可被两遍复用，stride 坏值与 lane14 无关。

### 3.1 ILA（union 挂死现场，4096 样本 @100MHz）

全 18 探针零翻转（纯稳态）；唯一差异 `dbg_smi_lane_dyn[158:0]=0x200000000`（**bit 37 置位**；lane37 不在 union/使能掩码内——请一并解释）。其余：glue_busy=1、done_bitmap[27:24]=0、rdi_start=0、iq_vld27/25=0、queen_mem_cnt=0x30c、q27_issue=0x100fb 等（CSV/VCD 在 /home/zwz/ila_b4_iter1busy_20261118.*）。

## 4. C 组污染撤回：host 探针布局 bug（我方），判据③ 实际 PASS

- 根因：探针 `push_mirrors` 曾用 **STRIDE_ZS=0x4000** 推 tile1 的 zp/scale 镜像到 0x20004000/0x30004000——但 zp/scale 每 tile 镜像实为 **64KB**（8 SMC×8KB），0x4000 落点正好砸进 **tile0 自己 zp/scale 镜像的 SMC2-7 段** → 恰好列 0-7（SMC0/1）对、列 8-31（SMC2-7）错，与 F2/LOOP 完全无关。
- 三点闭环：E1a（tile1 三镜像写零 → 列 8-31 全零）、E1c（仅 B(tile1) 写零、ZS 不动 → 全对）、**修正 stride=0x10000 后 C 组两轮全 PASS**（out0 与 LOOP=1 逐位一致）。
- **连带撤回**：bit#2 验收时"loop≥2 连 iter0 也坏"家族观察系同一伪影（当时同样用 0x4000 布局推镜像），相关结论请以本函为准重新解读。生产路径（board_runners.py `MatmulW4Runner.run` 每 tile 同基址覆盖推镜像）不受影响。

## 5. 板上现状与资产

- bit#4 在位，无 wedge；KEEP_MASK 已清零；挂死现场可用脚本确定性复现。
- 判别脚本（/home/zwz/）：`_f2_loop2_probe.py`（四连发主探针，stride 已修）、`_f2_kbisect_b4.py`/`_f2_k14_b4.py`（keep 二分+lane14 定向）、`_f2_un14_b4.py`（union−14 全量 + stride 单位矩阵，argv 空/s0/s4/s16）、`_f2_bvar_b4.py`（LOOP=3/PHASE=1）。
- 数据：`_un14_{out0,out1,ref0,ref1}.npy`（各 stride 档）、ILA `ila_b4_iter1busy_20261118.csv/.vcd`。
- 回退位保留：f2fix_bit3_20261116。

## 6. 请求汇总

1. 仿真复核 root② 修复为何未在板上生效（预测未修签名 = 实测签名 0x00010001）。
2. 排查 lane14 跨 loop 发射的残留累积（首过次挂、LOOP 无关）。
3. 排查 SB/SZ/SS 加法落点（非零即坏、两遍同值、非步进形态）。
4. 解释 lane_dyn bit37 置位与 F2_STATUS iter 字段（静息态=LOOP−1）语义。
