# RESULT-SEC1B — DEF-SLA-FIELD-MOVE-NOT-TRACKED (cxxxvii) 剩余形 m67：整绑定别名 use-after-move

分支 `sec1b-whole-binding`，基线 `34785c36`（已含 SEC-1 `fc74f61f`）。树：`/media/vdb/cb-sec1b-work/sa_plugin_sla`。全部工作落在 `/media/vdb` 内；未跑全量套件（仅插件语料名集对照，按 SEC-1 `run_corpus` 口径）。

> 取证说明：`/media/vdb/xiaomao-sec1-verify/VERIFY-SEC1.md` 为 `root:root 0640`，本会话身份 `ctyun` 无法读取（Read 工具与 cat 均权限拒绝，无免密 sudo）。所需第 4、9 节结论以可读的旁证交叉核实：同目录 `logs/minims-base.txt`（小猫独立复验原始逐 minim 记录，其中目标形 `CHECK_RC=0 BUILD_RC=0 RUN_RC=139`）与 `PROBE-macro-09.md` 的 R1394 更正段 / muse 39616 裁定。下文证据均为本次实跑。

## 1. 机理（第一步钉死）

目标文件 `minims/plain-whole-binding-alias-sink-use-after-move.sla` 的源形与任务描述有一处出入，必须先更正：**它不是「h 为含 Vec 字段的 struct、`h.v[0]`」，而是裸 `Vec<String>` 绑定**——`let v = vec(format("seed")); v.push(...); let u = v; sink(u); ... v[0]`。因此按 R1394 更正，它落在「裸 Vec 整绑定 let = 浅 copy-as-move」一支，不是「struct 值 move 深克隆」一支。

用已装 SEC-1 插件现场编译出的 `.sa`（`sha256 245a23bf…`，与 `xiaomao-sec1-verify/minims-base/` 的同名文件逐字节一致）计数：

| 观测点 | 值 |
|---|---|
| `EXPAND VEC_CLONE tmp_39, v, 8`（第 141 行） | 裸克隆，`u = tmp_39` |
| `CLONE_ELEM` | **0** |
| `STRING_BUF_CLONE` | **0** |
| `VEC_FREE` | 3（sink 内 2 + main 尾 1） |

- **整绑定 let**：`let u = v` 仅发射一次裸 `VEC_CLONE`，无逐元素克隆循环 → 新数组 + **共享 String 元素缓冲**的浅 copy-as-move，不是深克隆。
- **sink 按值收参数**：`call @sla__sink(^u)`（第 143 行）是指针移交，调用点不插克隆；`sink` 体内 `L_DD_BODY_4` 逐个 `load` String 指针并 `EXPAND VEC_FREE tmp_15`（第 54 行）深释元素缓冲，再 `EXPAND VEC_FREE v`（第 68 行）释放 u 的数组。
- **崩溃侧**：`main` 第 177 行 `load tmp_52+0` 从 v 自己的数组取出已被 sink 释放的 String 指针 → 读侧 use-after-free；第 200 行 `EXPAND VEC_FREE v` 释放的是 v 自己的另一个数组，故不是数组 double-free，而是「元素缓冲被对侧深释、源侧仍读」。概率性来自释放后内存是否仍可读。

**struct 对照（证明 R1394 更正的另一半）**：自建 `struct Hold { v: Vec<String> }`，`let u = h` 的合法变体发射 `VEC_CLONE=1 / CLONE_ELEM=6 / STRING_BUF_CLONE=1`（调用点还有深参数克隆循环）——struct 值 move 确实深克隆其 Vec 字段；带后读的原形在当前检查器下已被 `consumeBinding` 拒绝（`UseAfterMove: identifier h`）。d11/d06 的 `VEC_CLONE + CLONE_ELEM` 全部落在 struct 返回/字段 move 处，与 PROBE-macro-09 更正段的原始证据复核一致。

## 2. 定形与修复（第二步二选一论证）

**选（乙）：该 let 按语言语义就是 move，由检查器把整绑定别名读记为 move、后读源绑定响亮拒绝；不动发射。**

