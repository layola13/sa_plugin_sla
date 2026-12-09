# 任务 110 结果：DEF-TAKE-REPLACE (cxlviii)

- 分支：`takereplace-110`（工作树 `/media/vdb/cb-takereplace-work/sa_plugin_sla`）
- 基线：`9671d21fc75a6ee589f96897c24d4f9ef70fa159`
- 续作时间：2026-12-09 21:09 起，用户亲令
- 结论：**完成**。三形态 + 第四形态（owner 恢复）全部 fail-before / pass-after；真 UAM 负例全部仍被拒绝；slaredis 两棵树编通；定向语料零新增失败；构建/装机一致。

---

## 1. 提交

| 提交 | 内容 |
|---|---|
| `f65dc78f` | checkpoint：三形态 checker/codegen 改动 + 5 个 minim（保住 19:44 前工作） |
| `7b1a1f09` | 第四形态 minim + 无回填真负例 |

实现文件：`src/type_checker.zig`（`take_replace_src`、`consumeLetPlace`、`clearFieldMovesForPlace`、字段参数/参数位判定）、`src/codegen.zig`（`emitTakeReplaceSourceNull`、let 绑定取原 handle 而非克隆、源槽回填默认）。

---

## 2. 环境问题（110b 所报 AccessDenied）已打通

原症状：`Import Error: failed to expand @import SLA sources: error.AccessDenied`，基线与固定侧五个 minim 全挂。

根因：`SA_STD_DIR` 指向只读的 SCI 树（`/media/vdb/soundness-audit/build/sci-abf7178f/sa_std`），导入展开被拒；不是插件缺陷。

处置（老规矩）：六缓存面全清 + `SLA_NO_FRESHNESS_CACHE=1`；隔离 `HOME`/`SA_PLUGINS_HOME`；本地 `sa_std` 副本置于 `$W/sa_std`，工作树 `sa_std` 符号链接指向它；构建 `env -u SA_PLUGIN_DEV zig build -Doptimize=ReleaseFast`，运行 `SA_PLUGIN_DEV=1 sa ...`，并设置 `SLA_STD_DIR=$W/sa_std`、`SA_SLA_FIXTURE_DIR=<tree>/tests/import_fixtures`。

复跑证据：`/media/vdb/cb-takereplace-work/t110/logs/minims-{base,fixed}-check.txt`（2026-12-09 21:15 / 21:22），无任何 `AccessDenied`。

---

## 3. 最小复现矩阵（`sa check`，同一 SA 二进制 / 隔离 HOME）

| minim | 基线 9671d21f | 修复侧 | 说明 |
|---|---|---|---|
| `t110-form1-index-field-borrow.sla` | rc=1 `BorrowUseAfterInvalidation` | rc=0 | 索引字段取出 |
| `t110-form2-field-set-len.sla` | rc=1 `FieldMoveUnmodelledPlace` | rc=0 | 字段位 `VEC_SET_LEN` |
| `t110-form3-let-field-take.sla` | rc=1 `BorrowUseAfterInvalidation` | rc=0 | store.sla:848 形态 |
| `t110-form4-owner-restore.sla` | rc=1 `UseAfterMove: field job.req was already moved...` | rc=0 | **第四形态**：字段取出后回填默认值，owner 恢复整体可用 |
| `t110-form4-owner-after-take.sla` | rc=0 | rc=0 | gserver.sla 指针字段 sweep 形状（守卫，非 fail-before） |
| `t110-neg-owned-field-uam.sla` | rc=1 `UseAfterMove` | rc=1 `UseAfterMove` | 真负例，仍拒绝 |
| `t110-neg-taken-binding-uam.sla` | rc=1 `UseAfterMove` | rc=1 `UseAfterMove` | 真负例，仍拒绝 |
| `t110-neg-owner-no-restore.sla` | rc=1 `UseAfterMove: owner \`job\` has a field that was already moved by value; the whole owner cannot be used after a partial move` | rc=1 同文 | 无回填的真 partial move，仍拒绝 |

三形态 + 第四形态的 `build-exe` 在修复侧均 rc=0；负例 `build-exe` 均 rc=1（无二进制）。

关于 `neg-taken-binding-uam`：用户提示基线曾为 rc=0 空负例；本轮基线实测为 **rc=1 真负例**（`UseAfterMove: variable ph_old was already moved into struct literal field Hold.v ...`），已在上面矩阵与日志中如实记录，未拿空负例充数。

---

## 4. 第四形态说明（gserver.sla job / owner partial move）

