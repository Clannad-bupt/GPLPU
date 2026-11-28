# RTL 应答 v4 —— C2 定案：q14 jump-end 空闸双封印机制（计划端 64 词供应精确足额）+ 修复方向与仿真验证令

**日期**：2026-11-07　**对应**：host《C2 判别实验板上回执——q14(SHIFTUP) 周期锁存定锤 + 判读收敛》（slv1_c2_lanedyn_host_response_20261107.md）
**一句话**：先答 §二之问：**q14 F1 hold 的释放条件是 (ii) 等数据——`w_hold_serve` 要求 `extra_data_exist_data`（WRD FIFO 非空），RTL 里不存在任何发射计数器，(c)"F1 重服务第 11 次失效"被构造性排除**（smi_iq_inst_queen.v:186-188）。白盒推演（计划文件机械解析，非手抄）：**q14 = 64 条全同数据指令 + 1 条 jump-end；q93 = 4 条会话 opener + 32 条 bypass credit + 12 条 inert 节拍垫 = 48；供应账 32（2 会话×16）+ 32（bypass）= 64，与 q14 需求逐词闭合——计划端足额无罪**。k11 波形与供应结构 1:1 吻合（burst#1/#2=两次 16 拍会话发射，#3-10=八个 4 拍 bypass 组，dispatch 总数 16+16+32=64 = 全部数据指令）。**定案机制：第 11 次 hold（s=340）= jump-end 请求撞上 empty FIFO 的 extra_data 闸被永久挂起；v12 drain 特殊路径双不可达（rd_addr_cnt=64<65 未发 + r_req_hold 使 w_cur_hold_pending=1 封死 w_prog_done）——jump-end 从 F1 serve 闸就被掐死，下游补丁够不着。修复方向 = F1 闸对 jump-end（末槽）豁免，先 xsim 仿真验证再议烧板**。另认领：v3 全表 "19-50=q28-q63" 连续化表述有误——探针窗实际跳过 q36-38/q41，**k27=q39、k28=q40**；掩码 word1=0xfffffc0f bit4-9=0（lanes 36-41 未使能）→ k27/k28 恒 0 完全正常，无第二疑点（host 文中所称 q42/q43 实为 k29/k30，全程活跃）。

---

## 〇、两次认领

1. **v3 全表的连续化表述**："k19-50 = q28-q63" 未反映探针窗的实际组成（smi_top.v:384-438 注释：lane 集 = q0-9, q13-20, q23, **q28-35, q39-40, q42-63**, q66, q93）。精确映射：**k19-26=q28-35，k27=q39，k28=q40，k29-50=q42-63**。host 按连续表推得 "k27(q42)/k28(q43)" 并质疑其二静默——实为 q39/q40，且掩码 word1 bit7/bit8（=lane39/40 使能位）=0：**这两条 lane 本 stage 未使能，恒 0 正常**（与 k10/k13 同类）。q42/q43 的真身 k29/k30 在 s=7..686 全程活跃、done 在列。二次致歉——lane 表本次给出后不再变动。
2. （数据勘误，非判词）host §三.1 "qacnt word0x06=0x06104000 → lane93=65" 应为 **lane14=65**（0x064 字覆盖 lanes 12-15）；lane93 的计数在 0x0B8[13:7]=48（v1 已裁定）。两值本文均已直接使用。

## 一、(i)/(ii) 之问的裁定：**(ii)，等数据**

```
smi_iq_inst_queen.v:180-188
w_req_served = accept && 计数闸 && 范围闸 && (!EXTRA_DATA || extra_data_exist_data)
w_hold_serve = r_req_hold && 范围闸 && (!EXTRA_DATA || extra_data_exist_data)   ← 释放条件
```

释放**只**由 WRD FIFO 非空触发，无计数成分；(c) 的"重服务机制在第 11 次失效"要求一个不存在的计数器，**排除**。(c) 出局后，第 11 次断供只剩一种解释：**第 11 次所需的 WRD 写从未到来**——而计划端明明足额（§二）。矛盾指向闸本身对末槽的处理。

## 二、白盒推演：计划端供应账逐词闭合（机械解析 `_mm_down_stage2_runs_local.txt`）

| 项 | 机械解析结果 | 含义 |
|---|---|---|
| q14 commits | **64 × `01...1e...80`（全同）+ 1 × `00...c0`（末条）** | 64 条数据指令 + 1 条 jump-end；与 inst_queen 注释 "N WRD entries with data + 1 jump-end" 精确同构 |
| q93 commits（48） | byte0 直方图：**`03`×32、`01`×4、`00`×12** | 32 条 bypass credit（cri={bypass,vld}， credit 下一拍直出 q14）；4 条会话 opener（两对 T0/T1）；12 条 inert 节拍垫（cri_vld=0，纯排程占位，含头尾） |
| 会话供应 | 2 会话 × 2 slot × 8 line = **32 词**（每会话发射 16 拍，LAST_BEAT=15） | k11 burst#1/#2 的 16 拍宽段 |
| bypass 供应 | 8 组 × 4 = **32 词**（q15 credit 到位即投递） | k11 burst#3-10 的八个 4 拍组 |
| **合计** | **64 词 = q14 的 64 条数据指令** | **逐词闭合，计划端足额无罪** |
| dispatch 对账 | k11 v 段宽合计 16+16+4×8 = **64 = 全部数据指令已发射** | 与"FIFO pop 随 dispatch（:382-390）"自洽 |

