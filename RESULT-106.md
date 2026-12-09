# RESULT-106 — SA 文本发射路两发射层缺陷修复

分支 `tuplefix-106`，基点 `0e84aeff8634a6c1cf0f01d50cea171de2be1697`。
只改 SA 文本路：`src/codegen.zig` 一个文件；未动 sci，未动 `sab_codegen.zig` /
`drop_sep.zig` 等 SAB 路文件（`git diff --name-only` 只有 `src/codegen.zig`）。
SAB 已封存：定向子集显式排除名字含 `sab` 的用例，所有 fixture 验证用
`--test-backend sa`。

## 1. 两缺陷的改动文件 / 行数

| 缺陷 | 文件 | 改动量（含注释） |
|---|---|---|
| N1（壳释放） | `src/codegen.zig` | 约 34 行：新增 `heap_tuple_call_results` 登记/清理/每函数重置；两类调用发射点登记元组返回值寄存器；解构点在 `load` 之后、`emitRelease` 之前用 `emitAggregateCellFree` 发 `call @sa_mem_free(^reg)` 并 `!reg`。 |
| N2（调用方栈槽） | `src/codegen.zig` | 约 263 行：新增 `sret_result_regs` / `sret_out` / `sret_return_expr` / `sret_call_site`；`isSretReturnType` / `sretSlotSize` / `emitCopySretScalarsInto`；为合格函数额外发射 `__sret` 变体；调用点用 `stack_alloc` 槽并调用变体；返回位字面量直写槽、非字面量逐字段拷贝；`emitRelease` 对栈槽结果只 `!reg` 不释放。 |
| 合计 | `src/codegen.zig` | `297 insertions(+), 15 deletions(-)`（`git diff --stat`）。 |
| 复现程序 | `minim-106.sla`（新增） | 28 行。 |

N2 的槽是**调用方栈帧**里的 `stack_alloc`，每个调用点、每次调用各有自己的槽，
多线程安全；没有使用任何每函数静态槽。

## 2. 构建 / 装机 / 缓存协议

- 构建：`env -u SA_PLUGIN_DEV SCI_ROOT=/media/vdb/soundness-audit/build/sci-abf7178f HOME=/tmp/task106-home zig build -Doptimize=ReleaseFast`（ReleaseFast，`SA_PLUGIN_DEV` 被 `-u` 去掉）。
- 装机：`SA_PLUGIN_DEV=1 "$SA" plugin install --dev .`（显式路径形式，`SA=/media/vdb/soundness-audit/build/sci-abf7178f/zig-out/bin/sa`）。
- 已装 `.so`（`$HOME/.local/share/sa_plugins/installed/sla/current/libsla.so`）：
  - 基点：39,366,824 B，mtime `2026-12-09 11:43:13 +0800`；
  - N1 阶段：39,371,520 B，mtime `2026-12-09 11:58:10 +0800`；
  - 最终（N1+N2）：39,947,752 B，mtime `2026-12-09 12:59:55 +0800`。
  size 与 mtime 均变化；`cmp` 构建产物与已装 `.so` 一致（rc=0）。
- 每次验证前清两处缓存：树内 `.sla-cache` 与 `$HOME/.cache/sa/frontend`；编译/测试均带
  `SLA_NO_FRESHNESS_CACHE=1`，`sla build` 带 `--no-cache`，`build-exe` 带 `--no-incremental`。
- 单次测试运行墙钟约 2 秒，远低于白天 10 分钟上限；没有触发中断。

## 3. 最小复现：fail-before / pass-after

程序 `minim-106.sla`：`fn make(seed: u64) -> (bool, u64, u64)` 是普通 `fn`（真实 SA
`@call` 边界），主函数 `for i in 0..1000000 { let (ok, a, b) = make(i as u64); ... }`，
末尾对累加值做精确断言 `acc == 1000001999999`，因此同时验证解构数据正确。

### 3.1 发射 SA（判据）

基点（`/tmp/task106-evidence/base/minim-106.emitted.sa`）：

```
 9:    tmp_0 = alloc 24                  ; callee 每次调用堆分配壳
47:    tmp_14 = call @sla__make(tmp_13)
49:    ok = load tmp_14+0 as u8
50:    a  = load tmp_14+8 as u64
51:    b  = load tmp_14+16 as u64
52:    !tmp_14                          ; 空操作释放：没有 sa_mem_free
```

N1 阶段（`/tmp/task106-evidence/n1/minim-106.emitted.sa`，解构处）：

```
47:    tmp_14 = call @sla__make(tmp_13)
49:    ok = load tmp_14+0 as u8
50:    a  = load tmp_14+8 as u64
51:    b  = load tmp_14+16 as u64
54:    call @sa_mem_free(^tmp_15)       ; 真正的壳释放
55:    !tmp_14
```

最终 N2 阶段（`/tmp/task106-evidence/final2/minim-106.emitted.sa`）：

```
25:@sla__make__sret(__sla_sret_out: ptr, seed: u64) -> ptr:
27:    store __sla_sret_out+0, tmp_8 as u8
31:    store __sla_sret_out+8, tmp_10 as u64
35:    store __sla_sret_out+16, tmp_12 as u64
38:    return __sla_sret_out             ; 变体内无 alloc
...
64:    tmp_21 = stack_alloc 24           ; 调用方栈槽（线程安全）
65:    tmp_20 = call @sla__make__sret(tmp_21, tmp_19)
66-68: 三次 load tmp_20+...              ; 无 alloc、无壳释放
```

原 `@sla__make` 仍保留 heap 版本供其它调用点/vtable 使用；只有热解构点改走 sret。

### 3.2 RSS（`/usr/bin/time -f 'maxrss_kb=%M'`；同一程序只改循环上界 0 / 100k / 500k / 1M）

