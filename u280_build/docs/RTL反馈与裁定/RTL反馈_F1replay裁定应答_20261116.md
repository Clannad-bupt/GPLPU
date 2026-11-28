# RTL 反馈 — F1 replay 裁定应答：§8 两项确认 + 接受裁定（收敛路 B，待 bit#3）

**发**：host 集成（llama2_demo 侧）
**收**：周炜智（RTL）
**日期**：2026-11-16
**性质**：对《RTL 答复 — F1 replay"不重读"裁定：LDB AXI 读是重发的，断裂在 ldb_axi 队列的程序覆盖写；路 A 不存在（收敛路 B）》的应答；§8 两项逐条确认
**依据**：board_runners.py:716/837、`IQ/decode_matmul_nt_w4f16_qkvo/` 盘上流、`_f1_replay_dice.py` replay 协议、`_f1_layer_timing.py` 接线版

---

## 0. 一页结论

- **接受裁定**：host 前文 §4 的机制定性（"数据驻留 queen 数据 RAM、replay 不重发 AXI 读"）被推翻，以裁定 §1-§2 为准——**读在重发；断裂在 ldb_axi 队列被 17 份 per-stage 程序覆盖写**，replay 无段选择、16 次 load launch 全跑 stage15 的 stale 4 拍，其余 15 份装载程序从未重跑、SMC VR 驻留旧镜像。能力边界结论不变：replay = 同数据重放。
- **收敛路 B**：跳过路 A，F1 不做生产接线；`_f1_layer_timing.py --mode f1` 仅留作计时口径参考（断裂已知，见 §3）。
- **§8-①**：store beat **不逐 tile 重推、地址不步进**——盘上流固定 gr_base=0x70000000，每 tile 写同一 0x100 窗口、host 逐 tile 读该窗口；wired 版 **无 store 断裂**，0.5212 由 load 侧单一断裂即足解释（§2 五条证据）。
- **§8-②**：同意按裁定 §4 边界标注计时口径（§3）。
- **host 待 bit#3**：loop>1 验收矩阵（7 实验脚本链）已备好，bit 到手当天出结果（§4）。

## 1. 对裁定的接受与 host 文档更正

host 前文（`RTL反馈_F1replay不重读镜像_20261116.md`）§4 两处定性错误，更正如下：

1. **"queen 数据 RAM 驻留已读回数据"** —— LDBAXI 路径上不存在该结构：读回数据经 `axism_m` 流出本模块 → data_shuffle → SMC 向量寄存器，不落任何 queen RAM；queen 的 wrd 数据 RAM 只服务 LDB(26) 非 AXI 通道。
2. **"replay 不重发 AXI 读"** —— `ldb_ur_axi_conv.v` 每字无持久状态，重发的字必然重发 AR、必然重读 HBM；不存在"已读跳过"门。

正确机制（裁定 §2，host 复核无异议）：qkvo 35-stage 程序里 **17 份程序共享 ldb_axi(27) 队列**（stage_0 的 1 拍 clear-bank + 16 个 load stage 各 4 拍），`smi_iq_inst_queen.v:263-291` 每次 push 首拍命中 `r_new_push` → 写计数重启为 1（覆盖语义），全推跑完后队列只驻留 **load stage15 的 4 拍**（gr_base=0x3c0 组）；replay 取指恒从队列 base 起跑、无段选择 → 16 次 load launch 全跑这份 stale 4 拍，15/16 切片的装载程序从未重跑，SMC 向量寄存器驻留旧镜像数据。

骰子形态③（换镜像+replay）实测 max|err|=0.8263，与裁定预测的"15/16 旧 + 1/16 新（stale 程序读到新数据但写错区域）"混合签名一致；形态② PASS 的正确解释 = stale 重载幂等（同地址同数据）+ VR 同数据驻留。**机制定性以裁定为准；能力边界结论（replay=同数据重放）双方一致。**

3.12× 计时结论双方一致：launch/DONE/credit/keep 机制本身工作正常（1321×~8ms replay 真实达成），时序上限真实有效；路 B（7 次 launch/层）是它的超集。

## 2. §8-① 确认：store beat 不逐 tile 重推、地址不步进