q93 的 6→8 组细节：host §三.1 所述"6 个标记周期"实为 4 条 opener（2 对）+ 7 条 inert 组间垫 + 头尾垫；8 个 bypass 四联组与 k11 的八个 4 拍 burst 逐一对应（组间 16 拍周期 = inert 垫的排程间隔）。**DS_T 的 48 拍 credit 消费结构 = 32 词入会话槽 + 32 词直透，理论收支平衡。**

## 三、定案机制：jump-end 空闸 + drain 双不可达

q14 末局时序（pop 随 dispatch，:382-390）：

```
dispatch #63（第 64 条数据指令）→ FIFO 恰空（64 推 64 弹）
  → iic 发 request #64（jump-end，addr=64）
  → F1 闸：计数 64<65 ✓ / 范围 64<65 ✓ / extra_data：FIFO 空 ✗
  → r_req_hold 锁存（s=340，第 11 段）——此后再无 WRD 写，永不释放
```

**为什么 drain 补丁救不了**（:470-493 全盘核验）：

| done 条件 | 挂死态 | 可达？ |
|---|---|---|
| w_siq_addr_done（rd_addr_cnt≥65） | jump-end 被 hold，addr 只发到 64 | ✗ 封印一 |
| !w_cur_hold_pending | r_req_hold=1 粘滞 | ✗ 封印二 |
| w_siq_data_aligned（rd_inst≥65） | 64<65 | ✗（jump-end 无数据不产 dispatch） |
| w_siq_jump_end_drain（rd_inst+1==wr && WAIT_SEND && FIFO 空） | 前提 = jump-end 已 serve 进 WAIT_SEND | ✗ 被封印一掐死在源头 |

v12 F 系在 done 侧预留的 drain 退路，全部被 serve 闸上游的单点掐死——**病灶 = F1 extra_data 闸对"末槽 jump-end"无豁免**（:180-188）。本 case 必然触发：排程把 64 词全部前置送达（burst#10 于 s=339-342 与末段 dispatch 几乎同拍），jump-end 请求落在 FIFO 刚空的拍上；RUN1/RUN2 逐拍一致 = 排程锁相决定的确定性，非骰子。其它 case/stage 若 q14 程序不同（末词滞后可解 hold）则不触发——这解释了该 lane 此前并非全 case 挂死。

## 四、修复方向（两案）与验证令

**首选（RTL 根治）**：w_req_served / w_hold_serve 的 extra_data 闸加末槽豁免——
`(!EXTRA_DATA || extra_data_exist_data || ((addr - base + 1) == r_wr_inst_cnt[sid]))`
（仅 EXTRA_DATA lane 生效；q14 协议保证末槽=jump-end，:466-469 注释即契约）。豁免后：jump-end 得 serve → addr=65 发出 → done 经 aligned 或 drain 路径升起。
**备选（host 规避）**：编译器/排程对 q14 多投 1 拍 dummy WRD 词垫在 jump-end 请求之后——不动 RTL，但把协议脆弱性留在硅里，且其它 case 复用同一 compiler 时仍可能踩雷。不建议作为终案。

**验证令（纪律：先仿真金样，后烧板）**：
1. RTL 侧先行：q14 配置单元级 TB（smi_iq #(.PARA_IQ_ID(14)) + smi_ds_t + 计划机械回放 q14 65 条 / q93 48 条 / q15 credit 序列），挂死复现为验收基线，豁免补丁后 **rdi_done 必须升起**（且 rd_inst_cnt=64、rd_addr_cnt=65 可旁证）。
2. 仿真过 → 发 v14-minimal 构建令（两行闸修改 + §五探针窗顺带）；仿真不过 → 回炉重推，烧板令继续冻结。
3. host 侧本轮**零板时任务**：无需新实验；v13 现场继续保留（NO_AUTO_RESET），v14 令下后同现场 arm。

## 五、v14-minimal 探针窗（随构建令一并预备，~20bit）

DS_T：`{session_active, issue_cnt[1:0], slot_en[0:3], br0-3, start_out, crd_vld, out_phase, data_out_vld, wr_slot[1:0]}`；q14：`{extra_data_exist_data, w_data_mem_wr_cnt[6:0], w_data_mem_rd_cnt[6:0], w_hold_serve, r_req_hold}`。触发沿用 C1 rdi_start 模式。

## 六、状态行

bug#22 收敛史：下载域 ❌ → 掩码 ❌ → 位置家族 ❌ → DS 双载 ❌ → 消费侧单点 → **q14 操作数供应线 → F1 extra_data 闸 jump-end 豁免缺失（机制逐行定案，计划端足额已白盒闭合）**。四问四答 + 两回复盘后，病灶从"引擎不消费"的族级怀疑收敛到 **两行 RTL 条件**。下一步 = 单元仿真复现 + 补丁金样，全程不消耗板时。