| 循环次数 | 基点 maxrss (KB) | N1 阶段 (KB) | 最终 N1+N2 (KB) |
|---|---|---|---|
| 0 | 1764 | 1764 | 1764 |
| 100,000 | 4,964 | 1764 | 1764 |
| 500,000 | 17,380 | 1764 | 1764 |
| 1,000,000 | 32,996 | 1764 | 1764 |

- fail-before：RSS 随调用数线性上涨（1M 约 +31 MB，与 24 B 壳 + 分配器开销一致）。
- pass-after N1：发射 SA 有壳释放，RSS 全程 1764 KB 不涨。
- pass-after N2：发射 SA 热路径无每次调用堆 alloc，RSS 同为 1764 KB 不涨。
- 1M 程序退出码 0（精确断言通过），说明 sret 写入的字段值正确。

### 3.3 不误释放 / 未覆盖形状保持原路

- 4 字段元组 `fn make4 -> (u64,u64,u64,u64)` 解构（`/tmp/task106-evidence/n2/control_4field.emitted.sa`）：
  仍 `alloc 32` + `call @sla__make4`，`grep -c sa_mem_free` = 1，证明 N1 在 N2 未覆盖形状上仍生效。
- 借用/非堆值不进入 `heap_tuple_call_results`，解构点不为其发释放；sret 栈槽结果进入
  `sret_result_regs`，只 `!reg` 不发 `sa_mem_free`。

## 4. 定向测试：失败名集逐名对照

### 4.1 Zig 单元子集（非 SAB，27 个名字含 tuple/struct/destructure/return/aggregate/call-result 的用例）

- 基点：`/tmp/task106-evidence/base/subset.txt` — 27 个，失败 1 个；
- 最终：`/tmp/task106-evidence/final2/subset.txt` — 27 个，失败 1 个；
- 失败名集两侧完全一致：

```
plugin_tests.test.sla check rejects D10 cell-backed call-result borrow return
```

`sorted` 后 `diff` rc=0（不是只比计数）。该失败在基点即存在，非本次引入。

### 4.2 SA 文本 fixture 子集（18 个含元组/结构体返回或解构的 `tests/*.sla`）

`sa sla test <file> --test-backend sa`；失败名定义为 `FILE:<文件名>`（rc≠0）加
`TEST:<[FAIL] 名>`。

- 基点：`/tmp/task106-evidence/base/fixtures.failure-names.txt` — 10 个 FILE 名，0 个 TEST 名；
- 最终：`/tmp/task106-evidence/final2/fixtures.failure-names.txt` — 同 10 个 FILE 名，0 个 TEST 名；
- `diff` rc=0。10 个文件级失败全部是环境问题（缺 `sa_std/sse.sla`、`sa_std/slice_pool.sla`
  或 `error.AccessDenied` 的 `@import`），两侧逐字相同；没有任何新增失败。

过程中确实捕获到一次回归并已修复：早期 sret 变体对 `return a`（命名参数）只拷贝字段
未退休源寄存器，触发 `xlvii` 的 `MemoryLeak 1012`；在两处返回发射补 `!vr` 后，
`xlvii` 恢复 rc=0，名集 diff 归零。

## 5. 冒烟（装机后插件）

1. `minim-106.sla`（元组）用装机插件 `sa build-exe` 编译并运行，退出码 0、RSS 1764 KB；
   关键发射 SA 见 §3.1 最终 N2 片段。
2. 小结构体冒烟 `/tmp/task106-evidence/n2/struct_smoke.sla`：
   `struct Triple { a: u64, b: u64, c: bool }`、`fn mk(i: u64) -> Triple`、主函数 1M 次
   `let t = mk(i as u64)` 并读字段，精确断言 `acc == 1000002000000`。
   关键发射 SA（`/tmp/task106-evidence/n2/struct_smoke.emitted.sa`）：

```
@sla__mk__sret(__sla_sret_out: ptr, i: u64) -> ptr:
    store __sla_sret_out+0, tmp_8 as u64
    store __sla_sret_out+8, tmp_10 as u64
    store __sla_sret_out+16, tmp_12 as u8
    return __sla_sret_out
...
    tmp_21 = stack_alloc 17
    tmp_20 = call @sla__mk__sret(tmp_21, tmp_19)
    ... load t+0 / t+8 ...
    !t                                  ; 无 alloc、无壳释放
```

编译/运行退出码 0，maxrss 1764 KB。

## 6. 未覆盖形状（保持原 heap 路径）

以下形状不走 N2 的 sret 变体，保持原发射；其中元组返回仍受 N1 壳释放保护：

1. 1 字段元组；以及 4 个及以上字段的元组（control：仍 `alloc 32` + N1 释放）。
2. 字段非标量的元组/结构体：`Vec`/`String`/嵌套 tuple/struct/`&` 借用字段等。
3. 1 字段或 4 个以上字段的 user-defined struct；union / opaque struct。
4. 带 `update_expr` 的 struct literal、enum literal 返回、fallible/`T!` 返回、async 函数、
   variadic 函数、extern / decl-only 函数、`main` 本身。
5. impl/overload 方法与 trait 方法（由 `genFuncDeclNamed` 直接发射，本次未生成 sret 变体）。
6. 函数指针 / vtable 间接调用，以及未走直接调用发射器的调用形态（如部分 `genResolvedFunctionCall`
   路径）——它们继续调用原 heap 版本；若是元组返回，N1 仍发壳释放。
7. 直接对 tuple literal 解构（`let (a,b,c) = (1,2,3)`）不属于“按值返回”范围，未改。

另外，N2 只为合格函数**额外**发射 `__sret` 变体并只让热解构/命名绑定调用点使用它；
原有符号与 vtable 不变，因此非热路径行为保持原样。
