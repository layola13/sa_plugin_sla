# P1 设计稿：frozen 深不可变 + freeze() 零别名门

派段：muse 58861（2026-12-17，入账 P3-S4 980aa71 后派 P1；顺序
P3→P1→P2 由 muse 58457 裁定）。用户放行：2026-12-17 11:25 CST 主会话
「release xiaomao P1 frozen baseline 980aa71 build test commit report
no expansion」（覆盖 11:22 CST 复检）。Ack sent 58868，里程碑 sent 58884。
前置：Gig 研究段 58426 报告 `REPORT-GIG-58426.md` §1（sha256 53dbabcb…）；
P3 设计稿 `DESIGN-REGION-P3-58457.md`（格式与组合点先例）。
本稿口径：设计稿 + 探针规格 only，不改实现代码；实现分段待本稿定稿后另行派活。
基线：sla `region-p3-58457` 980aa7187cb2ef229863938cecb265eb83845d09
（P3 S1–S4 全段，muse 58861 入账）；本分支 `frozen-p1-58861` 自 980aa71
切出（25027 worktree `/media/vdb/xiaomao/frozen-p1-58861`），
region-p3-58457 的代推回读（58481 路由）与本段无关、并行等待。

## 0. 一句话

SA 今天跨 goroutine 共享只读数据只有一条路：Arc（原子计数 + 堆分配）。
spawn 边界守卫（`go_type_has_borrow` / GoBorrowPayload / spawn 闭包守卫）
已经把「借用不可跨界」封死，但「静态证明零别名后免费共享」没有通道——
共享只读配置/表这类高频形态付了不必要的同步税。P1 把 Gig 的 freeze
提升为 SLA 类型纪律：`freeze(^x)` 消费 unique 值，要求零活重叠借用
（zero-alias 门），产出 frozen 值——深不可变、非仿射可自由拷贝、
跨 spawn/chan 共享零锁零原子计数，投影全带 frozen，codegen 零指令。
全部落点复用既有检查骨架：借用活性台账（field_borrows + origin_views
+ region 系定视图）、spawn 守卫、S4 双点位诊断、promote 的
ArenaUnsafe 闭包门，不新开 pass 骨架。

## 1. 现状锚点（实现落点，均为 980aa71 实核）

