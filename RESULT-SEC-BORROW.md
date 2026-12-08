# RESULT-SEC-BORROW — (cxxxix) 元素借读 double-free / 块尾 UAF

Branch `sec-borrow-cxxxix`, base `34785c36` (already contains SEC-1).
Tree: `/media/vdb/cb-sec-borrow-work/sa_plugin_sla`.
All work stayed under `/media/vdb`. No full suite other than the two
SEC-1-protocol `zig build test` corpus comparisons was run.

## 1. 机理（钉死）

### 1.1 登记释放义务的代码位置

`src/codegen.zig:17588`（`genStmt` 的 `.let_stmt` 分支，值发射之前的
公共登记段）：

```zig
if (isFormatStringType(let_ty)) {
    self.string_buf_bindings.put(let.name, {}) catch return CodegenError.OutOfMemory;
}
```

`string_buf_bindings` 是“该绑定自有 String 堆缓冲、作用域出口需深释”的
登记表。`isFormatStringType` 委托给 `lowering_rules.isFormatStringType`
(`src/lowering_rules.zig:5333`)，后者先 `peelBorrowPointerType` 剥掉
`.borrow`/`.pointer` 标签，再判断 `user_defined.name == "String"`。

于是 `let r = &v[0]` 的 `let_ty` 是 `.borrow{String}`，经剥离后判定为
“String”，`r` 被登记进 `string_buf_bindings`——借来的元素被 lowering
按自有值登记了释放义务。

作用域出口 `emitLexicalCleanupRelease`（`src/codegen.zig:1570-1574`）
见 `r` 在该表里就发 `EXPAND STRING_BUF_FREE r`，完全不看所有权来源：

```zig
if (self.string_buf_bindings.contains(resolved_name)) {
    self.outPrint("    EXPAND STRING_BUF_FREE {s}\n", .{resolved_name}) ...
    self.consumed_bindings.put(resolved_name, {}) ...
    return;
}
```

### 1.2 为什么独此形多出一份 STRING_BUF_FREE

三种读法三分（与 PROBE-macro-11 方向 1、PROBE-macro-12 方向 1 一致）：

| 形状 | 结果绑定类型 | L_DD 深释循环 | 结果绑定的出口动作 |
|---|---|---|---|
| 值元素读 `let x = v[0]` | `String`（自有克隆） | **被抑制**（读过元素 ⟹ 无循环，粘性） | `EXPAND STRING_BUF_FREE x`——唯一一次深释，正确 |
| 元素借读 `let r = &v[0]` | `&String`（借来） | **不抑制**（借读不是值读，循环仍在） | `EXPAND STRING_BUF_FREE r` + L_DD 循环 + `EXPAND VEC_FREE v`——同一缓冲释两次（m97） |
| 整绑定借读 `let r = &v` | `&Vec<String>` | 不抑制 | `isFormatStringType` 剥到 `Vec<String>` → false → 不登记 → 只有 `!r` 标记（m114） |

- m97（函数尾）：base .sa 尾部为 `L_DD_HEAD_8` 逐元素
  `EXPAND VEC_FREE tmp_41` + `EXPAND VEC_FREE v` + `EXPAND STRING_BUF_FREE r`。
  L_DD 已释过 `r` 所指的元素缓冲，`STRING_BUF_FREE r` 再释一次 →
  double-free（rc=134 `free(): invalid pointer` 或 rc=139）。
- m118（块尾变体）：`r = &v[0]` 只活在 `if true` 块内，块尾 drop 对
  `r` 发 `EXPAND STRING_BUF_FREE r`（117 行），块外读 `v[0]` 读已释放
  且清零的缓冲 → use-after-free（rc=139 或读 NUL）；尾声只有一次
  `EXPAND VEC_FREE v`，是单次释放 + UAF，不是双释。同根，释放点不同。
- m114（整绑定借读）/`&h.v[0]`（m115）/`&t.0[0]`（m116）/
  `&arr[0][0]`（m117）/`&h.v`（m119）：实测 .sa 中 `r` 都只有 `!r`
  标记、`STRING_BUF_FREE` 计数为 0，不进修复面，只作不许改坏的对照。

## 2. 修复形态

`src/codegen.zig:17588`：把登记谓词从 `isFormatStringType(let_ty)`
改为 `isOwnedStringType(let_ty)`。`isOwnedStringType`
(`src/codegen.zig:5798`) **不剥** borrow/pointer，只认声明类型本身
是 `user_defined "String"`——即“释放侧只认所有权来源”。这与函数
by-value String 参数的既有纪律（`src/codegen.zig:11635`：
`!p.is_borrow and isOwnedStringType(p.ty)`）完全对齐。

效果：

- 借读結果 `&String` 不再进 `string_buf_bindings`；作用域出口落到
  通用 `!{name}` 分支——只作标记失效，不发元素缓冲释放。
- L_DD 深释循环与 `EXPAND VEC_FREE v` **原样保留**，不靠抑制循环
  掩盖（double-free 没有变成泄漏）。`(cxxxiv)` 的 SEC-LEAK 段处理
  抑制问题，两段互不冒充。
