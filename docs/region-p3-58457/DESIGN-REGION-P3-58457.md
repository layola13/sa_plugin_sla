# P3 设计稿：region 返回契约 + 提升拷贝 + ArenaGoroutine 放宽

派段：muse 58457（2026-12-17，裁定序 P3→P1→P2）。Ack sent 58459。
前置：Gig 研究段 58426 报告 `REPORT-GIG-58426.md` §3/§5（sha256 53dbabcb…）。
本稿口径：设计稿 + 探针规格 only，不改实现代码；实现分段待本稿定稿后另行派活。
基线：sla `contract-attr` 4c05c0e（S4 已落地，ls-remote 回读在案）；本分支
`region-p3-58457` 自 4c05c0e 切出，不叠 MODEL_P2 f5972088（待 muse 代推的独立段）。

## 0. 一句话

SA 的 arena 逃逸纪律已经是「块内完备」：`check_arena.rs` 以 thread-local
`ArenaFrame` 栈逐条封逃逸路线（ArenaUnsafe / ArenaEscape / ArenaDomain /
ArenaGoroutine 四类，语料 44 项：ok 8 + error 36，2026-12-17 08:56 CST 于
25027 contract-attr 树实数）。缺的是三件「跨函数 / 跨域」的提升：
(1) 返回借用「系于哪个参数」没有签名级契约，跨函数判定靠被调方实现视角；
(2) 内层→外层域的提升拷贝只有 clone_out 个案（借入→新值出），无显式算子与
目标域标注；(3) ArenaGoroutine 一刀切拒绝 arena 值跨 goroutine，
Concurrency-Lifetime Rule（任务必在所借内存回收前终止）未成文，P2 scope
落地后无放宽通道。P3 把这三件写成可检查的契约与算子，全部复用
contract-attr 55859 已落地的管线（S1 属性解析 / S2 谓词校验 / S4 双点位
诊断与 `--error-format=json`），不新开检查骨架。

## 1. 现状锚点（实现落点，均为 4c05c0e 实核）

| 面 | 现状 | 文件 |
|---|---|---|
| arena 域检查 | `ArenaFrame{frame, roots, tainted_closures}` thread-local 栈；`check_arena_block` push/pop；`arena_on_let` 做 root 安全 + move-in 拒绝 + 闭包 taint | `crates/sla-checker/src/check_arena.rs`、`check_arena_tail.rs` |
| 逃逸诊断 | ArenaUnsafe（类型闭包禁类，最大不动点穿环）/ ArenaEscape（return、store-out、by-value 传参）/ ArenaDomain（外值 move-in，含嵌套跨域）/ ArenaGoroutine（go 传参、chan 发送） | `diag.rs` ErrorKind；`check_arena.rs:216/459/480/509/525/564` |
| clone-out 出口 | 唯一合法导出 = 借入→普通域新值（`test_arena_ok_clone_out.sla`：`clone_vec(&v) -> Vec<String>`）；root 本身永不出域（设计 1.5/3 R2） | 语料 + `check_arena.rs` 头注 |
| 嵌套域 | 独立域（Jev U4=A）：跨域 move 双向拒绝（ArenaDomain，`test_error_arena_nested_cross.sla`），跨域只读借用合法（`test_arena_ok_nested_borrow.sla`） | 语料 |
| go 边界 | `go f(x)` 命名函数/单参 word-or-ptr/借用载荷拒绝（GoBorrowPayload）；arena 路线 6 由 check_go 驱动真实调用喂 arena 检查器 | `crates/sla-checker/src/check_go.rs` |
| 契约管线 | `@requires/@ensures` 属性解析（S1，`decl_contract.rs`，可与 `@arena` 叠加）；S2 受限纯子集校验（仅 `&&`/`!`，违例 SLA-CONTRACT-003 等，诊断带属性行）；S4 `Diagnostic.points: Vec<DiagPoint{role,line}>` 双点位（role `"contract"` + `"call-site"`/`"exit"`，line 0 不发点）+ `to_json()`（code/kind/message/hint/points）+ CLI `--error-format=json` | `decl_contract.rs`、`check_contract*.rs`、`diag.rs:191-285` |
| 签名注册 | `.sai/.sal` 契约解析 → plugin wiring → `ExternSig` 注册（D-A2）；普通 fn 签名在 checker `FuncSig/ParamSig` | `contract.rs`、`contracts.rs` |

关键观察：arena 检查器今天是「单函数、块内」视角——它知道 root 在哪个
`ArenaFrame`，但函数签名不携带「返回值借自哪个参数」，故
`fn pick(x: &Vec<String>) -> &String` 这类返回借用在调用点无法按契约系定
寿命，只能靠被调方体内的逃逸检查兜底。P3 的契约子句正是把这一系定关系
提升进签名，使调用点可模块化检查（与 contract-attr「契约进签名」同构）。