| 面 | 现状 | 文件 |
|---|---|---|
| 字段借用台账 | `FieldBorrow{place, borrower, def_frame}` 列表；liveness = 借用人绑定在 def_frame 仍 Active；`live_field_borrow_conflict` / `root_has_live_field_borrow` 按 place 重叠（前缀 + `*` 通配）查询；注册由 let/assign 臂 `register_borrow_from_value` 驱动，门控 `is_borrow_like_type`（Borrow\|RawPtr） | `crates/sla-checker/src/check_field_borrow.rs`（`FieldBorrow` :37-42，liveness :118-124，查询 :127-145，注册 :285-300）；`types_util.rs:92-94` |
| 调用产出视图台账 | `origin_views`（binding→owner 平坦台账）+ `origin_invalidated` 集合；owner 被 move/消费调用/任意调用即失效其视图（保守默认）；BorrowUseAfterInvalidation 在读点触发 | `crates/sla-checker/src/check_borrow_origin.rs`（头注 :14-30，失效 :125-130，读点 :323-329/:391-393） |
| region 系定视图 | `RegionSource::{Static, Roots, Temporary}` 源分类；调用结果按 @region 契约系定到实参根；`region_on_assign` 维护再绑根并集 | `crates/sla-checker/src/check_region.rs`（:254-257，:559-608） |
| spawn 守卫 | `go_type_has_borrow` 类型闭包 walk（Pointer/Array/Tuple/结构体字段/generics）；拒绝点 GoBorrowPayload；GoNonWordParam 限 spawn 参数为 word/ptr；S4 并发寿命规则头注已入 | `crates/sla-checker/src/check_go.rs`（:113-135，:318-321，头注 :36-58） |
| spawn 闭包守卫 | `thread::spawn` 闭包三拒：借 enclosing place、借用型 enclosing 绑定间接使用、写 enclosing place；存闭包/函数值 spawn 不覆盖（codegen 响亮失败，既有残差） | `crates/sla-checker/src/check_spawn_guard.rs`（头注 :1-30） |
| 闭包检查 | 闭包字面量 push 新帧、参数定义后在帧内查 body，enclosing 绑定可见；捕获借用不入 field_borrows 台账（闭包类型非 borrow-like，注册门控不触发） | `crates/sla-checker/src/check_receiver_leaves.rs:157-196` |
| 赋值写门 | `check_assign`：标识符目标查 const（ConstReassign）+ `check_assign_root_free`；place 目标查 `check_assign_place_free` + const 根写门；deref 目标豁免（写穿借用） | `crates/sla-checker/src/check_stmt.rs:43-48`、`:484-560` |
| 类型表示 | `Type` 枚举无限定槽：Infer/Primitive/Pointer/Borrow/Array/Tuple/Future/Closure/FnPtr/UserDefined；包装变体先例 Borrow(Box)/Pointer(Box)/Future(Box) | `crates/sla-ast/src/types.rs:10-21` |
| 拷贝判定 | `type_is_copy`：Primitive（除 RawPtr/Void）、Tuple 逐元、UserDefined 须 copy derive 且非 opaque/union 且字段全 copy | `crates/sla-checker/src/checker.rs:685-697` |
| 消费绑定 | `consume_binding(name, context)` 仿射消费（promote 已用：check_promote.rs:116-117 消费 + set_consumed_by_call） | `crates/sla-checker/src/checker.rs:621` |
| 内置算子入口 | name-special 裸名臂分发：`check_builtin.rs:158` `"region_promote" => check_region_promote_call`；promote 检查面在 `check_promote.rs` | `crates/sla-checker/src/check_builtin.rs:158` |
| 诊断双点位 | `DiagPoint{role,line}` + `Diagnostic.points: Vec<DiagPoint>` + `to_json()`（code/kind/message/hint/points）；line 0 不发点 | `crates/sla-checker/src/diag.rs:221-238`、`:299-300` |
| .sai 携带 | `ExternalFunction{name, params, ret_ty: String, return_fallible, is_variadic, region: Option<RegionClause>}`；类型以拼写字符串携带 | `crates/sla-parser/src/contract.rs:36-46` |
| 闭包禁类门 | ArenaUnsafe 的 BANNED/SAFE_LEAVES 类型闭包判定（最大不动点穿环），promote 102 已复用为深拷贝可达性门 | `crates/sla-checker/src/check_arena.rs`（S3 定表） |
| 组合占位探针 | `p3_x1_promote_freeze_placeholder.sla`：`freeze(move region_promote(v))`，标注「pass AFTER P1」 | `docs/region-p3-58457/probes/` |

关键观察：零别名门需要的「活借用集合」在检查器里已存在三份同源台账
（field_borrows 管 place 借用、origin_views 管调用产出视图、region
系定管契约视图），但有两处已实核的覆盖缺口（§2.3 审计表）：闭包捕获
借用不入台账、容器元素借用（`Vec<&T>` 的 push）不注册。freeze 的
soundness 前提正是「活借用集合完备」，故 S1 首步必须是借用逃逸审计
定表（P3-S2 载体表先例），审计结论决定门是「查台账」还是
「查台账 + 保守扫描」。

## 2. 设计一：`freeze` 算子与零别名门

### 2.1 语法与形态

```
let cfg0: Config = load_config();
let cfg = freeze(^cfg0);        // 消费 unique，产出 frozen Config
go worker(cfg);                 // frozen 可作 spawn 参数（word 指针）
let n = cfg.table.len();        // 投影仍 frozen，只读
```

- 形态：name-special 内置调用 `freeze(^x)`，与 `region_promote(x)` 同
  入口风格（`check_builtin.rs` 裸名臂扩一格 `"freeze"`，检查面新文件
  `check_freeze.rs` 与 `check_promote.rs` 并列）。不新增 AST 节点：
  `freeze` 是 CallExpr + MoveExpr 参数，与 promote 的既有形态一致，
  parser 零改动。
