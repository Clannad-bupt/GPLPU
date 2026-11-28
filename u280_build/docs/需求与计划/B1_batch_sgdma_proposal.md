# B1 — IQ 指令批量下发（SGDMA 地址表描述符链）实现方案

**目的**：消除 decode 阶段 IQ 下发的 80% 发射开销（每 launch ~250-580ms，43,000 launch/token → 4.54h/token），把 IQ 推从 ~250ms 压到 <1ms，e2e token 时间 → ~1h（**4.5 倍**）。

**受众**：驱动侧（Jianyuan-host_xdma）+ RTL 侧（背压风险确认）。

**日期**：2026-11-10　**配套数据**：`_v16_perf_profile.py` / `_v16_pwrite_bench.py`

---

## 1. 问题定量（板上实测，非估算）

每 launch（mm_qkvo 35 stage / mm_down 89 stage）：

| 成分 | 耗时 | 占比 |
|---|---|---|
| **IQ 指令下发** | **250-580ms** | **~80%** |
| 引擎执行（快档 poll 0.2ms/settle 0.1ms 后） | 12-80ms | ~15% |
| numpy 权重打包 | ~45ms | ~5% |

IQ 下发的构成（mm_qkvo 单次 launch，2 tiles 实测）：

```
pwrite 36,440 笔 × 12.5µs = 455ms     (291KB, 有效 0.0018GB/s)
```

- 一个 case 的 IQ 程序 = **25,072 个 16B beat**
- 软件合并（`_slv1_flush_iq` A.4 run 计划 + `_slv1_chunk=64`）压到 **18,360 个不可约 run**
- run 长度分布：1 拍 11,680 个（64%）/ 2 拍 6,664（36%）/ 4 拍 16
- **73% 不可约**：beat 槽址不连续（每条 IQ 指令落不同 lane/bank 启动地址），一条 SGDMA 顺流天然只能装 1-2 拍

**每 token** = 43,000 launch（qkvo 512 + gate_up 688 + down 128 = 1,328/层 × 32 层）× 0.38s = **16,340s = 4.54h**。

### 12.5µs 地板的根因（pwrite 微基准，2000 笔均值）

| 地址 | 16B | 32B | 64B | 1KB | 64KB | 1MB |
|---|---|---|---|---|---|---|
| HBM | 12.25µs | 12.9µs | 13.1µs | 15.2µs | 62µs (1.05GB/s) | 772µs (1.36GB/s) |
| SLV1 IQ 窗 | 12.41µs | 11.8µs | 12.4µs | — | — | — |

**HBM 与 SLV1 两条曲线完全重合** → 12.5µs 100% 是"syscall 进出 + 驱动构建描述符 + 引擎启动"的**固定提交开销**，与地址无关；**SLV1 IQ 窗没有任何 SMI 背压**。单笔 ≥64KB 才爬过 1GB/s。

**结论：把 N 笔合成 1 笔 = 省 (N-1)×12.5µs 提交地板，全赢。**

---

## 2. 思路：描述符链批量提交

XDMA 块模式引擎本来就按**描述符链**工作：一次 `write()` 内部就是把用户 buffer 映射成若干 (src, dst, len) 描述符，引擎沿链自走，只有**一次**提交开销。当前 IQ 下发是"每 beat 一笔 pwrite"，18,220 次提交 → 18,220×12.5µs。

把 18,220 个 (beat_data, beat_slot_addr, ≤64B) 描述符**排成一条链一次提交**，提交开销从 18,220 份降到 1 份：250ms → **~12.5µs + 链传输（291KB @ 引擎描述符速率）≈ 1ms 内**。

### 现有驱动的两个相关能力（源码已核实）

- `IOCTL_XDMA_APERTURE_W`（'q', 8，`cdev_sgdma.c:779` → `libxdma.c:3155 xdma_xfer_aperture`）：把一次用户 buffer 传输按 `aperture` 粒度切成多个**连续** ep_addr 小窗分别发描述符。但它的 dst 是 `ep_addr += aperture` **连续自增**——IQ beat 槽址跳变，用不上。
- `transfer_build`（`libxdma.c:2923`）：逐描述符 `xdma_desc_set(src, req->ep_addr, len)`，且 **`req->ep_addr += sdesc->len`**（第 ~2938 行）。**这就是批量化的挂钩点**：把逐 beat 的自增换成用户提供的每 beat 目标地址。

