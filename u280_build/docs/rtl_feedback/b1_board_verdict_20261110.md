# B1 批量 SGDMA 板上验证报告 (2026-11-10)

## 结论

**B1 内核态批量方案板上证伪**: XDMA 描述符链含多个 desc 时挂死引擎
(与地址对齐无关)。退化为逐 desc ioctl 后功能正确但无性能收益。
**B1 批量路径默认关闭** (`LLAMA2_IQ_BATCH=0`), 保留代码供 RTL 修复后重测。

## 时间线

| 阶段 | 结果 |
|------|------|
| 驱动 patch (7 patches, 4 files) | 构建通过, insmod 成功 |
| ioctl 号修正 | `_IOW('q',9,ptr)` = 0x40087109 (非结构体大小) |
| 512-desc 微基准 | 0.19ms, done=8192B — ioctl 路径本身通 |
| mm_qkvo B1 批量 (多 desc 链) | **挂死引擎** (execute 超时, INT=0x00010201) |
| 64B 对齐拆分 | 仍挂死 |
| 逐 desc ioctl (count=1) | PASS 3/3, flush 198-206ms |
| Legacy pwrite | PASS, flush 194ms |
| 逐 desc ioctl 开销 | 比 legacy 慢 ~5% (多一次 syscall) |

## 挂死特征

- `ioctl` 返回 0 (驱动侧完成), 但引擎不执行
- `execute 超时 (30.0s): INT=0x00010201 DONE=0x00000000`
- 软复位可恢复
- 单 desc (count=1) 正常, 多 desc 链挂死
- 与 ep_addr 对齐无关 (64B 块内单调也挂)

## 根因推测

XDMA 描述符链模式与 SLV1 接收侧交互缺陷。可能:
1. XDMA 引擎在多 desc 链时产生 SLV1 无法处理的 TLP 模式
2. SLV1 的 AXI 接收侧在多 desc 链时背压/握手异常
3. 描述符链的 adjacent 机制与 SLV1 地址解码冲突

需 RTL 团队用 ILA 在 SLV1 写口探针定位。

## 当前状态

- 驱动: 自构建 xdma.ko 在跑 (含 B1 ioctl)
- u280.py: B1 代码路径保留, 默认关
- 性能: 无提升 (逐 desc ioctl ≈ pwrite)
- 建议: RTL 修复 SLV1 多 desc 链接收后重测 B1

## 文件

- 驱动 patch: `_apply_b1_patch.py` + `_insert_iq_batch.py`
- u280 patch: `_patch_u280_b1*.py` (a-n 共 14 个)
- 测试: `_b1_timing_test.py`, `_b1_ab_test.py`, `_b1_ioctl_bench.py`