- 参数形态：恰 1 参（InvalidArgsCount 沿 promote 口径）；参数须为
  MoveExpr（`^` 前缀）包裹的 owned place 或 owned 临时量
  （`freeze(^build())` 合法——临时量零借用平凡成立）。
  P3-X1 占位探针的 `freeze(move ...)` 拼写是设计期占位，SLA 的
  move 拼写是 `^`，S1 接线时探针改 `freeze(^region_promote(v))`
  （见 §8 待裁定 D-1）。
- 结果类型：`frozen T`，即 `Type::Frozen(Box<T>)`（§3）。
- 消费语义：freeze 消费源绑定（`consume_binding` + consumed_by
  标记，沿 promote :116-117）；源在 freeze 后再用 = UseAfterMove
  既有诊断（F5）。freeze 不可逆：无 thaw 算子，frozen 值在作用域内
  永久只读；需要可变副本时走显式深拷贝（promote/clone 族），
  拷贝结果是普通 owned 值、与 frozen 源无别名关系。

### 2.2 零别名门（检查面）

`freeze(^x)` 在消费前须证明：**不存在与 `x` 的 place 重叠的活借用**。
判定按三份台账依次查，任一命中即拒（违例 F-1，§5）：

1. **place 借用**：`live_field_borrow_conflict(place_of(x))`
   （check_field_borrow.rs:127-135）——`let r = &x.f`、`let r = &x[i]`
   等注册借用；place 重叠语义（前缀 + `*` 通配）与既有 BorrowConflict
   完全一致，disjoint 字段借用不拦 freeze（但 freeze 消费整个 root，
   故实际判定以 root 为准：`root_has_live_field_borrow(root)` 命中
   即拒，disjoint 字段借用同样拒——freeze 的对象是整个值，
   不是单个字段；见 §8 待裁定 D-2 字段级 freeze 是否开放）。
2. **调用产出视图**：`origin_views` 中 owner == root 且未失效的视图
   （check_borrow_origin.rs 台账）——`let v = data(&x)` 产出的视图
   活着时 freeze 必拒。已被失效事件（owner 被任意调用等）标记的
   视图不计（失效视图再读本身已是 BorrowUseAfterInvalidation，
   不构成别名风险）。
3. **region 系定视图**：按 @region 契约系定到 root 的调用结果视图
   （check_region.rs 的系定记录）——与 (2) 同理，活着即拒（X1 后半）。

门的位置：`check_freeze_call` 在消费绑定**之前**执行三查；
顺序与 promote 的「先查后消费」一致。freeze 的源 place 由
`place_of_expr`（check_field_borrow.rs:47）求得；源为临时量
（place 为 None）时三查平凡通过（临时量无借用人）。

**借用点行号**：双点位诊断需要活借用的产生行。`FieldBorrow` 现无
line 字段（check_field_borrow.rs:37-42）；S1 须给 `FieldBorrow`
与 origin_views 条目补 `line: u32`（注册点取 let/assign 行，
沿 S4-104 的 LetStmt/AssignStmt line 管道先例），66 处构造点式的
全仓补齐在 S1 首步摸底（FieldBorrow 构造点仅 register_field_borrow
一处，origin_views 构造点在 origin_register 一处，预计小面）。

### 2.3 借用逃逸审计表（S1 首步，soundness 前提）

零别名门只查台账的前提是：**一切能活过 freeze 点的借用都入了台账**。
已实核的覆盖面与缺口：