---

## 3. 驱动改动（推荐方案，纯内核态，零 RTL 风险档）

新增一个批量写 ioctl：用户给一张**描述符表**（每条 = 源数据 + 目标 IQ 槽址 + 长度），驱动在一个引擎锁/irq 上下文里沿表构链提交一次。

### 3.1 用户态 ABI

```c
/* 单条: 16B 对齐; len <= 64 (沿用 _slv1_chunk 安全上限) */
struct xdma_iq_desc {
    __u64 ep_addr;      /* 目标 IQ 槽址 (SLV1 窗内绝对地址) */
    __u32 len;          /* 1..64 字节 */
    __u32 pad;
    __u8  data[64];     /* beat 数据 (仅前 len 字节有效) */
};

struct xdma_iq_batch_ioctl {
    __u64 descs;        /* 用户态 struct xdma_iq_desc 数组指针 */
    __u32 count;        /* 描述符条数 (<= engine->desc_max, 见 §4) */
    __s32 error;        /* 出: 0 / -errno */
    __u64 done;         /* 出: 已提交字节数 */
};
#define IOCTL_XDMA_IQ_BATCH_W  _IOW('q', 9, struct xdma_iq_batch_ioctl *)
```

### 3.2 内核态实现（挂在 `char_sgdma_ioctl` 分支）

伪代码，复用 `char_sgdma_map_user_buf_to_sgl` 的映射 + `transfer_build`/`transfer_init` 的提交骨架：

```c
static int ioctl_do_iq_batch(struct xdma_engine *engine, unsigned long arg)
{
    struct xdma_iq_batch_ioctl io;
    struct xdma_request_cb *req;
    struct xdma_transfer *xfer;
    int i, rv = 0;

    if (copy_from_user(&io, (void __user *)arg, sizeof(io)))
        return -EINVAL;
    if (!io.count || io.count > engine->desc_max)   /* 见 §4 容量 */
        return -EINVAL;

    /* 1. 拷入描述符表 */
    struct xdma_iq_desc *d = memdup_user((void __user *)io.descs,
                                          io.count * sizeof(*d));
    if (IS_ERR(d)) return PTR_ERR(d);

    /* 2. 分配 request_cb / transfer (复用 transfer_init 路径) */
    req = xdma_request_alloc(io.count);              /* sw_desc 数组 */
    /* 3. 逐条: 把每条 data[] pin/映射为 src, dst 用表里的 ep_addr
     *    —— 关键: 不走 transfer_build 的 ep_addr += len 自增,
     *       改为逐条 xdma_desc_set(desc[j], src_j, d[j].ep_addr, d[j].len)
     */
    for (i = 0; i < io.count; i++) {
        dma_addr_t src = map_single(d[i].data, d[i].len);  /* 或预 pin */
        req->ep_addr = d[i].ep_addr;                       /* 表给槽址 */
        xdma_desc_set(xfer->desc_virt + i, src, d[i].ep_addr,
                      d[i].len, DMA_TO_DEVICE);
    }
    xfer->desc_adjacent = io.count;
    terminate_last_with_irq(xfer);                  /* 末位 STOPPED+IRQ */

    /* 4. 一次提交, 等完成 */
    res = transfer_init_and_submit(engine, req, xfer, h2c_timeout*1000);

    io.error = (res < 0) ? res : 0;
    io.done  = (res < 0) ? 0 : total_len;
    copy_to_user((void __user *)arg, &io, sizeof(io));
    return io.error;
}
```

**与现有代码的差异只有一处**：`transfer_build` 第 ~2938 行的 `req->ep_addr += sdesc->len` 自增，换成"每条用表里的 `d[i].ep_addr`"。其余（sgl 映射、引擎锁、超时、完成等待、STOPPED+IRQ 收尾）全部复用现成路径。

### 3.3 host 侧调用（u280.py `_slv1_flush_iq` preplan 路径替换）

```python
# 计划缓存 (_SLV1_PLAN_CACHE) 已把 beats 合成 run 表:
# runs = [(off0, seg_bytes), ...]  (off0 相对 SLV1_BASE)
# 批量: 一次 ioctl 提交整张表, 替代逐笔 os.pwrite
descs = b"".join(
    struct.pack("<QI I 8x64s", SLV1_BASE + off0, len(seg), 0,
                seg.ljust(64, b"\0")[:64])
    for off0, seg in runs)
ioctl(h2c_fd, IOCTL_XDMA_IQ_BATCH_W,
      struct.pack("<QI i Q", descs_addr, len(runs), 0, 0))
```

