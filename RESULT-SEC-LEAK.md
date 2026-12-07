# RESULT-SEC-LEAK — (cxxxiv) 元素读抑制 Vec 深释循环的系统性泄漏

分支 `sec-leak-cxxxiv`，基线 `ea98b334`。工作树 `/media/vdb/cb-sec-leak-work/sa_plugin_sla`。
用户裁定 2026-12-07：优先修复（边角形升级为系统性缺陷）。

## 1. 机理（第一步，改码前钉死，不跳过）

### 1.1 发射判据的确切位置

逐元素深释循环 `L_DD_HEAD/L_DD_BODY/L_DD_DONE`（每元素一次
`EXPAND VEC_FREE` / `STRING_BUF_FREE`，随后 `EXPAND VEC_FREE` 释数组）由
`emitContainerElementDrops` 发射：

- `src/sab_codegen.zig:3902-3974`（`emitVecElementDrops` 包装在 3902-3912，
  `emitGrowVecElementDrops` 在 3914-3921，循环体本体在 3923-3974）。
- SA-text 镜像：`src/codegen.zig:1741-1743`（`emitVecElementDropsText` 调用点）；
  循环体发射在 `emitVecElementDropsText` 内。

是否发射该循环的唯一门控在 `emitDeepValueDrop` 的 `.deep_vec` / `.deep_growvec` 分支：

- `src/sab_codegen.zig:3720-3737`，关键行 **3729**：
  `if (!self.tc.dropTaintCoversAt(taint_node, key) and !self.tc.dropCloneCoversAt(taint_node, key)) { emitVecElementDrops(...) }`
- `src/codegen.zig:1732-1750`，关键行 **1741**（同判据，`dropTaintCovers` /
  `dropCloneCovers` 是加别名翻译的包装，见 `codegen.zig:641-674`）。

`may_alias` 快路径（sab_codegen.zig:3721 / codegen.zig:1733）还会在
`dropTaintCoversAt` 覆盖时整个字段只做 husk 释放（`emitMove`）——这是 struct 持有者
（m81/m84/m74/m75）`VEC_FREE 0` 的直接原因。

### 1.2 判据为什么会被元素读误命中（关键）

`dropTaintCoversAt` / `dropCloneCoversAt` 在 `src/type_checker.zig:1791-1823` 用
**前缀/重叠**匹配：只要 taint 集合里存在 `key` 本身，或以 `key` 加 `.` / `[` 为前缀的
子串（`taintKeyHasPrefix`，1801-1806），就算“覆盖”。

drop-taint pass（`src/type_checker.zig:1825-1852`、`walkTaintExpr` 2262-2285、
`maybeTaintPlace` 2199-2260）把“按值读出的自有值位置”登记进 taint 集合：
- `index_expr` 的 consuming 读（如 `println("{}", v[0])`、`let x = v[0]`、
  `v[0] == ...`）走到 `maybeTaintPlace`，`taintKeyOfPlace`（1834-1837）经
  `placeOfExpr`（695-732）/ `fieldPlaceDesc`（754-768）得到 `v.0`，再由
  `addDropTaint`（2257-2259）**不加 `clone:` 前缀**写入 = 普通 taint。
- `dropTaintCoversAt(node, "v")` 逐条比对：`taintKeyHasPrefix("v.0", "v")` 为真
  （`.` 是合法分隔），于是“元素 `v.0` 被读出”被当成“整个 `v` 被移出”。
- 元素读 **不是** move：m95（同一元素读两次仍双 seed）与 m114（整绑定借读干净）
  共同否决“元素读 = 部分 move”；元素读是借读。PROBE-macro-11 方向 1 进一步钉死：
  m96/m98 的抑制是粘性的（后补 len 不恢复），m97 的元素**借读**不抑制循环而是
  引入另一缺陷 (cxxxix)。

因此：**元素读把子位置 `v.0` 登记成普通 taint → 前缀覆盖使 `.deep_vec` 的门控
误以为整个 Vec 的所有权已转出 → 循环被抑制 → 只剩 `emitOwnedBufferFree` 的单次
`VEC_FREE`（或 struct 字段的纯 husk 释放）→ String 元素缓冲无人释放 = 泄漏。**
这与作用域（块尾/函数尾）、持有者类型（裸 let / 别名 / struct 字段 / 数组持有者）、
是否移动过全无关，正好解释 PROBE-macro-09/10 的全部矩阵。