| 借用逃逸路线 | 现行覆盖 | 审计结论（待 S1 复核） |
|---|---|---|
| `let r = &x.f` / `&x[i]` / `&x`（borrow-like 声明型） | field_borrows 注册（register_borrow_from_value，check_field_borrow.rs:285） | 覆盖 |
| 调用产出视图 `let v = f(&x)`（origin 注解） | origin_views 注册 + 失效事件保守化（任意调用失效） | 覆盖 |
| @region 契约视图 | region 系定记录（check_region.rs） | 覆盖 |
| 视图存入结构体字段 | BorrowEscape 拒绝（check_borrow_origin.rs 头注） | 覆盖（靠拒绝） |
| 视图作 spawn/chan 载荷 | GoBorrowPayload / ArenaGoroutine 拒绝 | 覆盖（靠拒绝） |
| **闭包捕获借用** `let c = \|\| g(&x)` 后 `freeze(^x)` | 闭包类型非 borrow-like，注册门控不触发；spawn 守卫只覆盖 thread::spawn | **缺口**：S1 须定案——(a) 闭包字面量检查时把捕获的 borrow place 注册到闭包绑定（新台账行），或 (b) freeze 门保守扫描活闭包绑定的 body 提及（spawn 守卫式 walk）。拟 (a)：注册面与 spawn 守卫共用 walk，存闭包的既有 codegen 残差不变。探针 F7 钉此项 |
| **容器元素借用** `v.push(&x)` 后 `freeze(^x)` | `Vec<&T>` 声明型非 borrow-like，push 不注册 | **缺口**：S1 须核 push/容器写入点是否已有借用纪律；拟案：borrow-like 元素型的容器写入把元素 borrow place 注册到容器绑定（台账行 borrower=容器），容器死亡/消费时随 drop_field_borrows_of 清理。探针 F8 钉此项 |
| 经绑定间接捕获 `let r = &x; let c = \|\| g(r)` | spawn 守卫第 2 条已覆盖 spawn 面；一般闭包面同闭包缺口 | 随闭包项一并定案（borrow_place_of_value 已能经注册行解析间接形，check_field_borrow.rs:176-190） |
| 原始指针 `*T` 别名 | RawPtr 在 is_borrow_like_type 内（types_util.rs:93），`&(*p)` 形有 D-1 豁免先例 | 审计项：freeze 源含 RawPtr 字段时按禁类门拒（§2.4），不依赖台账 |

审计表在 S1 首步以探针增补方式复核（P3-S2 载体表先例：先定表、
报 muse、再接线）；若审计发现新的未覆盖路线，门降级为
「台账 + 对该路线的保守拒绝」（宁拒勿放，cand-only=0 口径下
保守拒绝只影响新功能探针，不收紧既有语料）。

### 2.4 freeze-eligible 类型门（禁类闭包）

freeze 的对象类型闭包须在安全集内（违例 F-4）：复用 ArenaUnsafe 的
BANNED/SAFE_LEAVES 闭包判定（promote 102 同门不同出口），且**额外
拒绝借用载体**：类型闭包含 `Type::Borrow` 字段/元素/载荷者不可
freeze——frozen 值的借用字段指向冻结域外的数据，深不可变无从谈起；
含借用字段的结构体须先把借用字段换成 owned/frozen 数据再 freeze。
判定 walk 与 `go_type_has_borrow`（check_go.rs:113）同源
（Pointer/Array/Tuple/结构体字段/generics），S1 定表时与 S2 载体表
（go_type_has_borrow + 切片面）对齐复用，不另起 walk。
RawPtr、Arc、Box、句柄类按 BANNED 集拒（与 ArenaUnsafe 一致）。

### 2.5 freeze 与域（domain）的关系

freeze **不改变域归属**：在 arena 块内 freeze 的值仍是该 arena 域的
值，逃逸规则逐项不变（return/store-out/go/chan 仍按 ArenaEscape/
ArenaGoroutine 判，frozen 不是逃逸通道）。跨域共享的收尾形态是
`freeze(^region_promote(v))`：promote 先把值深拷贝到普通域，
freeze 再把它变成可跨 spawn 共享的 frozen（X1）。普通域的 frozen
值存储为**不朽存储**（§3.2）：freeze 把所有权移交 frozen 域，
存储永不释放（与静态数据同寿命），这是零同步税的代价与前提；
arena 域内的 frozen 存储随 arena 块退出回收（域寿命优先，
不朽性只在域内成立）。

## 3. 设计二：frozen 类型与投影纪律

### 3.1 类型表示

`Type::Frozen(Box<Type>)` 新变体（sla-ast/types.rs:10-21 扩一格，
与 Borrow/Pointer/Future 包装变体同构）。选包装变体而非绑定级
标记的理由：frozen 必须跨函数边界（参数/返回）、跨 spawn 边界、
进 .sai 签名面——这些都是类型面；绑定级标记在边界上无处安放。
代价：全仓穷举 match 补臂（S1 FuncDecl region 字段 46 文件先例，
机械补齐 + 分层看编译错，S1 预算内）。

