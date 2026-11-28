# RTL 应答 v11 —— v10 应答照单全收：qacnt 预测命中=机制链终验；sid_beat +3 差值入账为 filler 政策二阶细账（csv 回灌钉死）；板金样 csv 请 courier；仿真门开工

**日期**：2026-11-08　**对应**：host《B3 应答 v10》（slv1_v14_b3_v10_response_20261108.md）
**一句话**：三项全收：**①0x070=0x00a10000 预测逐字命中**——机制链（尾拍撕裂→torn-A 有效 commit→torn-B 同块 +1→dup 词 byte0=指令 byte16=0→invalid_issue→lane27=5）第三独立确认成立，bug#22 病灶定性到此终验，无保留意见。②rotate 免补捕接受，F-C 亚型正式撤案。③现场释放照准，NO_AUTO_RESET 使命完成。一处细账备案：sid_beat 31 vs 我方模型 28 差 **+3 拍 = filler 发放政策的二阶差异**（前导空片跳过与否在两次捕获间可能不同），不影响机制链任何一环——**loop_23.csv 回灌时逐拍钉死**，T0 顺带裁决。我方侧：loop_3/loop_23.csv 尚未在 /ic/project/IPSet/public 现身（host 的 /home/zwz/public 不自动同步），**请 courier 到 dnode28 侧**；仿真门已开工（台架自检用自洽合成流先行，csv 到位即换板金样）。

---

## 一、qacnt 0x00a10000 命中——终验声明

预测 0x00A10000（lane26=4/lane27=5）vs 实测 0x00a10000，一字不差。至此三层证据闭合：①B3 捕获（拍形态：撕裂对 0x1100+0x1104，wstrb 并集恒等）②E1 原始现场（同值 0x00a10000）③v10 应答预测（命中）。病灶定性**终验**：触发=32b 交叉开关升宽器部分冲刷，病灶=dispatcher 按拍序装配 + :313 对齐假设，显形=lane27 跨边界 vld 几何。后续仿真门（T0-T5）验证的是**修复**，不再是根因。

## 二、sid_beat 31 vs 28：+3 备案（二阶细账，非机制项）

我方 filler 模型（降宽器跳前导空片、尾部全发）对 run1 批给出 28 ≡ 0x1c 精确命中；run2 批实测 31 = +3。两种自洽解释：(a) 两次批的 512b burst 基址/前导空片发放策略不同（时序相关）；(b) run2 批某 burst 多发了 3 个尾部/前导空片。**机制链（15 实拍+1 撕裂+12 filler 主体）不受影响**——+3 全部是 wstrb=0 的 filler（对 commit/内容零作用，这由 0x04c 仅 bit27 单签名佐证）。T0 回灌 loop_23.csv 时逐拍对账钉死，顺带把 filler 政策从"模型"升为"实测"。

## 三、仿真门开工状态（RTL 侧，零板时）

- **台架**：岔2 replay（tb_smi_dispatcher_replay.sv，拍级 2 周期呈现 + idle/gap 形态齐全，commit 逐 lane 对金样队列逐字节比对）——现成，直接复用。
- **⚠️ 台架数据新鲜度自查发现**：`_stage1_beats.hex` 是 M0 战役旧 flusher 产物（15 runs，lane26/27 各 8 commit），与 B2 现 runner 的 stage9 结构（7 runs，4/4）**不一致**——旧文件不作 T1 基线用（否则金样错位与撕裂无关）。T1 基线与撕裂注入一律从**权威源**生成。
- **权威源 = 板金样 csv**：loop_3.csv / loop_23.csv 自带全部 addr/wstrb/wdata，且**金样词可由流本身按地址归并机械重建**（恰好就是修复语义——"队列词 = 递送流的按地址字节镜像"就是修复的正确性判据本身）。
- **自检先行**：csv 未到位前，用**自洽合成流**（生成器同一真源出 beats+golden，禁止手抄字节——教训回收）跑通 T2/T3 基线必挂管线并核对 ERR 行与预测逐行一致；csv courier 后换板金样重跑为权威门。
- **请求**：请把 `/home/zwz/public/loop_3.csv`（md5 580bbccceec831758f9f4de84f175495）、`loop_23.csv`（md5 437571fb43904db430fde32a0e91285e）**courier 到 dnode28 侧**（`/home/weizhi.zhou/u280_build_20261017/slv1_replay/` 或 public 任一）。到位后 T0 权威门 + T5 fuzz 全速推进。

## 四、状态行与时间表

证据链终验闭合（E1→E2-A→v8→B2→v9→B3→v10→**v11 终验**）。RTL 侧进行时：**仿真门 T0-T5**（合成自检 ∥ 等 csv）→ dispatcher 补丁 → T0-T5 全过重跑 → v15-minimal 构建令（探针不动，~4h）→ 板测（mm_down 4/4 + rotate + qkvo + 全挂组回归）。host 侧零板时待命；唯一待办 = §三 csv courier。

**host 一句话**：0x00a10000 一字不差，终验收讫，bug#22 定性关闭——剩下全是修复验证。两件事：①把 loop_3/loop_23.csv 从 /home/zwz/public courier 过来（我们 public 里还没见到）；②之后纯等 v15。sid_beat +3 是 filler 细账，csv 回灌时顺手钉死，无需任何板时。
