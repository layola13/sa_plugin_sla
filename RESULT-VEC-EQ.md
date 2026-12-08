# RESULT-VEC-EQ — DEF-PLUGIN-VEC-EQ-HEADER-ONLY (cxliv)

分支 `veceq-content-eq`，基线 master `ceb6e67c`；树 `/media/vdb/cb-veceq-work/sa_plugin_sla`。
用户 2026-12-08 亲裁：Vec `==` 先比长度、再逐元以元素类型的 `==` 比较。

## 1. 定位与现状固化（fail-before）

`sa sla build` 导出的 text 路输出显示，基线对 Vec `==` 只发一条裸 `eq`：

```
tmp_34 = eq a, b          ; a、b 为同内容不同 Vec，基线判 false
tmp_39 = eq e1, e2        ; 两个空 Vec，基线判 false
```

即比较的是 Vec 记录字（header/pointer 恒等），不读 `Vec_len`/元素。
路径：`genExpr` 的 `.binary_expr` 分派 → 所有专用 lowering 均 decline →
`genBinaryExprFallback` → `binaryOpName` → `planScalarBinaryOp` → `eq`。
Vec 是 std 运行期句柄类型（`tc.structs` 无 `Vec` 声明），所以
`genStructEqualityExpr` 不接管。

最小复现（`min.sla` / `empty.sla`）基线实测：同内容 panic code=1，
空==空 panic code=2，均判 false。

## 2. lowering 改动点

只改 text 发射 `src/codegen.zig`；`sab_codegen.zig` / `lowering_rules.zig` /
`type_checker.zig` 零改动，SAB 封存不碰。

| 位置 | 作用 |
|---|---|
| `src/codegen.zig:7022` `genVecEqualityExpr` | 二元 `.eq`/`.ne` 且两侧均为 `Vec` 时接管；生成两操作数寄存器后调用核心发射，`.ne` 用 `ne eq_reg, 1` 取反 |
| `src/codegen.zig:7054` `emitVecRecordEq` | 核心：长度检查 + 元素循环，递归入口（接收两个 Vec 记录寄存器，不合成 AST 节点） |
| `src/codegen.zig:7188` `emitVecElemEq` | 逐元比较：String → `EXPAND STR_EQ`（与 `str_eq` 调用先例同形）；Vec → 递归 `emitVecRecordEq`；其余 → `eq` |
| `src/codegen.zig:7216` `retireVecElem` | 元素寄存器退役：堆句柄元素由 Vec 持有，用 `emitForgetMovedValue`（不释放）；标量/内联 POD 用 `emitRelease` |
| `src/codegen.zig:22344`, `:22652` | 在 binary spine 与 `genExpr` 分派中插入 `genVecEqualityExpr`（先于 `genStructEqualityExpr`） |

只命中 `user_defined` 名 `Vec`；数组 `==` 未触及（demo 167 引用恒等维持）。

## 3. 发射形（长度检查 + 元素循环）

```
<slot> = stack_alloc 1
llen = load <left>+Vec_len as u64
rlen = load <right>+Vec_len as u64
len_eq = eq llen, rlen
br len_eq -> L_VECEQ_ELEMS, L_VECEQ_MISMATCH

L_VECEQ_MISMATCH:  !len_eq; store <slot>, 0 as u8; jmp L_VECEQ_DONE
L_VECEQ_ELEMS:     !len_eq; store <slot>, 1 as u8
                   <i_slot> = stack_alloc 1; store <i_slot>, 0 as u64
                   jmp L_VECEQ_HEAD

L_VECEQ_HEAD:      idx = load <i_slot>+0 as u64
                   in_range = ult idx, llen
                   br in_range -> L_VECEQ_BODY, L_VECEQ_ALL_EQ
L_VECEQ_BODY:      lslot = <left>+Vec_ptr + idx * vecElementSlotSize(elem)
                   rslot = <right>+Vec_ptr + idx * vecElementSlotSize(elem)
                   lelem = genLoadSlotValue(lslot, elem)
                   relem = genLoadSlotValue(rslot, elem)
                   elem_eq = <elem type == : eq / EXPAND STR_EQ / 递归>
                   br elem_eq -> L_VECEQ_NEXT, L_VECEQ_ELEM_DIFF
L_VECEQ_NEXT:      idx++ 并存回 <i_slot>; jmp L_VECEQ_HEAD
L_VECEQ_ELEM_DIFF: store <slot>, 0 as u8; jmp L_VECEQ_DONE
L_VECEQ_ALL_EQ:    jmp L_VECEQ_DONE            ; slot 保持 1
L_VECEQ_DONE:      out = load <slot>+0 as u8
```