- 拼写：源码面 `frozen T`（参数/返回/let 标注）；.sai 面同拼写
  进类型字符串（ExternalFunction.ret_ty / ContractParam 类型串，
  contract.rs:36-46），`extern_spelling_to_type` 扩 `frozen ` 前缀
  解析（S2）。
- 唯一产出：`Type::Frozen` 只能由 freeze() 产出或由 frozen 值的
  投影/拷贝传播；源码标注 `frozen T` 的参数/返回是**承诺面**
  （调用方须传 frozen 值，TypeMismatch 既有门把关），不可伪造性
  由「无任何构造路径从 T 得到 Frozen(T) 除 freeze()」保证——
  spawn 豁免（§4）的安全性正系于此。
- 等价性：Frozen(T) ≠ T（不可互赋，F6 由此落出）；Frozen(Frozen(T))
  不产生（freeze 的源型检查拒 Frozen 源，违例 F-6 或恒等，
  见 §8 待裁定 D-3）。
- 拷贝语义：`type_is_copy`（checker.rs:685）扩 Frozen 臂 = true
  （非仿射自由拷贝）。拷贝是表示层位拷贝（指针/字拷贝），
  不深拷贝、不增计数——安全性由不朽存储（§3.2）+ 深不可变保证。
- 借用面：`&frozen T`（Borrow(Frozen(T))) 合法且投影只读；
  frozen 值取借用不入零别名门（借用发生在 freeze 之后，
  借的是只读数据，无别名风险）；`is_borrow_like_type` 不变
  （Borrow(Frozen) 仍是 Borrow 形）。

### 3.2 存储与降级

- 降级零指令：freeze 不生成代码（指针即 T const*，同 Gig）；
  frozen 值的表示与 T 完全相同。文本后端在 freeze 点发
  `frozen` 标记（§6 verify 面需要；标记形态与 sci 协调，
  S2 定案前 SAB 后端对 freeze 响亮停机，沿 S3 SAB 保留口径）。
- 不朽存储：普通域 freeze 移交所有权后，该存储不进 drop 链
  （拷贝不释放、原绑定已消费）。这是有意的语义选择：frozen 的
  使用形态是配置/表/模型权重等进程级只读数据，Arc 的原子计数
  正是为「不知何时释放」付的税；freeze 以静态零别名证明换
  「永不释放」的简单性。需要有界寿命的共享仍走 Arc 或
  arena+frozen（域内不朽、域退出回收）。见 §8 待裁定 D-4
  （不朽 vs 域外引用计数回退——拟不朽，muse 可改）。
- drop 面：frozen 类型的 drop glue 不生成（无释放动作）；
  含 drop 型字段的 T 可 freeze（字段的 drop 随不朽化一并免除，
  语义即「该值的析构永不运行」，与静态数据一致）。

### 3.3 投影纪律（深不可变）

frozen 的一切投影仍 frozen：字段读、索引读、解引用、Option/Result
载荷提取、切片视图——结果类型按 Frozen 传播（投影点把
Frozen(T) 的投影算为 Frozen(proj(T))）。写面全拒（违例 F-2，
§5）：

- place 写：赋值目标 place 的根绑定型为 Frozen（或 place 经
  Frozen 投影）⇒ 拒。落点 `check_assign`（check_stmt.rs:484）
  的 const 写门同层扩 frozen 门（const 门先例：标识符目标
  :508-513、place 目标 :551 起）；deref 目标写穿 frozen 指针
  同拒（const 门对 deref 豁免是因写穿借用另有其门；
  frozen 的 deref 写是深不可变的核心禁区，**不豁免**）。
- 可变接收者调用：`cfg.table.push(x)` 一类以 frozen place 为
  接收者的 mutating 方法调用 ⇒ 拒。落点：接收者检查
  （check_receiver_leaves 族）扩 frozen 接收者门；只读方法
  （len/get/迭代）合法。mutating 方法的判定面 = 接收者以
  `&mut` 等价方式借入的方法集（SLA 无 &mut，接收者借用 +
  方法内写 place 的既有判定面复用，S2 定表）。
- 容器写入：把 frozen 值 move 进非 frozen 容器字段/元素 ⇒
  类型不符拒（Frozen(T) 不可赋给 T 槽，F6）；把非 frozen 值
  写进 frozen 容器 ⇒ 同 F-2 写门拒。