论证：
1. R1394 更正（muse 39616 照准）明确「整绑定裸 Vec 的 let 读 = 浅 copy-as-move；只有 struct 值 move（进 let/参数/返回）深克隆其 Vec 字段」。目标形的发射正是该条所述的浅拷贝，**发射侧没有错**，(甲) 的前提「语义要求深克隆而发射是浅拷贝」在本 minim 上不成立。若强行把裸 Vec let 改成发射深克隆，等于推翻 R1394 更正，并要求 Zig/SAB 两后端同步改 clone 点，超出本缺陷范围。
2. 漏洞在跟踪侧：`consumeAggregatePlace` 对 `segs.len == 0` 早退（`src/type_checker.zig:2586`），整绑定走 `consumeBinding`；但 `let` 路径旧码 `let_vec_shared` 对一切 Vec/GrowVec 整绑定源豁免消费（旧注释误称发射端会克隆）。这与 SEC-1 对子位置别名采用的「移入即跟踪、后读写拒绝」口径不一致。
3. 修复只在 `src/type_checker.zig:9741-9770`：把无条件 Vec/GrowVec 豁免收紧为**仅当元素类型不持有堆句柄**（`Vec<u8>`/`GrowVec<u8>` 等标量元素，`fmt.sla:848` 形）时保留；元素持有句柄（`String`、`Vec` 等）时走原有 `consumeBinding`，记下源绑定消费，后读响亮拒绝。判据复用 `literalFieldOwnsHandles(elem, 0)`。

**为什么不是「一刀切消费所有 Vec」**：先做了该版本，目标形确实被拒，但插件语料新增失败 `plugin_tests.test.sla check allows Vec let alias with later use (R1394)`。该用例的 `Vec<u8>/GrowVec<u8>` 整绑定发射 `VEC_CLONE/GROWVEC_CLONE` 槽宽 1、元素克隆 0，实测连跑 5 次全 rc=0 且结果正确——标量按值复制不共享缓冲，后读源**是合法程序**。一刀切会误拒它。收紧为「按元素是否持有句柄」后该用例恢复通过，语料名集归零新增。这也满足任务「不许把合法程序误拒」：struct 值 move 的 d11/d06 形与按值传 struct 程序走的是未改动的路径，d06/d11 与 struct 合法变体在基线/修复两侧 check 结果逐字相同（d06/d11 因 SEC-1 既有字段跟踪 rc=1，非本次改变）。

**没有改发射侧**；`codegen.zig` / `sab_codegen.zig` 零改动。

## 3. 验收证据

### 3.1 目标 minim 与回归用例 A/B

- 目标形：基线 `check rc=0 / build rc=0 / run rc=139`（小猫复验记录亦为 139）；修复后 `check rc=1`：`UseAfterMove: identifier `v` was already consumed (error.UseAfterMove)`，点名源绑定 v，无二进制产生。
- 固化回归：`tests/test_error_def_cxxxvii_whole_binding_alias.sla` 与目标 minim 逐字节一致（`sha256 b125e1469d76bf2d65f12f459f5550fd943099b48b8c8ca0b84f49e8efd6ca6f`）；`tools/run_diag_checks.sh` 增 `FieldMoveAggregate-whole-binding-alias` 判词。
  - 基线 34785c36（打上新夹具/判词）：`FAIL FieldMoveAggregate-whole-binding-alias (rc=0, expected UseAfterMove)`；50 passed / 2 failed。
  - 修复后：`PASS`；51 passed / 1 failed，唯一失败是基线既有的 `BigIntLiteralUnpinnedImport`。
- 连跑：目标形 check 已被拒，故无二进制可跑；修复前的同形二进制 10 连跑全崩（小猫复验）。

### 3.2 全部审计 minim 交叉跑

同一 runner、同一环境（`run_minims.sh`，六缓存面清空，`SLA_NO_FRESHNESS_CACHE=1`），基线插件 = SEC-1 正式装插件 `/media/vdb/sec1-work/plhome-fixed`，修复插件 = 本次重装插件。目录在本次作业期间被并行会话扩充至 41 个可读 minim（其余 `root:root 0640` 无法读取，与 SEC-1 RESULT 第 5 节同一限制）；两侧均为 41，逐名对照。

**check/build 发生变化者，全部是 m67 同形（裸 `Vec<String>` 整绑定 `let u = v`），逐名列出：**