- 真自有值的释放义务不动：值元素读、整绑定 move、struct 字段读、
  `format()` 结果、by-value String 参数照常深释。

## 3. 验收证据

### 3.1 目标 minim（m97 / m118）：base 失败 → fixed 通过

Runner：`work/run_targets.sh <label> <home> <plhome> 10 <sla...>`，
六个缓存面已清，`SLA_NO_FRESHNESS_CACHE=1`。

| minim | base check/build/run | fixed check/build/run |
|---|---|---|
| m97 `plain-element-borrow-double-free` | 0 / 0 / **10×rc∈{134,139}**，`free(): invalid pointer` | 0 / 0 / **10×rc=0，输出 `seed`** |
| m118（原件 `plain-block-borrow-read-use-after-free` 为 root:root 0640 不可读；按 `probes/m118.sa` 逐行重建，关键行号与原件完全一致） | 0 / 0 / **9×rc=139 + 1×rc=0 读 NUL** | 0 / 0 / **10×rc=0，输出 `seed\nseed`** |

fixed 尾部 .sa：m97 仍有 `L_DD_HEAD_8` + `EXPAND VEC_FREE v`，
`EXPAND STRING_BUF_FREE r` 变为 `!r`；m118 块尾 `!r`，块外读干净，
尾声 `EXPAND VEC_FREE v`。无泄漏、无 double-free 报告。

### 3.2 借读对照形（m114/m115/m116/m119）：逐份 10 次，行为不变

m114 用 `probes/m114.sla`（可读）；m115/m116/m119 原件为
root:nogroup 0660 不可读，按 `probes/<n>.sa` 逐行重建
（key line 号与原件一致：`r =` 分别在 110/113/92 行，`!r` 在
161/164/163 行）。四份在 base 与 fixed 上都是 **check/build 0/0，
10/10 rc=0 输出 `seed`**；两份 .sa 的 `STRING_BUF_FREE` 计数均为 0、
`!r` 行号逐字不变。

### 3.3 全部审计 minim 交叉跑

`minims/` 实际 **45 份**，其中 41 份可读、4 份 root:root 0640 不可读
（3 份别名族 + 本家族 m118，m118 已按 3.1 重建验证）。
base/fixed 各跑一遍 `sa check` + `sa build-exe` + run：

- 41 份可读 minim 的 CHECK_RC / BUILD_RC **逐份相同（全 0）**。
- RUN_RC 差异只在两类：
  1. 本家族 3 份（m97、m118 重建件、`plain-loop-body-borrow-read-use-after-free`
     m135 循环体变体）：base 崩溃/double-free → fixed rc=0 输出正确。
     m135 base .sa 有 `STRING_BUF_FREE r`、fixed 为 0。
  2. 8 份已知概率性别名/浅释族（`await-alias-sink-use-after-move`、
     `closure-alias-sink-use-after-move`、`closure-capture-sink-use-after-move`、
     `macro-alias-move-block-use-after-move`、`macro-alias-sink-use-after-move`、
     `plain-alias-loop-sink-use-after-move`、
     `plain-literal-true-branch-shallow-clone`、
     `plain-whole-binding-alias-sink-use-after-move`）：两版各连跑 10 次都
     在 rc=0 与 rc=139 间摆动，行为不变。

### 3.4 正例语料照常深释

自造正例 `positive-owned.sla`（`let s = format(...)`、`let x = v[0]`、
`let f = h.v[0]`、整绑定 `let v = vec(...)`）在 fixed 上 check/build 0/0，
.sa 尾部仍有 `EXPAND STRING_BUF_FREE s`、`EXPAND VEC_FREE v`、
`EXPAND STRING_BUF_FREE x`、`EXPAND STRING_BUF_FREE f`，3/3 运行
rc=0 输出 `owned elem f 1`。值元素读与 struct 字段读的释放义务未被误删。

### 3.5 回归测试（随提交入库）

`tests/test_borrow_read_regression/`：
- `m97-element-borrow.sla` — 与 minim 逐字节一致
  （sha256 `ab194f5a…`）。
- `m118-block-borrow.sla` — 按 m118.sa 重建
  （sha256 `418ea2a2…`）。
- `run_regression.sh` — 断言：check/build 成功、emitted .sa 无
  `EXPAND STRING_BUF_FREE r`、每份连跑 10 次 rc=0 且输出精确匹配。

A/B：
- base `34785c36`：`FAIL`（m97 尾部仍有 `EXPAND STRING_BUF_FREE r`；
  m118 同）——在基线代码上失败。
- fixed：`PASS: m97-element-borrow (10/10 …)`、
  `PASS: m118-block-borrow (10/10 …)`、`SEC-BORROW regression: PASS`
  ——修复后通过。

### 3.6 插件语料失败名集对照（SEC-1 `run_corpus` 口径）

