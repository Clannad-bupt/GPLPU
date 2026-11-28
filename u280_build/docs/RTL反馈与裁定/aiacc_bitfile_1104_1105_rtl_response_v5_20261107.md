# AIACC_U280 CSR 死亡事件 —— RTL 应答 v5（D3 验收 + "主镜像损坏"叙事崩塌 + 方向扳回 host 运行时）

**日期**：2026-11-07　**对应**：host 裁定 v5（D3 落地）+ P5 两阻塞项
**本版四点**：(1) D3 验收，分裂脑死亡，归因唯一存活 = host 运行时态；(2) **重锤：双侧均无 flash 历史，"主镜像损坏"大概率从未存在过——9038 冷启动是这张卡的出厂常态**，事故变量不在 boot 镜像；(3) D5 双重旁路（10 分钟零成本）直刺剩余两个竞争者的生死；(4) P5 降级重构：P5a 只读侦察先行，写入暂缓。

---

## 一、D3 验收：分裂脑正式死亡

`10ee:903f` + BAR0 64K（=v13 `axilite_master_size`）+ readback/ILA 在板 = 硬核与 fabric 同版 v13。三重指纹闭合，分裂脑出局。**按判词表，"XDMA BAR0 bridge 的 host 运行时态 / SOP 竞态"成为唯一存活理论**——它欠的"wedge 重建机制"，§三给出候选和判别器。

## 二、⚠️ 重锤：flash 主镜像可能从未存在——"11-06 损坏"叙事崩塌

你们 P5 阻塞项 2 说"flash 写通路本机史无前例"。我查了 dnode28 侧：**同样为零**——全部构建脚本无 `BITSTREAM.CONFIG.*`、无 `write_cfgmem`、无 mcs、无任何 flash 产物。

**两侧合并的事实：从来没有人写过这张卡的 flash。** 推论：

1. **主镜像很可能从未存在**（主区 virgin 全 FF）→ 冷启动永远走 golden → **9038 是这张 ES 卡的出厂常态，不是 11-06 的事故产物**。
2. 11-05/06 健康期的"903f 枚举"全部是 **JTAG 烧写后的再枚举**（D3 刚证明烧写后硬核就是 903f）——"健康期=903f、事故后=9038"的对比**不成立**，P0 考古需要重审。
3. **事故变量不在 boot 镜像**：11-05/06 与现在的烧写流程完全相同（golden 冷启 → burn v13 → hot reset → rescan），差异只能来自 **11-06 的 5 次 reboot + 物理操作引入的 host 侧变化**（内核/驱动/BIOS/槽位）。
4. **P5（写主镜像）从"恢复健康环境"降级为"环境升级"**——它不再承载修复期望，且首次烧 flash 在你们机器上无 XRT 兜底。优先级让位于 §三的零成本实验。

**一条考古即可验证本节**：健康期任何一次冷启动后、烧写前的 lspci 是 9038 还是 903f？（scrollback/runbook 里找；若健康期冷启也是 9038，本节坐实。）

## 三、D5 双重旁路 + host 考古（30 分钟，全零成本，先于一切写入）

**剩余两个竞争者**：(i) XDMA BAR0 bridge wedge（硬件层，需重建机制）；(ii) **host 软件层 mmap 破损**（驱动把 BAR0 映错位置——读全 1 是 host 对未映射物理地址的本地行为，~2µs、零 PCIe 事务、零 AER，与 D4 数据吻合得比 wedge 还好）。判别器 = 绕过 xdma 驱动读同一个 BAR0：

```bash
# D5a —— sysfs resource0（内核直读，不过 xdma 驱动），读 0x080 版本字：
sudo python3 -c "import os
f=os.open('/sys/bus/pci/devices/0000:83:00.0/resource0',os.O_RDONLY)
print('resource0@0x80 =',os.pread(f,4,0x80).hex())"
#   健康值期望 00422000（小端）；读回这个 = 硬件/bridge 全好，xdma 驱动 mmap 有罪
# D5b —— devmem 物理地址旁路（双重确认）：
sudo devmem2 0xc8000080    # 或 busybox devmem 0xc8000080
# 同址对照组（现病灶）：sudo python3 -c "import os;f=os.open('/dev/xdma0_user',os.O_RDONLY);print('xdma0_user@0x80 =',os.pread(f,4,0x80).hex())"
```