## 2. 设计一：region 返回契约子句 `@region(...)`

### 2.1 语法（复用 S1 属性管线）

```
@region(a)
fn first(a: &Vec<String>) -> &String { ... }

@region(a, b.*)
fn pick(a: &Vec<String>, b: &Pair) -> &String { ... }

@region()
fn static_name() -> &String { ... }   // 仅静态数据
```

- 形态：`@region(<项>, ...)` 堆叠在 `fn` 前，与 `@requires/@ensures/@arena`
  同层堆叠（S1 的 `parse_contract_attr_decl` 堆叠循环扩一格：属性名集合
  `requires|ensures|region`；`@arena` 叠加逻辑不变）。
- 项文法（Gig `region(a, b.*)` 的 SLA 化）：
  - `name`：返回借用系于参数 `name` 本身（参数须为借用型 `&T`/`[]T` 等
    借用面；按值参数不可系定，见 2.3 违例 R-2）；
  - `name.*`：系于参数 `name` 所指数据（参数为指针/借用载体时，返回借用
    的寿命随被指数据，不随载体本身）；
  - 空表 `@region()`：返回借用仅系于静态数据（字符串字面量、静态表）。
- 位置约束：至多引用前 15 个参数（Gig 上限，SLA 取同值以便与
  `ExternSig` 既有参数序对齐；超限为解析期拒绝，见违例 R-5）。
- AST：`FuncDecl` 增 `region: Option<RegionClause>`，
  `RegionClause { items: Vec<RegionItem>, line: u32 }`，
  `RegionItem { param: String, deref: bool }`。行号沿 S4a 的 line 管线
  （属性行 = 契约点位）。
- 无子句 = 现行语义（不收紧）：未标注函数维持今天的块内逃逸检查，
  调用点对返回借用按「系于全部借用参数的最短寿命」保守处理——与今天
  无契约时的行为一致，保证 cand-only=0（见 §5）。

### 2.2 语义与检查（两处：定义点 + 调用点）

定义点（被调方体内，挂 `check_arena` 同层）：
- 函数返回借用型（`&T`、借用字段载体等既有借用面判定复用 check_go 的
  borrow-carrying 谓词同源实现）时，每条 `return`/尾表达式的借用来源须
  落在契约项集合内：来源为参数 `a`（或其投影）⇒ 须有 `a` 或 `a.*` 项
  （投影层级规则：`a` 项覆盖 `a` 的直接借用与一层投影，`a.*` 覆盖经
  解引用后的被指数据；细则见探针 P3-R3/R4）；
- 来源为局部变量、arena root、临时量 ⇒ 违例（系于局部，R-3）；
  来源为静态数据 ⇒ 仅 `@region()` 或含静态项时合法（R-6）；
- 函数返回非借用型时 `@region` 子句无意义 ⇒ 违例 R-1（防滥标）。

调用点（调用方，挂调用检查，与 S3 证明骨架同层）：
- 调用结果借用的「域」= 契约项所指实参的域的交集（多项取最短寿命）；
  结果随后参与逃逸判定（return/store-out/go/chan）时，以该域代入
  既有 arena 逃逸规则——即把今天「root 名字」判定推广为「借用域」判定：
  结果系于 arena root 的借用时，其逃逸等价于 root 借用逃逸（借用本身
  跨块使用即违例，复用 BorrowUseAfterInvalidation 同源活性集）；
- 实参为 arena root 的借用且结果被存入外层/返回 ⇒ ArenaEscape
  （双点位：契约点 + 逃逸点，见 §4）。

模块化收益：调用点不再需要被调方实现；`.sai` 外部契约同步携带
`@region`（`contract.rs` 的 `ExternalFunction` 增同名字段，plugin wiring
转 `ExternSig`），与 D-A2 的既有流向一致。

### 2.3 违例表（诊断码沿 SLA-CONTRACT-* 编号续排，S2 风格）

| 码 | 违例 | 点位 |
|---|---|---|
| SLA-REGION-001 | `@region` 标在非借用返回的函数上 | 契约点 |
| SLA-REGION-002 | 项引用未声明参数 / 按值参数（不可系定） | 契约点 |
| SLA-REGION-003 | 返回借用系于局部/arena root/临时量（不在契约项内） | 契约点 + exit 点 |
| SLA-REGION-004 | 调用点结果借用逃逸出其系定域（return/store/go/chan） | 契约点 + 逃逸点 |
| SLA-REGION-005 | 项引用参数序 > 15 / 重复项 / `name.*` 用于非载体参数 | 契约点 |
| SLA-REGION-006 | `@region()` 函数返回非静态借用 | 契约点 + exit 点 |