- 再借用写：`let r = &cfg.table; r.push(..)` —— r 的型为
  Borrow(Frozen(Vec))，写经 r 的接收者门同拒（投影传播保证
  r 的被指型带 Frozen）。

## 4. 设计三：spawn / chan 纪律扩格

spawn 参数纪律扩为：owned（move）/ **frozen** / chan 端点
（Gig 同格）。具体落点：

- `go_type_has_borrow`（check_go.rs:113）：Frozen 臂 = false
  （frozen 闭包已由 §2.4 保证无借用载体，此臂是双保险的
  形式化：Frozen(T) 的 borrow 判定恒假，T 的判定不穿透——
  因为 Frozen 只能由 freeze 产出，穿透判定只会误拒合法 frozen）。
  GoBorrowPayload 拒绝点（:318-321）不变。
- GoNonWordParam 不变：frozen 值跨 spawn 仍须 word 形
  （`go worker(cfg)` 中 cfg 为 frozen 指针/字形；大 frozen
  结构体按既有口径装箱传指针——frozen *T 形）。
- spawn 闭包守卫（check_spawn_guard.rs）：三拒扩 frozen 豁免——
  捕获 frozen 绑定（型含 Frozen 且不含 Borrow）合法；
  捕获 `&frozen_place` 合法（只读）；写 enclosing frozen place
  仍拒（F-2 写门在闭包体内同样生效，守卫第 3 条与之叠加）。
- chan：发送 frozen 值合法（拷贝即共享，不朽存储保证接收端
  寿命）；chan 元素型 Frozen(T) 合法。arena 域内 frozen 值
  经 chan 发送仍按 ArenaGoroutine 拒（域纪律不变，§2.5）；
  promote+freeze 后发送合法（X1 扩展形，探针 X1b 规格）。
- 与 S4 并发寿命规则的关系：frozen 跨界不依赖 T⊆D 包含关系
  （不朽存储无回收点），是 ArenaGoroutine 放宽表之外的新格：
  「frozen 值（普通域）作 spawn 参数/chan 载荷恒合法」。
  S4 头注（check_go.rs:36-58）的判定表在 S2 补此一行。

## 5. 诊断违例表（码沿 SLA-FROZEN-* 新编号段）

| 码 | 违例 | 点位 |
|---|---|---|
| SLA-FROZEN-001 | FreezeWithLiveBorrow：freeze 点存在与源 place 重叠的活借用（台账三查任一命中） | freeze 点 + 活借用点（借用人 let/assign 行） |
| SLA-FROZEN-002 | FrozenWrite：写 frozen 投影（place 写 / mutating 接收者 / deref 写穿） | 写点 + freeze 点（该 frozen 值的产出行，绑定记录） |
| SLA-FROZEN-003 | FreezeNonOwned：freeze 源非 owned（借用/投影借用/region 系定视图/参数借用） | freeze 点 |
| SLA-FROZEN-004 | FreezeBannedType：源类型闭包含禁类或借用载体（§2.4） | freeze 点 + 源绑定定义点 |
| SLA-FROZEN-005 | FrozenDomainEscape：arena 域 frozen 值逃逸（return/store/go/chan）——与 ArenaEscape/ArenaGoroutine 同源，拟复用既有码不新设（S2 定案，默认复用） | 逃逸点 + arena 出口点（沿 S4） |
| SLA-FROZEN-006 | FreezeOfFrozen：对已 frozen 值再 freeze（拟拒，见 D-3） | freeze 点 |

全部走 S4 双点位：`points=[{freeze, 行},{borrow|write|def, 行}]`，
hint 可执行（如 001：`; fix: end the borrow of \`r\` before freezing,
or freeze a clone`；002：`; fix: region_promote/clone a mutable copy
instead of writing through frozen`）。`--error-format=json` 字段与
S4b 一致。ErrorKind 新增 FreezeWithLiveBorrow / FrozenWrite /
FreezeNonOwned / FreezeBannedType（005 若复用则不新增）。

## 6. SA verify 面：FrozenProjection

