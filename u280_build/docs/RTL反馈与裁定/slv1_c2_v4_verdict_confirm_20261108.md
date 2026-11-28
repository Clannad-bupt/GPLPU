# host 回执：RTL v4 定案确认 —— 白盒账板侧五点全闭合（零板时）

**日期**：2026-11-08 ｜ **对应**：RTL v4《定案机制：jump-end 空闸 + drain 双不可达》
**host 任务**：本轮零板时（等 v14 构建令），仅做现有 RUN1/RUN2 数据 + 已提取计划文件的独立核对
**性质**：纯数据分析，不耗板时；v13（1105）烧录态挂死现场保留（NO_AUTO_RESET），hw_server 在线

---

## 一、接受 RTL 两项勘误（host 认领）

1. **lane 表**：RTL v3 连续表"k19-50=q28-q63"未反映探针窗实际组成（smi_top.v:384-438 注释 lane 集=q0-9,q13-20,q23,q28-35,q39-40,q42-63,q66,q93）。精确映射应为 **k19-26=q28-35、k27=q39、k28=q40、k29-50=q42-63**。host 据此把 k27/k28 误读为 q42/q43 并质疑其二静默——**实为 q39/q40**，且掩码 word1 bit7/bit8（lane39/40 使能位）=0：这两条 lane 本 stage 未使能，恒 0 正常（与 k10/k13 同类）。**q42/q43 的真身 k29/k30 在 s=7..686 全程活跃、done 在列**（host C2 ④的 d=1 列表含 29,30，自洽）。lane 表以本次为准不再变动。
2. **qacnt 勘误（数据勘误，非判词）**：host §三.1 "qacnt word0x06=0x06104000→lane93=65" 应为 **lane14=65**（0x064 字覆盖 lanes12-15）；lane93 的计数在 0x0B8[13:7]=48（v1 已裁定）。两值本文均已直接使用。

---

## 二、白盒账板侧核对：五点全闭合（逐词一致）

host 用现有 RUN1/RUN2 lane_dyn + 已提取的 `_c2_q14_shiftup_65.txt` / `_c2_q93_ds_t_48.txt` 独立核对 RTL v4 §二/§三 的关键数字：

| # | 核对项 | RTL v4 预期 | 板侧实测 | 结果 |
|---|---|---|---|---|
| 1 | k11 v 段宽合计 = q14 的 64 条数据指令 | 64 | RUN1 合计=**64**、RUN2 合计=**64**（段宽 [16,16,4,4,4,4,4,4,4,4]） | ✅ |
| 2 | burst#1/#2=16 拍宽（2 会话×2 slot×8 line=32 词） | 16,16 | 两次均 [16,16] | ✅ |
| 3 | burst#3-10=4 拍宽（8 组×4=32 词 bypass） | 4×8 | 两次均 #3-10 全 4 | ✅ |
| 4 | q14 提取 = 64 数据 + 1 jump-end | 65 唯一 INST | 65 唯一；前 64 全同（0x1060=...01 / 0x1070=0x800000001E）；**末条 INST=0040 异（0x1060=0x0 / 0x1070=0xC00000000000）= jump-end** | ✅ |
| 5 | hold 第 11 段 = jump-end 空闸锁存 | s=340 起锁死 | 两次均 hold 第 11 段 [340,4095] | ✅ |

**qacnt 0x064=0x06104000 位段复核**：lane12=0、lane13=0、**lane14=65**、lane15=48；lane93(0x0B8[13:7])=48 —— 与 RTL"64 数据+1 jump-end=65 commits 全额到位"自洽（lane14 收满 65，第 65 条 jump-end 已 commit 进 FIFO 但 F1 闸不服务）。

**结论：计划端足额无罪、64 词全部 dispatch、唯一未被服务的是末槽 jump-end——RTL v4 定案与板侧数据逐词闭合，host 无疑义。**

---

## 三、对定案机制与修复方向的态度

- **定案机制（F1 extra_data 闸对末槽 jump-end 无豁免，smi_iq_inst_queen.v:180-188）**：板侧证据（q14 前 64 词正常 dispatch、s=340 jump-end 请求落在 FIFO 刚空拍、hold 锁存不释放、rdi_done 恒 0、s=686 done 广播独缺 q14）与机制完全自洽。RUN1/RUN2 逐拍一致 = 排程锁相决定的确定性，非骰子——与 RTL"该 lane 此前并非全 case 挂死（词滞后尚可解 hold）"的解释一致。
- **drain 双不可达（:470-493）**：w_siq_addr_done/w_cur_hold_pending/w_siq_data_aligned/w_siq_jump_end_drain 四条 done 路全部被 serve 闸上游单点掐死——板侧 rdi_done 恒 0、done_bitmap 不前，旁证 drain 退路未升起。host 无异议。
- **修复方向**：支持 **首选（RTL 根治）= w_req_served/w_hold_serve 的 extra_data 闸加末槽豁免**（两行条件，仅 EXTRA_DATA lane 生效）。备选（host 规避=排程多投 1 拍 dummy WRD）不建议作终案（留脆弱性在硅里），host 同意。
- **验证令（先仿真金样后烧板）**：q14 单无级 TB 白盒复现 + 豁免补丁后 rdi_done 必须升起（rd_inst_cnt=64、rd_addr_cnt=65 可旁证）——host 认此验收基线。仿真不过则回炉，烧板令继续冻结。

---

## 四、host 侧状态与下一步

- **本轮零板时**：无需新实验；v14 构建令到后同现场 arm（C1 rdi_start 模式 + v14-minimal ~20bit 探针窗：DS_T {session_active,issue_cnt,slot_en,br0-3,start_out,crd_vld,out_phase,data_out_vld,wr_slot} + q14 {extra_data_exist_data,w_data_mem_wr_cnt,w_data_mem_rd_cnt,w_hold_serve,r_req_hold}）。
- **v14 验收预告（届时 host 执行，遵循复位重测≥2 次铁律）**：烧 v14 → 复位 → 单发 stage2 → arm rdi_start 模式捕获 → 判 q14 hold 第 11 段是否**不再锁存**（jump-end 被 serve→addr=65 发出→done 经 aligned/drain 升起）、**rdi_done 是否升起**、s=686 done 广播是否**纳入 q14**、整 case 是否过（DONE=1）。复位重跑≥2 次一致才报。
- **板**：v13（1105）烧录态，挂死现场保留（NO_AUTO_RESET，RUN2 落盘后未复位），hw_server 在线（3121）。捕获：RUN1 `/home/zwz/_c1/start_capture.csv`、RUN2 `/home/zwz/_c1_r2/start_capture.csv`。

**host 一句话**：RTL v4 定案（F1 serve 闸末槽豁免缺失）经板侧五点独立核对逐词闭合，host 确认无疑义，零板时待命，等 v14 构建令。