全部违例走 S4 双点位：`points=[{contract, 属性行},{exit|call-site, 行}]`，
`hint` 给可执行修复（如 `; fix: add a to @region(...) or return a clone`），
`--error-format=json` 输出字段与 S4b 完全一致（code/kind/message/hint/points）。

## 3. 设计二：提升拷贝算子 `region_promote`

### 3.1 形态

```
arena {                          // 内层域 D1
    let v: Vec<String> = build();
    let w = region_promote(v);   // 深拷贝到紧邻外层域 D0（或普通域）
}                                // w 在 D0 合法存活
```

- `region_promote(x)`：显式深拷贝，把 `x` 从其当前 arena 域提升到紧邻
  外层域（嵌套时为父域；最外层 arena 内调用则提升到普通域）。
  类型上结果标注目标域（检查器内部域标记，不进源码类型面——与今天
  root 的域由 `ArenaFrame` 隐式携带同构）。
- 语义等价于今天的 clone-out 个案的泛化：clone-out 是「借入→手写新值」，
  promote 是「编译器生成的深拷贝→目标域新值」；两者并存，clone_out
  语料保持合法（不收紧）。
- 深拷贝可达性门：被提升类型的闭包须在 ArenaUnsafe 的安全集内
  （复用 `check_arena.rs` 的 BANNED/SAFE_LEAVES 闭包判定）——含禁类
  （Arc/Box/句柄/原始指针/借用字段等）的类型不可 promote（违例 P-2），
  因为深拷贝语义对这些类无定义；这与 ArenaUnsafe 是同一道门的不同出口。
- 消费纪律：promote 消费源绑定（move 语义，源在内层域随即失效），
  防「拷贝后源再被当外层值用」的别名混淆；源为借用时拒绝（须传 owned
  root 或 owned 临时，违例 P-3）。
- 与 P1（frozen，后续段）的组合点预留：`freeze(move region_promote(x))`
  为「提升后零拷贝共享」的收尾形态；本段不实现 freeze，仅在探针规格里
  留组合探针占位（P3-X1，标注待 P1）。

### 3.2 违例表

| 码 | 违例 | 点位 |
|---|---|---|
| SLA-REGION-101 | 在非 arena 域内调用 `region_promote`（无源域） | 调用点 |
| SLA-REGION-102 | 被提升类型闭包含 ArenaUnsafe 禁类 | 调用点 + root 定义点 |
| SLA-REGION-103 | 源为借用/非 owned（promote 须消费 owned 值） | 调用点 |
| SLA-REGION-104 | promote 结果再被 move 回内层域（方向错误，ArenaDomain 同源） | 调用点 + move 点 |

诊断文案沿 ArenaEscape 的既有口吻（「clone it out explicitly」→
「region_promote it to the outer domain」），hint 可执行。

## 4. 设计三：Concurrency-Lifetime Rule 成文 + ArenaGoroutine 放宽

### 4.1 成文规则（写入设计文档与 check_go/check_arena 头注）

> **Concurrency-Lifetime Rule**：任务（goroutine）必须在其所借/所持
> arena 内存回收之前终止。形式化：设任务 T 的寿命区间为
> [spawn 点, join/drain 点]，其所持 arena 值的域 D 的寿命区间为
> [arena 块入口, arena 块出口]；合法当且仅当 T 的区间 ⊆ D 的区间，
> 且该包含关系可由词法结构静态判定。

### 4.2 放宽条件（P2 scope 为载体；本段只定规则与探针，不实现 scope）

今天：`test_error_arena_go_spawn.sla`——arena root 传 `go worker(v)`
一律 ArenaGoroutine（路线 6），chan 发送同拒。
放宽后合法形态（须 P2 的词法 scope 落地后才可判，本段探针先行规格化）：
- spawn 位于 arena 块词法内部，且任务句柄在同一 arena 块内被 join/drain
  （P2 scope 的 must-join 仿射句柄保证），⇒ arena 值可作 spawn 参数
  （仍须过 GoBorrowPayload 的既有借用载荷门：传 owned root 或
  §2 契约系定的借用，裸借用载荷仍拒）；
- chan 发送：chan 的接收端寿命同受 scope 约束时同理放宽；
  chan 逃逸出 scope/arena 块 ⇒ 仍 ArenaGoroutine；
- spawn 在 arena 块外、或句柄存入外层容器、或 join 在块外 ⇒ 仍拒
  （违例 G-1..G-3，码沿 ArenaGoroutine + 双点位：spawn 点 + arena 出口点）。

