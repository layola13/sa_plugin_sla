# RESULT-CXLVII — DEF-CLONE-SHALLOW-SHARE（插件深克隆浅共享元素数组）

分支 `cxlvii-clone-fresh-array`。原定基点 `ceb6e67c`；开工时 master 已因 SEC-BORROW
推进到 `f8ab6fb6`，按要求先 rebase（5 笔重放全部无冲突），**实际基点 `13f9a3ce`**
（= `f8ab6fb6` + 重放的 fc74f61f/34785c36/dcb7ffb2/c79f6997/ceb6e67c）。
定层依据：`/media/vdb/soundness-audit/PROBE-F137-bisect.md` 第 1、2 节。

## 1. 根因复述（照定层，不另开定层）

- `c79f6997`（SEC-LEAK，(cxxxiv) 恢复 owning Vec 的深层元素释放）不是回退对象。
- 根因在克隆侧：`genVecCloneValueDeep` 先用 `EXPAND VEC_CLONE` 得到与原持有者
  **共享元素存储**的克隆，随后 `genReplaceBufferElementsWithClones` 的
  `L_CLONE_ELEM` 逐元素克隆循环把新克隆的 String 缓冲**原地写回共享槽位**，
  污染原持有者。深释恢复后，原持有者与克隆先后深释同一批缓冲 → 双释崩溃
  （rc 134/139）。检查器放行是对的（移出的是被调方克隆副本），程序合法。
- 定层裁定：只走 text 路、SAB 封存不碰、不改检查器、不回退/削弱 c79f6997 深释；
  克隆侧为克隆体分配独立新元素数组。

## 2. 改动点

`src/codegen.zig`（提交 `96f3abc9`）：

1. `genVecCloneValueDeep` / `genGrowVecCloneValueDeep`：不再先 `VEC_CLONE` 再原地改写；
   改为分配**全新的 Vec/GrowVec 容器**，逐元素深克隆后 push 进新数组（`EXPAND VEC_NEW`
   / `GROWVEC_NEW` + `VEC_PUSH` / `GROWVEC_PUSH`）。POD/内联元素仍走原零成本路径。
2. 新增 `genPushClonedBufferElements`：只向目标新容器写入，源缓冲只读，不再写回。
3. 三处克隆调用点改走 fresh-array 深克隆：字段/索引提取 `cloneBorrowedHandleFieldValue`、
   保活调用参数克隆（原 15508/15518）、let 绑定保活克隆（原 18019/18022）。
   `L_CLONE_ELEM` 循环仍在，但写入的是新数组。
4. c79f6997 的 `L_DD` 深释循环、`elemloan`/`elemloan_src`、检查器、SAB 后端均未改。

配套提交：`e49210fd` 把 4 份 minim 固化为 `tests/test_clone_fresh_array_regression/`
（照 `test_borrow_read_regression` 成例）；`d46b7a3f` 更新一条单测的文本断言（见 §3.5）。

## 3. 逐项验收数字

### 3.1 4 份 minim：fail-before / 修复后

- fail-before（定层报告，`ceb6e67c`）：1010/1015/1078/2011 各 **10/10 崩**
  （rc 134/139）。本次在实际基点 `13f9a3ce`（含 SEC-BORROW）复跑：1010/1015/1078
  各 **10/10 崩**，**2011 为 10/10 干净**——这是 SEC-BORROW 修掉 `&v[0]` 借读释放
  的直接后果（`let r = &v[0]` 正是 (cxxxix) 形），非本次修复所致。
- 修复后（4/4，各 10 次）：1010/1015/1078/2011 均 `OK=10 BAD=0`，全部 rc=0
  （修复前 1010/1015/1078 的 `BAD=10` 归零）。
- 1010 逐字节对：10 次运行与 `fuzz/1010.run.log` 全部 `cmp` 一致，内容
  `seed\nseed\n`（hex `7365 6564 0a73 6565 640a`）；其余 3 份亦逐字节对。

### 3.2 其余 18 份 F137 fuzz 形

名单（22 份 F137 减 4 份 minim）：1031/1033/1039/1045/1049/1065/1077/1084/1085/
2007/2017/2024/2029/2043/2081/2117/2130/2143。修复后逐份 check=0、build=0、
**10/10 干净且逐字节对**（期望均 `seed\nseed\n`），汇总 `TOTAL_CLEAN=18 TOTAL_BAD=0`。

### 3.3 防回退（(cxxxiv) 深释 / 借读免疫）