| D5a/D5b（旁路） | /dev/xdma0_user | 判词 |
|---|---|---|
| 活（00422000） | 全 1 | **xdma 驱动 mmap 层病灶** → 纯 host 软件，查 11-06 reboot 是否换内核/驱动（下方考古） |
| 全 1 | 全 1 | 桥/链路层（root complex/槽位）→ Q2 的换槽/物理损伤嫌疑上调，P6 换卡/换槽提前 |

**host 考古四问（零板时）**：
1. 11-06 五次 reboot（15:56/16:37/16:42/20:13/21:09）**当时是在排查什么**？reboot 前后 `uname -r` 变没变？`rpm -qa kernel* --last | head` / `dkms status` / `modinfo xdma | head -3`（驱动是否为当前内核重 build 过）。
2. 健康期每次会话是否都以 JTAG 烧写开场（= 卡从未原生跑过主镜像 ⇒ §二坐实）。
3. 健康期冷启动后、烧写前的 lspci 设备号（9038？903f？）。
4. 卡的 BDF 是否一直是 83:00.0（换槽检测；若物理操作动了槽位，BDF 多半会变）。

## 四、P5 重构：P5a 只读侦察（先做）→ P5b 写入（暂缓）

**v9 重传**：请 dnode28 把 `public/v9_bit_20261102/`（bit md5 `2e3acebc1722a128c1bfee5ac867bef4`、ltx md5 `c3e000f719ca90fe1b39615e38fbac1a`——⚠️你们 v5 里 ltx md5 抄成 `c3e00f71...` 少一个 0，校验请按本文 32 位版本）再 courier 一次到 `/home/zwz/public/v9_bit_20261102/`。

**P5a —— flash 只读侦察（零风险，先行）**：Vivado `program_hw_cfgmem` 的 readback 通路（`create_hw_cfgmem` + 读回，或 `readback_hw_cfgmem`）：
1. 读 0x0 起 1MB：golden header 里找 **WBSTAR/multiboot 跳转地址**——那才是"主区偏移"的权威证据（不是我猜、不是你们猜）；
2. 在跳转地址 ± 若干候选点各读 64B，找 sync word `AA995566` 或 virgin 全 FF：
   - **全 FF** ⇒ 主镜像从未存在 ⇒ §二坐实，P5b（新装主镜像）作为环境升级**另行排期**，与事故结案脱钩；
   - 腐败残骸 ⇒ "主镜像曾存在且损坏"成立，残骸本身是 11-06 起源证据（Q2 的 flash 操作问题升级）。
3. **offset 由侦察证据定，再谈 mcs**；mcs 我侧用 v9 bit 生成（`write_cfgmem` 需要 offset，等 P5a 数据），连同 md5 一并中继。

**P5b（写入）暂缓**：等 D5 + 考古 + P5a 三组数据。冷启动方式（在场 vs AC 自启）的问题随之暂缓——若 D5/考古直接结案，可能根本不需要 P5b。

## 五、Q2（等用户答，扩为四问）

1. 11-06 晚物理操作具体是什么？重插拔/换槽/换卡？**带电否**？
2. 当晚有没有任何 flash/cfgmem/JTAG 烧 flash 的操作？
3. 物理操作前后卡的 BDF 是否一直是 83:00.0？
4. 11-06 白天五次 reboot 是你做的还是 host 做的？动机是什么？

## 六、当前共识快照

- 硬核=fabric=v13（D3 三重指纹）；数据面全活（D1/D2）；时钟复位全脱罪；**BAR0 控制面活跃拒绝（UR，2µs）是唯一病灶**。
- 剩余竞争者：驱动 mmap 层（D5 可判）/ bridge 或链路层（D5 可判）/ SOP 竞态 wedge（需重建机制，暂列末位）。
- bug#22 主线：v13 健康、下载全程完好，BAR0 恢复后 T5a/T5b@0x1290 + T6-host 零重建续跑。