### 1.3 真正需要抑制的两种所有权转出（防双释的硬约束）

前缀匹配原本服务于两类**真实**所有权转移，修复必须保留它们的抑制：
1. **跟踪 move**：整个 Vec 位置被移出（如 `let h2 = Hold { v: h.v }`、
   `sink(h.v)`），taint key 与 `key` **精确相等**；新主人/callee 负责深释，原位置
   不得再深释。
2. **Role A copy-as-move / DEF-VECCLONE-A**：字段在 clone 点被读
  （`let a = h.v`、按值参数），登记 `clone:h.v`；codegen 发裸 `VEC_CLONE`
   （新数组、共享元素缓冲），由 clone 一侧（常见为深释 callee）释放元素。原位置
   必须保持 container-only，否则双释。
3. 元素读登记的 `v.0` 属于**严格子位置**，既不是整位置 move，也不是 clone 点字段读
   ——它不应抑制任何深释义务。

结论：判据应从“前缀/重叠覆盖”改为“**精确键覆盖**”——`key` 本身被 taint、或
`clone:key` 存在时才抑制；严格子键（元素读）不再抑制。

## 2. 修复形态与理由

候选与取舍：

1. **发射条件改判据（采用，配套所有权标记）**：把 `.deep_vec` / `.deep_growvec`
   的释放门控从“前缀/重叠覆盖”收紧为“精确键覆盖”，再补一个 `elemloan` /
   `elemloan_src` 标记区分“浅拷贝借用元素缓冲”与“所有权真正转出”。
2. drop 计划补记元素释放义务（放弃）：`plan.kind() == .deep_vec` 本就已经表示
   “元素类型有非 `.none` 的 drop 计划”，再记一份义务是重复信息，且无法回答
   “这份义务该由哪个主人履行”——正是本次双释的根。
3. 把所有浅拷贝点改成深克隆（放弃）：会让 m65/m66/m67 等 SEC-1 确定性 UAF
   minim 不再崩（等于顺手修它们的根），违反交叉跑约束。

具体改动（三个文件）：

- `src/type_checker.zig`：新增 `dropTaintCoversExactAt` / `dropCloneCoversExactAt`
  （1808 区）、`dropElemLoanCoversAt` / `dropElemLoanSrcAt` 及 `addElemLoan*`；
  `clearDropTaint` 一并清 `elemloan*` 标记；`deepPlanPlaceKey` 识别“元素自带缓冲
  所有权”的 Vec/GrowVec；`walkTaintStmt(.let_stmt)` 给浅拷贝绑定打
  `elemloan:<binding>`、给原主人打 `elemloan_src:<source>`，第二个 struct 字面量
  持有者（字段源，m75）也打 `elemloan`；返回转发 Vec 参数的调用结果（m86 的
  `keep(u)`）同样打 `elemloan`，但 `vec(...)` 构造器不打；`walkTaintExpr
  (.array_literal)` 对深计划元素不做转移 taint（m62 的数组持有者不深释）。
- `src/sab_codegen.zig:3720`、`src/codegen.zig:1800` 起的 `.deep_vec` /
  `.deep_growvec`：精确键门控 + `elemloan` 抑制 + `elemloan_src` 强制发射循环。
- `src/codegen.zig:2182` `emitDeepBindingElementsText`：同样尊重 `elemloan` /
  `elemloan_src`（裸 let 绑定走的是这一条路径，不是 `emitDeepValueDropText`）。

防双释的三道闸：已跟踪 move 转出的精确键仍抑制原位置；`clone:` 精确键仍抑制
clone 点原位置的循环（Role A copy-as-move callee 路径不改）；浅拷贝绑定/第二个
聚合持有者用 `elemloan` 只做 container-only 释放，元素缓冲由 `elemloan_src`
指定的唯一原主人释放。