---

## 4. 描述符容量（必须确认）

`engine->desc_max` 是链上描述符上限，由驱动 `alloc_desc` 时决定。

- **mm_qkvo 单 stage** ≤ ~750 beat 级（35 stage / 25,072 beat ≈ 716/stage），按 stage 分批提交，**单批 ≤ ~750 条**。
- **mm_down 单 stage** 89 stage / ~1545 beat ≈ 17-18 beat/stage 级，更小。

按 stage 分批（`_launch_case_tb` 本来就是逐 stage flush），**单批几百条描述符**，远低于常规 `desc_max`（一般 2048-65535）。**无需扩链容量**；若实测 `desc_max` 偏小，host 侧按 `min(count, desc_max)` 切片即可，逻辑已在 run 计划里。

---

## 5. RTL 侧需确认的一个点（背压/间隔容忍）

当前每笔 pwrite 间隔 ~12.5µs，SMI 打包器（`dly_queen` / credit 归还链，§26/§32 语境）有充足时间逐笔消费。批量后引擎以**描述符内连速率**（纳秒级）连发，同一 SMI 写口会在极短窗口内收到密集 burst。

**微基准已证 SLV1 窗无背压**（§1 表：SLV1 与 HBM 同价，无排队）——但那是 host 逐笔、间隔 12.5µs 测的。**批量内连后引擎侧瞬时速率会高得多**，需 RTL 确认：

> SMI IQ 写口/打包器能否承受描述符内连的背靠背 64B burst（~每拍一个）？credit 归还链在连发下会不会饿死/溢出？

- **若可以** → 本方案零 RTL 改动，直接生效。
- **若不可以** → 两条退路：
  1. 驱动在每 K 条描述符后插入一个 NOP/延迟描述符（节流，仍远快于逐笔）；
  2. 回退 B2（连续镜像 + RTL 装载器，见下）——那才是 RTL 主导的方案。

**请 RTL 侧先回答这一个问题**，即可决定走 B1（零 RTL）还是必须 B2（改 RTL）。

---

## 6. 备选 B2 — 连续镜像 + RTL 装载器（RTL 主导，留作 B1 被背压否决时）

- host 把整个 case 的 IQ 内容按槽址铺成**连续镜像**（含空洞填 0，mm_qkvo ≈ 392KB），**一次 h2c 大写**到 HBM 预留区（392KB @ 1.1GB/s ≈ 0.36ms）；
- RTL 加"IQ 装载器"：从镜像区按镜像自带的槽址元数据分发到各 lane 启动 RAM；
- 需要：RTL 新装载器 + 镜像格式约定（[槽址|数据] 对 或 位图+数据）。

收益同 B1（IQ 推 → <1ms），但动 RTL。**仅当 §5 答案为"连发不可承受"时启用。**

---

## 7. 验收标准

1. 单 case（mm_qkvo, max_tiles=2）`_v16_perf_profile.py` 重测：IQ 推 flush 从 ~250ms/launch → **<5ms**。
2. `IOCTL` 批量后逐字节与逐笔 pwrite **一致**（slv1 IQ 窗 host 读回恒零，无法直读校验 → 用**功能对拍**替代：`_v16_decode_selftest.py` 10/10 位精确 PASS ×2，误差与改前完全相同）。
3. e2e（`_e2e_awq_check.py`）1 token 时间从 ~16,340s → **<4,000s**（引擎 ~12-80ms/launch + numpy 45ms 为主）。

---

## 8. 风险与回退

| 风险 | 缓解 |
|---|---|
| 连发 burst 打挂 SMI（§5） | RTL 先确认；不行加节流描述符或退 B2 |
| 描述符表内存 pin 失败 | `memdup_user` + 每 data[] `map_single`，失败逐条回退 pwrite |
| desc_max 不够 | host 按 desc_max 切片分批 |
| 任何异常 | host 侧保留 `U280_NO_FAST_PACKER` 式环境开关 `LLAMA2_IQ_BATCH=0`，一键回退逐笔 pwrite |

**回退档**：`_slv1_flush_iq` 保留原逐笔 pwrite 路径，批量失败/被禁用时自动回落，行为与今天完全一致。