清六个缓存面后 `env -u SA_PLUGIN_DEV zig build test -Dcommit=34785c36`
（`-Dcommit` 只为稳定无 .git 快照树的缓存键，不改测试语义）。

- base `34785c36`：443 pass / 4 fail（447 total）。
- fixed：见 §3.6 补录。

base 失败名集（同一提交 `34785c36`、同一 SEC-1 协议的独立基准见
`/media/vdb/xiaomao-sec1b-work/logs/corpus-diag-sec1b.txt`）：

```
lowering_rules.test.shared result generic inner types
plugin_tests.test.sla sab backend lowers typed vec index directly
plugin_tests.test.sla --no-cache bypasses a poisoned freshness gate entry
plugin_tests.test.sla test-input compilers honor a pre-source --no-cache (face B)
```

（补录：fixed 名集与 diff 结果见本节末。）

### 3.7 清缓存重编 / 重装 / 已装插件复跑

- 六个缓存面：`clear_caches.sh` 清 (1) 树 `.zig-cache`+`zig-out`、
  (2) `.sla-cache`、(3) `$HOME/.cache/sa/frontend`、(4) `tests/.sa_cache`、
  (5) `demos/**/.sa_cache`、(6) `SLA_NO_FRESHNESS_CACHE=1` 且删
  `/tmp/diag_*`。
- `env -u SA_PLUGIN_DEV zig build`：base .so `129027640` B /
  `58fd0c07…`；fixed .so `129253752` B / `88c9b848…`。
- `SA_PLUGIN_DEV=1 sa plugin install --dev .` 重装；已装
  `$SA_PLUGINS_HOME/installed/sla/current/libsla.so` 为
  `129253752` B / `88c9b848…`，`cmp -s` 构建件与已装件 rc=0；
  与 base 已装件（大小、sha256 均不同）确认已变。
- 已装插件（非树内构建）复跑目标 minim：见 §3.1（fixed 列即已装插件）。

## 4. 文件变更

- `src/codegen.zig` — let-site 登记谓词 `isFormatStringType` →
  `isOwnedStringType`，附 (cxxxix) 注释。
- `tests/test_borrow_read_regression/{m97-element-borrow.sla,
  m118-block-borrow.sla,run_regression.sh}` — 新增回归测试。
- `RESULT-SEC-BORROW.md` — 本文件。

### 3.6 补录 — fixed 树全量语料失败名集（SEC-1 `run_corpus` 口径）

运行：2026-12-08 08:25:46 CST 起、08:40:07 CST 止，耗时 **14 分 21 秒
（861 s）**。树 `/media/vdb/cb-sec-borrow-work/sa_plugin_sla`，分支
`sec-borrow-cxxxix`，cwd 为树根。按 §3.6/§3.7 口径：清六个缓存面
（`clear_caches.sh`，HOME 为本树 work/home-fixed）、`env -u SA_PLUGIN_DEV`、
`SLA_NO_FRESHNESS_CACHE=1`、`SA_SLA_FIXTURE_DIR=$TREE/tests/import_fixtures/`、
`SCI_ROOT`/`SA_STD_DIR` 指向 base 同款 sci 树（`sci-abf7178f`），
`zig build test -Dcommit=34785c36`。因工具前台单次上限 10 分钟，本轮由
长任务承载并在本会话内连续等待至其完成，未提前退出、未留后台无人值守。

结果：`443 pass / 4 fail (447 total)`，与 base `34785c36` 的 443/4 一致。

fixed 名集原文（取自 `error: '<name>' failed:` 行，按 §3.6 base 列表顺序）：

```
lowering_rules.test.shared result generic inner types
plugin_tests.test.sla sab backend lowers typed vec index directly
plugin_tests.test.sla --no-cache bypasses a poisoned freshness gate entry
plugin_tests.test.sla test-input compilers honor a pre-source --no-cache (face B)
```

逐名对照结论：

| base 四名 | fixed 是否出现 | 结论 |
|---|---|---|
| `lowering_rules.test.shared result generic inner types` | 是 | 同名，行为不变 |
| `plugin_tests.test.sla sab backend lowers typed vec index directly` | 是 | 同名，行为不变 |
| `plugin_tests.test.sla --no-cache bypasses a poisoned freshness gate entry` | 是 | 同名；`SLA_NO_FRESHNESS_CACHE=1` + 清缓存的协议产物，base/fixed 同在 |
| `plugin_tests.test.sla test-input compilers honor a pre-source --no-cache (face B)` | 是 | 同名；同上协议产物 |

`sorted(base) == sorted(fixed)`，`diff -u` 退出码 **0** —— **零新增失败名**。
fixed 未引入任何新的语料失败；四名均为 §3.6 已记录的 base 既有名。

耗时说明：本次 14 分 21 秒，短于先前约 27 分钟的估计（该估计来自 base
参考运行 05:49:27→06:16:27）。差异来自两轮树/缓存状态与机器负载不同，
不影响名集结论；前台单次 10 分钟即中断，故经长任务承载并在会话内等待完成。