- RESULT-SEC-LEAK 的 10 份泄漏形：
  - 仍可 check+build 的 4 份（m74/m81/m82/m84）：`L_DD_HEAD` 计数 3，**5/5 rc=0 且逐字节对**，
    与 RESULT-SEC-LEAK 表内结论一致（输出 `seed`）。
  - 另 6 份（m62/m68/m75/m80/m83/m86）在实际基点已被 SEC-1b 检查器挡下
    （`UseAfterMove`）：在**修复前的实际基点 `13f9a3ce`** 用隔离 worktree + 隔离
    plhome 亲跑，6 份 check rc=1、错误首行逐份相同 → 与修复后完全一致，**零结论变化**。
    其深释义务因程序被拒而不触发；c79f6997 深释发射代码未改。
- 借读免疫形：m114 重编 **5/5 rc=0、`L_DD_HEAD`=3**；m115/m116/m119 的 `.sla` 为
  root:nogroup 0640、本账号不可读，无法重编（诚实局限），但其预编二进制各 3/3
  rc=0 输出 `seed`， recorded `.run.log` 亦为 `seed`；本次改动仅触及 Vec/GrowVec
  克隆发射，借读 lowering 未动，免疫结论不变。

### 3.4 4 份 minim 固化为仓内回归语料

`tests/test_clone_fresh_array_regression/`：4 份 minim 逐字节复制
（sha256 前缀 0921cb65 / f1a651b0 / 3cc810d1 / 5fcff052，与定层报告一致）+
`run_regression.sh`。修复前插件：**FAIL**（1010/1015/1078 崩、2011 过，3/4 败）；
修复后插件：**PASS**（4/4，各 10/10 rc=0、逐字节对）。

### 3.5 插件语料名集对账

`tools/run_tests_batched.sh 6` **前台跑到 447/447 结束**（未后台化后退出）。
修复前实际基点失败名集 4 个；修复后最终失败名集同为 4 个，**逐名一致、零新增**：

- `[161/447] plugin_tests.test.sla sab backend lowers typed vec index directly`
- `[224/447] plugin_tests.test.sla --no-cache bypasses a poisoned freshness gate entry`
- `[225/447] plugin_tests.test.sla test-input compilers honor a pre-source --no-cache (face B)`
- `[302/447] lowering_rules.test.shared result generic inner types`

过程中一度出现 1 个新增名 `[207/447] replace nulls source place after transfer in sa codegen`：
该单测以 `VEC_NEW<=2`、`VEC_CLONE>=1` 作为 clone-on-extract 的文本判据；fresh-array
克隆把 VEC_NEW 升到 3，触发断言。已按语义更新该单测（`d46b7a3f`：仍要求 `VEC_CLONE>=1`，
并改用 `L_CLONE_ELEM_HEAD` 区分 transfer/clone 两形），复跑后名集回到与基点一致。

### 3.6 构建装机双确认

清六面缓存（`.zig-cache`、`zig-out`、`.sla-cache`、`.sa_cache`、`tests/.sa_cache`、
`$HOME/.cache/sa/frontend`）后：`env -u SA_PLUGIN_DEV /home/ctyun/.local/bin/zig build`
→ BUILD_RC=0；显式路径 `SA_PLUGIN_DEV=1 sa plugin install --dev /media/vdb/cb-cxlvii-work/sa_plugin_sla`
→ INSTALL_RC=0。已装 `libsla.so` 与构建产物 sha256 均为
`22f2cdf7e75d42692910ce8d58b025ed9cf96aa81b15f24313b099ac4b0608f9`，`cmp` 逐字节一致。
最终在该装机上复跑 §3.4 回归语料仍 4/4 PASS。

## 4. 提交号

- 实际基点：`13f9a3ce`（master `f8ab6fb6` + 重放 ceb6e67c 系列）。
- `96f3abc9` — DEF-CLONE-SHALLOW-SHARE 修复（src/codegen.zig）。
- `e49210fd` — 4 份 minim 固化为仓内回归语料。
- `d46b7a3f` — 单测文本断言随新发射形态更新。
- 最终 HEAD：`d46b7a3f`。

## 5. 局限

- m115/m116/m119 源文件权限 root:nogroup 0640，无法重编；以预编二进制与在册 run.log
  作旁证，未伪称亲跑重编。
- 6 份 SEC-LEAK 泄漏形在实际基点已被检查器挡下，无法观察其深释发射；以基点同错误
  名集对照证明结论非本次改动所致。