## 3. 十份泄漏 minim：修复前后释放证据

原件取 `/media/vdb/soundness-audit/probes/{m62,m68,...}.sla`（审计用的逐字节
原件；`minims/` 目录里没有这十份观察形，见第 7 节说明）。每份先 `sa check`、
`sa build-exe --no-incremental`，保存发射的 `.sa`，再连跑 5 次。

| minim | 修复前 .sa（base `ea98b334`） | 修复后 .sa（已安装插件） | 5 次运行 |
|---|---|---|---|
| m62 | L_DD=0，VEC_FREE=0，仅 `sa_mem_free` | `L_DD_HEAD_9` @:185，逐元素 `EXPAND VEC_FREE` @:206，数组释 @:211 | 5/5 rc=0 `seed` |
| m68 | L_DD=0，VEC_FREE=3（h.v/a/b 各释数组，无元素释） | `L_DD_HEAD_9` @:166，元素释 @:187，数组释 @:197 | 5/5 rc=0 `seed seed` |
| m74 | L_DD=0，VEC_FREE=0 | `L_DD_HEAD_9` @:145，元素释 @:166，数组释 @:171 | 5/5 rc=0 `seed` |
| m75 | L_DD=0，VEC_FREE=0 | `L_DD_HEAD_9` @:185，元素释 @:206，数组释 @:211；第二个持有者只释壳 | 5/5 rc=0 `seed seed` |
| m80 | L_DD=0，VEC_FREE=1 | `L_DD_HEAD_8` @:181，元素释 @:202，数组释 @:207；块内副本只释数组 | 5/5 rc=0 `seed seed` |
| m81 | L_DD=0，VEC_FREE=0 | `L_DD_HEAD_9` @:138，元素释 @:159，数组释 @:164 | 5/5 rc=0 `seed` |
| m82 | L_DD=0，`EXPAND VEC_FREE v` @:119 | `L_DD_HEAD_8` @:122，元素释 @:135（`ELEMENT: ... EXPAND VEC_FREE tmp_41`），数组释 @:148 | 5/5 rc=0 `seed` |
| m83 | L_DD=0，VEC_FREE=2 | `L_DD_HEAD_10` @:153，元素释 @:174，数组释 @:180；别名只释数组 | 5/5 rc=0 `seed seed` |
| m84 | L_DD=0，VEC_FREE=0（只释 struct 壳） | `L_DD_HEAD_9` @:135，元素释 @:156，数组释 @:161 | 5/5 rc=0 `seed` |
| m86 | L_DD=0，VEC_FREE=2 | `L_DD_HEAD_10` @:176，元素释 @:197，数组释 @:203；副本与 keep 结果只释数组 | 5/5 rc=0 `seed seed` |

所有 5 次运行均无崩溃、无 `free(): invalid pointer`、无 double-free；输出与
修复前一致（本缺陷只漏内存，不改输出）。逐次 rc/输出见
`leak-work/logs/leak-installed.txt`，`.sa` 存于
`leak-work/minims-{base,installed}/*.emitted.sa`。

## 4. 31 份审计 minim 交叉跑

31 份 = `minims/` 中 mtime ≤ 2026-12-07 22:48:24 的全部 `.sla`（后来的 8 份
batch-11/SEC 附加 minim 不在本题 31 份口径内）。逐份 check/build/run 一次：

- **无一份确定性 UAF minim 从“崩”变成“正确”**。27 份可读 minim 中，22 份
  base/fixed 完全一致；5 份只在 SIGSEGV(139) / glibc abort(134) / 读 4 个 NUL
  字节之间摆动——SEC-2 RESULT §6 已记录这五种形态在**两个插件上都会**随堆布局
  变化。5/5 复核见 `logs/repeat-base.txt` 与 `logs/repeat-final.txt`：
  - `plain-branch-call-site-shallow-clone`：base 4×139+1×NUL，fix 3×139+2×NUL
  - `plain-field-alias-sink-use-after-move`：base 3×139+2×NUL，fix 4×139+1×abort
  - `plain-field-alias-struct-callee-use-after-move`：base 4×139+1×NUL，
    fix 3×139+2×abort
  - `plain-literal-true-branch-shallow-clone`：base 139，fix 3×NUL+2×139
  - `plain-returned-tuple-sink-use-after-move`：两者均为 NUL/139 混合