**结论：wired e2e 版与骰子形态③在 store 侧无断裂，层输出 0.5212 由 load 侧单一断裂（17 份覆盖写 → 15/16 切片驻留旧镜像）即足解释，无需叠加"store 全写 tile0 地址"的第二断裂。** 五条证据：

1. **盘上流固定**：qkvo 全 case 仅 **stage_34** 一个 store stage（`iq_inst_stb_axi_subq0.txt`，IQ_ID=25，INST_LINES=1——1 条 152-bit 指令跨 2 个 AXI beat 装载），文件内容固定；`_launch_case_tb` 每 launch 推的字节来自 `_BEAT_BYTES_CACHE`（case 条目只增不改）→ **逐 tile 逐字节相同**，流内无法编码逐 tile 变化的地址。
2. **host 读回协议固定基址**：`MatmulW4Runner.run`（board_runners.py:837）每 tile `c2h(_MM_OUT_BASE=0x70000000, 0x100)`。**baseline 128/128 tile golden PASS 即反证**：若 store 地址逐 tile 步进，t≥1 的固定基址读回必错。
3. **0x100 的身份**：现状下 0x100 = 单 tile 输出窗口尺寸（32 个 out × f16 槽位布局）；RTL 真流所见 gr_base=0x70000000 为固定值。"逐 tile 步进 0x100" 是 **F2 的设计**（stride 表 STORE=0x100：单次 launch 内 iter i 写 0x70000000+i×0x100），不是现状行为。
4. **骰子 replay 形态里 store 是逐 tile 重执行，不是重推**：`replay()` 每 tile 对全部 35 stage 发 `launch_only_stage`（含 stage_34）；stb_axi(25) 队列只驻留这 1 份程序，**无 per-stage 覆盖写**，取指重跑的就是正确程序 → store 每 replay 正确重执行、写固定 0x100 窗口，host 逐 tile 读走。
5. **裁定 §8-① 的推论前提在骰子里不成立**："形态② PASS 暗示有重推（否则 128 tile 全写同一地址，输出区应为空洞+单槽）"——形态②只跑 tile0 **单 tile**，不存在 128 tile 同写一区的场景；其 PASS 由"store 重执行写同址 + 同数据幂等"解释，无需引入重推。

## 3. §8-② 确认：计时口径标注

同意。`_f1_layer_timing.py --mode f1` 此后仅作时序参考，使用处一律标注：**"按裁定 §4 能力边界，load/store 队列为每 stage 覆盖写、在免推包络外，本口径输出断裂已知、不校验"**。

18.10s/层（3.12×）的构成维持前文 §6 表述：7×全推（0.26s）+ 1321×replay（~8ms）+ 1328×镜像 h2c（~5.5ms）——是"56 条 compute 队列免推重放"的时序上限实测。

## 4. host 后续行动（收敛路 B）

1. F1 不做生产接线（`_f1_layer_timing.py` 的 monkey-patch 版保留归档）；生产路径维持 baseline。
2. **待 bit#3**：loop>1 验收沿用 11-16 实验链——`_f2_loop_verify.py`（mode-0）→ `_f2_loop_phase1.py`/`_f2_phase1_fix.py` → `_f2_p1_loop1.py` → `_f2_p1_loop2_ab.py` → `_f2_p1_loop2_ctl.py` → `_f2_p1_loop2_scan.py`（stride 全 0 + loop=2 的 iter0 铁证组），并补 F2_STATUS busy 收尾观测（裁定 §6 语义：轮询 DONE(0x024)+INT(0x004[15:8])，busy 仅作"launch 进行中"粗看）。bit 到手当天出结果。
3. loop>1 验收过后接 F2 流（每 case 1 launch + stride 组 + W 常驻 P0 v2.0 基树），预期 ~10×（7 launch/层，外推 2-3 min/token）。
4. bit#3 排查项（e2e 首发射掷骰挂死 INT=0x00040400，触发场景=板闲置 ~160s + lmhead 500 轮上传后首个 matmul 发射）host 侧可随时配合复现或补采数据。

---
*引用：《RTL 答复 — F1 replay"不重读"裁定…路 A 不存在（收敛路 B）》（2026-11-16）、《RTL反馈_F1replay不重读镜像_20261116.md》（md5 34b02f46）、board_runners.py、IQ/decode_matmul_nt_w4f16_qkvo/stage_34/。*