长度不等直接 false，不读元素；长度相等才逐元。跨分支复用同一临时寄存器
时，`consumed_bindings` 会抑制第二次 `emitRelease`，故第二臂的 `!` 直接由
`outPrint` 发射，保证 verifier 各路径状态一致（此前 `PhiStateConflict` 1015 的根因）。

## 4. 回归语料与双证

新目录 `tests/test_vec_eq_regression/`，8 份语料（前 6 份为任务点名形，
后 2 份验证元素类型递归）：

| 语料名 | 形态 | 基线(sa) | 修复后(sa) |
|---|---|---|---|
| 01_same_content.sla | 同内容不同 Vec → true | FAIL(157) | PASS |
| 02_diff_content.sla | 同长异内容 → false | PASS | PASS |
| 03_empty_eq_empty.sla | 空==空 → true | FAIL(159) | PASS |
| 04_diff_length.sla | 长度不同 → false | PASS | PASS |
| 05_vec_i32_same_shape.sla | Vec<i32> 同形（含负值/0/重复）→ true | FAIL(161) | PASS |
| 06_clone_independent.sla | clone 与独立同内容 Vec → true | FAIL(162) | PASS |
| 07_string_elements.sla | Vec<String> 元素走 STR_EQ → true | FAIL(164) | PASS |
| 08_nested_vec.sla | Vec<Vec<i32>> 递归 → true | FAIL(165) | PASS |

基线 6 FAIL / 2 PASS → 修复后 8 PASS；失败名集从 `{01,03,05,06,07,08}` 缩为 `{}`，
零新增失败。02/04 本就由恒等比较给出正确 false，作为防回归守卫。

## 5. 名集对照与定向验证

- **text 路失败名集（--test-backend sa）**：基线 `{01,03,05,06,07,08}` →
  修复 `{}`；零新增。
- **SAB 直路失败名集（--test-backend sab）**：基线 = 修复 =
  `{01,03,05,06,07,08}`，逐名相同，零新增。SAB 封存不碰，该路仍为 header-only
  恒等（`sab_codegen.zig` 独立 lowering，`sa sab build` 反汇编仍是 `op.eq`），
  属本次范围外；text 路已按用户裁定修复。
- **发射文本 opcode/EXPAND 名集**：`min.sla` 基线 16 名，修复 17 名，唯一增量
  `stack_alloc`——它不是新 ISA 名，既有 for 循环发射（`253.base.sa`）已用；
  无新增 EXPAND 宏名（沿用 `VEC_NEW`/`VEC_PUSH`/`VEC_FREE`，元素比较沿用
  `STR_EQ`）。
- **旁证**：demo 167（数组引用恒等）sa/sab 双后端 PASS；demo 253（手写逐元
  比较）sa/sab 双后端 PASS，且其导出 text 与基线逐字节相同（`diff` rc=0），
  证明未波及其余发射。
- **插件单元测试（定向，非全量）**：`-Dtest-filter=vec` 3 pass / 1 fail
  （`sla sab backend lowers typed vec index directly`，基线同形 FAIL，零新增）；
  `-Dtest-filter=str_eq`、`equality`、`short_circuit`、`str_eq loaded`、
  `loop backedges`、`structFieldsAllNumeric` 均 rc=0。
- 未跑全量套件（白天口径），全量留夜间/全量机。

## 6. 清缓存

按六面协议（`.zig-cache`+`zig-out`、`.sla-cache`、`$HOME/.cache/sa/frontend`、
`tests/.sa_cache`、`demos/**/.sa_cache`、`/tmp/diag_*`）+ `SLA_NO_FRESHNESS_CACHE=1`，
每次构建/ installs 前均执行 `clear_caches.sh`；段末再清本树缓存。
dev 插件全部经 `SA_PLUGIN_DEV=1 sa plugin install --dev .` 安装，调用 `sa sla`
子命令一律带 `SA_PLUGIN_DEV=1`。

## 7. 残余风险

- SAB 直路（`--test-backend sab`）未修，Vec `==` 仍为恒等；按纪律封存不碰。
- `Vec<T>` 中 T 为其它堆句柄容器（HashMap/Chan 等）走 `emitVecElemEq` 的
  标量 `eq` 分支，未做内容展开；本次裁定只点名 String 与 Vec 递归。