本段交付边界：成文规则 + 放宽判定表 + 探针规格（P3-G* 探针标注
「待 P2 scope 实现后启用」，本段实现阶段只须保证：无 scope 时行为与
今天逐项一致，即既有 36 项 error 语料全拒、8 项 ok 全过）。
这样 P3 可独立落地（契约 + promote），放宽通道在 P2 时只加
「词法包含判定」一格，不回改 P3 的契约/promote 面。

## 5. 验证门：cand-only=0（冻结差分口径）

沿用九头/Hark 三头的冻结差分法：以 4c05c0e 为 base、P3 实现为 cand，
同一冻结语料矩阵双跑，逐项对齐失败集：
- **不收紧门**：既有 44 项 arena 语料（ok 8 + error 36）+ contract 语料
  + go 语料在 cand 上失败集 ⊆ base 失败集，且 cand-only 失败 = 0
  （base-only 失败只允许出现在 §4 放宽探针启用后，且须逐项点名）；
- **新功能门**：本稿探针（§6）正例全过、反例全拒且诊断码/点位逐项对表；
- **诊断门**：每条新违例的 `--error-format=json` 输出含
  code/kind/message/hint/points，points 两点位行号与探针文件实测一致
  （沿 S4b smoke 口径）；
- **构建门**：workspace check rc=0，check_file_lines 不新增 OVER
  （沿 contract-attr 段口径：基线 34 处既有 OVER 不计新增）；
- 计数口径：语料项数以 `// expect:` 头与 test result 行双计，
  失败集以「文件名 + ErrorKind」为键对齐，不以行数计。

## 6. 探针规格（本分支 `probes/`，SPEC-ONLY，未接线）

探针文件为规格件：`// expect:` 头标注期望（沿既有语料惯例），
实现段接线时移入 `corpus/tests/` 并跑 §5 差分。本段不接线，
避免未实现语法污染现行 harness。

- R 组（契约）：R1 合法系定 / R2 按值参数违例 / R3 系于局部违例 /
  R4 投影层级（`a` vs `a.*`）/ R5 调用点逃逸 / R6 `@region()` 静态 /
  R7 无子句不收紧（旧语料同形）/ R8 多项取最短寿命；
- P 组（promote）：P1 内→外合法 / P2 禁类闭包违例 / P3 借用源违例 /
  P4 嵌套两级提升 / P5 promote 后源失效 / P6 普通域误用；
- G 组（放宽，待 P2）：G1 scope 内 spawn+join 合法（规格）/
  G2 句柄逃逸违例 / G3 块外 join 违例 / G4 chan 逃逸违例；
- X 组（组合占位）：X1 promote+freeze（待 P1）/ X2 契约借用经
  promote 后系定更新。

每探针文件头注：期望（pass / ErrorKind + 诊断码）、设计条目引用、
差分角色（cand-only 门 / 新功能门 / 待启用）。

## 7. 实现分段建议（供 muse 派活参考，本段不执行）

- P3-S1：`@region` 解析 + AST + S2 风格子句校验（违例 001/002/005）；
- P3-S2：定义点核验（003/006）+ 调用点系定与逃逸代入（004）；
- P3-S3：`region_promote` 检查面（101–104）+ codegen 深拷贝降级
  （复用 clone-out 的既有降级路径核查后定）；
- P3-S4：成文规则入头注 + 全矩阵差分（§5）+ JSON smoke；
- G 组放宽判定随 P2 scope 段启用，不在本段。

每段独立提交、独立差分（cand-only=0），沿 contract-attr 的
S1→S4 节奏与「定向门绿提交推送」口径。

## 8. 保留与未核项

- 深拷贝降级路径（P3-S3）未核 codegen 现状：clone_out 今天是用户手写
  构造新值，编译器生成深拷贝是否已有可复用降级（Vec/String 的拷贝
  构造）须实现段首核；若无，S3 须先补降级再接检查面（顺序可换，
  检查面规格不变）。
- 借用型返回的判定面（哪些返回型算「借用载体」）以 check_go 的
  borrow-carrying 谓词为同源假设，实现段须对 `&T`/`[]T`/借用字段
  结构体/Option<&T> 逐一核对后定表，本稿 R4 探针覆盖投影层级，
  载体枚举留实现段以探针增补。
- Gig 的 `region()` 静态项与 SLA 静态数据面（字符串字面量是否算
  静态借用）须对 SLA 现行字面量寿命核后定，R6 探针先按「字面量合法、
  局部 String 借用违例」规格化。
- 本稿不改代码；P1/P2 等本稿定稿（muse 58457）后再立。