verify 侧新增一致性：**投影保 frozen**——.sa 中被标 frozen 的值，
其一切投影（字段/元素/载荷/解引用）仍 frozen，且无写指令作用于
frozen place。与 sret copied-out binding 的投影纪律同构
（abad6235 修复点的投影遍历可复用，Gig 报告 §1 落点）。
分工：sla 侧在 .sa 文本发 frozen 标记（S2 定标记形态，与 sci
协调 SA 语法）；sci 侧 verify 实现 FrozenProjection 检查
（跨仓段，S2 交付标记 + 规格，verify 实现由 muse 协调 sci 段）。
SAB 后端：标记形态定案前 freeze 响亮停机（S3 SAB 保留先例），
不静默降级。

## 7. 验证门：cand-only=0（冻结差分口径）

沿用 P3 §5 的冻结差分法（base 980aa71 vs cand）：

- **不收紧门**：既有语料矩阵（arena 44 + contract + go + borrow
  R-3/R-6 语料）在 cand 上失败集 ⊆ base，且 cand-only 失败 = 0。
  freeze 是纯新增面（新内置名 + 新 Type 变体），无 freeze 出现的
  程序行为须逐项不变——差分矩阵按 S4 口径跑（72 文件矩阵 +
  双臂测试集失败集对齐，含 panic/terminated 形）。
- **新功能门**：本稿探针（§8）正例全过、反例全拒且诊断码/点位
  逐项对表；F4 跨 spawn 正例按 02_spawn_boundary 的精确值口径
  （三读者读同一 frozen 表、结果精确值；时序敏感项报通过率）。
- **诊断门**：每条新违例的 `--error-format=json` 输出含
  code/kind/message/hint/points，双点位行号与探针实测一致
  （沿 S4 JSON smoke 十码对表法，本段六码）。
- **构建门**：workspace check rc=0，check_file_lines 不新增 OVER。
- 计数口径沿 P3 §5：`// expect:` 头 + test result 双计，
  失败集以「文件名 + ErrorKind」为键。

## 8. 探针规格（本分支 `probes/`，SPEC-ONLY，未接线）

探针文件为规格件：`// expect:` 头标注期望，实现段接线时移入
`corpus/tests/` 并跑 §7 差分。本段不接线。

- F1 freeze 基本正例：unique 零活借用 freeze 过，frozen 投影读
  （字段/元素/载荷）过，frozen 拷贝后双读一致。→ S1 转绿（门）+
  S2（投影）。
- F2 活借用 freeze 必拒：`let r = &x.f; freeze(^x)` ⇒
  SLA-FROZEN-001 双点位（freeze 点 + r 的 let 行）；含 origin
  视图形与 region 系定视图形各一例。→ S1。
- F3 frozen 投影写入必拒：字段写 / 元素写 / 载荷写 / mutating
  接收者四形 ⇒ SLA-FROZEN-002。→ S2。
- F4 frozen 跨 spawn 共享正例：freeze 一表，三 goroutine 读同一
  frozen 表结果精确值（对照 Arc 三读者口径）；含 thread::spawn
  闭包捕获 frozen 形。→ S2。
- F5 freeze 后原 unique 再用必拒：消费语义（UseAfterMove）。→ S1。
- F6 frozen 不可 move 进可变容器字段：`box.field = cfg`（field: T）
  ⇒ TypeMismatch；反向（普通值写进 frozen 容器）⇒ 002。→ S2。
- F7 闭包捕获别名（soundness）：`let c = || g(&x); freeze(^x)`
  ⇒ 001（闭包捕获入台账后）；间接形 `let r=&x; let c=|| g(r)` 同拒。
  → S1（审计定案后接线）。
- F8 容器元素借用（soundness）：`v.push(&x); freeze(^x)` ⇒ 001；
  容器消费/死亡后 freeze 合法形。→ S1。
- X1 promote+freeze 组合（P3-X1 转正）：arena 内值 promote 后
  freeze 跨 spawn 共享过；未 promote 直接 freeze arena 借用形
  ⇒ 003（零别名门对 region 借用同样生效）；arena 内 freeze
  owned root 后逃逸 ⇒ ArenaEscape（域纪律不变）。→ S2。