| minim | 基线 | 修复后 | 诊断 |
|---|---|---|---|
| plain-whole-binding-alias-sink-use-after-move（目标） | 0/0/139 | 1/1/NO_BINARY | `UseAfterMove: identifier `v`` |
| plain-alias-branch-sink-use-after-move | 0/0/139 | 1/1/NO_BINARY | `UseAfterMove: identifier `v`` |
| plain-alias-loop-sink-use-after-move | 0/0/139 | 1/1/NO_BINARY | `LoopConditionalConsume: binding `v``（点名源绑定，循环体内消费） |
| macro-alias-sink-use-after-move | 0/0/0 | 1/1/NO_BINARY | `UseAfterMove: identifier `v`` |
| macro-alias-move-block-use-after-move | 0/0/0 | 1/1/NO_BINARY | `UseAfterMove: identifier `v`` |
| closure-alias-sink-use-after-move | 0/0/139 | 1/1/NO_BINARY | `UseAfterMove: identifier `v`` |
| await-alias-sink-use-after-move | 0/0/139 | 1/1/NO_BINARY | `UseAfterMove: identifier `v`` |

SEC-1 已关的字段/元组/数组元素 move 形（m32/m53/m59/m60/m65/m66 等）check/build 全部不变；m43/m52/m54 等 SEC-2 辖区形 check/build 全部不变。

**仅 run rc 波动者（check/build 两侧皆 0/0，重复 10 次分布重叠，非本次改变）**：`plain-whole-binding-loop-merge-use-after-move`（m43）base `{139,0}` vs fixed `{139,0}`；`plain-branch-call-site-shallow-clone`（m52）两侧均 139/0 混合；`macro-loop-call-site-shallow-clone`（m54）两侧均 139/0 混合；`plain-literal-true-branch-shallow-clone` 两侧均 0/139 混合；`plain-loop-body-borrow-read-use-after-free` 与 `plain-element-borrow-double-free` 两侧均 139/134（glibc 双释中止与段错误）混合。逐名报告如上，无一项出现「两侧分布不重叠」的系统性变化。

### 3.3 插件语料失败名集对照

按 SEC-1 `run_corpus` 口径（`zig build test --summary all`，六缓存面清空，`SLA_NO_FRESHNESS_CACHE=1`）：

- 基线 34785c36：**443 pass / 4 fail（447 total）**
- 修复后：**443 pass / 4 fail（447 total）**

两侧失败名集逐字相同，`diff` rc=0，**零新增**：

```
lowering_rules.test.shared result generic inner types
plugin_tests.test.sla sab backend lowers typed vec index directly
plugin_tests.test.sla --no-cache bypasses a poisoned freshness gate entry
plugin_tests.test.sla test-input compilers honor a pre-source --no-cache (face B)
```

### 3.4 清缓存重编 / 重装 / 已装插件复验

`logs/final-rebuild-sec1b.txt`：先清六缓存面 → `env -u SA_PLUGIN_DEV zig build`（rc=0）→ `SA_PLUGIN_DEV=1 sa plugin install --dev .`（rc=0）→ `cmp` 构建产物与已装 .so rc=0。已装 .so 确实变化：

| 阶段 | size | mtime | sha256 |
|---|---|---|---|
| 重装前 | 129258466 | 2026-12-08 03:31:27 | `a688ec82…` |
| 重装后 | 129254370 | 2026-12-08 03:52:01 | `04eb4f2c…` |

在**已装插件**上复跑：目标 minim `CHECK_RC=1`（`UseAfterMove: identifier v`），合法 Vec<u8> 对照 `test_unit_r1394_vec_let_alias_live.sla` `CHECK_RC=0`。构建缓存随后已清空（`.zig-cache`、`zig-out`、`.sla-cache`、`tests/.sa_cache`、`demos/**/.sa_cache`）。

## 4. 改动文件

- `src/type_checker.zig` — 整绑定 let 的 Vec/GrowVec 豁免收紧为「元素不持有堆句柄」；SEC-1b 注释。
- `tools/run_diag_checks.sh` — 新增 `FieldMoveAggregate-whole-binding-alias` 判词。
- `tests/test_error_def_cxxxvii_whole_binding_alias.sla` — 目标 minim 逐字节固化回归夹具。
- `RESULT-SEC1B.md` — 本文。