- 一度出现的 `macro-then-plain-double-move` 稳定差异（base 5/5 rc=139、
  fix 5/5 rc=0）已定位为我方“第二个 struct 字面量借用”判据误伤整绑定移入
  （m11 的 `Hold { v: v }`）；把该判据收窄为**字段源**后恢复 5/5 rc=139，
  与基线一致。未改动任何 SEC-1/SEC-2 缺陷根。

## 5. 插件语料失败名集对照（vs 基线 ea98b334）

- 诊断语料 `tools/run_diag_checks.sh`：base 45 passed / 1 failed，fix 45 passed /
  1 failed，失败名两者均为 `BigIntLiteralUnpinnedImport`。**零新增**。
- Zig 单元语料：用 `zig build test-batch-build -j1` 编译测试二进制后分批执行。
  base 与 fix 在 0–194 号区间的逐条结果一致，同一处失败
  `plugin_tests.test.sla sab backend lowers typed vec index directly`（[161/447]）；
  基线另一已知失败 `lowering_rules.test.shared result generic inner types`
  在 fix 上用定向 `-Dtest-filter` 复现为 FAIL，名字不变。**零新增失败名**。
- 另跑 `-Dtest-filter=drop` 定向 drop 测试：rc=0。

## 6. 清缓存 / 重编 / 重装

按 SEC-1/SEC-2 的六面协议：`clear_caches.sh` 清
`.zig-cache`+`zig-out`、`.sla-cache`、`$HOME/.cache/sa/frontend`、`tests/.sa_cache`、
`demos/**/.sa_cache`、`/tmp/diag_*`，并 `SLA_NO_FRESHNESS_CACHE=1` +
`--no-incremental`。重编用 `env -u SA_PLUGIN_DEV /home/ctyun/.local/bin/zig build`；
安装按 AGENTS.md 用 `SA_PLUGIN_DEV=1 sa plugin install --dev .`（非交互正式安装
在该 harness 被拒，沿用既定的 dev 安装协议）。

| 阶段 | 已装 `libsla.so` 大小 | mtime | sha256 |
|---|---|---|---|
| base `ea98b334` | 129,191,501 | 2026-12-08 00:17:06 +0800 | `3f707b05c1aba35c…` |
| 最终修复（清缓存重编后重装） | 129,295,394 | 2026-12-08 01:42:37 +0800 | `ac665c46d5ad33b0…` |

已装 `.so` 大小、mtime、sha 三者全变；`cmp -s zig-out/lib/libsla.so <已装>` rc=0。
第 3 节的 10×5 次复跑全部在这份**已安装**插件上完成。

## 7. 诚实局限 / 残余风险

- 十份泄漏 minim 的“原件”只在 `/media/vdb/soundness-audit/probes/m*.sla`；
  `minims/` 目录归档的是确定性崩溃形，未归档观察形（probe 的“是否登记请 muse
  裁定”）。故用了探针逐字节原件，未改动 `minims/` 任何文件。
- 31 份里有 4 份（`macro-assign-output-double-store`、
  `macro-assign-output-then-plain-double-move`、`macro-three-calls-double-move`、
  `macro-two-macros-double-move`）权限为 root:root 0640，本账号不可读，无法作为
  本次 A/B 直接跑；SEC-2 RESULT 记录它们在基线上为 check=1 / no_binary，本次
  改动不触及检查器诊断，故预期不变，但未亲测。其余 27 份全部实测。
- Zig 单元语料全量分批跑到 [194/447] 时单条 `sab backend lowers map clear`
  在 base 与 fix 上都极慢并触发 10 分钟命令上限；未取得完整 447 条最终汇总，
  故第 5 节只对已跑区间与定向复现作零新增断言。
- 本修复不改变检查器诊断，也不修 SEC-1/SEC-2 的根；那些 UAF minim 仍在崩，
  只是 fault 形态受堆布局影响。未跑全量 sci 套件，只跑上述定向测试。