- ember 栈（111/112）的 `UseAfterMove: owner \`job\` ... partial move` 出现在 **muse-ember 插件**组合下；ember 报告同时记录 master 插件同条件 rc=0。本线（base `9671d21f` 与本分支修复侧）对 `src/gserver.sla:2607` 的 `let job = (*dc).job;` → `let req = (*job).req;` → `Box::from_raw(job)` 形状实测 rc=0（见 `t110-form4-owner-after-take.sla` 两栏）。**不碰 cb-ember 两棵树**，此处仅按日志对版记录，不宣称修复其分支。
- 本线 take/replace 的第四形态按设计口径验证：`consumeLetPlace` 对 borrow 根字段取值为 take（掏空并回填默认，不记为 consumed）；`clearFieldMovesForPlace` 在默认值写回字段位时清除该槽的 consumed 记录，使 owner 恢复可用。实测 `t110-form4-owner-restore.sla` 基线 rc=1、修复 rc=0；无回填的 `t110-neg-owner-no-restore.sla` 两侧 rc=1 且诊断正是 owner partial-move 原文。未放宽真 UAM 检查。

---

## 5. slaredis 编译（当前装机插件，sha256 `6b98418f...`）

```
bash $W/run_slaredis.sh fixed-378 $W/slaredis-378 $W/home-fixed $W/plhome-fixed build
Sla Compiler: Successfully compiled src/main.sla to src/main.sa.
BUILD_RC=0

bash $W/run_slaredis.sh fixed-4fa $W/slaredis-4fa $W/home-fixed $W/plhome-fixed build
Sla Compiler: Successfully compiled src/main.sla to src/main.sa.
BUILD_RC=0
```

- `slaredis-378` @ `378e636`、`slaredis-4fa` @ `4fabcbe`；日志：`t110/logs/slaredis-fixed-{378,4fa}-build.txt`。
- 两树 `sa check src/main.sla` 同条件 rc=0。

---

## 6. 定向语料失败名集（447 项，分批 6 项）

```
bash $W/run_corpus.sh base  $W/base-tree $W/home-base $W/plhome-base
bash $W/run_corpus.sh fixed /media/vdb/cb-takereplace-work/sa_plugin_sla $W/home-fixed $W/plhome-fixed
diff -u logs/corpus-base-fails.txt logs/corpus-fixed-fails.txt  # FAIL_SETS_IDENTICAL
```

两栏失败名集完全一致（各 3 条，零新增）：

```
[161/447] plugin_tests.test.sla sab backend lowers typed vec index directly ... FAIL (TestUnexpectedResult)
[224/447] plugin_tests.test.sla --no-cache bypasses a poisoned freshness gate entry ... FAIL (FileNotFound)
[225/447] plugin_tests.test.sla test-input compilers honor a pre-source --no-cache (face B) ... FAIL (FileNotFound)
```

（首次误将 fixed 栏指向 base-tree 二进制，已发现并以正确 tree 重跑；重跑记录在 `logs/corpus-fixed.txt`。）

---

## 7. ReleaseFast 构建 / 装机一致

```
cd /media/vdb/cb-takereplace-work/sa_plugin_sla
export HOME=$W/home-fixed SA_PLUGINS_HOME=$W/plhome-fixed SA_STD_DIR=$W/sa_std \
       SCI_ROOT=/media/vdb/soundness-audit/build/sci-abf7178f SLA_NO_FRESHNESS_CACHE=1
env -u SA_PLUGIN_DEV zig build -Doptimize=ReleaseFast      # BUILD_RC=0
SA_PLUGIN_DEV=1 /media/vdb/soundness-audit/build/sci-abf7178f/zig-out/bin/sa plugin install --dev .
```

```
6b98418f787ea7790024cf8ba983d0d693799273d288c3150cebff4dd7ebcd8a  zig-out/lib/libsla.so
6b98418f787ea7790024cf8ba983d0d693799273d288c3150cebff4dd7ebcd8a  plhome-fixed/installed/sla/current/libsla.so
cmp ... ; echo CMP_RC=$?   # 0
```

（基线 .so 为 `6a95a23c...`，本轮固定侧已变化。）隔离 HOME/PLHOME，未覆盖共享装机。

---

## 8. 时长与边界

- 单次测试运行：语料 447 项 base 4m04s、fixed 4m01s；均 **< 10 分钟**。ReleaseFast 全量构建约 6m40s（非测试）。
- 未碰 SAB 封存、未动 sci、未改 cb-ember-* 两棵树；工作树仅 `sa_std` 符号链接未跟踪（环境所需，不入提交）。

---

## 9. 待命

任务 110 完工。按用户口径，本会话不在此停摆：插件 `veceq-content-eq` 的 CB 103、`sci sagate-1b-cxl` 的 CB 102 续作段由主会话随后入队，我已就绪、待命接令。