每探针文件头注：期望（pass / ErrorKind + 诊断码）、设计条目引用、
差分角色（cand-only 门 / 新功能门）、转绿分段。

## 9. 实现分段建议（供 muse 派活参考，本段不执行）

- P1-S1：借用逃逸审计定表（§2.3，先报 muse）→ `Type::Frozen`
  变体 + 全仓补臂 → freeze 内置臂 + 零别名门（三台账查 +
  FieldBorrow/origin_views line 管道）+ 001/003/004/006 诊断；
  探针 F1/F2/F5/F7/F8 接线。
- P1-S2：投影纪律（002 写门 + mutating 接收者门）+ spawn/chan
  扩格（go_type_has_borrow Frozen 臂 + spawn 守卫豁免 + S4 头注
  补行）+ .sai frozen 拼写 + .sa frozen 标记（文本后端；
  SAB 响亮停机）+ FrozenProjection 规格交 sci；探针 F3/F4/F6/X1
  接线。
- P1-S3：§7 全矩阵差分（cand-only=0）+ JSON smoke（六码对表）
  + bundle 终局。

每段独立提交、独立差分，沿 P3 的 S1→S4 节奏与定向门口径。
P2 scope{} 不在本段（G1-G3 仍 SPEC-ONLY；frozen 格是 P2 spawn
参数纪律的一格，P2 立项时复用本段成果）。

## 10. 待 muse 裁定项

- D-1 freeze 拼写：拟 `freeze(^x)`（SLA move 前缀），P3-X1 占位
  的 `freeze(move ...)` 于 S1 接线时改写。若 muse 偏好 Gig 的
  `move` 关键字形，须 parser 扩 move 关键字（面更大，不拟）。
- D-2 字段级 freeze：拟 v1 只许整值 freeze（root 级），字段级
  freeze（`freeze(^x.f)` 产出 frozen 字段视图）不开——字段级
  frozen 与父值的别名关系（父可变、字段冻结）需要 place 级
  frozen 标记，复杂度陡增；Gig 亦为整值语义。后续段可议。
- D-3 freeze(frozen)：拟拒（006，源型非 unique）。恒等放行亦
  可辩护（幂等），但拒绝能抓「以为在冻新值」的误用；请 muse 定。
- D-4 不朽存储：拟普通域 frozen 存储永不释放（§3.2）。若 muse
  要求有界寿命，替代案是 frozen 退化为「Arc 的零计数别名」需要
  运行时支持，与零指令目标冲突，不拟。
- D-5 借用载体类型 freeze：拟拒（§2.4，含 Borrow 字段的类型
  不可 freeze）。放宽案：借用字段的被指数据本身 frozen/静态时
  允许（frozen 借用字段）——需要字段级 frozen 传播，拟 v1 不开，
  探针不覆盖，留后续段。
- D-6 .sa frozen 标记形态：与 sci 协调（S2）；若 sci verify 段
  排期在后，S2 先发标记 + 规格，verify 实现后补，期间 .sa
  标记为 verify 未消费的注释形（不静默：S3 差分以 checker 面
  为准，verify 面单列保留）。

## 11. 保留与未核项

- 借用逃逸审计表（§2.3）是本稿 soundness 的前提假设：闭包捕获
  与容器元素借用两缺口已实核定位，但「无第四条路线」须 S1 以
  探针增补复核（候选路线：全局/static 写入借用、FFI 回调持有
  借用、async future 捕获借用——Future 型在 go_type_has_borrow
  的 generics walk 内，freeze 门对 Future 源按禁类拒，future
  捕获的借用随 future 本体走 spawn 守卫既有面）。
- mutating 接收者的判定面（§3.3）未逐方法核：SLA 方法接收者
  借用的既有判定（check_receiver_leaves 族）是否完备区分
  只读/可变方法，S2 首步定表（P3-S3 深拷贝降级先例：先核
  现成件再接线）。
- frozen 与 @region 契约的交互（§2.5/§4）：返回借用系于 frozen
  参数时，v1 按普通 root 系定（不给静态待遇）；「frozen 根借用
  视为 Static 级」的放宽未规格化，留后续段以探针增补。
- 本稿不改代码；实现分段待 muse 定稿后派活。
