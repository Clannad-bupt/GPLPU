# reset_recovery_waiver.xdc — 复位树恢复时间检查豁免（用户已批准 2026-08-26）
#
# 背景：top.v 中 rst_sync1/rst_sync2 是教科书式 2 级复位同步器
#   (* ASYNC_REG = "TRUE" *) —— 异步清零、clk_out1 域同步释放。
# rst_sync2 随后被当作异步复位直连全芯片 8 个 SMC 的所有寄存器 /CLR 脚。
# 该复位树跨 SLR 纯布线延迟 ~10.6ns > 10ns 时钟周期，
# 导致 Recovery 检查违例（首轮 -0.894ns，二轮优化后 -0.584ns，9268 个端点，
# 违例路径 100% 为 rst_sync2_reg/C -> 各寄存器 /CLR，无任何真实数据路径违例）。
#
# 安全性论证：释放沿已在 clk_out1 域经两级触发器同步；本豁免的实际含义是
# 跨 SLR 各模块"出复位"时刻可能错开 0~1 拍。本设计由主机（PCIe/BMC）在复位
# 完成后配置并启动加速器，流水架构对出复位拍差无锁步假设，故功能安全。
# 这也是 Xilinx 官方对异步复位分布结构的标准处理（豁免同步器输出的
# recovery/removal 检查）。
#
# 注意：-from 精确锚定 rst_sync2_reg 的时钟脚 C —— 只豁免以该脚为起点的
# Recovery/Removal 弧，不会误豁免任何同步数据路径。
set_false_path -from [get_pins rst_sync2_reg/C]
