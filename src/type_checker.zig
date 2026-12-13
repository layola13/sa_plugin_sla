const std = @import("std");
const sio = @import("sio");
const ast = @import("ast.zig");
const lowering_rules = @import("lowering_rules.zig");
const control_flow_rules = @import("control_flow_rules.zig");
const contract_parser = @import("contract_parser.zig");
const sublanguage_shader = @import("sublanguage_shader.zig");
const check_hooks = @import("check_hooks.zig");
const lexer = @import("lexer.zig");

pub const TypeError = error{
    UndefinedVariable,
    Redeclaration,
    TypeMismatch,
    UnsignedZeroComparison,
    UseAfterMove,
    UseBeforeInit,
    InvalidBorrow,
    DereferenceNonPointer,
    FieldNotFound,
    NotAStruct,
    InvalidArgsCount,
    AmbiguousCall,
    CompileError,
    FallibleResultDiscarded,
    FalliblePayloadUnsupported,
    FallibleSugarParam,
    BorrowAnnotationInvalid,
    BorrowOriginNotABinding,
    BorrowEscape,
    BorrowUseAfterInvalidation,
    BorrowOriginMerge,
    OutOfMemory,
};

pub const ValueState = control_flow_rules.ValueState;

pub const ImportedMacro = struct {
    arity: usize,
    leading_outputs: usize,
    import_path: ?[]const u8 = null,
    borrowed_arg_mask: u64 = 0,
    address_slot_arg_mask: u64 = 0,
    assigned_output_mask: u64 = 0,
    direct_callees: []const []const u8 = &.{},
};

const MacroConsumptionKey = struct {
    macro_decl: *const ast.MacroDecl,
    param_index: usize,
};

pub const Symbol = struct {
    name: []const u8,
    ty: *ast.Type,
    is_const: bool,
    state: ValueState,
    borrow_source: ?[]const u8 = null,
    // REG-BR-6: when this binding was consumed by being passed as a plain
    // by-value call argument, the name of that first consuming call, so a
    // later use can be diagnosed at the language level (naming the variable,
    // the first consuming call, and the explicit-copy fix) instead of leaking
    // the SA referee's UseAfterMove 1009.
    consumed_by_call: ?[]const u8 = null,
    // DEF-deep-copy: when this binding was consumed by being filled into
    // a struct literal field of a deep (handle-owning) type, a
    // preformatted description of that field (struct, field name, type),
    // so a later use is diagnosed at the language level naming the
    // literal fill instead of leaking the backends' divergent behavior
    // (SA-text silent aliasing vs SAB's UseAfterMove 1009 trap).
    consumed_by_literal: ?[]const u8 = null,
    // 50156 e05: this binding was consumed as a match scrutinee
    // whose owning payload a case binding extracted. The state
    // stays .consumed so later reads are UseAfterMove, but payload
    // extraction leaves the scrutinee shell register live, so
    // cleanup collection must still retire it (baseline cleanup
    // released the shell at scope exit; excluding it leaks the
    // register, trap 1012).
    match_shell_cleanup: bool = false,
    // F2-A arena batch (C1): ownership-domain label of this binding.
    // 0 is the ordinary heap domain; a nonzero id names the arena block
    // (or @arena function body) the binding was declared in. The label
    // is a static property of the binding's declaration site and rides
    // on every place rooted at the binding (design section 3: the
    // label lives at place-key level, beside the drop taint).
    arena_domain: u32 = 0,
    // SEG1 (cxxxvii): stable identity for place-move tracking. A Symbol
    // value moves when its enclosing scope's symbol map grows, so a raw
    // `*Symbol` in a recorded move can dangle; the uid travels with the
    // value and keeps shadowed bindings distinct.
    uid: u64 = 0,
    // F2+F10 (X_checker_unified): the initializer node this binding
    // was declared with (let/const value), or null for parameters and
    // other bindings. The struct-literal expected-type unification
    // uses it to find the array literal / Vec::new() call whose
    // recorded layout type must be re-pinned to the field's declared
    // element type.
    init_node: ?*const ast.Node = null,
    // F2+F10 (X_checker_unified): the field type this binding's
    // element type was already unified to by an earlier
    // struct-literal store, or null. A binding stored into two
    // fields with different-width element types is ambiguous
    // (last-writer-wins would silently miscompile one store), so a
    // second, conflicting unification is a loud TypeMismatch.
    expected_unified_ty: ?*ast.Type = null,
    // True when this binding's storage outlives the current function
    // frame: a borrow or pointer parameter (the pointee belongs to the
    // caller). Only such roots (and globals) may be borrowed out of a
    // function through its return value; see checkReturnedBorrowEscape.
    storage_external: bool = false,
    // DEF-VECNEW-EMPTY-REOPEN (Muse DM 31363): true when this binding
    // was passed as a named Vec<infer> to a &Vec<T> borrow parameter
    // while its element type was still .infer. The borrow callee may
    // have written at the concrete stride; a later read of this
    // binding while it is STILL .infer would use the default stride
    // and misread. The rejection moved from the borrow call site to
    // the read site (index_expr): only a read while still .infer
    // rejects. If the binding is concretized between the borrow and
    // the read (annotation, push/append with a literal, or any form
    // the checker already recognizes), the read is safe and passes.
    borrowed_as_infer_vec: bool = false,
};

pub const InjectedScopeBinding = struct {
    name: []const u8,
    ty: *ast.Type,
    is_const: bool = false,
};

pub const Options = struct {
    injected_scope_bindings: []const InjectedScopeBinding = &.{},
    using_modules: []const []const u8 = &.{},
};

pub const Scope = struct {
    allocator: std.mem.Allocator,
    parent: ?*Scope,
    // Insertion-ordered on purpose: cleanup lists (block exit, return,
    // break/continue, try, await, macro-try, phi) are built by iterating
    // this map, and both backends emit releases in list order, so the
    // iteration order is observable in emitted bytes. Insertion order is
    // declaration order; a plain hash map would leak hash layout into
    // the output (FB-020).
    symbols: std.StringArrayHashMapUnmanaged(Symbol),
    using_modules: std.array_list.Managed([]const u8),

    pub fn init(allocator: std.mem.Allocator, parent: ?*Scope) !*Scope {
        const self = try allocator.create(Scope);
        self.* = .{
            .allocator = allocator,
            .parent = parent,
            .symbols = .empty,
            .using_modules = std.array_list.Managed([]const u8).init(allocator),
        };
        return self;
    }

    pub fn deinit(self: *Scope) void {
        self.using_modules.deinit();
        self.symbols.deinit(self.allocator);
        self.allocator.destroy(self);
    }

    pub fn define(self: *Scope, name: []const u8, ty: *ast.Type, is_const: bool) !void {
        try self.defineWithState(name, ty, is_const, .active);
    }

    pub fn defineWithState(self: *Scope, name: []const u8, ty: *ast.Type, is_const: bool, state: ValueState) !void {
        if (self.symbols.contains(name)) return TypeError.Redeclaration;
        try self.symbols.put(self.allocator, name, .{
            .name = name,
            .ty = ty,
            .is_const = is_const,
            .state = state,
            .borrow_source = null,
        });
    }

    pub fn lookup(self: *Scope, name: []const u8) ?*Symbol {
        var curr: ?*Scope = self;
        while (curr) |s| {
            if (s.symbols.getPtr(name)) |sym| {
                return sym;
            }
            curr = s.parent;
        }
        return null;
    }

    pub fn lookupLocal(self: *Scope, name: []const u8) ?*Symbol {
        return self.symbols.getPtr(name);
    }
};

/// Extern variadic batch: the result type of a `va_next_*` builtin, or
/// null when the name is not one. The readable set is exactly the C
/// promoted scalar set (the VaArgSafe analogue).
fn vaNextReadType(name: []const u8) ?ast.Type {
    const prim: ast.Primitive = if (std.mem.eql(u8, name, "va_next_i32"))
        .i32
    else if (std.mem.eql(u8, name, "va_next_i64"))
        .i64
    else if (std.mem.eql(u8, name, "va_next_u32"))
        .u32
    else if (std.mem.eql(u8, name, "va_next_u64"))
        .u64
    else if (std.mem.eql(u8, name, "va_next_f64"))
        .f64
    else if (std.mem.eql(u8, name, "va_next_ptr"))
        .raw_ptr
    else
        return null;
    return .{ .primitive = prim };
}

fn bindingIsLocalToLoop(scope: *Scope, loop_scope: *Scope, name: []const u8) bool {
    var curr: ?*Scope = scope;
    while (curr) |frame| : (curr = frame.parent) {
        if (frame.lookupLocal(name) != null) return true;
        if (frame == loop_scope) return false;
    }
    return false;
}

/// Goroutine syntax batch (channels): intrinsic channel operations
/// the checker validates and syntax_lowering.zig rewrites onto the
/// sa_std task channel externs.
pub const ChanCallKind = enum { new, send, recv, close, destroy, len, cap };
pub const ChanCallInfo = struct {
    kind: ChanCallKind,
    payload_ty: *ast.Type,
    // Proven by the text checker for this specific send, not inferred
    // from a source name or an internal temporary naming convention.
    text_transferred_argument: ?*const ast.Node = null,
};

pub const TypeChecker = struct {
    pub const FunctionSignature = struct {
        params: []const ast.Param,
        ret_ty: *ast.Type,
        is_async: bool = false,
        is_variadic: bool = false,
        /// A_min (fallible `T!` batch): see ast.FuncDecl.
        ret_fallible_sugar: bool = false,
        /// E_res (borrow-return batch): see ast.FuncDecl.
        ret_borrow_origin: ?[]const u8 = null,
    };

    pub const FunctionAliasMetadata = struct {
        alias: []const u8,
        target: []const u8,
        namespace: ?[]const u8 = null,
        module_path: ?[]const u8 = null,
    };

    // DEF deep-drop batch: how an assignment's old value must be dropped
    // before the new value is stored (decided from checker flow state and
    // the place-taint pass below). Absent = no drop (old value moved out
    // or not owned).
    pub const AssignDropMode = enum { shallow, deep };

    // DEF deep-drop batch: shared immutable plans for the two trivial
    // cases (addresses are stable for the whole compile).
    const drop_plan_none_singleton: lowering_rules.DropPlan = .none;
    const drop_plan_buffer_singleton: lowering_rules.DropPlan = .buffer;
    const drop_plan_buffer_growvec_singleton: lowering_rules.DropPlan = .buffer_growvec;

    allocator: std.mem.Allocator,
    structs: std.StringHashMap(*ast.StructDecl),
    type_aliases: std.StringHashMap(*ast.TypeAliasDecl),
    alias_struct_cache: std.StringHashMap(*ast.StructDecl),
    enums: std.StringHashMap(*ast.EnumDecl),
    traits: std.StringHashMap(*ast.TraitDecl),
    trait_impls: std.StringHashMap(void),
    extern_funcs: std.StringHashMap(contract_parser.ExternalFunction),
    layout_defines: std.StringHashMap(contract_parser.LayoutDefine),
    scope_pool: std.array_list.Managed(*Scope),

    // Maps a return/block exit node to the variables that need to be dropped
    cleanups: std.AutoHashMap(*const ast.Node, std.array_list.Managed([]const u8)),
    /// TEXT35-OWNERSHIP (DEF-TEXT-LITERAL-BORROW-CONSUME): struct-literal
    /// field value nodes whose binding the DEF-deep-copy fill consumed.
    /// The text emitter reads this to store the value with the consume
    /// marker the checker already assumes it emits.
    literal_consumed_values: std.AutoHashMap(*const ast.Node, void),
    // Maps await expressions to cleanups used only when codegen emits a
    // generated pending return. Ready paths retain their ordinary state.
    await_cleanups: std.AutoHashMap(*const ast.Node, std.array_list.Managed([]const u8)),
    macro_call_try_cleanups: std.AutoHashMap(*const ast.CallExpr, std.array_list.Managed([]const u8)),
    // Opt in at the text check/build entrances only.
    check_text_outputs: bool = false,
    // Count visits in the small checker regression only; no release storage.
    test_expr_visits: if (@import("builtin").is_test) usize else void = if (@import("builtin").is_test) 0 else {},
    // Innermost per-element callback. An at-most-once callback nested
    // inside it must preserve the surrounding repeat boundary.
    text_repeated_scope: ?*Scope = null,
    text_capture: ?*TextCapture = null,
    text_once: std.AutoHashMap(*const ast.Type, TextOnce),
    text_probing_overload: bool = false,
    // Maps a branch end to the variables to release for Phi resolution
    phi_cleanups: std.AutoHashMap(*const ast.Node, std.array_list.Managed([]const u8)),
    // Maps a function declaration to the root-scope variables still
    // active when a void function falls off the end of its body (no
    // explicit return statement): codegen's implicit epilogue emits
    // these releases before the implicit `return`. Without this list
    // the epilogue emitted a bare `return` and every still-live
    // parameter leaked (error[MemoryLeak] under a verifier that
    // checks every function exit, not just the last one).
    fn_exit_cleanups: std.AutoHashMap(*const ast.FuncDecl, std.array_list.Managed([]const u8)),

    // DEF deep-drop batch (fields for the AssignDropMode decl above):
    // assign_drop_old maps an assignment node to its old-value drop mode.
    assign_drop_old: std.AutoHashMap(*const ast.Node, AssignDropMode),
    // DEF deep-drop crash-A (replace semantics, Jev A1): maps an
    // assignment node whose RHS is a deep handle place read with an
    // owned root to the (move-unwrapped) source place expression.
    // Codegen stores the new value into the target, then writes an
    // empty handle into the source place (mem::replace), so the
    // transferred buffers keep exactly one owner. Without this, the
    // bare header store aliased the source and both places' resets
    // deep-dropped the same buffers (slaredis goroutine crash A).
    assign_replace_src: std.AutoHashMap(*const ast.Node, *const ast.Node),
    // (cxlviii) DEF-TAKE-REPLACE: a let initializer that reads an owned
    // handle out of a BORROW-rooted field place is a take, not a move
    // out of borrowed content. Keyed by the initializer node; codegen
    // writes a fresh empty handle back into the source place after the
    // read, so the borrowed owner stays fully initialized and the new
    // binding owns the original buffers (mem::take semantics).
    take_replace_src: std.AutoHashMap(*const ast.Node, *const ast.Node),
    // DEF deep-drop batch: snapshot of tainted place keys at each cleanup
    // node (keys of `cleanups`/`phi_cleanups`), plus a whole-program union
    // used when a drop site has no snapshot. A place (binding name or
    // `root.field.sub` path) is tainted when its owned value was read out
    // by value at least once, so the escaped alias owns a piece of it and
    // a deep drop would double-free. Taint only ever suppresses or
    // shallows a drop, never enables one.
    drop_taint_snapshots: std.AutoHashMap(*const ast.Node, std.StringHashMap(void)),
    tainted_places_union: std.StringHashMap(void),
    // DEF deep-drop batch: memoized drop plans per type node, plus the
    // in-progress set used to cut off recursive types (a struct that
    // reaches itself through a Vec gets a shallow plan at the cycle).
    drop_plan_cache: std.AutoHashMap(*const ast.Type, *const lowering_rules.DropPlan),
    drop_plan_active: std.AutoHashMap(*const ast.Type, void),

    // F2-A arena batch (C1): memoized ArenaSafe verdicts per type node
    // (same lifetime discipline as drop_plan_cache), the stack of
    // arena frames for the body currently being checked, the domain
    // id allocator, the closure-boundary generation (bindings defined
    // while a closure body is being checked belong to that body's own
    // domains, never to an enclosing arena frame), per-assign-node
    // domain pairs recorded for the replace conjunction wiring, and
    // the go-call context flag that switches the move-arg diagnostic
    // to its goroutine category.
    arena_safe_cache: std.AutoHashMap(*const ast.Type, *const ArenaSafeVerdict),
    arena_frames: std.array_list.Managed(ArenaFrame),
    arena_next_domain: u32 = 1,
    arena_generation: u32 = 0,
    arena_assign_domains: std.AutoHashMap(*const ast.Node, ArenaAssignDomains),
    arena_in_go_call: bool = false,

    // Tracks internal Sla functions for validation
    funcs: std.StringHashMap(*ast.FuncDecl),
    // D8 (muse 37928): cached parametric per-function summaries,
    // computed once per FuncDecl to a fixpoint over the call graph
    // (see ensureFuncSummaries). Keyed by declaration pointer so
    // overload members sharing a name keep distinct summaries.
    func_summaries: std.AutoHashMap(*const ast.FuncDecl, FuncSummary),
    func_summaries_computed: bool = false,
    func_summaries_func_count: usize = 0,
    function_aliases: std.StringHashMap([]const u8),
    function_alias_metadata: std.StringHashMap(FunctionAliasMetadata),
    imported_function_signatures: std.StringHashMap(FunctionSignature),
    // Function overloading (full range, exact-after-inference discipline):
    // same-name multi-signature candidate sets. Singletons never enter these
    // tables and keep the legacy single-signature paths untouched. Members of
    // a set are registered under a mangled member key (`<name>__ov_<tag>`);
    // FuncDecl members are renamed to their member key at registration.
    func_overload_sets: std.StringHashMap(std.array_list.Managed(*ast.FuncDecl)),
    overload_decl_plain_name: std.AutoHashMap(*const ast.FuncDecl, []const u8),
    imported_overload_sets: std.StringHashMap(std.array_list.Managed([]const u8)),
    imported_overload_members: std.StringHashMap(FunctionSignature),
    extern_overload_sets: std.StringHashMap(std.array_list.Managed(contract_parser.ExternalFunction)),
    // Tracks user-defined macros
    macros: std.StringHashMap(*ast.MacroDecl),
    imported_macros: std.StringHashMap(ImportedMacro),
    overloads: std.StringHashMap(std.array_list.Managed([]const u8)),
    using_modules_input: []const []const u8,
    // Maps expressions to their validated types for use in Codegen layout offsets
    expr_types: std.AutoHashMap(*const ast.Node, *ast.Type),
    // E_res (borrow-return batch): per-function view bookkeeping.
    // view_origin_of maps a view binding to the root binding its view
    // borrows from; expr_view_origin does the same for an unbound
    // view-producing expression (a __slice_view production or a call
    // to an origin-annotated function). invalidated_origins holds
    // origin roots killed by an intervening move/free/may-invalidate
    // call; a later read of a view on a dead origin is an error.
    // Names are function-local (the maps are cleared per function);
    // shadowing a name inside one function is tracked by name, the
    // conservative direction.
    view_origin_of: std.StringHashMap([]const u8),
    view_def_depth: std.StringHashMap(usize),
    expr_view_origin: std.AutoHashMap(*const ast.Node, []const u8),
    invalidated_origins: std.StringHashMap(void),
    current_ret_borrow_origin: ?[]const u8 = null,
    slice_production_depth: usize = 0,
    closure_depth: usize = 0,
    probe_invalidated_snapshot: ?std.StringHashMap(void) = null,
    dyn_call_traits: std.AutoHashMap(*const ast.Node, []const u8),
    dyn_borrow_args: std.AutoHashMap(*const ast.Node, []const u8),
    dyn_box_coercions: std.AutoHashMap(*const ast.Node, []const u8),
    dyn_rc_coercions: std.AutoHashMap(*const ast.Node, []const u8),
    fn_ptr_calls: std.AutoHashMap(*const ast.Node, void),
    // Goroutine syntax batch: for each go_expr node, the entry function
    // type recorded at check time so the post-check lowering in
    // syntax_lowering.zig can materialize the entry argument.
    go_entry_types: std.AutoHashMap(*const ast.Node, *ast.Type),
    monitor_calls: std.AutoHashMap(*const ast.Node, void),
    // Goroutine syntax batch (channels): every Chan::new call seen,
    // the subset validated by a Chan<T>-annotated let binding, the
    // payload type a let annotation supplied for a pending new call,
    // and the per-call intrinsic record the lowering consumes.
    chan_new_seen: std.AutoHashMap(*const ast.Node, void),
    chan_new_validated: std.AutoHashMap(*const ast.Node, void),
    chan_new_pending: std.AutoHashMap(*const ast.Node, *ast.Type),
    chan_calls: std.AutoHashMap(*const ast.Node, ChanCallInfo),
    array_to_slice_borrow_args: std.AutoHashMap(*const ast.Node, void),
    // DEF-STRING-STR-CONTRACT (S05/Zig side): value expressions that
    // flow into a `Str` expectation as a raw String (or a string
    // literal) and therefore take a zero-copy ptr+len view at the
    // lowering site. Recorded by the checker at call/let sites and
    // consumed by the codegens so the two chains apply the same rule.
    // A borrow (`&String`) is never recorded -- that stays a loud
    // reject (M4 borrow/deref lowering).
    str_view_coerce_args: std.AutoHashMap(*const ast.Node, void),
    // Extern variadic batch: for each trailing argument of a call to a
    // variadic extern, the C-promoted type the codegens must emit for it.
    variadic_promotions: std.AutoHashMap(*const ast.Node, *ast.Type),
    // Extern variadic batch: whether the function body currently being
    // checked is an exported extern "C" variadic definition (gates the
    // va_next_* builtins).
    current_fn_is_variadic_def: bool = false,
    resolved_call_symbols: std.AutoHashMap(*const ast.Node, []const u8),
    resolved_call_alias_metadata: std.AutoHashMap(*const ast.Node, FunctionAliasMetadata),
    current_function_name: ?[]const u8,
    // Goroutine syntax batch R2: whether the function body
    // currently being checked is async (shallow: reset inside
    // closure bodies and test bodies).
    current_fn_is_async: bool,
    current_function_namespace: ?[]const u8,
    current_loop_scope: ?*Scope,
    current_loop_body_terminates: bool,
    // REG-LOOP-CONSUME: depth of `return` value expressions currently
    // being checked. A consumption inside a return value leaves the
    // function together with that value; it cannot stay dead across a
    // loop back-edge, so the loop guard in consumeBinding does not
    // apply to it (the same principle as the REG-BR-6 self-assignment
    // tail form below, whose consumption is healed in-statement).
    return_value_depth: u32 = 0,
    // REG-BR-6: while checking an assignment statement's right-hand
    // side, the target identifier and value node, so the call-argument
    // consumption hook can recognize the self-assignment tail form
    // (`x = f(x, ..)`) whose consumption is healed by the assignment
    // itself.
    assign_rhs_target_name: ?[]const u8 = null,
    assign_rhs_value: ?*const ast.Node = null,
    field_borrows: std.array_list.Managed(FieldBorrow),
    // DEF-SLA-FIELD-MOVE-UNTRACKED (SEG93): Rust-style partial moves.
    // A by-value move of a place `s.f` is recorded here so the moved
    // field (and any overlapping/an ancestor place) is Consumed while
    // disjoint sibling fields stay usable. Keyed by the root binding's
    // stable Symbol uid, so a shadowed name in another scope does not
    // inherit the move.
    field_moves: std.array_list.Managed(FieldMove),
    // Moves found while validating a call's argument places are staged
    // here and committed only after the argument expressions have been
    // checked, so checking the moved expression itself does not trip
    // its own freshly recorded consumption.
    pending_field_moves: std.array_list.Managed(FieldMove),
    // Depth of field-base evaluation: reading `s.g` to reach a sibling
    // after `s.f` was moved is legal, so an intermediate field base is
    // not itself a use of the moved place.
    checking_place_base: usize = 0,
    next_symbol_uid: u64 = 1,
    global_scope: ?*Scope,
    unsafe_depth: usize,
    injected_scope_bindings: []const InjectedScopeBinding,
    last_error: []const u8,
    last_error_buf: [1024]u8,
    /// 109b: byte-offset location of the operator the last error
    /// refers to, when known. Null when the error has no location
    /// (synthetic node) or when setError (no loc) was used last.
    last_error_loc: ?lexer.Token.Loc = null,
    // DEF-deep-copy: a named diagnostic recorded by a code generator
    // when it must refuse a shape the checker let through (a record
    // copy reaching a map/set field). The compile pipelines print it
    // alongside the generic codegen error so the refusal stays named.
    codegen_diag: []const u8 = "",
    codegen_diag_buf: [1024]u8 = undefined,

    pub fn init(allocator: std.mem.Allocator) TypeChecker {
        return initWithOptions(allocator, .{});
    }

    pub fn initWithOptions(allocator: std.mem.Allocator, options: Options) TypeChecker {
        return .{
            .allocator = allocator,
            .field_borrows = std.array_list.Managed(FieldBorrow).init(allocator),
            .field_moves = std.array_list.Managed(FieldMove).init(allocator),
            .text_once = std.AutoHashMap(*const ast.Type, TextOnce).init(allocator),
            .pending_field_moves = std.array_list.Managed(FieldMove).init(allocator),
            .structs = std.StringHashMap(*ast.StructDecl).init(allocator),
            .type_aliases = std.StringHashMap(*ast.TypeAliasDecl).init(allocator),
            .alias_struct_cache = std.StringHashMap(*ast.StructDecl).init(allocator),
            .enums = std.StringHashMap(*ast.EnumDecl).init(allocator),
            .traits = std.StringHashMap(*ast.TraitDecl).init(allocator),
            .trait_impls = std.StringHashMap(void).init(allocator),
            .extern_funcs = std.StringHashMap(contract_parser.ExternalFunction).init(allocator),
            .layout_defines = std.StringHashMap(contract_parser.LayoutDefine).init(allocator),
            .scope_pool = std.array_list.Managed(*Scope).init(allocator),
            .cleanups = std.AutoHashMap(*const ast.Node, std.array_list.Managed([]const u8)).init(allocator),
            .literal_consumed_values = std.AutoHashMap(*const ast.Node, void).init(allocator),
            .await_cleanups = std.AutoHashMap(*const ast.Node, std.array_list.Managed([]const u8)).init(allocator),
            .macro_call_try_cleanups = std.AutoHashMap(*const ast.CallExpr, std.array_list.Managed([]const u8)).init(allocator),
            .phi_cleanups = std.AutoHashMap(*const ast.Node, std.array_list.Managed([]const u8)).init(allocator),
            .fn_exit_cleanups = std.AutoHashMap(*const ast.FuncDecl, std.array_list.Managed([]const u8)).init(allocator),
            .assign_drop_old = std.AutoHashMap(*const ast.Node, AssignDropMode).init(allocator),
            .assign_replace_src = std.AutoHashMap(*const ast.Node, *const ast.Node).init(allocator),
            .take_replace_src = std.AutoHashMap(*const ast.Node, *const ast.Node).init(allocator),
            .drop_taint_snapshots = std.AutoHashMap(*const ast.Node, std.StringHashMap(void)).init(allocator),
            .tainted_places_union = std.StringHashMap(void).init(allocator),
            .drop_plan_cache = std.AutoHashMap(*const ast.Type, *const lowering_rules.DropPlan).init(allocator),
            .drop_plan_active = std.AutoHashMap(*const ast.Type, void).init(allocator),
            .arena_safe_cache = std.AutoHashMap(*const ast.Type, *const ArenaSafeVerdict).init(allocator),
            .arena_frames = std.array_list.Managed(ArenaFrame).init(allocator),
            .arena_assign_domains = std.AutoHashMap(*const ast.Node, ArenaAssignDomains).init(allocator),
            .funcs = std.StringHashMap(*ast.FuncDecl).init(allocator),
            .func_summaries = std.AutoHashMap(*const ast.FuncDecl, FuncSummary).init(allocator),
            .function_aliases = std.StringHashMap([]const u8).init(allocator),
            .function_alias_metadata = std.StringHashMap(FunctionAliasMetadata).init(allocator),
            .imported_function_signatures = std.StringHashMap(FunctionSignature).init(allocator),
            .func_overload_sets = std.StringHashMap(std.array_list.Managed(*ast.FuncDecl)).init(allocator),
            .overload_decl_plain_name = std.AutoHashMap(*const ast.FuncDecl, []const u8).init(allocator),
            .imported_overload_sets = std.StringHashMap(std.array_list.Managed([]const u8)).init(allocator),
            .imported_overload_members = std.StringHashMap(FunctionSignature).init(allocator),
            .extern_overload_sets = std.StringHashMap(std.array_list.Managed(contract_parser.ExternalFunction)).init(allocator),
            .macros = std.StringHashMap(*ast.MacroDecl).init(allocator),
            .imported_macros = std.StringHashMap(ImportedMacro).init(allocator),
            .overloads = std.StringHashMap(std.array_list.Managed([]const u8)).init(allocator),
            .using_modules_input = options.using_modules,
            .expr_types = std.AutoHashMap(*const ast.Node, *ast.Type).init(allocator),
            .view_origin_of = std.StringHashMap([]const u8).init(allocator),
            .view_def_depth = std.StringHashMap(usize).init(allocator),
            .expr_view_origin = std.AutoHashMap(*const ast.Node, []const u8).init(allocator),
            .invalidated_origins = std.StringHashMap(void).init(allocator),
            .dyn_call_traits = std.AutoHashMap(*const ast.Node, []const u8).init(allocator),
            .dyn_borrow_args = std.AutoHashMap(*const ast.Node, []const u8).init(allocator),
            .dyn_box_coercions = std.AutoHashMap(*const ast.Node, []const u8).init(allocator),
            .dyn_rc_coercions = std.AutoHashMap(*const ast.Node, []const u8).init(allocator),
            .fn_ptr_calls = std.AutoHashMap(*const ast.Node, void).init(allocator),
            .go_entry_types = std.AutoHashMap(*const ast.Node, *ast.Type).init(allocator),
            .monitor_calls = std.AutoHashMap(*const ast.Node, void).init(allocator),
            .chan_new_seen = std.AutoHashMap(*const ast.Node, void).init(allocator),
            .chan_new_validated = std.AutoHashMap(*const ast.Node, void).init(allocator),
            .chan_new_pending = std.AutoHashMap(*const ast.Node, *ast.Type).init(allocator),
            .chan_calls = std.AutoHashMap(*const ast.Node, ChanCallInfo).init(allocator),
            .array_to_slice_borrow_args = std.AutoHashMap(*const ast.Node, void).init(allocator),
            .str_view_coerce_args = std.AutoHashMap(*const ast.Node, void).init(allocator),
            .variadic_promotions = std.AutoHashMap(*const ast.Node, *ast.Type).init(allocator),
            .resolved_call_symbols = std.AutoHashMap(*const ast.Node, []const u8).init(allocator),
            .resolved_call_alias_metadata = std.AutoHashMap(*const ast.Node, FunctionAliasMetadata).init(allocator),
            .current_function_name = null,
            .current_fn_is_async = false,
            .current_function_namespace = null,
            .current_loop_scope = null,
            .current_loop_body_terminates = false,
            .global_scope = null,
            .unsafe_depth = 0,
            .injected_scope_bindings = options.injected_scope_bindings,
            .last_error = "",
            .last_error_buf = undefined,
        };
    }

    pub fn setError(self: *TypeChecker, comptime fmt: []const u8, args: anytype) void {
        self.last_error_loc = null;
        var fba = std.heap.FixedBufferAllocator.init(&self.last_error_buf);
        self.last_error = std.fmt.allocPrint(fba.allocator(), fmt, args) catch "Error formatting diagnostic";
    }

    /// 109b: like setError, but also records the source location the
    /// diagnostic refers to (byte offsets). Pass null when unknown.
    pub fn setErrorLoc(self: *TypeChecker, loc: ?lexer.Token.Loc, comptime fmt: []const u8, args: anytype) void {
        self.setError(fmt, args);
        self.last_error_loc = loc;
    }

    pub fn setCodegenDiag(self: *TypeChecker, comptime fmt: []const u8, args: anytype) void {
        var fba = std.heap.FixedBufferAllocator.init(&self.codegen_diag_buf);
        self.codegen_diag = std.fmt.allocPrint(fba.allocator(), fmt, args) catch "Error formatting diagnostic";
    }

    fn defineSymbol(self: *TypeChecker, scope: *Scope, name: []const u8, ty: *ast.Type, is_const: bool) TypeError!void {
        try self.defineSymbolWithState(scope, name, ty, is_const, .active);
    }

    fn defineSymbolWithState(self: *TypeChecker, scope: *Scope, name: []const u8, ty: *ast.Type, is_const: bool, state: ValueState) TypeError!void {
        scope.defineWithState(name, ty, is_const, state) catch |err| switch (err) {
            TypeError.Redeclaration => {
                self.setError("Redeclaration: symbol `{s}` is already defined", .{name});
                return TypeError.Redeclaration;
            },
            TypeError.OutOfMemory => return TypeError.OutOfMemory,
            else => return err,
        };
        // F2-A arena batch (C1): a binding defined while an arena
        // frame is current belongs to that frame's ownership domain;
        // owned bindings additionally pass root admission. This is
        // the single funnel for let/const/var/pattern/parameter
        // definitions, so domains follow lexical scope exactly.
        if (!isDiscardName(name)) {
            const domain = self.currentArenaDomain();
            if (domain != 0) {
                if (scope.lookupLocal(name)) |sym| {
                    sym.arena_domain = domain;
                }
                try self.checkArenaRootAdmission(name, ty);
            }
        }
    }

    const TextCapture = struct {
        scope: *Scope,
        parent: ?*TextCapture = null,
        owner: ?FieldPlace = null,
    };

    // Each literal has a fresh closure type object. Plain aliases retain
    // that exact object; two literals with the same signature do not.
    // Give its invocation right its own UID in the existing branch-aware
    // move ledger. Neither the capture nor the closure's register is a
    // second time consumed, and branch rollback needs no parallel state.
    const TextOnce = struct {
        origin: *Scope,
        claim: FieldMove,
    };

    fn declaredOutside(declaration: *Scope, boundary: *Scope) bool {
        var outer = boundary.parent;
        while (outer) |frame| : (outer = frame.parent) {
            if (frame == declaration) return true;
        }
        return false;
    }

    fn noteTextCapture(self: *TypeChecker, declaration: *Scope, place: FieldPlace, operation: []const u8) TypeError!void {
        if (self.text_repeated_scope) |boundary| {
            if (declaredOutside(declaration, boundary)) {
                self.setError("ClosureCaptureMove: per-element callback cannot consume captured owner {s} via {s}; borrow it or supply a fresh owned value per call", .{ self.fieldPlaceDesc(place), operation });
                return TypeError.CompileError;
            }
        }
        var active = self.text_capture;
        while (active) |capture| : (active = capture.parent) {
            if (!declaredOutside(declaration, capture.scope)) break;
            if (capture.owner == null) capture.owner = place;
        }
    }

    fn checkTextCaptureMove(self: *TypeChecker, scope: *Scope, place: FieldPlace, sym: *Symbol, operation: []const u8) TypeError!void {
        if (self.text_repeated_scope == null and self.text_capture == null) return;
        if (self.typeIsCopyValue(sym.ty) or isBorrowLikeType(sym.ty)) return;
        var current: ?*Scope = scope;
        while (current) |frame| : (current = frame.parent) {
            if (frame.lookupLocal(place.root) == sym) return self.noteTextCapture(frame, place, operation);
        }
    }

    fn recordTextOnce(self: *TypeChecker, ty: *const ast.Type, origin: *Scope, owner: FieldPlace) TypeError!void {
        const claim = FieldMove{ .root_uid = self.next_symbol_uid, .place = owner, .moved_by = "closure invocation" };
        self.next_symbol_uid += 1;
        try self.text_once.put(ty, .{ .origin = origin, .claim = claim });
    }

    fn checkTextClosureUse(self: *TypeChecker, ty: *const ast.Type, name: []const u8, repeating: bool) TypeError!void {
        if (!self.check_text_outputs or self.text_probing_overload) return;
        const once = self.text_once.get(ty) orelse return;
        if (fieldMoveRecorded(self.field_moves.items, once.claim)) {
            self.setError("UseAfterMove: closure {s} has already consumed captured owner {s}", .{ name, self.fieldPlaceDesc(once.claim.place) });
            return TypeError.UseAfterMove;
        }
        const in_repeating_loop = if (self.current_loop_scope) |loop|
            !self.current_loop_body_terminates and self.return_value_depth == 0 and declaredOutside(once.origin, loop)
        else
            false;
        if (repeating or in_repeating_loop) {
            self.setError("ClosureCaptureMove: {s} requires a reusable closure but this closure consumes {s}", .{ name, self.fieldPlaceDesc(once.claim.place) });
            return TypeError.CompileError;
        }
        try self.noteTextCapture(once.origin, once.claim.place, name);
        try self.field_moves.append(once.claim);
    }

    fn consumeBinding(self: *TypeChecker, scope: *Scope, name: []const u8, sym: *Symbol, operation: []const u8) TypeError!void {
        try self.checkTextCaptureMove(scope, .{ .root = name, .segs = &.{} }, sym, operation);
        if (self.current_loop_scope) |loop_scope| {
            if (!self.current_loop_body_terminates and self.return_value_depth == 0 and !bindingIsLocalToLoop(scope, loop_scope, name)) {
                self.setError("LoopConditionalConsume: binding `{s}` declared before the loop cannot be consumed by {s} inside the loop body", .{ name, operation });
                return TypeError.CompileError;
            }
        }
        sym.state = .consumed;
        sym.consumed_by_call = null;
    }

    /// 50156 e05: match extracts the payload handle out of the
    /// scrutinee place. When any case binds an owning payload by
    /// name, the scrutinee place is consumed before the case
    /// snapshots are taken, so every case starts from the consumed
    /// state and a second match (or any later read) of the same
    /// scrutinee is UseAfterMove. Copy / wildcard payloads and
    /// borrow-root scrutinees transfer nothing and do not consume.
    fn consumeMatchScrutinee(self: *TypeChecker, scope: *Scope, val_expr: *const ast.Node, owns_payload: bool) TypeError!void {
        if (!owns_payload) return;
        if (val_expr.* == .borrow_expr) return;
        const place = self.placeOfExpr(val_expr) orelse return;
        const sym = scope.lookup(place.root) orelse return;
        if (isBorrowLikeType(sym.ty)) return;
        for (place.segs) |seg| {
            if (std.mem.eql(u8, seg, "@")) return;
        }
        if (place.segs.len == 0) {
            if (self.typeIsCopyValue(sym.ty)) return;
            try self.consumeBinding(scope, place.root, sym, "match scrutinee");
            sym.match_shell_cleanup = true;
            return;
        }
        if (self.fieldPlaceConsumed(scope, place)) return TypeError.UseAfterMove;
        try self.commitFieldMove(scope, place, "match scrutinee");
    }

    /// DEF-ARC-DROP: Box/Rc/Arc constructor calls store their
    /// argument into the fresh cell -- an ownership transfer. A
    /// root-identifier argument of non-Copy type is consumed (the
    /// Box::into_raw pattern); anything else (literals, field
    /// places, Copy values) transfers nothing out of a binding.
    fn consumeConstructorArg(self: *TypeChecker, arg: *const ast.Node, arg_ty: *const ast.Type, scope: *Scope, operation: []const u8) TypeError!void {
        if (arg.* != .identifier) return;
        if (self.typeIsCopyValue(arg_ty)) return;
        const sym = scope.lookup(arg.identifier) orelse return TypeError.UndefinedVariable;
        if (sym.state == .consumed) return TypeError.UseAfterMove;
        if (sym.state == .uninitialized) {
            self.setError("UseBeforeInit: var `{s}` is read before assignment", .{arg.identifier});
            return TypeError.UseBeforeInit;
        }
        try self.consumeBinding(scope, arg.identifier, sym, operation);
    }

    /// A text aggregate can take an owning payload, not a borrow.
    /// Reuse the binding/field ledgers used by other aggregate transfers.
    /// A fresh result has no input place and an explicit whole move was
    /// already recorded while checking its operand.
    fn consumeTextAggregateSource(self: *TypeChecker, scope: *Scope, value: *const ast.Node, ty: *const ast.Type, operation: []const u8) TypeError!void {
        if (!self.check_text_outputs or self.text_probing_overload) return;
        if (isBorrowLikeType(ty) or self.typeIsCopyValue(ty) or !self.literalFieldOwnsHandles(ty, 0)) return;
        const src = if (value.* == .move_expr) value.move_expr.expr else value;
        // A static declaration is shared across functions; it is not an
        // owned local that the first checked function can take. Identity,
        // not spelling, preserves an ordinary local with the same name.
        if (self.global_scope) |globals| {
            if (placeRootName(src)) |root| {
                if (globals.lookupLocal(root)) |global| {
                    if (global.is_const and scope.lookup(root) == global) {
                        self.setError("BorrowConflict: {s} needs an owned value, not the static constant {s}; supply a fresh local copy", .{ operation, root });
                        return TypeError.InvalidBorrow;
                    }
                }
            }
        }
        if (src.* == .field_expr or src.* == .index_expr) {
            return self.consumeAggregatePlace(scope, value, ty, operation);
        }
        if (src.* != .identifier) return;
        const sym = scope.lookup(src.identifier) orelse return TypeError.UndefinedVariable;
        const place = FieldPlace{ .root = src.identifier, .segs = &.{} };
        // A partially staged outer call owns the corresponding projection
        // until its argument list closes. It cannot coexist with taking the
        // entire binding, even if the inner constructor is checked first.
        if (sym.uid != 0) {
            for (self.pending_field_moves.items) |pending| {
                if (pending.root_uid != sym.uid) continue;
                self.setError("UseAfterMove: {s} cannot take {s}; {s} already transfers {s}", .{ operation, src.identifier, pending.moved_by, self.fieldPlaceDesc(pending.place) });
                return TypeError.UseAfterMove;
            }
        }
        if (value.* == .move_expr) return;
        if (self.liveFieldBorrowConflict(scope, place)) |conflict| {
            self.setError("BorrowConflict: {s} cannot take {s} while {s} borrows {s}", .{ operation, src.identifier, conflict.borrower, self.fieldPlaceDesc(conflict.place) });
            return TypeError.InvalidBorrow;
        }
        try self.consumeConstructorArg(src, ty, scope, operation);
        sym.consumed_by_call = operation;
    }

    fn consumeExternMoveArg(self: *TypeChecker, scope: *Scope, param: contract_parser.Param, arg: *const ast.Node) TypeError!void {
        if (!param.is_move) return;
        if (arg.* == .move_expr) return;
        if (arg.* != .identifier) return;

        const sym = scope.lookup(arg.identifier) orelse return TypeError.UndefinedVariable;
        if (sym.state == .consumed) return TypeError.UseAfterMove;
        if (sym.state == .uninitialized) {
            self.setError("UseBeforeInit: var `{s}` is read before assignment", .{arg.identifier});
            return TypeError.UseBeforeInit;
        }
        // F2-A C1: escape route 3 also covers extern move parameters.
        try self.checkArenaMoveArg(arg, sym.ty, scope, "extern move argument", null);
        try self.consumeBinding(scope, arg.identifier, sym, "extern move argument");
    }

    fn directBorrowSource(expr: *const ast.Node) ?[]const u8 {
        return switch (expr.*) {
            .identifier => |name| name,
            .borrow_expr => |borrow| if (borrow.expr.* == .identifier) borrow.expr.identifier else null,
            else => null,
        };
    }

    fn issue013SkipApplies(self: *TypeChecker, scope: *Scope, sym: *const Symbol) bool {
        // issue013 skip, narrowed (DEF-TEXT31-PTR-PARAM-ALIAS): the skip
        // exists because a borrow alias shares the source's register
        // (codegen emits a bare move for `.borrow`), so settling the
        // source separately would double-release. A primitive raw_ptr
        // alias is instead materialised by codegen as a DISTINCT
        // register copy, so the source register keeps its own cleanup
        // entry; skipping it leaks the source register at the exit
        // (MemoryLeak 1012). Raw pointers are non-owning, so settling
        // both registers emits two liveness ends, never a double free.
        if (sym.ty.* == .primitive and sym.ty.primitive == .raw_ptr) return false;
        return isBorrowLikeType(sym.ty) and self.borrowSourceAliasedByOtherActive(scope, sym.name);
    }

    fn borrowSourceAliasedByOtherActive(self: *TypeChecker, scope: *Scope, name: []const u8) bool {
        _ = self;
        // issue013: when a borrow value is `let y = x;` (x is a borrow), the borrow
        // handle is carried into y; only y should be released at scope exit.
        // Return true if some *other* active symbol `y` in the same scope (or an
        // ancestor scope) has borrow_source == name -- in that case we skip the
        // source `name` from cleanup, otherwise SA vm gets a double release
        // (UseAfterMove / PhiStateConflict).
        var curr: ?*Scope = scope;
        while (curr) |frame| : (curr = frame.parent) {
            for (frame.symbols.values()) |*sym| {
                if (std.mem.eql(u8, sym.name, name)) continue;
                if (sym.state != .active) continue;
                if (sym.borrow_source) |bsrc| {
                    if (std.mem.eql(u8, bsrc, name)) return true;
                }
            }
        }
        return false;
    }

    // ---- View-types stage 1: field-granularity borrow accounting ----
    // A place is a root binding plus a path of segments: field names,
    // "@" for a deref step, "*" for a dynamic index, or the literal
    // index digits. Two places overlap when they share a root and one
    // segment list is a prefix of the other ("*" matches any single
    // segment). The checker tracks live borrows at this granularity so
    // disjoint field borrows are legal everywhere (locals, call args,
    // any offset, both backends) while overlapping mutable borrows are
    // rejected loudly at check time instead of depending on which
    // register a backend happened to lock.
    const FieldPlace = struct {
        root: []const u8,
        segs: []const []const u8,
    };

    const FieldBorrow = struct {
        place: FieldPlace,
        borrower: []const u8,
        def_scope: *Scope,
        // A known direct loan of a local value. Unknown origins and
        // aliases keep the existing conservative overlap rule.
        value_root_uid: ?u64 = null,
    };

    // SEG93: a recorded by-value move of a place. The root binding's
    // stable uid disambiguates shadowed bindings that share a source
    // name without relying on a Symbol pointer that can be invalidated
    // by a later symbol-map insertion in the same scope.
    const FieldMove = struct {
        place: FieldPlace,
        root_uid: u64,
        moved_by: []const u8,
    };

    fn placeOfExpr(self: *TypeChecker, expr: *const ast.Node) ?FieldPlace {
        var segs = std.array_list.Managed([]const u8).init(self.allocator);
        defer segs.deinit();
        var cur = expr;
        while (true) {
            switch (cur.*) {
                .field_expr => |f| {
                    segs.append(f.field_name) catch return null;
                    cur = f.expr;
                },
                .index_expr => |ix| {
                    if (ix.index.* == .literal and ix.index.literal == .int_val) {
                        const digits = std.fmt.allocPrint(self.allocator, "{}", .{ix.index.literal.int_val}) catch return null;
                        segs.append(digits) catch return null;
                    } else {
                        segs.append("*") catch return null;
                    }
                    cur = ix.target;
                },
                .deref_expr => |d| {
                    segs.append("@") catch return null;
                    cur = d.expr;
                },
                .borrow_expr => |b| {
                    cur = b.expr;
                },
                .move_expr => |m| {
                    cur = m.expr;
                },
                .identifier => |name| {
                    const owned = segs.toOwnedSlice() catch return null;
                    std.mem.reverse([]const u8, owned);
                    return .{ .root = name, .segs = owned };
                },
                else => return null,
            }
        }
    }

    fn fieldPlacesOverlap(a: FieldPlace, b: FieldPlace) bool {
        if (!std.mem.eql(u8, a.root, b.root)) return false;
        const n = @min(a.segs.len, b.segs.len);
        for (a.segs[0..n], b.segs[0..n]) |x, y| {
            if (std.mem.eql(u8, x, y)) continue;
            if (std.mem.eql(u8, x, "*") or std.mem.eql(u8, y, "*")) continue;
            return false;
        }
        return true;
    }

    fn fieldPlacesIdentical(a: FieldPlace, b: FieldPlace) bool {
        if (!std.mem.eql(u8, a.root, b.root)) return false;
        if (a.segs.len != b.segs.len) return false;
        for (a.segs, b.segs) |x, y| {
            if (!std.mem.eql(u8, x, y)) return false;
        }
        return true;
    }

    fn fieldPlaceDesc(self: *TypeChecker, place: FieldPlace) []const u8 {
        var buf = std.array_list.Managed(u8).init(self.allocator);
        buf.appendSlice(place.root) catch return place.root;
        for (place.segs) |seg| {
            if (std.mem.eql(u8, seg, "@")) {
                buf.appendSlice(".*") catch {};
            } else if (std.mem.eql(u8, seg, "*")) {
                buf.appendSlice("[_]") catch {};
            } else {
                buf.append('.') catch {};
                buf.appendSlice(seg) catch {};
            }
        }
        return buf.items;
    }

    // ---- DEF deep-drop batch: drop plans ----
    // Single shared implementation consumed by both codegens (the plan
    // type lives in lowering_rules). Only Vec/String and plain user
    // structs get non-trivial plans; dedicated container types keep
    // their own free machinery, enums keep today's behaviour (payload
    // drop at match extraction is a separate registered shape), and a
    // recursive type is cut to a shallow plan at the cycle point so the
    // plan stays a finite tree (elements below the cycle keep today's
    // leak, never a double free).

    /// F2-A arena batch (C1): one live arena domain on the frame
    /// stack. `generation` is the closure-boundary generation the
    /// frame was pushed in; a frame only labels bindings while the
    /// checker is in that same generation (see currentArenaDomain).
    pub const ArenaFrame = struct {
        domain: u32,
        generation: u32,
    };

    /// F2-A arena batch (C1): the ownership domains of one assignment
    /// node's target place and source place, recorded during the main
    /// check pass (when scopes are available) for the post-check
    /// replace pass. `src` is null when the assigned value is not a
    /// place (fresh construction in the target's domain).
    pub const ArenaAssignDomains = struct {
        src: ?u32,
        dst: u32,
    };

    // ---- F2-A arena batch (C1): shared resource-type registry ----
    // ONE registry, maintained at this single point, read two ways:
    // the drop-plan side reads `drop_excluded` (a type in the set has
    // its own release machinery, so planValueDrop yields .none for
    // it), and the ArenaSafe criterion reads the class of every entry
    // as a forbidden node (the same machinery means its
    // sub-allocations are not arena-supplied, so bulk reclamation
    // would skip a release that is not the arena's to skip). Before
    // this batch the checker had no resource-type registry at all:
    // the drop exclusion list below was the closest thing, and `File`
    // was a per-site special case (constructed in makeFileType and
    // matched by name at File.open call sites). Those call sites keep
    // their behaviour; the *name knowledge* now lives here.
    //
    // Census provenance (2026-11-02; sources checked line by line):
    // - The 15 `drop_excluded` names are the pre-existing
    //   dropPlanExcludedType set, unchanged: containers HashMap,
    //   BTreeMap, HashSet, BTreeSet, VecDeque, StringBuf (own
    //   allocation machinery; sa_std collections + StringBuf surface),
    //   sync Mutex, RwLock, OnceLock (sa_std mutex.sa / rwlock.sa /
    //   once.sa), Chan (goroutine syntax batch), Rc, Arc, Weak,
    //   RefCell (shared-ownership surface), Box (independent heap
    //   allocation by definition).
    // - The fd/handle family is NOT drop-excluded (their drop plans
    //   already come out .none via the unknown-declaration path; the
    //   drop side must not start treating a user struct that happens
    //   to reuse one of these names as machinery-owned). Names from
    //   the sa_std contracts: File (fs.sai: "File handles are opaque
    //   owned ptr values and must be closed explicitly"; the checker
    //   itself constructs the `File` type), TcpStream, TcpListener,
    //   UdpSocket, NetAddr (net.sai: "TcpStream, TcpListener,
    //   UdpSocket, and NetAddr values are opaque u64 handles").
    //   Other sa_std handle surfaces (TLS/DTLS contexts and sessions,
    //   WebSocket, QUIC, DB connections, process and tree-sitter
    //   handles) are unnamed u64 words at the SLA level, so there is
    //   no named type for the criterion to meet; if one is ever
    //   named, it joins this table in the same edit that names it.
    // - `Slice` is the checker's own non-owning view type
    //   (makeSliceType): not drop-excluded, but a borrow view inside
    //   an arena root's type closure would pin memory the arena does
    //   not own, so the criterion forbids it there.
    //
    // Precondition recorded for the future (design section 2.2): SLA
    // currently has no user-defined destructors — drop is entirely
    // compiler-generated from DropPlan — so skipping a drop can only
    // leak the resource classes named here or in the structural rules
    // of arenaSafeVerdict. If a user destructor surface is ever
    // introduced, ArenaSafe must gain a "no custom destructor" clause
    // in the same batch.
    pub const ArenaTypeClass = enum {
        external_resource,
        sync_primitive,
        channel_endpoint,
        ref_counted,
        independent_heap,
        self_managed,
        borrow_view,
        raw_pointer,
        borrow_ref,
        opaque_decl,
        union_decl,
        unverifiable,
        future_handle,

        pub fn label(self: ArenaTypeClass) []const u8 {
            return switch (self) {
                .external_resource => "external resource (file descriptor)",
                .sync_primitive => "synchronization primitive",
                .channel_endpoint => "channel endpoint",
                .ref_counted => "reference-counted shared ownership",
                .independent_heap => "independent heap allocation",
                .self_managed => "self-managed container (own allocation machinery)",
                .borrow_view => "non-owning borrow view",
                .raw_pointer => "untracked raw pointer",
                .borrow_ref => "borrowed reference",
                .opaque_decl => "opaque declaration (fields not visible)",
                .union_decl => "union declaration",
                .unverifiable => "unverifiable type (no declaration visible to the checker)",
                .future_handle => "executor future handle",
            };
        }
    };

    const ArenaRegistryEntry = struct {
        name: []const u8,
        class: ArenaTypeClass,
        drop_excluded: bool,
    };

    const arena_type_registry = [_]ArenaRegistryEntry{
        // fd / OS-handle family (registry-only; see census note).
        .{ .name = "File", .class = .external_resource, .drop_excluded = false },
        .{ .name = "TcpStream", .class = .external_resource, .drop_excluded = false },
        .{ .name = "TcpListener", .class = .external_resource, .drop_excluded = false },
        .{ .name = "UdpSocket", .class = .external_resource, .drop_excluded = false },
        .{ .name = "NetAddr", .class = .external_resource, .drop_excluded = false },
        // Non-owning view type constructed by the checker itself.
        .{ .name = "Slice", .class = .borrow_view, .drop_excluded = false },
        // Self-managed containers: v1 all banned from arena
        // (Jev U2 = A); admission may be widened per class once
        // their allocation surface is parameterised.
        .{ .name = "HashMap", .class = .self_managed, .drop_excluded = true },
        .{ .name = "BTreeMap", .class = .self_managed, .drop_excluded = true },
        .{ .name = "HashSet", .class = .self_managed, .drop_excluded = true },
        .{ .name = "BTreeSet", .class = .self_managed, .drop_excluded = true },
        .{ .name = "VecDeque", .class = .self_managed, .drop_excluded = true },
        .{ .name = "StringBuf", .class = .self_managed, .drop_excluded = true },
        // Synchronization primitives.
        .{ .name = "Mutex", .class = .sync_primitive, .drop_excluded = true },
        .{ .name = "RwLock", .class = .sync_primitive, .drop_excluded = true },
        .{ .name = "OnceLock", .class = .sync_primitive, .drop_excluded = true },
        // Channel endpoints: closing one is a goroutine protocol
        // signal, never a skippable release.
        .{ .name = "Chan", .class = .channel_endpoint, .drop_excluded = true },
        // Reference-counted shared ownership: the count cell is an
        // independent allocation shared with non-arena holders.
        .{ .name = "Rc", .class = .ref_counted, .drop_excluded = true },
        .{ .name = "Arc", .class = .ref_counted, .drop_excluded = true },
        .{ .name = "Weak", .class = .ref_counted, .drop_excluded = true },
        .{ .name = "RefCell", .class = .ref_counted, .drop_excluded = true },
        // A Box IS an independent heap allocation.
        .{ .name = "Box", .class = .independent_heap, .drop_excluded = true },
    };

    pub fn arenaRegistryClass(name: []const u8) ?ArenaTypeClass {
        for (arena_type_registry) |entry| {
            if (std.mem.eql(u8, name, entry.name)) return entry.class;
        }
        return null;
    }

    fn dropPlanExcludedType(name: []const u8) bool {
        for (arena_type_registry) |entry| {
            if (entry.drop_excluded and std.mem.eql(u8, name, entry.name)) return true;
        }
        return false;
    }

    // ---- F2-A arena batch (C1): ArenaSafe criterion ----
    // The mirror image of the drop plan over the same type structure
    // (design section 2.3): the plan is constructive ("what must a
    // teardown do"), the criterion is refutational ("what would bulk
    // reclamation leak"). The closure walk uses the same descent
    // edges and the same generic substitution (dropPlanSubstitute) as
    // computeDropPlan, plus the enum-payload edges the plan side
    // handles elsewhere. Unlike the plan it must NOT cut recursive
    // types at the cycle point (design section 2.4): cutting would
    // default the unexplored ring to "safe", which is exactly the
    // wrong bias for a leak check. Instead the closure is expanded as
    // a graph (greatest fixpoint): a recursive type is safe iff no
    // forbidden node is reachable from it at any depth.
    pub const ArenaViolation = struct {
        /// Dotted reachability path from the root type, in the form
        /// `Root.field.Vec element.variant` (root type name first).
        path: []const u8,
        /// Display name of the forbidden type at the end of the path.
        bad_type: []const u8,
        class: ArenaTypeClass,
    };

    pub const ArenaSafeVerdict = union(enum) {
        safe,
        violation: ArenaViolation,
    };

    const arena_safe_singleton: ArenaSafeVerdict = .safe;

    /// Memoized ArenaSafe verdict for a root type. The verdict
    /// depends only on the type graph reachable from `ty` (struct and
    /// enum tables are fixed for the duration of a program check), so
    /// it is cached by type node pointer, like drop plans.
    pub fn arenaSafe(self: *TypeChecker, ty: *const ast.Type) TypeError!*const ArenaSafeVerdict {
        if (self.arena_safe_cache.get(ty)) |cached| return cached;
        const verdict = try self.computeArenaSafe(ty);
        const slot = self.allocator.create(ArenaSafeVerdict) catch return TypeError.OutOfMemory;
        slot.* = verdict;
        try self.arena_safe_cache.put(ty, slot);
        return slot;
    }

    const ArenaExpandEdge = struct {
        parent: ?*const ast.Type,
        label: []const u8,
    };

    fn computeArenaSafe(self: *TypeChecker, root: *const ast.Type) TypeError!ArenaSafeVerdict {
        var edges = std.AutoHashMap(*const ast.Type, ArenaExpandEdge).init(self.allocator);
        defer edges.deinit();
        var queue = std.array_list.Managed(*const ast.Type).init(self.allocator);
        defer queue.deinit();
        try edges.put(root, .{ .parent = null, .label = "" });
        try queue.append(root);
        var head: usize = 0;
        while (head < queue.items.len) : (head += 1) {
            const node = queue.items[head];
            if (try self.arenaExpandNode(node, &edges, &queue)) |bad_class| {
                return .{ .violation = .{
                    .path = try self.arenaViolationPath(root, node, &edges),
                    .bad_type = self.arenaTypeDisplay(node),
                    .class = bad_class,
                } };
            }
        }
        return .safe;
    }

    /// One closure-expansion step. Returns the forbidden class when
    /// `node` itself is a forbidden node; otherwise appends the
    /// node's not-yet-seen children to the queue and returns null.
    fn arenaExpandNode(
        self: *TypeChecker,
        node: *const ast.Type,
        edges: *std.AutoHashMap(*const ast.Type, ArenaExpandEdge),
        queue: *std.array_list.Managed(*const ast.Type),
    ) TypeError!?ArenaTypeClass {
        switch (node.*) {
            .primitive => |prim| {
                if (prim == .raw_ptr) return .raw_pointer;
                return null;
            },
            .pointer => return .raw_pointer,
            .borrow => return .borrow_ref,
            .future => return .future_handle,
            .array => |arr| {
                try self.arenaPushChild(edges, queue, node, arr.elem, "[]");
                return null;
            },
            .tuple => |tup| {
                for (tup.elems) |elem| {
                    try self.arenaPushChild(edges, queue, node, elem, "tuple element");
                }
                return null;
            },
            // Function values own nothing in their type alone; what a
            // closure captures is policed at the literal site (escape
            // route 4), not by the type closure.
            .closure, .fn_ptr, .infer => return null,
            .user_defined => |ud| {
                if (std.mem.eql(u8, ud.name, "String")) return null;
                if (std.mem.eql(u8, ud.name, "Vec")) {
                    if (ud.generics.len == 1) {
                        try self.arenaPushChild(edges, queue, node, ud.generics[0], "Vec element");
                    }
                    return null;
                }
                if (arenaRegistryClass(ud.name)) |class| return class;
                if (self.structs.get(ud.name)) |decl| {
                    if (decl.is_opaque) return .opaque_decl;
                    if (decl.is_union) return .union_decl;
                    for (decl.fields) |field| {
                        const field_ty = try self.dropPlanSubstitute(field.ty, decl.generics, ud.generics);
                        try self.arenaPushChild(edges, queue, node, field_ty, field.name);
                    }
                    return null;
                }
                if (self.enums.get(ud.name)) |decl| {
                    for (decl.variants) |variant| {
                        for (variant.fields) |field| {
                            const field_ty = try self.dropPlanSubstitute(field.ty, decl.generics, ud.generics);
                            try self.arenaPushChild(edges, queue, node, field_ty, variant.name);
                        }
                    }
                    return null;
                }
                return .unverifiable;
            },
        }
    }

    fn arenaPushChild(
        self: *TypeChecker,
        edges: *std.AutoHashMap(*const ast.Type, ArenaExpandEdge),
        queue: *std.array_list.Managed(*const ast.Type),
        parent: *const ast.Type,
        child: *const ast.Type,
        label: []const u8,
    ) TypeError!void {
        _ = self;
        if (edges.contains(child)) return;
        edges.put(child, .{ .parent = parent, .label = label }) catch return TypeError.OutOfMemory;
        queue.append(child) catch return TypeError.OutOfMemory;
    }

    fn arenaViolationPath(
        self: *TypeChecker,
        root: *const ast.Type,
        bad: *const ast.Type,
        edges: *const std.AutoHashMap(*const ast.Type, ArenaExpandEdge),
    ) TypeError![]const u8 {
        var labels = std.array_list.Managed([]const u8).init(self.allocator);
        defer labels.deinit();
        var cur: ?*const ast.Type = bad;
        while (cur) |node| {
            const edge = edges.get(node) orelse break;
            if (edge.parent == null) break;
            labels.append(edge.label) catch return TypeError.OutOfMemory;
            cur = edge.parent;
        }
        var buf = std.array_list.Managed(u8).init(self.allocator);
        buf.appendSlice(self.arenaTypeDisplay(root)) catch return TypeError.OutOfMemory;
        var i = labels.items.len;
        while (i > 0) {
            i -= 1;
            buf.append('.') catch return TypeError.OutOfMemory;
            buf.appendSlice(labels.items[i]) catch return TypeError.OutOfMemory;
        }
        return buf.toOwnedSlice() catch return TypeError.OutOfMemory;
    }

    fn arenaTypeDisplay(self: *TypeChecker, ty: *const ast.Type) []const u8 {
        _ = self;
        return switch (ty.*) {
            .user_defined => |ud| ud.name,
            .pointer => "*",
            .borrow => "&",
            .future => "Future",
            .array => "[...]",
            .tuple => "(...)",
            .closure => "closure",
            .fn_ptr => "fn ptr",
            .infer => "?",
            .primitive => |prim| @tagName(prim),
        };
    }

    // ---- F2-A arena batch (C1): domains, admission, escape ----
    // An ownership domain is one arena block (or one @arena function
    // body); domain 0 is the ordinary heap domain every pre-arena
    // program lives in. Bindings defined while an arena frame is on
    // the stack are labelled with the frame's domain on their Symbol;
    // places inherit the label from their root binding. All rules
    // below are inert when no arena frame is active, which is what
    // keeps the feature opt-in with zero disturbance to existing
    // programs.

    fn pushArenaFrame(self: *TypeChecker) TypeError!void {
        const domain = self.arena_next_domain;
        self.arena_next_domain += 1;
        self.arena_frames.append(.{ .domain = domain, .generation = self.arena_generation }) catch return TypeError.OutOfMemory;
    }

    fn popArenaFrame(self: *TypeChecker) void {
        _ = self.arena_frames.pop();
    }

    fn currentArenaDomain(self: *TypeChecker) u32 {
        if (self.arena_frames.items.len == 0) return 0;
        const top = self.arena_frames.items[self.arena_frames.items.len - 1];
        return if (top.generation == self.arena_generation) top.domain else 0;
    }

    fn anyArenaFrameActive(self: *TypeChecker) bool {
        return self.arena_frames.items.len > 0;
    }

    /// Root admission (design section 1.1/2): every owned binding
    /// declared inside an arena block must be arena-safe. Non-owning
    /// bindings (borrows, raw pointers, Slice views) and function
    /// values are not roots; their hazards are policed by the borrow
    /// rules and escape route 4 respectively, not here.
    fn checkArenaRootAdmission(self: *TypeChecker, name: []const u8, ty: *ast.Type) TypeError!void {
        if (isBorrowLikeType(ty)) return;
        if (ty.* == .pointer) return;
        if (ty.* == .user_defined and std.mem.eql(u8, ty.user_defined.name, "Slice")) return;
        if (ty.* == .closure or ty.* == .fn_ptr) return;
        // Macro-generated temporaries are not user roots; their
        // shapes are the macro's own contract.
        if (isInternalSymbol(name)) return;
        const verdict = try self.arenaSafe(ty);
        switch (verdict.*) {
            .safe => {},
            .violation => |v| {
                self.setError("ArenaUnsafe: arena root `{s}: {s}` is not arena-safe: path {s} reaches {s} ({s}); arena scope exit reclaims memory in bulk and skips drop, so that release would be skipped - move the value out of the arena block, or export the arena data with clone()", .{ name, typeDesc(ty), v.path, v.bad_type, v.class.label() });
                return TypeError.CompileError;
            },
        }
    }

    /// Ownership domain of a place expression, via its root binding.
    fn arenaPlaceDomainOf(self: *TypeChecker, expr: *const ast.Node, scope: *Scope) ?u32 {
        const place = self.placeOfExpr(expr) orelse return null;
        const sym = scope.lookup(place.root) orelse return null;
        return sym.arena_domain;
    }

    fn arenaPlaceTypeOf(self: *TypeChecker, expr: *const ast.Node, scope: *Scope) ?*ast.Type {
        if (self.expr_types.get(expr)) |ty| return ty;
        if (expr.* == .identifier) {
            if (scope.lookup(expr.identifier)) |sym| return sym.ty;
        }
        return null;
    }

    const ArenaFlowHit = struct {
        place_desc: []const u8,
        domain: u32,
        ty: *ast.Type,
    };

    /// First arena-domain place occurring in an owned-value position
    /// of `expr`, where the place's value type has a non-trivial drop
    /// plan (scalars and plan-.none pure data flow freely, per the
    /// design). Owned positions are: the place itself, move wrappers,
    /// literal fields/elements, cast/try/await operands, and the tail
    /// values of if/match/switch/block branches. Call arguments are
    /// NOT scanned (route 3 polices them at the call site) and
    /// neither are condition/scrutinee reads. With include_borrows, a
    /// borrow of an arena place also counts (return/store positions:
    /// the borrow would dangle once the block reclaims its memory).
    fn arenaFlowScan(self: *TypeChecker, expr: *const ast.Node, scope: *Scope, include_borrows: bool, include_ordinary: bool) TypeError!?ArenaFlowHit {
        switch (expr.*) {
            .identifier, .field_expr, .index_expr, .deref_expr, .slice_expr => {
                const domain = self.arenaPlaceDomainOf(expr, scope) orelse return null;
                if (domain == 0 and !include_ordinary) return null;
                const ty = self.arenaPlaceTypeOf(expr, scope) orelse return null;
                const plan = try self.planValueDrop(ty);
                if (plan.kind() == .none) return null;
                return .{
                    .place_desc = self.taintKeyOfPlace(expr) orelse "?",
                    .domain = domain,
                    .ty = ty,
                };
            },
            .move_expr => |m| return self.arenaFlowScan(m.expr, scope, include_borrows, include_ordinary),
            .borrow_expr => |b| {
                if (!include_borrows) return null;
                const domain = self.arenaPlaceDomainOf(b.expr, scope) orelse return null;
                if (domain == 0 and !include_ordinary) return null;
                const ty = self.arenaPlaceTypeOf(b.expr, scope) orelse return null;
                return .{
                    .place_desc = self.taintKeyOfPlace(b.expr) orelse "?",
                    .domain = domain,
                    .ty = ty,
                };
            },
            .struct_literal => |lit| {
                for (lit.fields) |field| {
                    if (try self.arenaFlowScan(field.value, scope, include_borrows, include_ordinary)) |hit| return hit;
                }
                if (lit.update_expr) |update| {
                    if (try self.arenaFlowScan(update, scope, include_borrows, include_ordinary)) |hit| return hit;
                }
                return null;
            },
            .enum_literal => |lit| {
                for (lit.fields) |field| {
                    if (try self.arenaFlowScan(field.value, scope, include_borrows, include_ordinary)) |hit| return hit;
                }
                return null;
            },
            .tuple_literal => |lit| {
                for (lit.elements) |elem| {
                    if (try self.arenaFlowScan(elem, scope, include_borrows, include_ordinary)) |hit| return hit;
                }
                return null;
            },
            .array_literal => |lit| {
                for (lit.elements) |elem| {
                    if (try self.arenaFlowScan(elem, scope, include_borrows, include_ordinary)) |hit| return hit;
                }
                return null;
            },
            .repeat_array_literal => |lit| return self.arenaFlowScan(lit.value, scope, include_borrows, include_ordinary),
            .cast_expr => |c| return self.arenaFlowScan(c.expr, scope, include_borrows, include_ordinary),
            .try_expr => |t| return self.arenaFlowScan(t.expr, scope, include_borrows, include_ordinary),
            .await_expr => |a| return self.arenaFlowScan(a.expr, scope, include_borrows, include_ordinary),
            .if_expr => |ife| {
                if (try self.arenaFlowScanBlockTail(ife.then_block, scope, include_borrows, include_ordinary)) |hit| return hit;
                if (ife.else_block) |else_block| {
                    if (try self.arenaFlowScanBlockTail(else_block, scope, include_borrows, include_ordinary)) |hit| return hit;
                }
                return null;
            },
            .match_expr => |mat| {
                for (mat.cases) |case| {
                    if (try self.arenaFlowScanBlockTail(case.body, scope, include_borrows, include_ordinary)) |hit| return hit;
                }
                return null;
            },
            .unsafe_expr => |ue| {
                if (try self.arenaFlowScanBlockTail(ue.body, scope, include_borrows, include_ordinary)) |hit| return hit;
                return null;
            },
            .switch_expr => |swe| {
                for (swe.cases) |case| {
                    if (try self.arenaFlowScanBlockTail(case.body, scope, include_borrows, include_ordinary)) |hit| return hit;
                }
                return null;
            },
            .block_stmt => |blk| return self.arenaFlowScanBlockTail(blk.body, scope, include_borrows, include_ordinary),
            .arena_stmt => |a| return self.arenaFlowScanBlockTail(a.body, scope, include_borrows, include_ordinary),
            else => return null,
        }
    }

    fn arenaFlowScanBlockTail(self: *TypeChecker, body: []const *ast.Node, scope: *Scope, include_borrows: bool, include_ordinary: bool) TypeError!?ArenaFlowHit {
        if (body.len == 0) return null;
        const last = body[body.len - 1];
        return switch (last.*) {
            .expr_stmt => |e| self.arenaFlowScan(e, scope, include_borrows, include_ordinary),
            .block_stmt => |blk| self.arenaFlowScanBlockTail(blk.body, scope, include_borrows, include_ordinary),
            .arena_stmt => |a| self.arenaFlowScanBlockTail(a.body, scope, include_borrows, include_ordinary),
            else => null,
        };
    }

    /// Design section 3, R2/R3/R6: a deep value may not flow between
    /// ownership domains. `dst` is the domain of the place or binding
    /// the value flows into (0 = ordinary). Same-domain flow and
    /// fresh construction (no arena place in the value) are fine.
    fn checkArenaStoreFlow(self: *TypeChecker, value: *const ast.Node, scope: *Scope, dst: u32) TypeError!void {
        if (!self.anyArenaFrameActive()) return;
        const hit = (try self.arenaFlowScan(value, scope, false, true)) orelse return;
        if (hit.domain == dst) return;
        if (dst == 0) {
            self.setError("ArenaEscape: value `{s}` is owned by arena domain #{} and cannot be stored into the ordinary domain; the arena block exit reclaims that memory in bulk - store a clone() instead", .{ hit.place_desc, hit.domain });
            return TypeError.CompileError;
        }
        if (hit.domain == 0) {
            self.setError("ArenaDomain: cannot move ordinary-domain value `{s}` into arena domain #{}: its sub-allocations live outside the arena and the block exit would never release them - construct it inside the block, or clone it in", .{ hit.place_desc, dst });
            return TypeError.CompileError;
        }
        self.setError("ArenaDomain: cannot move value `{s}` from arena domain #{} into arena domain #{}: nested arena blocks are independent ownership domains - clone across the boundary", .{ hit.place_desc, hit.domain, dst });
        return TypeError.CompileError;
    }

    /// Escape route 1 (return): nothing arena-owned may leave through
    /// a return, including .buffer roots (Jev U3 = A: clone-only) and
    /// borrows of arena places (they would dangle at block exit).
    fn checkArenaReturnFlow(self: *TypeChecker, value: *const ast.Node, scope: *Scope) TypeError!void {
        if (!self.anyArenaFrameActive()) return;
        const hit = (try self.arenaFlowScan(value, scope, true, false)) orelse return;
        self.setError("ArenaEscape: return would move arena-owned value `{s}` (arena domain #{}) out of its arena block; the block exit reclaims that memory in bulk - return a clone() instead", .{ hit.place_desc, hit.domain });
        return TypeError.CompileError;
    }

    /// Escape route 3 (by-value call argument): an arena-owned deep
    /// value may only be passed by borrow; a by-value pass moves it
    /// into the callee, whose scope exit would drop arena memory.
    /// Inside a go-spawn call the same fact is reported in the
    /// goroutine category (design section 4: separate diagnostic
    /// category for the goroutine boundary).
    fn checkArenaMoveArg(self: *TypeChecker, arg: *const ast.Node, arg_ty: *ast.Type, scope: *Scope, call_name: []const u8, receiver_domain: ?u32) TypeError!void {
        if (!self.anyArenaFrameActive()) return;
        if (arg.* == .borrow_expr) return;
        const plan = try self.planValueDrop(arg_ty);
        if (plan.kind() == .none) return;
        const hit = (try self.arenaFlowScan(arg, scope, false, false)) orelse return;
        // Intra-domain transfer: a method call on an arena-owned
        // receiver (e.g. `v.push(elem)` with both in the same arena)
        // keeps the value inside its domain — the container is
        // itself an arena root. Only transfers OUT of the domain
        // (free functions, ordinary receivers, spawned calls) escape.
        if (receiver_domain) |rd| {
            if (rd != 0 and rd == hit.domain) return;
        }
        if (self.arena_in_go_call) {
            self.setError("ArenaGoroutine: arena-owned value `{s}` (arena domain #{}) cannot be passed to spawned function `{s}`: arena values must not cross a goroutine boundary - clone the value out of the arena first", .{ hit.place_desc, hit.domain, call_name });
            return TypeError.CompileError;
        }
        self.setError("ArenaEscape: arena-owned value `{s}` (arena domain #{}) may only be passed by borrow; passing it by value to `{s}` would move it out of its arena domain", .{ hit.place_desc, hit.domain, call_name });
        return TypeError.CompileError;
    }

    /// Escape routes 5/6 shared fact (channel send): an arena-owned
    /// deep value may not be sent on a channel — the receiver runs in
    /// another goroutine and the sender's block exit reclaims the
    /// memory (design section 4).
    fn checkArenaChanSend(self: *TypeChecker, value: *const ast.Node, value_ty: *ast.Type, scope: *Scope) TypeError!void {
        if (!self.anyArenaFrameActive()) return;
        const plan = try self.planValueDrop(value_ty);
        if (plan.kind() == .none) return;
        const hit = (try self.arenaFlowScan(value, scope, false, false)) orelse return;
        self.setError("ArenaGoroutine: arena-owned value `{s}` (arena domain #{}) cannot be sent on a channel: arena values must not cross a goroutine boundary - clone the value out of the arena first", .{ hit.place_desc, hit.domain });
        return TypeError.CompileError;
    }

    /// Escape route 4 (closure capture): a closure referencing an
    /// arena root may escape the block, so the root's memory could
    /// outlive its domain. The literal body is scanned for uses of
    /// each visible arena root's name; the literal's own parameters
    /// shadow outer names. (A same-named binding declared inside the
    /// body also shadows, so for those rare shapes the scan is
    /// conservative in the safe direction.)
    fn checkArenaClosureCapture(self: *TypeChecker, lit: ast.ClosureLiteral, scope: *Scope) TypeError!void {
        if (!self.anyArenaFrameActive()) return;
        var curr: ?*Scope = scope;
        while (curr) |frame| : (curr = frame.parent) {
            var iter = frame.symbols.iterator();
            while (iter.next()) |entry| {
                if (entry.value_ptr.arena_domain == 0) continue;
                const name = entry.key_ptr.*;
                var shadowed = false;
                for (lit.params) |p| {
                    if (std.mem.eql(u8, p.name, name)) {
                        shadowed = true;
                        break;
                    }
                }
                if (shadowed) continue;
                if (self.arenaNodeUsesRoot(lit.body, name)) {
                    self.setError("ArenaEscape: closure captures arena-owned binding `{s}`; a closure may escape its arena block, so arena values must not be captured - pass the data in as a parameter, or clone it", .{name});
                    return TypeError.CompileError;
                }
            }
        }
    }

    fn arenaNodeUsesRoot(self: *TypeChecker, node: *const ast.Node, name: []const u8) bool {
        switch (node.*) {
            .identifier => |ident| return std.mem.eql(u8, ident, name),
            .field_expr => |f| return self.arenaNodeUsesRoot(f.expr, name),
            .index_expr => |ix| return self.arenaNodeUsesRoot(ix.target, name) or self.arenaNodeUsesRoot(ix.index, name),
            .slice_expr => |s| return self.arenaNodeUsesRoot(s.target, name) or self.arenaNodeUsesRoot(s.start, name) or self.arenaNodeUsesRoot(s.end, name),
            .deref_expr => |d| return self.arenaNodeUsesRoot(d.expr, name),
            .borrow_expr => |b| return self.arenaNodeUsesRoot(b.expr, name),
            .move_expr => |m| return self.arenaNodeUsesRoot(m.expr, name),
            .cast_expr => |c| return self.arenaNodeUsesRoot(c.expr, name),
            .try_expr => |t| return self.arenaNodeUsesRoot(t.expr, name),
            .await_expr => |a| return self.arenaNodeUsesRoot(a.expr, name),
            .go_expr => |g| return self.arenaNodeUsesRoot(g.call, name),
            .binary_expr => |bin| return self.arenaNodeUsesRoot(bin.left, name) or self.arenaNodeUsesRoot(bin.right, name),
            .call_expr => |call| {
                if (call.callee) |callee| {
                    if (self.arenaNodeUsesRoot(callee, name)) return true;
                }
                for (call.args) |arg| {
                    if (self.arenaNodeUsesRoot(arg, name)) return true;
                }
                return false;
            },
            .closure_literal => |lit| {
                for (lit.params) |p| {
                    if (std.mem.eql(u8, p.name, name)) return false;
                }
                return self.arenaNodeUsesRoot(lit.body, name);
            },
            .struct_literal => |lit| {
                for (lit.fields) |field| {
                    if (self.arenaNodeUsesRoot(field.value, name)) return true;
                }
                if (lit.update_expr) |update| return self.arenaNodeUsesRoot(update, name);
                return false;
            },
            .enum_literal => |lit| {
                for (lit.fields) |field| {
                    if (self.arenaNodeUsesRoot(field.value, name)) return true;
                }
                return false;
            },
            .tuple_literal => |lit| {
                for (lit.elements) |elem| {
                    if (self.arenaNodeUsesRoot(elem, name)) return true;
                }
                return false;
            },
            .array_literal => |lit| {
                for (lit.elements) |elem| {
                    if (self.arenaNodeUsesRoot(elem, name)) return true;
                }
                return false;
            },
            .repeat_array_literal => |lit| return self.arenaNodeUsesRoot(lit.value, name),
            .if_expr => |ife| {
                if (self.arenaNodeUsesRoot(ife.cond, name)) return true;
                if (ife.let_chain) |chain| {
                    for (chain) |cond| {
                        if (self.arenaNodeUsesRoot(cond.value, name)) return true;
                    }
                }
                if (self.arenaBlockUsesRoot(ife.then_block, name)) return true;
                if (ife.else_block) |else_block| return self.arenaBlockUsesRoot(else_block, name);
                return false;
            },
            .match_expr => |mat| {
                if (self.arenaNodeUsesRoot(mat.val, name)) return true;
                for (mat.cases) |case| {
                    if (case.guard) |guard| {
                        if (self.arenaNodeUsesRoot(guard, name)) return true;
                    }
                    if (self.arenaBlockUsesRoot(case.body, name)) return true;
                }
                return false;
            },
            .switch_expr => |swe| {
                if (self.arenaNodeUsesRoot(swe.val, name)) return true;
                for (swe.cases) |case| {
                    if (self.arenaBlockUsesRoot(case.body, name)) return true;
                }
                return false;
            },
            .unsafe_expr => |ue| return self.arenaBlockUsesRoot(ue.body, name),
            .inline_asm_expr => |asm_expr| {
                for (asm_expr.operands) |operand| {
                    if (std.mem.eql(u8, operand.var_name, name)) return true;
                }
                return false;
            },
            .let_stmt => |let| return self.arenaNodeUsesRoot(let.value, name),
            .let_else_stmt => |let| return self.arenaNodeUsesRoot(let.value, name) or self.arenaBlockUsesRoot(let.else_block, name),
            .let_destructure_stmt => |let| return self.arenaNodeUsesRoot(let.value, name),
            .const_stmt => |c| return self.arenaNodeUsesRoot(c.value, name),
            .assign_stmt => |assign| return self.arenaNodeUsesRoot(assign.target, name) or self.arenaNodeUsesRoot(assign.value, name),
            .block_stmt => |blk| return self.arenaBlockUsesRoot(blk.body, name),
            .arena_stmt => |a| return self.arenaBlockUsesRoot(a.body, name),
            .expr_stmt => |e| return self.arenaNodeUsesRoot(e, name),
            .return_stmt => |ret| {
                if (ret.value) |value| return self.arenaNodeUsesRoot(value, name);
                return false;
            },
            .for_stmt => |f| {
                if (self.arenaNodeUsesRoot(f.start, name)) return true;
                if (f.end) |end| {
                    if (self.arenaNodeUsesRoot(end, name)) return true;
                }
                return self.arenaBlockUsesRoot(f.body, name);
            },
            .while_stmt => |w| return self.arenaNodeUsesRoot(w.cond, name) or self.arenaBlockUsesRoot(w.body, name),
            .defer_stmt => |d| return self.arenaNodeUsesRoot(d.call, name),
            .select_stmt => |sel| {
                for (sel.cases) |case| {
                    if (self.arenaNodeUsesRoot(case.call, name)) return true;
                    if (self.arenaBlockUsesRoot(case.body, name)) return true;
                }
                if (sel.default_body) |body| {
                    if (self.arenaBlockUsesRoot(body, name)) return true;
                }
                if (sel.timeout_expr) |te| {
                    if (self.arenaNodeUsesRoot(te, name)) return true;
                }
                if (sel.timeout_body) |body| return self.arenaBlockUsesRoot(body, name);
                return false;
            },
            .release_stmt => |rel| return std.mem.eql(u8, rel.var_name, name),
            else => return false,
        }
    }

    fn arenaBlockUsesRoot(self: *TypeChecker, body: []const *ast.Node, name: []const u8) bool {
        for (body) |stmt| {
            if (self.arenaNodeUsesRoot(stmt, name)) return true;
        }
        return false;
    }

    /// F2-A C1, design section 3 R1 wiring predicate. The handle-
    /// domain replace criterion (crash-A batch) resolves a candidate
    /// source place per assignment node; this batch records the
    /// source/target domain pair of every assignment checked while
    /// an arena frame is active, and this predicate is the
    /// conjunction the replace criterion adds:
    /// `domain(source) == domain(target)`. The design's second
    /// disjunct (`or plan == .none`) needs no code here: replace only
    /// ever annotates buffer/deep_vec targets, so a .none-typed value
    /// never reaches the conjunction. Wired in walkTaintAssign:
    /// after the candidate source is resolved and before the
    /// assign_replace_src annotation is recorded, the annotation is
    /// gated on this predicate. (The domain pairs are complete by
    /// then: checkBlock records them in the main check pass before
    /// computeDropTaint walks the body.) The same rule is also
    /// enforced directly in the main check pass
    /// (checkArenaAssignFlow below), which rejects cross-domain
    /// assignments outright.
    pub fn arenaReplaceConjunction(self: *TypeChecker, node: *const ast.Node) bool {
        const pair = self.arena_assign_domains.get(node) orelse return true;
        const src = pair.src orelse return true;
        return src == pair.dst;
    }

    fn checkArenaAssignFlow(self: *TypeChecker, node: *const ast.Node, target: *const ast.Node, value: *const ast.Node, scope: *Scope) TypeError!void {
        if (!self.anyArenaFrameActive()) return;
        const dst = self.arenaPlaceDomainOf(target, scope) orelse self.currentArenaDomain();
        const src = self.arenaPlaceDomainOf(value, scope);
        self.arena_assign_domains.put(node, .{ .src = src, .dst = dst }) catch return TypeError.OutOfMemory;
        try self.checkArenaStoreFlow(value, scope, dst);
    }

    fn internDropPlan(self: *TypeChecker, plan: lowering_rules.DropPlan) TypeError!*const lowering_rules.DropPlan {
        const ptr = self.allocator.create(lowering_rules.DropPlan) catch return TypeError.OutOfMemory;
        ptr.* = plan;
        return ptr;
    }

    /// Does the SA-text ABI heap-allocate a value of this type? Scalar
    /// primitives and exactly-one-word inline-POD structs are stored by
    /// value; every other non-opaque struct is a heap box (the value
    /// itself is the allocation even though its source-level drop plan
    /// owns no children).
    fn abiBoxesStructValue(self: *TypeChecker, ty: *const ast.Type) bool {
        if (ty.* != .user_defined) return false;
        const ud = ty.user_defined;
        if (dropPlanExcludedType(ud.name)) return false;
        const decl = self.structs.get(ud.name) orelse return false;
        if (decl.is_opaque or decl.is_union) return false;
        return !lowering_rules.structDeclIsInlinePod(decl);
    }

    /// Element plan for an ABI-boxed scalar struct: a non-`.none` plan
    /// that triggers the Vec element walker, carrying one synthetic
    /// field whose only meaning is "free the element box". The field is
    /// `.none` for SAB, which skips `.none` fields and keeps its inline
    /// representation untouched.
    fn boxedValueDropPlan(self: *TypeChecker) TypeError!*const lowering_rules.DropPlan {
        const fields = self.allocator.alloc(lowering_rules.FieldDropPlan, 1) catch return TypeError.OutOfMemory;
        fields[0] = .{ .name = "", .plan = &drop_plan_none_singleton, .own_box = true };
        return try self.internDropPlan(.{ .deep_struct = fields });
    }

    pub fn planValueDrop(self: *TypeChecker, ty: *const ast.Type) TypeError!*const lowering_rules.DropPlan {
        if (self.drop_plan_cache.get(ty)) |cached| return cached;
        if (self.drop_plan_active.contains(ty)) {
            // Recursive type: cut here. The shallow plan is cached for
            // the *referring* type by its own frame, not for `ty`.
            return &drop_plan_none_singleton;
        }
        try self.drop_plan_active.put(ty, {});
        defer _ = self.drop_plan_active.remove(ty);
        const plan = try self.computeDropPlan(ty);
        try self.drop_plan_cache.put(ty, plan);
        return plan;
    }

    fn computeDropPlan(self: *TypeChecker, ty: *const ast.Type) TypeError!*const lowering_rules.DropPlan {
        switch (ty.*) {
            .user_defined => |ud| {
                if (std.mem.eql(u8, ud.name, "String")) return &drop_plan_buffer_singleton;
                if (std.mem.eql(u8, ud.name, "Vec")) {
                    if (ud.generics.len != 1) return &drop_plan_buffer_singleton;
                    const elem_ty = ud.generics[0];
                    const elem_plan = try self.planValueDrop(elem_ty);
                    return switch (elem_plan.kind()) {
                        // DEF-DEMO-PARSE-ACCUM (CLAIMS c): a struct of
                        // scalars plans `.none` at source level, but the
                        // ABI heap-boxes every non-inline-POD struct
                        // value. Carry a synthetic own-box field so the
                        // Vec plans `.deep_vec` and codegen emits the
                        // L_DD_HEAD element loop (which frees each box).
                        // Mirrors DEF-BOXDROP (ii) for fixed-array fields.
                        .none => if (self.abiBoxesStructValue(elem_ty))
                            try self.internDropPlan(.{ .deep_vec = try self.boxedValueDropPlan() })
                        else
                            &drop_plan_buffer_singleton,
                        else => try self.internDropPlan(.{ .deep_vec = elem_plan }),
                    };
                }
                if (std.mem.eql(u8, ud.name, "GrowVec")) {
                    if (ud.generics.len != 1) return &drop_plan_buffer_growvec_singleton;
                    const elem_plan = try self.planValueDrop(ud.generics[0]);
                    return switch (elem_plan.kind()) {
                        .none => &drop_plan_buffer_growvec_singleton,
                        else => try self.internDropPlan(.{ .deep_growvec = elem_plan }),
                    };
                }
                // DEF-ARC-DROP (F1): Arc/Rc/Box are intercepted before
                // the arena registry's drop_excluded flag, which marks
                // them "has its own release machinery" -- for drop
                // elaboration that machinery is exactly what was
                // missing (counts never decremented, payloads never
                // dropped, boxes never freed). The arena criterion
                // reads only the registry `class`, never the drop
                // plan, so planning drops here leaves arena semantics
                // untouched.
                if (std.mem.eql(u8, ud.name, "Arc")) {
                    if (ud.generics.len != 1) return &drop_plan_none_singleton;
                    const payload_plan = try self.planValueDrop(ud.generics[0]);
                    return try self.internDropPlan(.{ .arc_ptr = payload_plan });
                }
                if (std.mem.eql(u8, ud.name, "Rc")) {
                    if (ud.generics.len != 1) return &drop_plan_none_singleton;
                    const payload_plan = try self.planValueDrop(ud.generics[0]);
                    return try self.internDropPlan(.{ .rc_ptr = payload_plan });
                }
                if (std.mem.eql(u8, ud.name, "Box")) {
                    if (ud.generics.len != 1) return &drop_plan_none_singleton;
                    const payload_plan = try self.planValueDrop(ud.generics[0]);
                    return try self.internDropPlan(.{ .box_ptr = payload_plan });
                }
                if (dropPlanExcludedType(ud.name)) return &drop_plan_none_singleton;
                const decl = self.structs.get(ud.name) orelse return &drop_plan_none_singleton;
                if (decl.is_opaque or decl.is_union) return &drop_plan_none_singleton;
                var fields = std.array_list.Managed(lowering_rules.FieldDropPlan).init(self.allocator);
                defer fields.deinit();
                for (decl.fields) |field| {
                    const field_ty = try self.dropPlanSubstitute(field.ty, decl.generics, ud.generics);
                    const field_plan = try self.planValueDrop(field_ty);
                    // DEF-BOXDROP (ii): a fixed-array field owns a heap
                    // buffer even though the field's own plan is .none
                    // (arrays plan .none: the buffer is the value, not
                    // a container the plan describes). Carry it in the
                    // field list with its .none plan so the struct drop
                    // recurses into it (codegen's emitStructFieldDropsText
                    // frees the buffer via emitArrayBufferDropText); SAB
                    // still skips .none fields, so its inline-array
                    // representation is untouched.
                    if (field_plan.kind() != .none or field_ty.* == .array) {
                        fields.append(.{ .name = field.name, .plan = field_plan }) catch return TypeError.OutOfMemory;
                    }
                }
                if (fields.items.len == 0) return &drop_plan_none_singleton;
                const owned = fields.toOwnedSlice() catch return TypeError.OutOfMemory;
                return try self.internDropPlan(.{ .deep_struct = owned });
            },
            else => return &drop_plan_none_singleton,
        }
    }

    /// Substitute a generic struct decl's type parameters with the
    /// instantiation's arguments. Returns `ty` unchanged when nothing
    /// matches; allocates only along changed paths.
    fn dropPlanSubstitute(self: *TypeChecker, ty: *const ast.Type, params: []const []const u8, args: []const *ast.Type) TypeError!*ast.Type {
        if (params.len == 0 or params.len != args.len) return @constCast(ty);
        switch (ty.*) {
            .user_defined => |ud| {
                if (ud.generics.len == 0) {
                    for (params, args) |param, arg| {
                        if (std.mem.eql(u8, ud.name, param)) return @constCast(arg);
                    }
                    return @constCast(ty);
                }
                var changed = false;
                const new_generics = self.allocator.alloc(*ast.Type, ud.generics.len) catch return TypeError.OutOfMemory;
                for (ud.generics, 0..) |g, i| {
                    new_generics[i] = try self.dropPlanSubstitute(g, params, args);
                    if (new_generics[i] != g) changed = true;
                }
                if (!changed) return @constCast(ty);
                const out = self.allocator.create(ast.Type) catch return TypeError.OutOfMemory;
                out.* = .{ .user_defined = .{ .name = ud.name, .generics = new_generics } };
                return out;
            },
            .pointer => |inner| {
                const sub = try self.dropPlanSubstitute(inner, params, args);
                if (sub == inner) return @constCast(ty);
                const out = self.allocator.create(ast.Type) catch return TypeError.OutOfMemory;
                out.* = .{ .pointer = sub };
                return out;
            },
            .borrow => |inner| {
                const sub = try self.dropPlanSubstitute(inner, params, args);
                if (sub == inner) return @constCast(ty);
                const out = self.allocator.create(ast.Type) catch return TypeError.OutOfMemory;
                out.* = .{ .borrow = sub };
                return out;
            },
            else => return @constCast(ty),
        }
    }

    // ---- DEF deep-drop batch: codegen query helpers ----

    pub fn assignDropMode(self: *TypeChecker, node: *const ast.Node) ?AssignDropMode {
        return self.assign_drop_old.get(node);
    }

    /// DEF deep-drop crash-A: the source place expression an
    /// assignment must null after its store (replace semantics), or
    /// null when the assignment is not a place-to-place transfer of
    /// a deep handle value.
    pub fn assignReplaceSrc(self: *TypeChecker, node: *const ast.Node) ?*const ast.Node {
        return self.assign_replace_src.get(node);
    }

    /// (cxlviii) DEF-TAKE-REPLACE: the field place a let initializer took
    /// out of borrowed content, or null for an ordinary initializer.
    pub fn takeReplaceSrc(self: *TypeChecker, node: *const ast.Node) ?*const ast.Node {
        return self.take_replace_src.get(node);
    }

    /// Taint set recorded for a drop site; falls back to the
    /// whole-program union when the site has no snapshot (the union
    /// only ever over-suppresses).
    pub fn dropTaintSetAt(self: *TypeChecker, node: *const ast.Node) *const std.StringHashMap(void) {
        if (self.drop_taint_snapshots.getPtr(node)) |set| return set;
        return &self.tainted_places_union;
    }

    /// Does the taint set recorded at `node` cover `key` (the place
    /// itself, a place under it, or a place above it)?
    pub fn dropTaintAffects(self: *TypeChecker, node: *const ast.Node, key: []const u8) bool {
        const set = self.dropTaintSetAt(node);
        var iter = set.keyIterator();
        while (iter.next()) |entry| {
            if (taintKeysOverlap(entry.*, key)) return true;
        }
        return false;
    }

    fn taintKeysOverlap(a: []const u8, b: []const u8) bool {
        if (std.mem.eql(u8, a, b)) return true;
        if (taintKeyHasPrefix(a, b)) return true;
        if (taintKeyHasPrefix(b, a)) return true;
        return false;
    }

    /// Codegen drop decisions: is `key` itself tainted, or is any
    /// place under it? (Ancestor taint is ignored on purpose: a place
    /// whose parent was read out is decided at the parent's own drop
    /// site, field by field.)
    pub fn dropTaintCoversAt(self: *TypeChecker, node: ?*const ast.Node, key: []const u8) bool {
        const set = if (node) |n| self.dropTaintSetAt(n) else &self.tainted_places_union;
        var iter = set.keyIterator();
        while (iter.next()) |entry| {
            if (std.mem.eql(u8, entry.*, key)) return true;
            if (taintKeyHasPrefix(entry.*, key)) return true;
        }
        return false;
    }

    fn taintKeyHasPrefix(key: []const u8, prefix: []const u8) bool {
        if (key.len <= prefix.len) return false;
        if (!std.mem.startsWith(u8, key, prefix)) return false;
        const next = key[prefix.len];
        return next == '.' or next == '[';
    }

    /// SEC-LEAK (cxxxiv): exact-key ownership coverage. Unlike
    /// dropTaintCoversAt (which treats a tainted sub-place such as
    /// `v.0` as covering the whole `v`), this only answers true when
    /// the whole place `key` itself was moved out. A value element read
    /// is a borrow -- it taints `v.0` but never transfers `v`'s element
    /// buffers -- so it must not discharge the deep-release obligation
    /// of a Vec whose elements own buffers.
    pub fn dropTaintCoversExactAt(self: *TypeChecker, node: ?*const ast.Node, key: []const u8) bool {
        const set = if (node) |n| self.dropTaintSetAt(n) else &self.tainted_places_union;
        return set.contains(key);
    }

    /// SEC-LEAK (cxxxiv): exact-key clone coverage. Only `clone:key`
    /// itself (a clone of the whole place at a clone site) counts;
    /// `clone:key.sub` does not. Mirrors dropCloneCoversAt's set and
    /// node-identity rules.
    pub fn dropCloneCoversExactAt(self: *TypeChecker, node: ?*const ast.Node, key: []const u8) bool {
        const set = if (node) |n| self.dropTaintSetAt(n) else &self.tainted_places_union;
        var iter = set.keyIterator();
        while (iter.next()) |entry| {
            const e = entry.*;
            if (!std.mem.startsWith(u8, e, "clone:")) continue;
            if (std.mem.eql(u8, e["clone:".len..], key)) return true;
        }
        return false;
    }

    /// SEC-LEAK (cxxxiv): "elemloan:<key>" marks a place that received
    /// a SHALLOW copy of an owning Vec's element buffers (a let alias,
    /// a second aggregate-literal holder). Its container is dropped,
    /// but the element buffers belong to the original owner, so the
    /// element loop must not run here. Exact-key only; the marker
    /// rides the same per-node snapshots as the taint keys.
    pub fn dropElemLoanCoversAt(self: *TypeChecker, node: ?*const ast.Node, key: []const u8) bool {
        const set = if (node) |n| self.dropTaintSetAt(n) else &self.tainted_places_union;
        return set.contains(std.fmt.allocPrint(self.allocator, "elemloan:{s}", .{key}) catch return false);
    }

    fn addElemLoan(self: *TypeChecker, taint: *std.StringHashMap(void), key: []const u8) TypeError!void {
        const marker = std.fmt.allocPrint(self.allocator, "elemloan:{s}", .{key}) catch return TypeError.OutOfMemory;
        try self.addDropTaint(taint, marker);
    }

    /// The counterpart marker: the ORIGINAL owner of shallow-copied
    /// element buffers keeps the deep-release obligation, even though
    /// the ordinary move/clone taint would otherwise suppress it.
    pub fn dropElemLoanSrcAt(self: *TypeChecker, node: ?*const ast.Node, key: []const u8) bool {
        const set = if (node) |n| self.dropTaintSetAt(n) else &self.tainted_places_union;
        return set.contains(std.fmt.allocPrint(self.allocator, "elemloan_src:{s}", .{key}) catch return false);
    }

    fn addElemLoanSrc(self: *TypeChecker, taint: *std.StringHashMap(void), key: []const u8) TypeError!void {
        const marker = std.fmt.allocPrint(self.allocator, "elemloan_src:{s}", .{key}) catch return TypeError.OutOfMemory;
        try self.addDropTaint(taint, marker);
    }

    /// Codegen drop decisions (DEF-VECCLONE-A): was `key` cloned (not
    /// moved out) at `node`? True when a "clone:"-prefixed key for
    /// `key`, or for a place overlapping it (an ancestor cloned whole,
    /// or a sub-place cloned), is in the taint set at `node`. Mirrors
    /// dropTaintCoversAt's set/fallback; the clone keys ride the same
    /// snapshots, so the same node-identity rules apply.
    pub fn dropCloneCoversAt(self: *TypeChecker, node: ?*const ast.Node, key: []const u8) bool {
        const set = if (node) |n| self.dropTaintSetAt(n) else &self.tainted_places_union;
        var iter = set.keyIterator();
        while (iter.next()) |entry| {
            const e = entry.*;
            if (!std.mem.startsWith(u8, e, "clone:")) continue;
            if (taintKeysOverlap(e["clone:".len..], key)) return true;
        }
        return false;
    }

    // ---- DEF deep-drop batch: place-taint pass ----
    // Runs once per function/test body after checking. A place key
    // (fieldPlaceDesc form) enters the taint set when the place's owned
    // value is read out by value in a consuming position without the
    // checker consuming the place itself (field/index read-outs, the
    // P1-P5 aliasing shapes). Taint only ever suppresses or shallows
    // the new drops; snapshots are taken at every cleanup/phi node and
    // at annotated assignment nodes so codegen decides per site.

    fn taintKeyOfPlace(self: *TypeChecker, expr: *const ast.Node) ?[]const u8 {
        const place = self.placeOfExpr(expr) orelse return null;
        return self.fieldPlaceDesc(place);
    }

    /// SEC-LEAK (cxxxiv): the place key of a Vec/GrowVec whose element
    /// type owns resources (a non-.none drop plan). Only those places
    /// carry an element-release obligation that a shallow copy can
    /// accidentally discharge twice.
    fn deepPlanPlaceKey(self: *TypeChecker, expr: *const ast.Node) ?[]const u8 {
        const ty = self.expr_types.get(expr) orelse return null;
        const plan = self.planValueDrop(ty) catch return null;
        switch (plan.kind()) {
            .deep_vec, .deep_growvec => {},
            else => return null,
        }
        return self.taintKeyOfPlace(expr);
    }

    fn snapshotDropTaint(self: *TypeChecker, node: *const ast.Node, taint: *const std.StringHashMap(void)) TypeError!void {
        if (self.drop_taint_snapshots.contains(node)) return;
        var copy = std.StringHashMap(void).init(self.allocator);
        var iter = taint.keyIterator();
        while (iter.next()) |entry| {
            copy.put(entry.*, {}) catch return TypeError.OutOfMemory;
        }
        self.drop_taint_snapshots.put(node, copy) catch return TypeError.OutOfMemory;
    }

    fn addDropTaint(self: *TypeChecker, taint: *std.StringHashMap(void), key: []const u8) TypeError!void {
        taint.put(key, {}) catch return TypeError.OutOfMemory;
        self.tainted_places_union.put(key, {}) catch return TypeError.OutOfMemory;
    }

    fn clearDropTaint(taint: *std.StringHashMap(void), key: []const u8) void {
        var doomed = std.array_list.Managed([]const u8).init(taint.allocator);
        defer doomed.deinit();
        // DEF-VECCLONE-A: also clear the clone-marked form of this
        // place (and its sub-places); a reassigned place is a fresh
        // value that was never cloned.
        const clone_key = std.fmt.allocPrint(taint.allocator, "clone:{s}", .{key}) catch null;
        defer if (clone_key) |ck| taint.allocator.free(ck);
        // SEC-LEAK (cxxxiv): a reassigned place is a fresh owner; its
        // element-loan marker (if any) must not survive.
        const loan_key = std.fmt.allocPrint(taint.allocator, "elemloan:{s}", .{key}) catch null;
        defer if (loan_key) |lk| taint.allocator.free(lk);
        const loan_src_key = std.fmt.allocPrint(taint.allocator, "elemloan_src:{s}", .{key}) catch null;
        defer if (loan_src_key) |lk| taint.allocator.free(lk);
        var iter = taint.keyIterator();
        while (iter.next()) |entry| {
            var remove = std.mem.eql(u8, entry.*, key) or taintKeyHasPrefix(entry.*, key);
            if (clone_key) |ck| {
                if (std.mem.eql(u8, entry.*, ck) or taintKeyHasPrefix(entry.*, ck)) remove = true;
            }
            if (loan_key) |lk| {
                if (std.mem.eql(u8, entry.*, lk) or taintKeyHasPrefix(entry.*, lk)) remove = true;
            }
            if (loan_src_key) |lk| {
                if (std.mem.eql(u8, entry.*, lk) or taintKeyHasPrefix(entry.*, lk)) remove = true;
            }
            if (remove) doomed.append(entry.*) catch {};
        }
        for (doomed.items) |entry| {
            _ = taint.remove(entry);
        }
    }

    fn dupeDropTaint(self: *TypeChecker, taint: *const std.StringHashMap(void)) TypeError!std.StringHashMap(void) {
        var copy = std.StringHashMap(void).init(self.allocator);
        var iter = taint.keyIterator();
        while (iter.next()) |entry| {
            copy.put(entry.*, {}) catch return TypeError.OutOfMemory;
        }
        return copy;
    }

    fn unionDropTaint(dst: *std.StringHashMap(void), src: *const std.StringHashMap(void)) TypeError!void {
        var iter = src.keyIterator();
        while (iter.next()) |entry| {
            dst.put(entry.*, {}) catch return TypeError.OutOfMemory;
        }
    }

    fn computeDropTaint(self: *TypeChecker, body: []const *ast.Node) TypeError!void {
        var taint = std.StringHashMap(void).init(self.allocator);
        defer taint.deinit();
        try self.walkTaintStmts(body, &taint);
    }

    fn walkTaintStmts(self: *TypeChecker, body: []const *ast.Node, taint: *std.StringHashMap(void)) TypeError!void {
        for (body) |stmt| {
            try self.walkTaintStmt(stmt, taint);
        }
    }

    fn walkTaintStmt(self: *TypeChecker, node: *const ast.Node, taint: *std.StringHashMap(void)) TypeError!void {
        switch (node.*) {
            .let_stmt => |let| {
                // SEC-LEAK (cxxxiv): a second aggregate literal built
                // from a place that was ALREADY moved out only borrows
                // the element buffers (m75); its earlier sibling keeps
                // the obligation. Snapshot the prior taint before the
                // value walk, which taints the first move itself.
                var second_holders = std.array_list.Managed([]const u8).init(self.allocator);
                defer second_holders.deinit();
                if (let.value.* == .struct_literal) {
                    for (let.value.struct_literal.fields) |field| {
                        // Only a field source (`Hold { v: h.v }`, m75)
                        // is a second shallow holder of the same
                        // buffer. A whole-binding source
                        // (`Hold { v: v }`, m11) is a genuinely moved
                        // value and must keep its old double-free
                        // behaviour.
                        if (field.value.* != .field_expr) continue;
                        const src_key = self.deepPlanPlaceKey(field.value) orelse continue;
                        if (!taint.contains(src_key)) continue;
                        const loan_key = std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ let.name, field.name }) catch return TypeError.OutOfMemory;
                        try second_holders.append(loan_key);
                    }
                }
                try self.walkTaintExpr(let.value, true, taint, true);
                // A `let` that copies an owning Vec place takes only a
                // SHALLOW copy of the element buffers. The new binding
                // borrows those buffers (container-only drop) and the
                // source keeps the element-release obligation (m68,
                // m80).
                if (self.deepPlanPlaceKey(let.value)) |src_key| {
                    try self.addElemLoan(taint, let.name);
                    try self.addElemLoanSrc(taint, src_key);
                } else if (let.value.* == .call_expr) {
                    // Only a call that actually forwards an owning
                    // Vec argument (`keep(u)`) loans its buffers to
                    // the result binding; constructors such as
                    // `vec(...)` create fresh buffers and keep full
                    // ownership.
                    var forwards_vec = false;
                    for (let.value.call_expr.args) |arg| {
                        if (self.deepPlanPlaceKey(arg) != null) forwards_vec = true;
                    }
                    if (forwards_vec) {
                        if (self.expr_types.get(let.value)) |result_ty| {
                            const result_plan = try self.planValueDrop(result_ty);
                            switch (result_plan.kind()) {
                                .deep_vec, .deep_growvec => try self.addElemLoan(taint, let.name),
                                else => {},
                            }
                        }
                    }
                }
                for (second_holders.items) |loan_key| try self.addElemLoan(taint, loan_key);
            },
            .arena_stmt => |a| try self.walkTaintStmts(a.body, taint),
            .let_else_stmt => |let_else| {
                try self.walkTaintExpr(let_else.value, true, taint, false);
                try self.walkTaintStmts(let_else.else_block, taint);
            },
            .let_destructure_stmt => |dest| try self.walkTaintExpr(dest.value, true, taint, false),
            .const_stmt => |cst| try self.walkTaintExpr(cst.value, true, taint, false),
            .var_stmt => {},
            .assign_stmt => |assign| try self.walkTaintAssign(node, assign, taint),
            .block_stmt => |block| try self.walkTaintStmts(block.body, taint),
            .expr_stmt => |expr| try self.walkTaintExpr(expr, false, taint, false),
            .return_stmt => |ret| {
                if (ret.value) |value| try self.walkTaintExpr(value, true, taint, true);
            },
            .for_stmt => |f| {
                try self.walkTaintExpr(f.start, true, taint, false);
                if (f.end) |end| try self.walkTaintExpr(end, true, taint, false);
                var body_taint = try self.dupeDropTaint(taint);
                defer body_taint.deinit();
                try self.walkTaintStmts(f.body, &body_taint);
                try unionDropTaint(taint, &body_taint);
                // DEF loop-end drop snapshot: codegen emits the loop-body
                // cleanup at the body's last statement (loop_drop_node).
                // That node is snapshotted only if it carries a cleanup
                // list; an `if` as the last statement typically has none,
                // so the drop fell back to the program-wide union and was
                // suppressed by same-named places from other functions.
                // Snapshot the body-end taint here (first-wins, so an
                // existing snapshot is untouched).
                if (f.body.len > 0) try self.snapshotDropTaint(f.body[f.body.len - 1], &body_taint);
            },
            .while_stmt => |w| {
                try self.walkTaintExpr(w.cond, true, taint, false);
                var body_taint = try self.dupeDropTaint(taint);
                defer body_taint.deinit();
                try self.walkTaintStmts(w.body, &body_taint);
                try unionDropTaint(taint, &body_taint);
                // DEF loop-end drop snapshot: codegen emits the loop-body
                // cleanup at the body's last statement (loop_drop_node).
                // That node is snapshotted only if it carries a cleanup
                // list; an `if` as the last statement typically has none,
                // so the drop fell back to the program-wide union and was
                // suppressed by same-named places from other functions.
                // Snapshot the body-end taint here (first-wins, so an
                // existing snapshot is untouched).
                if (w.body.len > 0) try self.snapshotDropTaint(w.body[w.body.len - 1], &body_taint);
            },
            .defer_stmt => |defer_stmt| try self.walkTaintExpr(defer_stmt.call, false, taint, false),
            .select_stmt => |sel| {
                for (sel.cases) |case| {
                    try self.walkTaintExpr(case.call, false, taint, false);
                    try self.walkTaintStmts(case.body, taint);
                }
                if (sel.default_body) |body| try self.walkTaintStmts(body, taint);
                if (sel.timeout_expr) |expr| try self.walkTaintExpr(expr, true, taint, false);
                if (sel.timeout_body) |body| try self.walkTaintStmts(body, taint);
            },
            .release_stmt => |rel| {
                // An explicit release retires the binding: its taint
                // dies with it (later same-name bindings start clean).
                clearDropTaint(taint, rel.var_name);
            },
            .break_stmt, .continue_stmt => {},
            else => {},
        }
        // Snapshot AFTER the statement's own effects: codegen emits a
        // node's cleanups once the node has executed. Assignment nodes
        // snapshot themselves mid-flight (before the taint clear) and
        // are not overwritten thanks to the contains check inside.
        if (self.cleanups.contains(node) or self.phi_cleanups.contains(node)) {
            try self.snapshotDropTaint(node, taint);
        }
    }

    /// DEF deep-drop crash-A: is the root of this place spine owned
    /// (so the place can be written back to)? The spine bottoms out
    /// at an identifier whose type is not borrow-like; raw-pointer
    /// deref steps count as owned (the pointer is an owned value
    /// held in an owned place, and assignment through it is a
    /// transfer -- the crash-A shape). A borrow expression or a
    /// borrow-typed binding at the bottom, or a non-place bottom
    /// (call result), is not owned.
    fn placeSpineRootOwned(self: *TypeChecker, expr: *const ast.Node) bool {
        var cur = expr;
        while (true) {
            switch (cur.*) {
                .field_expr => |f| cur = f.expr,
                .index_expr => |ix| cur = ix.target,
                .deref_expr => |d| cur = d.expr,
                .slice_expr => |s| cur = s.target,
                .move_expr => |m| cur = m.expr,
                .borrow_expr => return false,
                .identifier => {
                    const ty = self.expr_types.get(cur) orelse return false;
                    return !isBorrowLikeType(ty);
                },
                else => return false,
            }
        }
    }

    /// DEF deep-drop crash-A (replace semantics, Jev A1): decide
    /// whether an assignment's RHS is a transferable place read --
    /// a field/index/deref place (move wrappers stripped) holding a
    /// deep HANDLE value (.buffer/.deep_vec: a canonical empty
    /// handle exists to leave behind) whose root is owned and which
    /// is not the target place itself. Returns the source place
    /// expression to annotate, or null. Identifier RHS is the
    /// checker's move; borrow roots keep clone-on-extract (which
    /// only ever fires at binding points, never here); .deep_struct
    /// places have no empty value to leave behind and stay out of
    /// this batch (registered separately, Jev DS2).
    fn replaceSourceForAssign(self: *TypeChecker, value: *const ast.Node, target: *const ast.Node, target_key: ?[]const u8) TypeError!?*const ast.Node {
        // AUDIT section 4.2: the target must be a non-identifier
        // place. Identifier targets keep the existing move/clone
        // treatment and never earn a replace -- annotating one
        // would also retire the source's taint below and change
        // how codegen reads that RHS (a clone-on-extract read of
        // `z = (*src).items` degrades to an aliasing load).
        if (target.* == .identifier) return null;
        var rhs = value;
        while (rhs.* == .move_expr) rhs = rhs.move_expr.expr;
        switch (rhs.*) {
            .field_expr, .index_expr, .deref_expr => {},
            else => return null,
        }
        const rhs_ty = self.expr_types.get(rhs) orelse return null;
        const plan = try self.planValueDrop(rhs_ty);
        switch (plan.kind()) {
            .buffer, .deep_vec => {},
            else => return null,
        }
        if (!self.placeSpineRootOwned(rhs)) return null;
        const src_key = self.taintKeyOfPlace(rhs) orelse return null;
        if (target_key) |target_key_val| {
            if (std.mem.eql(u8, src_key, target_key_val)) return null;
        }
        return rhs;
    }

    fn walkTaintAssign(self: *TypeChecker, node: *const ast.Node, assign: ast.AssignStmt, taint: *std.StringHashMap(void)) TypeError!void {
        // Index sub-expressions of the target are value positions; the
        // target place spine itself is neither read nor consumed.
        try self.walkTaintTargetIndexes(assign.target, taint);
        try self.walkTaintExpr(assign.value, true, taint, assign.target.* == .identifier);

        const place_key = self.taintKeyOfPlace(assign.target);
        const target_ty = self.expr_types.get(assign.target);
        if (assign.target.* != .identifier) {
            // Field/index/deref targets: the checker guarantees the
            // root was initialized (UseBeforeInit), so an owned old
            // value exists whenever the plan is non-trivial. A
            // self-place RHS keeps its value (no annotation).
            if (target_ty) |ty| {
                const plan = try self.planValueDrop(ty);
                const same_place = if (self.taintKeyOfPlace(assign.value)) |rhs_key|
                    (place_key != null and std.mem.eql(u8, rhs_key, place_key.?))
                else
                    false;
                if (!same_place) {
                    switch (plan.kind()) {
                        .none => {},
                        .buffer, .buffer_growvec => try self.assign_drop_old.put(node, .shallow),
                        .deep_vec, .deep_growvec, .deep_struct, .arc_ptr, .rc_ptr, .box_ptr => try self.assign_drop_old.put(node, .deep),
                    }
                }
            }
        }
        // Downgrade by the taint state at the store (post-RHS): a
        // tainted leaf buffer's old value is owned by the escaped
        // alias, a tainted deep vec keeps only its shallow free; a
        // struct stays .deep and codegen decides per field from the
        // snapshot taken here.
        if (self.assign_drop_old.get(node)) |mode| {
            if (place_key) |key| {
                if (target_ty) |ty| {
                    const plan = try self.planValueDrop(ty);
                    var iter = taint.keyIterator();
                    var affected = false;
                    while (iter.next()) |entry| {
                        if (taintKeysOverlap(entry.*, key)) {
                            affected = true;
                            break;
                        }
                    }
                    if (affected) {
                        switch (plan.kind()) {
                            .buffer, .buffer_growvec => {
                                _ = self.assign_drop_old.remove(node);
                            },
                            .deep_vec, .deep_growvec => {
                                if (mode == .deep) try self.assign_drop_old.put(node, .shallow);
                            },
                            else => {},
                        }
                    }
                }
            }
            try self.snapshotDropTaint(node, taint);
        }
        // DEF deep-drop crash-A (replace semantics): a qualifying
        // place-read RHS moves OUT of its source place -- annotate
        // the source for the post-store nulling and retire its
        // taint (the place holds an empty handle from here on; the
        // snapshot above predates this on purpose, it describes the
        // target's old-value drop at this node).
        if (try self.replaceSourceForAssign(assign.value, assign.target, place_key)) |src| {
            // F2-A C1 x crash-A R1 conjunction: the replace
            // annotation (and the source taint retirement that comes
            // with it) only applies when source and target live in
            // the same ownership domain; with no recorded pair (no
            // arena frame active for this assignment) the predicate
            // is trivially true. Cross-domain deep assignments are
            // rejected outright by checkArenaAssignFlow in the main
            // check pass; this gate keeps the nulling annotation
            // consistent with that ruling.
            if (self.arenaReplaceConjunction(node)) {
                try self.assign_replace_src.put(node, src);
                if (self.taintKeyOfPlace(src)) |src_key| clearDropTaint(taint, src_key);
            }
        }
        // The stored value is exclusively owned by the place now.
        if (place_key) |key| clearDropTaint(taint, key);
    }

    fn walkTaintTargetIndexes(self: *TypeChecker, target: *const ast.Node, taint: *std.StringHashMap(void)) TypeError!void {
        switch (target.*) {
            .field_expr => |f| try self.walkTaintTargetIndexes(f.expr, taint),
            .index_expr => |ix| {
                try self.walkTaintTargetIndexes(ix.target, taint);
                try self.walkTaintExpr(ix.index, true, taint, false);
            },
            .deref_expr => |d| try self.walkTaintExpr(d.expr, false, taint, false),
            .slice_expr => |s| {
                try self.walkTaintTargetIndexes(s.target, taint);
                try self.walkTaintExpr(s.start, true, taint, false);
                try self.walkTaintExpr(s.end, true, taint, false);
            },
            else => {},
        }
    }

    /// Struct update (`{ ...base, field: v }`): the update place is
    /// read out FIELD BY FIELD, not as a whole — non-overridden
    /// fields transfer into the new struct while overridden fields
    /// keep their old value (and its drop) in the source. The
    /// whole-place consuming walk therefore records the wrong taint
    /// key: drop sites ignore ancestor taint on purpose (a parent
    /// place's drop is decided field by field), so the moved fields
    /// were dropped a second time by the source's own cleanup
    /// (struct_update_pointer_backed: VEC_FREE of the just-moved Vec,
    /// both backends). Register one taint per field whose transfer
    /// plan is a move, mirroring the classification both codegens
    /// apply in their struct-literal emitters: direct (POD) fields
    /// carry no ownership, deep-copy fields keep the source's value,
    /// and Arc/Rc fields follow maybeTaintPlace's exclusion (their
    /// read-outs are bump-compensated at the read site). Shapes the
    /// field walk cannot resolve (non-place update expression, no
    /// struct decl, unions) keep the previous whole-place walk.
    fn walkTaintStructUpdate(self: *TypeChecker, update: *const ast.Node, lit: *const ast.StructLiteral, taint: *std.StringHashMap(void)) TypeError!void {
        const place = self.placeOfExpr(update);
        const decl = self.structDeclForType(lit.ty);
        if (place == null or decl == null or decl.?.is_union) {
            try self.walkTaintExpr(update, true, taint, false);
            return;
        }
        // The spine's value sub-expressions (indexes and the like)
        // are walked without tainting the spine itself.
        try self.walkTaintExpr(update, false, taint, false);
        for (decl.?.fields) |field| {
            if (lowering_rules.structLiteralExplicitValue(lit, field.name) != null) continue;
            const plan = lowering_rules.planStructLiteralField(decl.?, lit, field) orelse continue;
            const field_is_copy_struct = lowering_rules.typeIsCopyStructFact(
                self.structDeclForType(@constCast(plan.field_ty)) != null,
                self.typeHasCopyDerive(plan.field_ty),
            );
            const transfer = lowering_rules.planStructLiteralFieldTransfer(plan, field_is_copy_struct);
            if (!transfer.isMove()) continue;
            const field_plan = try self.planValueDrop(plan.field_ty);
            switch (field_plan.kind()) {
                .none, .arc_ptr, .rc_ptr => continue,
                else => {},
            }
            const child_segs = self.allocator.alloc([]const u8, place.?.segs.len + 1) catch return TypeError.OutOfMemory;
            @memcpy(child_segs[0..place.?.segs.len], place.?.segs);
            child_segs[place.?.segs.len] = field.name;
            const key = self.fieldPlaceDesc(.{ .root = place.?.root, .segs = child_segs });
            try self.addDropTaint(taint, key);
        }
    }

    fn maybeTaintPlace(self: *TypeChecker, expr: *const ast.Node, taint: *std.StringHashMap(void), clone_site: bool) TypeError!void {
        const ty = self.expr_types.get(expr) orelse return;
        if (isBorrowLikeType(ty)) return;
        const plan = try self.planValueDrop(ty);
        if (plan.kind() == .none) return;
        // DEF-ARC-DROP: Arc/Rc read-outs are bump-compensated at the
        // read site (see the patch note); tainting them would shallow
        // the balancing husk drop and leak the count.
        if (plan.kind() == .arc_ptr or plan.kind() == .rc_ptr) return;
        // DEF-VECCLONE-A: a field read at an ownership-transfer clone
        // site is cloned by codegen (cloneBorrowedHandleFieldValue,
        // DEF-5 / DEF-AOF-EXIT69). The clone copies the container (a
        // fresh buffer) but SHARES the heap-handle elements with the
        // source: VEC_CLONE is VEC_AS_SLICE + VEC_FROM_SLICE, so the
        // element pointers are copied, not the inner values. The
        // scope-exit drop must therefore free the container (VEC_FREE)
        // but NOT recurse into the elements -- recursing double-frees
        // them against the clone's deep drop (the naive un-taint made
        // leak_clone/leak_arg/leak_ret segfault). Record the place
        // under a "clone:"-prefixed key in the same taint set, so the
        // release query can distinguish it from a transfer move
        // (plain key):
        //   plain key  -> moved out, shallow no-op drop
        //   clone: key -> cloned, container-only drop (VEC_FREE, no
        //                element loop)
        // The clone key rides the same snapshots/flow as the taint
        // (same set, same clear/union), so it survives lowerBlock node
        // replacement exactly like the taint does. Nested positions
        // (struct/tuple/array literal elements, method arguments such
        // as Vec::push, ...) store the view without cloning, so their
        // reads still taint; the clone_site flag is true only for the
        // direct value of a let / return / identifier-target assign /
        // plain-function call argument.
        if (clone_site and expr.* == .field_expr) {
            // DEF-BOXDROP (0): the "clone:" key is only for field reads
            // codegen actually clones (cloneBorrowedHandleFieldValue:
            // String / Vec / GrowVec / Arc / Rc / struct-with-owning-
            // handles). A Box field read is NOT cloned -- it aliases --
            // so it takes plain taint below: the source's drop must be
            // suppressed, else the Box cell is freed twice (Q1 probe:
            // `let c = s.b; !c;` + scope-end drop of `s` aborted with
            // rc=134, "double free detected in tcache 2", on the
            // b621487e baseline). Cloned plan kinds, by computeDropPlan:
            // .buffer (String / Vec of scalars), .deep_vec,
            // .buffer_growvec, .deep_growvec, .deep_struct. (Arc/Rc
            // already returned above.) Anything else -- notably
            // .box_ptr -- falls through to plain taint.
            switch (plan.kind()) {
                .buffer, .deep_vec, .buffer_growvec, .deep_growvec, .deep_struct => {
                    if (self.taintKeyOfPlace(expr)) |key| {
                        const clone_key = std.fmt.allocPrint(self.allocator, "clone:{s}", .{key}) catch return TypeError.OutOfMemory;
                        try self.addDropTaint(taint, clone_key);
                    }
                    return;
                },
                else => {},
            }
        }
        if (self.taintKeyOfPlace(expr)) |key| {
            try self.addDropTaint(taint, key);
        }
    }

    fn walkTaintExpr(self: *TypeChecker, node: *const ast.Node, consuming: bool, taint: *std.StringHashMap(void), clone_site: bool) TypeError!void {
        if (self.cleanups.contains(node) or self.phi_cleanups.contains(node)) {
            try self.snapshotDropTaint(node, taint);
        }
        switch (node.*) {
            .identifier, .field_expr, .index_expr, .deref_expr, .slice_expr => {
                if (consuming) try self.maybeTaintPlace(node, taint, clone_site);
                // Walk the spine's value sub-expressions (indexes,
                // deref base) without tainting the spine itself.
                switch (node.*) {
                    .field_expr => |f| try self.walkTaintExpr(f.expr, false, taint, false),
                    .index_expr => |ix| {
                        try self.walkTaintExpr(ix.target, false, taint, false);
                        try self.walkTaintExpr(ix.index, true, taint, false);
                    },
                    .deref_expr => |d| try self.walkTaintExpr(d.expr, false, taint, false),
                    .slice_expr => |s| {
                        try self.walkTaintExpr(s.target, false, taint, false);
                        try self.walkTaintExpr(s.start, true, taint, false);
                        try self.walkTaintExpr(s.end, true, taint, false);
                    },
                    else => {},
                }
            },
            .move_expr => |m| try self.walkTaintExpr(m.expr, true, taint, false),
            .borrow_expr => |b| try self.walkTaintExpr(b.expr, false, taint, false),
            .call_expr => |call| try self.walkTaintCall(call, taint),
            .binary_expr => |bin| {
                try self.walkTaintExpr(bin.left, true, taint, false);
                try self.walkTaintExpr(bin.right, true, taint, false);
            },
            .struct_literal => |lit| {
                for (lit.fields) |field| {
                    try self.walkTaintExpr(field.value, true, taint, false);
                }
                if (lit.update_expr) |update| try self.walkTaintStructUpdate(update, &lit, taint);
            },
            .enum_literal => |lit| {
                for (lit.fields) |field| {
                    try self.walkTaintExpr(field.value, true, taint, false);
                }
            },
            .tuple_literal => |lit| {
                for (lit.elements) |elem| try self.walkTaintExpr(elem, true, taint, false);
            },
            .array_literal => |lit| {
                for (lit.elements) |elem| {
                    // SEC-LEAK (cxxxiv): an array holder does not deep
                    // release its Vec elements, so a move into an
                    // array literal does not discharge the source's
                    // element-release obligation (m62).
                    if (self.deepPlanPlaceKey(elem) != null) {
                        try self.walkTaintExpr(elem, false, taint, false);
                    } else {
                        try self.walkTaintExpr(elem, true, taint, false);
                    }
                }
            },
            .repeat_array_literal => |lit| try self.walkTaintExpr(lit.value, true, taint, false),
            .if_expr => |if_expr| {
                try self.walkTaintExpr(if_expr.cond, true, taint, false);
                if (if_expr.let_chain) |chain| {
                    for (chain) |cond| try self.walkTaintExpr(cond.value, true, taint, false);
                }
                var then_taint = try self.dupeDropTaint(taint);
                defer then_taint.deinit();
                try self.walkTaintStmts(if_expr.then_block, &then_taint);
                try unionDropTaint(taint, &then_taint);
                if (if_expr.else_block) |else_block| {
                    var else_taint = try self.dupeDropTaint(taint);
                    defer else_taint.deinit();
                    try self.walkTaintStmts(else_block, &else_taint);
                    try unionDropTaint(taint, &else_taint);
                }
            },
            .match_expr => |match_expr| {
                try self.walkTaintExpr(match_expr.val, true, taint, false);
                for (match_expr.cases) |case| {
                    if (case.guard) |guard| try self.walkTaintExpr(guard, true, taint, false);
                    var case_taint = try self.dupeDropTaint(taint);
                    defer case_taint.deinit();
                    try self.walkTaintStmts(case.body, &case_taint);
                    try unionDropTaint(taint, &case_taint);
                }
            },
            .switch_expr => |switch_expr| {
                try self.walkTaintExpr(switch_expr.val, true, taint, false);
                for (switch_expr.cases) |case| {
                    try self.walkTaintStmts(case.body, taint);
                }
            },
            .closure_literal => |closure| {
                // Captures alias outer places from creation on, and the
                // body may run later: union the body's taint back.
                var body_taint = try self.dupeDropTaint(taint);
                defer body_taint.deinit();
                try self.walkTaintStmt(closure.body, &body_taint);
                try unionDropTaint(taint, &body_taint);
            },
            .try_expr => |try_expr| try self.walkTaintExpr(try_expr.expr, true, taint, false),
            .await_expr => |await_expr| try self.walkTaintExpr(await_expr.expr, true, taint, false),
            .cast_expr => |cast| try self.walkTaintExpr(cast.expr, true, taint, false),
            .go_expr => |go_expr| try self.walkTaintExpr(go_expr.call, false, taint, false),
            .unsafe_expr => |unsafe_expr| try self.walkTaintStmts(unsafe_expr.body, taint),
            else => {},
        }
    }

    fn walkTaintCall(self: *TypeChecker, call: ast.CallExpr, taint: *std.StringHashMap(void)) TypeError!void {
        if (call.callee) |callee| {
            try self.walkTaintExpr(callee, false, taint, false);
            for (call.args) |arg| try self.walkTaintExpr(arg, true, taint, false);
            return;
        }
        // Associated calls (Type::func) and calls to functions the
        // checker knows by name consume every argument by value.
        // Anything else with arguments is a method call: args[0] is the
        // receiver, a borrow position for the std containers and for
        // &self methods (a by-value self method would be under-tainted;
        // accepted residual, taint is defence-in-depth on top of the
        // checker's own move tracking).
        // DEF-VECCLONE-A: only plain-function arguments are clone
        // sites (codegen clones a field-read argument at the call
        // site). Macro arguments are inlined and may be moved,
        // Result/Option constructor payloads are moved by
        // releaseOrMarkMovedConstructorPayload, and method arguments
        // may be moved (Vec::push stores the view), so those keep
        // tainting.
        const plain_fn_callee = call.associated_target != null or
            self.funcs.contains(call.func_name) or
            self.extern_funcs.contains(call.func_name) or
            self.imported_function_signatures.contains(call.func_name);
        const known_callee = plain_fn_callee or
            self.macros.contains(call.func_name) or
            self.imported_macros.contains(call.func_name) or
            // TEXT-RESIDUAL-109 (S3 form-2): the Option/Result
            // constructor macros consume their payload by value
            // (releaseOrMarkMovedConstructorPayload in codegen), so a
            // place payload (Ok(parts.payload)) is a consuming
            // read-out and must taint the place. Without this, the
            // constructor names fell into the method-call branch and
            // arg 0 was walked as a non-consuming receiver, leaving
            // the place untainted; the owner struct's tail drop then
            // freed the payload at exit (jwt_verify_hs256 UAF).
            lowering_rules.isResultConstructorCall(call) or
            lowering_rules.isOptionSomeCall(call);
        for (call.args, 0..) |arg, i| {
            const consuming = known_callee or i != 0;
            // DEF-BOXDROP-FIX3: a field argument is a clone site only
            // when codegen will actually clone it. The call-arg clone
            // (DEF-PARALLEL / SCATTER-3) requires rootIdentifier(arg)
            // != null: a deref-rooted field (e.g. (*job).inbuf) is
            // passed raw into a by-value parameter, so the place is
            // moved out and must carry plain taint. Marking it
            // "clone:" let the assign-drop gate free a value the
            // callee returns by alias (extend-in-place), crashing
            // slaredis on the first PING (free(): invalid pointer).
            // Borrow parameters keep the "clone:" marking: the source
            // keeps its value there, so the old-value drop must fire.
            var arg_clone_site = plain_fn_callee;
            if (arg_clone_site and arg.* == .field_expr and lowering_rules.rootIdentifier(arg) == null) {
                if (self.callArgTransfersOwnership(call, i)) arg_clone_site = false;
            }
            try self.walkTaintExpr(arg, consuming, taint, arg_clone_site);
        }
    }

    /// DEF-BOXDROP-FIX3: does parameter `index` of `call` take its
    /// argument by value (transferring ownership)? Resolves the
    /// callee from the local and imported signatures; an unresolvable
    /// callee (extern, associated target, macro) returns false, which
    /// keeps the historical "clone:" marking.
    fn callArgTransfersOwnership(self: *TypeChecker, call: ast.CallExpr, index: usize) bool {
        var param: ?ast.Param = null;
        if (self.funcs.get(call.func_name)) |func| {
            if (index < func.params.len) param = func.params[index];
        } else if (self.imported_function_signatures.get(call.func_name)) |sig| {
            if (index < sig.params.len) param = sig.params[index];
        }
        const p = param orelse return false;
        const arg_ty = if (index < call.args.len) self.expr_types.get(call.args[index]) else null;
        const arg_is_copy = if (arg_ty) |ty| self.typeIsCopyValue(ty) else false;
        return lowering_rules.valueArgTransfersOwnershipFromParam(p, arg_ty, arg_is_copy);
    }

    fn fieldBorrowIsLive(self: *TypeChecker, scope: *Scope, entry: FieldBorrow) bool {
        _ = self;
        var curr: ?*Scope = scope;
        while (curr) |frame| : (curr = frame.parent) {
            if (frame == entry.def_scope) {
                if (frame.symbols.get(entry.borrower)) |sym| return sym.state == .active;
                return false;
            }
        }
        return false;
    }

    // Only distinguish local numeric values with independent storage.
    // A reference, a pointer projection, or a collection handle can still
    // designate the same storage despite different root declarations.
    fn textValueRootUid(self: *TypeChecker, scope: *Scope, name: []const u8) ?u64 {
        if (!self.check_text_outputs or self.text_probing_overload) return null;
        const sym = scope.lookup(name) orelse return null;
        if (sym.storage_external or sym.borrow_source != null) return null;
        if (self.global_scope) |globals| {
            if (globals.lookupLocal(name) == sym) return null;
        }
        const initializer = sym.init_node orelse return null;
        switch (sym.ty.*) {
            .primitive => if (!isNumericType(sym.ty) or initializer.* != .literal) return null,
            .array => |arr| if (!isNumericType(arr.elem) or initializer.* != .array_literal) return null,
            .user_defined => |ud| {
                if (initializer.* != .struct_literal or initializer.struct_literal.update_expr != null) return null;
                const decl = self.structs.get(ud.name) orelse return null;
                if (decl.fields.len == 0 or !structFieldsAllNumeric(decl)) return null;
            },
            else => return null,
        }
        return self.moveRootUid(sym);
    }

    fn separateTextBorrowRoot(self: *TypeChecker, scope: *Scope, entry: FieldBorrow) bool {
        const original = entry.value_root_uid orelse return false;
        const current = self.textValueRootUid(scope, entry.place.root) orelse return false;
        return current != original;
    }

    fn liveFieldBorrowConflict(self: *TypeChecker, scope: *Scope, place: FieldPlace) ?FieldBorrow {
        for (self.field_borrows.items) |entry| {
            if (!self.fieldBorrowIsLive(scope, entry)) continue;
            if (fieldPlacesOverlap(entry.place, place) and !self.separateTextBorrowRoot(scope, entry)) return entry;
        }
        return null;
    }

    fn rootHasLiveFieldBorrow(self: *TypeChecker, scope: *Scope, root: []const u8) ?FieldBorrow {
        for (self.field_borrows.items) |entry| {
            if (!std.mem.eql(u8, entry.place.root, root)) continue;
            if (!self.fieldBorrowIsLive(scope, entry)) continue;
            if (self.separateTextBorrowRoot(scope, entry)) continue;
            return entry;
        }
        return null;
    }

    fn dropFieldBorrowsOf(self: *TypeChecker, scope: *Scope, borrower: []const u8) void {
        // Resolve the scope that defines `borrower` from here; entries are
        // keyed by that exact frame so a shadowed name in a child scope
        // does not drop the outer borrow.
        var def_scope: ?*Scope = null;
        var curr: ?*Scope = scope;
        while (curr) |frame| : (curr = frame.parent) {
            if (frame.symbols.contains(borrower)) {
                def_scope = frame;
                break;
            }
        }
        const ds = def_scope orelse return;
        var i = self.field_borrows.items.len;
        while (i > 0) {
            i -= 1;
            const e = self.field_borrows.items[i];
            if (e.def_scope == ds and std.mem.eql(u8, e.borrower, borrower)) {
                _ = self.field_borrows.orderedRemove(i);
            }
        }
    }

    fn registerFieldBorrow(self: *TypeChecker, scope: *Scope, place: FieldPlace, borrower: []const u8) TypeError!void {
        // A rebinding can carry a loan from a different lexical frame.
        return self.registerDeclaredBorrow(scope, place, borrower, false);
    }

    fn registerDeclaredBorrow(self: *TypeChecker, scope: *Scope, place: FieldPlace, borrower: []const u8, direct: bool) TypeError!void {
        self.dropFieldBorrowsOf(scope, borrower);
        // Registration follows declaration, so a same-spelled borrower
        // could already hide the source. Never infer an id in that case.
        const uid = if (direct and !std.mem.eql(u8, place.root, borrower)) self.textValueRootUid(scope, place.root) else null;
        self.field_borrows.append(.{ .place = place, .borrower = borrower, .def_scope = scope, .value_root_uid = uid }) catch return TypeError.OutOfMemory;
    }

    // ---- SEG93: per-field move tracking (option A, Rust partial moves) ----

    /// True when `place` overlaps any already-moved place of the same
    /// root binding. Overlap covers the moved field itself, its
    /// ancestors (whole-owner use after a partial move) and its
    /// descendants (use of a sub-field of a moved struct). Disjoint
    /// siblings do not overlap, so they stay usable.
    fn fieldPlaceConsumed(self: *TypeChecker, scope: *Scope, place: FieldPlace) bool {
        const sym = scope.lookup(place.root) orelse return false;
        for (self.field_moves.items) |entry| {
            if (entry.root_uid != sym.uid) continue;
            if (fieldPlacesOverlap(entry.place, place)) return true;
        }
        return false;
    }

    /// Give a binding a uid the first time it takes part in place-move
    /// tracking. The uid lives in the Symbol value, so it survives a
    /// scope-map reallocation and still distinguishes shadowed names.
    fn moveRootUid(self: *TypeChecker, sym: *Symbol) u64 {
        if (sym.uid == 0) {
            sym.uid = self.next_symbol_uid;
            self.next_symbol_uid += 1;
        }
        return sym.uid;
    }

    /// (cxlviii) DEF-TAKE-REPLACE: assigning into a place reinitializes
    /// it. After an owned handle was taken from a field slot, a fresh
    /// store (`(*req).replies = Vec::new()`) restores a fully initialized
    /// value, so the slot must no longer count as consumed. This is the
    /// write-side half of iron rule 1; reads of a genuinely moved field
    /// (with no intervening store) are still rejected loudly.
    fn clearFieldMovesForPlace(self: *TypeChecker, scope: *Scope, place: FieldPlace) void {
        const sym = scope.lookup(place.root) orelse return;
        const uid = self.moveRootUid(sym);
        var i: usize = 0;
        while (i < self.field_moves.items.len) {
            const entry = self.field_moves.items[i];
            if (entry.root_uid == uid and fieldPlacesOverlap(entry.place, place)) {
                _ = self.field_moves.orderedRemove(i);
            } else {
                i += 1;
            }
        }
    }

    fn registerFieldMove(self: *TypeChecker, scope: *Scope, place: FieldPlace, moved_by: []const u8) TypeError!void {
        const sym = scope.lookup(place.root) orelse return;
        try self.checkTextCaptureMove(scope, place, sym, moved_by);
        const uid = self.moveRootUid(sym);
        self.pending_field_moves.append(.{ .place = place, .root_uid = uid, .moved_by = moved_by }) catch return TypeError.OutOfMemory;
    }

    /// Commit the current call's staged moves. Called after that call's
    /// argument expressions have been type-checked.
    fn flushFieldMoves(self: *TypeChecker, start: usize) TypeError!void {
        // A nested argument call owns only its suffix. Its committed
        // places become visible to the caller, but it must neither retire
        // nor expose pending moves belonging to the surrounding call.
        const batch = self.pending_field_moves.items[start..];
        for (batch) |entry| {
            for (self.field_moves.items) |other| {
                if (entry.root_uid != other.root_uid or !fieldPlacesOverlap(entry.place, other.place)) continue;
                self.setError("UseAfterMove: call to {s} cannot transfer {s}, already moved by {s}", .{ entry.moved_by, self.fieldPlaceDesc(entry.place), other.moved_by });
                return TypeError.UseAfterMove;
            }
        }
        // Never discard ownership information on allocation failure.
        try self.field_moves.appendSlice(batch);
        self.pending_field_moves.shrinkRetainingCapacity(start);
    }

    /// SEG1 (cxxxvii): commit a sub-position move immediately. Aggregate
    /// literal construction and let bindings have no call-argument staging
    /// phase, so their moves go straight into the committed set.
    fn commitFieldMove(self: *TypeChecker, scope: *Scope, place: FieldPlace, moved_by: []const u8) TypeError!void {
        const sym = scope.lookup(place.root) orelse return;
        try self.checkTextCaptureMove(scope, place, sym, moved_by);
        const uid = self.moveRootUid(sym);
        self.field_moves.append(.{ .place = place, .root_uid = uid, .moved_by = moved_by }) catch return TypeError.OutOfMemory;
    }

    /// SEG1 (cxxxvii): record a by-value move of a sub-position -- a
    /// struct field, nested field, tuple element or array element -- into
    /// an aggregate literal or a let binding.
    ///
    /// The checker already tracked whole-binding moves and places passed
    /// as call arguments (which is why `take(h.v)` was rejected with a
    /// full path diagnostic), but the aggregate-literal construction path
    /// never fed the place tracker. A field moved into `Hold { v: h.v }`
    /// or `(h.v, 42)` was therefore still readable afterwards; check and
    /// build passed and the later read dereferenced freed storage.
    ///
    /// Ownership-carrying values are moves. Copy / borrow-like values and
    /// freshly constructed values have no source place to consume.
    /// 50156 A1: a Vec / GrowVec index whole-element read consumes that
    /// index place exactly like an array element (the former clone
    /// exemption is removed); a second take of the same index place is
    /// UseAfterMove. Out of borrowed content an index place is a take
    /// (see below), while a pure field place keeps the strict rejection.
    fn consumeAggregatePlace(
        self: *TypeChecker,
        scope: *Scope,
        value: *const ast.Node,
        value_ty: *const ast.Type,
        moved_by: []const u8,
    ) TypeError!void {
        if (!self.literalFieldOwnsHandles(value_ty, 0)) return;
        if (!nodeHasPlaceShape(value)) return;
        const place = self.placeOfExpr(value) orelse {
            self.setError("FieldMoveUnmodelledPlace: {s} receives a place whose projection cannot be modelled precisely; refusing to accept a possibly-untracked by-value field move", .{moved_by});
            return TypeError.CompileError;
        };
        // Whole-root transfers keep the existing symbol-level machinery
        // (struct literals already call consumeBinding for those).
        if (place.segs.len == 0) return;
        if (self.fieldPlaceConsumed(scope, place)) {
            self.setError("UseAfterMove: field `{s}` was already moved by value and cannot be moved into {s}", .{ self.fieldPlaceDesc(place), moved_by });
            return TypeError.UseAfterMove;
        }
        if (scope.lookup(place.root)) |sym| {
            if (isBorrowLikeType(sym.ty)) {
                // 50156 A1: an index whole-element place (or any place
                // carrying an index segment) out of borrowed content is
                // a take, not a move out from under the borrow: the slot
                // is refilled with a fresh empty handle by codegen, so
                // the place is NOT recorded as consumed; recording
                // take_replace_src keeps checker, codegen and the SAB
                // mirror in agreement. A live borrow of the place still
                // rejects, and a pure field place keeps the V12 strict
                // rejection below.
                if (placeHasIndexSeg(place)) {
                    if (self.liveFieldBorrowConflict(scope, place)) |conflict| {
                        self.setError("BorrowUseAfterInvalidation: {s} moves `{s}` while `{s}` is still borrowed by `{s}`", .{ moved_by, self.fieldPlaceDesc(place), self.fieldPlaceDesc(conflict.place), conflict.borrower });
                        return TypeError.BorrowUseAfterInvalidation;
                    }
                    self.take_replace_src.put(value, value) catch return TypeError.OutOfMemory;
                    return;
                }
                self.setError("BorrowUseAfterInvalidation: {s} cannot move `{s}` out of borrowed content", .{ moved_by, self.fieldPlaceDesc(place) });
                return TypeError.BorrowUseAfterInvalidation;
            }
        }
        if (self.liveFieldBorrowConflict(scope, place)) |conflict| {
            self.setError("BorrowUseAfterInvalidation: {s} moves `{s}` while `{s}` is still borrowed by `{s}`", .{ moved_by, self.fieldPlaceDesc(place), self.fieldPlaceDesc(conflict.place), conflict.borrower });
            return TypeError.BorrowUseAfterInvalidation;
        }
        try self.commitFieldMove(scope, place, moved_by);
        // 50156 A2: an owned index-carrying place whose value has a
        // canonical empty handle (String/Vec/GrowVec) transfers by
        // true take/replace at let/const sites, exactly like the
        // borrowed-root take above and the pure-index C arm: codegen
        // refills the source slot with the empty handle, so a later
        // push writeback appends to the empty slot instead of the
        // pre-move value (u03). The consumed record above still
        // rejects plain reads of the place until a write (assign or
        // push) reinitializes it. Pure field places keep the strict
        // clone+reject discipline (V12 unchanged).
        if (placeHasIndexSeg(place) and (isStringType(value_ty) or vecElementType(value_ty) != null or lowering_rules.growVecElementType(value_ty) != null)) {
            self.take_replace_src.put(value, value) catch return TypeError.OutOfMemory;
        }
    }

    /// Borrow-fix (muse 49763): does this place path cross an index
    /// segment ("*" for a dynamic index, literal digits for a constant
    /// one)? The take/replace let exemption is narrowed to such places
    /// (t110 form3 `s.entries[e].litems`); a pure field path out of
    /// borrowed content (`opts.v.data`, V12) is a genuine move of a
    /// move-only value and falls through to the strict check, the same
    /// rule the arg and return positions enforce.
    fn placeHasIndexSeg(place: FieldPlace) bool {
        for (place.segs) |seg| {
            if (std.mem.eql(u8, seg, "*")) return true;
            if (seg.len > 0 and std.ascii.isDigit(seg[0])) {
                var all_digits = true;
                for (seg) |c| {
                    if (!std.ascii.isDigit(c)) all_digits = false;
                }
                if (all_digits) return true;
            }
        }
        return false;
    }

    /// (cxlviii) DEF-TAKE-REPLACE: a let initializer that reads an owned
    /// handle out of a field place rooted in a BORROW is legal when it is
    /// a take: the receiver gets the buffers and the field slot gets a
    /// freshly initialized empty handle. That keeps the borrowed owner
    /// whole (no dangling/partial value) instead of moving storage out
    /// from under the borrow. Owned-root field reads keep the strict
    /// Rust-style partial-move rules and their UseAfterMove diagnostics.
    ///
    /// Iron rules enforced here: (1) the source is NOT recorded as
    /// consumed, so reads/writes of the defaulted field stay legal;
    /// (2) a place already consumed by a real move, or one with a live
    /// borrow, is still rejected loudly; (3) only deep-handle field
    /// places with a fresh default value qualify.
    fn consumeLetPlace(
        self: *TypeChecker,
        scope: *Scope,
        value: *const ast.Node,
        value_ty: *const ast.Type,
        moved_by: []const u8,
    ) TypeError!void {
        var take = false;
        if (!self.literalFieldOwnsHandles(value_ty, 0) or !valueAssignableToBorrowedFieldTake(value)) {
            // fall through to strict partial-move tracking
        } else if (self.placeOfExpr(value)) |place| {
            if (place.segs.len > 0 and placeHasIndexSeg(place) and !self.fieldPlaceConsumed(scope, place) and
                self.liveFieldBorrowConflict(scope, place) == null)
            {
                if (scope.lookup(place.root)) |sym| {
                    if (isBorrowLikeType(sym.ty)) take = true;
                }
            }
        }
        if (take) {
            self.take_replace_src.put(value, value) catch return TypeError.OutOfMemory;
            return;
        }
        try self.consumeAggregatePlace(scope, value, value_ty, moved_by);
    }

    /// (cxlviii) shapes that have a canonical empty in-place default and
    /// therefore qualify for take/replace. A Copy or plain struct value
    /// and a borrowed/Copy type do not move buffers and must not earn a
    /// replacement. 50156 A2: a pure index whole-element read `v[i]` of
    /// an owning element qualifies too; consumeLetPlace still requires
    /// an index segment, an unconsumed place, no live borrow and a
    /// borrowed root before it records a take, and an owned root falls
    /// through to consumeAggregatePlace, which now consumes the index
    /// place.
    fn valueAssignableToBorrowedFieldTake(value: *const ast.Node) bool {
        return switch (value.*) {
            .field_expr, .index_expr => true,
            else => false,
        };
    }

    /// Evaluate the base of a field projection. The base is only a
    /// stepping stone to a (possibly disjoint) sibling, so the field
    /// move check is suppressed while it is checked.
    fn checkFieldBase(self: *TypeChecker, expr: *ast.Node, scope: *Scope) TypeError!*ast.Type {
        self.checking_place_base += 1;
        defer self.checking_place_base -= 1;
        return self.checkExpr(expr, scope);
    }

    /// A place that carries field/index/deref structure but cannot be
    /// modelled by `placeOfExpr` (for example a field of a call result)
    /// is an ambiguous projection. Under option A it must be rejected
    /// loudly rather than accepted silently.
    fn nodeHasPlaceShape(node: *const ast.Node) bool {
        return switch (node.*) {
            .field_expr, .index_expr, .deref_expr, .move_expr => true,
            else => false,
        };
    }

    /// The place a let/assign value borrows from, when the value is a
    /// direct borrow of a place, an alias of a tracked borrow binding,
    /// an alias of a direct borrow source, or a borrow-typed field/index
    /// extraction out of a place.
    fn borrowPlaceOfValue(self: *TypeChecker, scope: *Scope, value: *const ast.Node) ?FieldPlace {
        if (value.* == .borrow_expr) return self.placeOfExpr(value.borrow_expr.expr);
        if (value.* == .identifier) {
            for (self.field_borrows.items) |entry| {
                if (std.mem.eql(u8, entry.borrower, value.identifier) and self.fieldBorrowIsLive(scope, entry)) {
                    return entry.place;
                }
            }
            if (scope.lookup(value.identifier)) |sym| {
                if (sym.borrow_source) |src| return .{ .root = src, .segs = &.{} };
            }
            return null;
        }
        if (value.* == .field_expr or value.* == .index_expr) return self.placeOfExpr(value);
        return null;
    }

    /// Root binding of a place expression, walking deref steps too
    /// (rootIdentifier deliberately does not: `*x = v` writes through
    /// the borrow binding x).
    fn placeRootName(node: *const ast.Node) ?[]const u8 {
        return switch (node.*) {
            .identifier => |n| n,
            .field_expr => |f| placeRootName(f.expr),
            .index_expr => |ix| placeRootName(ix.target),
            .deref_expr => |d| placeRootName(d.expr),
            .borrow_expr => |b| placeRootName(b.expr),
            .move_expr => |m| placeRootName(m.expr),
            else => null,
        };
    }

    /// D8 (muse 37928): parametric per-function summary (ANALYSIS-D §5.2).
    /// One record per FuncDecl, computed once to a fixpoint over the call
    /// graph (see ensureFuncSummaries) and cached in `func_summaries`.
    /// Fields are per-parameter, parallel to FuncDecl.params:
    /// - writes_through: the body may write through this parameter
    ///   (direct assignment, an escaping reborrow, or forwarding it to a
    ///   callee parameter that may write / to an unknown callee).
    /// - return_origin: a borrow returned by this function may derive
    ///   from this parameter.
    /// - escapes: a borrow of this parameter may escape the function
    ///   (returned, stored into a field/global, forwarded to an escaping
    ///   callee parameter or an unknown callee, captured by a closure
    ///   that may escape, or passed to a spawn/go call).
    /// - no_spawn_capture: this parameter is never captured by a spawn/go
    ///   closure body, directly or through a callee.
    /// All four are may-properties (over-approximation is the sound
    /// direction); unknown shapes count as writes / escapes / captures.
    const FuncSummary = struct {
        writes_through: []bool,
        return_origin: []bool,
        escapes: []bool,
        no_spawn_capture: []bool,
    };

    /// Context threaded through the summary-aware write scan: the
    /// checker (to resolve callee declarations by name) plus the
    /// summaries of the current fixpoint iteration. Null means the
    /// pre-D8 direct scan (no summary consulted).
    const SummaryCtx = struct {
        checker: *const TypeChecker,
        summaries: *const std.AutoHashMap(*const ast.FuncDecl, FuncSummary),
        /// D10 Step 1b: the flow-insensitive alias table for the
        /// writes scan (let/const binding name -> param index,
        /// null = ambiguous). Null = the pre-D10 direct scan: bare
        /// name comparison only. The table lives in the caller's
        /// computeFuncSummaryInto frame.
        aliases: ?*const std.StringHashMap(?usize) = null,
        /// D10 Step 1b: the function's parameters, for resolving a
        /// table index back to the name nodeMayWriteThroughParam
        /// compares. Only consulted when aliases is set.
        params: []const ast.Param = &.{},
    };

    /// D8: compute (or refresh) the per-function summary cache to a
    /// fixpoint. Every function in `self.funcs` is summarized; a body-less
    /// declaration (prototype) takes the conservative top at once and never
    /// moves. In-place chaotic iteration: each bit only moves toward the
    /// conservative top (writes / origins / escapes false -> true,
    /// no_spawn_capture true -> false), so a pass with no change means
    /// stability. The pass cap (function count + 2) provably exceeds the
    /// longest call chain; hitting it forces every summary to the top
    /// rather than trusting a partial fixpoint. Slices are allocated once
    /// per function from the checker allocator (arena discipline, like the
    /// rest of the checker) and mutated in place across passes.
    fn ensureFuncSummaries(self: *TypeChecker) TypeError!void {
        var needs_rebuild = !self.func_summaries_computed or self.func_summaries_func_count != self.funcs.count();
        if (!needs_rebuild) {
            var it = self.funcs.valueIterator();
            while (it.next()) |func| {
                if (!self.func_summaries.contains(func.*)) {
                    needs_rebuild = true;
                    break;
                }
            }
        }
        if (!needs_rebuild) return;
        self.func_summaries.clearRetainingCapacity();
        self.func_summaries_computed = false;
        var fit = self.funcs.valueIterator();
        while (fit.next()) |func| {
            const n = func.*.params.len;
            const writes = try self.allocator.alloc(bool, n);
            const origins = try self.allocator.alloc(bool, n);
            const escapes = try self.allocator.alloc(bool, n);
            const no_spawn = try self.allocator.alloc(bool, n);
            if (func.*.is_decl_only) {
                @memset(writes, true);
                @memset(escapes, true);
                @memset(no_spawn, false);
                @memset(origins, func.*.ret_ty.* == .borrow);
            } else {
                @memset(writes, false);
                @memset(origins, false);
                @memset(escapes, false);
                @memset(no_spawn, true);
            }
            try self.func_summaries.put(func.*, .{
                .writes_through = writes,
                .return_origin = origins,
                .escapes = escapes,
                .no_spawn_capture = no_spawn,
            });
        }
        const cap = self.funcs.count() + 2;
        var pass: usize = 0;
        while (pass < cap) : (pass += 1) {
            var changed = false;
            var it = self.func_summaries.iterator();
            while (it.next()) |entry| {
                if (entry.key_ptr.*.is_decl_only) continue;
                changed = try self.computeFuncSummaryInto(entry.key_ptr.*, entry.value_ptr) or changed;
            }
            if (!changed) break;
        }
        if (pass >= cap) {
            var it = self.func_summaries.iterator();
            while (it.next()) |entry| {
                @memset(entry.value_ptr.writes_through, true);
                @memset(entry.value_ptr.escapes, true);
                @memset(entry.value_ptr.no_spawn_capture, false);
                @memset(entry.value_ptr.return_origin, entry.key_ptr.*.ret_ty.* == .borrow);
            }
        }
        self.func_summaries_computed = true;
        self.func_summaries_func_count = self.funcs.count();
    }

    /// D10 Step 1b: what a value expression may derive from, for the
    /// flow-insensitive writes alias table. `.param(i)` = one
    /// parameter, `.ambiguous` = the value may alias any parameter,
    /// `.none` = not a borrow of a parameter.
    const SummaryAliasSrc = union(enum) {
        none,
        ambiguous,
        param: usize,
    };

    /// D10 Step 1b: resolve a root name through the alias table
    /// (aliases first — a let binding shadows a parameter of the
    /// same name — then the parameter list), like rsa
    /// d8_resolve_name.
    fn summaryResolveAliasName(
        name: []const u8,
        aliases: *const std.StringHashMap(?usize),
        param_index: *const std.StringHashMap(usize),
    ) SummaryAliasSrc {
        if (aliases.get(name)) |aliased| {
            if (aliased) |idx| return .{ .param = idx };
            return .ambiguous;
        }
        if (param_index.get(name)) |i| return .{ .param = i };
        return .none;
    }

    /// D10 Step 1b: merge a newly observed source for a name into the
    /// alias table (rsa alias_merge同形). The table is flow-insensitive
    /// (whole body): the same name bound from two different sources is
    /// ambiguous. A binding that shadows a parameter name is ambiguous
    /// too, unless it re-derives from that same parameter. A
    /// definitely-not-a-borrow source leaves an absent name absent
    /// (absent == not a borrow), but conflicts with any earlier borrow
    /// source, which is also ambiguous.
    fn summaryAliasMerge(
        aliases: *std.StringHashMap(?usize),
        param_index: *const std.StringHashMap(usize),
        name: []const u8,
        src: SummaryAliasSrc,
    ) TypeError!void {
        var candidate: ?usize = null;
        var is_none = false;
        switch (src) {
            .param => |i| candidate = i,
            .ambiguous => candidate = null,
            .none => is_none = true,
        }
        if (param_index.get(name)) |i| {
            // Shadowing a parameter name: only a re-derivation from
            // that same parameter keeps the index.
            switch (src) {
                .param => |p| {
                    if (p == i) {
                        candidate = i;
                        is_none = false;
                    } else {
                        candidate = null;
                        is_none = false;
                    }
                },
                .ambiguous, .none => {
                    candidate = null;
                    is_none = false;
                },
            }
        }
        if (aliases.get(name)) |old| {
            if (is_none) {
                // A later non-borrow binding conflicts with the
                // earlier borrow source.
                try aliases.put(name, null);
            } else if (old != candidate) {
                try aliases.put(name, null);
            }
        } else if (!is_none) {
            try aliases.put(name, candidate);
        }
    }

    /// D10 Step 1b: the parameter a value expression may derive from,
    /// for the flow-insensitive writes alias table (see
    /// SummaryAliasSrc). Mirrors rsa alias_source: borrow / move /
    /// field / index / deref chains peel to the root name, and a call
    /// contributes its callee summary's single return origin, mapped
    /// back through the argument at that index. A borrow-returning
    /// callee with no single origin, an unresolvable callee (method /
    /// import / macro / extern), or origin arguments that disagree is
    /// Ambiguous — the conservative direction for the writes scan. A
    /// callee known not to return a borrow contributes nothing. Note
    /// the deliberate divergence from summaryPlaceRoot (which does NOT
    /// walk deref): a value origin is about what the value IS, so
    /// `&*r` is a reborrow of r, while a place root is about the
    /// stored value.
    fn summaryAliasValueOrigin(
        self: *TypeChecker,
        expr: *const ast.Node,
        aliases: *const std.StringHashMap(?usize),
        param_index: *const std.StringHashMap(usize),
    ) SummaryAliasSrc {
        switch (expr.*) {
            .identifier => |n| return summaryResolveAliasName(n, aliases, param_index),
            .field_expr => |f| return self.summaryAliasValueOrigin(f.expr, aliases, param_index),
            .index_expr => |ix| return self.summaryAliasValueOrigin(ix.target, aliases, param_index),
            .deref_expr => |d| return self.summaryAliasValueOrigin(d.expr, aliases, param_index),
            .borrow_expr => |b| return self.summaryAliasValueOrigin(b.expr, aliases, param_index),
            .move_expr => |m| return self.summaryAliasValueOrigin(m.expr, aliases, param_index),
            .call_expr => |c| {
                if (c.callee != null) return .ambiguous;
                const callee = self.funcs.get(c.func_name) orelse return .ambiguous;
                const summary = self.func_summaries.get(callee) orelse return .ambiguous;
                if (callee.ret_ty.* != .borrow) return .none;
                var found: ?usize = null;
                var any_origin = false;
                for (summary.return_origin, 0..) |is_origin, j| {
                    if (!is_origin) continue;
                    any_origin = true;
                    if (j >= c.args.len) return .ambiguous;
                    switch (self.summaryAliasValueOrigin(c.args[j], aliases, param_index)) {
                        .param => |idx| {
                            if (found) |prev| {
                                if (prev != idx) return .ambiguous;
                            } else {
                                found = idx;
                            }
                        },
                        else => return .ambiguous,
                    }
                }
                if (!any_origin) return .ambiguous;
                return .{ .param = found.? };
            },
            else => return .none,
        }
    }

    /// D10 Step 1b: build the flow-insensitive alias table for one
    /// function body (rsa build_alias_table同形): every let/const
    /// binding and every plain-identifier rebinding, mapped to the
    /// parameter its value may derive from. Bindings inside nested
    /// blocks count too (the table is whole-body). Bindings inside
    /// closure / go bodies are NOT recorded (separate scopes, like
    /// summaryRecordBinding's in_closure/in_spawn guard); match /
    /// switch / destructure pattern bindings are NOT recorded either
    /// (rsa hole (c), carried to D11 as D10-L*). The table is built in
    /// a single source-order pass: a binding whose value refers to a
    /// name bound later in the body does not resolve (same limitation
    /// as rsa).
    fn buildSummaryAliasTable(
        self: *TypeChecker,
        stmts: []const *ast.Node,
        aliases: *std.StringHashMap(?usize),
        param_index: *const std.StringHashMap(usize),
    ) TypeError!void {
        for (stmts) |stmt| {
            switch (stmt.*) {
                .let_stmt => |l| {
                    const src = self.summaryAliasValueOrigin(l.value, aliases, param_index);
                    try summaryAliasMerge(aliases, param_index, l.name, src);
                },
                .const_stmt => |c| {
                    const src = self.summaryAliasValueOrigin(c.value, aliases, param_index);
                    try summaryAliasMerge(aliases, param_index, c.name, src);
                },
                .assign_stmt => |a| {
                    if (a.target.* == .identifier) {
                        const src = self.summaryAliasValueOrigin(a.value, aliases, param_index);
                        try summaryAliasMerge(aliases, param_index, a.target.identifier, src);
                    }
                },
                else => {},
            }
            try self.buildSummaryAliasTableNode(stmt, aliases, param_index);
        }
    }

    /// D10 Step 1b: recurse into the statement lists / expressions
    /// nested inside one statement, applying the alias-table build to
    /// each (rsa build_alias_table_nested /
    /// build_alias_table_expr同形).
    fn buildSummaryAliasTableNode(
        self: *TypeChecker,
        node: *const ast.Node,
        aliases: *std.StringHashMap(?usize),
        param_index: *const std.StringHashMap(usize),
    ) TypeError!void {
        switch (node.*) {
            .let_stmt => |l| try self.buildSummaryAliasTableNode(l.value, aliases, param_index),
            .const_stmt => |c| try self.buildSummaryAliasTableNode(c.value, aliases, param_index),
            .assign_stmt => |a| {
                try self.buildSummaryAliasTableNode(a.target, aliases, param_index);
                try self.buildSummaryAliasTableNode(a.value, aliases, param_index);
            },
            .return_stmt => |r| {
                if (r.value) |v| try self.buildSummaryAliasTableNode(v, aliases, param_index);
            },
            .expr_stmt => |e| try self.buildSummaryAliasTableNode(e, aliases, param_index),
            .block_stmt => |b| try self.buildSummaryAliasTable(b.body, aliases, param_index),
            .arena_stmt => |a| try self.buildSummaryAliasTable(a.body, aliases, param_index),
            .if_expr => |e| {
                try self.buildSummaryAliasTableNode(e.cond, aliases, param_index);
                if (e.let_chain) |chain| {
                    for (chain) |cond| try self.buildSummaryAliasTableNode(cond.value, aliases, param_index);
                }
                try self.buildSummaryAliasTable(e.then_block, aliases, param_index);
                if (e.else_block) |eb| try self.buildSummaryAliasTable(eb, aliases, param_index);
            },
            .while_stmt => |w| {
                try self.buildSummaryAliasTableNode(w.cond, aliases, param_index);
                try self.buildSummaryAliasTable(w.body, aliases, param_index);
            },
            .for_stmt => |f| {
                try self.buildSummaryAliasTableNode(f.start, aliases, param_index);
                if (f.end) |e| try self.buildSummaryAliasTableNode(e, aliases, param_index);
                try self.buildSummaryAliasTable(f.body, aliases, param_index);
            },
            .let_else_stmt => |l| {
                try self.buildSummaryAliasTableNode(l.value, aliases, param_index);
                try self.buildSummaryAliasTable(l.else_block, aliases, param_index);
            },
            .let_destructure_stmt => |l| {
                try self.buildSummaryAliasTableNode(l.value, aliases, param_index);
            },
            .switch_expr => |e| {
                try self.buildSummaryAliasTableNode(e.val, aliases, param_index);
                for (e.cases) |c| {
                    try self.buildSummaryAliasTableNode(c.pattern, aliases, param_index);
                    try self.buildSummaryAliasTable(c.body, aliases, param_index);
                }
            },
            .match_expr => |e| {
                try self.buildSummaryAliasTableNode(e.val, aliases, param_index);
                for (e.cases) |c| {
                    if (c.guard) |g| try self.buildSummaryAliasTableNode(g, aliases, param_index);
                    try self.buildSummaryAliasTable(c.body, aliases, param_index);
                }
            },
            .select_stmt => |s| {
                for (s.cases) |c| {
                    try self.buildSummaryAliasTableNode(c.call, aliases, param_index);
                    try self.buildSummaryAliasTable(c.body, aliases, param_index);
                }
                if (s.default_body) |db| try self.buildSummaryAliasTable(db, aliases, param_index);
                if (s.timeout_expr) |t| try self.buildSummaryAliasTableNode(t, aliases, param_index);
                if (s.timeout_body) |tb| try self.buildSummaryAliasTable(tb, aliases, param_index);
            },
            .call_expr => |c| {
                if (c.callee) |callee| try self.buildSummaryAliasTableNode(callee, aliases, param_index);
                for (c.args) |arg| try self.buildSummaryAliasTableNode(arg, aliases, param_index);
            },
            .field_expr => |f| try self.buildSummaryAliasTableNode(f.expr, aliases, param_index),
            .index_expr => |ix| {
                try self.buildSummaryAliasTableNode(ix.target, aliases, param_index);
                try self.buildSummaryAliasTableNode(ix.index, aliases, param_index);
            },
            .slice_expr => |sl| {
                try self.buildSummaryAliasTableNode(sl.target, aliases, param_index);
                try self.buildSummaryAliasTableNode(sl.start, aliases, param_index);
                try self.buildSummaryAliasTableNode(sl.end, aliases, param_index);
            },
            .deref_expr => |d| try self.buildSummaryAliasTableNode(d.expr, aliases, param_index),
            .borrow_expr => |b| try self.buildSummaryAliasTableNode(b.expr, aliases, param_index),
            .move_expr => |m| try self.buildSummaryAliasTableNode(m.expr, aliases, param_index),
            .cast_expr => |c| try self.buildSummaryAliasTableNode(c.expr, aliases, param_index),
            .try_expr => |t| try self.buildSummaryAliasTableNode(t.expr, aliases, param_index),
            .binary_expr => |b| {
                try self.buildSummaryAliasTableNode(b.left, aliases, param_index);
                try self.buildSummaryAliasTableNode(b.right, aliases, param_index);
            },
            .struct_literal => |lit| {
                if (lit.update_expr) |u| try self.buildSummaryAliasTableNode(u, aliases, param_index);
                for (lit.fields) |fld| try self.buildSummaryAliasTableNode(fld.value, aliases, param_index);
            },
            .enum_literal => |lit| {
                for (lit.fields) |fld| try self.buildSummaryAliasTableNode(fld.value, aliases, param_index);
            },
            .tuple_literal => |t| {
                for (t.elements) |e| try self.buildSummaryAliasTableNode(e, aliases, param_index);
            },
            .array_literal => |a| {
                for (a.elements) |e| try self.buildSummaryAliasTableNode(e, aliases, param_index);
            },
            .repeat_array_literal => |a| try self.buildSummaryAliasTableNode(a.value, aliases, param_index),
            .unsafe_expr => |e| try self.buildSummaryAliasTable(e.body, aliases, param_index),
            .await_expr => |a| try self.buildSummaryAliasTableNode(a.expr, aliases, param_index),
            .defer_stmt => |d| try self.buildSummaryAliasTableNode(d.call, aliases, param_index),
            // Closure / go bodies are separate scopes: their bindings
            // are not the enclosing function's bindings.
            .closure_literal, .go_expr => {},
            else => {},
        }
    }

    /// D8: one fixpoint step for a single function: recompute its summary
    /// from the current cache and merge the result into the cached record
    /// (monotone: bits only move toward the conservative top). Returns
    /// true when any bit moved; the caller repeats passes until stable.
    fn computeFuncSummaryInto(self: *TypeChecker, func: *const ast.FuncDecl, summary: *FuncSummary) TypeError!bool {
        var changed = false;
        // D10 Step 1b: flow-insensitive alias table for the writes
        // scan (rsa build_alias_table同形), rebuilt fresh each
        // fixpoint pass from the current-round callee summaries.
        // The origin/escape walk below keeps its own source-order
        // table: the two tables are deliberately separate — the walk
        // drops an alias on assignment, which would lose writes that
        // happen after the drop.
        var param_index = std.StringHashMap(usize).init(self.allocator);
        defer param_index.deinit();
        var aliases = std.StringHashMap(?usize).init(self.allocator);
        defer aliases.deinit();
        for (func.params, 0..) |param, i| {
            try param_index.put(param.name, i);
        }
        try self.buildSummaryAliasTable(func.body, &aliases, &param_index);
        const ctx = SummaryCtx{ .checker = self, .summaries = &self.func_summaries, .aliases = &aliases, .params = func.params };
        // Writes: the summary-aware scan, per parameter.
        for (func.params, 0..) |param, i| {
            if (i >= summary.writes_through.len) break;
            if (summary.writes_through[i]) continue;
            for (func.body) |stmt| {
                if (nodeMayWriteThroughParam(stmt, param.name, ctx)) {
                    summary.writes_through[i] = true;
                    changed = true;
                    break;
                }
            }
        }
        // Origins / escapes / spawn capture: one ordered walk over the
        // body. Aliases are built as the walk goes (a use always follows
        // its binding in checkable code); an assignment to an aliased
        // name drops the alias, so later uses resolve to unknown.
        var walk = SummaryWalk{
            .checker = self,
            .summaries = &self.func_summaries,
            .summary = summary,
            .func = func,
            .returns_borrow = func.ret_ty.* == .borrow,
            .param_index = std.StringHashMap(usize).init(self.allocator),
            .aliases = std.StringHashMap(?usize).init(self.allocator),
            .not_borrow = std.StringHashMap(void).init(self.allocator),
        };
        defer walk.param_index.deinit();
        defer walk.aliases.deinit();
        defer walk.not_borrow.deinit();
        for (func.params, 0..) |param, i| {
            try walk.param_index.put(param.name, i);
        }
        for (func.body) |stmt| {
            try summaryWalkNode(stmt, &walk);
        }
        return changed or walk.changed;
    }

    /// D8: per-function walk state for the origin / escape / spawn
    /// scan. Aliases (`let`/`const` bindings resolving to one parameter)
    /// and definitely-not-a-borrow locals are built as the walk goes, in
    /// source order; an assignment to an aliased name drops the alias.
    /// `changed` records whether any cached summary bit moved (monotone).
    const SummaryWalk = struct {
        checker: *const TypeChecker,
        summaries: *const std.AutoHashMap(*const ast.FuncDecl, FuncSummary),
        summary: *FuncSummary,
        func: *const ast.FuncDecl,
        returns_borrow: bool,
        param_index: std.StringHashMap(usize),
        aliases: std.StringHashMap(?usize),
        not_borrow: std.StringHashMap(void),
        changed: bool = false,
        in_spawn: bool = false,
        in_closure: bool = false,

        /// Only parameters whose type has external storage (borrow /
        /// pointer / raw_ptr) can carry a borrow out of the frame; the
        /// origin / escape / spawn bits are meaningless for the rest.
        fn isEscapeRelevant(w: *const SummaryWalk, i: usize) bool {
            if (i >= w.func.params.len) return false;
            return typeHasExternalStorage(w.func.params[i].ty);
        }

        fn resolveName(w: *const SummaryWalk, name: []const u8) ?usize {
            if (w.param_index.get(name)) |i| return i;
            if (w.aliases.get(name)) |aliased| return aliased;
            return null;
        }

        fn setOrigin(w: *SummaryWalk, i: usize) void {
            if (!w.isEscapeRelevant(i) or i >= w.summary.return_origin.len) return;
            if (!w.summary.return_origin[i]) {
                w.summary.return_origin[i] = true;
                w.changed = true;
            }
            // A returned borrow escapes the function by definition
            // (DESIGN section 2.3: return_origin is an escape rule).
            w.setEscape(i);
        }

        fn setEscape(w: *SummaryWalk, i: usize) void {
            if (!w.isEscapeRelevant(i) or i >= w.summary.escapes.len) return;
            if (!w.summary.escapes[i]) {
                w.summary.escapes[i] = true;
                w.changed = true;
            }
        }

        fn clearNoSpawn(w: *SummaryWalk, i: usize) void {
            if (!w.isEscapeRelevant(i) or i >= w.summary.no_spawn_capture.len) return;
            if (w.summary.no_spawn_capture[i]) {
                w.summary.no_spawn_capture[i] = false;
                w.changed = true;
            }
        }

        fn markAllOrigins(w: *SummaryWalk) void {
            for (w.func.params, 0..) |_, i| w.setOrigin(i);
        }

        fn markAllEscapes(w: *SummaryWalk) void {
            for (w.func.params, 0..) |_, i| w.setEscape(i);
        }

        fn markAllNoSpawn(w: *SummaryWalk) void {
            for (w.func.params, 0..) |_, i| w.clearNoSpawn(i);
        }
    };

    /// D8: root binding of a place expression, walking borrow / move /
    /// field / index wrappers but NOT deref: `*a` is the pointee value,
    /// not the borrow `a` itself, so it must not resolve to the parameter.
    /// (Contrast placeRootName, which does walk deref.)
    fn summaryPlaceRoot(node: *const ast.Node) ?[]const u8 {
        return switch (node.*) {
            .identifier => |n| n,
            .field_expr => |f| summaryPlaceRoot(f.expr),
            .index_expr => |ix| summaryPlaceRoot(ix.target),
            .borrow_expr => |b| summaryPlaceRoot(b.expr),
            .move_expr => |m| summaryPlaceRoot(m.expr),
            else => null,
        };
    }

    /// D8: resolve a place expression to the parameter index it is rooted
    /// at (direct parameter or a let-alias of one). Null when the root is
    /// not a parameter/alias, or the alias is ambiguous.
    fn summaryResolveRoot(walk: *SummaryWalk, node: *const ast.Node) ?usize {
        const root = summaryPlaceRoot(node) orelse return null;
        return walk.resolveName(root);
    }

    /// D8: the single parameter an expression's value may derive from: a
    /// place rooted at a parameter/alias, or a call whose callee summary
    /// names exactly one return origin whose argument resolves to one
    /// parameter. Null means unknown (or not a borrow at all); callers
    /// treat null conservatively.
    fn summaryExprOrigin(walk: *SummaryWalk, expr: *const ast.Node) ?usize {
        switch (expr.*) {
            .identifier, .field_expr, .index_expr, .deref_expr, .borrow_expr, .move_expr => {
                return summaryResolveRoot(walk, expr);
            },
            .call_expr => |c| {
                const callee = walk.checker.funcs.get(c.func_name) orelse return null;
                const summary = walk.summaries.get(callee) orelse return null;
                var found: ?usize = null;
                for (summary.return_origin, 0..) |is_origin, j| {
                    if (!is_origin) continue;
                    if (j >= c.args.len) continue;
                    const p = summaryResolveRoot(walk, c.args[j]) orelse return null;
                    if (found) |prev| {
                        if (prev != p) return null;
                    } else {
                        found = p;
                    }
                }
                return found;
            },
            else => return null,
        }
    }

    /// D8: true when an expression definitely cannot be a borrow of a
    /// parameter (a literal, or arithmetic / cast / try over such
    /// values). Used to keep definitely-plain locals out of the
    /// conservative mark-all paths.
    fn summaryValueDefinitelyNotBorrow(node: *const ast.Node) bool {
        return switch (node.*) {
            .literal => true,
            .binary_expr => |b| summaryValueDefinitelyNotBorrow(b.left) and summaryValueDefinitelyNotBorrow(b.right),
            .cast_expr => |c| summaryValueDefinitelyNotBorrow(c.expr),
            .try_expr => |t| summaryValueDefinitelyNotBorrow(t.expr),
            else => false,
        };
    }

    /// D8: true when an expression value may carry a borrow of a
    /// parameter (a place, a call result, or a composite literal whose
    /// fields may). Only these shapes trigger the conservative mark-all
    /// paths when their origin cannot be resolved.
    fn summaryValueMayCarryBorrow(node: *const ast.Node) bool {
        return switch (node.*) {
            .identifier, .field_expr, .index_expr, .deref_expr, .borrow_expr, .move_expr, .call_expr, .struct_literal, .enum_literal, .tuple_literal, .array_literal => true,
            else => false,
        };
    }

    /// D8: record one let/const binding in the walk's alias table (only
    /// outside closures and spawn arguments, where bindings are scoped
    /// inside). A binding whose value resolves to one parameter aliases
    /// it; a second binding of the same name to a different origin (or
    /// to an unknown origin) makes the name ambiguous. A binding whose
    /// value definitely cannot be a borrow is recorded as such.
    fn summaryRecordBinding(walk: *SummaryWalk, name: []const u8, value: *const ast.Node) TypeError!void {
        if (walk.in_closure or walk.in_spawn) return;
        if (summaryExprOrigin(walk, value)) |p| {
            if (walk.aliases.get(name)) |prev| {
                if (prev != null and prev.? != p) try walk.aliases.put(name, null);
            } else {
                try walk.aliases.put(name, p);
            }
            return;
        }
        if (walk.aliases.contains(name)) try walk.aliases.put(name, null);
        if (summaryValueDefinitelyNotBorrow(value)) try walk.not_borrow.put(name, {});
    }

    /// D8: with a summary context, forwarding an argument to a callee
    /// counts as a write unless the callee is known and the
    /// corresponding callee parameter is provably read-only. Without a
    /// context (direct scan) every forward counts as a write. Method
    /// calls and unknown callees keep the direct rule: their names do
    /// not resolve in `funcs`, so no summary is consulted.
    fn summaryForwardIsWrite(ctx: ?SummaryCtx, call: ast.CallExpr, arg_index: usize) bool {
        const cx = ctx orelse return true;
        const callee_decl = cx.checker.funcs.get(call.func_name) orelse return true;
        const callee_summary = cx.summaries.get(callee_decl) orelse return true;
        if (arg_index >= callee_decl.params.len) return true;
        return callee_summary.writes_through[arg_index];
    }

    /// D8: true when a name may refer to one parameter (directly, or
    /// through a let-alias; an ambiguous alias may refer to any
    /// parameter). Used for the closure / spawn mention checks.
    fn summaryNameMayBeParam(walk: *SummaryWalk, name: []const u8, param_idx: usize) bool {
        if (walk.param_index.get(name)) |i| return i == param_idx;
        if (walk.aliases.get(name)) |aliased| {
            if (aliased) |idx| return idx == param_idx;
            return true; // ambiguous alias: possibly any parameter
        }
        return false;
    }

    /// D8: one pass of the origin / escape / spawn walk over a subtree.
    /// Origin and escape bits are only ever set (never cleared); the
    /// caller repeats fixpoint passes until the cached summary stops
    /// moving. Returns inside a closure body do not mark the enclosing
    /// function's return origin (they return from the closure).
    fn summaryWalkNode(node: *const ast.Node, walk: *SummaryWalk) TypeError!void {
        switch (node.*) {
            .identifier => |name| {
                if (walk.in_closure or walk.in_spawn) {
                    for (walk.func.params, 0..) |_, i| {
                        if (!walk.isEscapeRelevant(i)) continue;
                        if (summaryNameMayBeParam(walk, name, i)) {
                            walk.setEscape(i);
                            if (walk.in_spawn) walk.clearNoSpawn(i);
                        }
                    }
                }
            },
            .literal, .generic_func_ref, .break_stmt, .continue_stmt, .var_stmt => {},
            .release_stmt => {},
            .assign_stmt => |a| {
                if (a.target.* == .field_expr or a.target.* == .index_expr or a.target.* == .deref_expr) {
                    if (summaryExprOrigin(walk, a.value)) |p| {
                        walk.setEscape(p);
                    } else if (summaryValueMayCarryBorrow(a.value)) {
                        walk.markAllEscapes();
                    }
                }
                if (a.target.* == .identifier) {
                    try summaryRecordBinding(walk, a.target.identifier, a.value);
                }
                try summaryWalkNode(a.target, walk);
                try summaryWalkNode(a.value, walk);
            },
            .call_expr => |c| {
                for (c.args, 0..) |arg, j| {
                    const p = summaryResolveRoot(walk, arg) orelse continue;
                    if (!walk.isEscapeRelevant(p)) continue;
                    if (c.callee != null) {
                        walk.setEscape(p);
                        walk.clearNoSpawn(p);
                        continue;
                    }
                    const callee = walk.checker.funcs.get(c.func_name) orelse {
                        walk.setEscape(p);
                        walk.clearNoSpawn(p);
                        continue;
                    };
                    const callee_summary = walk.summaries.get(callee) orelse {
                        walk.setEscape(p);
                        walk.clearNoSpawn(p);
                        continue;
                    };
                    if (j < callee.params.len) {
                        if (callee_summary.escapes[j]) walk.setEscape(p);
                        if (!callee_summary.no_spawn_capture[j]) walk.clearNoSpawn(p);
                    } else {
                        walk.setEscape(p);
                        walk.clearNoSpawn(p);
                    }
                }
                if (c.callee) |callee_node| try summaryWalkNode(callee_node, walk);
                for (c.args) |arg| try summaryWalkNode(arg, walk);
            },
            .borrow_expr => |b| try summaryWalkNode(b.expr, walk),
            .move_expr => |m| try summaryWalkNode(m.expr, walk),
            .let_stmt => |l| {
                try summaryRecordBinding(walk, l.name, l.value);
                try summaryWalkNode(l.value, walk);
            },
            .const_stmt => |c| {
                try summaryRecordBinding(walk, c.name, c.value);
                try summaryWalkNode(c.value, walk);
            },
            .let_else_stmt => |l| {
                for (l.pattern.bindings) |b| {
                    try summaryRecordBinding(walk, b, l.value);
                }
                try summaryWalkNode(l.value, walk);
                for (l.else_block) |s| try summaryWalkNode(s, walk);
            },
            .let_destructure_stmt => |l| {
                for (l.names) |b| {
                    try summaryRecordBinding(walk, b, l.value);
                }
                if (l.rest_name) |b| try summaryRecordBinding(walk, b, l.value);
                if (l.rest_alias) |b| try summaryRecordBinding(walk, b, l.value);
                try summaryWalkNode(l.value, walk);
            },
            .expr_stmt => |e| try summaryWalkNode(e, walk),
            .return_stmt => |r| {
                if (walk.returns_borrow and !walk.in_closure) {
                    if (r.value) |v| {
                        if (summaryExprOrigin(walk, v)) |p| {
                            walk.setOrigin(p);
                        } else if (summaryValueMayCarryBorrow(v)) {
                            walk.markAllOrigins();
                        }
                    }
                }
                if (r.value) |v| try summaryWalkNode(v, walk);
            },
            .block_stmt => |b| {
                for (b.body) |s| try summaryWalkNode(s, walk);
            },
            .arena_stmt => |a| {
                for (a.body) |s| try summaryWalkNode(s, walk);
            },
            .if_expr => |e| {
                try summaryWalkNode(e.cond, walk);
                if (e.let_chain) |chain| {
                    for (chain) |cond| {
                        for (cond.pattern.bindings) |b| {
                            try summaryRecordBinding(walk, b, cond.value);
                        }
                        try summaryWalkNode(cond.value, walk);
                    }
                }
                for (e.then_block) |s| try summaryWalkNode(s, walk);
                if (e.else_block) |eb| for (eb) |s| try summaryWalkNode(s, walk);
            },
            .while_stmt => |w| {
                try summaryWalkNode(w.cond, walk);
                if (w.let_pattern) |pat| {
                    for (pat.bindings) |b| {
                        try summaryRecordBinding(walk, b, w.cond);
                    }
                }
                for (w.body) |s| try summaryWalkNode(s, walk);
            },
            .for_stmt => |f| {
                try summaryWalkNode(f.start, walk);
                if (f.end) |e| try summaryWalkNode(e, walk);
                for (f.body) |s| try summaryWalkNode(s, walk);
            },
            .select_stmt => |s| {
                for (s.cases) |c| {
                    try summaryWalkNode(c.call, walk);
                    for (c.body) |b| try summaryWalkNode(b, walk);
                }
                if (s.default_body) |db| for (db) |b| try summaryWalkNode(b, walk);
                if (s.timeout_expr) |t| try summaryWalkNode(t, walk);
                if (s.timeout_body) |tb| for (tb) |b| try summaryWalkNode(b, walk);
            },
            .switch_expr => |e| {
                try summaryWalkNode(e.val, walk);
                for (e.cases) |c| {
                    try summaryWalkNode(c.pattern, walk);
                    for (c.body) |b| try summaryWalkNode(b, walk);
                }
            },
            .match_expr => |e| {
                try summaryWalkNode(e.val, walk);
                for (e.cases) |c| {
                    for (c.pattern.bindings) |b| {
                        try summaryRecordBinding(walk, b, e.val);
                    }
                    if (c.guard) |g| try summaryWalkNode(g, walk);
                    for (c.body) |b| try summaryWalkNode(b, walk);
                }
            },
            .unsafe_expr => |e| {
                for (e.body) |s| try summaryWalkNode(s, walk);
            },
            .await_expr => |a| try summaryWalkNode(a.expr, walk),
            .inline_asm_expr => {},
            .binary_expr => |b| {
                try summaryWalkNode(b.left, walk);
                try summaryWalkNode(b.right, walk);
            },
            .field_expr => |f| try summaryWalkNode(f.expr, walk),
            .index_expr => |ix| {
                try summaryWalkNode(ix.target, walk);
                try summaryWalkNode(ix.index, walk);
            },
            .slice_expr => |sl| {
                try summaryWalkNode(sl.target, walk);
                try summaryWalkNode(sl.start, walk);
                try summaryWalkNode(sl.end, walk);
            },
            .deref_expr => |d| try summaryWalkNode(d.expr, walk),
            .cast_expr => |c| try summaryWalkNode(c.expr, walk),
            .try_expr => |t| try summaryWalkNode(t.expr, walk),
            .struct_literal => |lit| {
                if (lit.update_expr) |u| try summaryWalkNode(u, walk);
                for (lit.fields) |fld| try summaryWalkNode(fld.value, walk);
            },
            .enum_literal => |lit| {
                for (lit.fields) |fld| try summaryWalkNode(fld.value, walk);
            },
            .tuple_literal => |t| {
                for (t.elements) |e| try summaryWalkNode(e, walk);
            },
            .array_literal => |a| {
                for (a.elements) |e| try summaryWalkNode(e, walk);
            },
            .repeat_array_literal => |a| try summaryWalkNode(a.value, walk),
            .closure_literal => |c| {
                const was_closure = walk.in_closure;
                walk.in_closure = true;
                try summaryWalkNode(c.body, walk);
                walk.in_closure = was_closure;
            },
            .defer_stmt => |d| try summaryWalkNode(d.call, walk),
            .go_expr => |g| {
                const was_spawn = walk.in_spawn;
                walk.in_spawn = true;
                try summaryWalkNode(g.call, walk);
                walk.in_spawn = was_spawn;
            },
            else => {
                // Declaration shapes and anything unlisted: be
                // conservative — every escape-relevant parameter may
                // escape and be captured.
                walk.markAllEscapes();
                walk.markAllNoSpawn();
            },
        }
    }

    /// D10 Step 1b: does the root name `root` possibly denote the
    /// parameter named `name`? With an alias table the table wins (a
    /// let binding shadows a parameter of the same name); an ambiguous
    /// entry may denote any parameter. Without a table (the direct
    /// scan, ctx null) only the bare name compares.
    fn summaryRootMayBeParam(ctx: ?SummaryCtx, root: []const u8, name: []const u8) bool {
        const cx = ctx orelse return std.mem.eql(u8, root, name);
        const aliases = cx.aliases orelse return std.mem.eql(u8, root, name);
        if (aliases.get(root)) |aliased| {
            if (aliased) |idx| {
                if (idx < cx.params.len) return std.mem.eql(u8, cx.params[idx].name, name);
                return false;
            }
            return true; // ambiguous alias: possibly any parameter
        }
        return std.mem.eql(u8, root, name);
    }

    /// Conservative scan: true when a function body may write through
    /// the named parameter (direct assignment, borrow creation that can
    /// escape into another binding, or forwarding the parameter's place
    /// into any call). Unknown node shapes count as writes.
    fn nodeMayWriteThroughParam(node: *const ast.Node, name: []const u8, ctx: ?SummaryCtx) bool {
        switch (node.*) {
            .identifier, .literal => return false,
            .assign_stmt => |a| {
                if (placeRootName(a.target)) |r| {
                    if (summaryRootMayBeParam(ctx, r, name)) return true;
                }
                return nodeMayWriteThroughParam(a.target, name, ctx) or nodeMayWriteThroughParam(a.value, name, ctx);
            },
            .call_expr => |c| {
                if (c.callee) |callee| {
                    if (nodeMayWriteThroughParam(callee, name, ctx)) return true;
                }
                for (c.args, 0..) |arg, j| {
                    if (rootIdentifier(arg)) |r| {
                        if (summaryRootMayBeParam(ctx, r, name) and summaryForwardIsWrite(ctx, c, j)) return true;
                    }
                    if (nodeMayWriteThroughParam(arg, name, ctx)) return true;
                }
                return false;
            },
            .borrow_expr => |b| {
                if (placeRootName(b.expr)) |r| {
                    if (summaryRootMayBeParam(ctx, r, name)) return true;
                }
                return nodeMayWriteThroughParam(b.expr, name, ctx);
            },
            .move_expr => |m| {
                if (placeRootName(m.expr)) |r| {
                    if (summaryRootMayBeParam(ctx, r, name)) return true;
                }
                return nodeMayWriteThroughParam(m.expr, name, ctx);
            },
            .let_stmt => |l| return nodeMayWriteThroughParam(l.value, name, ctx),
            .const_stmt => |c| return nodeMayWriteThroughParam(c.value, name, ctx),
            .let_else_stmt => |l| {
                if (nodeMayWriteThroughParam(l.value, name, ctx)) return true;
                for (l.else_block) |s| {
                    if (nodeMayWriteThroughParam(s, name, ctx)) return true;
                }
                return false;
            },
            .expr_stmt => |e| return nodeMayWriteThroughParam(e, name, ctx),
            .return_stmt => |r| {
                if (r.value) |v| return nodeMayWriteThroughParam(v, name, ctx);
                return false;
            },
            .block_stmt => |b| {
                for (b.body) |s| {
                    if (nodeMayWriteThroughParam(s, name, ctx)) return true;
                }
                return false;
            },
            .if_expr => |e| {
                if (nodeMayWriteThroughParam(e.cond, name, ctx)) return true;
                for (e.then_block) |s| {
                    if (nodeMayWriteThroughParam(s, name, ctx)) return true;
                }
                if (e.else_block) |eb| {
                    for (eb) |s| {
                        if (nodeMayWriteThroughParam(s, name, ctx)) return true;
                    }
                }
                return false;
            },
            .while_stmt => |w| {
                if (nodeMayWriteThroughParam(w.cond, name, ctx)) return true;
                for (w.body) |s| {
                    if (nodeMayWriteThroughParam(s, name, ctx)) return true;
                }
                return false;
            },
            .for_stmt => |f| {
                if (nodeMayWriteThroughParam(f.start, name, ctx)) return true;
                if (f.end) |e| {
                    if (nodeMayWriteThroughParam(e, name, ctx)) return true;
                }
                for (f.body) |s| {
                    if (nodeMayWriteThroughParam(s, name, ctx)) return true;
                }
                return false;
            },
            .binary_expr => |b| return nodeMayWriteThroughParam(b.left, name, ctx) or nodeMayWriteThroughParam(b.right, name, ctx),
            .field_expr => |f| return nodeMayWriteThroughParam(f.expr, name, ctx),
            .index_expr => |ix| return nodeMayWriteThroughParam(ix.target, name, ctx) or nodeMayWriteThroughParam(ix.index, name, ctx),
            .deref_expr => |d| return nodeMayWriteThroughParam(d.expr, name, ctx),
            .cast_expr => |c| return nodeMayWriteThroughParam(c.expr, name, ctx),
            .try_expr => |t| return nodeMayWriteThroughParam(t.expr, name, ctx),
            .struct_literal => |lit| {
                if (lit.update_expr) |u| {
                    if (nodeMayWriteThroughParam(u, name, ctx)) return true;
                }
                for (lit.fields) |fld| {
                    if (nodeMayWriteThroughParam(fld.value, name, ctx)) return true;
                }
                return false;
            },
            .tuple_literal => |t| {
                for (t.elements) |e| {
                    if (nodeMayWriteThroughParam(e, name, ctx)) return true;
                }
                return false;
            },
            .array_literal => |a| {
                for (a.elements) |e| {
                    if (nodeMayWriteThroughParam(e, name, ctx)) return true;
                }
                return false;
            },
            .closure_literal => |c| return nodeMayWriteThroughParam(c.body, name, ctx),
            .defer_stmt => |d| return nodeMayWriteThroughParam(d.call, name, ctx),
            else => return true,
        }
    }

    fn paramMayBeWrittenDirect(func: *const ast.FuncDecl, param_name: []const u8) bool {
        if (func.is_decl_only) return true;
        for (func.body) |stmt| {
            if (nodeMayWriteThroughParam(stmt, param_name, null)) return true;
        }
        return false;
    }

    /// D8 (muse 37928): cached summary lookup for one parameter.
    /// Falls back to the direct scan when the callee has no cached
    /// summary (not in `funcs`, or the cache could not be computed).
    fn paramMayBeWritten(self: *TypeChecker, func: *const ast.FuncDecl, param_name: []const u8) bool {
        self.ensureFuncSummaries() catch return paramMayBeWrittenDirect(func, param_name);
        const summary = self.func_summaries.get(func) orelse return paramMayBeWrittenDirect(func, param_name);
        for (func.params, 0..) |param, i| {
            if (std.mem.eql(u8, param.name, param_name)) return summary.writes_through[i];
        }
        return paramMayBeWrittenDirect(func, param_name);
    }

    /// Pure (side-effect-free) type of a place expression, resolved
    /// from scope bindings and struct declarations only, mirroring the
    /// field/index/deref typing of checkExprImpl without running it.
    /// Returns null when the type cannot be established this way;
    /// callers must treat null as "unknown", never as a concrete type.
    fn placeExprType(self: *TypeChecker, expr: *const ast.Node, scope: *Scope) ?*ast.Type {
        switch (expr.*) {
            .identifier => |name| {
                const sym = scope.lookup(name) orelse return null;
                return sym.ty;
            },
            .move_expr => |m| return self.placeExprType(m.expr, scope),
            .field_expr => |f| {
                const target_ty = self.placeExprType(f.expr, scope) orelse return null;
                if (std.mem.eql(u8, f.field_name, "len") and isStringLikeType(target_ty)) {
                    const ty = self.allocator.create(ast.Type) catch return null;
                    ty.* = .{ .primitive = .u64 };
                    return ty;
                }
                const curr_ty = @constCast(lowering_rules.peelBorrowPointerType(target_ty));
                switch (curr_ty.*) {
                    .user_defined => {
                        const decl = self.structDeclForType(curr_ty) orelse return null;
                        if (decl.is_opaque) return null;
                        for (decl.fields) |field| {
                            if (std.mem.eql(u8, field.name, f.field_name)) return field.ty;
                        }
                        return null;
                    },
                    .tuple => |tuple| {
                        const index = std.fmt.parseInt(usize, f.field_name, 10) catch return null;
                        if (index >= tuple.elems.len) return null;
                        return tuple.elems[index];
                    },
                    else => return null,
                }
            },
            .index_expr => |ix| {
                const target_ty = self.placeExprType(ix.target, scope) orelse return null;
                if (target_ty.* == .infer) return null;
                if (hashMapTypes(target_ty)) |hm| return hm.value;
                if (btreeMapTypes(target_ty)) |bm| return bm.value;
                if (vecElementType(target_ty)) |elem_ty| return elem_ty;
                if (lowering_rules.growVecElementType(target_ty)) |elem_ty| return elem_ty;
                if (vecDequeElementType(target_ty)) |elem_ty| return elem_ty;
                if (sliceElementType(target_ty)) |elem_ty| return elem_ty;
                if (arrayType(target_ty)) |arr| return arr.elem;
                return null;
            },
            .deref_expr => |d| {
                const inner_ty = self.placeExprType(d.expr, scope) orelse return null;
                if (inner_ty.* == .infer) return null;
                return @constCast(lowering_rules.pointerOrBorrowPointee(inner_ty) orelse return null);
            },
            else => return null,
        }
    }

    /// A plain (by-value) argument whose place has a Copy type is a
    /// pure read: evaluating it produces an independent value copy, so
    /// it cannot alias or invalidate a borrow of an overlapping place
    /// taken by the same call (it is exactly the "bind the reads to
    /// locals first" form, which is legal). Only non-Copy places are
    /// true by-value moves. The Copy decision comes from the argument
    /// expression's own type so signature calls and macro calls
    /// (params == null) classify identically.
    fn plainArgIsCopyRead(self: *TypeChecker, arg: *const ast.Node, scope: *Scope) bool {
        const ty = self.placeExprType(arg, scope) orelse self.expr_types.get(arg) orelse return false;
        // (cxlviii) DEF-TAKE-REPLACE: a raw pointer / borrow field is an
        // address copy, not a move of storage. `g_poke((*job).ctx)` must
        // not mark `job.*.ctx` consumed and disable the whole owner.
        return self.isCopyByFieldOwnership(ty, 0) or isBorrowLikeType(ty);
    }

    /// A plain by-value argument is a real move only when its type is
    /// not a pure Copy read AND the emitters do not preserve the source
    /// by shallow-copying the value at the call boundary. All-scalar
    /// user structs fall in the latter class: passing `s.f` by value
    /// copies it, so the field is not Consumed. Without this guard the
    /// new field tracker would reject currently-legal scalar-struct
    /// field reads as moves.
    fn argByValueMovesPlace(self: *TypeChecker, params: ?[]const ast.Param, i: usize, arg: *const ast.Node, scope: *Scope) bool {
        // (cxlviii) DEF-TAKE-REPLACE: a plain `*T` field is an address
        // copy, not a move of storage. Passing `(*job).ctx` to a call
        // must not consume the field and invalidate the whole owner.
        const checked_ty = self.expr_types.get(arg) orelse self.placeExprType(arg, scope);
        if (checked_ty) |ct| {
            if (isBorrowLikeType(ct)) return false;
            if (ct.* == .pointer and boxInnerType(ct) == null and
                rcInnerType(ct) == null and arcInnerType(ct) == null) return false;
        }
        if (self.plainArgIsCopyRead(arg, scope)) return false;
        const ty = self.placeExprType(arg, scope) orelse return true;
        if (params) |ps| {
            if (i < ps.len and self.callArgShallowCopyPreserved(arg, ps[i], ty)) return false;
        }
        return true;
    }

    // Imported metadata indexes the declaration. In expression form the
    // first output is supplied by lowering, not by the user's first input.
    // Translate the two address masks together, only for the text path.
    fn importedCallBorrowMask(self: *TypeChecker, macro: ImportedMacro, arg_count: usize) u64 {
        const declared = macro.borrowed_arg_mask | macro.address_slot_arg_mask;
        if (!self.check_text_outputs or !lowering_rules.importedMacroUsesExpressionOutput(macro, arg_count)) return declared;
        return declared >> @intCast(macro.leading_outputs);
    }

    /// Pairwise place-overlap validation for one call's arguments.
    /// Borrowed places come from explicit borrow expressions, from
    /// plain places passed to borrow parameters (auto-borrow), or from
    /// mask-flagged macro argument slots. Overlapping borrows of
    /// prefix-related (but not identical) places are always rejected;
    /// identical places are rejected unless both corresponding
    /// parameters are provably read-only in the callee body; a borrowed
    /// place may not overlap any plain place argument either — except
    /// that a plain argument which is a by-value read of a Copy-typed
    /// place is not a move and never conflicts (see plainArgIsCopyRead);
    /// and a by-value move of a root may not happen while a field of
    /// it is borrowed by a live local.
    fn checkCallArgPlaceOverlaps(
        self: *TypeChecker,
        params: ?[]const ast.Param,
        args: []const *ast.Node,
        scope: *Scope,
        call_name: []const u8,
        callee: ?*const ast.FuncDecl,
        borrowed_mask: u64,
        macro_moves: ?[]const control_flow_rules.MacroParamConsumption,
    ) TypeError!void {
        const ArgPlace = struct { borrowed: ?FieldPlace = null, plain: ?FieldPlace = null };
        var places = std.array_list.Managed(ArgPlace).init(self.allocator);
        defer places.deinit();
        for (args, 0..) |arg, i| {
            var ap = ArgPlace{};
            var place_modelled = false;
            if (arg.* == .borrow_expr) {
                place_modelled = self.placeOfExpr(arg.borrow_expr.expr) != null;
                ap.borrowed = self.placeOfExpr(arg.borrow_expr.expr);
            } else if (self.placeOfExpr(arg)) |p| {
                place_modelled = true;
                // Match ImportedMacroCallPlan: later arguments cannot
                // inherit the final representable parameter's bit.
                var is_borrowed = (!self.check_text_outputs or i < 64) and
                    borrowed_mask & (@as(u64, 1) << @as(u6, @intCast(@min(i, 63)))) != 0;
                if (params) |ps| {
                    if (i < ps.len and (ps[i].ty.* == .borrow or ps[i].is_borrow)) is_borrowed = true;
                }
                if (is_borrowed) {
                    ap.borrowed = p;
                } else if (self.argByValueMovesPlace(params, i, arg, scope)) {
                    ap.plain = p;
                }
            }
            // SEG93 conservative fallback: a field/index/deref-shaped
            // by-value argument whose place cannot be modelled is an
            // ambiguous projection. Reject loudly with a named
            // diagnostic instead of accepting an untracked move.
            // (cxlviii) DEF-TAKE-REPLACE: a place that WAS modelled but
            // is not a by-value move (e.g. VEC_SET_LEN((*msg).bytes, 0),
            // whose arg is a live borrowed field) is not ambiguous --
            // `ap.plain == null` alone must not trip this guard.
            if (!place_modelled and ap.plain == null and arg.* != .borrow_expr and
                nodeHasPlaceShape(arg) and self.argByValueMovesPlace(params, i, arg, scope))
            {
                self.setError("FieldMoveUnmodelledPlace: call to {s} passes a place whose projection cannot be modelled precisely; refusing to accept a possibly-untracked by-value field move", .{call_name});
                return TypeError.CompileError;
            }
            places.append(ap) catch return TypeError.OutOfMemory;
        }
        // Borrowed places against live local borrows and already-moved
        // fields (a moved field may not be borrowed afterwards).
        for (places.items) |ap| {
            if (ap.borrowed) |bp| {
                if (bp.segs.len > 0 and self.fieldPlaceConsumed(scope, bp)) {
                    self.setError("UseAfterMove: borrowed place `{s}` was already moved by value", .{self.fieldPlaceDesc(bp)});
                    return TypeError.UseAfterMove;
                }
                if (self.liveFieldBorrowConflict(scope, bp)) |conflict| {
                    self.setError("BorrowConflict: call to {s} borrows `{s}` while `{s}` is still borrowed by `{s}`", .{ call_name, self.fieldPlaceDesc(bp), self.fieldPlaceDesc(conflict.place), conflict.borrower });
                    return TypeError.InvalidBorrow;
                }
            }
        }
        // Borrowed against borrowed / plain within the call.
        for (places.items, 0..) |a, i| {
            const ab = a.borrowed orelse continue;
            for (places.items, 0..) |b, j| {
                if (i == j) continue;
                if (b.borrowed) |bb| {
                    if (j < i) continue;
                    if (!fieldPlacesOverlap(ab, bb)) continue;
                    if (fieldPlacesIdentical(ab, bb)) {
                        var read_only = false;
                        if (callee != null and params != null and i < params.?.len and j < params.?.len) {
                            read_only = !self.paramMayBeWritten(callee.?, params.?[i].name) and !self.paramMayBeWritten(callee.?, params.?[j].name);
                        }
                        if (read_only) continue;
                    }
                    self.setError("BorrowConflict: call to {s} borrows overlapping places `{s}` and `{s}` in the same call", .{ call_name, self.fieldPlaceDesc(ab), self.fieldPlaceDesc(bb) });
                    return TypeError.InvalidBorrow;
                }
                if (b.plain) |bp| {
                    if (fieldPlacesOverlap(ab, bp)) {
                        self.setError("BorrowConflict: call to {s} borrows `{s}` while also passing overlapping place `{s}` in the same call", .{ call_name, self.fieldPlaceDesc(ab), self.fieldPlaceDesc(bp) });
                        return TypeError.InvalidBorrow;
                    }
                }
            }
        }
        // Compare simultaneous transfers BEFORE committing any of the
        // places. A macro's explicit moves refer to the caller's actual
        // binding and projections, not its distinct formal names. A
        // non-consuming output or read is not another transfer. Imported
        // macros do not expose these local body effects.
        for (places.items, 0..) |ap, i| {
            const p = ap.plain orelse continue;
            if (macro_moves) |effects| {
                if (effects[i] != .always) continue;
                if (p.segs.len == 0) {
                    if (self.liveFieldBorrowConflict(scope, p)) |conflict| {
                        self.setError("BorrowUseAfterInvalidation: macro {s} moves {s} while {s} is borrowed by {s}", .{ call_name, p.root, self.fieldPlaceDesc(conflict.place), conflict.borrower });
                        return TypeError.BorrowUseAfterInvalidation;
                    }
                }
            } else if (params == null or p.segs.len == 0) continue;
            for (places.items[0..i], 0..) |earlier, j| {
                const q = earlier.plain orelse continue;
                if (macro_moves) |effects| {
                    if (effects[j] != .always) continue;
                } else if (q.segs.len == 0) continue;
                if (!fieldPlacesOverlap(p, q)) continue;
                self.setError("UseAfterMove: call to {s} would transfer overlapping places {s} and {s} in arguments {d} and {d}", .{ call_name, self.fieldPlaceDesc(q), self.fieldPlaceDesc(p), j + 1, i + 1 });
                return TypeError.UseAfterMove;
            }
        }
        // SEG93: by-value move of ANY place (whole root, field, nested
        // field, element). The previous code only handled a whole-root
        // identifier, which is why `consume(h.data)` with a live borrow
        // of `h.data` was silently accepted. Rust-style partial moves:
        // moving a place that overlaps a live borrow is rejected, a
        // place already Consumed may not be moved again, and the move
        // is recorded per-place so siblings remain usable.
        for (places.items) |ap| {
            const p = ap.plain orelse continue;
            // Whole-root moves keep the established symbol-level
            // Consumed machinery and its existing diagnostics. Only
            // non-root (field/element) places use the new path tracker.
            if (p.segs.len == 0) continue;
            if (self.fieldPlaceConsumed(scope, p)) {
                self.setError("UseAfterMove: call to {s} moves `{s}` by value, but that place was already moved", .{ call_name, self.fieldPlaceDesc(p) });
                return TypeError.UseAfterMove;
            }
            // Move-out-of-borrowed-content: `(*e).msg` rooted at a
            // borrow binding takes the owner out of borrowed storage.
            if (scope.lookup(p.root)) |sym| {
                if (isBorrowLikeType(sym.ty)) {
                    self.setError("BorrowUseAfterInvalidation: call to {s} cannot move `{s}` out of borrowed content", .{ call_name, self.fieldPlaceDesc(p) });
                    return TypeError.BorrowUseAfterInvalidation;
                }
            }
            if (self.liveFieldBorrowConflict(scope, p)) |conflict| {
                self.setError("BorrowUseAfterInvalidation: call to {s} moves `{s}` by value while `{s}` is still borrowed by `{s}`; the borrow would dangle", .{ call_name, self.fieldPlaceDesc(p), self.fieldPlaceDesc(conflict.place), conflict.borrower });
                return TypeError.BorrowUseAfterInvalidation;
            }
            try self.registerFieldMove(scope, p, call_name);
        }
    }

    /// Source type of a cast operand for the exit-escape drill-down:
    /// the checker's recorded expression type when available, else the
    /// scope declaration type (identifier operand) or the inner cast's
    /// target type. Null when undeterminable; callers must not drill
    /// then (safe default: keep the old behaviour).
    fn escapeCastOperandType(self: *TypeChecker, scope: *Scope, operand: *const ast.Node) ?*ast.Type {
        if (self.expr_types.get(operand)) |ty| return ty;
        switch (operand.*) {
            .identifier => |name| {
                const sym = scope.lookup(name) orelse return null;
                return sym.ty;
            },
            .cast_expr => |inner| return inner.ty,
            else => return null,
        }
    }

    fn functionExitBindingEscapes(self: *TypeChecker, scope: *Scope, result_expr: *const ast.Node, candidate: []const u8) bool {
        // Drill down through pointer-carrier reinterpret casts before
        // taking the result identifier: codegen reuses the source
        // register for such casts (castResultMaterializesTemp is false
        // when both sides are pointer carriers), so the binding that
        // escapes is the cast's innermost operand. Any level that is
        // not a pointer-carrier reinterpret cast keeps the old
        // behaviour (the cast result does not alias the operand).
        var drill_expr = result_expr;
        while (drill_expr.* == .cast_expr) {
            const cast = drill_expr.cast_expr;
            const src_ty = self.escapeCastOperandType(scope, cast.expr) orelse return false;
            if (!isPointerCarrierCastType(src_ty) or !isPointerCarrierCastType(cast.ty)) return false;
            drill_expr = cast.expr;
        }
        const result_name = switch (drill_expr.*) {
            .identifier => |name| name,
            .move_expr => |move| if (move.expr.* == .identifier) move.expr.identifier else return false,
            else => return false,
        };
        if (std.mem.eql(u8, candidate, result_name)) return true;

        var current_name = result_name;
        var remaining: usize = 1;
        var current_scope: ?*Scope = scope;
        while (current_scope) |frame| : (current_scope = frame.parent) remaining += frame.symbols.count();
        while (remaining > 0) : (remaining -= 1) {
            const current = scope.lookup(current_name) orelse return false;
            // A raw_ptr link in the chain is a distinct register copy
            // (genLet materializes raw_ptr aliases with a primitive copy,
            // not a bare move), so the source register does not escape
            // through it: only the copy escapes. Escape propagation is a
            // register-sharing property and stops at raw_ptr links.
            if (current.ty.* == .primitive and current.ty.primitive == .raw_ptr) return false;
            const source = current.borrow_source orelse return false;
            if (std.mem.eql(u8, candidate, source)) return true;
            current_name = source;
        }
        return false;
    }

    /// Storage classification for return-borrow escape purposes: a
    /// borrow or pointer type points at storage owned by someone else
    /// (the caller, for a parameter), never at this frame.
    fn typeHasExternalStorage(ty: *const ast.Type) bool {
        return isBorrowLikeType(ty) or ty.* == .pointer or isPrimitiveType(ty, .raw_ptr);
    }

    fn markExternalStorage(scope: *Scope, name: []const u8, ty: *ast.Type) void {
        if (!typeHasExternalStorage(ty)) return;
        if (scope.symbols.getPtr(name)) |sym| sym.storage_external = true;
    }

    /// Ultimate root binding of a returned borrow value: the place the
    /// borrow points into, following alias bindings through their
    /// recorded borrow sources. Null when the value is not a resolvable
    /// place borrow (a call result, a literal, ...); such shapes carry
    /// no place the checker can blame and are left alone.
    fn returnedBorrowRootName(self: *TypeChecker, scope: *Scope, value: *const ast.Node) ?[]const u8 {
        if (self.borrowPlaceOfValue(scope, value)) |place| return place.root;
        const name = placeRootName(value) orelse return null;
        var root = name;
        var guard: usize = 0;
        while (guard < 64) : (guard += 1) {
            const sym = scope.lookup(root) orelse break;
            const src = sym.borrow_source orelse break;
            root = src;
        }
        return root;
    }

    /// Reject a returned borrow whose root storage dies with this
    /// frame. The borrow machinery tracks live borrows and exit
    /// cleanups, but nothing ever validated the root of a borrow that
    /// leaves through the return value, so `return &local_vec[0]` (and
    /// the same shape for every other container) checked cleanly and
    /// produced a dangling reference. Roots that outlive the frame --
    /// borrow/pointer parameters and globals -- stay legal.
    fn checkReturnedBorrowEscape(self: *TypeChecker, scope: *Scope, value: *const ast.Node) TypeError!void {
        const root = self.returnedBorrowRootName(scope, value) orelse return;
        var curr: ?*Scope = scope;
        while (curr) |frame| {
            if (frame.symbols.getPtr(root)) |sym| {
                if (self.global_scope) |gs| {
                    if (frame == gs) return;
                }
                if (sym.storage_external) return;
                self.setError("BorrowConflict: cannot return a borrow of `{s}`: its storage is owned by this function and is released when the function returns, so the reference would dangle - return an owned value (or a clone) instead", .{root});
                return TypeError.InvalidBorrow;
            }
            curr = frame.parent;
        }
    }

    fn recordAwaitCleanup(self: *TypeChecker, await_node: *const ast.Node, future_expr: *const ast.Node, scope: *Scope) TypeError!void {
        var cleanup_list = std.array_list.Managed([]const u8).init(self.allocator);
        var current: ?*Scope = scope;
        while (current) |frame| : (current = frame.parent) {
            for (frame.symbols.values()) |*sym| {
                if ((sym.state != .active and !sym.match_shell_cleanup) or isInternalSymbol(sym.name)) continue;
                if (self.functionExitBindingEscapes(scope, future_expr, sym.name)) continue;
                // issue013: skip borrowed source that was aliased.
                if (self.issue013SkipApplies(scope, sym)) continue;
                try cleanup_list.append(sym.name);
            }
        }
        if (cleanup_list.items.len == 0) {
            cleanup_list.deinit();
            return;
        }
        try self.await_cleanups.put(await_node, cleanup_list);
    }

    fn ensureTopLevelNameUnused(self: *TypeChecker, name: []const u8, kind: []const u8) TypeError!void {
        if (self.structs.contains(name) or self.enums.contains(name) or self.traits.contains(name) or self.funcs.contains(name) or self.func_overload_sets.contains(name) or self.macros.contains(name)) {
            self.setError("Redeclaration: {s} `{s}` is already defined", .{ kind, name });
            return TypeError.Redeclaration;
        }
    }

    /// True when two same-named top-level functions form a legal C-style
    /// prototype/definition pair: exactly one is body-less, both use the extern
    /// ABI surface, and the signatures agree. Anything else stays a redeclaration.
    fn externPrototypePairsWith(a: *const ast.FuncDecl, b: *const ast.FuncDecl) bool {
        if (a.is_decl_only == b.is_decl_only) return false;
        const prototype = if (a.is_decl_only) a else b;
        const definition = if (a.is_decl_only) b else a;
        if (!prototype.is_extern) return false;
        if (!definition.is_extern and !definition.no_mangle) return false;
        if (prototype.abi != null and definition.abi != null and !std.mem.eql(u8, prototype.abi.?, definition.abi.?)) return false;
        if (prototype.is_variadic != definition.is_variadic) return false;
        if (prototype.is_variadic) {
            // Extern variadic batch: the prototype lists only the fixed
            // parameters (its list ends with `...`); the definition lists
            // the same fixed parameters plus the trailing VaList binding.
            if (definition.params.len == 0) return false;
            const last = definition.params[definition.params.len - 1];
            if (!(last.ty.* == .primitive and last.ty.primitive == .va_list)) return false;
            if (prototype.params.len != definition.params.len - 1) return false;
            for (prototype.params, definition.params[0 .. definition.params.len - 1]) |p, d| {
                if (!typesStructurallyEqual(p.ty, d.ty)) return false;
            }
            return typesStructurallyEqual(prototype.ret_ty, definition.ret_ty);
        }
        if (prototype.params.len != definition.params.len) return false;
        for (prototype.params, definition.params) |p, d| {
            if (!typesStructurallyEqual(p.ty, d.ty)) return false;
        }
        return typesStructurallyEqual(prototype.ret_ty, definition.ret_ty);
    }

    /// Allocation-free structural type comparison used before the checker's type
    /// tables are populated, so it cannot resolve aliases — declarations and
    /// definitions must spell their signature the same way.
    fn typesStructurallyEqual(a: *const ast.Type, b: *const ast.Type) bool {
        if (std.meta.activeTag(a.*) != std.meta.activeTag(b.*)) return false;
        return switch (a.*) {
            .infer => true,
            .primitive => |p| p == b.primitive,
            .pointer => typesStructurallyEqual(a.pointer, b.pointer),
            .borrow => typesStructurallyEqual(a.borrow, b.borrow),
            .future => typesStructurallyEqual(a.future, b.future),
            .array => |arr| arr.len == b.array.len and typesStructurallyEqual(arr.elem, b.array.elem),
            .tuple => |tup| blk: {
                if (tup.elems.len != b.tuple.elems.len) break :blk false;
                for (tup.elems, b.tuple.elems) |x, y| {
                    if (!typesStructurallyEqual(x, y)) break :blk false;
                }
                break :blk true;
            },
            .closure => |c| blk: {
                if (c.params.len != b.closure.params.len) break :blk false;
                for (c.params, b.closure.params) |x, y| {
                    if (!typesStructurallyEqual(x, y)) break :blk false;
                }
                break :blk typesStructurallyEqual(c.ret, b.closure.ret);
            },
            .fn_ptr => |f| blk: {
                if (f.is_variadic != b.fn_ptr.is_variadic) break :blk false;
                if (f.params.len != b.fn_ptr.params.len) break :blk false;
                for (f.params, b.fn_ptr.params) |x, y| {
                    if (!typesStructurallyEqual(x, y)) break :blk false;
                }
                break :blk typesStructurallyEqual(f.ret, b.fn_ptr.ret);
            },
            .user_defined => |ud| blk: {
                if (!std.mem.eql(u8, ud.name, b.user_defined.name)) break :blk false;
                if (ud.generics.len != b.user_defined.generics.len) break :blk false;
                for (ud.generics, b.user_defined.generics) |x, y| {
                    if (!typesStructurallyEqual(x, y)) break :blk false;
                }
                break :blk true;
            },
        };
    }

    /// Strict type identity for overload signatures: unlike `typesEqual`,
    /// integer widths are NOT interchangeable (i32 != i64) and untyped
    /// literal types (.integer/.float) equal only themselves. Used both for
    /// declaration-time signature identity and call-site exact matching.
    fn strictTypesEqual(a: *const ast.Type, b: *const ast.Type) bool {
        if (std.meta.activeTag(a.*) != std.meta.activeTag(b.*)) return false;
        return switch (a.*) {
            .infer => true,
            .primitive => |p| p == b.primitive,
            .pointer => strictTypesEqual(a.pointer, b.pointer),
            .borrow => strictTypesEqual(a.borrow, b.borrow),
            .future => strictTypesEqual(a.future, b.future),
            .array => |arr| arr.len == b.array.len and strictTypesEqual(arr.elem, b.array.elem),
            .tuple => |tup| blk: {
                if (tup.elems.len != b.tuple.elems.len) break :blk false;
                for (tup.elems, b.tuple.elems) |x, y| {
                    if (!strictTypesEqual(x, y)) break :blk false;
                }
                break :blk true;
            },
            .closure => |c| blk: {
                if (c.params.len != b.closure.params.len) break :blk false;
                for (c.params, b.closure.params) |x, y| {
                    if (!strictTypesEqual(x, y)) break :blk false;
                }
                break :blk strictTypesEqual(c.ret, b.closure.ret);
            },
            .fn_ptr => |f| blk: {
                if (f.params.len != b.fn_ptr.params.len) break :blk false;
                for (f.params, b.fn_ptr.params) |x, y| {
                    if (!strictTypesEqual(x, y)) break :blk false;
                }
                break :blk strictTypesEqual(f.ret, b.fn_ptr.ret);
            },
            .user_defined => |ud| blk: {
                if (!std.mem.eql(u8, ud.name, b.user_defined.name)) break :blk false;
                if (ud.generics.len != b.user_defined.generics.len) break :blk false;
                for (ud.generics, b.user_defined.generics) |x, y| {
                    if (!strictTypesEqual(x, y)) break :blk false;
                }
                break :blk true;
            },
        };
    }

    /// Parameter-list identity for overload declarations: arity, strict
    /// parameter types, and capability markers (borrow/move) must all agree.
    /// Return type is deliberately excluded — declarations whose parameter
    /// lists agree collide even if their return types differ.
    /// The parameters that make up a declaration's call signature:
    /// a variadic definition's trailing VaList parameter is the
    /// variadic marker itself, not a fixed parameter (mirrors
    /// checkCallArgsAgainstFunc).
    fn signatureParams(fd: *const ast.FuncDecl) []const ast.Param {
        if (fd.is_variadic and fd.params.len > 0) {
            const last = fd.params[fd.params.len - 1];
            if (last.ty.* == .primitive and last.ty.primitive == .va_list) {
                return fd.params[0 .. fd.params.len - 1];
            }
        }
        return fd.params;
    }

    /// Class identity for overload grouping: two declarations share
    /// a class when their signatures agree — fixed parameters plus
    /// the variadic marker. A variadic prototype (fixed parameters
    /// only) and its definition (fixed parameters + VaList binding)
    /// thus class together and pair, while a fixed and a variadic
    /// declaration with identical fixed parameters stay distinct
    /// members of one set.
    fn overloadClassSignaturesEqual(a: *const ast.FuncDecl, b: *const ast.FuncDecl) bool {
        if (a.is_variadic != b.is_variadic) return false;
        return paramSignaturesEqual(signatureParams(a), signatureParams(b));
    }

    fn paramSignaturesEqual(a: []const ast.Param, b: []const ast.Param) bool {
        if (a.len != b.len) return false;
        for (a, b) |pa, pb| {
            if (pa.is_borrow != pb.is_borrow or pa.is_move != pb.is_move) return false;
            if (!strictTypesEqual(pa.ty, pb.ty)) return false;
        }
        return true;
    }

    /// Short type rendering for overload diagnostics: `name(i32, &String) -> bool`.
    fn appendTypeShort(list: *std.array_list.Managed(u8), ty: *const ast.Type) !void {
        switch (ty.*) {
            .infer => try list.appendSlice("_"),
            .primitive => |p| try list.appendSlice(switch (p) {
                .boolean => "bool",
                .void_type => "void",
                .raw_ptr => "ptr",
                .integer => "int",
                .float => "float",
                else => @tagName(p),
            }),
            .pointer => |inner| {
                try list.append('*');
                try appendTypeShort(list, inner);
            },
            .borrow => |inner| {
                try list.append('&');
                try appendTypeShort(list, inner);
            },
            .future => |inner| {
                try list.appendSlice("Future<");
                try appendTypeShort(list, inner);
                try list.append('>');
            },
            .array => |arr| {
                try list.append('[');
                try appendTypeShort(list, arr.elem);
                sio.managedPrint(list, "; {}]", .{arr.len}) catch return error.OutOfMemory;
            },
            .tuple => |tup| {
                try list.append('(');
                for (tup.elems, 0..) |elem, i| {
                    if (i > 0) try list.appendSlice(", ");
                    try appendTypeShort(list, elem);
                }
                try list.append(')');
            },
            .closure => |c| {
                try list.appendSlice("fn(");
                for (c.params, 0..) |param, i| {
                    if (i > 0) try list.appendSlice(", ");
                    try appendTypeShort(list, param);
                }
                try list.appendSlice(") -> ");
                try appendTypeShort(list, c.ret);
            },
            .fn_ptr => |f| {
                try list.appendSlice("fn(");
                for (f.params, 0..) |param, i| {
                    if (i > 0) try list.appendSlice(", ");
                    try appendTypeShort(list, param);
                }
                try list.appendSlice(") -> ");
                try appendTypeShort(list, f.ret);
            },
            .user_defined => |ud| {
                try list.appendSlice(ud.name);
                if (ud.generics.len > 0) {
                    try list.append('<');
                    for (ud.generics, 0..) |g, i| {
                        if (i > 0) try list.appendSlice(", ");
                        try appendTypeShort(list, g);
                    }
                    try list.append('>');
                }
            },
        }
    }

    fn renderParamsShort(self: *TypeChecker, params: []const ast.Param) ![]const u8 {
        var list = std.array_list.Managed(u8).init(self.allocator);
        for (params, 0..) |param, i| {
            if (i > 0) try list.appendSlice(", ");
            try appendTypeShort(&list, param.ty);
        }
        return list.toOwnedSlice();
    }

    /// Canonical tag encoding of one type for overload member keys.
    /// Grammar (recursive, `_` joins parameters at the key level):
    /// primitive = its spelling; `*T` = "p"+enc; `&T` = "r"+enc;
    /// [T; N] = "a{N}_"+enc; tuple = "t"+encs+"e"; closure/fn_ptr =
    /// "f"+encs+"e"; Future<T> = "fu"+enc; user type = "u{len}{Name}"+encs.
    fn appendOverloadTypeTag(list: *std.array_list.Managed(u8), ty: *const ast.Type) !void {
        switch (ty.*) {
            .infer => try list.appendSlice("infer"),
            .primitive => |p| try list.appendSlice(switch (p) {
                .boolean => "bool",
                .void_type => "void",
                .raw_ptr => "ptr",
                else => @tagName(p),
            }),
            .pointer => |inner| {
                try list.append('p');
                try appendOverloadTypeTag(list, inner);
            },
            .borrow => |inner| {
                try list.append('r');
                try appendOverloadTypeTag(list, inner);
            },
            .future => |inner| {
                try list.appendSlice("fu");
                try appendOverloadTypeTag(list, inner);
            },
            .array => |arr| {
                sio.managedPrint(list, "a{}_", .{arr.len}) catch return error.OutOfMemory;
                try appendOverloadTypeTag(list, arr.elem);
            },
            .tuple => |tup| {
                try list.append('t');
                for (tup.elems, 0..) |elem, i| {
                    if (i > 0) try list.append('_');
                    try appendOverloadTypeTag(list, elem);
                }
                try list.append('e');
            },
            .closure => |c| {
                try list.append('f');
                for (c.params, 0..) |param, i| {
                    if (i > 0) try list.append('_');
                    try appendOverloadTypeTag(list, param);
                }
                try list.appendSlice("_e");
            },
            .fn_ptr => |f| {
                try list.append('f');
                for (f.params, 0..) |param, i| {
                    if (i > 0) try list.append('_');
                    try appendOverloadTypeTag(list, param);
                }
                try list.appendSlice("_e");
            },
            .user_defined => |ud| {
                sio.managedPrint(list, "u{}{s}", .{ ud.name.len, ud.name }) catch return error.OutOfMemory;
                for (ud.generics) |g| {
                    try list.append('_');
                    try appendOverloadTypeTag(list, g);
                }
            },
        }
    }

    /// Member key for one overload candidate: `<name>__ov_<tag>`, with a
    /// trailing capability marker per parameter (`b` = borrow, `m` = move)
    /// so capability-only signature differences still produce distinct keys.
    /// The empty parameter list encodes as `v`. `__ov_` is a reserved marker:
    /// source-level function names containing it are rejected at registration.
    /// A variadic member keys on its fixed parameters plus the `_va_list`
    /// marker (a definition's trailing VaList parameter is the marker
    /// itself, not a fixed parameter, and is stripped before tagging) --
    /// the same rendering externMemberKey gives a contract declaration.
    /// A fixed prototype (`fn pick(x: ptr)`) and a variadic one
    /// (`fn pick(x: ptr, ...)`) therefore never mint the same key, while
    /// a variadic prototype, its definition and the .sai contract all
    /// mint the identical key, whichever of them reachability pruning
    /// leaves behind.
    pub fn overloadMemberKey(self: *TypeChecker, name: []const u8, params: []const ast.Param, is_variadic: bool) ![]const u8 {
        var tag = std.array_list.Managed(u8).init(self.allocator);
        defer tag.deinit();
        var fixed = params;
        if (is_variadic and fixed.len > 0) {
            const last = fixed[fixed.len - 1];
            if (last.ty.* == .primitive and last.ty.primitive == .va_list) {
                fixed = fixed[0 .. fixed.len - 1];
            }
        }
        if (fixed.len == 0) {
            try tag.append('v');
        } else {
            for (fixed, 0..) |param, i| {
                if (i > 0) try tag.append('_');
                try appendOverloadTypeTag(&tag, param.ty);
                if (param.is_borrow) try tag.append('b');
                if (param.is_move) try tag.append('m');
            }
        }
        if (is_variadic) try tag.appendSlice("_va_list");
        return std.fmt.allocPrint(self.allocator, "{s}__ov_{s}", .{ name, tag.items });
    }

    fn normalizeUsingPath(self: *TypeChecker, using_path: []const u8) TypeError![]const u8 {
        var buf = std.array_list.Managed(u8).init(self.allocator);
        var i: usize = 0;
        while (i < using_path.len) {
            if (i + 1 < using_path.len and using_path[i] == ':' and using_path[i + 1] == ':') {
                try buf.appendSlice("__");
                i += 2;
            } else {
                try buf.append(using_path[i]);
                i += 1;
            }
        }
        return try buf.toOwnedSlice();
    }

    fn usingSymbolPrefix(self: *TypeChecker, using_path: []const u8, method_name: []const u8) TypeError![]const u8 {
        const normalized = try self.normalizeUsingPath(using_path);
        defer self.allocator.free(normalized);
        return try std.fmt.allocPrint(self.allocator, "{s}__{s}", .{ normalized, method_name });
    }

    fn overloadKey(self: *TypeChecker, type_name: []const u8, op_name: []const u8) TypeError![]const u8 {
        return std.fmt.allocPrint(self.allocator, "{s}|{s}", .{ type_name, op_name }) catch return TypeError.OutOfMemory;
    }

    fn operatorToOverloadName(op: ast.BinaryOp) ?[]const u8 {
        return switch (op) {
            .add => "op_add",
            .sub => "op_sub",
            .mul => "op_mul",
            .div => "op_div",
            .spaceship => "op_cmp",
            else => null,
        };
    }

    fn overloadSymbol(self: *TypeChecker, op: ast.BinaryOp, left_ty: *ast.Type, right_ty: *ast.Type) TypeError!?[]const u8 {
        const op_name = operatorToOverloadName(op) orelse return null;
        const left_name = concreteTypeName(left_ty) orelse return null;
        const key = try self.overloadKey(left_name, op_name);
        defer self.allocator.free(key);
        const list = self.overloads.get(key) orelse return null;

        var found: ?[]const u8 = null;
        for (list.items) |symbol| {
            const func = self.funcs.get(symbol) orelse continue;
            if (func.params.len != 2) continue;
            if (!self.typesEqual(func.params[0].ty, left_ty)) continue;
            if (!self.typesEqual(func.params[1].ty, right_ty)) continue;
            if (found) |prev| {
                if (!std.mem.eql(u8, prev, symbol)) {
                    self.setError("Ambiguous overload for operator `{s}` on `{s}`", .{ op_name, left_name });
                    return TypeError.AmbiguousCall;
                }
            } else {
                found = symbol;
            }
        }
        return found;
    }

    fn currentUsingModules(self: *TypeChecker, scope: *Scope) std.array_list.Managed([]const u8) {
        var mods = std.array_list.Managed([]const u8).init(self.allocator);
        var curr: ?*Scope = scope;
        while (curr) |s| {
            for (s.using_modules.items) |m| {
                mods.append(m) catch {};
            }
            curr = s.parent;
        }
        return mods;
    }

    fn resolveUsingMethodSymbolForType(
        self: *TypeChecker,
        scope: *Scope,
        recv_ty: *ast.Type,
        method_name: []const u8,
        arg_count: usize,
    ) TypeError!?[]const u8 {
        const recv = unwrappedReceiverType(recv_ty);

        var found_symbol: ?[]const u8 = null;
        var mods = self.currentUsingModules(scope);
        defer mods.deinit();
        for (mods.items) |using_path| {
            const symbol = try self.usingSymbolPrefix(using_path, method_name);
            defer self.allocator.free(symbol);
            if (!self.funcs.contains(symbol)) continue;
            const func = self.funcs.get(symbol) orelse continue;
            // Visibility (sala 07_modules): `using` registers only the
            // module's pub functions; non-pub members stay unreachable
            // as extensions, same-file and cross-file alike (DEF-E0).
            if (!func.is_pub) continue;
            if (func.params.len != arg_count) continue;
            if (!self.extensionReceiverParamMatches(func.params[0], recv_ty)) continue;
            if (found_symbol) |prev| {
                if (!std.mem.eql(u8, prev, symbol)) {
                    const recv_name = if (recv.* == .user_defined) recv.user_defined.name else @tagName(recv.*);
                    self.setError("Ambiguous static extension call `{s}` for type `{s}`", .{ method_name, recv_name });
                    return TypeError.AmbiguousCall;
                }
            } else {
                found_symbol = try self.allocator.dupe(u8, symbol);
            }
        }
        return found_symbol;
    }

    /// Receiver matching for `using` extensions: the general
    /// borrow-aware match, plus a first parameter declared with a
    /// borrow TYPE (`v: &Vec<T>`) — an extension receiver written that
    /// way still matches an owned or borrowed receiver value, with the
    /// auto-borrow applied at the call site (DEF-E0).
    fn extensionReceiverParamMatches(self: *TypeChecker, param: ast.Param, recv_ty: *ast.Type) bool {
        if (self.receiverParamMatches(param, recv_ty)) return true;
        if (param.ty.* == .borrow) {
            return self.typesEqual(param.ty.borrow, unwrappedReceiverType(recv_ty));
        }
        return false;
    }

    /// Check a call resolved to a `using` extension symbol. When the
    /// extension's first parameter is declared with a borrow TYPE
    /// (`v: &Vec<T>`) and the receiver argument is not already a borrow
    /// expression, the parameter is re-expressed in the `&self` flag
    /// form for argument checking so the shared checker applies the
    /// method-call auto-borrow (DEF-E0); the resolved symbol and the
    /// callee declaration are unchanged.
    fn checkUsingExtensionCall(
        self: *TypeChecker,
        expr: *ast.Node,
        symbol: []const u8,
        call: ast.CallExpr,
        scope: *Scope,
    ) TypeError!?*ast.Type {
        if (self.funcs.get(symbol)) |func| {
            if (func.params.len > 0 and func.params[0].ty.* == .borrow and !func.params[0].is_borrow and call.args.len > 0 and call.args[0].* != .borrow_expr) {
                var adjusted = func.*;
                const params_copy = try self.allocator.alloc(ast.Param, func.params.len);
                @memcpy(params_copy, func.params);
                params_copy[0].is_borrow = true;
                params_copy[0].ty = func.params[0].ty.borrow;
                adjusted.params = params_copy;
                try self.checkCallArgsAgainstFunc(&adjusted, call.args, scope, call.func_name, true);
                self.resolved_call_symbols.put(expr, symbol) catch return TypeError.OutOfMemory;
                if (func.is_async) return try self.makeFutureType(func.ret_ty);
                return func.ret_ty;
            }
        }
        return try self.checkStaticCallBySymbol(expr, symbol, call.args, scope, call.func_name, true);
    }

    fn isDiscardName(name: []const u8) bool {
        return std.mem.eql(u8, name, "_");
    }

    pub fn deinit(self: *TypeChecker) void {
        self.text_once.deinit();
        self.structs.deinit();
        self.type_aliases.deinit();
        self.alias_struct_cache.deinit();
        self.enums.deinit();
        self.traits.deinit();
        self.trait_impls.deinit();
        self.extern_funcs.deinit();
        self.layout_defines.deinit();
        self.function_aliases.deinit();
        self.function_alias_metadata.deinit();
        self.imported_function_signatures.deinit();
        var fos_it = self.func_overload_sets.valueIterator();
        while (fos_it.next()) |list| list.deinit();
        self.func_overload_sets.deinit();
        self.overload_decl_plain_name.deinit();
        var ios_it = self.imported_overload_sets.valueIterator();
        while (ios_it.next()) |list| list.deinit();
        self.imported_overload_sets.deinit();
        self.imported_overload_members.deinit();
        var eos_it = self.extern_overload_sets.valueIterator();
        while (eos_it.next()) |list| list.deinit();
        self.extern_overload_sets.deinit();
        self.funcs.deinit();
        self.func_summaries.deinit();
        self.macros.deinit();
        self.imported_macros.deinit();
        var overload_it = self.overloads.valueIterator();
        while (overload_it.next()) |list| {
            list.deinit();
        }
        self.overloads.deinit();
        self.expr_types.deinit();
        self.dyn_call_traits.deinit();
        self.dyn_borrow_args.deinit();
        self.dyn_box_coercions.deinit();
        self.dyn_rc_coercions.deinit();
        self.fn_ptr_calls.deinit();
        self.go_entry_types.deinit();
        self.monitor_calls.deinit();
        self.chan_new_seen.deinit();
        self.chan_new_validated.deinit();
        self.chan_new_pending.deinit();
        self.chan_calls.deinit();
        self.array_to_slice_borrow_args.deinit();
        self.str_view_coerce_args.deinit();
        self.variadic_promotions.deinit();
        self.resolved_call_symbols.deinit();
        self.resolved_call_alias_metadata.deinit();
        for (self.scope_pool.items) |s| {
            s.deinit();
        }
        self.scope_pool.deinit();

        var cleanup_iter = self.cleanups.valueIterator();
        while (cleanup_iter.next()) |list| {
            list.deinit();
        }
        self.cleanups.deinit();
        self.literal_consumed_values.deinit();

        var await_cleanup_iter = self.await_cleanups.valueIterator();
        while (await_cleanup_iter.next()) |list| {
            list.deinit();
        }
        self.await_cleanups.deinit();

        var macro_try_cleanup_iter = self.macro_call_try_cleanups.valueIterator();
        while (macro_try_cleanup_iter.next()) |list| list.deinit();
        self.macro_call_try_cleanups.deinit();

        var phi_iter = self.phi_cleanups.valueIterator();
        while (phi_iter.next()) |list| {
            list.deinit();
        }
        self.phi_cleanups.deinit();

        var fn_exit_iter = self.fn_exit_cleanups.valueIterator();
        while (fn_exit_iter.next()) |list| {
            list.deinit();
        }
        self.fn_exit_cleanups.deinit();

        self.assign_drop_old.deinit();
        self.assign_replace_src.deinit();
        self.take_replace_src.deinit();
        var snap_iter = self.drop_taint_snapshots.valueIterator();
        while (snap_iter.next()) |set| {
            set.deinit();
        }
        self.drop_taint_snapshots.deinit();
        self.tainted_places_union.deinit();
        self.drop_plan_cache.deinit();
        self.drop_plan_active.deinit();
        self.arena_safe_cache.deinit();
        self.arena_frames.deinit();
        self.arena_assign_domains.deinit();
    }

    fn isInternalSymbol(name: []const u8) bool {
        return lowering_rules.isInternalSymbol(name);
    }

    fn isPrimitiveType(ty: *const ast.Type, primitive: ast.Primitive) bool {
        return lowering_rules.isPrimitiveType(ty, primitive);
    }

    fn isIntegerPrimitive(primitive: ast.Primitive) bool {
        return lowering_rules.isIntegerPrimitive(primitive);
    }

    fn isFloatPrimitive(primitive: ast.Primitive) bool {
        return lowering_rules.isFloatPrimitive(primitive);
    }

    fn isAnyIntegerType(ty: *const ast.Type) bool {
        return lowering_rules.isAnyIntegerType(ty);
    }

    fn isAnyFloatType(ty: *const ast.Type) bool {
        return lowering_rules.isAnyFloatType(ty);
    }

    fn isStringType(ty: *const ast.Type) bool {
        return lowering_rules.isStringType(ty);
    }

    fn isBorrowLikeType(ty: *const ast.Type) bool {
        return lowering_rules.isBorrowLikeType(ty);
    }

    fn isFieldBorrowLikeType(ty: *const ast.Type) bool {
        return lowering_rules.isFieldBorrowLikeType(ty);
    }

    /// BTreeSet keys are slices/C strings at runtime (key slots hold
    /// pointer-sized string data); scalar keys (int/bool/…) would be stored
    /// as bogus pointers and silently never match. Reject them loudly.
    fn btreeSetKeySupported(self: *TypeChecker, key_ty: *ast.Type) bool {
        _ = self;
        if (key_ty.* == .primitive and key_ty.primitive == .raw_ptr) return true;
        if (lowering_rules.sliceElementType(key_ty) != null) return true;
        return false;
    }

    fn iterableElementType(ty: *ast.Type) ?*ast.Type {
        if (arrayType(ty)) |arr| return arr.elem;
        if (sliceElementType(ty)) |elem| return elem;
        if (vecElementType(ty)) |elem| return elem;
        if (lowering_rules.growVecElementType(ty)) |elem| return elem;
        return null;
    }

    fn unwrappedReceiverType(ty: *ast.Type) *ast.Type {
        return lowering_rules.unwrapPointerLikeType(ty);
    }

    pub fn methodForType(self: *TypeChecker, ty: *ast.Type, method_name: []const u8) ?*ast.FuncDecl {
        const recv = unwrappedReceiverType(ty);
        if (recv.* != .user_defined) return null;
        var method_buf: [256]u8 = undefined;
        const key = std.fmt.bufPrint(&method_buf, "{s}_{s}", .{ recv.user_defined.name, method_name }) catch return null;
        return self.funcs.get(key);
    }

    pub fn registerFunctionAlias(self: *TypeChecker, alias: []const u8, target: []const u8) !void {
        try self.registerFunctionAliasWithMetadata(alias, target, null, null);
    }

    pub fn registerFunctionAliasWithMetadata(self: *TypeChecker, alias: []const u8, target: []const u8, namespace: ?[]const u8, module_path: ?[]const u8) !void {
        try self.function_aliases.put(alias, target);
        try self.function_alias_metadata.put(alias, .{
            .alias = alias,
            .target = target,
            .namespace = namespace,
            .module_path = module_path,
        });
    }

    pub fn resolveFunctionAlias(self: *TypeChecker, name: []const u8) []const u8 {
        return self.function_aliases.get(name) orelse name;
    }

    pub fn resolveFunctionAliasMetadata(self: *TypeChecker, name: []const u8) ?FunctionAliasMetadata {
        return self.function_alias_metadata.get(name);
    }

    fn recordResolvedCallSymbol(self: *TypeChecker, expr: *const ast.Node, call_name: []const u8, resolved_name: []const u8) TypeError!void {
        if (self.resolveFunctionAliasMetadata(call_name)) |metadata| {
            try self.resolved_call_symbols.put(expr, metadata.target);
            try self.resolved_call_alias_metadata.put(expr, metadata);
        } else if (self.resolveFunctionAliasMetadata(resolved_name)) |metadata| {
            try self.resolved_call_symbols.put(expr, metadata.target);
            try self.resolved_call_alias_metadata.put(expr, metadata);
        } else {
            try self.resolved_call_symbols.put(expr, resolved_name);
        }
    }

    pub fn registerImportedFunctionSignature(self: *TypeChecker, name: []const u8, params: []const ast.Param, ret_ty: *ast.Type, is_async: bool, is_variadic: bool, ret_fallible_sugar: bool, ret_borrow_origin: ?[]const u8) !void {
        try self.imported_function_signatures.put(name, .{
            .params = params,
            .ret_ty = ret_ty,
            .is_async = is_async,
            .is_variadic = is_variadic,
            .ret_fallible_sugar = ret_fallible_sugar,
            .ret_borrow_origin = ret_borrow_origin,
        });
    }

    /// Register one member of an imported .sla overload set. `member_key` is
    /// the canonical key computed from the plain (defining-module) name, so
    /// calls resolved through either the plain name or a module alias set
    /// converge on the same emitted symbol.
    pub fn registerImportedFunctionOverloadMember(self: *TypeChecker, set_name: []const u8, member_key: []const u8, params: []const ast.Param, ret_ty: *ast.Type, is_async: bool) !void {
        try self.imported_overload_members.put(member_key, .{
            .params = params,
            .ret_ty = ret_ty,
            .is_async = is_async,
        });
        const gop = try self.imported_overload_sets.getOrPut(set_name);
        if (!gop.found_existing) gop.value_ptr.* = std.array_list.Managed([]const u8).init(self.allocator);
        for (gop.value_ptr.items) |existing| {
            if (std.mem.eql(u8, existing, member_key)) return;
        }
        try gop.value_ptr.append(member_key);
    }

    // --- Overload resolution (exact-after-inference) ---

    const SymbolMark = struct {
        scope: *Scope,
        name: []const u8,
        state: ValueState,
        consumed_by_call: ?[]const u8,
        consumed_by_literal: ?[]const u8,
        borrow_source: ?[]const u8,
    };

    /// Probing argument types for overload resolution re-runs checkExpr on
    /// arguments whose nested calls would otherwise consume bindings a
    /// second time when the winning candidate is validated for real.
    /// Snapshot the scope chain's symbol states before probing and roll
    /// them back afterwards; the final validation re-checks (and consumes)
    /// from the restored state.
    fn snapshotOverloadProbeStates(self: *TypeChecker, scope: *Scope) !std.array_list.Managed(SymbolMark) {
        // E_res: snapshot the invalidated-origin set alongside the
        // symbol states; restoreOverloadProbeStates puts it back.
        if (self.probe_invalidated_snapshot == null) {
            self.probe_invalidated_snapshot = try self.invalidated_origins.clone();
        }
        var marks = std.array_list.Managed(SymbolMark).init(self.allocator);
        var current: ?*Scope = scope;
        while (current) |frame| {
            var it = frame.symbols.iterator();
            while (it.next()) |entry| {
                try marks.append(.{
                    .scope = frame,
                    .name = entry.key_ptr.*,
                    .state = entry.value_ptr.state,
                    .consumed_by_call = entry.value_ptr.consumed_by_call,
                    .consumed_by_literal = entry.value_ptr.consumed_by_literal,
                    .borrow_source = entry.value_ptr.borrow_source,
                });
            }
            current = frame.parent;
        }
        return marks;
    }

    fn restoreOverloadProbeStates(self: *TypeChecker, marks: std.array_list.Managed(SymbolMark)) void {
        // E_res: probing must not invalidate views for real.
        if (self.probe_invalidated_snapshot) |snapshot| {
            self.invalidated_origins.deinit();
            self.invalidated_origins = snapshot;
            self.probe_invalidated_snapshot = null;
        }
        for (marks.items) |mark| {
            if (mark.scope.symbols.getPtr(mark.name)) |sym| {
                sym.state = mark.state;
                sym.consumed_by_call = mark.consumed_by_call;
                sym.consumed_by_literal = mark.consumed_by_literal;
                sym.borrow_source = mark.borrow_source;
            }
        }
    }

    /// Call-site matching comparison: strict identity, except untyped
    /// literal types on the argument side adapt to any same-class concrete
    /// primitive (.integer -> any integer type, .float -> f32/f64), and
    /// `.infer` components (e.g. unannotated closure parameters) act as
    /// wildcards. Deliberately NOT typesEqual: integer widths never blur.
    fn callMatchTypesEqual(param_ty: *const ast.Type, arg_ty: *const ast.Type) bool {
        if (param_ty.* == .infer or arg_ty.* == .infer) return true;
        if (param_ty.* == .primitive and arg_ty.* == .primitive) {
            if (param_ty.primitive == arg_ty.primitive) return true;
            if (arg_ty.primitive == .integer) return isIntegerPrimitive(param_ty.primitive);
            if (arg_ty.primitive == .float) return param_ty.primitive == .f32 or param_ty.primitive == .f64;
            return false;
        }
        if (std.meta.activeTag(param_ty.*) != std.meta.activeTag(arg_ty.*)) {
            // A borrow argument may satisfy a pointer parameter (and vice
            // versa) when the pointees match, mirroring plainCallArgMatches.
            if (param_ty.* == .pointer and arg_ty.* == .borrow) return callMatchTypesEqual(param_ty.pointer, arg_ty.borrow);
            if (param_ty.* == .borrow and arg_ty.* == .pointer) return callMatchTypesEqual(param_ty.borrow, arg_ty.pointer);
            return false;
        }
        return switch (param_ty.*) {
            .infer, .primitive => unreachable,
            .pointer => callMatchTypesEqual(param_ty.pointer, arg_ty.pointer),
            .borrow => callMatchTypesEqual(param_ty.borrow, arg_ty.borrow),
            .future => callMatchTypesEqual(param_ty.future, arg_ty.future),
            .array => |arr| arr.len == arg_ty.array.len and callMatchTypesEqual(arr.elem, arg_ty.array.elem),
            .tuple => |tup| blk: {
                if (tup.elems.len != arg_ty.tuple.elems.len) break :blk false;
                for (tup.elems, arg_ty.tuple.elems) |x, y| {
                    if (!callMatchTypesEqual(x, y)) break :blk false;
                }
                break :blk true;
            },
            .closure => |c| blk: {
                if (c.params.len != arg_ty.closure.params.len) break :blk false;
                for (c.params, arg_ty.closure.params) |x, y| {
                    if (!callMatchTypesEqual(x, y)) break :blk false;
                }
                break :blk callMatchTypesEqual(c.ret, arg_ty.closure.ret);
            },
            .fn_ptr => |f| blk: {
                if (f.params.len != arg_ty.fn_ptr.params.len) break :blk false;
                for (f.params, arg_ty.fn_ptr.params) |x, y| {
                    if (!callMatchTypesEqual(x, y)) break :blk false;
                }
                break :blk callMatchTypesEqual(f.ret, arg_ty.fn_ptr.ret);
            },
            .user_defined => |ud| blk: {
                if (!std.mem.eql(u8, ud.name, arg_ty.user_defined.name)) break :blk false;
                if (ud.generics.len != arg_ty.user_defined.generics.len) break :blk false;
                for (ud.generics, arg_ty.user_defined.generics) |x, y| {
                    if (!callMatchTypesEqual(x, y)) break :blk false;
                }
                break :blk true;
            },
        };
    }

    fn overloadParamMatches(param: ast.Param, arg: *ast.Node, arg_ty: *ast.Type) bool {
        if (param.is_move and arg.* != .move_expr) return false;
        if (arg.* == .literal) {
            // Untyped literal nodes adapt to any same-class concrete
            // parameter type; if several candidates are distinguished only
            // by such a position, all of them win and the resolver reports
            // ambiguity (the call site must annotate).
            switch (arg.literal) {
                .string_val => if (isStringType(param.ty)) return true,
                .int_val => if (param.ty.* == .primitive and isIntegerPrimitive(param.ty.primitive)) return true,
                .float_val => if (param.ty.* == .primitive and (param.ty.primitive == .f32 or param.ty.primitive == .f64)) return true,
                .bool_val => {},
            }
        }
        if (param.ty.* == .borrow) {
            if (arg_ty.* == .borrow) return callMatchTypesEqual(param.ty.borrow, arg_ty.borrow);
            return false;
        }
        return callMatchTypesEqual(param.ty, unwrapBorrowForCallArg(arg, arg_ty));
    }

    fn primitiveFromSpelling(name: []const u8) ?ast.Primitive {
        const names = .{ "i8", "i16", "i32", "i64", "isize", "u8", "u16", "u32", "u64", "usize", "f32", "f64" };
        inline for (names) |n| {
            if (std.mem.eql(u8, name, n)) return @field(ast.Primitive, n);
        }
        if (std.mem.eql(u8, name, "bool")) return .boolean;
        return null;
    }

    /// Matching for .sai contract parameters, whose types are ABI spellings.
    /// The legacy FFI path performs no argument type checking at all; this
    /// matcher exists only to distinguish overload candidates, so pointer
    /// spellings accept any pointer-like argument and named spellings
    /// accept the same-named user type. Anything it cannot distinguish
    /// simply leaves multiple winners, which the resolver reports as
    /// ambiguity rather than guessing.
    fn contractParamMatches(spelling_raw: []const u8, arg: *ast.Node, arg_ty: *ast.Type) bool {
        const spelling = std.mem.trim(u8, spelling_raw, " \t\r");
        const effective = unwrapBorrowForCallArg(arg, arg_ty);
        if (std.mem.eql(u8, spelling, "ptr")) {
            return effective.* == .pointer or effective.* == .borrow or effective.* == .fn_ptr or
                (effective.* == .primitive and effective.primitive == .raw_ptr);
        }
        if (spelling.len > 0 and (spelling[0] == '*' or spelling[0] == '^')) {
            return effective.* == .pointer or effective.* == .borrow or
                (effective.* == .primitive and effective.primitive == .raw_ptr);
        }
        if (spelling.len > 0 and spelling[0] == '&') {
            return arg_ty.* == .borrow;
        }
        if (primitiveFromSpelling(spelling)) |prim| {
            if (arg.* == .literal) {
                switch (arg.literal) {
                    .int_val => return isIntegerPrimitive(prim),
                    .float_val => return prim == .f32 or prim == .f64,
                    else => {},
                }
            }
            if (effective.* != .primitive) return false;
            if (effective.primitive == prim) return true;
            if (effective.primitive == .integer) return isIntegerPrimitive(prim);
            if (effective.primitive == .float) return prim == .f32 or prim == .f64;
            return false;
        }
        if (effective.* == .user_defined) return std.mem.eql(u8, effective.user_defined.name, spelling);
        return false;
    }

    const OverloadCandidate = struct {
        member_key: []const u8,
        kind: enum { func_decl, imported, extern_contract },
        func: ?*ast.FuncDecl = null,
        imported_sig: ?FunctionSignature = null,
        ext: ?contract_parser.ExternalFunction = null,

        fn arity(self: OverloadCandidate) usize {
            return switch (self.kind) {
                .func_decl => self.func.?.params.len,
                .imported => self.imported_sig.?.params.len,
                .extern_contract => self.ext.?.params.len,
            };
        }

        fn isVariadic(self: OverloadCandidate) bool {
            return switch (self.kind) {
                .func_decl => self.func.?.is_variadic,
                .imported => self.imported_sig.?.is_variadic,
                .extern_contract => self.ext.?.is_variadic,
            };
        }

        /// The number of leading parameters a caller must supply. For
        /// a variadic member the trailing `...` accepts any number of
        /// additional arguments, so the member's arity is its fixed
        /// parameter count plus the variadic marker, not an exact
        /// count. A variadic definition's parameter list ends in the
        /// VaList parameter, which is not a call argument (mirrors
        /// checkCallArgsAgainstFunc).
        fn fixedArity(self: OverloadCandidate) usize {
            return switch (self.kind) {
                .func_decl => blk: {
                    const func = self.func.?;
                    if (func.is_variadic and func.params.len > 0) {
                        const last = func.params[func.params.len - 1];
                        if (last.ty.* == .primitive and last.ty.primitive == .va_list) {
                            break :blk func.params.len - 1;
                        }
                    }
                    break :blk func.params.len;
                },
                .imported => self.imported_sig.?.params.len,
                .extern_contract => self.ext.?.params.len,
            };
        }

        fn matches(self: OverloadCandidate, args: []const *ast.Node, arg_tys: []const *ast.Type) bool {
            // A variadic member matches any call at or above its
            // fixed arity; only the fixed prefix participates in
            // per-parameter matching. Trailing arguments are validated
            // by the winning member's real check, which applies the C
            // promotion rules (checkVariadicTrailingArg).
            if (self.isVariadic()) {
                if (args.len < self.fixedArity()) return false;
            } else if (self.arity() != args.len) return false;
            const n = self.fixedArity();
            switch (self.kind) {
                .func_decl => {
                    for (self.func.?.params[0..n], args[0..n], arg_tys[0..n]) |param, arg, arg_ty| {
                        if (!overloadParamMatches(param, arg, arg_ty)) return false;
                    }
                },
                .imported => {
                    for (self.imported_sig.?.params[0..n], args[0..n], arg_tys[0..n]) |param, arg, arg_ty| {
                        if (!overloadParamMatches(param, arg, arg_ty)) return false;
                    }
                },
                .extern_contract => {
                    for (self.ext.?.params[0..n], args[0..n], arg_tys[0..n]) |param, arg, arg_ty| {
                        if (param.is_move and arg.* != .move_expr) return false;
                        if (!contractParamMatches(param.ty, arg, arg_ty)) return false;
                    }
                },
            }
            return true;
        }
    };

    fn renderArgTypesShort(self: *TypeChecker, arg_tys: []const *ast.Type) ![]const u8 {
        var list = std.array_list.Managed(u8).init(self.allocator);
        for (arg_tys, 0..) |ty, i| {
            if (i > 0) try list.appendSlice(", ");
            try appendTypeShort(&list, ty);
        }
        return list.toOwnedSlice();
    }

    fn renderCandidateShort(self: *TypeChecker, display_name: []const u8, candidate: OverloadCandidate) ![]const u8 {
        var list = std.array_list.Managed(u8).init(self.allocator);
        try list.appendSlice(display_name);
        try list.append('(');
        switch (candidate.kind) {
            .func_decl => {
                const params = try self.renderParamsShort(candidate.func.?.params);
                defer self.allocator.free(params);
                try list.appendSlice(params);
                try list.appendSlice(") -> ");
                try appendTypeShort(&list, candidate.func.?.ret_ty);
            },
            .imported => {
                const params = try self.renderParamsShort(candidate.imported_sig.?.params);
                defer self.allocator.free(params);
                try list.appendSlice(params);
                try list.appendSlice(") -> ");
                try appendTypeShort(&list, candidate.imported_sig.?.ret_ty);
            },
            .extern_contract => {
                for (candidate.ext.?.params, 0..) |param, i| {
                    if (i > 0) try list.appendSlice(", ");
                    try list.appendSlice(std.mem.trim(u8, param.ty, " \t\r"));
                }
                try list.appendSlice(") -> ");
                try list.appendSlice(candidate.ext.?.ret_ty);
            },
        }
        return list.toOwnedSlice();
    }

    fn renderCandidateList(self: *TypeChecker, display_name: []const u8, candidates: []const OverloadCandidate) ![]const u8 {
        var list = std.array_list.Managed(u8).init(self.allocator);
        for (candidates, 0..) |candidate, i| {
            if (i > 0) try list.appendSlice("; ");
            const rendered = try self.renderCandidateShort(display_name, candidate);
            defer self.allocator.free(rendered);
            try list.appendSlice(rendered);
        }
        return list.toOwnedSlice();
    }

    /// The FFI argument validation shared by the legacy single-contract
    /// path and by overload winners: arguments are type-checked, closures
    /// are rejected for by-value pointer parameters (no trampoline
    /// address), move arguments are consumed per the contract, and the
    /// return type comes from the ABI return spelling.
    /// A_min (fallible `T!` batch): whether a call expression produces a
    /// must-consume fallible Result: a direct fallible extern call, or a
    /// call to a function whose return type was spelled with the `T!`
    /// sugar (local or imported).
    fn isFallibleProvenanceCall(self: *TypeChecker, call: ast.CallExpr) bool {
        if (self.extern_funcs.get(call.func_name)) |ext| {
            if (ext.return_fallible) return true;
        }
        if (self.funcs.get(call.func_name)) |func| {
            if (func.ret_fallible_sugar) return true;
        }
        if (self.imported_function_signatures.get(call.func_name)) |sig| {
            if (sig.ret_fallible_sugar) return true;
        }
        return false;
    }

    // ---- E_res (borrow-return batch) helpers ----

    /// The origin root of a view-producing expression, when it has one:
    /// a recorded production (a __slice_view call or an annotated call)
    /// or a view binding. Anything else is not a view.
    fn viewOriginOfExpr(self: *TypeChecker, expr: *const ast.Node) ?[]const u8 {
        if (self.expr_view_origin.get(expr)) |origin| return origin;
        if (expr.* == .identifier) {
            if (self.view_origin_of.get(expr.identifier)) |origin| return origin;
        }
        return null;
    }

    fn isViewExpr(self: *TypeChecker, expr: *const ast.Node) bool {
        return self.viewOriginOfExpr(expr) != null;
    }

    /// Origin of a __slice_view(p, n) production: the owner place the
    /// data pointer borrows from. `p` is either a place (root it) or a
    /// call whose first argument is the owner place (the generated
    /// wrapper shape: __slice_view(sa_X_data(owner.raw), sa_X_len(..))).
    fn sliceViewOriginOf(_: *TypeChecker, p: *const ast.Node) ?[]const u8 {
        if (p.* == .call_expr) {
            if (p.call_expr.args.len == 0) return null;
            return placeRootName(p.call_expr.args[0]);
        }
        return placeRootName(p);
    }

    /// Invalidation pass for one fully-checked call: any argument whose
    /// place root is the origin of a live view kills that origin,
    /// unless the argument feeds the origin parameter of an
    /// origin-annotated callee (the forwarding shape). Extern frees,
    /// moves, and unknown-effect calls all land here: a root passed to
    /// ANY other call may be invalidated by it (the .sai ^/& markers
    /// decide ownership consumption, but an unknown callee must be
    /// assumed able to free or mutate through a copied handle id), so
    /// the conservative default is may-invalidate.
    fn noteCallInvalidation(self: *TypeChecker, call: ast.CallExpr) TypeError!void {
        if (self.view_origin_of.count() == 0) return;
        var origin_param_index: ?usize = null;
        if (self.funcs.get(call.func_name)) |func| {
            if (func.ret_borrow_origin) |origin_name| {
                for (func.params, 0..) |param, i| {
                    if (std.mem.eql(u8, param.name, origin_name)) origin_param_index = i;
                }
            }
        } else if (self.imported_function_signatures.get(call.func_name)) |sig| {
            if (sig.ret_borrow_origin) |origin_name| {
                for (sig.params, 0..) |param, i| {
                    if (std.mem.eql(u8, param.name, origin_name)) origin_param_index = i;
                }
            }
        }
        // D8 (muse 37928): no annotation: fall back to the computed
        // summary. Exempt the origin argument only when the callee
        // returns a borrow of exactly one parameter and that parameter
        // is read-only (the read-only gate is deliberate: a parameter
        // that is both returned and written through must not be
        // mistaken for a pure borrow origin).
        if (origin_param_index == null) {
            if (self.funcs.get(call.func_name)) |func| {
                self.ensureFuncSummaries() catch {};
                if (self.func_summaries.get(func)) |summary| {
                    var found: ?usize = null;
                    var count: usize = 0;
                    for (func.params, 0..) |_, i| {
                        if (summary.return_origin[i]) {
                            count += 1;
                            found = i;
                        }
                    }
                    if (count == 1) {
                        const idx = found.?;
                        if (!summary.writes_through[idx]) origin_param_index = idx;
                    }
                }
            }
        }
        for (call.args, 0..) |arg, i| {
            if (origin_param_index != null and origin_param_index.? == i) continue;
            const root = placeRootName(arg) orelse continue;
            var it = self.view_origin_of.valueIterator();
            while (it.next()) |origin| {
                if (std.mem.eql(u8, origin.*, root)) {
                    try self.invalidated_origins.put(root, {});
                    break;
                }
            }
        }
    }

    /// E_res: the origin argument of an annotated call must be a
    /// place rooted at a binding. Checked BEFORE the general argument
    /// pass at the call sites: a temporary fed to the origin parameter
    /// would otherwise surface as a plain TypeMismatch from the borrow
    /// parameter check, hiding the dedicated diagnostic.
    fn validateOriginArgForm(self: *TypeChecker, call: ast.CallExpr, params: []const ast.Param, origin_name: []const u8) TypeError!void {
        for (params, 0..) |param, i| {
            if (!std.mem.eql(u8, param.name, origin_name)) continue;
            if (i >= call.args.len) return; // arity is the general pass's error
            if (placeRootName(call.args[i]) == null) {
                self.setError("BorrowOriginNotABinding: the origin argument of `{s}` must be a binding or a place rooted at one, so the returned view has a trackable owner", .{call.func_name});
                return TypeError.BorrowOriginNotABinding;
            }
            return;
        }
    }

    /// The result of calling an origin-annotated function: the value
    /// is the borrow's inner type (Slice<u8> or ptr), and the
    /// expression is recorded as a view of the origin argument's root.
    fn annotatedCallResult(self: *TypeChecker, expr: *ast.Node, call: ast.CallExpr, params: []const ast.Param, origin_name: []const u8, ret_ty: *ast.Type) TypeError!*ast.Type {
        var idx: ?usize = null;
        for (params, 0..) |param, i| {
            if (std.mem.eql(u8, param.name, origin_name)) idx = i;
        }
        const i = idx orelse return TypeError.BorrowAnnotationInvalid;
        if (i >= call.args.len) return TypeError.InvalidArgsCount;
        const root = placeRootName(call.args[i]) orelse {
            self.setError("BorrowOriginNotABinding: the origin argument of `{s}` must be a binding or a place rooted at one, so the returned view has a trackable owner", .{call.func_name});
            return TypeError.BorrowOriginNotABinding;
        };
        try self.expr_view_origin.put(expr, root);
        if (ret_ty.* == .borrow) return ret_ty.borrow;
        return ret_ty;
    }

    /// E_res annotation contract: the annotation must name one of the
    /// function's own parameters, and the return type must be a borrow
    /// of Slice<u8> (slice form) or of the raw pointer type (bare
    /// form). Anything else is rejected loudly at the declaration.
    fn validateBorrowAnnotation(self: *TypeChecker, fd: *const ast.FuncDecl) TypeError!void {
        const origin = fd.ret_borrow_origin orelse return;
        if (fd.is_async) {
            self.setError("BorrowAnnotationInvalid: `{s}` is async; borrow-return annotations are not supported on async functions in v1", .{fd.name});
            return TypeError.BorrowAnnotationInvalid;
        }
        var found = false;
        for (fd.params) |param| {
            if (std.mem.eql(u8, param.name, origin)) found = true;
        }
        if (!found) {
            self.setError("BorrowAnnotationInvalid: `{s}` annotates its borrow return with [{s}], which is not one of its parameters", .{ fd.name, origin });
            return TypeError.BorrowAnnotationInvalid;
        }
        if (fd.ret_ty.* != .borrow) {
            self.setError("BorrowAnnotationInvalid: `{s}` has an origin annotation but its return type is not a borrow", .{fd.name});
            return TypeError.BorrowAnnotationInvalid;
        }
        const inner = fd.ret_ty.borrow;
        const is_slice_form = inner.* == .user_defined and std.mem.eql(u8, inner.user_defined.name, "Slice") and inner.user_defined.generics.len == 1 and inner.user_defined.generics[0].* == .primitive and inner.user_defined.generics[0].primitive == .u8;
        const is_bare_form = inner.* == .primitive and inner.primitive == .raw_ptr;
        if (!is_slice_form and !is_bare_form) {
            self.setError("BorrowAnnotationInvalid: `{s}` must return &[u8][{s}] or &ptr[{s}] in v1, not a borrow of another type", .{ fd.name, origin, origin });
            return TypeError.BorrowAnnotationInvalid;
        }
    }

    fn checkExternContractCall(self: *TypeChecker, ext: contract_parser.ExternalFunction, call: ast.CallExpr, scope: *Scope) TypeError!*ast.Type {
        if (ext.is_variadic) {
            if (call.args.len < ext.params.len) {
                self.setError("call to variadic function {s} needs at least {} arguments ({} fixed), got {}", .{ call.func_name, ext.params.len, ext.params.len, call.args.len });
                return TypeError.InvalidArgsCount;
            }
        } else if (ext.params.len != call.args.len) return TypeError.InvalidArgsCount;
        for (ext.params, call.args[0..ext.params.len]) |param, arg| {
            const arg_ty = try self.checkExpr(arg, scope);
            // bypass signature checks for FFI pointers
            // Fn values bound for a by-value pointer parameter
            // are materialized as callable machine addresses by
            // the emitters — except closures, which have no
            // trampoline address: invoking a closure needs its
            // capture pointer, which an arbitrary extern
            // `fn(ptr)` parameter cannot carry. A closure
            // argument's checked type is `.closure` (literals
            // and closure-typed bindings alike); reject it
            // explicitly instead of passing a wrong value.
            if (!param.is_borrow and !param.is_move and
                std.mem.eql(u8, std.mem.trim(u8, param.ty, " \t\r"), "ptr") and
                (arg_ty.* == .closure or (arg_ty.* == .fn_ptr and blk: {
                    const root = switch (arg.*) {
                        .move_expr => |mv| mv.expr,
                        else => arg,
                    };
                    break :blk root.* == .closure_literal;
                })))
            {
                self.setError("cannot pass a closure to extern parameter `{s}` of `{s}`: a closure has no callable trampoline address (its invocation needs the capture pointer); pass a top-level named function instead", .{ param.name, call.func_name });
                return TypeError.TypeMismatch;
            }
            try self.consumeExternMoveArg(scope, param, arg);
        }
        if (ext.is_variadic) {
            for (call.args[ext.params.len..]) |arg| {
                try self.checkVariadicTrailingArg(arg, scope, call.func_name);
            }
        }
        const ret = try self.allocator.create(ast.Type);
        setTypeFromAbiReturn(self.allocator, ret, ext.ret_ty);
        if (ext.return_fallible) {
            // A_min (fallible `T!` batch): the call is typed by the
            // contract's fallible marker, not by the bare payload: the
            // value is a `Result<T, i32>` (status word -> Err channel,
            // payload -> Ok channel), materialized by both backends.
            // Payload types outside the fallible ABI scalar set are
            // rejected loudly here (the ABI helpers would otherwise
            // silently treat them as pointer-width).
            if (!lowering_rules.abiFalliblePayloadSupported(ext.ret_ty)) {
                self.setError("fallible extern `{s}` has payload type `{s}` outside the fallible ABI scalar set; the status/payload cell cannot carry it", .{ ext.name, ext.ret_ty });
                return TypeError.FalliblePayloadUnsupported;
            }
            return try self.makeResultType(ret, try self.makeI32Type());
        }
        return ret;
    }

    /// Overload resolution entry point for plain (non-associated) calls.
    /// Returns null when no overload set exists for the name, leaving the
    /// legacy single-signature paths untouched. When a set exists (in any
    /// of the func / imported-signature / extern-contract sources),
    /// candidates from every source compete under exact-after-inference
    /// matching; singleton entries from other sources join the candidate
    /// pool so a name is never silently shadowed across sources.
    fn appendOverloadCandidateUnique(candidates: *std.array_list.Managed(OverloadCandidate), candidate: OverloadCandidate) !void {
        for (candidates.items) |existing| {
            if (std.mem.eql(u8, existing.member_key, candidate.member_key)) return;
        }
        try candidates.append(candidate);
    }

    fn tryResolveOverloadCall(self: *TypeChecker, expr: *ast.Node, call: ast.CallExpr, resolved_name: []const u8, module_local_name: ?[]const u8, scope: *Scope) TypeError!?*ast.Type {
        // Effective lookup name, extending the legacy precedence (a
        // module-local name shadows the plain name) to overload sets.
        var effective_name = resolved_name;
        if (module_local_name) |local_name| {
            if (self.func_overload_sets.contains(local_name) or self.imported_overload_sets.contains(local_name) or
                self.funcs.contains(local_name) or self.imported_function_signatures.contains(local_name))
            {
                effective_name = local_name;
            }
        }
        const func_set = self.func_overload_sets.get(effective_name);
        const imp_set = self.imported_overload_sets.get(effective_name);
        const ext_set = self.extern_overload_sets.get(call.func_name);
        if (func_set == null and imp_set == null and ext_set == null) return null;

        // The same member can be registered through several surfaces at
        // once (an imported .sla module's declarations are inlined into
        // this program AND registered as imported signatures); candidates
        // are deduped by member key, with body-carrying declarations
        // taking precedence by append order.
        var candidates = std.array_list.Managed(OverloadCandidate).init(self.allocator);
        defer candidates.deinit();
        if (func_set) |set| {
            for (set.items) |func| {
                try appendOverloadCandidateUnique(&candidates, .{ .member_key = func.name, .kind = .func_decl, .func = func });
            }
        } else if (self.funcs.get(effective_name)) |func| {
            try appendOverloadCandidateUnique(&candidates, .{ .member_key = effective_name, .kind = .func_decl, .func = func });
        }
        if (imp_set) |set| {
            for (set.items) |member_key| {
                if (self.imported_overload_members.get(member_key)) |sig| {
                    try appendOverloadCandidateUnique(&candidates, .{ .member_key = member_key, .kind = .imported, .imported_sig = sig });
                }
            }
        } else if (self.imported_function_signatures.get(effective_name)) |sig| {
            try appendOverloadCandidateUnique(&candidates, .{ .member_key = effective_name, .kind = .imported, .imported_sig = sig });
        }
        if (ext_set) |set| {
            for (set.items) |ext| {
                try appendOverloadCandidateUnique(&candidates, .{ .member_key = try self.externMemberKey(ext), .kind = .extern_contract, .ext = ext });
            }
        } else if (self.extern_funcs.get(call.func_name)) |ext| {
            try appendOverloadCandidateUnique(&candidates, .{ .member_key = call.func_name, .kind = .extern_contract, .ext = ext });
        }

        // Probe argument types under a scope-state snapshot, then roll
        // back: the winning candidate's real validation below re-checks
        // (and consumes) from the restored state.
        var winners = std.array_list.Managed(OverloadCandidate).init(self.allocator);
        defer winners.deinit();
        var arg_tys = std.array_list.Managed(*ast.Type).init(self.allocator);
        defer arg_tys.deinit();
        {
            const marks = try self.snapshotOverloadProbeStates(scope);
            const probing = self.text_probing_overload;
            self.text_probing_overload = true;
            defer self.text_probing_overload = probing;
            defer {
                self.restoreOverloadProbeStates(marks);
                marks.deinit();
            }
            for (call.args) |arg| {
                try arg_tys.append(try self.checkExpr(arg, scope));
            }
            for (candidates.items) |candidate| {
                if (candidate.matches(call.args, arg_tys.items)) try winners.append(candidate);
            }
        }

        if (winners.items.len == 0) {
            const arg_desc = try self.renderArgTypesShort(arg_tys.items);
            defer self.allocator.free(arg_desc);
            const cand_desc = try self.renderCandidateList(call.func_name, candidates.items);
            defer self.allocator.free(cand_desc);
            self.setError("no overload of `{s}` matches the argument types ({s}); candidates: {s}", .{ call.func_name, arg_desc, cand_desc });
            return TypeError.TypeMismatch;
        }
        if (winners.items.len > 1) {
            const cand_desc = try self.renderCandidateList(call.func_name, winners.items);
            defer self.allocator.free(cand_desc);
            self.setError("AmbiguousCall: call to `{s}` matches multiple overloads: {s}", .{ call.func_name, cand_desc });
            return TypeError.AmbiguousCall;
        }

        const winner = winners.items[0];
        switch (winner.kind) {
            .func_decl => {
                const func = winner.func.?;
                try self.checkCallArgsAgainstFunc(func, call.args, scope, call.func_name, false);
                self.resolved_call_symbols.put(expr, winner.member_key) catch return TypeError.OutOfMemory;
                if (func.is_async) return try self.makeFutureType(func.ret_ty);
                return func.ret_ty;
            },
            .imported => {
                const sig = winner.imported_sig.?;
                try self.checkCallArgsAgainstSignature(sig.params, call.args, scope, call.func_name, false, sig.is_variadic);
                self.resolved_call_symbols.put(expr, winner.member_key) catch return TypeError.OutOfMemory;
                if (sig.is_async) return try self.makeFutureType(sig.ret_ty);
                return sig.ret_ty;
            },
            .extern_contract => {
                const ret = try self.checkExternContractCall(winner.ext.?, call, scope);
                self.resolved_call_symbols.put(expr, winner.member_key) catch return TypeError.OutOfMemory;
                return ret;
            },
        }
    }

    /// Goroutine syntax batch (DESIGN section 1): whether a type may
    /// cross a goroutine boundary as a spawn argument / channel
    /// payload component. Borrows dangle into the spawner frame,
    /// closures capture that frame by reference, and futures are
    /// bound to an executor; all three are rejected. Raw pointers
    /// are the sanctioned transfer mechanism (Box) and are followed
    /// so a pointer to a borrow-carrying struct is still caught.
    pub fn typeForbiddenAcrossBoundary(self: *TypeChecker, ty: *ast.Type, depth: usize) bool {
        if (depth > 8) return false;
        switch (ty.*) {
            .borrow, .closure, .future => return true,
            .pointer => |inner| return self.typeForbiddenAcrossBoundary(inner, depth + 1),
            .array => |arr| return self.typeForbiddenAcrossBoundary(arr.elem, depth + 1),
            .tuple => |tup| {
                for (tup.elems) |elem| if (self.typeForbiddenAcrossBoundary(elem, depth + 1)) return true;
                return false;
            },
            .user_defined => |ud| {
                if (self.structs.get(ud.name)) |decl| {
                    for (decl.fields) |field| if (self.typeForbiddenAcrossBoundary(field.ty, depth + 1)) return true;
                }
                return false;
            },
            else => return false,
        }
    }

    /// DEF-SLA-SPAWN-CLOSURE-BORROW-ESCAPE: whether a type is or
    /// contains a borrow. Unlike typeForbiddenAcrossBoundary this
    /// treats closures and futures as ordinary cargo: thread::spawn
    /// exists to move futures onto OS threads (the async pool) and
    /// its own argument is a closure, so only borrows — the values
    /// that alias the spawner frame — are poison at that boundary.
    fn typeContainsBorrow(self: *TypeChecker, ty: *ast.Type, depth: usize) bool {
        if (depth > 8) return false;
        switch (ty.*) {
            .borrow => return true,
            .pointer => |inner| return self.typeContainsBorrow(inner, depth + 1),
            .array => |arr| return self.typeContainsBorrow(arr.elem, depth + 1),
            .tuple => |tup| {
                for (tup.elems) |elem| if (self.typeContainsBorrow(elem, depth + 1)) return true;
                return false;
            },
            .user_defined => |ud| {
                if (self.structs.get(ud.name)) |decl| {
                    for (decl.fields) |field| if (self.typeContainsBorrow(field.ty, depth + 1)) return true;
                }
                return false;
            },
            else => return false,
        }
    }

    /// The closure literal handed to thread::spawn, peeling the
    /// move (`^`) wrapper; mirrors codegen's closureLiteralFromExpr.
    fn spawnClosureLiteralOf(expr: *const ast.Node) ?*const ast.ClosureLiteral {
        return switch (expr.*) {
            .closure_literal => |*lit| lit,
            .move_expr => |mv| spawnClosureLiteralOf(mv.expr),
            else => null,
        };
    }

    /// DEF-SLA-SPAWN-CLOSURE-BORROW-ESCAPE: the `go` boundary rejects
    /// borrowed spawn parameters (checkGoExpr), but a closure handed
    /// to thread::spawn runs on another OS thread while its captures
    /// are materialized from the spawner's frame slots, so frame
    /// places alias across the boundary. Three shapes are rejected
    /// at the spawn site:
    ///   - a borrow created inside the body against an enclosing
    ///     place (`modify(&number)`, `&local.field`, `&local[i]`);
    ///   - a borrow-typed (or borrow-containing) enclosing binding
    ///     used by the body (`let r = &number; spawn(^|| f(r))`);
    ///   - an assignment to an enclosing place from inside the body.
    /// Owned captures — Arc clones, futures, fn pointers, plain
    /// values — are the supported pattern and pass untouched, as do
    /// borrows of closure-local bindings (the thread's own frame).
    fn checkSpawnClosureBorrowEscape(self: *TypeChecker, lit: ast.ClosureLiteral, scope: *Scope) TypeError!void {
        var bound = std.StringHashMap(void).init(self.allocator);
        defer bound.deinit();
        var added = std.array_list.Managed([]const u8).init(self.allocator);
        defer added.deinit();
        for (lit.params) |p| try self.spawnGuardBind(&bound, &added, p.name);
        try self.walkSpawnBoundaryNode(lit.body, scope, &bound, &added);
    }

    fn spawnGuardBind(self: *TypeChecker, bound: *std.StringHashMap(void), added: *std.array_list.Managed([]const u8), name: []const u8) TypeError!void {
        _ = self;
        if (bound.contains(name)) return;
        bound.put(name, {}) catch return TypeError.OutOfMemory;
        added.append(name) catch return TypeError.OutOfMemory;
    }

    fn spawnGuardUnbindTo(self: *TypeChecker, bound: *std.StringHashMap(void), added: *std.array_list.Managed([]const u8), mark: usize) void {
        _ = self;
        while (added.items.len > mark) {
            const name = added.orderedRemove(added.items.len - 1);
            _ = bound.remove(name);
        }
    }

    fn walkSpawnBoundaryBlock(self: *TypeChecker, stmts: []const *ast.Node, scope: *Scope, bound: *std.StringHashMap(void), added: *std.array_list.Managed([]const u8)) TypeError!void {
        const mark = added.items.len;
        defer self.spawnGuardUnbindTo(bound, added, mark);
        for (stmts) |stmt| try self.walkSpawnBoundaryNode(stmt, scope, bound, added);
    }

    fn walkSpawnBoundaryNode(self: *TypeChecker, node: *const ast.Node, scope: *Scope, bound: *std.StringHashMap(void), added: *std.array_list.Managed([]const u8)) TypeError!void {
        switch (node.*) {
            .borrow_expr => |b| {
                if (rootIdentifier(b.expr)) |root| {
                    if (!bound.contains(root) and scope.lookup(root) != null) {
                        self.setError("thread::spawn: closure borrows `{s}` from the enclosing scope, which would dangle or race across the thread boundary; pass an owned value (such as an Arc clone) or a raw pointer instead", .{root});
                        return TypeError.BorrowEscape;
                    }
                }
                try self.walkSpawnBoundaryNode(b.expr, scope, bound, added);
            },
            .identifier => |name| {
                if (!bound.contains(name)) {
                    if (scope.lookup(name)) |sym| {
                        if (self.typeContainsBorrow(sym.ty, 0)) {
                            self.setError("thread::spawn: closure captures borrowed value `{s}` from the enclosing scope, which would dangle or race across the thread boundary; pass an owned value (such as an Arc clone) or a raw pointer instead", .{name});
                            return TypeError.BorrowEscape;
                        }
                    }
                }
            },
            .closure_literal => |inner| {
                const mark = added.items.len;
                for (inner.params) |p| try self.spawnGuardBind(bound, added, p.name);
                try self.walkSpawnBoundaryNode(inner.body, scope, bound, added);
                self.spawnGuardUnbindTo(bound, added, mark);
            },
            .let_stmt => |let| {
                try self.walkSpawnBoundaryNode(let.value, scope, bound, added);
                try self.spawnGuardBind(bound, added, let.name);
            },
            .const_stmt => |c| {
                try self.walkSpawnBoundaryNode(c.value, scope, bound, added);
                try self.spawnGuardBind(bound, added, c.name);
            },
            .var_stmt => |v| try self.spawnGuardBind(bound, added, v.name),
            .let_destructure_stmt => |let| {
                try self.walkSpawnBoundaryNode(let.value, scope, bound, added);
                for (let.names) |n| try self.spawnGuardBind(bound, added, n);
                if (let.rest_name) |n| try self.spawnGuardBind(bound, added, n);
            },
            .let_else_stmt => |let| {
                try self.walkSpawnBoundaryNode(let.value, scope, bound, added);
                try self.walkSpawnBoundaryBlock(let.else_block, scope, bound, added);
                for (let.pattern.bindings) |n| try self.spawnGuardBind(bound, added, n);
            },
            .assign_stmt => |assign| {
                if (rootIdentifier(assign.target)) |root| {
                    if (!bound.contains(root) and scope.lookup(root) != null) {
                        self.setError("thread::spawn: closure writes `{s}` in the enclosing scope, which would race across the thread boundary; pass an owned value (such as an Arc clone) or a raw pointer instead", .{root});
                        return TypeError.BorrowEscape;
                    }
                }
                try self.walkSpawnBoundaryNode(assign.target, scope, bound, added);
                try self.walkSpawnBoundaryNode(assign.value, scope, bound, added);
            },
            .block_stmt => |blk| try self.walkSpawnBoundaryBlock(blk.body, scope, bound, added),
            .arena_stmt => |a| try self.walkSpawnBoundaryBlock(a.body, scope, bound, added),
            .unsafe_expr => |ue| try self.walkSpawnBoundaryBlock(ue.body, scope, bound, added),
            .expr_stmt => |e| try self.walkSpawnBoundaryNode(e, scope, bound, added),
            .return_stmt => |ret| {
                if (ret.value) |v| try self.walkSpawnBoundaryNode(v, scope, bound, added);
            },
            .defer_stmt => |d| try self.walkSpawnBoundaryNode(d.call, scope, bound, added),
            .release_stmt => |rel| {
                if (!bound.contains(rel.var_name)) {
                    if (scope.lookup(rel.var_name)) |sym| {
                        if (self.typeContainsBorrow(sym.ty, 0)) {
                            self.setError("thread::spawn: closure releases borrowed value `{s}` from the enclosing scope, which would dangle or race across the thread boundary; pass an owned value (such as an Arc clone) or a raw pointer instead", .{rel.var_name});
                            return TypeError.BorrowEscape;
                        }
                    }
                }
            },
            .for_stmt => |f| {
                try self.walkSpawnBoundaryNode(f.start, scope, bound, added);
                if (f.end) |e| try self.walkSpawnBoundaryNode(e, scope, bound, added);
                const mark = added.items.len;
                try self.spawnGuardBind(bound, added, f.var_name);
                try self.walkSpawnBoundaryBlock(f.body, scope, bound, added);
                self.spawnGuardUnbindTo(bound, added, mark);
            },
            .while_stmt => |w| {
                try self.walkSpawnBoundaryNode(w.cond, scope, bound, added);
                const mark = added.items.len;
                if (w.let_pattern) |pat| for (pat.bindings) |n| try self.spawnGuardBind(bound, added, n);
                try self.walkSpawnBoundaryBlock(w.body, scope, bound, added);
                self.spawnGuardUnbindTo(bound, added, mark);
            },
            .if_expr => |ife| {
                try self.walkSpawnBoundaryNode(ife.cond, scope, bound, added);
                const mark = added.items.len;
                if (ife.let_chain) |chain| {
                    for (chain) |cond| {
                        try self.walkSpawnBoundaryNode(cond.value, scope, bound, added);
                        for (cond.pattern.bindings) |n| try self.spawnGuardBind(bound, added, n);
                    }
                }
                try self.walkSpawnBoundaryBlock(ife.then_block, scope, bound, added);
                self.spawnGuardUnbindTo(bound, added, mark);
                if (ife.else_block) |else_block| try self.walkSpawnBoundaryBlock(else_block, scope, bound, added);
            },
            .match_expr => |mat| {
                try self.walkSpawnBoundaryNode(mat.val, scope, bound, added);
                for (mat.cases) |case| {
                    const mark = added.items.len;
                    for (case.pattern.bindings) |n| try self.spawnGuardBind(bound, added, n);
                    if (case.guard) |g| try self.walkSpawnBoundaryNode(g, scope, bound, added);
                    try self.walkSpawnBoundaryBlock(case.body, scope, bound, added);
                    self.spawnGuardUnbindTo(bound, added, mark);
                }
            },
            .switch_expr => |swe| {
                try self.walkSpawnBoundaryNode(swe.val, scope, bound, added);
                for (swe.cases) |case| try self.walkSpawnBoundaryBlock(case.body, scope, bound, added);
            },
            .select_stmt => |sel| {
                for (sel.cases) |case| {
                    try self.walkSpawnBoundaryNode(case.call, scope, bound, added);
                    const mark = added.items.len;
                    if (case.bind_name) |n| try self.spawnGuardBind(bound, added, n);
                    if (case.bind_closed) |n| try self.spawnGuardBind(bound, added, n);
                    try self.walkSpawnBoundaryBlock(case.body, scope, bound, added);
                    self.spawnGuardUnbindTo(bound, added, mark);
                }
                if (sel.default_body) |b| try self.walkSpawnBoundaryBlock(b, scope, bound, added);
                if (sel.timeout_expr) |e| try self.walkSpawnBoundaryNode(e, scope, bound, added);
                if (sel.timeout_body) |b| try self.walkSpawnBoundaryBlock(b, scope, bound, added);
            },
            .go_expr => |g| try self.walkSpawnBoundaryNode(g.call, scope, bound, added),
            .call_expr => |call| {
                if (call.callee) |callee| try self.walkSpawnBoundaryNode(callee, scope, bound, added);
                for (call.args) |arg| try self.walkSpawnBoundaryNode(arg, scope, bound, added);
            },
            .binary_expr => |bin| {
                try self.walkSpawnBoundaryNode(bin.left, scope, bound, added);
                try self.walkSpawnBoundaryNode(bin.right, scope, bound, added);
            },
            .move_expr => |m| try self.walkSpawnBoundaryNode(m.expr, scope, bound, added),
            .deref_expr => |d| try self.walkSpawnBoundaryNode(d.expr, scope, bound, added),
            .cast_expr => |c| try self.walkSpawnBoundaryNode(c.expr, scope, bound, added),
            .try_expr => |t| try self.walkSpawnBoundaryNode(t.expr, scope, bound, added),
            .await_expr => |a| try self.walkSpawnBoundaryNode(a.expr, scope, bound, added),
            .field_expr => |f| try self.walkSpawnBoundaryNode(f.expr, scope, bound, added),
            .index_expr => |ix| {
                try self.walkSpawnBoundaryNode(ix.target, scope, bound, added);
                try self.walkSpawnBoundaryNode(ix.index, scope, bound, added);
            },
            .slice_expr => |s| {
                try self.walkSpawnBoundaryNode(s.target, scope, bound, added);
                try self.walkSpawnBoundaryNode(s.start, scope, bound, added);
                try self.walkSpawnBoundaryNode(s.end, scope, bound, added);
            },
            .struct_literal => |lit| {
                for (lit.fields) |field| try self.walkSpawnBoundaryNode(field.value, scope, bound, added);
                if (lit.update_expr) |u| try self.walkSpawnBoundaryNode(u, scope, bound, added);
            },
            .enum_literal => |lit| {
                for (lit.fields) |field| try self.walkSpawnBoundaryNode(field.value, scope, bound, added);
            },
            .tuple_literal => |lit| {
                for (lit.elements) |e| try self.walkSpawnBoundaryNode(e, scope, bound, added);
            },
            .array_literal => |lit| {
                for (lit.elements) |e| try self.walkSpawnBoundaryNode(e, scope, bound, added);
            },
            .repeat_array_literal => |lit| try self.walkSpawnBoundaryNode(lit.value, scope, bound, added),
            else => {},
        }
    }

    /// The goroutine entry receives exactly one word: pointer,
    /// word-sized scalar, function pointer, or a Chan handle.
    fn goParamIsWordOrPtr(ty: *ast.Type) bool {
        switch (ty.*) {
            .primitive => |prim| return prim != .void_type,
            .pointer, .fn_ptr => return true,
            .user_defined => |ud| return std.mem.eql(u8, ud.name, "Chan"),
            else => return false,
        }
    }

    fn checkGoExpr(self: *TypeChecker, expr: *ast.Node, go: ast.GoExpr, scope: *Scope) TypeError!*ast.Type {
        const call_node = go.call;
        if (call_node.* != .call_expr) return TypeError.CompileError;
        const call = call_node.call_expr;
        if (call.callee != null) {
            self.setError("go: closure literals cannot be spawned in this batch; name the function or pass a function value", .{});
            return TypeError.TypeMismatch;
        }
        if (call.associated_target != null) {
            self.setError("go: associated-function callees cannot be spawned; use a free function", .{});
            return TypeError.TypeMismatch;
        }
        var params: []const *ast.Type = &.{};
        var ret_ty: *ast.Type = undefined;
        var is_async = false;
        var entry_ty: *ast.Type = undefined;
        if (scope.lookup(call.func_name)) |sym| {
            switch (sym.ty.*) {
                .fn_ptr => |fp| {
                    params = fp.params;
                    ret_ty = fp.ret;
                    entry_ty = sym.ty;
                },
                .closure => {
                    self.setError("go: closure values cannot be spawned in this batch (the captured environment points into the spawner frame); use a named function and pass state explicitly", .{});
                    return TypeError.TypeMismatch;
                },
                else => {
                    self.setError("go: callee `{s}` is not a function value", .{call.func_name});
                    return TypeError.TypeMismatch;
                },
            }
        } else if (self.func_overload_sets.get(call.func_name)) |set| {
            // Goroutine entry resolution over an overload set: the member
            // must be unique at the call's arity (the entry signature is
            // fixed before the call itself is checked); the subsequent
            // checkExpr of the call runs full overload resolution.
            var found: ?*ast.FuncDecl = null;
            for (set.items) |func| {
                if (func.params.len != call.args.len) continue;
                if (found != null) {
                    self.setError("go: callee `{s}` is an overload set with several members taking {} argument(s); the spawn entry cannot choose between them - wrap the intended member in a named function", .{ call.func_name, call.args.len });
                    return TypeError.AmbiguousCall;
                }
                found = func;
            }
            const decl = found orelse {
                self.setError("go: callee `{s}` does not resolve to a free function taking {} argument(s) (method callees are not supported in this batch)", .{ call.func_name, call.args.len });
                return TypeError.TypeMismatch;
            };
            if (decl.is_extern) {
                self.setError("go: extern functions cannot be spawned; wrap the extern in an SLA function", .{});
                return TypeError.TypeMismatch;
            }
            var ps = std.array_list.Managed(*ast.Type).init(self.allocator);
            for (decl.params) |param| try ps.append(param.ty);
            params = try ps.toOwnedSlice();
            ret_ty = decl.ret_ty;
            is_async = decl.is_async;
            entry_ty = try self.makeFnPtrType(decl.abi, params, ret_ty);
        } else if (self.funcs.get(call.func_name)) |decl| {
            if (decl.is_extern) {
                self.setError("go: extern functions cannot be spawned; wrap the extern in an SLA function", .{});
                return TypeError.TypeMismatch;
            }
            if (decl.params.len != call.args.len) {
                self.setError("go: callee `{s}` does not resolve to a free function taking {} argument(s) (method callees are not supported in this batch)", .{ call.func_name, call.args.len });
                return TypeError.TypeMismatch;
            }
            var ps = std.array_list.Managed(*ast.Type).init(self.allocator);
            for (decl.params) |param| try ps.append(param.ty);
            params = try ps.toOwnedSlice();
            ret_ty = decl.ret_ty;
            is_async = decl.is_async;
            entry_ty = try self.makeFnPtrType(decl.abi, params, ret_ty);
        } else if (self.imported_function_signatures.get(call.func_name)) |sig| {
            if (sig.params.len != call.args.len) {
                self.setError("go: callee `{s}` does not resolve to a free function taking {} argument(s) (method callees are not supported in this batch)", .{ call.func_name, call.args.len });
                return TypeError.TypeMismatch;
            }
            var ps = std.array_list.Managed(*ast.Type).init(self.allocator);
            for (sig.params) |param| try ps.append(param.ty);
            params = try ps.toOwnedSlice();
            ret_ty = sig.ret_ty;
            is_async = sig.is_async;
            entry_ty = try self.makeFnPtrType(null, params, ret_ty);
        } else {
            self.setError("go: callee `{s}` does not resolve to a free function or function value (method callees are not supported in this batch)", .{call.func_name});
            return TypeError.UndefinedVariable;
        }
        // Ordinary call checking: argument types and ownership
        // consumption at the spawn point. F2-A C1: while this runs,
        // the move-arg escape route reports in the goroutine
        // category (arena values must not cross the spawn boundary).
        const prev_in_go_call = self.arena_in_go_call;
        self.arena_in_go_call = true;
        const call_check = self.checkExpr(call_node, scope);
        self.arena_in_go_call = prev_in_go_call;
        _ = try call_check;
        if (is_async) {
            self.setError("go: async function `{s}` cannot be spawned (goroutines run synchronous functions); drive it with a block_on wrapper in a synchronous function", .{call.func_name});
            return TypeError.TypeMismatch;
        }
        if (!lowering_rules.isVoidType(ret_ty)) {
            self.setError("go: spawned function `{s}` must return void (the goroutine entry discards results); wrap it if you need the value", .{call.func_name});
            return TypeError.TypeMismatch;
        }
        if (params.len > 1) {
            self.setError("go: spawned function `{s}` takes {} parameters; the goroutine entry convention is fn(ptr) - wrap the arguments in a heap struct (Box) and pass its pointer", .{ call.func_name, params.len });
            return TypeError.TypeMismatch;
        }
        if (params.len == 1) {
            if (params[0].* == .borrow) {
                self.setError("GoNonWordParam: spawned function `{s}` takes a borrowed parameter, which would dangle across the goroutine boundary; pass an owned value or a raw pointer instead", .{call.func_name});
                return TypeError.TypeMismatch;
            }
            if (!goParamIsWordOrPtr(params[0])) {
                self.setError("go: parameter of spawned function `{s}` must be a pointer or word-sized scalar (the entry receives one word); box larger values and pass the pointer", .{call.func_name});
                return TypeError.TypeMismatch;
            }
            const arg_ty = self.expr_types.get(call.args[0]) orelse return TypeError.CompileError;
            if (self.typeForbiddenAcrossBoundary(arg_ty, 0)) {
                self.setError("go: argument cannot cross a goroutine boundary (borrow, closure, and future values would dangle or pin an executor); move an owned value, box it, or share through a channel/global cell", .{});
                return TypeError.TypeMismatch;
            }
        }
        try self.go_entry_types.put(expr, entry_ty);
        return try self.makeU64Type();
    }

    /// Goroutine syntax batch (channels): if `ty` is a Chan<T> type
    /// (possibly behind a borrow/pointer peel), return the payload
    /// type T.
    pub fn chanPayloadTypeOf(ty: *ast.Type) ?*ast.Type {
        const peeled = lowering_rules.peelBorrowPointerType(ty);
        if (peeled.* != .user_defined) return null;
        if (!std.mem.eql(u8, peeled.user_defined.name, "Chan")) return null;
        if (peeled.user_defined.generics.len != 1) return null;
        return peeled.user_defined.generics[0];
    }

    pub fn makeChanType(self: *TypeChecker, payload_ty: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = payload_ty;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Chan", .generics = generics } };
        return ty;
    }

    fn makeVoidType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = .void_type };
        return ty;
    }

    /// Byte size of a value's storage at its address, following the
    /// shared ABI layout rules: scalars at their natural size, every
    /// user-defined value one handle word, tuples/arrays/structs by
    /// the aggregate layouts in lowering_rules. Null when the size
    /// cannot be determined (borrow/closure/future/infer payloads).
    pub fn payloadStorageSize(self: *TypeChecker, ty: *ast.Type) ?usize {
        switch (ty.*) {
            .primitive => |prim| return switch (prim) {
                .boolean, .u8, .i8 => 1,
                .u16, .i16 => 2,
                .u32, .i32, .f32 => 4,
                .u64, .i64, .usize, .isize, .f64, .integer, .float, .raw_ptr => 8,
                .va_list => 8,
                .void_type => null,
            },
            .pointer, .fn_ptr => return 8,
            .tuple => |tup| return lowering_rules.tupleAbiSize(tup),
            .array => |arr| {
                if (self.payloadStorageSize(arr.elem) == null) return null;
                return lowering_rules.inlineArraySize(arr);
            },
            .user_defined => |ud| {
                if (self.structs.get(ud.name)) |decl| return lowering_rules.structAbiSize(decl);
                // Builtin handle types with no struct declaration
                // (String, Vec, Chan, Box, ...): the transferred
                // value is the head word itself (8) — the heap
                // head it points to changes ownership with the
                // word (DESIGN section 2, C3).
                if (self.enums.get(ud.name)) |decl| {
                    var max_span: usize = 0;
                    for (decl.variants) |variant| {
                        var elems = std.array_list.Managed(*ast.Type).init(self.allocator);
                        defer elems.deinit();
                        for (variant.fields) |field| elems.append(field.ty) catch return null;
                        const span = lowering_rules.tupleAbiSize(.{ .elems = elems.items });
                        if (span > max_span) max_span = span;
                    }
                    return 8 + max_span;
                }
                return 8;
            },
            else => return null,
        }
    }

    // The text MPSC macros copy one word. Unlike Chan, they do not
    // negotiate an owned payload transfer or destroy queued objects.
    // Check the payload itself, not the borrowed Sender / Receiver.
    fn checkTextMpscWord(self: *TypeChecker, payload_ty: *ast.Type, operation: []const u8) TypeError!void {
        if (!self.check_text_outputs) return;
        if (!goParamIsWordOrPtr(payload_ty) or typeIsVaListValue(payload_ty) or self.typeForbiddenAcrossBoundary(payload_ty, 0)) {
            self.setError("MpscPayloadUnsupported: {s} requires a transferable single word, got {s}; borrowed and aggregate payloads have no text MPSC transfer contract", .{ operation, typeDesc(payload_ty) });
            return TypeError.TypeMismatch;
        }
    }

    /// Channel payload rules C1/C2 (DESIGN section 2): the payload
    /// must fit the runtime's fixed 16-byte slot under the ABI
    /// storage model, and must not carry borrows, closures, or
    /// futures across the goroutine boundary.
    pub fn validateChanPayload(self: *TypeChecker, payload_ty: *ast.Type, context: []const u8) TypeError!usize {
        if (self.typeForbiddenAcrossBoundary(payload_ty, 0)) {
            self.setError("{s}: channel payload cannot cross a goroutine boundary (borrow, closure, and future values would dangle or pin an executor); move an owned value, box it, or share through a global cell", .{context});
            return TypeError.TypeMismatch;
        }
        const size = self.payloadStorageSize(payload_ty) orelse {
            self.setError("{s}: channel payload type {s} has no fixed storage size", .{ context, typeDesc(payload_ty) });
            return TypeError.TypeMismatch;
        };
        if (size == 0 or size > 16) {
            self.setError("{s}: channel payload type {s} occupies {} bytes; channel slots hold at most 16 bytes - box larger values and send the pointer", .{ context, typeDesc(payload_ty), size });
            return TypeError.TypeMismatch;
        }
        return size;
    }

    /// Only a successful by-value ownership check may nominate an
    /// existing binding. Temporary and borrowed sources are not owners.
    fn textTransferredChanArgument(self: *TypeChecker, arg: *const ast.Node, scope: *Scope) ?*const ast.Node {
        if (!self.check_text_outputs or arg.* != .identifier) return null;
        const sym = scope.lookup(arg.identifier) orelse return null;
        if (sym.state != .consumed or !std.mem.eql(u8, sym.consumed_by_call orelse return null, "send")) return null;
        if (isBorrowLikeType(sym.ty) or self.typeIsCopyValue(sym.ty) or !self.literalFieldOwnsHandles(sym.ty, 0)) return null;
        return arg;
    }

    /// Intrinsic Chan method dispatch. The receiver has already been
    /// checked by the caller (recv_node_ty flow). Returns null when
    /// the name is not a channel operation.
    fn checkChanMethodCall(self: *TypeChecker, expr: *ast.Node, call: ast.CallExpr, payload_ty: *ast.Type, scope: *Scope) TypeError!?*ast.Type {
        const kind: ChanCallKind = if (std.mem.eql(u8, call.func_name, "send"))
            .send
        else if (std.mem.eql(u8, call.func_name, "recv"))
            .recv
        else if (std.mem.eql(u8, call.func_name, "close"))
            .close
        else if (std.mem.eql(u8, call.func_name, "destroy"))
            .destroy
        else if (std.mem.eql(u8, call.func_name, "len"))
            .len
        else if (std.mem.eql(u8, call.func_name, "cap"))
            .cap
        else
            return null;
        // Effect rule R2: send/recv are blocking operations; used
        // directly in an async function body they would park the
        // executor. Non-blocking alternatives (select with a
        // default/timeout) and the non-blocking ops stay legal.
        if (self.current_fn_is_async and (kind == .send or kind == .recv)) {
            self.setError("async: blocking channel {s} directly inside async function `{s}` is forbidden (it would park the executor); use a select with default/timeout, or move the channel work into a synchronous goroutine", .{ call.func_name, self.current_function_name orelse "?" });
            return TypeError.TypeMismatch;
        }
        switch (kind) {
            .send => {
                if (call.args.len != 2) return TypeError.InvalidArgsCount;
                _ = try self.validateChanPayload(payload_ty, "send");
                const arg_ty = try self.checkExpr(call.args[1], scope);
                if (!self.plainCallArgMatches(payload_ty, call.args[1], arg_ty)) {
                    self.setError("send: payload type mismatch: channel holds {s}", .{typeDesc(payload_ty)});
                    return TypeError.TypeMismatch;
                }
                const param = ast.Param{ .name = "value", .ty = payload_ty, .is_borrow = false, .is_move = false };
                // F2-A C1: escape route 5 — no arena-owned value may
                // be sent on a channel (goroutine boundary).
                try self.checkArenaChanSend(call.args[1], arg_ty, scope);
                try self.consumeCallArgIfMoved(scope, param, call.args[1], arg_ty, "send");
                try self.chan_calls.put(expr, .{
                    .kind = .send,
                    .payload_ty = payload_ty,
                    .text_transferred_argument = self.textTransferredChanArgument(call.args[1], scope),
                });
                return try self.makeVoidType();
            },
            .recv => {
                if (call.args.len != 1) return TypeError.InvalidArgsCount;
                _ = try self.validateChanPayload(payload_ty, "recv");
                try self.chan_calls.put(expr, .{ .kind = .recv, .payload_ty = payload_ty });
                return try self.makeTupleType(&.{ payload_ty, try self.makeBoolType() });
            },
            .close, .destroy => {
                if (call.args.len != 1) return TypeError.InvalidArgsCount;
                _ = try self.validateChanPayload(payload_ty, call.func_name);
                try self.chan_calls.put(expr, .{ .kind = kind, .payload_ty = payload_ty });
                return try self.makeVoidType();
            },
            .len, .cap => {
                if (call.args.len != 1) return TypeError.InvalidArgsCount;
                try self.chan_calls.put(expr, .{ .kind = kind, .payload_ty = payload_ty });
                return try self.makeU64Type();
            },
            .new => unreachable,
        }
    }

    /// Chan::new intrinsic (associated form). The payload type comes
    /// from the let's Chan<T> annotation via chan_new_pending; an
    /// unannotated creation is recorded and rejected at the end of
    /// checkProgram.
    fn checkChanNewCall(self: *TypeChecker, expr: *ast.Node, call: ast.CallExpr, scope: *Scope) TypeError!*ast.Type {
        if (call.args.len != 1) return TypeError.InvalidArgsCount;
        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
        const cap_ty = try self.checkExpr(call.args[0], scope);
        if (!isNumericType(cap_ty)) {
            self.setError("Chan::new: capacity must be an integer", .{});
            return TypeError.TypeMismatch;
        }
        try self.chan_new_seen.put(expr, {});
        if (self.chan_new_pending.get(expr)) |payload_ty| {
            try self.chan_calls.put(expr, .{ .kind = .new, .payload_ty = payload_ty });
            return try self.makeChanType(payload_ty);
        }
        const infer_ty = try self.makeInferType();
        try self.chan_calls.put(expr, .{ .kind = .new, .payload_ty = infer_ty });
        return try self.makeChanType(infer_ty);
    }

    /// Goroutine syntax batch: select statement validation. Case
    /// calls are validated here (not through checkExpr) because the
    /// operations must not execute at the select statement itself;
    /// their arguments are checked for types and ownership, and the
    /// intrinsic record is stored for the lowering.
    fn checkSelectStmt(self: *TypeChecker, sel: ast.SelectStmt, scope: *Scope, ret_ty: *ast.Type, current_loop_scope: ?*Scope) TypeError!void {
        if (sel.cases.len == 0) {
            self.setError("select requires at least one case", .{});
            return TypeError.TypeMismatch;
        }
        if (sel.default_body != null and sel.timeout_expr != null) {
            self.setError("select cannot have both a default case and a timeout case", .{});
            return TypeError.TypeMismatch;
        }
        if (self.current_fn_is_async and sel.default_body == null and sel.timeout_expr == null) {
            self.setError("async: blocking select (no default or timeout case) directly inside async function `{s}` is forbidden (it would park the executor)", .{self.current_function_name orelse "?"});
            return TypeError.TypeMismatch;
        }
        for (sel.cases) |case| {
            if (case.call.* != .call_expr) return TypeError.CompileError;
            const call = case.call.call_expr;
            if (call.args.len == 0) return TypeError.CompileError;
            const recv_ty = try self.checkExpr(call.args[0], scope);
            const payload_ty = chanPayloadTypeOf(recv_ty) orelse {
                self.setError("select case: receiver is not a Chan<T>", .{});
                return TypeError.TypeMismatch;
            };
            _ = try self.validateChanPayload(payload_ty, "select");
            const case_scope = try Scope.init(self.allocator, scope);
            try self.scope_pool.append(case_scope);
            switch (case.kind) {
                .recv => {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    try self.chan_calls.put(case.call, .{ .kind = .recv, .payload_ty = payload_ty });
                    if (case.bind_name) |bind_name| {
                        try self.defineSymbol(case_scope, bind_name, payload_ty, false);
                    }
                    if (case.bind_closed) |bind_closed| {
                        try self.defineSymbol(case_scope, bind_closed, try self.makeBoolType(), false);
                    }
                },
                .send => {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const arg_ty = try self.checkExpr(call.args[1], scope);
                    if (!self.plainCallArgMatches(payload_ty, call.args[1], arg_ty)) {
                        self.setError("select send case: payload type mismatch: channel holds {s}", .{typeDesc(payload_ty)});
                        return TypeError.TypeMismatch;
                    }
                    const param = ast.Param{ .name = "value", .ty = payload_ty, .is_borrow = false, .is_move = false };
                    // F2-A C1: escape route 5, select form.
                    try self.checkArenaChanSend(call.args[1], arg_ty, scope);
                    try self.consumeCallArgIfMoved(scope, param, call.args[1], arg_ty, "select send");
                    try self.chan_calls.put(case.call, .{ .kind = .send, .payload_ty = payload_ty });
                },
            }
            _ = try self.checkBlock(case.body, case_scope, ret_ty, null, current_loop_scope);
            // DEF-TEXT31-SELECT: the case bindings (bind_name /
            // bind_closed) live in case_scope, a PARENT of the body
            // block's own scope, so checkBlock's auto-cleanup —
            // which scans only the block's own scope — never
            // records them. A non-Copy case-let binding (an
            // aggregate payload) then stays Active at function
            // exit in the text codegen (MemoryLeak 1012). Record
            // their block-exit cleanups on the body block's last
            // statement, merged with any list checkBlock attached
            // there, under the same rules checkBlock applies to
            // block locals.
            if (case.body.len > 0) {
                const last_stmt = case.body[case.body.len - 1];
                if (last_stmt.* != .return_stmt and last_stmt.* != .break_stmt and last_stmt.* != .continue_stmt) {
                    var cleanup_list = self.cleanups.get(last_stmt) orelse std.array_list.Managed([]const u8).init(self.allocator);
                    var recorded = false;
                    for (case_scope.symbols.values()) |*sym| {
                        if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                            if (sym.ty.* == .primitive and sym.ty.primitive == .raw_ptr) continue;
                            if (self.issue013SkipApplies(case_scope, sym)) continue;
                            try cleanup_list.append(sym.name);
                            sym.state = .consumed;
                            recorded = true;
                        }
                    }
                    if (recorded) try self.cleanups.put(last_stmt, cleanup_list);
                }
            }
        }
        if (sel.timeout_expr) |timeout_expr| {
            const timeout_ty = try self.checkExpr(timeout_expr, scope);
            if (!isNumericType(timeout_ty)) {
                self.setError("select timeout must be an integer nanosecond count", .{});
                return TypeError.TypeMismatch;
            }
        }
        if (sel.default_body) |default_body| {
            const default_scope = try Scope.init(self.allocator, scope);
            try self.scope_pool.append(default_scope);
            _ = try self.checkBlock(default_body, default_scope, ret_ty, null, current_loop_scope);
        }
        if (sel.timeout_body) |timeout_body| {
            const timeout_scope = try Scope.init(self.allocator, scope);
            try self.scope_pool.append(timeout_scope);
            _ = try self.checkBlock(timeout_body, timeout_scope, ret_ty, null, current_loop_scope);
        }
    }

    fn receiverParamMatches(self: *TypeChecker, param: ast.Param, recv_ty: *ast.Type) bool {
        const recv = unwrappedReceiverType(recv_ty);
        if (param.is_borrow) return self.typesEqual(param.ty, recv);
        return self.typesEqual(param.ty, recv_ty) or self.typesEqual(param.ty, recv);
    }

    fn checkCallArgsAgainstFunc(
        self: *TypeChecker,
        func: *ast.FuncDecl,
        args: []const *ast.Node,
        scope: *Scope,
        call_name: []const u8,
        auto_borrow_receiver: bool,
    ) TypeError!void {
        // A variadic definition's parameter list ends in the VaList
        // parameter, which is not a call argument: callers supply the
        // fixed parameters plus trailing promoted arguments.
        var params = func.params;
        if (func.is_variadic and params.len > 0) {
            const last = params[params.len - 1];
            if (last.ty.* == .primitive and last.ty.primitive == .va_list) {
                params = params[0 .. params.len - 1];
            }
        }
        try self.checkCallArgsAgainstSignature(params, args, scope, call_name, auto_borrow_receiver, func.is_variadic);
    }

    /// Extern variadic batch: the C default argument promotion for one
    /// trailing argument, or null when the argument's type may not pass
    /// through `...` at all. Follows C11 6.5.2.2/6.3.1.1 exactly: integer
    /// types narrower than int promote to int (u8/u16 included - int
    /// represents all their values), float promotes to double.
    fn variadicPromotedType(self: *TypeChecker, arg: *const ast.Node, arg_ty: *ast.Type) TypeError!?*ast.Type {
        switch (arg_ty.*) {
            .primitive => |prim| {
                return switch (prim) {
                    .i8, .i16, .u8, .u16 => try self.makeI32Type(),
                    .f32 => try self.makeF64Type(),
                    .integer => blk: {
                        // Unannotated integer literal: int when it fits,
                        // long otherwise (C literal-through-varargs rule).
                        if (arg.* == .literal and arg.literal == .int_val) {
                            const v = arg.literal.int_val;
                            break :blk if (v >= std.math.minInt(i32) and v <= std.math.maxInt(i32)) try self.makeI32Type() else try self.makeI64Type();
                        }
                        break :blk try self.makeI64Type();
                    },
                    .float => try self.makeF64Type(),
                    .i32, .u32, .i64, .u64, .isize, .usize, .f64, .raw_ptr => arg_ty,
                    else => null,
                };
            },
            .pointer => return arg_ty,
            else => return null,
        }
    }

    /// Extern variadic batch: validate one trailing argument of a call
    /// to a variadic extern and record its promoted type for codegen.
    fn checkVariadicTrailingArg(
        self: *TypeChecker,
        arg: *ast.Node,
        scope: *Scope,
        call_name: []const u8,
    ) TypeError!void {
        if (arg.* == .move_expr or arg.* == .borrow_expr) {
            self.setError("variadic argument to {s} must be a plain scalar or raw pointer value; borrows and moves may not pass through `...`", .{call_name});
            return TypeError.TypeMismatch;
        }
        const arg_ty = try self.checkExpr(arg, scope);
        const promoted = (try self.variadicPromotedType(arg, arg_ty)) orelse {
            self.setError("variadic argument to {s} has type {s}, which may not pass through `...`: only scalars and raw pointers are allowed (aggregates, String/Vec handles, borrows and owned values are rejected; pass a raw *u8 for C strings)", .{ call_name, typeDesc(arg_ty) });
            return TypeError.TypeMismatch;
        };
        self.variadic_promotions.put(arg, promoted) catch return TypeError.OutOfMemory;
    }

    fn checkCallArgsAgainstSignature(
        self: *TypeChecker,
        params: []const ast.Param,
        args: []const *ast.Node,
        scope: *Scope,
        call_name: []const u8,
        auto_borrow_receiver: bool,
        is_variadic: bool,
    ) TypeError!void {
        if (is_variadic) {
            if (args.len < params.len) {
                self.setError("call to variadic function {s} needs at least {} arguments ({} fixed), got {}", .{ call_name, params.len, params.len, args.len });
                return TypeError.InvalidArgsCount;
            }
        } else if (params.len != args.len) return TypeError.InvalidArgsCount;
        const fixed_count = if (is_variadic) params.len else args.len;
        // View-types stage 1: pairwise field-place overlap validation
        // for this call's arguments (runs before per-arg checking so
        // overlapping borrows are reported as borrow conflicts).
        const move_start = self.pending_field_moves.items.len;
        errdefer self.pending_field_moves.shrinkRetainingCapacity(move_start);
        try self.checkCallArgPlaceOverlaps(params, args[0..fixed_count], scope, call_name, self.funcs.get(call_name), 0, null);
        for (params, args[0..fixed_count], 0..) |param, arg, i| {
            // E_res: moving a view into a ^ parameter escapes it.
            if (param.is_move and self.isViewExpr(arg)) {
                self.setError("BorrowEscape: a borrow view may not be moved into parameter `{s}` of `{s}` (v1 borrows are non-escaping)", .{ param.name, call_name });
                return TypeError.BorrowEscape;
            }
            if (param.is_move and arg.* != .move_expr) return TypeError.TypeMismatch;
            if (param.is_borrow) {
                if (dynTraitName(param.ty)) |trait_name| {
                    const arg_ty = try self.checkExpr(arg, scope);
                    if (dynDispatchTraitName(arg_ty)) |arg_trait_name| {
                        if (!self.traitExtendsTrait(arg_trait_name, trait_name)) return TypeError.TypeMismatch;
                        continue;
                    }
                    const concrete_ty = switch (arg_ty.*) {
                        .borrow => |inner| inner,
                        else => null,
                    } orelse return TypeError.TypeMismatch;
                    if (!self.typeImplementsTrait(concrete_ty, trait_name)) return TypeError.TypeMismatch;
                    self.dyn_borrow_args.put(arg, trait_name) catch return TypeError.OutOfMemory;
                    continue;
                }
            }
            if (auto_borrow_receiver and i == 0 and param.is_borrow and arg.* != .borrow_expr) {
                const arg_ty = try self.checkExpr(arg, scope);
                const effective_ty = switch (arg_ty.*) {
                    .borrow => |inner| inner,
                    else => unwrapBorrowForCallArg(arg, arg_ty),
                };
                if (dynTraitName(param.ty)) |target_trait| {
                    if (dynDispatchTraitName(effective_ty)) |arg_trait_name| {
                        if (!self.traitExtendsTrait(arg_trait_name, target_trait)) return TypeError.TypeMismatch;
                        continue;
                    }
                }
                // DEF-VECNEW: same Vec element strictness as the other
                // call-arg branches.
                // DEF-VECNEW-EMPTY-REOPEN (Muse DM 31363): record the
                // borrow; rejection moved to the read site (index_expr).
                self.markBorrowedInferVec(param.ty, arg, arg_ty, scope);
                if (!self.typesEqual(param.ty, effective_ty) or !self.vecTypesStrictMatch(param.ty, effective_ty)) return TypeError.TypeMismatch;
                continue;
            }
            if (param.ty.* == .borrow) {
                const arg_ty = try self.checkExpr(arg, scope);
                if (canCoerceBorrowArrayToBorrowSlice(self, param.ty, arg_ty)) {
                    self.array_to_slice_borrow_args.put(arg, {}) catch return TypeError.OutOfMemory;
                    continue;
                }
                // DEF-VECNEW-EMPTY-REOPEN (Muse DM 31363): record the
                // borrow; rejection moved to the read site (index_expr).
                self.markBorrowedInferVec(param.ty, arg, arg_ty, scope);
                if (arg_ty.* != .borrow or !self.typesEqual(param.ty.borrow, arg_ty.borrow) or !self.vecTypesStrictMatch(param.ty.borrow, arg_ty.borrow)) return TypeError.TypeMismatch;
                continue;
            }
            if (param.is_borrow and arg.* != .borrow_expr) {
                const arg_ty = try self.checkExpr(arg, scope);
                // DEF-VECNEW-EMPTY-REOPEN (Muse DM 31363): record the
                // borrow; rejection moved to the read site (index_expr).
                self.markBorrowedInferVec(param.ty, arg, arg_ty, scope);
                if (arg_ty.* != .borrow or !self.typesEqual(param.ty, arg_ty.borrow) or !self.vecTypesStrictMatch(param.ty, arg_ty.borrow)) return TypeError.TypeMismatch;
                continue;
            }
            if (!param.is_move and !param.is_borrow and
                (arg.* == .move_expr or (arg.* == .borrow_expr and param.ty.* != .pointer)))
            {
                self.setError("Call to {s} passes capability argument to plain parameter {s}", .{ call_name, param.name });
                return TypeError.TypeMismatch;
            }
            const arg_ty = try self.checkExpr(arg, scope);
            if (!self.plainCallArgMatches(param.ty, arg, arg_ty)) return TypeError.TypeMismatch;
            // #1: reject silent integer-width array mismatches ([i64;N] vs [i32;N]).
            if (!self.arrayCallArgStrictMatches(param.ty, arg_ty)) {
                self.setError("TypeMismatch in call to {s}: array element type mismatch (param {s} vs arg {s}, stride differs)", .{ call_name, typeDesc(param.ty), typeDesc(arg_ty) });
                return TypeError.TypeMismatch;
            }
            if ((arg.* == .tuple_literal or arg.* == .array_literal) and
                self.typesEqual(arg_ty, param.ty))
            {
                self.expr_types.put(arg, param.ty) catch return TypeError.OutOfMemory;
            }
            // REG-BR-6: a plain by-value argument of a non-Copy owned type
            // moves the binding at the SA level. Record that consumption
            // here so a second use is diagnosed by the checker (naming the
            // variable and this call) instead of reaching the SA referee.
            // F2-A C1: escape route 3 runs first — an arena-owned value
            // may not be moved into any callee at all. Method calls on
            // a same-domain arena receiver are exempt (intra-domain
            // transfer, e.g. pushing an arena String into an arena Vec).
            const arena_receiver_domain: ?u32 = if (auto_borrow_receiver and args.len > 0) self.arenaPlaceDomainOf(args[0], scope) else null;
            try self.checkArenaMoveArg(arg, arg_ty, scope, call_name, arena_receiver_domain);
            // DEF-deep-copy: a preserved by-value argument is
            // materialized through the record copy routine, which has
            // no clone for map/set fields; copying would alias the
            // source's map under a second owner. Reject here, naming
            // the offending type, instead of emitting the aliasing
            // copy (the emitters also refuse as a backstop).
            if (self.callArgShallowCopyPreserved(arg, param, arg_ty)) {
                if (self.uncloneableTypeName(arg_ty, 0)) |bad_name| {
                    self.setError("UncloneableCopy: argument of type `{s}` passed to `{s}` must be copied because the source stays live, but its closure contains {s}, which has no clone - pass it by borrow, or keep the {s} outside the copied value", .{ typeDesc(arg_ty), call_name, bad_name, bad_name });
                    return TypeError.CompileError;
                }
            }
            // DEF-STRING-STR-CONTRACT: a String value coerced to a Str
            // view is NOT moved into the callee -- only its ptr/len
            // slots are read -- so the source binding stays live and
            // drops at its own scope exit. Skipping the move keeps the
            // drop planner from leaving it Active at function exit.
            if (!self.str_view_coerce_args.contains(arg)) {
                try self.consumeCallArgIfMoved(scope, param, arg, arg_ty, call_name);
            }
        }
        if (is_variadic) {
            for (args[fixed_count..]) |arg| {
                try self.checkVariadicTrailingArg(arg, scope, call_name);
            }
        }
        // SEG93: commit this call's field moves only after every
        // argument expression has been checked.
        try self.flushFieldMoves(move_start);
    }

    fn checkStaticCallBySymbol(
        self: *TypeChecker,
        expr: *ast.Node,
        symbol: []const u8,
        args: []const *ast.Node,
        scope: *Scope,
        call_name: []const u8,
        auto_borrow_receiver: bool,
    ) TypeError!?*ast.Type {
        if (self.funcs.get(symbol)) |func| {
            try self.checkCallArgsAgainstFunc(func, args, scope, call_name, auto_borrow_receiver);
            self.resolved_call_symbols.put(expr, symbol) catch return TypeError.OutOfMemory;
            if (func.is_async) return try self.makeFutureType(func.ret_ty);
            return func.ret_ty;
        }
        if (self.imported_function_signatures.get(symbol)) |signature| {
            try self.checkCallArgsAgainstSignature(signature.params, args, scope, call_name, auto_borrow_receiver, signature.is_variadic);
            self.resolved_call_symbols.put(expr, symbol) catch return TypeError.OutOfMemory;
            if (signature.is_async) return try self.makeFutureType(signature.ret_ty);
            return signature.ret_ty;
        }
        return null;
    }

    fn protocolIterableElementType(self: *TypeChecker, ty: *ast.Type) ?*ast.Type {
        const len_func = self.methodForType(ty, "iter_len") orelse return null;
        const at_func = self.methodForType(ty, "iter_at") orelse return null;
        if (len_func.params.len != 1 or at_func.params.len != 2) return null;
        if (!self.receiverParamMatches(len_func.params[0], ty)) return null;
        if (!self.receiverParamMatches(at_func.params[0], ty)) return null;
        if (!isNumericType(len_func.ret_ty)) return null;
        if (!isNumericType(at_func.params[1].ty)) return null;
        return at_func.ret_ty;
    }

    fn unwrapBorrowForCallArg(arg: *const ast.Node, arg_ty: *ast.Type) *ast.Type {
        if (arg.* == .borrow_expr and arg_ty.* == .borrow) return arg_ty.borrow;
        return arg_ty;
    }

    /// DEF-STRING-STR-CONTRACT (S05 ruling A, Zig chain): a raw String
    /// value flowing into a `Str` expectation takes a zero-copy ptr+len
    /// view at the call/let site. Mirror of the Rust S05
    /// `expr_str_kind(...) == Raw` gate: string literals, raw String
    /// handles and bindings inferred from a literal are coercible;
    /// a borrow (`&String`) or move is NOT (M4 deref lowering is a
    /// separate, still-loud shape, matching the Rust side).
    fn canStringToStrView(self: *TypeChecker, param_ty: *const ast.Type, arg: *const ast.Node, arg_ty: *const ast.Type) bool {
        _ = self;
        if (param_ty.* != .user_defined or !std.mem.eql(u8, param_ty.user_defined.name, "Str")) return false;
        if (arg.* == .borrow_expr or arg.* == .move_expr) return false;
        if (arg.* == .literal and arg.literal == .string_val) return true;
        if (isStringType(arg_ty)) return true;
        // A string literal bound to an unannotated let keeps its
        // standalone raw_ptr type (refineStringLiteralArg only fires
        // for a String/infer slot). That binding still holds a Slice
        // record, the same shape the format/println raw_ptr arms read.
        return arg_ty.* == .primitive and arg_ty.primitive == .raw_ptr and arg.* == .identifier;
    }

    fn plainCallArgMatches(self: *TypeChecker, param_ty: *const ast.Type, arg: *const ast.Node, arg_ty: *ast.Type) bool {
        if (self.typesEqual(@constCast(param_ty), unwrapBorrowForCallArg(arg, arg_ty))) {
            // DEF-VECNEW: a loose typesEqual match is not enough for
            // Vec/GrowVec — the element types must also agree strictly,
            // or a Vec<i64> built from bare literals silently flows
            // into a Vec<u8> parameter and reads misalign.
            return self.vecTypesStrictMatch(param_ty, unwrapBorrowForCallArg(arg, arg_ty));
        }
        if (self.canStringToStrView(param_ty, arg, arg_ty)) {
            self.str_view_coerce_args.put(@constCast(arg), {}) catch return false;
            return true;
        }
        if (arg.* == .literal and arg.literal == .string_val and isStringType(param_ty)) return true;
        if (arg.* == .borrow_expr and arg_ty.* == .borrow and canCoerceBorrowArrayToBorrowSlice(self, @constCast(param_ty), arg_ty)) {
            self.array_to_slice_borrow_args.put(@constCast(arg), {}) catch return false;
            return true;
        }
        if (arg.* != .borrow_expr or arg_ty.* != .borrow) return false;
        return switch (param_ty.*) {
            .pointer => |inner| self.typesEqual(inner, arg_ty.borrow),
            else => false,
        };
    }

    /// (lvi): calls through a fn-typed value (the closure and fn_ptr
    /// call arms) carry parameter types as bare `*ast.Type`, where a
    /// borrow parameter is a `.borrow` type node. Mirror the
    /// named-path borrow branch of `checkCallArgsAgainstSignature`:
    /// a borrow parameter requires a borrow argument of the same
    /// inner type, with the borrow-array -> borrow-slice coercion
    /// registered for codegen. `plainCallArgMatches` alone cannot
    /// match a `.borrow` expectation (it unwraps the argument's
    /// borrow before comparing), so fn values with borrow parameters
    /// were uncallable.
    fn fnValueCallArgMatches(self: *TypeChecker, param_ty: *const ast.Type, arg: *const ast.Node, arg_ty: *ast.Type) bool {
        if (param_ty.* == .borrow) {
            if (canCoerceBorrowArrayToBorrowSlice(self, @constCast(param_ty), arg_ty)) {
                self.array_to_slice_borrow_args.put(@constCast(arg), {}) catch return false;
                return true;
            }
            return arg_ty.* == .borrow and self.typesEqual(param_ty.borrow, arg_ty.borrow);
        }
        return self.plainCallArgMatches(param_ty, arg, arg_ty);
    }

    /// #1: array element width must match exactly (stride safety).
    /// `typesEqual` is intentionally permissive across integer widths
    /// (i32 vs i64), but `[i64;N]` storage (8B stride) read as `[i32;N]`
    /// (4B stride) yields silent wrong values on the SA-text backend.
    /// Generic `.integer`/`.float` still matches any width.
    fn arrayElemStrictEqual(self: *TypeChecker, param_elem: *const ast.Type, arg_elem: *const ast.Type) bool {
        if (param_elem.* == .primitive and arg_elem.* == .primitive) {
            const pa = param_elem.primitive;
            const pb = arg_elem.primitive;
            if (pa == pb) return true;
            if (pa == .integer) return isAnyIntegerType(arg_elem);
            if (pb == .integer) return isAnyIntegerType(param_elem);
            if (pa == .float) return isAnyFloatType(arg_elem);
            if (pb == .float) return isAnyFloatType(param_elem);
            return false;
        }
        if (param_elem.* == .array and arg_elem.* == .array) {
            if (param_elem.array.len != arg_elem.array.len) return false;
            return self.arrayElemStrictEqual(param_elem.array.elem, arg_elem.array.elem);
        }
        if (param_elem.* == .tuple and arg_elem.* == .tuple) {
            if (param_elem.tuple.elems.len != arg_elem.tuple.elems.len) return false;
            for (param_elem.tuple.elems, arg_elem.tuple.elems) |pe, ae| {
                if (!self.arrayElemStrictEqual(pe, ae)) return false;
            }
            return true;
        }
        return self.typesEqual(@constCast(param_elem), @constCast(arg_elem));
    }

    fn arrayCallArgStrictMatches(self: *TypeChecker, param_ty: *const ast.Type, arg_ty: *ast.Type) bool {
        const p_arr = if (param_ty.* == .array) param_ty.array else return true;
        const a_arr = if (arg_ty.* == .array) arg_ty.array else return true;
        if (p_arr.len != a_arr.len) return false;
        return self.arrayElemStrictEqual(p_arr.elem, a_arr.elem);
    }

    /// DEF-VECNEW: Vec/GrowVec element types must match strictly at
    /// value-flow boundaries (call args, let bindings, assignments,
    /// returns). An unannotated Vec concretizes its element type on
    /// first push (i64 for bare integer literals), so a Vec<i64> built
    /// that way must not flow into a Vec<u8> slot — the strides differ
    /// (8 vs 1) and reads go wrong silently (b0=0 b1=0 b2=0 instead of
    /// 104/101/108). Mirrors arrayCallArgStrictMatches. `.infer`
    /// (empty, never pushed) and literal element types (.integer /
    /// .float) still adapt via the arrayElemStrictEqual fallback, so
    /// only concrete width mismatches are rejected. (A one-sided
    /// `.infer` rejection was tried and reverted: it breaks the
    /// annotation pattern `let v: Vec<u8> = Vec::new();` and 7
    /// existing tests. The empty-Vec-passed-to-be-filled case
    /// — defect 2, callee pushes u8 while the caller reads at the
    /// default i64 stride — needs call-site unification, a separate
    /// item, not a rejection here.)
    /// DEF-VECNEW-EMPTY: a named Vec<infer> binding that was never
    /// concretized in its own scope must not flow into a &Vec<T> borrow
    /// slot. The binding reads at the default i64 stride while the
    /// callee writes at the concrete stride through the borrow —
    /// silent misread (vals2_b/vals_v3). Reject loudly with
    /// TypeMismatch. Only a named binding (identifier, optionally
    /// under & or ^) is pinned; a temporary (e.g. a bare `Vec::new()`
    /// passed directly) adapts to the callee and is not rejected.
    /// Borrow-only: a by-value Vec<infer> argument is NOT rejected
    /// here — the callee owns the value and the caller reads back only
    /// what the callee returns (T8 alone passes; the DEF-VECNEW
    /// positive control `let e = Vec::new(); len_only(e)` must keep
    /// checking clean). The let-annotation pattern
    /// `let v: Vec<u8> = Vec::new();` is a value binding, not a call
    /// arg, so it is unaffected. A one-sided `.infer` rejection inside
    /// vecTypesStrictMatch was tried and reverted (it breaks that
    /// annotation pattern); this check lives only on the borrow
    /// call-arg paths, where the concrete element type is known.
    /// DEF-VECNEW-EMPTY-REOPEN (Muse DM 31363): record that a named
    /// Vec<infer> binding flowed into a &Vec<T> borrow slot while
    /// still .infer. The rejection moved from the borrow call site
    /// to the read site (index_expr): only a read of this binding
    /// while it is STILL .infer rejects. If the binding is
    /// concretized between the borrow and the read, the read passes.
    /// This replaces the old call-site rejection (which false-
    /// positived on tar's borrow-then-push-then-read shape).
    fn markBorrowedInferVec(self: *TypeChecker, param_ty: *const ast.Type, arg: *const ast.Node, arg_ty: *ast.Type, scope: *Scope) void {
        if (!self.namedVecInferIntoConcreteVec(param_ty, arg, arg_ty)) return;
        var inner_arg = arg;
        while (inner_arg.* == .borrow_expr or inner_arg.* == .move_expr) {
            inner_arg = if (inner_arg.* == .borrow_expr) inner_arg.borrow_expr.expr else inner_arg.move_expr.expr;
        }
        if (inner_arg.* != .identifier) return;
        if (scope.lookup(inner_arg.identifier)) |sym| {
            sym.borrowed_as_infer_vec = true;
        }
    }

    fn namedVecInferIntoConcreteVec(self: *TypeChecker, param_ty: *const ast.Type, arg: *const ast.Node, arg_ty: *ast.Type) bool {
        _ = self;
        var inner_arg = arg;
        while (inner_arg.* == .borrow_expr or inner_arg.* == .move_expr) {
            inner_arg = if (inner_arg.* == .borrow_expr) inner_arg.borrow_expr.expr else inner_arg.move_expr.expr;
        }
        if (inner_arg.* != .identifier) return false;
        const p_elem = lowering_rules.vecLikeElementType(@constCast(param_ty)) orelse return false;
        const a_elem = lowering_rules.vecLikeElementType(unwrapBorrowForCallArg(arg, arg_ty)) orelse return false;
        if (a_elem.* != .infer) return false;
        if (p_elem.* == .infer) return false;
        if (p_elem.* == .primitive and (p_elem.primitive == .integer or p_elem.primitive == .float)) return false;
        return true;
    }

    fn vecTypesStrictMatch(self: *TypeChecker, expected: *const ast.Type, actual: *const ast.Type) bool {
        const e_elem = lowering_rules.vecLikeElementType(expected) orelse return true;
        const a_elem = lowering_rules.vecLikeElementType(actual) orelse return true;
        return self.arrayElemStrictEqual(e_elem, a_elem);
    }

    /// F2+F10 (X_checker_unified): width-exact structural equality.
    /// Unlike typesEqual (which treats all integer widths as
    /// interchangeable), two types are strictly equal only when every
    /// primitive matches exactly. `.infer` is never strictly equal:
    /// an unpinned inference still needs a concrete type. Used to
    /// detect the width-only mismatches that expected-type
    /// unification may repair; anything else is left untouched.
    fn typesStrictEqual(self: *TypeChecker, a: *ast.Type, b: *ast.Type) bool {
        if (a.* == .infer or b.* == .infer) return false;
        if (std.meta.activeTag(a.*) != std.meta.activeTag(b.*)) return false;
        switch (a.*) {
            .infer => return false,
            .primitive => |pa| return pa == b.primitive,
            .pointer => |pa| return self.typesStrictEqual(pa, b.pointer),
            .borrow => |ba| return self.typesStrictEqual(ba, b.borrow),
            .array => |aa| return aa.len == b.array.len and self.typesStrictEqual(aa.elem, b.array.elem),
            .tuple => |ta| {
                if (ta.elems.len != b.tuple.elems.len) return false;
                for (ta.elems, b.tuple.elems) |ea, eb| if (!self.typesStrictEqual(ea, eb)) return false;
                return true;
            },
            .future => |fa| return self.typesStrictEqual(fa, b.future),
            .closure => |ca| {
                if (ca.params.len != b.closure.params.len) return false;
                for (ca.params, b.closure.params) |pa, pb| if (!self.typesStrictEqual(pa, pb)) return false;
                return self.typesStrictEqual(ca.ret, b.closure.ret);
            },
            .fn_ptr => |fa| {
                if (fa.is_variadic != b.fn_ptr.is_variadic) return false;
                if (fa.params.len != b.fn_ptr.params.len) return false;
                for (fa.params, b.fn_ptr.params) |pa, pb| if (!self.typesStrictEqual(pa, pb)) return false;
                return self.typesStrictEqual(fa.ret, b.fn_ptr.ret);
            },
            .user_defined => |uda| {
                if (!std.mem.eql(u8, uda.name, b.user_defined.name)) return false;
                if (uda.generics.len != b.user_defined.generics.len) return false;
                for (uda.generics, b.user_defined.generics) |ga, gb| if (!self.typesStrictEqual(ga, gb)) return false;
                return true;
            },
        }
    }

    /// F2+F10 (X_checker_unified): unify a struct-literal field
    /// value's inferred element type with the field's declared element
    /// type. Root cause: an unadorned integer literal defaults to i64,
    /// so a value built from such literals (`Vec::new()` + push, or a
    /// let-bound array literal) is laid out at i64 stride, while the
    /// field is declared i32 and every read uses i32 stride -- a
    /// runtime panic with no check-time error, because typesEqual
    /// treats all integer widths as interchangeable. The fix is
    /// applied at the struct-literal store, the single point where
    /// the expected type is known: the value's inferred element type
    /// is re-pinned to the field's, so the value is built at the
    /// declared stride from the start and no conversion is needed.
    /// Only width-only mismatches (typesEqual true, strict false) are
    /// touched; genuinely different types are left to the existing
    /// TypeMismatch diagnostic, and value shapes with no local
    /// literal initializer (parameters, call results, field reads)
    /// are left untouched.
    fn unifyStructFieldExpectedElemType(self: *TypeChecker, field_ty: *ast.Type, value_ty: *ast.Type, value: *const ast.Node, scope: *Scope) TypeError!void {
        if (self.typesStrictEqual(field_ty, value_ty)) return;
        if (!self.typesEqual(field_ty, value_ty)) return;
        // A binding stored into two fields with different-width
        // element types is ambiguous: the value has one layout, so
        // the second store cannot also be satisfied. Reject loudly
        // instead of silently re-pinning (last-writer-wins) and
        // miscompiling the first store.
        if (value.* == .identifier) {
            if (scope.lookup(value.identifier)) |sym| {
                if (sym.expected_unified_ty) |prev| {
                    if (!self.typesStrictEqual(prev, field_ty)) {
                        self.setError("TypeMismatch in struct literal field: binding `{s}` was already unified to element type `{s}` by an earlier struct-literal store and cannot also satisfy `{s}` (element types differ only in integer width); annotate the binding's element type explicitly", .{ value.identifier, typeDesc(prev), typeDesc(field_ty) });
                        return TypeError.TypeMismatch;
                    }
                }
            }
        }
        if (field_ty.* == .array and value_ty.* == .array and field_ty.array.len == value_ty.array.len) {
            try self.unifyArrayFieldValue(field_ty, value, scope);
            return;
        }
        if (vecElementType(field_ty)) |field_elem| {
            if (vecElementType(value_ty)) |_| {
                try self.unifyVecFieldValue(field_ty, field_elem, value, scope);
                return;
            }
        }
    }

    fn unifyArrayFieldValue(self: *TypeChecker, field_ty: *ast.Type, value: *const ast.Node, scope: *Scope) TypeError!void {
        switch (value.*) {
            .array_literal, .repeat_array_literal => {
                // Direct literal (Part A also covers this at codegen
                // via expected_ty; recording the field type here keeps
                // the checker's own records consistent).
                try self.expr_types.put(value, field_ty);
            },
            .identifier => |name| {
                const sym = scope.lookup(name) orelse return;
                const init_node = sym.init_node orelse return;
                switch (init_node.*) {
                    .array_literal, .repeat_array_literal => {
                        // The literal is emitted at the let site; its
                        // layout comes from the recorded node type
                        // (genArrayLiteralInto), so re-pinning the node
                        // type rebuilds it at the field's stride.
                        try self.expr_types.put(init_node, field_ty);
                        sym.ty = field_ty;
                        sym.expected_unified_ty = field_ty;
                        try self.expr_types.put(value, field_ty);
                    },
                    else => {},
                }
            },
            else => {},
        }
    }

    fn unifyVecFieldValue(self: *TypeChecker, field_ty: *ast.Type, field_elem: *ast.Type, value: *const ast.Node, scope: *Scope) TypeError!void {
        switch (value.*) {
            .call_expr => |call| {
                // Direct Vec::new() / vec(...) in the field: record
                // the field type for the call node (codegen's vec arm
                // reads expr_types for the element type).
                if ((call.associated_target != null and std.mem.eql(u8, call.associated_target.?, "Vec") and std.mem.eql(u8, call.func_name, "new")) or
                    (call.associated_target == null and std.mem.eql(u8, call.func_name, "vec")))
                {
                    try self.expr_types.put(value, field_ty);
                }
            },
            .identifier => |name| {
                const sym = scope.lookup(name) orelse return;
                // Re-pin the binding's Vec element type to the field's.
                // The binding's type object is the same one the push
                // refinement installed (and the same one every push
                // receiver recording aliases), so rewriting it in
                // place re-points all of them at once: pushes store
                // at the field's stride, reads already do.
                if (sym.ty.* == .user_defined and std.mem.eql(u8, sym.ty.user_defined.name, "Vec") and sym.ty.user_defined.generics.len == 1) {
                    const new_generics = try self.allocator.alloc(*ast.Type, 1);
                    new_generics[0] = field_elem;
                    sym.ty.* = .{ .user_defined = .{ .name = "Vec", .generics = new_generics } };
                } else {
                    return;
                }
                sym.expected_unified_ty = field_ty;
                try self.expr_types.put(value, field_ty);
                // Also re-pin the initializer call node when it is a
                // Vec::new() (keeps the checker's records consistent;
                // codegen's Vec::new arm takes no size from it).
                if (sym.init_node) |init_node| {
                    if (init_node.* == .call_expr) {
                        try self.expr_types.put(init_node, field_ty);
                    }
                }
            },
            else => {},
        }
    }

    fn isNumericType(ty: *const ast.Type) bool {
        return lowering_rules.isNumericType(ty);
    }

    fn isCellValueType(ty: *const ast.Type) bool {
        return lowering_rules.isCellValueType(ty);
    }

    fn isPollScalarValueType(ty: *const ast.Type) bool {
        return lowering_rules.isPollScalarValueType(ty);
    }

    fn isRawPtrAliasType(ty: *const ast.Type) bool {
        return lowering_rules.isRawPtrAliasType(ty);
    }

    fn isPointerValueType(ty: *const ast.Type) bool {
        return lowering_rules.isPointerValueType(ty);
    }

    fn valueAssignableTo(self: *TypeChecker, expected: *ast.Type, actual: *ast.Type) bool {
        if (self.typesEqual(expected, actual)) {
            // DEF-VECNEW: same strictness as the call-arg path — a
            // Vec<i64> must not be assigned into a Vec<u8> slot (let,
            // assignment, return); only concrete element-width
            // mismatches are rejected, .infer and literal element
            // types still adapt.
            return self.vecTypesStrictMatch(expected, actual);
        }
        return isRawPtrAliasType(expected) and actual.* == .pointer;
    }

    fn isPointerCarrierCastType(ty: *const ast.Type) bool {
        return lowering_rules.isPointerCarrierCastType(ty);
    }

    fn unwrapPointerLikeType(ty: *ast.Type) *ast.Type {
        return lowering_rules.unwrapPointerLikeType(ty);
    }

    fn structDeclForType(self: *TypeChecker, ty: *ast.Type) ?*ast.StructDecl {
        const curr = unwrapPointerLikeType(ty);
        switch (curr.*) {
            .user_defined => |ud| {
                if (self.structs.get(ud.name)) |decl| return decl;
                if (self.type_aliases.get(ud.name)) |alias| return self.syntheticStructDecl(alias);
                return null;
            },
            else => return null,
        }
    }

    fn syntheticStructDecl(self: *TypeChecker, alias: *ast.TypeAliasDecl) ?*ast.StructDecl {
        if (self.alias_struct_cache.get(alias.name)) |cached| return cached;

        const synthetic = self.allocator.create(ast.StructDecl) catch return null;
        synthetic.* = .{ .name = alias.name, .generics = &.{}, .fields = &.{}, .derives = &.{}, .is_union = false, .is_opaque = false };
        self.alias_struct_cache.put(alias.name, synthetic) catch return null;

        var fields = std.array_list.Managed(ast.Field).init(self.allocator);
        defer fields.deinit();
        for (alias.components) |component| {
            switch (component) {
                .ty => |ty| {
                    if (self.structDeclForType(ty)) |src_decl| {
                        for (src_decl.fields) |field| {
                            fields.append(.{ .name = field.name, .ty = field.ty }) catch return null;
                        }
                    } else {
                        fields.append(.{ .name = alias.name, .ty = ty }) catch return null;
                    }
                },
                .inline_struct => |inline_fields| {
                    for (inline_fields) |field| {
                        fields.append(field) catch return null;
                    }
                },
            }
        }
        synthetic.fields = fields.toOwnedSlice() catch return null;
        return synthetic;
    }

    fn deriveNameMatches(actual: []const u8, wanted: []const u8) bool {
        return lowering_rules.deriveNameMatches(actual, wanted);
    }

    fn structHasDerive(decl: *const ast.StructDecl, name: []const u8) bool {
        return lowering_rules.structHasDerive(decl, name);
    }

    /// Borrow-fix (muse 49763, invariants 46212 I1-I6): the single
    /// Copy classification shared by the arg, let and return positions.
    /// A struct is Copy iff every field is transitively Copy (all-scalar
    /// Flags{u64,u64} / One{v:u64} are Copy without a derive); any
    /// owning field (Vec/String/Box/...) makes it move-only. References
    /// and raw pointers are Copy (reborrow / address copy). Moving a
    /// move-only value out of borrowed content is rejected at all three
    /// positions; copying a Copy value never is.
    fn isCopyByFieldOwnership(self: *TypeChecker, ty: *const ast.Type, depth: usize) bool {
        if (depth > 8) return false;
        if (self.typeIsCopy(@constCast(ty))) return true;
        return switch (ty.*) {
            .primitive => lowering_rules.primitiveIsCopyValue(ty.primitive),
            .pointer, .borrow, .fn_ptr => true,
            .tuple => |tuple| blk: {
                for (tuple.elems) |elem| {
                    if (!self.isCopyByFieldOwnership(elem, depth + 1)) break :blk false;
                }
                break :blk true;
            },
            .array => |arr| self.isCopyByFieldOwnership(arr.elem, depth + 1),
            .user_defined => |ud| blk: {
                if (lowering_rules.typeHasCopyDeriveBase(ty)) |decision| break :blk decision;
                if (self.enums.get(ud.name)) |decl| {
                    for (decl.variants) |variant| {
                        for (variant.fields) |vf| {
                            if (!self.isCopyByFieldOwnership(vf.ty, depth + 1)) break :blk false;
                        }
                    }
                    break :blk true;
                }
                const decl = self.structDeclForType(@constCast(ty)) orelse break :blk false;
                if (decl.is_opaque or decl.is_union) break :blk false;
                for (decl.fields) |field| {
                    if (!self.isCopyByFieldOwnership(field.ty, depth + 1)) break :blk false;
                }
                break :blk true;
            },
            else => false,
        };
    }

    fn typeIsCopy(self: *TypeChecker, ty: *ast.Type) bool {
        // Goroutine syntax batch: a Chan<T> value is a runtime
        // handle word (u64) — copyable like Go's channels; lifetime
        // is managed by the explicit destroy() operation, not by
        // ownership transfer.
        if (ty.* == .user_defined and std.mem.eql(u8, ty.user_defined.name, "Chan")) return true;
        // Use derive base (not full Copy-value base) so fn_ptr stays non-Copy in
        // typecheck, matching the pre-share behavior.
        if (lowering_rules.typeHasCopyDeriveBase(ty)) |decision| return decision;
        return switch (ty.*) {
            .user_defined => blk: {
                const decl = self.structDeclForType(ty) orelse break :blk false;
                if (!lowering_rules.typeHasCopyDeriveStructGate(decl)) break :blk false;
                for (decl.fields) |field| {
                    if (!self.typeIsCopy(field.ty)) break :blk false;
                }
                break :blk true;
            },
            .tuple => |tuple| blk: {
                for (tuple.elems) |elem| {
                    if (!self.typeIsCopy(elem)) break :blk false;
                }
                break :blk true;
            },
            else => false,
        };
    }

    // REG-BR-6 helpers: mirror the emitters' call-arg ownership facts
    // (lowering_rules.ValueArgOwnershipFacts and the shallow-copy / Vec-clone
    // preservation rules in codegen.zig and sab_codegen.zig) so the checker
    // consumes exactly those by-value identifier arguments that the SA
    // lowering actually moves without preserving the source binding.
    fn typeIsCopyValue(self: *TypeChecker, ty: *const ast.Type) bool {
        if (ty.* == .user_defined and std.mem.eql(u8, ty.user_defined.name, "Chan")) return true;
        if (lowering_rules.typeIsCopyValueBase(ty)) |decision| return decision;
        return switch (ty.*) {
            .user_defined => self.typeHasCopyDerive(ty),
            .tuple => |tuple| blk: {
                for (tuple.elems) |elem| {
                    if (!self.typeIsCopyValue(elem)) break :blk false;
                }
                break :blk true;
            },
            .array => |arr| self.typeIsCopyValue(arr.elem),
            else => false,
        };
    }

    fn typeHasCopyDerive(self: *TypeChecker, ty: *const ast.Type) bool {
        if (lowering_rules.typeHasCopyDeriveBase(ty)) |decision| return decision;
        if (ty.* != .user_defined) return false;
        const decl = self.structDeclForType(@constCast(ty)) orelse return false;
        if (!lowering_rules.typeHasCopyDeriveStructGate(decl)) return false;
        for (decl.fields) |field| {
            if (!self.typeIsCopyValue(field.ty)) return false;
        }
        return true;
    }

    fn typeIsShallowCopyCallArgValue(self: *TypeChecker, ty: *const ast.Type, depth: usize) bool {
        if (lowering_rules.shallowCopyCallArgValueBase(ty, depth)) |decision| return decision;
        return switch (ty.*) {
            .tuple => |tuple| blk: {
                for (tuple.elems) |elem| {
                    if (!self.typeIsShallowCopyCallArgValue(elem, depth + 1)) break :blk false;
                }
                break :blk true;
            },
            .array => |arr| self.typeIsShallowCopyCallArgValue(arr.elem, depth + 1),
            .user_defined => |ud| blk: {
                if (lowering_rules.shallowCopyCallArgUserDefinedBase(ty, depth)) |decision| break :blk decision;
                if (self.enums.contains(ud.name)) break :blk true;
                const decl = self.structDeclForType(@constCast(ty)) orelse break :blk false;
                if (!lowering_rules.shallowCopyCallArgStructGate(decl)) break :blk false;
                for (decl.fields) |field| {
                    if (!self.typeIsShallowCopyCallArgValue(field.ty, depth + 1)) break :blk false;
                }
                break :blk true;
            },
            else => false,
        };
    }

    fn callArgShallowCopyPreserved(self: *TypeChecker, arg: *const ast.Node, param: ast.Param, arg_ty: *ast.Type) bool {
        return lowering_rules.callArgIsShallowCopyValueCandidate(
            arg,
            param,
            arg_ty,
            self.typeIsCopyValue(arg_ty),
            self.typeIsShallowCopyCallArgValue(arg_ty, 0),
        ) and self.structDeclForType(arg_ty) != null;
    }

    /// DEF-deep-copy: does this type own heap handles (String/Vec/
    /// GrowVec/Box/Rc/Arc/map/set, possibly nested inside structs,
    /// arrays, tuples, or enum payloads) whose plain struct-literal
    /// fill from a live binding would alias the source value? Mirrors
    /// the emitters' typeContainsOwningHandles, extended with the
    /// smart-pointer and map/set handle families that the literal
    /// transfer plan also treats as pointer-backed moves.
    fn literalFieldOwnsHandles(self: *TypeChecker, ty: *const ast.Type, depth: usize) bool {
        var wrappers: usize = 64;
        return self.fieldHandlesWithin(ty, depth, &wrappers);
    }

    // Builtin variants describe their payload in type arguments, not
    // in the declared-enum registry. Inspect both Result arms: the tag
    // is a run-time fact. Keep a shared work bound for nested wrappers;
    // exhausting it is not proof that an aggregate is freely copyable.
    fn fieldHandlesWithin(self: *TypeChecker, ty: *const ast.Type, depth: usize, wrappers: *usize) bool {
        if (self.check_text_outputs) {
            // The std type predicates normally peel address wrappers;
            // this is an ownership decision, not a method lookup.
            if (ty.* == .pointer or ty.* == .borrow) return false;
            if (ty.* == .user_defined and (optionInnerType(ty) != null or resultOkType(ty) != null)) {
                if (wrappers.* == 0) return true;
                wrappers.* -= 1;
                for (ty.user_defined.generics) |payload| {
                    if (self.fieldHandlesWithin(payload, depth, wrappers)) return true;
                }
                return false;
            }
        }
        if (depth > 8) {
            return self.check_text_outputs and switch (ty.*) {
                .user_defined, .tuple, .array => true,
                else => false,
            };
        }
        if (isStringType(ty)) return true;
        if (lowering_rules.vecElementType(ty) != null) return true;
        if (lowering_rules.growVecElementType(ty) != null) return true;
        if (lowering_rules.boxInnerType(ty) != null) return true;
        if (lowering_rules.rcInnerType(ty) != null) return true;
        if (lowering_rules.arcInnerType(ty) != null) return true;
        if (self.uncloneableTypeName(ty, depth) != null) return true;
        switch (ty.*) {
            .user_defined => |ud| {
                if (self.enums.get(ud.name)) |decl| {
                    for (decl.variants) |variant| {
                        for (variant.fields) |vf| {
                            if (self.fieldHandlesWithin(vf.ty, depth + 1, wrappers)) return true;
                        }
                    }
                    return false;
                }
                const decl = self.structDeclForType(@constCast(ty)) orelse return false;
                for (decl.fields) |field| {
                    if (self.fieldHandlesWithin(field.ty, depth + 1, wrappers)) return true;
                }
                return false;
            },
            .array => |arr| return self.fieldHandlesWithin(arr.elem, depth + 1, wrappers),
            .tuple => |tuple| {
                for (tuple.elems) |elem| {
                    if (self.fieldHandlesWithin(elem, depth + 1, wrappers)) return true;
                }
                return false;
            },
            else => return false,
        }
    }

    /// DEF-deep-copy: the name of the first map/set type in this type's
    /// clone closure (HashMap/HashSet/BTreeMap/BTreeSet). These types
    /// have no clone routine, so a value whose closure contains one
    /// cannot ride a materialized record copy or an explicit .clone().
    /// The closure recurses through struct fields, arrays, tuples,
    /// enum payloads, and the element/pointee types of Vec/GrowVec/
    /// Box (all deep-cloned); Rc/Arc inners are not entered because
    /// cloning an Rc/Arc bumps the count instead of cloning the value.
    pub fn uncloneableTypeName(self: *TypeChecker, ty: *const ast.Type, depth: usize) ?[]const u8 {
        if (depth > 8) return null;
        if (lowering_rules.hashMapTypes(ty) != null) return "HashMap";
        if (lowering_rules.hashSetElementType(ty) != null) return "HashSet";
        if (lowering_rules.btreeMapTypes(ty) != null) return "BTreeMap";
        if (lowering_rules.btreeSetElementType(ty) != null) return "BTreeSet";
        if (lowering_rules.vecElementType(ty)) |elem| return self.uncloneableTypeName(elem, depth + 1);
        if (lowering_rules.growVecElementType(ty)) |elem| return self.uncloneableTypeName(elem, depth + 1);
        if (lowering_rules.boxInnerType(ty)) |inner| return self.uncloneableTypeName(inner, depth + 1);
        switch (ty.*) {
            .user_defined => |ud| {
                if (self.enums.get(ud.name)) |decl| {
                    for (decl.variants) |variant| {
                        for (variant.fields) |vf| {
                            if (self.uncloneableTypeName(vf.ty, depth + 1)) |bad| return bad;
                        }
                    }
                    return null;
                }
                const decl = self.structDeclForType(@constCast(ty)) orelse return null;
                for (decl.fields) |field| {
                    if (self.uncloneableTypeName(field.ty, depth + 1)) |bad| return bad;
                }
                return null;
            },
            .array => |arr| return self.uncloneableTypeName(arr.elem, depth + 1),
            .tuple => |tuple| {
                for (tuple.elems) |elem| {
                    if (self.uncloneableTypeName(elem, depth + 1)) |bad| return bad;
                }
                return null;
            },
            else => return null,
        }
    }

    /// DEF-deep-copy: for a struct type, the first field whose clone
    /// closure contains a map/set type, with that type's name.
    fn firstUncloneableField(self: *TypeChecker, ty: *const ast.Type) ?struct { field: []const u8, bad: []const u8 } {
        const decl = self.structDeclForType(@constCast(ty)) orelse return null;
        for (decl.fields) |field| {
            if (self.uncloneableTypeName(field.ty, 0)) |bad| {
                return .{ .field = field.name, .bad = bad };
            }
        }
        return null;
    }

    // Enums whose variant payloads are all Copy values move as plain scalars
    // at the SA level; there is no owned register to consume.
    fn enumPayloadIsCopy(self: *TypeChecker, ty: *const ast.Type) bool {
        if (ty.* != .user_defined) return false;
        const decl = self.enums.get(ty.user_defined.name) orelse return false;
        for (decl.variants) |variant| {
            for (variant.fields) |field| {
                if (!self.typeIsCopyValue(field.ty)) return false;
            }
        }
        return true;
    }

    fn consumeCallArgIfMoved(
        self: *TypeChecker,
        scope: *Scope,
        param: ast.Param,
        arg: *const ast.Node,
        arg_ty: *ast.Type,
        call_name: []const u8,
    ) TypeError!void {
        if (arg.* != .identifier) return;
        // Inference placeholders (macro parameters inside a macro
        // definition, unresolved generics) cannot be classified here;
        // macro forwarding has its own consumption analysis.
        if (arg_ty.* == .infer) return;
        if (!lowering_rules.valueArgTransfersOwnershipFromParam(param, arg_ty, self.typeIsCopyValue(arg_ty))) return;
        // The emitters keep a Vec source binding live by cloning it when a
        // later use exists, so a Vec argument never strands the binding.
        // GrowVec gets the same treatment (GROWVEC_CLONE in both emitters).
        if (lowering_rules.vecElementType(arg_ty) != null) return;
        if (lowering_rules.growVecElementType(arg_ty) != null) return;
        // Shallow-copy-preserved struct arguments are copied at the call
        // boundary by both emitters; the source binding stays live.
        if (self.callArgShallowCopyPreserved(arg, param, arg_ty)) return;
        if (self.enumPayloadIsCopy(arg_ty)) return;
        const sym = scope.lookup(arg.identifier) orelse return;
        if (sym.is_const) return;
        if (sym.state != .active) return;
        // REG-BR-6 self-assignment tail form (`x = f(x, ..)`): the
        // assignment redefines the binding immediately after the
        // right-hand side is checked, so the consumption heals within
        // the same statement. Consume directly here instead of going
        // through consumeBinding, whose loop guard exists for
        // consumptions that stay dead across a loop back-edge - this
        // one cannot, on any path through the statement.
        if (self.assign_rhs_target_name) |target_name| {
            if (std.mem.eql(u8, target_name, arg.identifier)) {
                if (self.assign_rhs_value) |rhs| {
                    if (lowering_rules.tailChainContainsArg(rhs, arg) and lowering_rules.countIdentifierUsesExcept(rhs, arg.identifier, arg) == 0) {
                        sym.state = .consumed;
                        sym.consumed_by_call = call_name;
                        return;
                    }
                }
            }
        }
        try self.consumeBinding(scope, arg.identifier, sym, "call argument");
        sym.consumed_by_call = call_name;
    }

    // Insert-family sibling of the Vec push consumption fix (same
    // REG-BR-6 discipline, same shared predicates): map/set `insert`
    // emission in both backends stores the argument handle in the
    // container slot as-is — no copy materialization exists on the
    // insert path — so an owned identifier argument is moved into the
    // container and must be consumed here. Arguments the store itself
    // copies stay live: scalar leaf copy values, raw pointers, slice
    // views, payload-copy enums (plain scalars at the SA level), and
    // Chan handles (shared by design; typeIsCopyValue classifies Chan
    // as a copy value).
    fn consumeInsertArgIfMoved(
        self: *TypeChecker,
        scope: *Scope,
        recv_arg: *const ast.Node,
        arg: *const ast.Node,
        arg_ty: *ast.Type,
    ) TypeError!void {
        if (arg.* != .identifier) return;
        // Inference placeholders cannot be classified here (same
        // posture as consumeCallArgIfMoved).
        if (arg_ty.* == .infer) return;
        const copy_leaf = (lowering_rules.typeIsCopyValueLeaf(arg_ty) orelse false) or arg_ty.* == .pointer;
        if (!lowering_rules.insertArgTransfersOwnership(arg_ty, copy_leaf)) return;
        if (lowering_rules.sliceElementType(arg_ty) != null) return;
        if (self.enumPayloadIsCopy(arg_ty)) return;
        if (arg_ty.* == .user_defined and std.mem.eql(u8, arg_ty.user_defined.name, "Chan")) return;
        // Same self-move guard as the push branch: a container cannot
        // be inserted into itself through this call.
        if (rootIdentifier(recv_arg)) |recv_id| {
            if (std.mem.eql(u8, recv_id, arg.identifier)) return;
        }
        const sym = scope.lookup(arg.identifier) orelse return;
        if (sym.is_const) return;
        if (sym.state == .consumed) {
            // Reachable only when an earlier argument of this same
            // insert already consumed the binding (insert(x, x)): both
            // argument expressions were checked before any consumption
            // in this branch ran.
            self.setError("UseAfterMove: identifier `{s}` was already consumed", .{arg.identifier});
            return TypeError.UseAfterMove;
        }
        if (sym.state != .active) return;
        if (sym.borrow_source != null) return;
        try self.consumeBinding(scope, arg.identifier, sym, "insert argument");
        sym.consumed_by_call = "insert";
    }

    fn typeIsEq(self: *TypeChecker, ty: *ast.Type) bool {
        const primitive_ok = if (ty.* == .primitive) lowering_rules.primitiveIsCopyValue(ty.primitive) else false;
        if (lowering_rules.typeHasNamedDeriveBase(ty, primitive_ok)) |decision| return decision;
        if (ty.* != .user_defined) return false;
        const decl = self.structDeclForType(ty) orelse return false;
        if (!lowering_rules.typeHasNamedDeriveStructGate(decl, "eq")) return false;
        for (decl.fields) |field| {
            if (!self.typeIsEq(field.ty)) return false;
        }
        return true;
    }

    fn typeIsOrd(self: *TypeChecker, ty: *ast.Type) bool {
        const primitive_ok = if (ty.* == .primitive) lowering_rules.primitiveIsHashable(ty.primitive) else false;
        if (lowering_rules.typeHasNamedDeriveBase(ty, primitive_ok)) |decision| return decision;
        if (ty.* != .user_defined) return false;
        const decl = self.structDeclForType(ty) orelse return false;
        if (!lowering_rules.typeHasNamedDeriveStructGate(decl, "ord")) return false;
        for (decl.fields) |field| {
            if (!self.typeIsOrd(field.ty)) return false;
        }
        return true;
    }

    fn typeIsHash(self: *TypeChecker, ty: *ast.Type) bool {
        const primitive_ok = if (ty.* == .primitive) lowering_rules.primitiveIsHashable(ty.primitive) else false;
        if (lowering_rules.typeHasNamedDeriveBase(ty, primitive_ok)) |decision| return decision;
        if (ty.* != .user_defined) return false;
        const decl = self.structDeclForType(ty) orelse return false;
        if (!lowering_rules.typeHasNamedDeriveStructGate(decl, "hash")) return false;
        for (decl.fields) |field| {
            if (!self.typeIsHash(field.ty)) return false;
        }
        return true;
    }

    fn typeIsDebug(self: *TypeChecker, ty: *ast.Type) bool {
        const primitive_ok = if (ty.* == .primitive) lowering_rules.primitiveIsCopyValue(ty.primitive) else false;
        if (lowering_rules.typeHasNamedDeriveBase(ty, primitive_ok)) |decision| return decision;
        if (ty.* != .user_defined) return false;
        const decl = self.structDeclForType(ty) orelse return false;
        if (!lowering_rules.typeHasNamedDeriveStructGate(decl, "debug")) return false;
        for (decl.fields) |field| {
            if (!self.typeIsDebug(field.ty)) return false;
        }
        return true;
    }

    fn structFieldsAllNumeric(decl: *const ast.StructDecl) bool {
        return lowering_rules.structFieldsAllNumeric(decl);
    }

    fn structFieldsAllComparable(decl: *const ast.StructDecl) bool {
        return lowering_rules.structFieldsAllComparable(decl);
    }

    fn literalZero(expr: *const ast.Node) bool {
        return lowering_rules.literalZero(expr);
    }

    fn isStringLikeType(ty: *const ast.Type) bool {
        return lowering_rules.isStringLikeType(ty);
    }

    fn dynTraitName(ty: *ast.Type) ?[]const u8 {
        return lowering_rules.dynTraitName(ty);
    }

    fn arrayType(ty: *ast.Type) ?ast.ArrayType {
        return lowering_rules.arrayType(ty);
    }

    fn sliceElementType(ty: *ast.Type) ?*ast.Type {
        return lowering_rules.sliceElementType(ty);
    }

    fn canCoerceBorrowArrayToBorrowSlice(self: *TypeChecker, param_ty: *ast.Type, arg_ty: *ast.Type) bool {
        if (arg_ty.* != .borrow) return false;
        const target_ty = if (param_ty.* == .borrow) param_ty.borrow else param_ty;
        const slice_elem = sliceElementType(target_ty) orelse return false;
        const arr = arrayType(arg_ty.borrow) orelse return false;
        return self.typesEqual(slice_elem, arr.elem);
    }

    fn checkClosureLiteralWithContext(
        self: *TypeChecker,
        expr: *ast.Node,
        scope: *Scope,
        contextual_params: []const *ast.Type,
        usage: enum { at_most_once, per_element },
    ) TypeError!*ast.Type {
        if (expr.* != .closure_literal) return TypeError.TypeMismatch;
        const lit = &expr.closure_literal;
        if (lit.params.len != contextual_params.len) return TypeError.InvalidArgsCount;

        // F2-A C1: escape route 4 — the literal must not capture an
        // arena root (checked against the enclosing scope, before the
        // closure's own scope exists).
        try self.checkArenaClosureCapture(expr.closure_literal, scope);

        const closure_scope = try Scope.init(self.allocator, scope);
        try self.scope_pool.append(closure_scope);

        var param_types = std.array_list.Managed(*ast.Type).init(self.allocator);
        for (lit.params, contextual_params) |p, ctx_ty| {
            if (p.ty.* != .infer and !self.typesEqual(p.ty, ctx_ty)) return TypeError.TypeMismatch;
            try self.defineSymbol(closure_scope, p.name, ctx_ty, true);
            markExternalStorage(closure_scope, p.name, ctx_ty);
            try param_types.append(ctx_ty);
        }

        // R2 is shallow ("directly in an async body"): a closure
        // body is a separate body, so the async-blocking rule
        // resets across this boundary.
        const previous_fn_is_async = self.current_fn_is_async;
        self.current_fn_is_async = false;
        defer self.current_fn_is_async = previous_fn_is_async;
        const previous_fn_is_variadic_def = self.current_fn_is_variadic_def;
        self.current_fn_is_variadic_def = false;
        defer self.current_fn_is_variadic_def = previous_fn_is_variadic_def;
        // F2-A C1: arena domains also reset across the closure
        // boundary — bindings defined in the closure body belong to
        // the body's own generation, never to an enclosing frame.
        const previous_arena_generation = self.arena_generation;
        self.arena_generation += 1;
        defer self.arena_generation = previous_arena_generation;
        self.closure_depth += 1;
        defer self.closure_depth -= 1;
        const outer_repeated = self.text_repeated_scope;
        if (self.check_text_outputs and usage == .per_element) self.text_repeated_scope = closure_scope;
        defer self.text_repeated_scope = outer_repeated;
        const ret_ty = try self.checkExpr(lit.body, closure_scope);
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .closure = .{ .params = try param_types.toOwnedSlice(), .ret = ret_ty } };
        self.expr_types.put(expr, ty) catch return TypeError.OutOfMemory;
        return ty;
    }

    fn makeFutureType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .future = inner };
        return ty;
    }

    fn makeFuturePairType(self: *TypeChecker, left: *ast.Type, right: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 2);
        generics[0] = left;
        generics[1] = right;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "FuturePair", .generics = generics } };
        return ty;
    }

    fn makeFutureEitherType(self: *TypeChecker, left: *ast.Type, right: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 2);
        generics[0] = left;
        generics[1] = right;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "FutureEither", .generics = generics } };
        return ty;
    }

    fn makeBorrowType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .borrow = inner };
        return ty;
    }

    fn makePointerType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .pointer = inner };
        return ty;
    }

    fn makeFnPtrType(self: *TypeChecker, abi: ?[]const u8, params: []const *ast.Type, ret: *ast.Type) TypeError!*ast.Type {
        return self.makeFnPtrTypeVariadic(abi, params, ret, false);
    }

    fn makeFnPtrTypeVariadic(self: *TypeChecker, abi: ?[]const u8, params: []const *ast.Type, ret: *ast.Type, is_variadic: bool) TypeError!*ast.Type {
        const owned_params = try self.allocator.alloc(*ast.Type, params.len);
        for (params, 0..) |param, i| owned_params[i] = param;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .fn_ptr = .{ .abi = abi, .params = owned_params, .ret = ret, .is_variadic = is_variadic } };
        return ty;
    }

    /// The fn-pointer parameter types of a function declaration: for a
    /// variadic definition the trailing VaList parameter is dropped (the
    /// fn-pointer spelling carries the fixed parameters plus the `...`
    /// flag instead).
    fn fnPtrParamTypes(self: *TypeChecker, decl: *const ast.FuncDecl) TypeError![]const *ast.Type {
        var params = std.array_list.Managed(*ast.Type).init(self.allocator);
        const n = if (decl.is_variadic and decl.params.len > 0 and decl.params[decl.params.len - 1].ty.* == .primitive and decl.params[decl.params.len - 1].ty.primitive == .va_list)
            decl.params.len - 1
        else
            decl.params.len;
        for (decl.params[0..n]) |param| try params.append(param.ty);
        return params.toOwnedSlice();
    }

    fn makeInferType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .infer;
        return ty;
    }

    fn makeOptionType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Option", .generics = generics } };
        return ty;
    }

    fn makeResultType(self: *TypeChecker, ok_ty: *ast.Type, err_ty: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 2);
        generics[0] = ok_ty;
        generics[1] = err_ty;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Result", .generics = generics } };
        return ty;
    }

    fn makeJoinHandleType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "JoinHandle", .generics = generics } };
        return ty;
    }

    fn makeTaskType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Task", .generics = generics } };
        return ty;
    }

    fn makeExecutorType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Executor", .generics = generics } };
        return ty;
    }

    fn makePollType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Poll", .generics = generics } };
        return ty;
    }

    fn makeSenderType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Sender", .generics = generics } };
        return ty;
    }

    fn makeReceiverType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Receiver", .generics = generics } };
        return ty;
    }

    fn makeTupleType(self: *TypeChecker, elems: []const *ast.Type) TypeError!*ast.Type {
        const owned = try self.allocator.alloc(*ast.Type, elems.len);
        for (elems, 0..) |elem, i| owned[i] = elem;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .tuple = .{ .elems = owned } };
        return ty;
    }

    fn makeI32Type(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = .i32 };
        return ty;
    }

    fn makeI64Type(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = .i64 };
        return ty;
    }

    fn makeF64Type(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = .f64 };
        return ty;
    }

    fn makeRawPtrType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = .raw_ptr };
        return ty;
    }

    fn makeBoolType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = .boolean };
        return ty;
    }

    fn makeU8Type(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = .u8 };
        return ty;
    }

    fn makeU64Type(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = .u64 };
        return ty;
    }

    fn makeSliceType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Slice", .generics = generics } };
        return ty;
    }

    fn makePrimitiveType(self: *TypeChecker, primitive: ast.Primitive) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .primitive = primitive };
        return ty;
    }

    fn makeImportedMacroExpressionResultType(
        self: *TypeChecker,
        kind: lowering_rules.ImportedMacroExpressionResultKind,
    ) TypeError!*ast.Type {
        return switch (kind) {
            .raw_pointer => try self.makeRawPtrType(),
            .boolean => try self.makeBoolType(),
            .u8 => try self.makeU8Type(),
            .u32 => try self.makePrimitiveType(.u32),
            .u64 => try self.makeU64Type(),
            .i32 => try self.makeI32Type(),
            .i64 => try self.makeI64Type(),
            .f64 => try self.makePrimitiveType(.f64),
            .slice_u8 => try self.makeSliceType(try self.makeU8Type()),
        };
    }

    fn makeStringType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "String", .generics = &.{} } };
        return ty;
    }

    /// DEF-IDX-B: a string literal is typed `.raw_ptr` standalone, but
    /// against a String (or still-inferred) HashMap/HashSet key or value
    /// slot it denotes a String. Refine the checked arg type so key-slot
    /// checks (insert / get / contains / remove / map index) both
    /// typecheck against a concrete String slot and bind `.infer` slots
    /// to String (mirrors the declared-param leniency at the call-arg
    /// matching sites). Unrelated slots are untouched.
    /// BTree arms are deliberately NOT refined: their key model is
    /// raw_ptr/slice by design (btreeSetKeySupported), so a literal
    /// key binds correctly there already.
    fn refineStringLiteralArg(self: *TypeChecker, arg: *const ast.Node, arg_ty: *ast.Type, slot_ty: *const ast.Type) TypeError!*ast.Type {
        if (arg.* == .literal and arg.literal == .string_val and (slot_ty.* == .infer or isStringType(slot_ty))) {
            return try self.makeStringType();
        }
        return arg_ty;
    }

    /// Value-flow companion to refineStringLiteralArg (let / const /
    /// assign / return / tail positions): when a string literal is
    /// refined to String for a value slot, record the refined type on
    /// the node so codegen materializes an owned String handle
    /// instead of the literal's Slice view.
    fn refineStringLiteralForSlot(self: *TypeChecker, node: *const ast.Node, ty: *ast.Type, slot_ty: *const ast.Type) TypeError!*ast.Type {
        const refined = try self.refineStringLiteralArg(node, ty, slot_ty);
        if (refined != ty) self.expr_types.put(node, refined) catch return TypeError.OutOfMemory;
        return refined;
    }

    fn makeFileType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "File", .generics = &.{} } };
        return ty;
    }

    fn makeMetadataType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Metadata", .generics = &.{} } };
        return ty;
    }

    fn makeAtomicI32Type(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "AtomicI32", .generics = &.{} } };
        return ty;
    }

    fn makeAtomicUsizeType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "AtomicUsize", .generics = &.{} } };
        return ty;
    }

    fn makeCellType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Cell", .generics = generics } };
        return ty;
    }

    fn makeRefCellType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "RefCell", .generics = generics } };
        return ty;
    }

    fn makeMutexType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Mutex", .generics = generics } };
        return ty;
    }

    fn makeMutexGuardType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "MutexGuard", .generics = generics } };
        return ty;
    }

    fn makeRwLockType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "RwLock", .generics = generics } };
        return ty;
    }

    fn makeRwLockReadGuardType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "RwLockReadGuard", .generics = generics } };
        return ty;
    }

    fn makeRwLockWriteGuardType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "RwLockWriteGuard", .generics = generics } };
        return ty;
    }

    fn makeOrderingType(self: *TypeChecker) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Ordering", .generics = &.{} } };
        return ty;
    }

    fn makeBoxType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Box", .generics = generics } };
        return ty;
    }

    fn makeManuallyDropType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "ManuallyDrop", .generics = generics } };
        return ty;
    }

    fn makeRcType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Rc", .generics = generics } };
        return ty;
    }

    fn makeArcType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Arc", .generics = generics } };
        return ty;
    }

    fn makeAtomicPtrType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "AtomicPtr", .generics = generics } };
        return ty;
    }

    fn makeVecType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "Vec", .generics = generics } };
        return ty;
    }

    fn makeGrowVecType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "GrowVec", .generics = generics } };
        return ty;
    }

    fn makeVecDequeType(self: *TypeChecker, inner: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = inner;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "VecDeque", .generics = generics } };
        return ty;
    }

    fn makeHashMapType(self: *TypeChecker, key_ty: *ast.Type, value_ty: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 2);
        generics[0] = key_ty;
        generics[1] = value_ty;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "HashMap", .generics = generics } };
        return ty;
    }

    fn makeHashSetType(self: *TypeChecker, key_ty: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = key_ty;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "HashSet", .generics = generics } };
        return ty;
    }

    fn makeBTreeMapType(self: *TypeChecker, key_ty: *ast.Type, value_ty: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 2);
        generics[0] = key_ty;
        generics[1] = value_ty;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "BTreeMap", .generics = generics } };
        return ty;
    }

    fn makeBTreeSetType(self: *TypeChecker, key_ty: *ast.Type) TypeError!*ast.Type {
        const generics = try self.allocator.alloc(*ast.Type, 1);
        generics[0] = key_ty;
        const ty = try self.allocator.create(ast.Type);
        ty.* = .{ .user_defined = .{ .name = "BTreeSet", .generics = generics } };
        return ty;
    }

    fn boxInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.boxInnerType(ty);
    }

    fn manuallyDropInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.manuallyDropInnerType(ty);
    }

    fn rcInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.rcInnerType(ty);
    }

    fn arcInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.arcInnerType(ty);
    }

    fn vecElementType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.vecElementType(ty);
    }

    fn vecDequeElementType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.vecDequeElementType(ty);
    }

    fn isAtomicI32Type(ty: *const ast.Type) bool {
        return lowering_rules.isAtomicI32Type(ty);
    }

    fn isAtomicUsizeType(ty: *const ast.Type) bool {
        return lowering_rules.isAtomicUsizeType(ty);
    }

    fn atomicPtrInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.atomicPtrInnerType(ty);
    }

    fn cellInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.cellInnerType(ty);
    }

    fn refCellInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.refCellInnerType(ty);
    }

    fn mutexInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.mutexInnerType(ty);
    }

    fn mutexGuardInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.mutexGuardInnerType(ty);
    }

    fn rwLockInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.rwLockInnerType(ty);
    }

    fn rwLockReadGuardInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.rwLockReadGuardInnerType(ty);
    }

    fn rwLockWriteGuardInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.rwLockWriteGuardInnerType(ty);
    }

    fn isOrderingType(ty: *const ast.Type) bool {
        return lowering_rules.isOrderingType(ty);
    }

    fn isFileType(ty: *const ast.Type) bool {
        return lowering_rules.isFileType(ty);
    }

    fn isMetadataType(ty: *const ast.Type) bool {
        return lowering_rules.isMetadataType(ty);
    }

    fn isOrderingName(name: []const u8) bool {
        return lowering_rules.isOrderingName(name);
    }

    const HashMapTypes = struct {
        key: *ast.Type,
        value: *ast.Type,
    };

    fn hashMapTypes(ty: *const ast.Type) ?HashMapTypes {
        const mapped = lowering_rules.hashMapTypes(ty) orelse return null;
        return .{ .key = mapped.key, .value = mapped.value };
    }

    const HashSetTypes = struct {
        key: *ast.Type,
    };

    fn hashSetTypes(ty: *const ast.Type) ?HashSetTypes {
        const key = lowering_rules.hashSetElementType(ty) orelse return null;
        return .{ .key = key };
    }

    const BTreeMapTypes = struct {
        key: *ast.Type,
        value: *ast.Type,
    };

    fn btreeMapTypes(ty: *const ast.Type) ?BTreeMapTypes {
        const mapped = lowering_rules.btreeMapTypes(ty) orelse return null;
        return .{ .key = mapped.key, .value = mapped.value };
    }

    const BTreeSetTypes = struct {
        key: *ast.Type,
    };

    fn btreeSetTypes(ty: *const ast.Type) ?BTreeSetTypes {
        const key = lowering_rules.btreeSetElementType(ty) orelse return null;
        return .{ .key = key };
    }

    fn optionInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.optionInnerType(ty);
    }

    fn resultOkType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.resultOkType(ty);
    }

    fn resultErrType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.resultErrType(ty);
    }

    // muse 49845: an unannotated constructor (let r = Ok(x) / Err(e) / None)
    // leaves the other generic as .infer; a pattern binding must not carry
    // .infer into the arm, where consumers (format/cast dispatch) need a
    // concrete type and otherwise fail with a bare CodegenError. Default
    // the binding payload to i32 at the binding point only, so return
    // context can still unify the constructor itself.
    fn patternBindingPayloadType(self: *TypeChecker, payload_ty: *ast.Type) TypeError!*ast.Type {
        if (payload_ty.* == .infer) return self.makeI32Type();
        return payload_ty;
    }

    fn patternBindingType(self: *TypeChecker, pattern: ast.EnumPattern, value_ty: *const ast.Type, comptime context: []const u8) TypeError!?*ast.Type {
        if (optionInnerType(value_ty)) |inner_ty| {
            if (!std.mem.eql(u8, pattern.enum_name, "Option")) {
                self.setError(context ++ " pattern must match Option<T>, got {s}", .{pattern.enum_name});
                return TypeError.TypeMismatch;
            }
            if (std.mem.eql(u8, pattern.variant_name, "Some")) {
                if (pattern.bindings.len != 1) {
                    self.setError("Some pattern requires one binding", .{});
                    return TypeError.InvalidArgsCount;
                }
                return try self.patternBindingPayloadType(inner_ty);
            }
            if (std.mem.eql(u8, pattern.variant_name, "None")) {
                if (pattern.bindings.len != 0) {
                    self.setError("None pattern requires zero bindings", .{});
                    return TypeError.InvalidArgsCount;
                }
                return null;
            }
            self.setError("unsupported Option variant {s} in " ++ context, .{pattern.variant_name});
            return TypeError.TypeMismatch;
        }

        if (resultOkType(value_ty)) |ok_ty| {
            const err_ty = resultErrType(value_ty) orelse return TypeError.TypeMismatch;
            if (!std.mem.eql(u8, pattern.enum_name, "Result")) {
                self.setError(context ++ " pattern must match Result<T, E>, got {s}", .{pattern.enum_name});
                return TypeError.TypeMismatch;
            }
            if (std.mem.eql(u8, pattern.variant_name, "Ok")) {
                if (pattern.bindings.len != 1) {
                    self.setError("Ok pattern requires one binding", .{});
                    return TypeError.InvalidArgsCount;
                }
                return try self.patternBindingPayloadType(ok_ty);
            }
            if (std.mem.eql(u8, pattern.variant_name, "Err")) {
                if (pattern.bindings.len != 1) {
                    self.setError("Err pattern requires one binding", .{});
                    return TypeError.InvalidArgsCount;
                }
                return try self.patternBindingPayloadType(err_ty);
            }
            self.setError("unsupported Result variant {s} in " ++ context, .{pattern.variant_name});
            return TypeError.TypeMismatch;
        }

        self.setError(context ++ " value must be Option<T> or Result<T, E>", .{});
        return TypeError.TypeMismatch;
    }

    fn enumDeclForValueType(self: *TypeChecker, value_ty: *const ast.Type) ?*ast.EnumDecl {
        const curr = lowering_rules.peelBorrowPointerType(value_ty);
        if (curr.* != .user_defined) return null;
        return self.enums.get(curr.user_defined.name);
    }

    // FB-013: the last parameter is the bindings' `is_const` flag, passed
    // verbatim to defineSymbol. It was previously named `writable`, which
    // states the exact opposite of the slot it feeds: call sites passing
    // `true` (if-let, while-let) were creating CONST bindings while
    // let-else's `false` created mutable ones. The name now matches the
    // slot; call-site values are unchanged. Whether pattern bindings
    // should be uniformly mutable like plain let bindings is a language
    // semantics decision tracked separately (see the FB-013 sheet).
    fn definePatternBindings(self: *TypeChecker, scope: *Scope, pattern: ast.EnumPattern, value_ty: *const ast.Type, comptime context: []const u8, is_const: bool) TypeError!void {
        if (optionInnerType(value_ty) != null or resultOkType(value_ty) != null) {
            const binding_ty = try self.patternBindingType(pattern, value_ty, context);
            if (binding_ty) |ty| {
                try self.defineSymbol(scope, pattern.bindings[0], ty, is_const);
            }
            return;
        }

        const decl = self.enumDeclForValueType(value_ty) orelse {
            self.setError(context ++ " value must be Option<T>, Result<T, E>, or enum", .{});
            return TypeError.TypeMismatch;
        };
        if (!enumNameMatchesDecl(pattern.enum_name, decl.name)) {
            self.setError(context ++ " pattern must match enum {s}, got {s}", .{ decl.name, pattern.enum_name });
            return TypeError.TypeMismatch;
        }
        const variant = findEnumVariant(decl, pattern.variant_name) orelse return TypeError.FieldNotFound;
        if (pattern.bindings.len != variant.fields.len) return TypeError.InvalidArgsCount;
        for (pattern.bindings, variant.fields) |binding, field| {
            try self.defineSymbol(scope, binding, field.ty, is_const);
        }
    }

    fn joinHandleInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.joinHandleInnerType(ty);
    }

    fn taskInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.taskInnerType(ty);
    }

    fn executorTaskBufferInnerType(ty: *const ast.Type) ?*ast.Type {
        const plan = lowering_rules.executorTaskBufferPlan(ty) orelse return null;
        return plan.inner;
    }

    fn futureInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.futureInnerType(ty);
    }

    const FuturePairInnerTypes = struct {
        left: *ast.Type,
        right: *ast.Type,
    };

    fn futurePairInnerTypes(ty: *const ast.Type) ?FuturePairInnerTypes {
        const mapped = lowering_rules.futurePairInnerTypes(ty) orelse return null;
        return .{ .left = mapped.key, .right = mapped.value };
    }

    fn checkFutureJoin2Call(self: *TypeChecker, call: ast.CallExpr, scope: *Scope) TypeError!*ast.Type {
        if (call.args.len != 2) return TypeError.InvalidArgsCount;
        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
        const left_ty = try self.checkExpr(call.args[0], scope);
        const right_ty = try self.checkExpr(call.args[1], scope);
        const left_inner = futureInnerType(left_ty) orelse return TypeError.TypeMismatch;
        const right_inner = futureInnerType(right_ty) orelse return TypeError.TypeMismatch;
        if (!isPollScalarValueType(left_inner) or !isPollScalarValueType(right_inner)) return TypeError.TypeMismatch;
        const pair_ty = try self.makeFuturePairType(left_inner, right_inner);
        return try self.makeFutureType(pair_ty);
    }

    fn checkFuturePairAccessorCall(self: *TypeChecker, call: ast.CallExpr, scope: *Scope, want_left: bool) TypeError!*ast.Type {
        if (call.args.len != 1) return TypeError.InvalidArgsCount;
        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
        const pair_ty = try self.checkExpr(call.args[0], scope);
        const pair = futurePairInnerTypes(pair_ty) orelse return TypeError.TypeMismatch;
        const out_ty = if (want_left) pair.left else pair.right;
        if (!isPollScalarValueType(out_ty)) return TypeError.TypeMismatch;
        return out_ty;
    }

    const FutureEitherInnerTypes = struct {
        left: *ast.Type,
        right: *ast.Type,
    };

    fn futureEitherInnerTypes(ty: *const ast.Type) ?FutureEitherInnerTypes {
        const mapped = lowering_rules.futureEitherInnerTypes(ty) orelse return null;
        return .{ .left = mapped.key, .right = mapped.value };
    }

    fn checkFutureSelect2Call(self: *TypeChecker, call: ast.CallExpr, scope: *Scope) TypeError!*ast.Type {
        if (call.args.len != 2) return TypeError.InvalidArgsCount;
        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
        const left_ty = try self.checkExpr(call.args[0], scope);
        const right_ty = try self.checkExpr(call.args[1], scope);
        const left_inner = futureInnerType(left_ty) orelse return TypeError.TypeMismatch;
        const right_inner = futureInnerType(right_ty) orelse return TypeError.TypeMismatch;
        if (!isPollScalarValueType(left_inner) or !isPollScalarValueType(right_inner)) return TypeError.TypeMismatch;
        const either_ty = try self.makeFutureEitherType(left_inner, right_inner);
        return try self.makeFutureType(either_ty);
    }

    fn checkFutureEitherSideCall(self: *TypeChecker, call: ast.CallExpr, scope: *Scope) TypeError!*ast.Type {
        if (call.args.len != 1) return TypeError.InvalidArgsCount;
        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
        const either_ty = try self.checkExpr(call.args[0], scope);
        _ = futureEitherInnerTypes(either_ty) orelse return TypeError.TypeMismatch;
        return try self.makeU64Type();
    }

    fn checkFutureEitherAccessorCall(self: *TypeChecker, call: ast.CallExpr, scope: *Scope, want_left: bool) TypeError!*ast.Type {
        if (call.args.len != 1) return TypeError.InvalidArgsCount;
        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
        const either_ty = try self.checkExpr(call.args[0], scope);
        const either = futureEitherInnerTypes(either_ty) orelse return TypeError.TypeMismatch;
        const out_ty = if (want_left) either.left else either.right;
        if (!isPollScalarValueType(out_ty)) return TypeError.TypeMismatch;
        return out_ty;
    }

    fn executorInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.executorInnerType(ty);
    }

    fn pollInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.pollInnerType(ty);
    }

    fn senderInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.senderInnerType(ty);
    }

    fn receiverInnerType(ty: *const ast.Type) ?*ast.Type {
        return lowering_rules.receiverInnerType(ty);
    }

    fn dynDispatchTraitName(ty: *const ast.Type) ?[]const u8 {
        if (dynTraitName(@constCast(ty))) |name| return name;
        if (boxInnerType(ty)) |inner| {
            return dynTraitName(inner);
        }
        if (rcInnerType(ty)) |inner| {
            return dynTraitName(inner);
        }
        return null;
    }

    fn canCoerceToDynBox(self: *TypeChecker, declared_ty: *const ast.Type, val_ty: *const ast.Type) ?[]const u8 {
        const declared_inner = boxInnerType(declared_ty) orelse return null;
        const trait_name = dynTraitName(declared_inner) orelse return null;
        const val_inner = boxInnerType(val_ty) orelse return null;
        if (!self.typeImplementsTrait(val_inner, trait_name)) return null;
        return trait_name;
    }

    fn canCoerceRcNewToDynRc(self: *TypeChecker, declared_ty: *const ast.Type, val_ty: *const ast.Type, value_expr: *const ast.Node) ?[]const u8 {
        const declared_inner = rcInnerType(declared_ty) orelse return null;
        const trait_name = dynTraitName(declared_inner) orelse return null;
        const val_inner = rcInnerType(val_ty) orelse return null;
        if (!self.typeImplementsTrait(val_inner, trait_name)) return null;
        if (value_expr.* != .call_expr) return null;
        const call = value_expr.call_expr;
        if (!lowering_rules.isRcNewCall(call)) return null;
        return trait_name;
    }

    fn rootIdentifier(expr: *const ast.Node) ?[]const u8 {
        return switch (expr.*) {
            .identifier => |name| name,
            .index_expr => |idx| rootIdentifier(idx.target),
            .field_expr => |field| rootIdentifier(field.expr),
            else => null,
        };
    }

    fn borrowExprRootIdentifier(expr: *const ast.Node) ?[]const u8 {
        return switch (expr.*) {
            .borrow_expr => |borrow| rootIdentifier(borrow.expr),
            else => null,
        };
    }

    /// DEF-D23: does this type contain an unresolved `.infer`
    /// anywhere (itself, or nested in a generic/element/field
    /// position)? Used to find expr_types entries left stale by a
    /// collection refinement.
    fn typeContainsInfer(ty: *const ast.Type) bool {
        switch (ty.*) {
            .infer => return true,
            .primitive => return false,
            .pointer, .borrow, .future => |inner| return typeContainsInfer(inner),
            .array => |arr| return typeContainsInfer(arr.elem),
            .tuple => |tuple| {
                for (tuple.elems) |elem| {
                    if (typeContainsInfer(elem)) return true;
                }
                return false;
            },
            .closure => |cl| {
                for (cl.params) |param| {
                    if (typeContainsInfer(param)) return true;
                }
                return typeContainsInfer(cl.ret);
            },
            .fn_ptr => |fp| {
                for (fp.params) |param| {
                    if (typeContainsInfer(param)) return true;
                }
                return typeContainsInfer(fp.ret);
            },
            .user_defined => |ud| {
                for (ud.generics) |generic| {
                    if (typeContainsInfer(generic)) return true;
                }
                return false;
            },
        }
    }

    /// DEF-D23: does every identifier mentioned by this
    /// (sub)expression resolve from `scope`? Guards the re-check
    /// in refreshInferredPlaceTypes against scope mismatches.
    fn identifiersResolve(self: *TypeChecker, node: *const ast.Node, scope: *Scope) bool {
        return switch (node.*) {
            .identifier => |ident| scope.lookup(ident) != null,
            .literal => true,
            .field_expr => |field| self.identifiersResolve(field.expr, scope),
            .index_expr => |idx| self.identifiersResolve(idx.target, scope) and self.identifiersResolve(idx.index, scope),
            .deref_expr => |deref| self.identifiersResolve(deref.expr, scope),
            .slice_expr => |slc| self.identifiersResolve(slc.target, scope) and self.identifiersResolve(slc.start, scope) and self.identifiersResolve(slc.end, scope),
            .cast_expr => |cast| self.identifiersResolve(cast.expr, scope),
            .binary_expr => |bin| self.identifiersResolve(bin.left, scope) and self.identifiersResolve(bin.right, scope),
            .borrow_expr => |borrow| self.identifiersResolve(borrow.expr, scope),
            .move_expr => |mv| self.identifiersResolve(mv.expr, scope),
            else => false,
        };
    }

    /// DEF-D23: is this node a pure place rooted at `name` — an
    /// identifier, field, index, deref or slice chain over places
    /// and literals only (no calls, no operators) — with every
    /// identifier it mentions resolvable from `scope`? Such a node
    /// can be safely re-checked after a refinement: no call is
    /// re-executed, no consume is double-counted, and the re-check
    /// cannot fail on scope.
    fn isPurePlaceRootedAt(self: *TypeChecker, node: *const ast.Node, name: []const u8, scope: *Scope) bool {
        return switch (node.*) {
            .identifier => |ident| std.mem.eql(u8, ident, name) and scope.lookup(ident) != null,
            .field_expr => |field| self.isPurePlaceRootedAt(field.expr, name, scope),
            .index_expr => |idx| self.isPurePlaceRootedAt(idx.target, name, scope) and self.identifiersResolve(idx.index, scope),
            .deref_expr => |deref| self.isPurePlaceRootedAt(deref.expr, name, scope),
            .slice_expr => |slc| self.isPurePlaceRootedAt(slc.target, name, scope) and self.identifiersResolve(slc.start, scope) and self.identifiersResolve(slc.end, scope),
            else => false,
        };
    }

    /// DEF-D23: refresh stale expr_types after a collection
    /// refinement. A push/insert that refines a binding (e.g.
    /// `Vec<infer>` to `Vec<Str>`) updates the binding's symbol
    /// type and the refining call's receiver, but expr_types
    /// entries recorded BEFORE the refining call still hold the
    /// infer type (e.g. `v[0]` and `v[0].len` checked before
    /// `v.push(...)`). Codegen reads expr_types and fails with a
    /// bare CodegenError when it cannot resolve the field.
    /// Re-run checkExpr on the stale pure-place nodes so they pick
    /// up the refined binding type.
    fn refreshInferredPlaceTypes(self: *TypeChecker, binding_name: []const u8, scope: *Scope) TypeError!void {
        var stale = std.array_list.Managed(*const ast.Node).init(self.allocator);
        defer stale.deinit();
        var it = self.expr_types.iterator();
        while (it.next()) |entry| {
            const node = entry.key_ptr.*;
            if (!typeContainsInfer(entry.value_ptr.*)) continue;
            if (!self.isPurePlaceRootedAt(node, binding_name, scope)) continue;
            try stale.append(node);
        }
        for (stale.items) |node| {
            // checkExpr takes *ast.Node but does not mutate the node
            // itself (it only reads it and records its type in
            // expr_types, which is keyed by *const ast.Node).
            _ = try self.checkExpr(@constCast(node), scope);
        }
    }

    fn exprUsesIdentifierValue(expr: *const ast.Node, name: []const u8) bool {
        return switch (expr.*) {
            .identifier => |ident| std.mem.eql(u8, ident, name),
            .await_expr => |aw| exprUsesIdentifierValue(aw.expr, name),
            .go_expr => |g| exprUsesIdentifierValue(g.call, name),
            .move_expr => |mv| exprUsesIdentifierValue(mv.expr, name),
            .cast_expr => |cast| exprUsesIdentifierValue(cast.expr, name),
            .binary_expr => |bin| exprUsesIdentifierValue(bin.left, name) or exprUsesIdentifierValue(bin.right, name),
            .call_expr => |call| blk: {
                for (call.args) |arg| {
                    if (exprUsesIdentifierValue(arg, name)) break :blk true;
                }
                break :blk false;
            },
            .if_expr => |ife| blk: {
                if (exprUsesIdentifierValue(ife.cond, name)) break :blk true;
                if (blockUsesIdentifierValue(ife.then_block, name)) break :blk true;
                if (ife.else_block) |else_block| {
                    if (blockUsesIdentifierValue(else_block, name)) break :blk true;
                }
                break :blk false;
            },
            .switch_expr => |swe| blk: {
                if (exprUsesIdentifierValue(swe.val, name)) break :blk true;
                for (swe.cases) |case| {
                    if (blockUsesIdentifierValue(case.body, name)) break :blk true;
                }
                break :blk false;
            },
            .match_expr => |mat| blk: {
                if (exprUsesIdentifierValue(mat.val, name)) break :blk true;
                for (mat.cases) |case| {
                    if (case.guard) |guard| {
                        if (exprUsesIdentifierValue(guard, name)) break :blk true;
                    }
                    if (blockUsesIdentifierValue(case.body, name)) break :blk true;
                }
                break :blk false;
            },
            .try_expr => |trye| exprUsesIdentifierValue(trye.expr, name),
            .struct_literal => |lit| blk: {
                for (lit.fields) |field| {
                    if (exprUsesIdentifierValue(field.value, name)) break :blk true;
                }
                break :blk false;
            },
            .enum_literal => |lit| blk: {
                for (lit.fields) |field| {
                    if (exprUsesIdentifierValue(field.value, name)) break :blk true;
                }
                break :blk false;
            },
            .tuple_literal => |lit| blk: {
                for (lit.elements) |elem| {
                    if (exprUsesIdentifierValue(elem, name)) break :blk true;
                }
                break :blk false;
            },
            .array_literal => |lit| blk: {
                for (lit.elements) |elem| {
                    if (exprUsesIdentifierValue(elem, name)) break :blk true;
                }
                break :blk false;
            },
            .repeat_array_literal => |lit| exprUsesIdentifierValue(lit.value, name),
            .index_expr => |idx| exprUsesIdentifierValue(idx.index, name),
            .slice_expr => |slc| exprUsesIdentifierValue(slc.start, name) or exprUsesIdentifierValue(slc.end, name),
            else => false,
        };
    }

    fn stmtUsesIdentifierValue(stmt: *const ast.Node, name: []const u8) bool {
        return switch (stmt.*) {
            .let_stmt => |let| exprUsesIdentifierValue(let.value, name),
            .let_else_stmt => |let| exprUsesIdentifierValue(let.value, name) or blockUsesIdentifierValue(let.else_block, name),
            .let_destructure_stmt => |let| exprUsesIdentifierValue(let.value, name),
            .const_stmt => |c| exprUsesIdentifierValue(c.value, name),
            .assign_stmt => |assign| exprUsesIdentifierValue(assign.value, name),
            .expr_stmt => |expr| exprUsesIdentifierValue(expr, name),
            .return_stmt => |ret| if (ret.value) |value| exprUsesIdentifierValue(value, name) else false,
            .for_stmt => |f| exprUsesIdentifierValue(f.start, name) or (if (f.end) |end_expr| exprUsesIdentifierValue(end_expr, name) else false) or blockUsesIdentifierValue(f.body, name),
            .while_stmt => |w| exprUsesIdentifierValue(w.cond, name) or blockUsesIdentifierValue(w.body, name),
            .block_stmt => |blk| blockUsesIdentifierValue(blk.body, name),
            .arena_stmt => |a| blockUsesIdentifierValue(a.body, name),
            else => false,
        };
    }

    fn blockUsesIdentifierValue(body: []const *ast.Node, name: []const u8) bool {
        for (body) |stmt| {
            if (stmtUsesIdentifierValue(stmt, name)) return true;
        }
        return false;
    }

    fn findEnumVariant(e: *const ast.EnumDecl, name: []const u8) ?ast.EnumVariant {
        for (e.variants) |variant| {
            if (std.mem.eql(u8, variant.name, name)) return variant;
        }
        return null;
    }

    fn enumNameMatchesDecl(pattern_name: []const u8, decl_name: []const u8) bool {
        if (std.mem.eql(u8, pattern_name, decl_name)) return true;
        if (decl_name.len <= pattern_name.len) return false;
        if (!std.mem.startsWith(u8, decl_name, pattern_name)) return false;
        return decl_name[pattern_name.len] == '_';
    }

    fn concreteTypeName(ty: *const ast.Type) ?[]const u8 {
        return lowering_rules.concreteTypeName(ty);
    }

    fn traitExtendsTrait(self: *TypeChecker, trait_name: []const u8, target_trait: []const u8) bool {
        if (std.mem.eql(u8, trait_name, target_trait)) return true;
        const decl = self.traits.get(trait_name) orelse return false;
        for (decl.supertraits) |supertrait| {
            if (self.traitExtendsTrait(supertrait, target_trait)) return true;
        }
        return false;
    }

    fn findTraitMethod(self: *TypeChecker, trait_name: []const u8, method_name: []const u8) ?ast.TraitMethod {
        const decl = self.traits.get(trait_name) orelse return null;
        for (decl.supertraits) |supertrait| {
            if (self.findTraitMethod(supertrait, method_name)) |method| return method;
        }
        for (decl.methods) |method| {
            if (std.mem.eql(u8, method.name, method_name)) return method;
        }
        return null;
    }

    fn findTraitOwnMethod(self: *TypeChecker, trait_name: []const u8, method_name: []const u8) ?ast.TraitMethod {
        const decl = self.traits.get(trait_name) orelse return null;
        for (decl.methods) |method| {
            if (std.mem.eql(u8, method.name, method_name)) return method;
        }
        return null;
    }

    fn findTraitDeclaringMethod(self: *TypeChecker, trait_name: []const u8, method_name: []const u8) ?[]const u8 {
        const decl = self.traits.get(trait_name) orelse return null;
        for (decl.supertraits) |supertrait| {
            if (self.findTraitDeclaringMethod(supertrait, method_name)) |owner| return owner;
        }
        for (decl.methods) |method| {
            if (std.mem.eql(u8, method.name, method_name)) return trait_name;
        }
        return null;
    }

    fn typeDirectlyImplementsTrait(self: *TypeChecker, type_name: []const u8, trait_name: []const u8) bool {
        var key_buf: [512]u8 = undefined;
        const key = std.fmt.bufPrint(&key_buf, "{s}|{s}", .{ trait_name, type_name }) catch return false;
        return self.trait_impls.contains(key);
    }

    fn traitMethodSymbolAlloc(self: *TypeChecker, impl_trait: []const u8, type_name: []const u8, method_name: []const u8) TypeError![]const u8 {
        return std.fmt.allocPrint(self.allocator, "{s}__{s}_{s}", .{ type_name, impl_trait, method_name }) catch return TypeError.OutOfMemory;
    }

    fn functionOrImportedSignatureParamCount(self: *TypeChecker, symbol: []const u8) ?usize {
        if (self.funcs.get(symbol)) |func| return func.params.len;
        if (self.imported_function_signatures.get(symbol)) |signature| return signature.params.len;
        return null;
    }

    fn resolveTraitMethodSymbolForType(
        self: *TypeChecker,
        type_name: []const u8,
        target_trait: ?[]const u8,
        method_name: []const u8,
        arg_count: usize,
    ) TypeError!?[]const u8 {
        if (target_trait) |trait_name| {
            if (!self.typeDirectlyImplementsTrait(type_name, trait_name) and !self.typeImplementsTraitName(type_name, trait_name)) return null;
            const declaring_trait = self.findTraitDeclaringMethod(trait_name, method_name) orelse return null;
            const symbol = try self.traitMethodSymbolAlloc(declaring_trait, type_name, method_name);
            const param_count = self.functionOrImportedSignatureParamCount(symbol) orelse return null;
            if (param_count != arg_count) return null;
            return symbol;
        }

        var it = self.trait_impls.iterator();
        var found: ?[]const u8 = null;
        while (it.next()) |entry| {
            const key = entry.key_ptr.*;
            const sep = std.mem.indexOfScalar(u8, key, '|') orelse continue;
            const impl_trait = key[0..sep];
            const impl_type = key[sep + 1 ..];
            if (!std.mem.eql(u8, impl_type, type_name)) continue;
            const declaring_trait = self.findTraitDeclaringMethod(impl_trait, method_name) orelse continue;

            const symbol = try self.traitMethodSymbolAlloc(declaring_trait, type_name, method_name);
            const param_count = self.functionOrImportedSignatureParamCount(symbol) orelse continue;
            if (param_count != arg_count) continue;
            if (found) |existing| {
                if (std.mem.eql(u8, existing, symbol)) continue;
                self.setError("Ambiguous trait method `{s}` for type `{s}`", .{ method_name, type_name });
                return TypeError.TypeMismatch;
            }
            found = symbol;
        }
        return found;
    }

    fn typeImplementsTraitName(self: *TypeChecker, type_name: []const u8, trait_name: []const u8) bool {
        if (self.typeDirectlyImplementsTrait(type_name, trait_name)) return true;
        var it = self.trait_impls.iterator();
        while (it.next()) |entry| {
            const impl_key = entry.key_ptr.*;
            const sep = std.mem.indexOfScalar(u8, impl_key, '|') orelse continue;
            const impl_trait = impl_key[0..sep];
            const impl_type = impl_key[sep + 1 ..];
            if (std.mem.eql(u8, impl_type, type_name) and self.traitExtendsTrait(impl_trait, trait_name)) return true;
        }
        return false;
    }

    fn typeImplementsTrait(self: *TypeChecker, ty: *const ast.Type, trait_name: []const u8) bool {
        if (dynTraitName(@constCast(ty))) |dyn_name| {
            return self.traitExtendsTrait(dyn_name, trait_name);
        }
        const type_name = concreteTypeName(ty) orelse return false;
        return self.typeImplementsTraitName(type_name, trait_name);
    }

    fn normalizeAbiTypeName(name: []const u8) []const u8 {
        var ty = std.mem.trim(u8, name, " \t\r");
        while (ty.len > 0 and (ty[0] == '^' or ty[0] == '&' or ty[0] == '*')) {
            ty = ty[1..];
        }
        return ty;
    }

    fn isPointerAbiType(name: []const u8) bool {
        return lowering_rules.isPointerAbiTypeName(name);
    }

    fn isIntegerAbiType(name: []const u8) bool {
        return lowering_rules.isIntegerAbiTypeName(name);
    }

    fn setTypeFromAbiReturn(allocator: std.mem.Allocator, ret: *ast.Type, abi_ret_ty: []const u8) void {
        const name = normalizeAbiTypeName(abi_ret_ty);
        if (isPointerAbiType(abi_ret_ty)) {
            const ty = normalizeAbiTypeName(abi_ret_ty);
            const inner = allocator.create(ast.Type) catch {
                ret.* = .{ .primitive = .void_type };
                return;
            };
            if (std.mem.eql(u8, ty, "u8")) {
                inner.* = .{ .primitive = .u8 };
            } else if (std.mem.eql(u8, ty, "i32")) {
                inner.* = .{ .primitive = .i32 };
            } else if (std.mem.eql(u8, ty, "u32")) {
                inner.* = .{ .primitive = .u32 };
            } else if (std.mem.eql(u8, ty, "i64")) {
                inner.* = .{ .primitive = .i64 };
            } else if (std.mem.eql(u8, ty, "u64")) {
                inner.* = .{ .primitive = .u64 };
            } else if (std.mem.eql(u8, ty, "void") or std.mem.eql(u8, ty, "ptr")) {
                inner.* = .{ .primitive = .void_type };
            } else {
                inner.* = .{ .primitive = .void_type };
            }
            ret.* = .{ .pointer = inner };
        } else if (isIntegerAbiType(name)) {
            if (std.mem.eql(u8, name, "i8")) ret.* = .{ .primitive = .i8 } else if (std.mem.eql(u8, name, "i16")) ret.* = .{ .primitive = .i16 } else if (std.mem.eql(u8, name, "i32")) ret.* = .{ .primitive = .i32 } else if (std.mem.eql(u8, name, "i64")) ret.* = .{ .primitive = .i64 } else if (std.mem.eql(u8, name, "isize")) ret.* = .{ .primitive = .isize } else if (std.mem.eql(u8, name, "u8")) ret.* = .{ .primitive = .u8 } else if (std.mem.eql(u8, name, "u16")) ret.* = .{ .primitive = .u16 } else if (std.mem.eql(u8, name, "u32")) ret.* = .{ .primitive = .u32 } else if (std.mem.eql(u8, name, "u64")) ret.* = .{ .primitive = .u64 } else if (std.mem.eql(u8, name, "usize")) ret.* = .{ .primitive = .usize } else ret.* = .{ .primitive = .integer };
        } else if (std.mem.eql(u8, name, "f32")) {
            ret.* = .{ .primitive = .f32 };
        } else if (std.mem.eql(u8, name, "f64")) {
            ret.* = .{ .primitive = .f64 };
        } else if (std.mem.eql(u8, name, "bool")) {
            ret.* = .{ .primitive = .boolean };
        } else if (std.mem.eql(u8, name, "ptr")) {
            ret.* = .{ .primitive = .raw_ptr };
        } else {
            ret.* = .{ .primitive = .void_type };
        }
    }

    /// Identity for .sai contract parameters: arity plus the ABI type
    /// spelling and capability markers of each parameter.
    fn externParamsEqual(a: contract_parser.ExternalFunction, b: contract_parser.ExternalFunction) bool {
        // A member's identity is its fixed parameters plus the
        // variadic marker: `fn pick(ptr)` and `fn pick(ptr, ...)` are
        // two declarations, not one.
        if (a.is_variadic != b.is_variadic) return false;
        if (a.params.len != b.params.len) return false;
        for (a.params, b.params) |pa, pb| {
            if (pa.is_borrow != pb.is_borrow or pa.is_move != pb.is_move or pa.is_raw != pb.is_raw) return false;
            if (!std.mem.eql(u8, std.mem.trim(u8, pa.ty, " \t\r"), std.mem.trim(u8, pb.ty, " \t\r"))) return false;
        }
        return true;
    }

    fn externMemberKey(self: *TypeChecker, f: contract_parser.ExternalFunction) ![]const u8 {
        var tag = std.array_list.Managed(u8).init(self.allocator);
        defer tag.deinit();
        if (f.params.len == 0) {
            try tag.append('v');
        } else {
            for (f.params, 0..) |param, i| {
                if (i > 0) try tag.append('_');
                for (std.mem.trim(u8, param.ty, " \t\r")) |ch| {
                    try tag.append(if (std.ascii.isAlphanumeric(ch)) ch else '_');
                }
                if (param.is_borrow) try tag.append('b');
                if (param.is_move) try tag.append('m');
                if (param.is_raw) try tag.append('r');
            }
        }
        if (f.is_variadic) {
            // Render the variadic marker exactly as the FuncDecl
            // member key renders the trailing VaList parameter, so a
            // contract member and its definition key identically and
            // candidate collection dedupes them into one member.
            try tag.appendSlice("_va_list");
        }
        return std.fmt.allocPrint(self.allocator, "{s}__ov_{s}", .{ f.name, tag.items });
    }

    /// Register one .sai contract declaration. Identical redeclarations
    /// (same name, same parameters, same return) dedupe silently — sa_std
    /// itself declares some contracts in two files (e.g. sa_print_bytes),
    /// and source expansion may inline several files into one load, so the
    /// duplicate boundary cannot be per-file. A second declaration with
    /// different parameters promotes the name to an overload set whose
    /// members live in extern_funcs under their member keys; the same
    /// parameters with a different return type are a loud conflict.
    fn registerExternContract(self: *TypeChecker, f: contract_parser.ExternalFunction) !void {
        if (self.extern_overload_sets.getPtr(f.name)) |set| {
            for (set.items) |existing| {
                if (externParamsEqual(existing, f)) {
                    if (!std.mem.eql(u8, existing.ret_ty, f.ret_ty)) {
                        self.setError("Redeclaration: extern contract `{s}` is declared with the same parameters but a different return type", .{f.name});
                        return TypeError.Redeclaration;
                    }
                    return;
                }
            }
            const key = try self.externMemberKey(f);
            if (self.extern_funcs.contains(key)) {
                self.setError("Redeclaration: extern contract `{s}` is already defined", .{f.name});
                return TypeError.Redeclaration;
            }
            try set.append(f);
            try self.extern_funcs.put(key, f);
            return;
        }
        if (self.extern_funcs.get(f.name)) |existing| {
            if (externParamsEqual(existing, f)) {
                if (!std.mem.eql(u8, existing.ret_ty, f.ret_ty)) {
                    self.setError("Redeclaration: extern contract `{s}` is declared with the same parameters but a different return type", .{f.name});
                    return TypeError.Redeclaration;
                }
                return;
            }
            var set = std.array_list.Managed(contract_parser.ExternalFunction).init(self.allocator);
            errdefer set.deinit();
            try set.append(existing);
            try set.append(f);
            _ = self.extern_funcs.remove(f.name);
            try self.extern_funcs.put(try self.externMemberKey(existing), existing);
            try self.extern_funcs.put(try self.externMemberKey(f), f);
            try self.extern_overload_sets.put(f.name, set);
            return;
        }
        try self.extern_funcs.put(f.name, f);
    }

    pub fn loadContracts(self: *TypeChecker, sai_content: []const u8, sal_content: []const u8) !void {
        var parser = contract_parser.ContractParser.init(self.allocator);

        const funcs = try parser.parseSai(sai_content);
        for (funcs) |f| {
            try self.registerExternContract(f);
        }

        const layouts = try parser.parseSal(sal_content);
        for (layouts) |l| {
            try self.layout_defines.put(l.name, l);
        }
    }

    pub fn registerImportedMacro(self: *TypeChecker, name: []const u8, arity: usize, leading_outputs: usize, import_path: ?[]const u8, borrowed_arg_mask: u64, address_slot_arg_mask: u64, assigned_output_mask: u64, direct_callees: []const []const u8) !void {
        try self.imported_macros.put(name, .{
            .arity = arity,
            .leading_outputs = leading_outputs,
            .import_path = import_path,
            .borrowed_arg_mask = borrowed_arg_mask,
            .address_slot_arg_mask = address_slot_arg_mask,
            .assigned_output_mask = assigned_output_mask,
            .direct_callees = direct_callees,
        });
    }

    /// Extern variadic batch: does this type mention VaList anywhere?
    /// Whether a VALUE of this type is (or directly embeds) the VaList
    /// object itself, as opposed to a function value whose signature
    /// merely mentions VaList in a parameter. Used by the let-binding
    /// copy guard: binding a variadic FUNCTION to a name is fine;
    /// binding its VaList is not.
    fn typeIsVaListValue(ty: *const ast.Type) bool {
        return switch (ty.*) {
            .primitive => |prim| prim == .va_list,
            .pointer => |inner| typeIsVaListValue(inner),
            .borrow => |inner| typeIsVaListValue(inner),
            .future => |inner| typeIsVaListValue(inner),
            .array => |arr| typeIsVaListValue(arr.elem),
            .tuple => |tup| blk: {
                for (tup.elems) |elem| {
                    if (typeIsVaListValue(elem)) break :blk true;
                }
                break :blk false;
            },
            .user_defined => |ud| blk: {
                for (ud.generics) |g| {
                    if (typeIsVaListValue(g)) break :blk true;
                }
                break :blk false;
            },
            else => false,
        };
    }

    fn typeContainsVaList(ty: *const ast.Type) bool {
        return switch (ty.*) {
            .primitive => |prim| prim == .va_list,
            .pointer => |inner| typeContainsVaList(inner),
            .borrow => |inner| typeContainsVaList(inner),
            .future => |inner| typeContainsVaList(inner),
            .array => |arr| typeContainsVaList(arr.elem),
            .tuple => |tup| blk: {
                for (tup.elems) |elem| {
                    if (typeContainsVaList(elem)) break :blk true;
                }
                break :blk false;
            },
            .closure => |c| blk: {
                for (c.params) |p| {
                    if (typeContainsVaList(p)) break :blk true;
                }
                break :blk typeContainsVaList(c.ret);
            },
            .fn_ptr => |f| blk: {
                for (f.params) |p| {
                    if (typeContainsVaList(p)) break :blk true;
                }
                break :blk typeContainsVaList(f.ret);
            },
            .user_defined => |ud| blk: {
                for (ud.generics) |g| {
                    if (typeContainsVaList(g)) break :blk true;
                }
                break :blk false;
            },
            .infer => false,
        };
    }

    /// Extern variadic batch: VaList is a non-copyable handle bound to
    /// one variadic definition's frame. It may appear in exactly one
    /// position: the trailing parameter of an exported extern "C"
    /// variadic definition. Everywhere else is a loud error.
    fn validateFallibleSugarPlacement(self: *TypeChecker, func: *const ast.FuncDecl) TypeError!void {
        for (func.params) |param| {
            if (param.is_fallible_sugar) {
                self.setError("the fallible `T!` sugar is only allowed in return position (parameter `{s}` of `{s}`); callers pass the bare payload, not a fallible cell", .{ param.name, func.name });
                return TypeError.FallibleSugarParam;
            }
        }
    }

    fn validateVaListPlacement(self: *TypeChecker, fd: *const ast.FuncDecl) TypeError!void {
        if (typeContainsVaList(fd.ret_ty)) {
            self.setError("VaList may not be used as a return type (function `{s}`)", .{fd.name});
            return TypeError.TypeMismatch;
        }
        for (fd.params, 0..) |p, i| {
            const is_trailing_valist = fd.is_variadic and fd.is_extern and !fd.is_decl_only and
                i + 1 == fd.params.len and p.ty.* == .primitive and p.ty.primitive == .va_list;
            if (is_trailing_valist) continue;
            if (typeContainsVaList(p.ty)) {
                self.setError("VaList may only appear as the trailing parameter of an exported extern \"C\" variadic definition (function `{s}`, parameter `{s}`)", .{ fd.name, p.name });
                return TypeError.TypeMismatch;
            }
        }
    }

    /// Function overloading registration. Top-level FuncDecls are grouped by
    /// name; a group whose members all share one parameter signature follows
    /// the legacy path (including the extern prototype/definition pair rule),
    /// while a group with two or more distinct parameter signatures becomes
    /// an overload set: every member is renamed to its member key
    /// (`<name>__ov_<tag>`) and registered under that key, and the set is
    /// recorded under the plain name for call-site resolution. Two members
    /// with identical parameter signatures are a redeclaration — differing
    /// only in return type does not rescue them.
    fn registerTopLevelFunctions(self: *TypeChecker, program: *ast.Node) !void {
        var groups = std.StringHashMap(std.array_list.Managed(*ast.FuncDecl)).init(self.allocator);
        defer {
            var it = groups.valueIterator();
            while (it.next()) |list| list.deinit();
            groups.deinit();
        }
        var order = std.array_list.Managed([]const u8).init(self.allocator);
        defer order.deinit();
        for (program.program.decls) |decl| {
            if (decl.* != .func_decl) continue;
            const fd = &decl.func_decl;
            if (std.mem.indexOf(u8, fd.name, "__ov_") != null) {
                self.setError("function name `{s}` uses the reserved `__ov_` marker (reserved for overload member symbols)", .{fd.name});
                return TypeError.CompileError;
            }
            const gop = try groups.getOrPut(fd.name);
            if (!gop.found_existing) {
                gop.value_ptr.* = std.array_list.Managed(*ast.FuncDecl).init(self.allocator);
                try order.append(fd.name);
            }
            try gop.value_ptr.append(fd);
        }
        for (order.items) |name| {
            try self.registerFunctionGroup(name, groups.get(name).?.items);
        }
    }

    fn registerFunctionGroup(self: *TypeChecker, name: []const u8, group: []*ast.FuncDecl) !void {
        const Class = struct {
            rep: *ast.FuncDecl,
            others: std.array_list.Managed(*ast.FuncDecl),
        };
        var classes = std.array_list.Managed(Class).init(self.allocator);
        defer {
            for (classes.items) |*class| class.others.deinit();
            classes.deinit();
        }
        for (group) |fd| {
            var matched: ?*Class = null;
            for (classes.items) |*class| {
                if (overloadClassSignaturesEqual(class.rep, fd)) {
                    matched = class;
                    break;
                }
            }
            if (matched) |class| {
                // Identical parameter signature: only the C-style extern
                // prototype/definition pair may share a class.
                if (externPrototypePairsWith(class.rep, fd)) {
                    if (class.rep.is_decl_only and !fd.is_decl_only) {
                        try class.others.append(class.rep);
                        class.rep = fd;
                    } else {
                        try class.others.append(fd);
                    }
                    continue;
                }
                if (!strictTypesEqual(class.rep.ret_ty, fd.ret_ty)) {
                    self.setError("Redeclaration: function `{s}` is already defined (overloads may not differ by return type only)", .{name});
                } else {
                    self.setError("Redeclaration: function `{s}` is already defined", .{name});
                }
                return TypeError.Redeclaration;
            }
            try classes.append(.{ .rep = fd, .others = std.array_list.Managed(*ast.FuncDecl).init(self.allocator) });
        }
        if (classes.items.len == 1) {
            try self.ensureTopLevelNameUnused(name, "function");
            try self.funcs.put(name, classes.items[0].rep);
            return;
        }
        try self.ensureTopLevelNameUnused(name, "function");
        var set = std.array_list.Managed(*ast.FuncDecl).init(self.allocator);
        errdefer set.deinit();
        for (classes.items) |class| {
            const key = try self.overloadMemberKey(name, class.rep.params, class.rep.is_variadic);
            if (self.funcs.contains(key)) {
                self.setError("Redeclaration: function `{s}` is already defined", .{name});
                return TypeError.Redeclaration;
            }
            class.rep.name = key;
            for (class.others.items) |proto| proto.name = key;
            try self.funcs.put(key, class.rep);
            try self.overload_decl_plain_name.put(class.rep, name);
            try set.append(class.rep);
        }
        try self.func_overload_sets.put(name, set);
    }

    pub fn checkProgram(self: *TypeChecker, program: *ast.Node) !void {
        if (program.* != .program) return TypeError.CompileError;

        const global_scope = try Scope.init(self.allocator, null);
        try self.scope_pool.append(global_scope);
        self.global_scope = global_scope;

        for (self.injected_scope_bindings) |binding| {
            try self.defineSymbol(global_scope, binding.name, binding.ty, binding.is_const);
        }

        for (program.program.decls) |decl| {
            if (decl.* == .using_decl) {
                const normalized = try self.normalizeUsingPath(decl.using_decl.path);
                try global_scope.using_modules.append(normalized);
            }
        }

        // Register structs first
        for (program.program.decls) |decl| {
            if (decl.* == .struct_decl) {
                try self.ensureTopLevelNameUnused(decl.struct_decl.name, "struct");
                try self.structs.put(decl.struct_decl.name, &decl.struct_decl);
            } else if (decl.* == .type_alias_decl) {
                try self.ensureTopLevelNameUnused(decl.type_alias_decl.name, "type alias");
                try self.type_aliases.put(decl.type_alias_decl.name, &decl.type_alias_decl);
            } else if (decl.* == .enum_decl) {
                try self.ensureTopLevelNameUnused(decl.enum_decl.name, "enum");
                try self.enums.put(decl.enum_decl.name, &decl.enum_decl);
            } else if (decl.* == .trait_decl) {
                try self.ensureTopLevelNameUnused(decl.trait_decl.name, "trait");
                try self.traits.put(decl.trait_decl.name, &decl.trait_decl);
            }
        }

        for (program.program.decls) |decl| {
            if (decl.* == .trait_decl) {
                for (decl.trait_decl.supertraits) |supertrait| {
                    if (!self.traits.contains(supertrait)) return TypeError.UndefinedVariable;
                }
            }
        }

        // A_min: the fallible `T!` sugar is return-position only.
        // E_res: borrow-return annotations are validated in the same pass.
        for (program.program.decls) |decl| {
            if (decl.* == .func_decl) {
                try self.validateFallibleSugarPlacement(&decl.func_decl);
                try self.validateBorrowAnnotation(&decl.func_decl);
            } else if (decl.* == .impl_decl) {
                for (decl.impl_decl.methods) |method| {
                    if (method.* == .func_decl) {
                        try self.validateFallibleSugarPlacement(&method.func_decl);
                        try self.validateBorrowAnnotation(&method.func_decl);
                    }
                }
            }
        }

        // Extern variadic batch: VaList placement validation for every
        // function-shaped declaration (definitions, prototypes, methods).
        for (program.program.decls) |decl| {
            if (decl.* == .func_decl) {
                try self.validateVaListPlacement(&decl.func_decl);
            } else if (decl.* == .struct_decl) {
                for (decl.struct_decl.fields) |field| {
                    if (typeContainsVaList(field.ty)) {
                        self.setError("VaList may not be a struct field type (struct `{s}`, field `{s}`)", .{ decl.struct_decl.name, field.name });
                        return TypeError.TypeMismatch;
                    }
                }
            } else if (decl.* == .impl_decl) {
                for (decl.impl_decl.methods) |method| {
                    if (method.* == .func_decl) try self.validateVaListPlacement(&method.func_decl);
                }
            }
        }

        // Register functions first
        // Register functions first (overload-aware grouping; see
        // registerTopLevelFunctions). The legacy per-decl registration is
        // subsumed by the grouping pass, which preserves singleton and
        // extern prototype-pair behaviour exactly.
        try self.registerTopLevelFunctions(program);
        for (program.program.decls) |decl| {
            if (decl.* == .func_decl) {
                continue;
            } else if (decl.* == .overload_decl) {
                const type_name = try self.typeName(decl.overload_decl.target_ty);
                for (decl.overload_decl.methods) |method| {
                    if (method.* != .func_decl) {
                        self.setError("overload `{s}` contains a non-function member", .{type_name});
                        return TypeError.CompileError;
                    }
                    const op_name = switch (method.func_decl.operator orelse {
                        self.setError("overload `{s}` methods must use an operator function", .{type_name});
                        return TypeError.CompileError;
                    }) {
                        .add => "op_add",
                        .sub => "op_sub",
                        .mul => "op_mul",
                        .div => "op_div",
                        else => {
                            self.setError("unsupported overload operator `{s}` in overload `{s}`", .{ method.func_decl.name, type_name });
                            return TypeError.CompileError;
                        },
                    };
                    const key = try std.fmt.allocPrint(self.allocator, "{s}|{s}", .{ type_name, op_name });
                    var list = self.overloads.get(key) orelse std.array_list.Managed([]const u8).init(self.allocator);
                    const symbol = try std.fmt.allocPrint(self.allocator, "{s}__{s}", .{ type_name, op_name });
                    try list.append(symbol);
                    try self.overloads.put(key, list);
                    try self.funcs.put(symbol, &method.func_decl);
                }
            }
        }

        // Register impl methods
        for (program.program.decls) |decl| {
            if (decl.* == .impl_decl) {
                const target_name = try self.typeName(decl.impl_decl.target_ty);
                if (decl.impl_decl.trait_name) |trait_name| {
                    const impl_key = try std.fmt.allocPrint(self.allocator, "{s}|{s}", .{ trait_name, target_name });
                    if (self.trait_impls.contains(impl_key)) {
                        self.setError("Redeclaration: impl `{s}` for `{s}` is already defined", .{ trait_name, target_name });
                        return TypeError.Redeclaration;
                    }
                    try self.trait_impls.put(impl_key, {});
                }
                for (decl.impl_decl.methods) |method| {
                    if (method.* != .func_decl) return TypeError.CompileError;
                    const method_key = if (decl.impl_decl.trait_name) |trait_name|
                        try self.traitMethodSymbolAlloc(trait_name, target_name, method.func_decl.name)
                    else
                        try std.fmt.allocPrint(self.allocator, "{s}_{s}", .{ target_name, method.func_decl.name });
                    if (self.funcs.contains(method_key)) {
                        self.setError("Redeclaration: method `{s}` for `{s}` is already defined", .{ method.func_decl.name, target_name });
                        return TypeError.Redeclaration;
                    }
                    try self.funcs.put(method_key, &method.func_decl);
                }
            }
        }

        // Type check overload bodies as regular functions so their internals are validated.
        for (program.program.decls) |decl| {
            if (decl.* == .overload_decl) {
                for (decl.overload_decl.methods) |method| {
                    if (method.* != .func_decl) return TypeError.CompileError;
                    try self.checkFunc(&method.func_decl);
                }
            }
        }

        // Register macros
        for (program.program.decls) |decl| {
            if (decl.* == .macro_decl) {
                try self.ensureTopLevelNameUnused(decl.macro_decl.name, "macro");
                try self.macros.put(decl.macro_decl.name, &decl.macro_decl);
            }
        }

        // Type check macro bodies so codegen can rely on expr_types for
        // lowered macro expressions, especially binary ops inside assignments.
        for (program.program.decls) |decl| {
            if (decl.* == .macro_decl) {
                try self.checkMacro(&decl.macro_decl);
            }
        }

        // Register top-level consts into the global scope so functions/tests can use them.
        for (program.program.decls) |decl| {
            if (decl.* == .const_stmt) {
                const c = &decl.const_stmt;
                try self.ensureTopLevelNameUnused(c.name, "const");
                const raw_val_ty = try self.checkExpr(c.value, global_scope);
                const declared_ty = c.ty orelse raw_val_ty;
                const val_ty = try self.refineStringLiteralForSlot(c.value, raw_val_ty, declared_ty);
                if (c.ty != null and val_ty.* == .array and declared_ty.* == .array) {
                    self.expr_types.put(c.value, declared_ty) catch return TypeError.OutOfMemory;
                }
                if (!self.valueAssignableTo(declared_ty, val_ty)) {
                    self.setError("TypeMismatch in const {s}: declared tag={s}, val tag={s}", .{ c.name, @tagName(declared_ty.*), @tagName(val_ty.*) });
                    return TypeError.TypeMismatch;
                }
                try self.defineSymbol(global_scope, c.name, declared_ty, true);
            }
        }

        // J-1: registered sublanguage declarations. Registration
        // nodes are validated against the plugin's bound kinds;
        // payload declarations enter the shared top-level name table
        // under their own name and are checked by their kind's
        // checker, reporting through the shared error channel.
        for (program.program.decls) |decl| {
            if (decl.* == .sublanguage_registration) {
                const parser_mod = @import("parser.zig");
                if (!parser_mod.Parser.isBoundSublanguageKind(decl.sublanguage_registration.kind)) {
                    self.setError("SublanguageNotBound: no sub-parser is registered for declaration kind `{s}`", .{decl.sublanguage_registration.kind});
                    return TypeError.CompileError;
                }
            } else if (decl.* == .sublanguage_decl) {
                const sub = &decl.sublanguage_decl;
                try self.ensureTopLevelNameUnused(sub.name, sub.kind);
                switch (sub.payload) {
                    .shader => |*shader_decl| {
                        var diag = sublanguage_shader.Diagnostic{};
                        sublanguage_shader.checkShaderDecl(self.allocator, shader_decl, &diag) catch |err| switch (err) {
                            error.CheckFailed => {
                                self.setError("{s}", .{diag.text});
                                return TypeError.TypeMismatch;
                            },
                            error.OutOfMemory => return TypeError.OutOfMemory,
                        };
                    },
                }
            }
        }

        // Type check functions
        for (program.program.decls) |decl| {
            if (decl.* == .func_decl) {
                try self.checkFunc(&decl.func_decl);
            } else if (decl.* == .impl_decl) {
                try self.checkImpl(&decl.impl_decl);
            }
        }

        // Type check tests
        for (program.program.decls) |decl| {
            if (decl.* == .test_decl) {
                try self.checkTest(&decl.test_decl);
            }
        }

        // Goroutine syntax batch: every Chan::new must have been
        // validated by an annotated let binding (see checkStmtImpl).
        var chan_new_it = self.chan_new_seen.keyIterator();
        while (chan_new_it.next()) |node| {
            if (!self.chan_new_validated.contains(node.*)) {
                self.setError("Chan::new must be bound directly by a let with a Chan<T> annotation so the payload type is known", .{});
                return TypeError.TypeMismatch;
            }
        }

        // J-5: independent check hooks run last, over the fully
        // checked program. A hook is read-only by construction: it
        // receives the checker and the AST and may only produce a
        // named diagnostic (HookDiagnostic) or nothing.
        for (program.program.decls) |decl| {
            if (decl.* == .check_hook_decl) {
                const hook_name = decl.check_hook_decl.name;
                const hook = check_hooks.lookup(hook_name) orelse {
                    self.setError("UnknownCheckHook: no check hook is registered under the name `{s}`", .{hook_name});
                    return TypeError.CompileError;
                };
                var diag = check_hooks.Diagnostic{};
                hook(self, program, &diag) catch |err| switch (err) {
                    error.HookDiagnostic => {
                        self.setError("{s}", .{diag.text});
                        return TypeError.TypeMismatch;
                    },
                    error.OutOfMemory => return TypeError.OutOfMemory,
                };
            }
        }
    }

    fn operatorName(op: ast.BinaryOp) ?[]const u8 {
        return switch (op) {
            .add => "+",
            .sub => "-",
            .mul => "*",
            .div => "/",
            else => null,
        };
    }

    /// J-4: count a user macro's leading output parameters with the
    /// exact rule imported SA macros use (plugin_imported_macros:
    /// a parameter counts while it is still in the leading run and
    /// its name satisfies isLeadingOutputMacroParam).
    fn userMacroLeadingOutputCount(mac: *const ast.MacroDecl) usize {
        const imported_macro_names = @import("plugin_imported_macros.zig");
        var count: usize = 0;
        for (mac.params) |param| {
            if (!imported_macro_names.isLeadingOutputMacroParam(param)) break;
            count += 1;
        }
        return count;
    }

    // Keep the expression-output convention identical at a call and
    // every nested forwarding hop. Never zip omitted output slots with
    // the caller's shorter actual list.
    fn userMacroOffset(mac: *const ast.MacroDecl, argc: usize) TypeError!usize {
        if (argc == mac.params.len) return 0;
        if (argc + 1 == mac.params.len and userMacroLeadingOutputCount(mac) == 1) return 1;
        return TypeError.InvalidArgsCount;
    }

    /// Prove the first complete write along every path into an owned
    /// implicit output. No "first assignment encountered while emitting":
    /// a different arm has a different first store. After initialization
    /// the ordinary rebind/drop rules apply. Indirect, conditional-only
    /// and loop-carried initialization need an explicit output instead.
    fn markOutputInitializers(first_stores: ?*std.AutoHashMap(*const ast.Node, void), body: []const *ast.Node, output: []const u8) TypeError!bool {
        for (body) |stmt| {
            const node = if (stmt.* == .expr_stmt) stmt.expr_stmt else stmt;
            if (lowering_rules.sharedNodeBindsIdentifier(node, output)) return TypeError.UseBeforeInit;
            switch (node.*) {
                .assign_stmt => |a| {
                    if (a.target.* == .identifier and std.mem.eql(u8, a.target.identifier, output)) {
                        if (lowering_rules.sharedNodeUsesIdentifier(a.value, output)) return TypeError.UseBeforeInit;
                        if (first_stores) |stores| try stores.put(node, {});
                        return true;
                    }
                },
                .block_stmt => |block| {
                    if (try markOutputInitializers(first_stores, block.body, output)) return true;
                    continue;
                },
                .if_expr => |branch| {
                    if (branch.let_chain != null or lowering_rules.sharedNodeUsesIdentifier(branch.cond, output)) return TypeError.UseBeforeInit;
                    const left = try markOutputInitializers(first_stores, branch.then_block, output);
                    const right = if (branch.else_block) |other| try markOutputInitializers(first_stores, other, output) else false;
                    if (left != right) return TypeError.UseBeforeInit;
                    if (left) return true;
                    continue;
                },
                .let_stmt, .const_stmt, .var_stmt, .let_destructure_stmt, .call_expr, .for_stmt, .while_stmt => {},
                else => return TypeError.UseBeforeInit,
            }
            if (lowering_rules.sharedNodeUsesIdentifier(node, output)) return TypeError.UseBeforeInit;
        }
        return false;
    }

    /// Check runs with no store map. A text expansion records the
    /// exact same decision per statement in its own private map.
    pub fn planTextMacroOutput(self: *TypeChecker, mac: *const ast.MacroDecl, result_ty: *const ast.Type, first_stores: ?*std.AutoHashMap(*const ast.Node, void)) TypeError!void {
        if ((try self.planValueDrop(result_ty)).* == .none) return;
        const initialized = markOutputInitializers(first_stores, mac.body, mac.params[0]) catch |err| switch (err) {
            error.UseBeforeInit => false,
            else => return err,
        };
        if (!initialized) {
            self.setError("MacroOutputNotInitialized: macro {s} needs a definite first write to owned output {s}; otherwise pass an initialized output explicitly", .{ mac.name, mac.params[0] });
            return TypeError.UseBeforeInit;
        }
    }

    fn checkMacro(self: *TypeChecker, macro_decl: *ast.MacroDecl) !void {
        // E_res: same per-body reset as checkFunc/checkTest -- a
        // macro body is a body root and carries no borrow origin.
        const previous_borrow_origin = self.current_ret_borrow_origin;
        self.current_ret_borrow_origin = null;
        defer self.current_ret_borrow_origin = previous_borrow_origin;
        self.view_origin_of.clearRetainingCapacity();
        self.view_def_depth.clearRetainingCapacity();
        self.invalidated_origins.clearRetainingCapacity();
        const scope = try Scope.init(self.allocator, self.global_scope);
        try self.scope_pool.append(scope);

        const void_ty = try self.allocator.create(ast.Type);
        void_ty.* = .{ .primitive = .void_type };
        try self.defineSymbol(scope, "return_ty_sentinel", void_ty, true);

        const infer_ty = try self.makeInferType();
        for (macro_decl.params, 0..) |param, index| {
            // J-3: a parameter with a declared type is bound at that
            // type, so the declared type is visible (and enforced)
            // inside the macro body; untyped parameters keep `.infer`.
            const param_ty = macro_decl.declaredParamType(index) orelse infer_ty;
            try self.defineSymbol(scope, param, param_ty, false);
        }

        _ = try self.checkBlock(macro_decl.body, scope, void_ty, null, null);
    }

    fn macroParamConsumption(self: *TypeChecker, macro_decl: *const ast.MacroDecl, param_index: usize) TypeError!control_flow_rules.MacroParamConsumption {
        var visiting = std.AutoHashMap(MacroConsumptionKey, void).init(self.allocator);
        defer visiting.deinit();
        return try self.macroParamConsumptionRecursive(macro_decl, param_index, &visiting);
    }

    fn macroParamIsTrySource(self: *TypeChecker, macro_decl: *const ast.MacroDecl, param_index: usize) TypeError!bool {
        var visiting = std.AutoHashMap(MacroConsumptionKey, void).init(self.allocator);
        defer visiting.deinit();
        return try self.macroParamIsTrySourceRecursive(macro_decl, param_index, &visiting);
    }

    fn macroHasTry(self: *TypeChecker, macro_decl: *const ast.MacroDecl) TypeError!bool {
        var visiting = std.AutoHashMap(*const ast.MacroDecl, void).init(self.allocator);
        defer visiting.deinit();
        return try self.macroHasTryRecursive(macro_decl, &visiting);
    }

    fn macroHasTryRecursive(
        self: *TypeChecker,
        macro_decl: *const ast.MacroDecl,
        visiting: *std.AutoHashMap(*const ast.MacroDecl, void),
    ) TypeError!bool {
        if (visiting.contains(macro_decl)) return false;
        try visiting.put(macro_decl, {});
        defer _ = visiting.remove(macro_decl);
        if (control_flow_rules.macroBodyHasTry(macro_decl.body)) return true;
        for (macro_decl.body) |node| {
            if (try self.macroNodeCallsTryMacro(node, visiting)) return true;
        }
        return false;
    }

    fn macroNodeCallsTryMacro(
        self: *TypeChecker,
        node: *const ast.Node,
        visiting: *std.AutoHashMap(*const ast.MacroDecl, void),
    ) TypeError!bool {
        return switch (node.*) {
            .call_expr => |call| if (self.macros.get(call.func_name)) |nested| self.macroHasTryRecursive(nested, visiting) else false,
            .expr_stmt => |expr| self.macroNodeCallsTryMacro(expr, visiting),
            .assign_stmt => |assign| self.macroNodeCallsTryMacro(assign.value, visiting),
            .let_stmt => |let| self.macroNodeCallsTryMacro(let.value, visiting),
            .return_stmt => |ret| if (ret.value) |value| self.macroNodeCallsTryMacro(value, visiting) else false,
            .block_stmt => |block| blk: {
                for (block.body) |child| if (try self.macroNodeCallsTryMacro(child, visiting)) break :blk true;
                break :blk false;
            },
            .unsafe_expr => |unsafe_expr| blk: {
                for (unsafe_expr.body) |child| if (try self.macroNodeCallsTryMacro(child, visiting)) break :blk true;
                break :blk false;
            },
            .if_expr => |ife| blk: {
                for (ife.then_block) |child| if (try self.macroNodeCallsTryMacro(child, visiting)) break :blk true;
                if (ife.else_block) |else_block| for (else_block) |child| if (try self.macroNodeCallsTryMacro(child, visiting)) break :blk true;
                break :blk false;
            },
            .for_stmt => |for_stmt| blk: {
                for (for_stmt.body) |child| if (try self.macroNodeCallsTryMacro(child, visiting)) break :blk true;
                break :blk false;
            },
            .while_stmt => |while_stmt| blk: {
                for (while_stmt.body) |child| if (try self.macroNodeCallsTryMacro(child, visiting)) break :blk true;
                break :blk false;
            },
            else => false,
        };
    }

    fn macroParamIsTrySourceRecursive(
        self: *TypeChecker,
        macro_decl: *const ast.MacroDecl,
        param_index: usize,
        visiting: *std.AutoHashMap(MacroConsumptionKey, void),
    ) TypeError!bool {
        if (param_index >= macro_decl.params.len) return false;
        const key = MacroConsumptionKey{ .macro_decl = macro_decl, .param_index = param_index };
        if (visiting.contains(key)) return false;
        try visiting.put(key, {});
        defer _ = visiting.remove(key);
        const name = macro_decl.params[param_index];
        if (control_flow_rules.macroParamIsTrySource(macro_decl.body, name)) return true;
        for (macro_decl.body) |node| {
            if (try self.macroNodeForwardsTrySource(node, name, visiting)) return true;
        }
        return false;
    }

    fn macroNodeForwardsTrySource(
        self: *TypeChecker,
        node: *const ast.Node,
        name: []const u8,
        visiting: *std.AutoHashMap(MacroConsumptionKey, void),
    ) TypeError!bool {
        return switch (node.*) {
            .call_expr => |call| blk: {
                if (self.macros.get(call.func_name)) |nested| {
                    const offset = try userMacroOffset(nested, call.args.len);
                    for (call.args, offset..) |arg, index| {
                        const root = rootIdentifier(arg) orelse continue;
                        if (!std.mem.eql(u8, root, name)) continue;
                        if (try self.macroParamIsTrySourceRecursive(nested, index, visiting)) break :blk true;
                    }
                }
                break :blk false;
            },
            .expr_stmt => |expr| self.macroNodeForwardsTrySource(expr, name, visiting),
            .assign_stmt => |assign| self.macroNodeForwardsTrySource(assign.value, name, visiting),
            .let_stmt => |let| self.macroNodeForwardsTrySource(let.value, name, visiting),
            .return_stmt => |ret| if (ret.value) |value| self.macroNodeForwardsTrySource(value, name, visiting) else false,
            .block_stmt => |block| blk: {
                for (block.body) |child| if (try self.macroNodeForwardsTrySource(child, name, visiting)) break :blk true;
                break :blk false;
            },
            .unsafe_expr => |unsafe_expr| blk: {
                for (unsafe_expr.body) |child| if (try self.macroNodeForwardsTrySource(child, name, visiting)) break :blk true;
                break :blk false;
            },
            .if_expr => |ife| blk: {
                for (ife.then_block) |child| if (try self.macroNodeForwardsTrySource(child, name, visiting)) break :blk true;
                if (ife.else_block) |else_block| for (else_block) |child| if (try self.macroNodeForwardsTrySource(child, name, visiting)) break :blk true;
                break :blk false;
            },
            .for_stmt => |for_stmt| blk: {
                for (for_stmt.body) |child| if (try self.macroNodeForwardsTrySource(child, name, visiting)) break :blk true;
                break :blk false;
            },
            .while_stmt => |while_stmt| blk: {
                for (while_stmt.body) |child| if (try self.macroNodeForwardsTrySource(child, name, visiting)) break :blk true;
                break :blk false;
            },
            else => false,
        };
    }

    fn macroParamConsumptionRecursive(
        self: *TypeChecker,
        macro_decl: *const ast.MacroDecl,
        param_index: usize,
        visiting: *std.AutoHashMap(MacroConsumptionKey, void),
    ) TypeError!control_flow_rules.MacroParamConsumption {
        if (param_index >= macro_decl.params.len) return .never;
        const key = MacroConsumptionKey{ .macro_decl = macro_decl, .param_index = param_index };
        if (visiting.contains(key)) return .never;
        try visiting.put(key, {});
        defer _ = visiting.remove(key);

        const name = macro_decl.params[param_index];
        const direct = control_flow_rules.macroParamConsumption(macro_decl.body, name);
        if (direct != .never) return direct;
        var effect: control_flow_rules.MacroParamConsumption = .never;
        for (macro_decl.body) |node| {
            effect = control_flow_rules.sequenceMacroParamConsumption(effect, try self.macroNodeForwardedConsumption(node, name, visiting));
        }
        return effect;
    }

    fn macroNodeForwardedConsumption(
        self: *TypeChecker,
        node: *const ast.Node,
        name: []const u8,
        visiting: *std.AutoHashMap(MacroConsumptionKey, void),
    ) TypeError!control_flow_rules.MacroParamConsumption {
        return switch (node.*) {
            .call_expr => |call| blk: {
                var effect: control_flow_rules.MacroParamConsumption = .never;
                if (self.macros.get(call.func_name)) |nested| {
                    const offset = try userMacroOffset(nested, call.args.len);
                    for (call.args, offset..) |arg, index| {
                        const root = rootIdentifier(arg) orelse continue;
                        if (!std.mem.eql(u8, root, name)) continue;
                        effect = control_flow_rules.sequenceMacroParamConsumption(effect, try self.macroParamConsumptionRecursive(nested, index, visiting));
                    }
                }
                for (call.args) |arg| effect = control_flow_rules.sequenceMacroParamConsumption(effect, try self.macroNodeForwardedConsumption(arg, name, visiting));
                break :blk effect;
            },
            .expr_stmt => |expr| self.macroNodeForwardedConsumption(expr, name, visiting),
            .assign_stmt => |assign| self.macroNodeForwardedConsumption(assign.value, name, visiting),
            .let_stmt => |let| self.macroNodeForwardedConsumption(let.value, name, visiting),
            .return_stmt => |ret| if (ret.value) |value| self.macroNodeForwardedConsumption(value, name, visiting) else .never,
            .block_stmt => |block| blk: {
                var effect: control_flow_rules.MacroParamConsumption = .never;
                for (block.body) |child| effect = control_flow_rules.sequenceMacroParamConsumption(effect, try self.macroNodeForwardedConsumption(child, name, visiting));
                break :blk effect;
            },
            .if_expr => |ife| blk: {
                const cond = try self.macroNodeForwardedConsumption(ife.cond, name, visiting);
                var then_effect: control_flow_rules.MacroParamConsumption = .never;
                for (ife.then_block) |child| then_effect = control_flow_rules.sequenceMacroParamConsumption(then_effect, try self.macroNodeForwardedConsumption(child, name, visiting));
                var else_effect: control_flow_rules.MacroParamConsumption = .never;
                if (ife.else_block) |else_block| {
                    for (else_block) |child| else_effect = control_flow_rules.sequenceMacroParamConsumption(else_effect, try self.macroNodeForwardedConsumption(child, name, visiting));
                }
                break :blk control_flow_rules.sequenceMacroParamConsumption(cond, control_flow_rules.branchMacroParamConsumption(then_effect, else_effect));
            },
            .binary_expr => |binary| control_flow_rules.sequenceMacroParamConsumption(try self.macroNodeForwardedConsumption(binary.left, name, visiting), try self.macroNodeForwardedConsumption(binary.right, name, visiting)),
            .field_expr => |field| self.macroNodeForwardedConsumption(field.expr, name, visiting),
            .index_expr => |index| control_flow_rules.sequenceMacroParamConsumption(try self.macroNodeForwardedConsumption(index.target, name, visiting), try self.macroNodeForwardedConsumption(index.index, name, visiting)),
            .cast_expr => |cast| self.macroNodeForwardedConsumption(cast.expr, name, visiting),
            .borrow_expr => |borrow| self.macroNodeForwardedConsumption(borrow.expr, name, visiting),
            .move_expr => |move| self.macroNodeForwardedConsumption(move.expr, name, visiting),
            .deref_expr => |deref| self.macroNodeForwardedConsumption(deref.expr, name, visiting),
            .try_expr => |try_expr| self.macroNodeForwardedConsumption(try_expr.expr, name, visiting),
            .await_expr => |await_expr| self.macroNodeForwardedConsumption(await_expr.expr, name, visiting),
            .go_expr => |g| self.macroNodeForwardedConsumption(g.call, name, visiting),
            .for_stmt => |for_stmt| blk: {
                var effect = try self.macroNodeForwardedConsumption(for_stmt.start, name, visiting);
                if (for_stmt.end) |end| effect = control_flow_rules.sequenceMacroParamConsumption(effect, try self.macroNodeForwardedConsumption(end, name, visiting));
                var body_effect: control_flow_rules.MacroParamConsumption = .never;
                for (for_stmt.body) |child| body_effect = control_flow_rules.sequenceMacroParamConsumption(body_effect, try self.macroNodeForwardedConsumption(child, name, visiting));
                if (body_effect != .never) body_effect = .conditional;
                break :blk control_flow_rules.sequenceMacroParamConsumption(effect, body_effect);
            },
            .while_stmt => |while_stmt| blk: {
                const cond = try self.macroNodeForwardedConsumption(while_stmt.cond, name, visiting);
                var body_effect: control_flow_rules.MacroParamConsumption = .never;
                for (while_stmt.body) |child| body_effect = control_flow_rules.sequenceMacroParamConsumption(body_effect, try self.macroNodeForwardedConsumption(child, name, visiting));
                if (body_effect != .never) body_effect = .conditional;
                break :blk control_flow_rules.sequenceMacroParamConsumption(cond, body_effect);
            },
            else => .never,
        };
    }

    fn checkTest(self: *TypeChecker, test_decl: *ast.TestDecl) !void {
        const previous_fn_is_async = self.current_fn_is_async;
        self.current_fn_is_async = false;
        defer self.current_fn_is_async = previous_fn_is_async;
        const previous_fn_is_variadic_def = self.current_fn_is_variadic_def;
        self.current_fn_is_variadic_def = false;
        defer self.current_fn_is_variadic_def = previous_fn_is_variadic_def;
        // E_res: view bookkeeping is per body.  checkFunc resets
        // it at entry; a test body is a body root too, and without
        // the same reset the name-keyed invalidation set leaks
        // across bodies in one file (an origin killed by an earlier
        // test condemns a later test's fresh same-named view).
        const previous_borrow_origin = self.current_ret_borrow_origin;
        self.current_ret_borrow_origin = null;
        defer self.current_ret_borrow_origin = previous_borrow_origin;
        self.view_origin_of.clearRetainingCapacity();
        self.view_def_depth.clearRetainingCapacity();
        self.invalidated_origins.clearRetainingCapacity();
        var scope = try Scope.init(self.allocator, self.global_scope);
        try self.scope_pool.append(scope);

        const ret_ty = try self.allocator.create(ast.Type);
        ret_ty.* = .{ .primitive = .void_type };

        try self.defineSymbol(scope, "return_ty_sentinel", ret_ty, true);

        _ = try self.checkBlock(test_decl.body, scope, ret_ty, null, null);

        // DEF deep-drop batch: place-taint pass over the checked body.
        try self.computeDropTaint(test_decl.body);

        for (scope.symbols.values()) |*sym| {
            if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                sym.state = .consumed;
            }
        }
    }

    fn checkFunc(self: *TypeChecker, func: *ast.FuncDecl) !void {
        if (func.is_decl_only) return;

        const previous_name = self.current_function_name;
        self.current_function_name = func.name;
        defer self.current_function_name = previous_name;

        // E_res: view bookkeeping is per function body.
        const previous_borrow_origin = self.current_ret_borrow_origin;
        self.current_ret_borrow_origin = func.ret_borrow_origin;
        defer self.current_ret_borrow_origin = previous_borrow_origin;
        self.view_origin_of.clearRetainingCapacity();
        self.view_def_depth.clearRetainingCapacity();
        self.invalidated_origins.clearRetainingCapacity();

        const previous_fn_is_async = self.current_fn_is_async;
        self.current_fn_is_async = func.is_async;
        defer self.current_fn_is_async = previous_fn_is_async;

        const previous_fn_is_variadic_def = self.current_fn_is_variadic_def;
        self.current_fn_is_variadic_def = func.is_variadic and func.is_extern and !func.is_decl_only;
        defer self.current_fn_is_variadic_def = previous_fn_is_variadic_def;

        const previous_namespace = self.current_function_namespace;
        self.current_function_namespace = if (self.resolveFunctionAliasMetadata(func.name)) |metadata| metadata.namespace else null;
        defer self.current_function_namespace = previous_namespace;

        var scope = try Scope.init(self.allocator, self.global_scope);
        try self.scope_pool.append(scope);

        try self.defineSymbol(scope, "return_ty_sentinel", func.ret_ty, true);

        for (func.params) |p| {
            const local_ty = if (p.is_borrow) try self.makeBorrowType(p.ty) else p.ty;
            try self.defineSymbol(scope, p.name, local_ty, false);
            markExternalStorage(scope, p.name, local_ty);
        }

        // F2-A arena batch (C1): `@arena fn` — the whole body is one
        // arena domain (the attribute sugar's equivalent expansion;
        // parameters were defined above, before the frame opens, so
        // they stay ordinary-domain). A tail expression is a return
        // for escape purposes and is scanned before the frame closes.
        if (func.is_arena) try self.pushArenaFrame();
        defer if (func.is_arena) self.popArenaFrame();

        const body_scope = try self.checkBlock(func.body, scope, func.ret_ty, null, null);

        if (func.is_arena and !isPrimitiveType(func.ret_ty, .void_type) and func.body.len > 0) {
            const last = func.body[func.body.len - 1];
            if (last.* == .expr_stmt and !stmtTerminates(last)) {
                try self.checkArenaReturnFlow(last.expr_stmt, scope);
            }
        }

        // DEF deep-drop batch: place-taint pass over the checked body.
        try self.computeDropTaint(func.body);

        // A synchronous text function has no value-producing epilogue.
        // A trailing expression is checked against the declared type below.
        // Async state machines have their own pending/ready rules.
        if (self.check_text_outputs and !func.is_async and !isPrimitiveType(func.ret_ty, .void_type) and
            (func.body.len == 0 or func.body[func.body.len - 1].* != .expr_stmt) and
            textCanReachValueEnd(func.body))
        {
            self.setError("MissingReturn: function '{s}' can reach the end without a value of type {s}; return a value or use a tail expression", .{ func.name, typeDesc(func.ret_ty) });
            return TypeError.TypeMismatch;
        }

        if (!isPrimitiveType(func.ret_ty, .void_type) and func.body.len > 0) {
            const last = func.body[func.body.len - 1];
            if (last.* == .expr_stmt and !stmtTerminates(last)) {
                const raw_tail_ty = self.expr_types.get(last.expr_stmt) orelse return TypeError.CompileError;
                const tail_ty = try self.refineStringLiteralForSlot(last.expr_stmt, raw_tail_ty, func.ret_ty);
                if (!self.valueAssignableTo(func.ret_ty, tail_ty)) {
                    self.setError("TypeMismatch in function tail expression: expected {s}, actual {s}", .{ typeDesc(func.ret_ty), typeDesc(tail_ty) });
                    return TypeError.TypeMismatch;
                }
                // A tail expression is a return for escape purposes
                // (same rule as an explicit return statement).
                if (func.ret_ty.* == .borrow) {
                    try self.checkReturnedBorrowEscape(body_scope, last.expr_stmt);
                }
            }
        }

        // Verify that all parameters or locals in the function root scope are consumed (or we auto-release them)
        // For parameters/locals remaining active at function exit, compile-time checklist forces release.
        var fn_exit_cleanup_list = std.array_list.Managed([]const u8).init(self.allocator);
        for (scope.symbols.values()) |*sym| {
            if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                if (isPrimitiveType(func.ret_ty, .void_type)) {
                    // If it returns void, we can auto-release.
                    // The auto-release must be materialised for codegen: the
                    // implicit void epilogue emits exactly this list (same
                    // filters as the return-statement cleanup collection,
                    // including the issue013 borrow-alias skip).
                    if (!(self.issue013SkipApplies(scope, sym))) {
                        try fn_exit_cleanup_list.append(sym.name);
                    }
                    sym.state = .consumed;
                } else if (func.body.len > 0) {
                    // DEF-REFCELL-PAYLOAD-ACCOUNTING: a value return does
                    // NOT always go through a `return` statement — an
                    // implicit tail expression returns without one, and
                    // the tail path only releases the tail statement's
                    // block-local cleanups, never the root-scope
                    // parameters (the old comment claimed "return
                    // statement handles cleanups", which is false for
                    // tails: `fn f(cell: &RefCell<T>) -> i64 {
                    // cell.borrow().value }` leaked `cell` at exit,
                    // trap 1012). Record the same exit list for a real
                    // tail so the tail path can emit it; bindings that
                    // escape into the tail result are skipped, exactly
                    // as the return-statement collection does.
                    const last = func.body[func.body.len - 1];
                    if (last.* == .expr_stmt and !stmtTerminates(last)) {
                        if (self.functionExitBindingEscapes(scope, last.expr_stmt, sym.name)) continue;
                        if (self.issue013SkipApplies(scope, sym)) continue;
                        try fn_exit_cleanup_list.append(sym.name);
                        sym.state = .consumed;
                    }
                }
            }
        }
        if (fn_exit_cleanup_list.items.len > 0) {
            try self.fn_exit_cleanups.put(func, fn_exit_cleanup_list);
        } else {
            fn_exit_cleanup_list.deinit();
        }
    }

    fn checkBlock(
        self: *TypeChecker,
        body: []const *ast.Node,
        parent_scope: *Scope,
        ret_ty: *ast.Type,
        loop_node: ?*ast.Node,
        current_loop_scope: ?*Scope,
    ) !*Scope {
        _ = loop_node;
        var scope = try Scope.init(self.allocator, parent_scope);
        try self.scope_pool.append(scope);

        for (body) |stmt| {
            try self.checkStmt(stmt, scope, ret_ty, current_loop_scope);
        }

        // Auto-cleanup for variables local to this block that are still active.
        // Raw pointers are non-owning, but they still need lexical liveness end
        // markers so generated SA does not leave pointer locals Active at exit.
        var cleanup_list = std.array_list.Managed([]const u8).init(self.allocator);
        for (scope.symbols.values()) |*sym| {
            if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                // Block-local borrows still need lexical end cleanups so codegen can
                // release tracked borrow handles such as RefCell shared/mut borrows.
                if (sym.ty.* == .primitive and sym.ty.primitive == .raw_ptr) continue;
                // issue013: if another active local has borrow_source == sym.name,
                // the borrow handle was moved into that local; skip the source here
                // so we do not emit a double `!name` release.
                if (self.issue013SkipApplies(scope, sym)) continue;
                try cleanup_list.append(sym.name);
                sym.state = .consumed;
            }
        }

        if (cleanup_list.items.len > 0) {
            // Associated cleanup list with the block's last statement, or block node itself
            if (body.len > 0) {
                const last_stmt = body[body.len - 1];
                if (last_stmt.* != .return_stmt and last_stmt.* != .break_stmt and last_stmt.* != .continue_stmt) {
                    try self.cleanups.put(last_stmt, cleanup_list);
                } else {
                    cleanup_list.deinit();
                }
            } else {
                cleanup_list.deinit();
            }
        } else {
            cleanup_list.deinit();
        }
        return scope;
    }

    /// Reachability of the function end, not the last basic block.
    /// A terminating prefix is decisive even with dead statements after it.
    /// A nested block's final value is not an implicit function return.
    fn textCanReachValueEnd(body: []const *ast.Node) bool {
        for (body) |stmt| {
            if (stmtTerminates(stmt)) return false;
            switch (stmt.*) {
                .block_stmt => |blk| if (!textCanReachValueEnd(blk.body)) return false,
                .arena_stmt => |blk| if (!textCanReachValueEnd(blk.body)) return false,
                .while_stmt => |loop| {
                    if (loop.let_pattern == null and loop.cond.* == .literal and
                        loop.cond.literal == .bool_val and loop.cond.literal.bool_val and
                        !lowering_rules.blockContainsCurrentLoopBreak(loop.body)) return false;
                },
                .select_stmt => |sel| {
                    if (sel.default_body) |b| if (textCanReachValueEnd(b)) continue;
                    if (sel.timeout_body) |b| if (textCanReachValueEnd(b)) continue;
                    for (sel.cases) |arm| {
                        if (textCanReachValueEnd(arm.body)) break;
                    } else return false;
                },
                else => {},
            }
        }
        return true;
    }

    fn blockTerminates(body: []const *ast.Node) bool {
        if (body.len == 0) return false;
        return stmtTerminates(body[body.len - 1]);
    }

    fn stmtTerminates(stmt: *const ast.Node) bool {
        return switch (stmt.*) {
            .return_stmt, .break_stmt, .continue_stmt => true,
            .expr_stmt => |expr| exprTerminates(expr),
            else => false,
        };
    }

    fn exprTerminates(expr: *const ast.Node) bool {
        return switch (expr.*) {
            .call_expr => |call| lowering_rules.isPanicBuiltinName(call.func_name),
            .unsafe_expr => |ue| blockTerminates(ue.body),
            .if_expr => |ife| blockTerminates(ife.then_block) and if (ife.else_block) |eb| blockTerminates(eb) else false,
            .match_expr => |mat| blk: {
                if (mat.cases.len == 0) break :blk false;
                for (mat.cases) |case| {
                    if (!blockTerminates(case.body)) break :blk false;
                }
                break :blk true;
            },
            // #7: an all-diverging `switch` tail (every arm returns/panics,
            // with a `default` arm so no value can fall through) terminates
            // the function; without this the tail check misreports the
            // void-typed switch statement as a value mismatch.
            .switch_expr => |swe| blk: {
                if (swe.cases.len == 0) break :blk false;
                var has_default = false;
                for (swe.cases) |case| {
                    if (lowering_rules.isSwitchDefaultPattern(case.pattern)) has_default = true;
                    if (!blockTerminates(case.body)) break :blk false;
                }
                break :blk has_default;
            },
            else => false,
        };
    }

    // A lexical snapshot contains every enclosing frame. In text mode
    // the declaration, not its spelling, is the identity: restoring an
    // outer state onto a shadowing local loses its initialization proof.
    // Use the same stable ids as the place ledger, never symbol pointers.
    const ScopeStates = union(enum) {
        bindings: std.AutoHashMap(u64, ValueState),
        names: std.StringHashMap(ValueState),

        fn deinit(self: *ScopeStates) void {
            switch (self.*) {
                inline else => |*states| states.deinit(),
            }
        }

        fn get(self: *const ScopeStates, symbol: *const Symbol) ?ValueState {
            return switch (self.*) {
                .bindings => |states| states.get(symbol.uid),
                .names => |states| states.get(symbol.name),
            };
        }
    };

    fn saveScopeStates(self: *TypeChecker, scope: *Scope) TypeError!ScopeStates {
        var states: ScopeStates = if (self.check_text_outputs)
            .{ .bindings = std.AutoHashMap(u64, ValueState).init(self.allocator) }
        else
            .{ .names = std.StringHashMap(ValueState).init(self.allocator) };
        errdefer states.deinit();
        var curr: ?*Scope = scope;
        while (curr) |s| {
            var iter = s.symbols.iterator();
            while (iter.next()) |entry| {
                const symbol = entry.value_ptr;
                switch (states) {
                    .bindings => |*by_id| try by_id.put(self.moveRootUid(symbol), symbol.state),
                    .names => |*by_name| try by_name.put(entry.key_ptr.*, symbol.state),
                }
            }
            curr = s.parent;
        }
        return states;
    }

    fn restoreScopeStates(_: *TypeChecker, scope: *Scope, saved: *const ScopeStates) void {
        var curr: ?*Scope = scope;
        while (curr) |s| {
            var iter = s.symbols.iterator();
            while (iter.next()) |entry| {
                if (saved.get(entry.value_ptr)) |state| entry.value_ptr.state = state;
            }
            curr = s.parent;
        }
    }

    // CB-1 (DEF-SLA-FIELD-MOVE-BRANCH): branch-scoped field place tracking.
    //
    // `field_moves`, `pending_field_moves` and `field_borrows` are flat
    // lists that used to survive an if/else merge untouched: a move
    // committed in a terminating `then` branch (e.g. `return Big{...q.mag}`)
    // leaked into the fall-through path, so a later use of the same field
    // was rejected as UseAfterMove even though the move can only happen on
    // the dead path. Snapshot the three lists at a branch boundary and
    // merge them with exactly the action the symbol states use
    // (control_flow_rules.planBranchStateMerge):
    //   .restore_pre  -- both branches terminate: drop both branches' entries.
    //   .restore_else -- then terminates: keep only the else branch's entries.
    //   .restore_then -- else terminates: keep only the then branch's entries.
    //   .keep_current -- both branches live: union (a place moved or
    //                    borrowed in either live branch stays recorded,
    //                    matching the symbol-state phi rule that marks a
    //                    binding consumed when the branches disagree).
    const BranchPlaceLens = struct {
        moves: usize,
        pending: usize,
        borrows: usize,
    };

    fn snapshotBranchPlaceLens(self: *TypeChecker) BranchPlaceLens {
        return .{
            .moves = self.field_moves.items.len,
            .pending = self.pending_field_moves.items.len,
            .borrows = self.field_borrows.items.len,
        };
    }

    fn truncateBranchPlaces(self: *TypeChecker, lens: BranchPlaceLens) void {
        self.field_moves.shrinkRetainingCapacity(lens.moves);
        self.pending_field_moves.shrinkRetainingCapacity(lens.pending);
        self.field_borrows.shrinkRetainingCapacity(lens.borrows);
    }

    fn fieldMoveRecorded(moves: []const FieldMove, entry: FieldMove) bool {
        for (moves) |m| {
            if (m.root_uid == entry.root_uid and fieldPlacesIdentical(m.place, entry.place)) return true;
        }
        return false;
    }

    fn fieldBorrowRecorded(borrows: []const FieldBorrow, entry: FieldBorrow) bool {
        for (borrows) |b| {
            if (b.value_root_uid == entry.value_root_uid and std.mem.eql(u8, b.borrower, entry.borrower) and fieldPlacesIdentical(b.place, entry.place)) return true;
        }
        return false;
    }

    /// Merge branch-local field place entries after an if/else. `pre` is
    /// the snapshot taken before the then branch; `then_moves`,
    /// `then_pending` and `then_borrows` are copies of the entries the
    /// then branch added. On entry the lists hold the pre-branch entries
    /// plus the else branch's entries.
    fn mergeBranchPlaces(
        self: *TypeChecker,
        pre: BranchPlaceLens,
        then_moves: []const FieldMove,
        then_pending: []const FieldMove,
        then_borrows: []const FieldBorrow,
        action: control_flow_rules.BranchStateMergeAction,
    ) TypeError!void {
        switch (action) {
            .restore_pre => self.truncateBranchPlaces(pre),
            .restore_else => {},
            .restore_then => {
                self.truncateBranchPlaces(pre);
                try self.field_moves.appendSlice(then_moves);
                try self.pending_field_moves.appendSlice(then_pending);
                try self.field_borrows.appendSlice(then_borrows);
            },
            .keep_current => {
                // Snapshot the else branch's entries before truncating.
                const else_moves = try self.allocator.dupe(FieldMove, self.field_moves.items[pre.moves..]);
                defer self.allocator.free(else_moves);
                const else_pending = try self.allocator.dupe(FieldMove, self.pending_field_moves.items[pre.pending..]);
                defer self.allocator.free(else_pending);
                const else_borrows = try self.allocator.dupe(FieldBorrow, self.field_borrows.items[pre.borrows..]);
                defer self.allocator.free(else_borrows);
                self.truncateBranchPlaces(pre);
                try self.field_moves.appendSlice(then_moves);
                try self.pending_field_moves.appendSlice(then_pending);
                try self.field_borrows.appendSlice(then_borrows);
                for (else_moves) |entry| {
                    if (!fieldMoveRecorded(self.field_moves.items, entry)) try self.field_moves.append(entry);
                }
                for (else_pending) |entry| {
                    if (!fieldMoveRecorded(self.pending_field_moves.items, entry)) try self.pending_field_moves.append(entry);
                }
                for (else_borrows) |entry| {
                    if (!fieldBorrowRecorded(self.field_borrows.items, entry)) try self.field_borrows.append(entry);
                }
            },
        }
    }

    fn mergeMultiBranchScopeStates(
        self: *TypeChecker,
        scope: *Scope,
        saved_states: *const ScopeStates,
        live_states: []const ScopeStates,
        live_bodies: []const []const *ast.Node,
    ) TypeError!void {
        switch (control_flow_rules.planMultiBranchStateMerge(live_states.len)) {
            .restore_pre => self.restoreScopeStates(scope, saved_states),
            .restore_single => self.restoreScopeStates(scope, &live_states[0]),
            .intersect_live => {
                var branch_values = try self.allocator.alloc(ValueState, live_states.len);
                defer self.allocator.free(branch_values);

                var curr: ?*Scope = scope;
                while (curr) |s| {
                    var iter = s.symbols.iterator();
                    while (iter.next()) |entry| {
                        const name = entry.key_ptr.*;
                        if (isInternalSymbol(name)) continue;
                        for (live_states, 0..) |states, idx| {
                            branch_values[idx] = states.get(entry.value_ptr) orelse .active;
                        }
                        const merged = control_flow_rules.intersectLiveBranchValueStates(branch_values);
                        entry.value_ptr.state = merged;
                        if (merged != .consumed) continue;

                        for (branch_values, live_bodies) |state, body| {
                            if (state != .active or body.len == 0) continue;
                            const last = body[body.len - 1];
                            var list = self.phi_cleanups.get(last) orelse std.array_list.Managed([]const u8).init(self.allocator);
                            try list.append(name);
                            try self.phi_cleanups.put(last, list);
                        }
                    }
                    curr = s.parent;
                }
            },
        }
    }

    fn restoreUninitializedFromSaved(self: *TypeChecker, scope: *Scope, saved: *const ScopeStates) void {
        _ = self;
        var curr: ?*Scope = scope;
        while (curr) |s| {
            var iter = s.symbols.iterator();
            while (iter.next()) |entry| {
                if (saved.get(entry.value_ptr)) |state| {
                    if (state == .uninitialized) entry.value_ptr.state = .uninitialized;
                }
            }
            curr = s.parent;
        }
    }

    fn checkStmt(
        self: *TypeChecker,
        stmt: *ast.Node,
        scope: *Scope,
        ret_ty: *ast.Type,
        current_loop_scope: ?*Scope,
    ) TypeError!void {
        self.checkStmtImpl(stmt, scope, ret_ty, current_loop_scope) catch |err| {
            if (self.last_error.len == 0) {
                self.setError("checkStmt failed at node tag {s}", .{@tagName(stmt.*)});
            }
            return err;
        };
    }

    fn checkStmtImpl(
        self: *TypeChecker,
        stmt: *ast.Node,
        scope: *Scope,
        ret_ty: *ast.Type,
        current_loop_scope: ?*Scope,
    ) TypeError!void {
        switch (stmt.*) {
            .using_decl => |u| {
                const normalized = try self.normalizeUsingPath(u.path);
                try scope.using_modules.append(normalized);
            },
            .let_stmt => |let| {
                // Goroutine syntax batch: a Chan::new initializer must
                // be bound by an explicit Chan<T> annotation; validate
                // the payload rules here and hand the payload type to
                // the intrinsic through chan_new_pending.
                if (let.value.* == .call_expr and let.value.call_expr.associated_target != null and std.mem.eql(u8, let.value.call_expr.associated_target.?, "Chan") and std.mem.eql(u8, let.value.call_expr.func_name, "new")) {
                    const declared = let.ty orelse {
                        self.setError("Chan::new requires an explicit Chan<T> type annotation on the binding so the payload type is known (for example `let ch: Chan<u64> = Chan::new(0);`)", .{});
                        return TypeError.TypeMismatch;
                    };
                    const payload_ty = chanPayloadTypeOf(declared) orelse {
                        self.setError("Chan::new binding annotation must be a Chan<T> type", .{});
                        return TypeError.TypeMismatch;
                    };
                    _ = try self.validateChanPayload(payload_ty, "Chan::new");
                    try self.chan_new_pending.put(let.value, payload_ty);
                    try self.chan_new_validated.put(let.value, {});
                }
                const raw_val_ty = try self.checkExpr(let.value, scope);
                if (typeIsVaListValue(raw_val_ty) or (let.ty != null and typeIsVaListValue(let.ty.?))) {
                    self.setError("VaList is not copyable: it cannot be bound to a new name, stored, or returned; pass the variadic parameter itself to va_next_*", .{});
                    return TypeError.TypeMismatch;
                }
                const declared_ty = let.ty orelse raw_val_ty;
                const val_ty = try self.refineStringLiteralForSlot(let.value, raw_val_ty, declared_ty);
                // F2-A C1: the value flowing into the new binding must
                // belong to the binding's ownership domain (R2/R3/R6).
                try self.checkArenaStoreFlow(let.value, scope, self.currentArenaDomain());
                if (let.ty != null and val_ty.* == .array and declared_ty.* == .array) {
                    self.expr_types.put(let.value, declared_ty) catch return TypeError.OutOfMemory;
                }
                // Vec-literal element-type unification (DEF-ROSETTA32):
                // a `vec(...)` literal's recorded type comes from arg
                // inference alone (bare int literals default to i64),
                // while every read of the binding uses the declared
                // Vec<T>. With compact element slots the two disagree
                // on the push stride. Record the declared type for the
                // literal (same pattern as the array case above) so
                // codegen derives the element slot size from T.
                if (let.ty != null and let.value.* == .call_expr and let.value.call_expr.associated_target == null and std.mem.eql(u8, let.value.call_expr.func_name, "vec") and val_ty.* == .user_defined and declared_ty.* == .user_defined and std.mem.eql(u8, val_ty.user_defined.name, "Vec") and val_ty.user_defined.generics.len == 1 and std.mem.eql(u8, declared_ty.user_defined.name, "Vec") and declared_ty.user_defined.generics.len == 1) {
                    self.expr_types.put(let.value, declared_ty) catch return TypeError.OutOfMemory;
                }
                // Vec::with_capacity element-type unification (muse
                // 49610): the call's recorded type carries an infer
                // element (no parseable explicit generics on the
                // associated call), so codegen would size the buffer
                // with the default 8-byte slot -- safe over-allocation
                // for compact elements (Vec<u8> allocates/memsets 8x),
                // but wasteful for the preallocation use case. Record
                // the declared Vec<T> for the call (same pattern as
                // the vec(...) literal case above) so both backends
                // derive the element slot size from T. Unannotated
                // bindings keep the infer type and the safe default.
                if (let.ty != null and let.value.* == .call_expr and std.mem.eql(u8, let.value.call_expr.associated_target orelse "", "Vec") and std.mem.eql(u8, let.value.call_expr.func_name, "with_capacity") and val_ty.* == .user_defined and declared_ty.* == .user_defined and std.mem.eql(u8, val_ty.user_defined.name, "Vec") and val_ty.user_defined.generics.len == 1 and std.mem.eql(u8, declared_ty.user_defined.name, "Vec") and declared_ty.user_defined.generics.len == 1) {
                    self.expr_types.put(let.value, declared_ty) catch return TypeError.OutOfMemory;
                }
                // DEF-STRING-STR-CONTRACT (S05 ruling A): a Str-annotated
                // let initialized from a raw String / string literal takes
                // the same zero-copy ptr+len view as a call argument.
                // Record it for codegen and skip the strict assignability
                // check (the binding's declared type stays Str; the
                // initializer keeps its own type so the view has a source).
                const str_view_coerced = let.ty != null and self.canStringToStrView(declared_ty, let.value, val_ty);
                if (str_view_coerced) {
                    self.str_view_coerce_args.put(let.value, {}) catch return TypeError.OutOfMemory;
                }
                if (!str_view_coerced and !self.valueAssignableTo(declared_ty, val_ty)) {
                    if (declared_ty.* == .user_defined and std.mem.eql(u8, declared_ty.user_defined.name, "Slice") and declared_ty.user_defined.generics.len == 1 and val_ty.* == .borrow) {
                        if (arrayType(val_ty.borrow)) |arr| {
                            if (self.typesEqual(declared_ty.user_defined.generics[0], arr.elem)) {
                                try self.defineSymbol(scope, let.name, declared_ty, false);
                                return;
                            }
                        }
                    }
                    if (self.canCoerceToDynBox(declared_ty, val_ty)) |trait_name| {
                        self.dyn_box_coercions.put(let.value, trait_name) catch return TypeError.OutOfMemory;
                    } else if (self.canCoerceRcNewToDynRc(declared_ty, val_ty, let.value)) |trait_name| {
                        self.dyn_rc_coercions.put(let.value, trait_name) catch return TypeError.OutOfMemory;
                    } else {
                        self.setError("TypeMismatch in let {s}: declared tag={s}, val tag={s}", .{ let.name, @tagName(declared_ty.*), @tagName(val_ty.*) });
                        return TypeError.TypeMismatch;
                    }
                }
                if (let.value.* == .identifier) {
                    if (scope.lookup(let.value.identifier)) |source| {
                        // SEC-1b (m67, R1394 correction): a whole-binding
                        // let of a bare Vec/GrowVec emits one VEC_CLONE with
                        // zero CLONE_ELEM / STRING_BUF_CLONE -- a shallow
                        // copy-as-move. When the element type owns heap
                        // handles (String, Vec, ...), the clone shares those
                        // element buffers with the source: a deep-freeing
                        // sink then frees the source's storage and a later
                        // read of the source crashes. Record that transfer
                        // like any other owned whole-binding move.
                        //
                        // Scalar-element Vecs (u8/i64/... -- the fmt.sla:848
                        // `let body = raw; len(raw)` shape) copy their element
                        // slots by value; no buffer is shared, so the source
                        // stays live (R1394 exemption preserved).
                        //
                        // Struct value moves (d11/d06 form, by-value struct
                        // parameters) are untouched: those emit VEC_CLONE +
                        // CLONE_ELEM and already go through this same branch.
                        const vec_owns_elems = blk: {
                            if (lowering_rules.vecElementType(source.ty)) |elem| break :blk self.literalFieldOwnsHandles(elem, 0);
                            if (lowering_rules.growVecElementType(source.ty)) |elem| break :blk self.literalFieldOwnsHandles(elem, 0);
                            break :blk false;
                        };
                        const vec_scalar_shared = !lowering_rules.isDiscardName(let.name) and
                            (lowering_rules.vecElementType(source.ty) != null or lowering_rules.growVecElementType(source.ty) != null) and
                            !vec_owns_elems;
                        if (!vec_scalar_shared and !self.typeIsCopy(source.ty) and !isBorrowLikeType(source.ty)) {
                            if (self.rootHasLiveFieldBorrow(scope, let.value.identifier)) |conflict| {
                                self.setError("BorrowConflict: cannot move `{s}` into `{s}` while `{s}` is still borrowed by `{s}`", .{ let.value.identifier, let.name, self.fieldPlaceDesc(conflict.place), conflict.borrower });
                                return TypeError.InvalidBorrow;
                            }
                            try self.consumeBinding(scope, let.value.identifier, source, "implicit let move");
                            // E_res: moving an owner kills its views.
                            {
                                var vit = self.view_origin_of.valueIterator();
                                while (vit.next()) |origin| {
                                    if (std.mem.eql(u8, origin.*, let.value.identifier)) {
                                        try self.invalidated_origins.put(let.value.identifier, {});
                                        break;
                                    }
                                }
                            }
                        }
                    }
                }
                // SEG1 (cxxxvii): a field / array element / tuple element
                // read into a let is a shallow copy-as-move in both
                // emitters -- the source's deep drop is suppressed and the
                // new binding owns the element buffers (m32/m59/m60).
                // Record the transfer so a later read of that exact source
                // position is rejected loudly. Whole-binding let reads of
                // owning values are tracked above (SEC-1b: bare Vec with
                // owning element types included); Copy / borrow-like sources
                // and scalar-element Vecs keep the binding live.
                if (let.value.* != .identifier) {
                    const let_ctx = std.fmt.allocPrint(self.allocator, "let binding `{s}`", .{let.name}) catch return TypeError.OutOfMemory;
                    try self.consumeLetPlace(scope, let.value, val_ty, let_ctx);
                }
                if (!isDiscardName(let.name)) {
                    try self.defineSymbol(scope, let.name, declared_ty, false);
                    // F2+F10 (X_checker_unified): remember the
                    // initializer node so a later struct-literal store
                    // can re-pin its inferred element type to the
                    // field's declared element type.
                    if (scope.lookupLocal(let.name)) |sym| sym.init_node = let.value;
                    // E_res: a binding initialized from a view
                    // production (or from another view binding) is
                    // itself a view of the same origin.
                    if (self.viewOriginOfExpr(let.value)) |vorigin| {
                        try self.view_origin_of.put(let.name, vorigin);
                        try self.view_def_depth.put(let.name, self.closure_depth);
                    }
                    // B2: a `ptr` field read is a copy, not a borrow --
                    // do not register a field borrow for it (see
                    // lowering_rules.isFieldBorrowLikeType).
                    if (isFieldBorrowLikeType(declared_ty)) {
                        if (directBorrowSource(let.value)) |source| {
                            scope.lookupLocal(let.name).?.borrow_source = source;
                        }
                        if (self.borrowPlaceOfValue(scope, let.value)) |place| {
                            try self.registerDeclaredBorrow(scope, place, let.name, let.value.* == .borrow_expr);
                        }
                    }
                }
            },
            .let_else_stmt => |let| {
                const value_ty = try self.checkExpr(let.value, scope);
                _ = try self.checkBlock(let.else_block, scope, ret_ty, null, current_loop_scope);
                if (!blockTerminates(let.else_block)) {
                    self.setError("let else block must diverge", .{});
                    return TypeError.TypeMismatch;
                }
                try self.definePatternBindings(scope, let.pattern, value_ty, "let else", false);
            },
            .let_destructure_stmt => |let| {
                const val_ty = try self.checkExpr(let.value, scope);
                if (let.is_slice) {
                    const elem_ty = if (arrayType(val_ty)) |arr| arr.elem else if (sliceElementType(val_ty)) |elem| elem else {
                        self.setError("slice destructuring requires array or slice value, actual tag={s}", .{@tagName(val_ty.*)});
                        return TypeError.TypeMismatch;
                    };
                    if (let.rest_name == null) {
                        self.setError("slice destructuring requires a rest binding", .{});
                        return TypeError.InvalidArgsCount;
                    }
                    if (let.names.len > 0 and val_ty.* == .array and val_ty.array.len < let.names.len) {
                        self.setError("slice destructuring arity mismatch: pattern={}, array={}", .{ let.names.len, val_ty.array.len });
                        return TypeError.InvalidArgsCount;
                    }
                    for (let.names) |name| {
                        if (!isDiscardName(name)) {
                            try self.defineSymbol(scope, name, elem_ty, false);
                        }
                    }
                    if (let.rest_name) |rest_name| {
                        if (!isDiscardName(rest_name)) {
                            try self.defineSymbol(scope, rest_name, try self.makeSliceType(elem_ty), false);
                        }
                    }
                    if (let.rest_alias) |rest_alias| {
                        if (!isDiscardName(rest_alias)) {
                            try self.defineSymbol(scope, rest_alias, try self.makeSliceType(elem_ty), false);
                        }
                    }
                } else {
                    if (val_ty.* != .tuple) {
                        self.setError("let destructuring requires tuple value, actual tag={s}", .{@tagName(val_ty.*)});
                        return TypeError.TypeMismatch;
                    }
                    if (let.names.len != val_ty.tuple.elems.len) {
                        self.setError("let destructuring arity mismatch: pattern={}, tuple={}", .{ let.names.len, val_ty.tuple.elems.len });
                        return TypeError.InvalidArgsCount;
                    }
                    for (let.names, val_ty.tuple.elems) |name, elem_ty| {
                        if (!isDiscardName(name)) {
                            try self.defineSymbol(scope, name, elem_ty, false);
                        }
                    }
                }
                if (rootIdentifier(let.value)) |name| {
                    const sym = scope.lookup(name) orelse return TypeError.UndefinedVariable;
                    if (sym.state == .consumed) return TypeError.UseAfterMove;
                    // FB-010: mirror the plain-let implicit-move exemption.
                    // A Copy or borrow-like root is not consumed by moving
                    // out of it, destructuring included; the two adjacent
                    // move sites must use the same exemption caliber.
                    if (!self.typeIsCopy(sym.ty) and !isBorrowLikeType(sym.ty)) {
                        try self.consumeBinding(scope, name, sym, "destructuring move");
                    }
                }
            },
            .const_stmt => |c| {
                const raw_val_ty = try self.checkExpr(c.value, scope);
                const declared_ty = c.ty orelse raw_val_ty;
                const val_ty = try self.refineStringLiteralForSlot(c.value, raw_val_ty, declared_ty);
                // F2-A C1: same domain flow rule as let (R2/R3/R6).
                try self.checkArenaStoreFlow(c.value, scope, self.currentArenaDomain());
                if (c.ty != null and val_ty.* == .array and declared_ty.* == .array) {
                    self.expr_types.put(c.value, declared_ty) catch return TypeError.OutOfMemory;
                }
                if (!self.valueAssignableTo(declared_ty, val_ty)) {
                    if (self.canCoerceToDynBox(declared_ty, val_ty)) |trait_name| {
                        self.dyn_box_coercions.put(c.value, trait_name) catch return TypeError.OutOfMemory;
                    } else if (self.canCoerceRcNewToDynRc(declared_ty, val_ty, c.value)) |trait_name| {
                        self.dyn_rc_coercions.put(c.value, trait_name) catch return TypeError.OutOfMemory;
                    } else {
                        self.setError("TypeMismatch in const {s}: declared tag={s}, val tag={s}", .{ c.name, @tagName(declared_ty.*), @tagName(val_ty.*) });
                        return TypeError.TypeMismatch;
                    }
                }
                // muse 49959: a local const mirrors the let arm's
                // ownership discipline. A whole-binding const of an
                // owned value is a shallow copy-as-move in both
                // emitters, so record the transfer exactly like let
                // (same exemptions: Copy / borrow-like sources and
                // scalar-element Vecs keep the source live); a place
                // read into a const records the place transfer via
                // consumeLetPlace. Without this the checker accepted
                // aliasing consts that crashed or trapped at the SA
                // layer (c03-c06, c13, c17) and rejected nothing
                // while codegen still dropped the source (c08/c16).
                if (c.value.* == .identifier) {
                    if (scope.lookup(c.value.identifier)) |source| {
                        const vec_owns_elems = blk: {
                            if (lowering_rules.vecElementType(source.ty)) |elem| break :blk self.literalFieldOwnsHandles(elem, 0);
                            if (lowering_rules.growVecElementType(source.ty)) |elem| break :blk self.literalFieldOwnsHandles(elem, 0);
                            break :blk false;
                        };
                        const vec_scalar_shared = !lowering_rules.isDiscardName(c.name) and
                            (lowering_rules.vecElementType(source.ty) != null or lowering_rules.growVecElementType(source.ty) != null) and
                            !vec_owns_elems;
                        if (!vec_scalar_shared and !self.typeIsCopy(source.ty) and !isBorrowLikeType(source.ty)) {
                            if (self.rootHasLiveFieldBorrow(scope, c.value.identifier)) |conflict| {
                                self.setError("BorrowConflict: cannot move `{s}` into `{s}` while `{s}` is still borrowed by `{s}`", .{ c.value.identifier, c.name, self.fieldPlaceDesc(conflict.place), conflict.borrower });
                                return TypeError.InvalidBorrow;
                            }
                            try self.consumeBinding(scope, c.value.identifier, source, "implicit const move");
                            // Moving an owner kills its views (let twin).
                            {
                                var vit = self.view_origin_of.valueIterator();
                                while (vit.next()) |origin| {
                                    if (std.mem.eql(u8, origin.*, c.value.identifier)) {
                                        try self.invalidated_origins.put(c.value.identifier, {});
                                        break;
                                    }
                                }
                            }
                        }
                    }
                }
                if (c.value.* != .identifier) {
                    const const_ctx = std.fmt.allocPrint(self.allocator, "const binding `{s}`", .{c.name}) catch return TypeError.OutOfMemory;
                    try self.consumeLetPlace(scope, c.value, val_ty, const_ctx);
                }
                try self.defineSymbol(scope, c.name, declared_ty, true);
                // F2+F10 (X_checker_unified): same initializer
                // recording as the let arm.
                if (scope.lookupLocal(c.name)) |sym| sym.init_node = c.value;
                // muse 49959: view-origin and field-borrow registration,
                // mirroring the let arm, so a const view binding is
                // tracked like a let view binding.
                if (self.viewOriginOfExpr(c.value)) |vorigin| {
                    try self.view_origin_of.put(c.name, vorigin);
                    try self.view_def_depth.put(c.name, self.closure_depth);
                }
                if (isFieldBorrowLikeType(declared_ty)) {
                    if (directBorrowSource(c.value)) |source| {
                        scope.lookupLocal(c.name).?.borrow_source = source;
                    }
                    if (self.borrowPlaceOfValue(scope, c.value)) |place| {
                        try self.registerDeclaredBorrow(scope, place, c.name, c.value.* == .borrow_expr);
                    }
                }
            },
            .var_stmt => |v| {
                if (v.ty.* != .primitive) {
                    self.setError("var Phase 1 supports scalar primitive slots only: `{s}`", .{v.name});
                    return TypeError.TypeMismatch;
                }
                try self.defineSymbolWithState(scope, v.name, v.ty, false, .uninitialized);
            },
            .assign_stmt => |assign| {
                // View-types stage 1: rebinding a borrow binding ends its
                // previous borrow; assigning into a place that overlaps a
                // live field borrow is rejected (writing through a deref
                // target is the borrow's own use and stays legal).
                if (assign.target.* == .identifier) {
                    // Reassigning a root while any field of it is borrowed
                    // is rejected; rebinding a borrow binding itself only
                    // ends that binding's own borrow (its entries are
                    // rooted at the borrowed place, not at the binding).
                    if (self.rootHasLiveFieldBorrow(scope, assign.target.identifier)) |conflict| {
                        self.setError("BorrowConflict: cannot reassign `{s}` while `{s}` is still borrowed by `{s}`", .{ assign.target.identifier, self.fieldPlaceDesc(conflict.place), conflict.borrower });
                        return TypeError.InvalidBorrow;
                    }
                    self.dropFieldBorrowsOf(scope, assign.target.identifier);
                } else if (assign.target.* != .deref_expr) {
                    if (self.placeOfExpr(assign.target)) |place| {
                        if (self.liveFieldBorrowConflict(scope, place)) |conflict| {
                            self.setError("BorrowConflict: cannot assign to `{s}` while `{s}` is still borrowed by `{s}`", .{ self.fieldPlaceDesc(place), self.fieldPlaceDesc(conflict.place), conflict.borrower });
                            return TypeError.InvalidBorrow;
                        }
                    }
                }
                if (assign.target.* == .deref_expr) {
                    const deref_target_ty = try self.checkExpr(assign.target.deref_expr.expr, scope);
                    if (rwLockReadGuardInnerType(deref_target_ty) != null) {
                        self.setError("cannot assign through RwLock read guard", .{});
                        return TypeError.TypeMismatch;
                    }
                }
                // (cxlviii) DEF-TAKE-REPLACE: a store into a field place
                // reinitializes that slot, clearing a prior take/move's
                // consumed record before the target expression is checked
                // (otherwise the write itself tripped UseAfterMove).
                if (assign.target.* != .identifier) {
                    if (self.placeOfExpr(assign.target)) |target_place| {
                        self.clearFieldMovesForPlace(scope, target_place);
                    }
                }
                const target_ty = if (assign.target.* == .identifier) blk: {
                    const sym = scope.lookup(assign.target.identifier) orelse return TypeError.UndefinedVariable;
                    self.expr_types.put(assign.target, sym.ty) catch return TypeError.OutOfMemory;
                    break :blk sym.ty;
                } else try self.checkExpr(assign.target, scope);
                const prev_assign_target = self.assign_rhs_target_name;
                const prev_assign_value = self.assign_rhs_value;
                if (assign.target.* == .identifier) {
                    self.assign_rhs_target_name = assign.target.identifier;
                    self.assign_rhs_value = assign.value;
                }
                const raw_val_ty = self.checkExpr(assign.value, scope) catch |err| {
                    self.assign_rhs_target_name = prev_assign_target;
                    self.assign_rhs_value = prev_assign_value;
                    return err;
                };
                self.assign_rhs_target_name = prev_assign_target;
                self.assign_rhs_value = prev_assign_value;
                const val_ty = try self.refineStringLiteralForSlot(assign.value, raw_val_ty, target_ty);
                // E_res: storing a view into a field/element escapes
                // it; rebinding a view binding to a different origin
                // merges two origins, which v1 forbids.
                if (self.viewOriginOfExpr(assign.value)) |vorigin| {
                    if (assign.target.* != .identifier) {
                        self.setError("BorrowEscape: a borrow view may not be stored into a field or element (v1 borrows are non-escaping)", .{});
                        return TypeError.BorrowEscape;
                    }
                    const tname = assign.target.identifier;
                    if (self.view_origin_of.get(tname)) |existing| {
                        if (!std.mem.eql(u8, existing, vorigin)) {
                            self.setError("BorrowOriginMerge: `{s}` already holds a view of `{s}` and may not be rebound to a view of `{s}` (views of different origins may not merge)", .{ tname, existing, vorigin });
                            return TypeError.BorrowOriginMerge;
                        }
                    } else {
                        try self.view_origin_of.put(tname, vorigin);
                        try self.view_def_depth.put(tname, self.closure_depth);
                    }
                }
                if (!self.valueAssignableTo(target_ty, val_ty)) {
                    const target_name = if (assign.target.* == .identifier) assign.target.identifier else "<expr>";
                    if (self.current_function_name) |fn_name| {
                        self.setError("TypeMismatch in assign in {s}: target `{s}` tag={s}, val tag={s}", .{ fn_name, target_name, @tagName(target_ty.*), @tagName(val_ty.*) });
                    } else {
                        self.setError("TypeMismatch in assign: target `{s}` tag={s}, val tag={s}", .{ target_name, @tagName(target_ty.*), @tagName(val_ty.*) });
                    }
                    return TypeError.TypeMismatch;
                }
                // DEF-D1-ASSIGN: a plain assignment can concretize an
                // inferred binding (e.g. `let out = Vec::new();` then
                // `out = next;` where `next: Vec<MiniRec>`). Without
                // this, uses of the binding recorded before the
                // assignment (e.g. `out[j].key` inside the loop) keep a
                // stale `infer` element type and codegen fails on the
                // field access with a bare CodegenError (defect 1,
                // minim_tar_sort). Mirror the D23 collection-mutation
                // refresh: concretize the binding and re-resolve its
                // inferred place types.
                if (assign.target.* == .identifier and typeContainsInfer(target_ty) and !typeContainsInfer(val_ty)) {
                    const sym = scope.lookup(assign.target.identifier) orelse return TypeError.UndefinedVariable;
                    sym.ty = val_ty;
                    self.expr_types.put(assign.target, val_ty) catch return TypeError.OutOfMemory;
                    try self.refreshInferredPlaceTypes(assign.target.identifier, scope);
                }
                // F2-A C1: cross-domain deep-value flow (R2/R3/R6)
                // and the domain-pair record for the replace
                // conjunction (see arenaReplaceConjunction).
                try self.checkArenaAssignFlow(stmt, assign.target, assign.value, scope);
                // let bindings can be reassigned and indexed; const bindings cannot.
                if (rootIdentifier(assign.target)) |root_name| {
                    const sym = scope.lookup(root_name) orelse return TypeError.UndefinedVariable;
                    if (sym.is_const) return TypeError.CompileError;
                    if (sym.state == .uninitialized and assign.target.* != .identifier) {
                        self.setError("UseBeforeInit: var `{s}` must be assigned as a whole before field/index assignment", .{root_name});
                        return TypeError.UseBeforeInit;
                    }
                }
                if (assign.value.* == .identifier) {
                    const value_name = assign.value.identifier;
                    const target_name = rootIdentifier(assign.target);
                    if (target_name == null or !std.mem.eql(u8, target_name.?, value_name)) {
                        const sym = scope.lookup(value_name) orelse return TypeError.UndefinedVariable;
                        if (sym.state == .consumed) return TypeError.UseAfterMove;
                        if (sym.state == .uninitialized) {
                            self.setError("UseBeforeInit: var `{s}` is read before assignment", .{value_name});
                            return TypeError.UseBeforeInit;
                        }
                        if (!self.typeIsCopy(sym.ty) and !isBorrowLikeType(sym.ty)) {
                            if (self.rootHasLiveFieldBorrow(scope, value_name)) |conflict| {
                                self.setError("BorrowConflict: cannot move `{s}` while `{s}` is still borrowed by `{s}`", .{ value_name, self.fieldPlaceDesc(conflict.place), conflict.borrower });
                                return TypeError.InvalidBorrow;
                            }
                            try self.consumeBinding(scope, value_name, sym, "assignment move");
                        }
                    }
                }
                if (assign.target.* == .identifier) {
                    const sym = scope.lookup(assign.target.identifier) orelse return TypeError.UndefinedVariable;
                    // DEF deep-drop batch: an initialized owned old value
                    // must be dropped before the store. A `.consumed`
                    // binding has no old value (the REG-BR-6 reactivation
                    // below revives the binding for the NEW value); an
                    // `.uninitialized` one was never written. A
                    // self-assignment (`x = x`) keeps its value. The
                    // taint pass may still downgrade or remove this.
                    if (sym.state == .active) {
                        const self_assign = assign.value.* == .identifier and
                            std.mem.eql(u8, assign.value.identifier, assign.target.identifier);
                        if (!self_assign) {
                            const plan = try self.planValueDrop(sym.ty);
                            switch (plan.kind()) {
                                .none => {},
                                .buffer, .buffer_growvec => try self.assign_drop_old.put(stmt, .shallow),
                                .deep_vec, .deep_growvec, .deep_struct, .arc_ptr, .rc_ptr, .box_ptr => try self.assign_drop_old.put(stmt, .deep),
                            }
                        }
                    }
                    if (sym.state == .uninitialized) sym.state = .active;
                    // REG-BR-6: a whole-variable assignment redefines the
                    // binding, so a value consumed earlier (including by the
                    // assignment's own right-hand side, the `x = f(x, ..)`
                    // accumulation form) is live again from here on.
                    if (sym.state == .consumed) {
                        sym.state = .active;
                        sym.consumed_by_call = null;
                        sym.consumed_by_literal = null;
                    }
                    // View-types stage 1: rebinding a borrow binding to a
                    // new borrowed place registers the new borrow.
                    // B2: same ptr-read exemption as the let site.
                    if (isFieldBorrowLikeType(sym.ty)) {
                        if (self.borrowPlaceOfValue(scope, assign.value)) |place| {
                            try self.registerFieldBorrow(scope, place, assign.target.identifier);
                        }
                    }
                }
                // (cxlviii) DEF-TAKE-REPLACE: the store reinitializes the
                // target even when this statement's own RHS moved the
                // same place (`(*job).inbuf = f((*job).inbuf, ..)`).
                if (assign.target.* != .identifier) {
                    if (self.placeOfExpr(assign.target)) |target_place| {
                        self.clearFieldMovesForPlace(scope, target_place);
                    }
                }
            },
            .return_stmt => |ret| {
                if (ret.value) |val| {
                    // REG-LOOP-CONSUME: consumptions inside the return
                    // value leave the function with it and can never be
                    // loop-carried; consumeBinding's loop guard keys off
                    // this depth (see the field declaration).
                    const prev_return_value_depth = self.return_value_depth;
                    self.return_value_depth += 1;
                    const raw_val_ty = self.checkExpr(val, scope) catch |err| {
                        self.return_value_depth = prev_return_value_depth;
                        return err;
                    };
                    self.return_value_depth = prev_return_value_depth;
                    const val_ty = try self.refineStringLiteralForSlot(val, raw_val_ty, ret_ty);
                    // E_res: a view may leave the function only through
                    // an origin-annotated return naming the same root.
                    if (self.viewOriginOfExpr(val)) |view_origin| {
                        const expected = self.current_ret_borrow_origin orelse {
                            self.setError("BorrowEscape: returning a borrow view from `{s}`, which has no origin annotation; v1 borrows are non-escaping and may only be returned through a `-> &[u8][param]` / `-> &ptr[param]` annotation", .{self.current_function_name orelse "?"});
                            return TypeError.BorrowEscape;
                        };
                        if (!std.mem.eql(u8, view_origin, expected)) {
                            self.setError("BorrowEscape: the returned view borrows from `{s}`, but the return annotation of `{s}` names `{s}`", .{ view_origin, self.current_function_name orelse "?", expected });
                            return TypeError.BorrowEscape;
                        }
                    } else if (!self.valueAssignableTo(ret_ty, val_ty)) {
                        self.setError("TypeMismatch in return: expected {s}, actual {s}", .{ typeDesc(ret_ty), typeDesc(val_ty) });
                        return TypeError.TypeMismatch;
                    }
                    // A void expression carries no value, so returning it
                    // is meaningless in any function; in a void function it
                    // previously slipped past this check (void is
                    // assignable to void) and died in the LLVM backend
                    // with an internal error. Reject it here, where the
                    // diagnostic belongs.
                    if (isPrimitiveType(val_ty, .void_type)) {
                        self.setError("TypeMismatch in return: expression has type void, so there is no value to return - call it as a statement and use a bare return instead", .{});
                        return TypeError.TypeMismatch;
                    }
                    // A returned borrow must be rooted at storage that
                    // outlives this frame (a borrow/pointer parameter or
                    // a global); a borrow of frame-owned storage dangles
                    // as soon as the exit cleanup releases the root.
                    // Borrow-typed returns only: a raw `ptr` return is
                    // the unsafe escape hatch (the whole ptr idiom
                    // manufactures pointers from addresses on purpose)
                    // and stays unchecked here.
                    if (ret_ty.* == .borrow) {
                        try self.checkReturnedBorrowEscape(scope, val);
                    }
                    // Borrow-fix (muse 49763): return position enforces
                    // the same rule as arg/let -- returning a move-only
                    // place out of borrowed content (V13 `return
                    // opts.v.data`) is a genuine move; returning a Copy
                    // place (V7 `return opts.flags`) copies and is legal.
                    if (nodeHasPlaceShape(val)) {
                        if (self.placeOfExpr(val)) |place| {
                            if (place.segs.len > 0 and !self.isCopyByFieldOwnership(val_ty, 0)) {
                                if (scope.lookup(place.root)) |sym| {
                                    if (isBorrowLikeType(sym.ty)) {
                                        self.setError("BorrowUseAfterInvalidation: return cannot move `{s}` out of borrowed content", .{self.fieldPlaceDesc(place)});
                                        return TypeError.BorrowUseAfterInvalidation;
                                    }
                                }
                            }
                        }
                    }
                    // F2-A C1: escape route 1 (return).
                    try self.checkArenaReturnFlow(val, scope);
                } else {
                    if (!isPrimitiveType(ret_ty, .void_type)) {
                        self.setError("TypeMismatch in return void: expected tag={s}", .{@tagName(ret_ty.*)});
                        return TypeError.TypeMismatch;
                    }
                }

                // Collect all active variables across all scope frames up to the function root
                var cleanup_list = std.array_list.Managed([]const u8).init(self.allocator);
                var curr: ?*Scope = scope;
                while (curr) |s| {
                    for (s.symbols.values()) |*sym| {
                        if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                            if (ret.value) |val| {
                                if (self.functionExitBindingEscapes(scope, val, sym.name)) continue;
                            }
                            // issue013: skip borrow source that has been re-aliased.
                            if (self.issue013SkipApplies(scope, sym)) continue;
                            try cleanup_list.append(sym.name);
                        }
                    }
                    curr = s.parent;
                }
                if (cleanup_list.items.len > 0) {
                    try self.cleanups.put(stmt, cleanup_list);
                } else {
                    cleanup_list.deinit();
                }
            },
            .for_stmt => |*f| {
                const start_ty = try self.checkExpr(f.start, scope);
                const iter_ty = if (f.end) |end_expr| blk: {
                    const end_ty = try self.checkExpr(end_expr, scope);
                    if (!isNumericType(start_ty) or !isNumericType(end_ty)) {
                        self.setError("for range bounds must be numeric: start tag={s}, end tag={s}", .{ @tagName(start_ty.*), @tagName(end_ty.*) });
                        return TypeError.TypeMismatch;
                    }
                    break :blk start_ty;
                } else blk: {
                    if (arrayType(start_ty)) |arr| break :blk arr.elem;
                    break :blk self.protocolIterableElementType(start_ty) orelse {
                        self.setError("for iterable value must be array or implement Iterable: start tag={s}", .{@tagName(start_ty.*)});
                        return TypeError.TypeMismatch;
                    };
                };

                const loop_scope = try Scope.init(self.allocator, scope);
                try self.scope_pool.append(loop_scope);

                const i_ty = try self.allocator.create(ast.Type);
                i_ty.* = iter_ty.*;
                try self.defineSymbol(loop_scope, f.var_name, i_ty, true);

                var saved_states = try self.saveScopeStates(scope);
                defer saved_states.deinit();

                const prev_loop_scope = self.current_loop_scope;
                const prev_loop_body_terminates = self.current_loop_body_terminates;
                self.current_loop_scope = loop_scope;
                self.current_loop_body_terminates = blockTerminates(f.body);
                defer {
                    self.current_loop_scope = prev_loop_scope;
                    self.current_loop_body_terminates = prev_loop_body_terminates;
                }
                _ = try self.checkBlock(f.body, loop_scope, ret_ty, stmt, loop_scope);
                self.restoreUninitializedFromSaved(scope, &saved_states);
            },
            .while_stmt => |*w| {
                const cond_ty = try self.checkExpr(w.cond, scope);
                const loop_scope = try Scope.init(self.allocator, scope);
                try self.scope_pool.append(loop_scope);
                if (w.let_pattern) |pattern| {
                    try self.definePatternBindings(loop_scope, pattern, cond_ty, "while let", true);
                } else {
                    if (cond_ty.* != .primitive) {
                        self.setError("while condition must be bool/int unless using while let", .{});
                        return TypeError.TypeMismatch;
                    }
                    switch (cond_ty.primitive) {
                        .boolean, .integer => {},
                        else => return TypeError.TypeMismatch,
                    }
                }
                var saved_states = try self.saveScopeStates(scope);
                defer saved_states.deinit();

                const prev_loop_scope = self.current_loop_scope;
                const prev_loop_body_terminates = self.current_loop_body_terminates;
                self.current_loop_scope = loop_scope;
                self.current_loop_body_terminates = blockTerminates(w.body);
                defer {
                    self.current_loop_scope = prev_loop_scope;
                    self.current_loop_body_terminates = prev_loop_body_terminates;
                }
                _ = try self.checkBlock(w.body, loop_scope, ret_ty, stmt, loop_scope);
                self.restoreUninitializedFromSaved(scope, &saved_states);
            },
            .break_stmt, .continue_stmt => {
                const loop_scope = current_loop_scope orelse {
                    self.setError("break/continue used outside loop", .{});
                    return TypeError.CompileError;
                };

                var cleanup_list = std.array_list.Managed([]const u8).init(self.allocator);
                var curr: ?*Scope = scope;
                while (curr) |s| {
                    for (s.symbols.values()) |*sym| {
                        if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                            // issue013: skip borrowed source that was aliased.
                            if (self.issue013SkipApplies(scope, sym)) continue;
                            try cleanup_list.append(sym.name);
                        }
                    }
                    if (s == loop_scope) break;
                    curr = s.parent;
                }
                if (cleanup_list.items.len > 0) {
                    try self.cleanups.put(stmt, cleanup_list);
                } else {
                    cleanup_list.deinit();
                }
            },
            .release_stmt => |rel| {
                const sym = scope.lookup(rel.var_name) orelse return TypeError.UndefinedVariable;
                if (sym.state == .consumed) return TypeError.UseAfterMove;
                if (sym.state == .uninitialized) {
                    self.setError("UseBeforeInit: var `{s}` cannot be released before assignment", .{rel.var_name});
                    return TypeError.UseBeforeInit;
                }
                try self.consumeBinding(scope, rel.var_name, sym, "explicit release");
            },
            .expr_stmt => |expr| {
                const stmt_ty = try self.checkExpr(expr, scope);
                // A_min must-consume: a fallible Result produced by an
                // expression statement is discarded by the statement
                // itself, status word included. Legal consumption is a
                // match, a return, a binding that is itself consumed,
                // or an explicit `let _ =` discard.
                if (expr.* == .call_expr and stmt_ty.* == .user_defined and
                    std.mem.eql(u8, stmt_ty.user_defined.name, "Result") and
                    self.isFallibleProvenanceCall(expr.call_expr))
                {
                    self.setError("fallible result of `{s}` must be consumed: match it, return it, bind it, or discard it explicitly with `let _ =`; a bare statement discards the status word", .{expr.call_expr.func_name});
                    return TypeError.FallibleResultDiscarded;
                }
            },
            .select_stmt => |sel| {
                try self.checkSelectStmt(sel, scope, ret_ty, current_loop_scope);
            },
            .block_stmt => |blk| {
                const inner_scope = try Scope.init(self.allocator, scope);
                try self.scope_pool.append(inner_scope);
                _ = try self.checkBlock(blk.body, inner_scope, ret_ty, stmt, current_loop_scope);
            },
            .arena_stmt => |a| {
                // F2-A arena batch (C1): an arena block is a fresh
                // ownership domain for the duration of its body check.
                // Bindings defined inside are labelled with the domain
                // (defineSymbolWithState) and pass root admission;
                // escape analysis runs at the flow sites.
                try self.pushArenaFrame();
                defer self.popArenaFrame();
                const inner_scope = try Scope.init(self.allocator, scope);
                try self.scope_pool.append(inner_scope);
                _ = try self.checkBlock(a.body, inner_scope, ret_ty, stmt, current_loop_scope);
            },
            else => return TypeError.CompileError,
        }
    }

    inline fn checkExpr(self: *TypeChecker, expr: *ast.Node, scope: *Scope) TypeError!*ast.Type {
        return self.checkExprForReceiver(expr, scope, null);
    }

    // The result belongs only to the direct caller's current resolution
    // frame. Never look it up in expr_types: the same AST can be checked
    // in a new scope or after another argument has changed binding state.
    fn checkExprForReceiver(self: *TypeChecker, expr: *ast.Node, scope: *Scope, plain_window: ?*bool) TypeError!*ast.Type {
        if (@import("builtin").is_test) self.test_expr_visits += 1;
        if (plain_window) |out| out.* = false;
        const ty = self.checkExprImpl(expr, scope, plain_window) catch |err| {
            if (self.last_error.len == 0) {
                if (expr.* == .call_expr) {
                    const call = expr.call_expr;
                    self.setError("checkExpr failed at call {s}{s}{s} with {} args", .{ if (call.associated_target) |target| target else "", if (call.associated_target != null) "::" else "", call.func_name, call.args.len });
                } else {
                    self.setError("checkExpr failed at node tag {s}", .{@tagName(expr.*)});
                }
            }
            return err;
        };
        self.expr_types.put(expr, ty) catch return TypeError.OutOfMemory;
        // E_res: a completed call may have invalidated live views
        // (skipped inside a __slice_view production, whose inner
        // data/len calls borrow the owner they are materializing).
        if (expr.* == .call_expr and self.slice_production_depth == 0) {
            try self.noteCallInvalidation(expr.call_expr);
        }
        return ty;
    }

    fn blockTailExprType(self: *TypeChecker, block: []const *ast.Node) ?*ast.Type {
        if (block.len == 0) return null;
        const last = block[block.len - 1];
        if (last.* != .expr_stmt) return null;
        return self.expr_types.get(last.expr_stmt);
    }

    /// DEF-ADDSEG (checker site): result type of a binary node from
    /// its operand types -- the post-operand half of checkExprImpl's
    /// binary arm, extracted verbatim so checkBinaryChain can fold
    /// left-leaning chains iteratively. `bin` points at the node's
    /// payload in the AST, so the resolved_call_symbols key formed
    /// from it is the same node-payload address the arm's @ptrCast
    /// formed from its pattern capture.
    fn binaryExprResultType(
        self: *TypeChecker,
        bin: *const ast.BinaryExpr,
        l_ty: *ast.Type,
        r_ty: *ast.Type,
    ) TypeError!*ast.Type {
        const ty = try self.allocator.create(ast.Type);
        switch (bin.op) {
            .add, .sub, .mul, .div, .mod => {
                if (try self.overloadSymbol(bin.op, l_ty, r_ty)) |symbol| {
                    const call_symbol = try self.allocator.dupe(u8, symbol);
                    try self.resolved_call_symbols.put(@as(*const ast.Node, @ptrCast(bin)), call_symbol);
                    const ret = self.funcs.get(symbol) orelse return TypeError.UndefinedVariable;
                    ty.* = ret.ret_ty.*;
                    return ty;
                }
                if (self.structDeclForType(l_ty)) |left_struct| {
                    if (self.structDeclForType(r_ty)) |right_struct| {
                        if (!self.typesEqual(l_ty, r_ty)) return TypeError.TypeMismatch;
                        if ((bin.op == .add or bin.op == .sub) and structFieldsAllNumeric(left_struct) and left_struct == right_struct) {
                            ty.* = l_ty.*;
                            return ty;
                        }
                    } else if (bin.op == .mul and isNumericType(r_ty) and structFieldsAllNumeric(left_struct)) {
                        ty.* = l_ty.*;
                        return ty;
                    }
                } else if (self.structDeclForType(r_ty)) |right_struct| {
                    if (bin.op == .sub and literalZero(bin.left) and structFieldsAllNumeric(right_struct)) {
                        ty.* = r_ty.*;
                        return ty;
                    }
                    if (bin.op == .mul and isNumericType(l_ty) and structFieldsAllNumeric(right_struct)) {
                        ty.* = r_ty.*;
                        return ty;
                    }
                }
                if (bin.op == .sub and literalZero(bin.left) and isNumericType(r_ty)) {
                    ty.* = r_ty.*;
                    return ty;
                }
                if (!self.typesEqual(l_ty, r_ty)) {
                    self.setError("binary expression type mismatch: op={s}, left tag={s}, right tag={s}", .{ @tagName(bin.op), @tagName(l_ty.*), @tagName(r_ty.*) });
                    return TypeError.TypeMismatch;
                }
                if (l_ty.* == .infer) {
                    ty.* = l_ty.*;
                    return ty;
                }
                if (!isNumericType(l_ty)) {
                    self.setError("binary expression requires numeric operands: op={s}, operand tag={s}", .{ @tagName(bin.op), @tagName(l_ty.*) });
                    return TypeError.TypeMismatch;
                }
                ty.* = l_ty.*;
            },
            .bit_and, .bit_or, .bit_xor => {
                if (!self.typesEqual(l_ty, r_ty)) return TypeError.TypeMismatch;
                if (l_ty.* == .infer) {
                    ty.* = l_ty.*;
                    return ty;
                }
                if (!isAnyIntegerType(l_ty)) return TypeError.TypeMismatch;
                ty.* = l_ty.*;
            },
            .shl, .shr => {
                if (l_ty.* == .infer) {
                    if (!isAnyIntegerType(r_ty) and r_ty.* != .infer) return TypeError.TypeMismatch;
                    ty.* = l_ty.*;
                    return ty;
                }
                if (!isAnyIntegerType(l_ty)) return TypeError.TypeMismatch;
                if (r_ty.* != .infer and !isAnyIntegerType(r_ty)) return TypeError.TypeMismatch;
                ty.* = l_ty.*;
            },
            .spaceship => {
                if (try self.overloadSymbol(bin.op, l_ty, r_ty)) |symbol| {
                    const call_symbol = try self.allocator.dupe(u8, symbol);
                    try self.resolved_call_symbols.put(@as(*const ast.Node, @ptrCast(bin)), call_symbol);
                    const ret = self.funcs.get(symbol) orelse return TypeError.UndefinedVariable;
                    ty.* = ret.ret_ty.*;
                    return ty;
                }
                if (self.structDeclForType(l_ty)) |left_struct| {
                    if (self.structDeclForType(r_ty)) |right_struct| {
                        if (!self.typesEqual(l_ty, r_ty) or left_struct != right_struct) return TypeError.TypeMismatch;
                        if (!self.typeIsOrd(l_ty)) return TypeError.TypeMismatch;
                        return try self.makeOrderingType();
                    }
                }
                if (!self.typesEqual(l_ty, r_ty)) return TypeError.TypeMismatch;
                if (!isNumericType(l_ty)) return TypeError.TypeMismatch;
                return try self.makeOrderingType();
            },
            .eq, .ne, .lt, .le, .gt, .ge => {
                // Pointer-like operands compare by identity, never by
                // pointee value. structDeclForType unwraps pointers, so
                // without this fast path `*S == *S` (and the FFI staple
                // `handle == ptr::null::<S>()`) is misrouted into the
                // struct-value comparison below and rejected, because
                // typeIsEq of a pointer type is always false. Only
                // eq/ne are identity comparisons; relational ops keep
                // the existing dispatch.
                if ((bin.op == .eq or bin.op == .ne) and (l_ty.* == .pointer or l_ty.* == .borrow) and (r_ty.* == .pointer or r_ty.* == .borrow)) {
                    if (!self.typesEqual(l_ty, r_ty)) return TypeError.TypeMismatch;
                    ty.* = .{ .primitive = .boolean };
                    return ty;
                }
                if (self.structDeclForType(l_ty)) |left_struct| {
                    if (self.structDeclForType(r_ty)) |right_struct| {
                        if (!self.typesEqual(l_ty, r_ty) or left_struct != right_struct) return TypeError.TypeMismatch;
                        const supported = switch (bin.op) {
                            .eq, .ne => self.typeIsEq(l_ty),
                            .lt, .le, .gt, .ge => self.typeIsOrd(l_ty),
                            else => false,
                        };
                        if (!supported) return TypeError.TypeMismatch;
                        ty.* = .{ .primitive = .boolean };
                        return ty;
                    }
                }
                if (!self.typesEqual(l_ty, r_ty)) return TypeError.TypeMismatch;
                // D5 (dag): an unsigned value compared against the
                // literal 0 with an operator whose result is constant
                // is rejected here instead of silently compiling to a
                // loop that can never exit (u64 `i >= 0` is always
                // true, `i < 0` is always false). The constant cases
                // are `u >= 0`, `u < 0`, `0 <= u` and `0 > u`; the
                // other operators against 0 (`==`, `!=`, `<=`, `>`)
                // still carry information and stay legal.
                const unsigned_ty: ?*const ast.Type = if (lowering_rules.isUnsignedIntegerType(l_ty) and literalZero(bin.right))
                    l_ty
                else if (literalZero(bin.left) and lowering_rules.isUnsignedIntegerType(r_ty))
                    r_ty
                else
                    null;
                if (unsigned_ty) |uty| {
                    const always_true = switch (bin.op) {
                        .ge => literalZero(bin.right),
                        .le => literalZero(bin.left),
                        else => false,
                    };
                    const always_false = switch (bin.op) {
                        .lt => literalZero(bin.right),
                        .gt => literalZero(bin.left),
                        else => false,
                    };
                    if (always_true or always_false) {
                        self.setErrorLoc(bin.op_loc, "UnsignedZeroComparison: comparison of unsigned `{s}` against literal 0 with `{s}` is always {s}; an unsigned value can never be negative, rewrite the counter as a signed integer (for example `let i = len(x) as i64`) or drop the comparison", .{ typeDesc(uty), @tagName(bin.op), if (always_true) "true" else "false" });
                        return TypeError.UnsignedZeroComparison;
                    }
                }
                ty.* = .{ .primitive = .boolean };
            },
            .logical_and, .logical_or => {
                if (!self.typesEqual(l_ty, r_ty)) return TypeError.TypeMismatch;
                if (l_ty.* == .infer) {
                    ty.* = .{ .primitive = .boolean };
                    return ty;
                }
                if (!isPrimitiveType(l_ty, .boolean)) return TypeError.TypeMismatch;
                ty.* = .{ .primitive = .boolean };
            },
        }
        return ty;
    }

    /// DEF-ADDSEG (checker site): checkExprImpl's binary arm used
    /// to recurse into bin.left, so a left-leaning chain of N
    /// operators recursed N checkExpr frames deep and overflowed
    /// the compiler stack (the type checker survived the 1000-term
    /// chain that killed SA codegen, but the same shape aborts at
    /// ~2000 terms). The chain is now folded iteratively: descend
    /// the left spine, check the deepest left operand, then for
    /// each spine node check its right operand and fold the result
    /// type upward, recording each node's type in expr_types
    /// exactly as its checkExpr wrapper would have.
    fn checkBinaryChain(
        self: *TypeChecker,
        root_bin: *const ast.BinaryExpr,
        root_expr: *ast.Node,
        scope: *Scope,
    ) TypeError!*ast.Type {
        const SpineNode = struct {
            bin: *const ast.BinaryExpr,
            expr: *ast.Node,
        };
        var spine = std.array_list.Managed(SpineNode).init(self.allocator);
        defer spine.deinit();
        spine.append(.{ .bin = root_bin, .expr = root_expr }) catch return TypeError.OutOfMemory;
        var cur = root_bin.left;
        while (cur.* == .binary_expr) {
            spine.append(.{ .bin = &cur.binary_expr, .expr = cur }) catch return TypeError.OutOfMemory;
            cur = cur.binary_expr.left;
        }
        var l_ty = try self.checkExpr(cur, scope);
        var i = spine.items.len;
        while (i > 0) {
            i -= 1;
            const node = spine.items[i];
            const r_ty = try self.checkExpr(node.bin.right, scope);
            const ty = self.binaryExprResultType(node.bin, l_ty, r_ty) catch |err| {
                if (self.last_error.len == 0) {
                    self.setError("checkExpr failed at node tag {s}", .{@tagName(node.expr.*)});
                }
                return err;
            };
            self.expr_types.put(node.expr, ty) catch return TypeError.OutOfMemory;
            l_ty = ty;
        }
        return l_ty;
    }

    fn canStartTextWindow(self: *TypeChecker, call: ast.CallExpr, receiver: *ast.Type) bool {
        if (!self.check_text_outputs or self.text_probing_overload or self.checking_place_base != 0 or
            self.view_origin_of.count() != 0 or self.text_capture != null) return false;
        if (!lowering_rules.isIterCall(call) or call.args.len != 1 or call.args[0].* != .identifier) return false;
        const elem = switch (receiver.*) {
            .array => |arr| arr.elem,
            .user_defined => vecElementType(receiver) orelse return false,
            else => return false,
        };
        return isAnyIntegerType(elem);
    }

    fn checkExprImpl(self: *TypeChecker, expr: *ast.Node, scope: *Scope, plain_window: ?*bool) TypeError!*ast.Type {
        switch (expr.*) {
            .literal => |lit| {
                const ty = try self.allocator.create(ast.Type);
                switch (lit) {
                    .int_val => ty.* = .{ .primitive = .i64 },
                    .float_val => ty.* = .{ .primitive = .f64 },
                    .bool_val => ty.* = .{ .primitive = .boolean },
                    .string_val => {
                        // In Sla, string literal evaluates to ptr (pointing to char array)
                        ty.* = .{ .primitive = .raw_ptr };
                    },
                }
                return ty;
            },
            .identifier => |name| {
                if (lowering_rules.isOptionNoneName(name)) {
                    return try self.makeOptionType(try self.makeInferType());
                }
                if (isOrderingName(name)) {
                    return try self.makeOrderingType();
                }
                if (scope.lookup(name)) |sym| {
                    // SEG93: a partially moved owner may not be used as
                    // a whole value; disjoint field reads are exempt
                    // because their base is checked with
                    // `checking_place_base` raised.
                    if (self.checking_place_base == 0 and sym.state == .active) {
                        if (self.fieldPlaceConsumed(scope, .{ .root = name, .segs = &.{} })) {
                            self.setError("UseAfterMove: owner `{s}` has a field that was already moved by value; the whole owner cannot be used after a partial move", .{name});
                            return TypeError.UseAfterMove;
                        }
                    }
                    if (sym.state == .consumed) {
                        if (sym.consumed_by_literal) |literal_ctx| {
                            // DEF-deep-copy: language-level diagnostic for
                            // a deep value moved into a struct literal
                            // field by an earlier plain field fill.
                            self.setError("UseAfterMove: variable `{s}` was already moved into {s}; a struct literal takes ownership of a deep field value, so the binding cannot be used again - fill the field with an explicit copy (for example `{s}.clone()`) if the value is still needed", .{ name, literal_ctx, name });
                            return TypeError.UseAfterMove;
                        }
                        if (sym.consumed_by_call) |first_call| {
                            // REG-BR-6: language-level diagnostic for a value
                            // moved by an earlier by-value call argument.
                            if (isStringType(sym.ty)) {
                                self.setError("UseAfterMove: variable `{s}` was already moved by the call to `{s}`; a by-value argument transfers ownership, so it cannot be used again - pass an explicit copy to the earlier call if the value is still needed (for example `format(\"{{}}\", {s})`)", .{ name, first_call, name });
                            } else {
                                self.setError("UseAfterMove: variable `{s}` was already moved by the call to `{s}`; a by-value argument transfers ownership, so it cannot be used again - pass an explicit copy to the earlier call if the value is still needed", .{ name, first_call });
                            }
                            return TypeError.UseAfterMove;
                        }
                        self.setError("UseAfterMove: identifier `{s}` was already consumed", .{name});
                        return TypeError.UseAfterMove;
                    }
                    if (sym.state == .uninitialized) {
                        self.setError("UseBeforeInit: var `{s}` is read before assignment", .{name});
                        return TypeError.UseBeforeInit;
                    }
                    // E_res: reads of a view whose origin was
                    // invalidated by an intervening move, free, or
                    // may-invalidate call are rejected; so is capturing
                    // a view inside a closure (v1 non-escaping rule).
                    if (self.view_origin_of.get(name)) |view_origin| {
                        if (self.invalidated_origins.contains(view_origin)) {
                            self.setError("BorrowUseAfterInvalidation: view `{s}` borrows from `{s}`, which was moved, freed, or passed to a call that may invalidate it; the view may not be used after that point", .{ name, view_origin });
                            return TypeError.BorrowUseAfterInvalidation;
                        }
                        if (self.closure_depth > (self.view_def_depth.get(name) orelse 0)) {
                            self.setError("BorrowEscape: view `{s}` may not be captured by a closure (v1 borrows are non-escaping)", .{name});
                            return TypeError.BorrowEscape;
                        }
                    }
                    return sym.ty;
                }
                if (self.funcs.get(name)) |func| {
                    const params = try self.fnPtrParamTypes(func);
                    return try self.makeFnPtrTypeVariadic(func.abi, params, func.ret_ty, func.is_variadic);
                }
                if (self.func_overload_sets.get(name)) |set| {
                    // A bare reference carries no expected signature, so it
                    // cannot choose a member. Name the candidates and the
                    // member-symbol remedy instead of guessing.
                    var cands = std.array_list.Managed(OverloadCandidate).init(self.allocator);
                    defer cands.deinit();
                    for (set.items) |func| {
                        cands.append(.{ .member_key = func.name, .kind = .func_decl, .func = func }) catch return TypeError.OutOfMemory;
                    }
                    const cand_desc = try self.renderCandidateList(name, cands.items);
                    defer self.allocator.free(cand_desc);
                    const first_key = if (set.items.len > 0) set.items[0].name else name;
                    self.setError("AmbiguousCall: `{s}` is an overload set and a bare function reference cannot choose a member; candidates: {s}; call it with arguments, or reference one member by its member symbol (e.g. `{s}`)", .{ name, cand_desc, first_key });
                    return TypeError.AmbiguousCall;
                }
                self.setError("UndefinedVariable: identifier `{s}` is not defined in this scope", .{name});
                return TypeError.UndefinedVariable;
            },
            .generic_func_ref => |gfr| {
                // FB-012: this arm is unreachable in the normal pipeline
                // (the monomorphizer materializes generic instances before
                // checking). If a reference leaks through, say so loudly
                // and name the function instead of returning a bare
                // CompileError with no diagnostic.
                self.setError("CompileError: generic function reference `{s}` reached the type checker uninstantiated; generic instances must be materialized by the monomorphizer before checking", .{gfr.func_name});
                return TypeError.CompileError;
            },
            .binary_expr => |bin| {
                return try self.checkBinaryChain(&bin, expr, scope);
            },
            .borrow_expr => |borrow| {
                const inner_ty = try self.checkExpr(borrow.expr, scope);
                // For borrow, variable must be Active
                if (borrow.expr.* == .identifier) {
                    const sym = scope.lookup(borrow.expr.identifier) orelse return TypeError.UndefinedVariable;
                    if (sym.state == .consumed) return TypeError.UseAfterMove;
                }
                // View-types stage 1: a new borrow of a place that
                // overlaps a live field borrow is rejected here, at the
                // single point every borrow expression flows through.
                if (self.placeOfExpr(borrow.expr)) |place| {
                    if (self.liveFieldBorrowConflict(scope, place)) |conflict| {
                        self.setError("BorrowConflict: cannot borrow `{s}` while `{s}` is still borrowed by `{s}`; disjoint field borrows are allowed, overlapping field borrows are not", .{ self.fieldPlaceDesc(place), self.fieldPlaceDesc(conflict.place), conflict.borrower });
                        return TypeError.InvalidBorrow;
                    }
                }
                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .borrow = inner_ty };
                return ty;
            },
            .move_expr => |move| {
                const inner_ty = try self.checkExpr(move.expr, scope);
                if (move.expr.* == .identifier) {
                    const sym = scope.lookup(move.expr.identifier) orelse return TypeError.UndefinedVariable;
                    if (sym.state == .consumed) return TypeError.UseAfterMove;
                    try self.consumeBinding(scope, move.expr.identifier, sym, "explicit move");
                }
                // View-types stage 1: moving a place (or its root) while
                // a field of it is borrowed is rejected.
                if (self.placeOfExpr(move.expr)) |place| {
                    if (self.liveFieldBorrowConflict(scope, place)) |conflict| {
                        self.setError("BorrowConflict: cannot move `{s}` while `{s}` is still borrowed by `{s}`", .{ self.fieldPlaceDesc(place), self.fieldPlaceDesc(conflict.place), conflict.borrower });
                        return TypeError.InvalidBorrow;
                    }
                }
                return inner_ty;
            },
            .deref_expr => |deref| {
                const inner_ty = try self.checkExpr(deref.expr, scope);
                if (inner_ty.* == .infer) return try self.makeInferType();
                if (rcInnerType(inner_ty)) |rc_inner| return rc_inner;
                if (arcInnerType(inner_ty)) |arc_inner| return arc_inner;
                if (boxInnerType(inner_ty)) |box_inner| return box_inner;
                if (mutexGuardInnerType(inner_ty)) |guard_inner| return guard_inner;
                if (rwLockReadGuardInnerType(inner_ty)) |guard_inner| return guard_inner;
                if (rwLockWriteGuardInnerType(inner_ty)) |guard_inner| return guard_inner;
                return @constCast(lowering_rules.pointerOrBorrowPointee(inner_ty) orelse return TypeError.DereferenceNonPointer);
            },
            .cast_expr => |cast| {
                // E_res: casting a view (above all to a raw pointer)
                // escapes it.
                if (self.isViewExpr(cast.expr)) {
                    self.setError("BorrowEscape: a borrow view may not be cast (v1 borrows are non-escaping and may not be converted to a raw pointer)", .{});
                    return TypeError.BorrowEscape;
                }
                const src_ty = try self.checkExpr(cast.expr, scope);
                if (isPointerCarrierCastType(src_ty) and isPointerCarrierCastType(cast.ty)) {
                    return cast.ty;
                }
                // ZOZI-2: address reinterpretation between a pointer
                // carrier and an integer. Both hold the same machine
                // word in an SA register; C FFI surfaces convert between
                // them constantly (callback slots in C structs, handle
                // tables). Floats stay excluded: a pointer is not a
                // float bit pattern, and fabricating one is a different
                // operation (bitcast of a value, not an address).
                if (isPointerCarrierCastType(src_ty) and lowering_rules.isAnyIntegerType(cast.ty)) {
                    return cast.ty;
                }
                if (lowering_rules.isAnyIntegerType(src_ty) and isPointerCarrierCastType(cast.ty)) {
                    return cast.ty;
                }
                // Fn values may be cast to a raw pointer or a pointer-sized
                // integer: the cast materializes the callable machine
                // address from vtable slot 0 (see the fn-pointer-to-extern
                // materialization in lowering_rules). Typed pointer targets
                // are the same materialization (ZOZI-2). The reverse
                // direction (integer/pointer -> fn) stays rejected: fn
                // values cannot be fabricated.
                if (src_ty.* == .fn_ptr and ((cast.ty.* == .primitive and
                    (cast.ty.primitive == .raw_ptr or cast.ty.primitive == .u64 or cast.ty.primitive == .usize)) or
                    cast.ty.* == .pointer or cast.ty.* == .borrow))
                {
                    return cast.ty;
                }
                if (src_ty.* == .infer) return cast.ty;
                if (!isNumericType(src_ty) or !isNumericType(cast.ty)) {
                    self.setError("unsupported cast: only numeric primitive casts are currently allowed", .{});
                    return TypeError.TypeMismatch;
                }
                return cast.ty;
            },
            .field_expr => |field| {
                // SEG93: a field that was moved by value is Consumed.
                // Reading it (including via a call such as `len(h.data)`)
                // must be rejected, but a disjoint sibling field stays
                // usable. The place is computed without type-checking
                // the base here, so a moved sub-field is caught too.
                if (self.checking_place_base == 0) {
                    if (self.placeOfExpr(expr)) |place| {
                        if (self.fieldPlaceConsumed(scope, place)) {
                            self.setError("UseAfterMove: field `{s}` was already moved by value and cannot be read again", .{self.fieldPlaceDesc(place)});
                            return TypeError.UseAfterMove;
                        }
                    }
                }
                if (std.mem.eql(u8, field.field_name, "len")) {
                    const recv_ty = try self.checkFieldBase(field.expr, scope);
                    if (isStringLikeType(recv_ty)) {
                        const ty = try self.allocator.create(ast.Type);
                        ty.* = .{ .primitive = .u64 };
                        return ty;
                    }
                }
                if (field.expr.* == .literal and field.expr.literal == .string_val and std.mem.eql(u8, field.field_name, "len")) {
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .primitive = .u64 };
                    return ty;
                }
                const struct_ty = try self.checkFieldBase(field.expr, scope);
                const curr_ty = @constCast(lowering_rules.peelBorrowPointerType(struct_ty));
                switch (curr_ty.*) {
                    .user_defined => |ud| {
                        const decl = self.structDeclForType(curr_ty) orelse {
                            self.setError("field access target `{s}` is not a known struct", .{ud.name});
                            return TypeError.NotAStruct;
                        };
                        if (decl.is_opaque) {
                            self.setError("opaque type field access is not allowed: {s}", .{ud.name});
                            return TypeError.FieldNotFound;
                        }
                        if (decl.is_union and self.unsafe_depth == 0) {
                            self.setError("union field access requires unsafe", .{});
                            return TypeError.CompileError;
                        }
                        for (decl.fields) |f| {
                            if (std.mem.eql(u8, f.name, field.field_name)) {
                                return f.ty;
                            }
                        }
                        self.setError("FieldNotFound: `{s}` has no field `{s}`", .{ ud.name, field.field_name });
                        return TypeError.FieldNotFound;
                    },
                    .tuple => |tuple| {
                        const index = std.fmt.parseInt(usize, field.field_name, 10) catch {
                            self.setError("FieldNotFound: tuple field `{s}` is not a numeric index", .{field.field_name});
                            return TypeError.FieldNotFound;
                        };
                        if (index >= tuple.elems.len) {
                            self.setError("FieldNotFound: tuple index `{s}` out of range {}", .{ field.field_name, tuple.elems.len });
                            return TypeError.FieldNotFound;
                        }
                        return tuple.elems[index];
                    },
                    .infer => return try self.makeInferType(),
                    else => {
                        self.setError("field access `{s}` requires struct/tuple target, got tag={s}", .{ field.field_name, @tagName(curr_ty.*) });
                        return TypeError.NotAStruct;
                    },
                }
            },
            .struct_literal => |lit| {
                if (lit.ty.* != .user_defined) return TypeError.NotAStruct;
                const ud = lit.ty.user_defined;
                const decl = self.structDeclForType(lit.ty) orelse {
                    // B_expr_only: the parser now accepts `Name { ... }`
                    // for any name in expression position, so an entirely
                    // unknown name must be named here instead of failing
                    // silently; a declared non-struct keeps the old path.
                    if (!self.structs.contains(ud.name) and !self.type_aliases.contains(ud.name) and !self.enums.contains(ud.name)) {
                        self.setError("NotAStruct: unknown struct `{s}`", .{ud.name});
                    }
                    return TypeError.NotAStruct;
                };
                if (decl.is_opaque) {
                    self.setError("cannot construct opaque type {s}", .{ud.name});
                    return TypeError.NotAStruct;
                }

                if (lit.update_expr) |update_expr| {
                    const update_ty = try self.checkExpr(update_expr, scope);
                    if (update_ty.* != .user_defined or !std.mem.eql(u8, update_ty.user_defined.name, ud.name)) {
                        self.setError("struct update expression type mismatch", .{});
                        return TypeError.TypeMismatch;
                    }
                }

                var seen = std.StringHashMap(void).init(self.allocator);
                defer seen.deinit();

                for (lit.fields) |literal_field| {
                    if (seen.contains(literal_field.name)) {
                        self.setError("Duplicate field in struct literal: {s}.{s}", .{ ud.name, literal_field.name });
                        return TypeError.CompileError;
                    }
                    try seen.put(literal_field.name, {});

                    var expected_ty: ?*ast.Type = null;
                    for (decl.fields) |decl_field| {
                        if (std.mem.eql(u8, decl_field.name, literal_field.name)) {
                            expected_ty = decl_field.ty;
                            break;
                        }
                    }

                    const field_ty = expected_ty orelse {
                        self.setError("Field not found in struct literal: {s}.{s}", .{ ud.name, literal_field.name });
                        return TypeError.FieldNotFound;
                    };
                    const value_ty = try self.checkExpr(literal_field.value, scope);
                    // E_res: a view stored into a struct field escapes.
                    if (self.isViewExpr(literal_field.value)) {
                        self.setError("BorrowEscape: a borrow view may not be stored into struct field `{s}.{s}` (v1 borrows are non-escaping)", .{ ud.name, literal_field.name });
                        return TypeError.BorrowEscape;
                    }
                    if (!self.typesEqual(field_ty, value_ty)) {
                        self.setError("TypeMismatch in struct literal field {s}.{s}: expected {s}, actual {s}", .{ ud.name, literal_field.name, typeDesc(field_ty), typeDesc(value_ty) });
                        return TypeError.TypeMismatch;
                    }
                    // F2+F10 (X_checker_unified): unify the value's
                    // inferred element type with the field's declared
                    // element type (see unifyStructFieldExpectedElemType).
                    try self.unifyStructFieldExpectedElemType(field_ty, value_ty, literal_field.value, scope);
                    // DEF-deep-copy: filling a deep (handle-owning) field
                    // from a plain binding transfers ownership into the
                    // literal on both backends (the SA-text emitter stores
                    // a move; the SAB emitter marks the binding consumed
                    // and traps UseAfterMove 1009 on a later use). The
                    // checker previously left the binding live, so the
                    // text backend silently aliased the source value.
                    // Consume the binding here so a later use is rejected
                    // at check time, identically on both backends; the
                    // explicit spellings are `^x` (move) and `x.clone()`.
                    if (literal_field.value.* == .identifier and self.literalFieldOwnsHandles(field_ty, 0)) {
                        if (scope.lookup(literal_field.value.identifier)) |sym| {
                            if (sym.state == .active and !sym.is_const and sym.borrow_source == null) {
                                const literal_ctx = std.fmt.allocPrint(self.allocator, "struct literal field `{s}.{s}` of type `{s}`", .{ ud.name, literal_field.name, typeDesc(field_ty) }) catch return TypeError.OutOfMemory;
                                try self.consumeBinding(scope, literal_field.value.identifier, sym, "struct literal field fill");
                                sym.consumed_by_literal = literal_ctx;
                                self.literal_consumed_values.put(literal_field.value, {}) catch return TypeError.OutOfMemory;
                            } else if (self.check_text_outputs and sym.is_const and sym.state == .active and sym.borrow_source == null) {
                                // A local const can own a handle. Only attach
                                // the field-store proof for an actual move.
                                try self.consumeTextAggregateSource(scope, literal_field.value, value_ty, "struct literal field fill");
                                if (sym.state == .consumed) {
                                    sym.consumed_by_call = null;
                                    sym.consumed_by_literal = std.fmt.allocPrint(self.allocator, "struct literal field `{s}.{s}` of type `{s}`", .{ ud.name, literal_field.name, typeDesc(field_ty) }) catch return TypeError.OutOfMemory;
                                    self.literal_consumed_values.put(literal_field.value, {}) catch return TypeError.OutOfMemory;
                                }
                            }
                        }
                    }
                    // SEG1 (cxxxvii): a field / nested field / tuple or
                    // array sub-position filled into this literal is a
                    // by-value move as well. Whole-root identifier fills
                    // were already consumed above; feed the place tracker
                    // for every sub-position so a later read is rejected.
                    const fill_ctx = std.fmt.allocPrint(self.allocator, "struct literal field `{s}.{s}`", .{ ud.name, literal_field.name }) catch return TypeError.OutOfMemory;
                    try self.consumeAggregatePlace(scope, literal_field.value, value_ty, fill_ctx);
                }

                if (decl.is_union) {
                    if (seen.count() != 1) {
                        self.setError("Union literal must initialize exactly one field: {s}", .{ud.name});
                        return TypeError.CompileError;
                    }
                } else if (lit.update_expr == null and seen.count() != decl.fields.len) {
                    self.setError("Missing field in struct literal: {s}", .{ud.name});
                    return TypeError.FieldNotFound;
                }

                return lit.ty;
            },
            .enum_literal => |lit| {
                // SA-text parity: Option is synthetic (no declared enum), but
                // Option::None is a valid unit constructor. Accept exactly this
                // shape; sab_codegen emits OPTION_NEW_NONE for it directly.
                if (std.mem.eql(u8, lit.enum_name, "Option") and std.mem.eql(u8, lit.variant_name, "None") and lit.fields.len == 0) {
                    return try self.makeOptionType(try self.makeInferType());
                }
                const decl = self.enums.get(lit.enum_name) orelse return TypeError.NotAStruct;
                const variant = findEnumVariant(decl, lit.variant_name) orelse return TypeError.FieldNotFound;

                var seen = std.StringHashMap(void).init(self.allocator);
                defer seen.deinit();

                for (lit.fields) |literal_field| {
                    if (seen.contains(literal_field.name)) return TypeError.CompileError;
                    try seen.put(literal_field.name, {});

                    var expected_ty: ?*ast.Type = null;
                    for (variant.fields) |field| {
                        if (std.mem.eql(u8, field.name, literal_field.name)) {
                            expected_ty = field.ty;
                            break;
                        }
                    }
                    const field_ty = expected_ty orelse return TypeError.FieldNotFound;
                    const value_ty = try self.checkExpr(literal_field.value, scope);
                    if (!self.typesEqual(field_ty, value_ty)) return TypeError.TypeMismatch;
                    try self.consumeTextAggregateSource(scope, literal_field.value, value_ty, lit.variant_name);
                }
                if (seen.count() != variant.fields.len) return TypeError.FieldNotFound;

                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .user_defined = .{ .name = lit.enum_name, .generics = &.{} } };
                return ty;
            },
            .tuple_literal => |lit| {
                if (lit.elements.len == 0) {
                    self.setError("Cannot infer empty tuple literal type", .{});
                    return TypeError.TypeMismatch;
                }

                var elems = std.array_list.Managed(*ast.Type).init(self.allocator);
                for (lit.elements) |elem| {
                    const elem_ty = try self.checkExpr(elem, scope);
                    // An owning bare source transfers at the tuple store,
                    // too. Keep the existing projected-place rule and avoid
                    // charging an explicitly moved binding a second time.
                    if (self.check_text_outputs and elem.* == .identifier) {
                        try self.consumeTextAggregateSource(scope, elem, elem_ty, "tuple constructor");
                    } else {
                        try self.consumeAggregatePlace(scope, elem, elem_ty, "tuple literal element");
                    }
                    try elems.append(elem_ty);
                }

                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .tuple = .{ .elems = try elems.toOwnedSlice() } };
                return ty;
            },
            .array_literal => |lit| {
                if (lit.elements.len == 0) {
                    self.setError("Cannot infer empty array literal type", .{});
                    return TypeError.TypeMismatch;
                }

                const elem_ty = try self.checkExpr(lit.elements[0], scope);
                // SEG1 (cxxxvii): array literal elements take ownership of
                // owned sub-positions (m34, m41, m47, m49).
                try self.consumeAggregatePlace(scope, lit.elements[0], elem_ty, "array literal element");
                // E_res: a view stored into an array element escapes.
                if (self.isViewExpr(lit.elements[0])) {
                    self.setError("BorrowEscape: a borrow view may not be stored into an array element (v1 borrows are non-escaping)", .{});
                    return TypeError.BorrowEscape;
                }
                for (lit.elements[1..]) |elem| {
                    const curr_ty = try self.checkExpr(elem, scope);
                    try self.consumeAggregatePlace(scope, elem, curr_ty, "array literal element");
                    if (self.isViewExpr(elem)) {
                        self.setError("BorrowEscape: a borrow view may not be stored into an array element (v1 borrows are non-escaping)", .{});
                        return TypeError.BorrowEscape;
                    }
                    if (!self.typesEqual(elem_ty, curr_ty)) {
                        self.setError("TypeMismatch in array literal: element tag={s}, actual tag={s}", .{ @tagName(elem_ty.*), @tagName(curr_ty.*) });
                        return TypeError.TypeMismatch;
                    }
                }

                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .array = .{ .elem = elem_ty, .len = lit.elements.len } };
                return ty;
            },
            .repeat_array_literal => |lit| {
                const elem_ty = try self.checkExpr(lit.value, scope);
                // E_res: a view stored into an array element escapes.
                if (self.isViewExpr(lit.value)) {
                    self.setError("BorrowEscape: a borrow view may not be stored into an array element (v1 borrows are non-escaping)", .{});
                    return TypeError.BorrowEscape;
                }
                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .array = .{ .elem = elem_ty, .len = lit.len } };
                return ty;
            },
            .index_expr => |idx| {
                // 50156 A2: the index target is a place base, like a
                // field base: suppress the whole-owner guard while
                // checking it so a disjoint index (`(v[0], v[1])`)
                // is not rejected for an earlier sibling take; the
                // index place guard below still rejects a consumed
                // index place itself (e03 vs e04).
                const target_ty = try self.checkFieldBase(idx.target, scope);
                // SEG1 (cxxxvii): a moved sub-position may not be read
                // through an index either (`let x = arr[0]` followed by
                // `arr[0][0]`). Run this after checking the base so a
                // moved field is reported with its own path (`h.v`, not
                // `h.v.0`) by the field_expr guard.
                if (self.checking_place_base == 0) {
                    if (self.placeOfExpr(expr)) |place| {
                        if (self.fieldPlaceConsumed(scope, place)) {
                            self.setError("UseAfterMove: field `{s}` was already moved by value and cannot be read again", .{self.fieldPlaceDesc(place)});
                            return TypeError.UseAfterMove;
                        }
                    }
                }
                const raw_index_ty = try self.checkExpr(idx.index, scope);

                if (target_ty.* == .infer) return try self.makeInferType();

                // DEF-VECNEW-EMPTY-REOPEN (Muse DM 31363): a read of
                // a named Vec<infer> that was borrowed into a &Vec<T>
                // slot while still .infer, and is STILL .infer at
                // this read, uses the default stride while the callee
                // wrote at the concrete stride — silent misread
                // (vals2_b). Reject loudly. If the binding was
                // concretized between the borrow and this read
                // (annotation, push/append with a literal, or any
                // form the checker already recognizes), the element
                // type is concrete here and the read passes (tar).
                if (vecElementType(target_ty)) |elem_ty| {
                    if (elem_ty.* == .infer) {
                        if (rootIdentifier(idx.target)) |name| {
                            if (scope.lookup(name)) |sym| {
                                if (sym.borrowed_as_infer_vec) {
                                    self.setError("read of Vec<infer> '{s}' borrowed into a concrete &Vec<T> slot while still unconcretized; concretize it before reading (annotate, or push/append a typed literal)", .{name});
                                    return TypeError.TypeMismatch;
                                }
                            }
                        }
                    }
                }

                if (hashMapTypes(target_ty)) |hm| {
                    const index_ty = try self.refineStringLiteralArg(idx.index, raw_index_ty, hm.key);
                    if (!self.typesEqual(hm.key, index_ty)) return TypeError.TypeMismatch;
                    return hm.value;
                }

                const index_ty = raw_index_ty;
                if (btreeMapTypes(target_ty)) |bm| {
                    if (!self.typesEqual(bm.key, index_ty)) return TypeError.TypeMismatch;
                    return bm.value;
                }

                if (!isNumericType(index_ty)) return TypeError.TypeMismatch;

                if (vecElementType(target_ty)) |elem_ty| return elem_ty;
                if (lowering_rules.growVecElementType(target_ty)) |elem_ty| return elem_ty;
                if (vecDequeElementType(target_ty)) |elem_ty| return elem_ty;
                if (sliceElementType(target_ty)) |elem_ty| return elem_ty;

                const arr = arrayType(target_ty) orelse return TypeError.TypeMismatch;
                return arr.elem;
            },
            .slice_expr => |slc| {
                const target_ty = try self.checkExpr(slc.target, scope);
                const start_ty = try self.checkExpr(slc.start, scope);
                const end_ty = try self.checkExpr(slc.end, scope);
                if (!isNumericType(start_ty) or !isNumericType(end_ty)) return TypeError.TypeMismatch;

                const arr = arrayType(target_ty) orelse return TypeError.TypeMismatch;
                if (slc.start.* != .literal or slc.start.literal != .int_val or slc.end.* != .literal or slc.end.literal != .int_val) {
                    self.setError("slice ranges currently require integer literal bounds", .{});
                    return TypeError.TypeMismatch;
                }
                const start = slc.start.literal.int_val;
                const end = slc.end.literal.int_val;
                if (start < 0 or end < start or @as(usize, @intCast(end)) > arr.len) {
                    self.setError("slice range out of bounds: {}..{} for len {}", .{ start, end, arr.len });
                    return TypeError.TypeMismatch;
                }

                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .array = .{ .elem = arr.elem, .len = @as(usize, @intCast(end - start)) } };
                return ty;
            },
            .await_expr => |aw| {
                const future_ty = try self.checkExpr(aw.expr, scope);
                const inner_ty = switch (future_ty.*) {
                    .future => |inner| inner,
                    else => {
                        self.setError("await requires future<T>, actual tag={s}", .{@tagName(future_ty.*)});
                        return TypeError.TypeMismatch;
                    },
                };
                try self.recordAwaitCleanup(expr, aw.expr, scope);
                if (rootIdentifier(aw.expr)) |name| {
                    const sym = scope.lookup(name) orelse return TypeError.UndefinedVariable;
                    if (sym.state == .consumed) return TypeError.UseAfterMove;
                    try self.consumeBinding(scope, name, sym, "await");
                }
                return inner_ty;
            },
            .go_expr => |go| return try self.checkGoExpr(expr, go, scope),
            .inline_asm_expr => |asm_expr| {
                if (self.unsafe_depth == 0) {
                    self.setError("inline asm requires unsafe", .{});
                    return TypeError.CompileError;
                }
                for (asm_expr.operands) |operand| {
                    if (!std.mem.eql(u8, operand.constraint, "inout")) {
                        self.setError("unsupported asm operand constraint: {s}", .{operand.constraint});
                        return TypeError.CompileError;
                    }
                    const sym = scope.lookup(operand.var_name) orelse return TypeError.UndefinedVariable;
                    if (sym.state == .consumed) return TypeError.UseAfterMove;
                    if (!isNumericType(sym.ty)) return TypeError.TypeMismatch;
                }
                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .primitive = .void_type };
                return ty;
            },
            .closure_literal => |lit| {
                // F2-A C1: escape route 4 (standalone literal path).
                try self.checkArenaClosureCapture(lit, scope);
                for (lit.params) |p| {
                    if (p.ty.* == .infer) {
                        self.setError("closure parameter types must be inferred from context; standalone inference is not available", .{});
                        return TypeError.TypeMismatch;
                    }
                }
                const closure_scope = try Scope.init(self.allocator, scope);
                try self.scope_pool.append(closure_scope);

                var param_types = std.array_list.Managed(*ast.Type).init(self.allocator);
                for (lit.params) |p| {
                    try self.defineSymbol(closure_scope, p.name, p.ty, true);
                    markExternalStorage(closure_scope, p.name, p.ty);
                    try param_types.append(p.ty);
                }

                // R2 resets across closure bodies (see
                // checkClosureLiteralWithContext).
                const previous_fn_is_async = self.current_fn_is_async;
                self.current_fn_is_async = false;
                defer self.current_fn_is_async = previous_fn_is_async;
                // F2-A C1: arena generations reset here too (see
                // checkClosureLiteralWithContext).
                const previous_arena_generation = self.arena_generation;
                self.arena_generation += 1;
                defer self.arena_generation = previous_arena_generation;
                self.closure_depth += 1;
                defer self.closure_depth -= 1;
                var capture = TextCapture{ .scope = closure_scope, .parent = self.text_capture };
                if (self.check_text_outputs) self.text_capture = &capture;
                defer self.text_capture = capture.parent;
                const ret_ty = try self.checkExpr(lit.body, closure_scope);
                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .closure = .{ .params = try param_types.toOwnedSlice(), .ret = ret_ty } };
                if (capture.owner) |owner| try self.recordTextOnce(ty, scope, owner);
                return ty;
            },
            .call_expr => |call| {
                // #13: immediately-invoked closure literal `(|x| ...)(args)`.
                // Mirrors the named-closure-symbol path below; every builtin
                // special-case underneath is func_name-keyed and untouched.
                if (call.callee) |callee| {
                    const callee_ty = try self.checkExpr(callee, scope);
                    if (callee_ty.* != .closure) return TypeError.TypeMismatch;
                    const closure = callee_ty.closure;
                    if (closure.params.len != call.args.len) return TypeError.InvalidArgsCount;
                    for (closure.params, call.args) |param_ty, arg| {
                        const arg_ty = try self.checkExpr(arg, scope);
                        if (!self.plainCallArgMatches(param_ty, arg, arg_ty)) return TypeError.TypeMismatch;
                        if (!self.arrayCallArgStrictMatches(param_ty, arg_ty)) return TypeError.TypeMismatch;
                    }
                    return closure.ret;
                }
                // DEF triage (nested-call UseAfterMove): the receiver probe
                // below exists only to detect chan method calls, and
                // checkChanMethodCall returns null for every other name —
                // but the probe itself fully checks args[0], so for a
                // nested call argument (`outer(inner(v))`) the inner
                // call's by-value arguments were consumed by the probe and
                // the real argument check then reported a spurious
                // UseAfterMove. Probe only for the chan method names.
                const chan_method_probe = std.mem.eql(u8, call.func_name, "send") or
                    std.mem.eql(u8, call.func_name, "recv") or
                    std.mem.eql(u8, call.func_name, "close") or
                    std.mem.eql(u8, call.func_name, "destroy") or
                    std.mem.eql(u8, call.func_name, "len") or
                    std.mem.eql(u8, call.func_name, "cap");
                const recv_node_ty = if (chan_method_probe and call.args.len > 0 and call.args[0].* != .move_expr) try self.checkExpr(call.args[0], scope) else null;

                if (recv_node_ty) |recv_ty| {
                    if (chanPayloadTypeOf(recv_ty)) |payload_ty| {
                        if (try self.checkChanMethodCall(expr, call, payload_ty, scope)) |ret_ty| return ret_ty;
                    }
                }

                if (lowering_rules.isOptionSomeCall(call)) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const inner_ty = try self.checkExpr(call.args[0], scope);
                    try self.consumeTextAggregateSource(scope, call.args[0], inner_ty, "Some");
                    return try self.makeOptionType(inner_ty);
                }

                if (std.mem.eql(u8, call.func_name, "None") and call.associated_target == null) {
                    if (call.args.len != 0) return TypeError.InvalidArgsCount;
                    return try self.makeOptionType(try self.makeInferType());
                }

                if (std.mem.eql(u8, call.func_name, "monitor") and call.associated_target == null) {
                    // Goroutine syntax batch: monitor(handle)
                    // subscribes to a goroutine's exit and returns
                    // the notification channel Chan<(u64, i32)>:
                    // (watched handle, trap code; 0 = normal exit).
                    if (call.args.len != 1) {
                        self.setError("monitor(handle) expects exactly one argument: a goroutine handle (u64)", .{});
                        return TypeError.CompileError;
                    }
                    const h_ty = try self.checkExpr(call.args[0], scope);
                    const h_base = lowering_rules.peelBorrowPointerType(h_ty);
                    if (!(h_base.* == .primitive and h_base.primitive == .u64)) {
                        self.setError("monitor(handle): the handle must be u64 (the value returned by `go`)", .{});
                        return TypeError.CompileError;
                    }
                    const payload_ty = try self.makeTupleType(&.{ try self.makeU64Type(), try self.makeI32Type() });
                    try self.monitor_calls.put(expr, {});
                    return try self.makeChanType(payload_ty);
                }

                if (lowering_rules.isResultOkCall(call)) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const ok_ty = try self.checkExpr(call.args[0], scope);
                    try self.consumeTextAggregateSource(scope, call.args[0], ok_ty, "Ok");
                    return try self.makeResultType(ok_ty, try self.makeInferType());
                }

                if (lowering_rules.isResultErrCall(call)) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const err_ty = try self.checkExpr(call.args[0], scope);
                    try self.consumeTextAggregateSource(scope, call.args[0], err_ty, "Err");
                    return try self.makeResultType(try self.makeInferType(), err_ty);
                }

                if (lowering_rules.isPtrNullCall(call)) {
                    if (call.args.len != 0) return TypeError.InvalidArgsCount;
                    if (call.generics.len != 1) return TypeError.InvalidArgsCount;
                    return try self.makePointerType(call.generics[0]);
                }

                if (std.mem.eql(u8, call.func_name, "future__pending")) {
                    if (call.args.len != 0) return TypeError.InvalidArgsCount;
                    if (call.generics.len != 1) return TypeError.InvalidArgsCount;
                    return try self.makeFutureType(call.generics[0]);
                }

                if (std.mem.eql(u8, call.func_name, "future__defer_ready")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                    const inner_ty = try self.checkExpr(call.args[0], scope);
                    return try self.makeFutureType(inner_ty);
                }

                if (std.mem.eql(u8, call.func_name, "future__join2")) {
                    return try self.checkFutureJoin2Call(call, scope);
                }

                if (std.mem.eql(u8, call.func_name, "future__pair_left")) {
                    return try self.checkFuturePairAccessorCall(call, scope, true);
                }

                if (std.mem.eql(u8, call.func_name, "future__pair_right")) {
                    return try self.checkFuturePairAccessorCall(call, scope, false);
                }

                // Extern variadic batch: va_next_* builtins read the next
                // promoted argument from the current function's VaList.
                if (vaNextReadType(call.func_name)) |read_ty| {
                    if (!self.current_fn_is_variadic_def) {
                        self.setError("{s} may only be used inside an exported extern \"C\" variadic definition", .{call.func_name});
                        return TypeError.TypeMismatch;
                    }
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    if (call.args[0].* != .identifier) {
                        self.setError("{s} argument must be the VaList parameter binding itself (VaList is not copyable)", .{call.func_name});
                        return TypeError.TypeMismatch;
                    }
                    const list_ty = try self.checkExpr(call.args[0], scope);
                    if (!(list_ty.* == .primitive and list_ty.primitive == .va_list)) {
                        self.setError("{s} argument must be the VaList parameter, got {s}", .{ call.func_name, typeDesc(list_ty) });
                        return TypeError.TypeMismatch;
                    }
                    const ret = try self.allocator.create(ast.Type);
                    ret.* = read_ty;
                    return ret;
                }
                if (std.mem.startsWith(u8, call.func_name, "va_next_")) {
                    self.setError("unknown variadic read builtin `{s}` (supported: va_next_i32, va_next_i64, va_next_u32, va_next_u64, va_next_f64, va_next_ptr)", .{call.func_name});
                    return TypeError.UndefinedVariable;
                }

                if (std.mem.eql(u8, call.func_name, "future__select2")) {
                    return try self.checkFutureSelect2Call(call, scope);
                }

                if (std.mem.eql(u8, call.func_name, "future__either_side")) {
                    return try self.checkFutureEitherSideCall(call, scope);
                }

                if (std.mem.eql(u8, call.func_name, "future__either_left")) {
                    return try self.checkFutureEitherAccessorCall(call, scope, true);
                }

                if (std.mem.eql(u8, call.func_name, "future__either_right")) {
                    return try self.checkFutureEitherAccessorCall(call, scope, false);
                }

                if (std.mem.eql(u8, call.func_name, "poll__ready")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                    const inner_ty = try self.checkExpr(call.args[0], scope);
                    if (!isPollScalarValueType(inner_ty)) return TypeError.TypeMismatch;
                    return try self.makePollType(inner_ty);
                }

                if (std.mem.eql(u8, call.func_name, "poll__pending")) {
                    if (call.args.len != 0) return TypeError.InvalidArgsCount;
                    if (call.generics.len != 1) return TypeError.InvalidArgsCount;
                    if (!isPollScalarValueType(call.generics[0])) return TypeError.TypeMismatch;
                    return try self.makePollType(call.generics[0]);
                }

                if (std.mem.eql(u8, call.func_name, "poll__is_ready") or std.mem.eql(u8, call.func_name, "poll__is_pending")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                    const poll_ty = try self.checkExpr(call.args[0], scope);
                    _ = pollInnerType(poll_ty) orelse return TypeError.TypeMismatch;
                    return try self.makeBoolType();
                }

                if (std.mem.eql(u8, call.func_name, "poll__value")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                    const poll_ty = try self.checkExpr(call.args[0], scope);
                    const inner_ty = pollInnerType(poll_ty) orelse return TypeError.TypeMismatch;
                    if (!isPollScalarValueType(inner_ty)) return TypeError.TypeMismatch;
                    return inner_ty;
                }

                if (std.mem.eql(u8, call.func_name, "RAW_WAKER_NEW")) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const data_ty = try self.checkExpr(call.args[0], scope);
                    const vtable_ty = try self.checkExpr(call.args[1], scope);
                    if (!isPointerValueType(data_ty) or !isPointerValueType(vtable_ty)) return TypeError.TypeMismatch;
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .user_defined = .{ .name = "RawWaker", .generics = &.{} } };
                    return ty;
                }

                if (std.mem.eql(u8, call.func_name, "RAW_WAKER_GET_DATA") or
                    std.mem.eql(u8, call.func_name, "RAW_WAKER_GET_VTABLE"))
                {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    _ = try self.checkExpr(call.args[0], scope);
                    return try self.makePointerType(try self.makeInferType());
                }

                if (std.mem.eql(u8, call.func_name, "RAW_WAKER_CLONE")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    _ = try self.checkExpr(call.args[0], scope);
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .user_defined = .{ .name = "RawWaker", .generics = &.{} } };
                    return ty;
                }

                if (std.mem.eql(u8, call.func_name, "WAKER_FROM_RAW") or std.mem.eql(u8, call.func_name, "WAKER_CLONE")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    _ = try self.checkExpr(call.args[0], scope);
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .user_defined = .{ .name = "Waker", .generics = &.{} } };
                    return ty;
                }

                if (std.mem.eql(u8, call.func_name, "WAKER_GET_DATA") or
                    std.mem.eql(u8, call.func_name, "WAKER_GET_VTABLE") or
                    std.mem.eql(u8, call.func_name, "LOCAL_WAKER_GET_DATA") or
                    std.mem.eql(u8, call.func_name, "LOCAL_WAKER_GET_VTABLE"))
                {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    _ = try self.checkExpr(call.args[0], scope);
                    return try self.makePointerType(try self.makeInferType());
                }

                if (std.mem.eql(u8, call.func_name, "WAKER_WILL_WAKE")) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    _ = try self.checkExpr(call.args[0], scope);
                    _ = try self.checkExpr(call.args[1], scope);
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .primitive = .boolean };
                    return ty;
                }

                if (std.mem.eql(u8, call.func_name, "WAKER_WAKE") or
                    std.mem.eql(u8, call.func_name, "WAKER_WAKE_BY_REF") or
                    std.mem.eql(u8, call.func_name, "RAW_WAKER_WAKE") or
                    std.mem.eql(u8, call.func_name, "RAW_WAKER_WAKE_BY_REF"))
                {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    _ = try self.checkExpr(call.args[0], scope);
                    return try self.makeI32Type();
                }

                if (std.mem.eql(u8, call.func_name, "std__ptr__read_volatile") or std.mem.eql(u8, call.func_name, "ptr__read_volatile")) {
                    if (self.unsafe_depth == 0) {
                        self.setError("ptr::read_volatile requires unsafe", .{});
                        return TypeError.CompileError;
                    }
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const ptr_ty = try self.checkExpr(call.args[0], scope);
                    return @constCast(lowering_rules.pointerOrBorrowPointee(ptr_ty) orelse return TypeError.TypeMismatch);
                }

                // NOTE: `using` static-extension resolution is NOT done
                // here. It used to hang off `recv_node_ty`, which is
                // non-null only for channel probe names
                // (send/recv/close/destroy/len/cap), so ordinary
                // extension calls never reached the resolver (DEF-E0).
                // It now lives with the other method-call resolution
                // below, after inherent and trait lookup.

                if (call.associated_target) |target_name| {
                    if (self.traits.contains(target_name)) {
                        if (call.args.len == 0) {
                            self.setError("Trait associated call {s}::{s} needs an implementing value argument", .{ target_name, call.func_name });
                            return TypeError.InvalidArgsCount;
                        }
                        const recv_ty = try self.checkExpr(call.args[0], scope);
                        const concrete_name = concreteTypeName(recv_ty) orelse return TypeError.TypeMismatch;
                        const symbol = (try self.resolveTraitMethodSymbolForType(concrete_name, target_name, call.func_name, call.args.len)) orelse {
                            self.setError("Type `{s}` does not implement trait method `{s}::{s}`", .{ concrete_name, target_name, call.func_name });
                            return TypeError.UndefinedVariable;
                        };
                        const func = self.funcs.get(symbol) orelse return TypeError.UndefinedVariable;
                        try self.checkCallArgsAgainstFunc(func, call.args, scope, call.func_name, false);
                        self.resolved_call_symbols.put(expr, symbol) catch return TypeError.OutOfMemory;
                        if (func.is_async) return try self.makeFutureType(func.ret_ty);
                        return func.ret_ty;
                    }

                    const is_ptr_target = std.mem.eql(u8, target_name, "std__ptr") or std.mem.eql(u8, target_name, "ptr");
                    if (is_ptr_target and std.mem.eql(u8, call.func_name, "null")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 1) return TypeError.InvalidArgsCount;
                        return try self.makePointerType(call.generics[0]);
                    }
                    if (is_ptr_target and std.mem.eql(u8, call.func_name, "read_volatile")) {
                        if (self.unsafe_depth == 0) {
                            self.setError("ptr::read_volatile requires unsafe", .{});
                            return TypeError.CompileError;
                        }
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const ptr_ty = try self.checkExpr(call.args[0], scope);
                        return @constCast(lowering_rules.pointerOrBorrowPointee(ptr_ty) orelse return TypeError.TypeMismatch);
                    }
                    if (lowering_rules.isMemForgetCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        _ = try self.checkExpr(call.args[0], scope);
                        if (rootIdentifier(call.args[0])) |name| {
                            const sym = scope.lookup(name) orelse return TypeError.UndefinedVariable;
                            if (sym.state == .consumed) return TypeError.UseAfterMove;
                            try self.consumeBinding(scope, name, sym, "mem::forget");
                        }
                        const ty = try self.allocator.create(ast.Type);
                        ty.* = .{ .primitive = .void_type };
                        return ty;
                    }
                    if (lowering_rules.isManuallyDropNewCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const inner_ty = try self.checkExpr(call.args[0], scope);
                        return try self.makeManuallyDropType(inner_ty);
                    }
                    if (lowering_rules.isManuallyDropIntoInnerCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const slot_ty = try self.checkExpr(call.args[0], scope);
                        const inner_ty = manuallyDropInnerType(slot_ty) orelse return TypeError.TypeMismatch;
                        if (call.args[0].* == .identifier) {
                            const sym = scope.lookup(call.args[0].identifier) orelse return TypeError.UndefinedVariable;
                            if (sym.state == .consumed) return TypeError.UseAfterMove;
                            try self.consumeBinding(scope, call.args[0].identifier, sym, "ManuallyDrop::into_inner");
                        }
                        return inner_ty;
                    }
                    if (lowering_rules.isMpscChannelCall(call)) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        if (self.check_text_outputs and call.generics.len != 0) {
                            if (call.generics.len != 1) {
                                self.setError("MpscChannelTypeUnsupported: mpsc::channel takes at most one explicit element type", .{});
                                return TypeError.InvalidArgsCount;
                            }
                            const specified = call.generics[0];
                            try self.checkTextMpscWord(specified, "mpsc::channel");
                            if (specified.* != .primitive or specified.primitive != .i32) {
                                self.setError("MpscChannelTypeUnsupported: mpsc::channel constructs i32 endpoints, not {s}", .{typeDesc(specified)});
                                return TypeError.TypeMismatch;
                            }
                        }
                        const elem_ty = try self.makeI32Type();
                        const sender_ty = try self.makeSenderType(elem_ty);
                        const receiver_ty = try self.makeReceiverType(elem_ty);
                        return try self.makeTupleType(&.{ sender_ty, receiver_ty });
                    }
                    if (std.mem.eql(u8, target_name, "thread") and std.mem.eql(u8, call.func_name, "spawn")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const closure_ty = try self.checkExpr(call.args[0], scope);
                        if (closure_ty.* != .closure or closure_ty.closure.params.len != 0) return TypeError.TypeMismatch;
                        // DEF-SLA-SPAWN-CLOSURE-BORROW-ESCAPE: the go
                        // boundary has always rejected borrowed spawn
                        // parameters; apply the equivalent guard to a
                        // closure literal handed to thread::spawn.
                        if (spawnClosureLiteralOf(call.args[0])) |lit| {
                            try self.checkSpawnClosureBorrowEscape(lit.*, scope);
                        }
                        const ret_ty = if (closure_ty.closure.ret.* == .primitive and closure_ty.closure.ret.primitive == .integer)
                            try self.makeI32Type()
                        else
                            closure_ty.closure.ret;
                        return try self.makeJoinHandleType(ret_ty);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "ready")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const inner_ty = try self.checkExpr(call.args[0], scope);
                        return try self.makeFutureType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "defer_ready")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                        const inner_ty = try self.checkExpr(call.args[0], scope);
                        return try self.makeFutureType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "pending")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 1) return TypeError.InvalidArgsCount;
                        return try self.makeFutureType(call.generics[0]);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "join2")) {
                        return try self.checkFutureJoin2Call(call, scope);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "pair_left")) {
                        return try self.checkFuturePairAccessorCall(call, scope, true);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "pair_right")) {
                        return try self.checkFuturePairAccessorCall(call, scope, false);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "select2")) {
                        return try self.checkFutureSelect2Call(call, scope);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "either_side")) {
                        return try self.checkFutureEitherSideCall(call, scope);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "either_left")) {
                        return try self.checkFutureEitherAccessorCall(call, scope, true);
                    }
                    if (std.mem.eql(u8, target_name, "future") and std.mem.eql(u8, call.func_name, "either_right")) {
                        return try self.checkFutureEitherAccessorCall(call, scope, false);
                    }
                    if (std.mem.eql(u8, target_name, "poll") and std.mem.eql(u8, call.func_name, "ready")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                        const inner_ty = try self.checkExpr(call.args[0], scope);
                        if (!isPollScalarValueType(inner_ty)) return TypeError.TypeMismatch;
                        return try self.makePollType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "poll") and std.mem.eql(u8, call.func_name, "pending")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 1) return TypeError.InvalidArgsCount;
                        if (!isPollScalarValueType(call.generics[0])) return TypeError.TypeMismatch;
                        return try self.makePollType(call.generics[0]);
                    }
                    if (std.mem.eql(u8, target_name, "poll") and (std.mem.eql(u8, call.func_name, "is_ready") or std.mem.eql(u8, call.func_name, "is_pending"))) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                        const poll_ty = try self.checkExpr(call.args[0], scope);
                        _ = pollInnerType(poll_ty) orelse return TypeError.TypeMismatch;
                        return try self.makeBoolType();
                    }
                    if (std.mem.eql(u8, target_name, "poll") and std.mem.eql(u8, call.func_name, "value")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                        const poll_ty = try self.checkExpr(call.args[0], scope);
                        const inner_ty = pollInnerType(poll_ty) orelse return TypeError.TypeMismatch;
                        if (!isPollScalarValueType(inner_ty)) return TypeError.TypeMismatch;
                        return inner_ty;
                    }
                    if (std.mem.eql(u8, target_name, "task") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const future_ty = try self.checkExpr(call.args[0], scope);
                        const inner_ty = switch (future_ty.*) {
                            .future => |inner| inner,
                            else => return TypeError.TypeMismatch,
                        };
                        return try self.makeTaskType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "task") and (std.mem.eql(u8, call.func_name, "poll") or std.mem.eql(u8, call.func_name, "is_ready"))) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const task_ty = try self.checkExpr(call.args[0], scope);
                        _ = taskInnerType(task_ty) orelse return TypeError.TypeMismatch;
                        return try self.makeBoolType();
                    }
                    if (std.mem.eql(u8, target_name, "task") and std.mem.eql(u8, call.func_name, "result")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const task_ty = try self.checkExpr(call.args[0], scope);
                        return taskInnerType(task_ty) orelse return TypeError.TypeMismatch;
                    }
                    if (std.mem.eql(u8, target_name, "task") and std.mem.eql(u8, call.func_name, "state")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const task_ty = try self.checkExpr(call.args[0], scope);
                        _ = taskInnerType(task_ty) orelse return TypeError.TypeMismatch;
                        return try self.makeU64Type();
                    }
                    if (std.mem.eql(u8, target_name, "executor") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                        const tasks_ty = try self.checkExpr(call.args[0], scope);
                        const inner_ty = executorTaskBufferInnerType(tasks_ty) orelse return TypeError.TypeMismatch;
                        return try self.makeExecutorType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "executor") and std.mem.eql(u8, call.func_name, "poll_one")) {
                        if (call.args.len != 2) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                        const executor_ty = try self.checkExpr(call.args[0], scope);
                        _ = executorInnerType(executor_ty) orelse return TypeError.TypeMismatch;
                        const index_ty = try self.checkExpr(call.args[1], scope);
                        if (!isNumericType(index_ty)) return TypeError.TypeMismatch;
                        return try self.makeBoolType();
                    }
                    if (std.mem.eql(u8, target_name, "executor") and std.mem.eql(u8, call.func_name, "poll_ready_count")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        if (call.generics.len != 0) return TypeError.InvalidArgsCount;
                        const executor_ty = try self.checkExpr(call.args[0], scope);
                        _ = executorInnerType(executor_ty) orelse return TypeError.TypeMismatch;
                        return try self.makeU64Type();
                    }
                    if (lowering_rules.isBoxNewCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const inner_ty = try self.checkExpr(call.args[0], scope);
                        try self.consumeConstructorArg(call.args[0], inner_ty, scope, "Box::new");
                        return try self.makeBoxType(inner_ty);
                    }
                    if (lowering_rules.isBoxIntoRawCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const box_ty = try self.checkExpr(call.args[0], scope);
                        const inner_ty = boxInnerType(box_ty) orelse return TypeError.TypeMismatch;
                        if (rootIdentifier(call.args[0])) |name| {
                            const sym = scope.lookup(name) orelse return TypeError.UndefinedVariable;
                            if (sym.state == .consumed) return TypeError.UseAfterMove;
                            try self.consumeBinding(scope, name, sym, "Box::into_raw");
                        }
                        return try self.makePointerType(inner_ty);
                    }
                    if (lowering_rules.isBoxFromRawCall(call)) {
                        if (self.unsafe_depth == 0) {
                            self.setError("Box::from_raw requires unsafe", .{});
                            return TypeError.CompileError;
                        }
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const ptr_ty = try self.checkExpr(call.args[0], scope);
                        return switch (ptr_ty.*) {
                            .pointer => |inner| try self.makeBoxType(inner),
                            .borrow => |inner| try self.makeBoxType(inner),
                            else => TypeError.TypeMismatch,
                        };
                    }
                    if (lowering_rules.isRcNewCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const inner_ty = try self.checkExpr(call.args[0], scope);
                        try self.consumeConstructorArg(call.args[0], inner_ty, scope, "Rc::new");
                        return try self.makeRcType(inner_ty);
                    }
                    if (lowering_rules.isArcNewCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const inner_ty = try self.checkExpr(call.args[0], scope);
                        try self.consumeConstructorArg(call.args[0], inner_ty, scope, "Arc::new");
                        return try self.makeArcType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "AtomicI32") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const value_ty = try self.checkExpr(call.args[0], scope);
                        if (!isNumericType(value_ty)) return TypeError.TypeMismatch;
                        return try self.makeAtomicI32Type();
                    }
                    if (std.mem.eql(u8, target_name, "AtomicUsize") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const value_ty = try self.checkExpr(call.args[0], scope);
                        if (!isNumericType(value_ty)) return TypeError.TypeMismatch;
                        return try self.makeAtomicUsizeType();
                    }
                    if (std.mem.eql(u8, target_name, "AtomicPtr") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const value_ty = try self.checkExpr(call.args[0], scope);
                        const inner_ty = switch (value_ty.*) {
                            .pointer => |inner| inner,
                            else => return TypeError.TypeMismatch,
                        };
                        return try self.makeAtomicPtrType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "Cell") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const value_ty = try self.checkExpr(call.args[0], scope);
                        if (!isCellValueType(value_ty)) return TypeError.TypeMismatch;
                        return try self.makeCellType(value_ty);
                    }
                    if (std.mem.eql(u8, target_name, "RefCell") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const value_ty = try self.checkExpr(call.args[0], scope);
                        return try self.makeRefCellType(value_ty);
                    }
                    if (std.mem.eql(u8, target_name, "Mutex") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const value_ty = try self.checkExpr(call.args[0], scope);
                        if (!isNumericType(value_ty)) return TypeError.TypeMismatch;
                        const inner_ty = if (call.args[0].* == .literal and call.args[0].literal == .int_val) try self.makeI32Type() else value_ty;
                        if (inner_ty != value_ty) self.expr_types.put(call.args[0], inner_ty) catch return TypeError.OutOfMemory;
                        return try self.makeMutexType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "RwLock") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const value_ty = try self.checkExpr(call.args[0], scope);
                        if (!isNumericType(value_ty)) return TypeError.TypeMismatch;
                        const inner_ty = if (call.args[0].* == .literal and call.args[0].literal == .int_val) try self.makeI32Type() else value_ty;
                        if (inner_ty != value_ty) self.expr_types.put(call.args[0], inner_ty) catch return TypeError.OutOfMemory;
                        return try self.makeRwLockType(inner_ty);
                    }
                    if (std.mem.eql(u8, target_name, "File") and std.mem.eql(u8, call.func_name, "open")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const path_ty = try self.checkExpr(call.args[0], scope);
                        if (!isStringLikeType(path_ty)) return TypeError.TypeMismatch;
                        return try self.makeResultType(try self.makeFileType(), try self.makeI32Type());
                    }
                    if (std.mem.eql(u8, target_name, "VecDeque") and std.mem.eql(u8, call.func_name, "from")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const array_ty = try self.checkExpr(call.args[0], scope);
                        const arr = arrayType(array_ty) orelse return TypeError.TypeMismatch;
                        return try self.makeVecDequeType(arr.elem);
                    }
                    if (std.mem.eql(u8, target_name, "VecDeque") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        const elem_ty = if (call.generics.len == 1) call.generics[0] else try self.makeInferType();
                        return try self.makeVecDequeType(elem_ty);
                    }
                    if (std.mem.eql(u8, target_name, "HashMap") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        const key_ty = if (call.generics.len >= 1) call.generics[0] else try self.makeInferType();
                        const value_ty = if (call.generics.len >= 2) call.generics[1] else try self.makeInferType();
                        return try self.makeHashMapType(key_ty, value_ty);
                    }
                    if (std.mem.eql(u8, target_name, "HashSet") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        const key_ty = if (call.generics.len >= 1) call.generics[0] else try self.makeInferType();
                        return try self.makeHashSetType(key_ty);
                    }
                    if (std.mem.eql(u8, target_name, "BTreeMap") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        const key_ty = if (call.generics.len >= 1) call.generics[0] else try self.makeInferType();
                        const value_ty = if (call.generics.len >= 2) call.generics[1] else try self.makeInferType();
                        return try self.makeBTreeMapType(key_ty, value_ty);
                    }
                    if (std.mem.eql(u8, target_name, "BTreeSet") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        const key_ty = if (call.generics.len >= 1) call.generics[0] else try self.makeInferType();
                        return try self.makeBTreeSetType(key_ty);
                    }
                    if (std.mem.eql(u8, target_name, "Vec") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        const elem_ty = if (call.generics.len == 1) call.generics[0] else try self.makeInferType();
                        const generics = try self.allocator.alloc(*ast.Type, 1);
                        generics[0] = elem_ty;
                        const ty = try self.allocator.create(ast.Type);
                        ty.* = .{ .user_defined = .{ .name = "Vec", .generics = generics } };
                        return ty;
                    }
                    if (std.mem.eql(u8, target_name, "Vec") and std.mem.eql(u8, call.func_name, "with_capacity")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const cap_ty = try self.checkExpr(call.args[0], scope);
                        if (!isNumericType(cap_ty)) return TypeError.TypeMismatch;
                        const elem_ty = if (call.generics.len == 1) call.generics[0] else try self.makeInferType();
                        return try self.makeVecType(elem_ty);
                    }
                    if (std.mem.eql(u8, target_name, "GrowVec") and std.mem.eql(u8, call.func_name, "new")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        const elem_ty = if (call.generics.len == 1) call.generics[0] else try self.makeInferType();
                        return try self.makeGrowVecType(elem_ty);
                    }
                    if (std.mem.eql(u8, target_name, "GrowVec") and std.mem.eql(u8, call.func_name, "with_max")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const max_ty = try self.checkExpr(call.args[0], scope);
                        if (!isNumericType(max_ty)) return TypeError.TypeMismatch;
                        const elem_ty = if (call.generics.len == 1) call.generics[0] else try self.makeInferType();
                        return try self.makeGrowVecType(elem_ty);
                    }
                    if (std.mem.eql(u8, target_name, "Chan") and std.mem.eql(u8, call.func_name, "new")) {
                        return try self.checkChanNewCall(expr, call, scope);
                    }
                    const method_key = try std.fmt.allocPrint(self.allocator, "{s}_{s}", .{ target_name, call.func_name });
                    if (self.funcs.get(method_key)) |func| {
                        try self.checkCallArgsAgainstFunc(func, call.args, scope, call.func_name, false);
                        self.resolved_call_symbols.put(expr, method_key) catch return TypeError.OutOfMemory;
                        if (func.is_async) return try self.makeFutureType(func.ret_ty);
                        return func.ret_ty;
                    }
                    // Option::None() unit constructor: mirrors bare None value.
                    if (std.mem.eql(u8, target_name, "Option") and std.mem.eql(u8, call.func_name, "None")) {
                        if (call.args.len != 0) return TypeError.InvalidArgsCount;
                        return try self.makeOptionType(try self.makeInferType());
                    }
                    if (try self.resolveTraitMethodSymbolForType(target_name, null, call.func_name, call.args.len)) |symbol| {
                        const func = self.funcs.get(symbol) orelse return TypeError.UndefinedVariable;
                        try self.checkCallArgsAgainstFunc(func, call.args, scope, call.func_name, false);
                        self.resolved_call_symbols.put(expr, symbol) catch return TypeError.OutOfMemory;
                        if (func.is_async) return try self.makeFutureType(func.ret_ty);
                        return func.ret_ty;
                    }
                }

                if (std.mem.eql(u8, call.func_name, "vec")) {
                    if (call.args.len == 0) {
                        self.setError("vec requires at least one element", .{});
                        return TypeError.InvalidArgsCount;
                    }
                    const elem_ty = try self.checkExpr(call.args[0], scope);
                    for (call.args[1..]) |arg| {
                        const arg_ty = try self.checkExpr(arg, scope);
                        if (!self.typesEqual(elem_ty, arg_ty)) return TypeError.TypeMismatch;
                    }
                    const generics = try self.allocator.alloc(*ast.Type, 1);
                    generics[0] = elem_ty;
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .user_defined = .{ .name = "Vec", .generics = generics } };
                    return ty;
                }

                if (lowering_rules.isLenCall(call) and call.args.len == 1) {
                    _ = try self.checkExpr(call.args[0], scope);
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .primitive = .usize };
                    return ty;
                }
                if (lowering_rules.isLenCall(call)) {
                    self.setError("len call arity mismatch: {}", .{call.args.len});
                    return TypeError.InvalidArgsCount;
                }
                if (lowering_rules.isStrEqCall(call)) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const left_ty = try self.checkExpr(call.args[0], scope);
                    const right_ty = try self.checkExpr(call.args[1], scope);
                    if (!isStringLikeType(left_ty) or !isStringLikeType(right_ty)) return TypeError.TypeMismatch;
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .primitive = .boolean };
                    return ty;
                }
                if (std.mem.eql(u8, call.func_name, "format")) {
                    if (call.args.len == 0 or call.args[0].* != .literal or call.args[0].literal != .string_val) return TypeError.InvalidArgsCount;
                    for (call.args[1..]) |arg| {
                        _ = try self.checkExpr(arg, scope);
                    }
                    return try self.makeStringType();
                }
                if (lowering_rules.isHashCall(call)) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const arg_ty = try self.checkExpr(call.args[0], scope);
                    if (!self.typeIsHash(arg_ty)) return TypeError.TypeMismatch;
                    return try self.makeU64Type();
                }
                if (lowering_rules.isDebugCall(call)) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const arg_ty = try self.checkExpr(call.args[0], scope);
                    if (!self.typeIsDebug(arg_ty)) return TypeError.TypeMismatch;
                    return try self.makeStringType();
                }
                if (lowering_rules.isPrintlnCall(call)) {
                    for (call.args) |arg| {
                        _ = try self.checkExpr(arg, scope);
                    }
                    const ret = try self.allocator.create(ast.Type);
                    ret.* = .{ .primitive = .void_type };
                    return ret;
                }

                if (lowering_rules.isPanicBuiltinName(call.func_name)) {
                    for (call.args) |arg| {
                        _ = try self.checkExpr(arg, scope);
                    }
                    const ret = try self.allocator.create(ast.Type);
                    ret.* = .{ .primitive = .void_type };
                    return ret;
                }

                if (std.mem.eql(u8, call.func_name, "std__panic__catch_unwind") or
                    (call.associated_target != null and std.mem.eql(u8, call.associated_target.?, "panic") and std.mem.eql(u8, call.func_name, "catch_unwind")))
                {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const closure_expr = call.args[0];
                    const closure_ty = try self.checkExpr(closure_expr, scope);
                    if (closure_ty.* != .closure or closure_ty.closure.params.len != 0) return TypeError.TypeMismatch;
                    if (closure_expr.* != .closure_literal or closure_expr.closure_literal.body.* != .call_expr) {
                        self.setError("catch_unwind currently only supports direct panic bodies", .{});
                        return TypeError.TypeMismatch;
                    }
                    const body_call = closure_expr.closure_literal.body.call_expr;
                    if (!lowering_rules.isPanicBuiltinName(body_call.func_name)) {
                        self.setError("catch_unwind currently only supports direct panic bodies", .{});
                        return TypeError.TypeMismatch;
                    }
                    return try self.makeResultType(try self.makeI32Type(), try self.makeI32Type());
                }

                if (scope.lookup(call.func_name)) |sym| {
                    if (sym.state == .consumed) return TypeError.UseAfterMove;
                    if (sym.ty.* == .closure) {
                        const closure_ty = sym.ty;
                        const closure = closure_ty.closure;
                        if (closure.params.len != call.args.len) return TypeError.InvalidArgsCount;
                        for (closure.params, call.args) |param_ty, arg| {
                            const arg_ty = try self.checkExpr(arg, scope);
                            if (!self.fnValueCallArgMatches(param_ty, arg, arg_ty)) return TypeError.TypeMismatch;
                            if (!self.arrayCallArgStrictMatches(param_ty, arg_ty)) return TypeError.TypeMismatch;
                        }
                        try self.checkTextClosureUse(closure_ty, call.func_name, false);
                        return closure.ret;
                    }
                    if (sym.ty.* == .fn_ptr) {
                        const fn_ptr = sym.ty.fn_ptr;
                        if (fn_ptr.is_variadic) {
                            if (call.args.len < fn_ptr.params.len) {
                                self.setError("call through variadic function pointer needs at least {} arguments ({} fixed), got {}", .{ fn_ptr.params.len, fn_ptr.params.len, call.args.len });
                                return TypeError.InvalidArgsCount;
                            }
                        } else if (fn_ptr.params.len != call.args.len) return TypeError.InvalidArgsCount;
                        const fn_fixed = if (fn_ptr.is_variadic) fn_ptr.params.len else call.args.len;
                        for (fn_ptr.params, call.args[0..fn_fixed]) |param_ty, arg| {
                            const arg_ty = try self.checkExpr(arg, scope);
                            if (!self.fnValueCallArgMatches(param_ty, arg, arg_ty)) return TypeError.TypeMismatch;
                            if (!self.arrayCallArgStrictMatches(param_ty, arg_ty)) return TypeError.TypeMismatch;
                        }
                        if (fn_ptr.is_variadic) {
                            for (call.args[fn_fixed..]) |arg| {
                                try self.checkVariadicTrailingArg(arg, scope, call.func_name);
                            }
                        }
                        self.fn_ptr_calls.put(expr, {}) catch return TypeError.OutOfMemory;
                        return fn_ptr.ret;
                    }
                }

                var module_alias_buf: [512]u8 = undefined;
                const module_local_name = if (self.current_function_namespace) |namespace|
                    std.fmt.bufPrint(&module_alias_buf, "{s}__{s}", .{ namespace, call.func_name }) catch null
                else
                    null;
                const resolved_func_name = if (module_local_name) |alias|
                    if (self.funcs.contains(alias) or self.imported_function_signatures.contains(alias)) alias else self.resolveFunctionAlias(call.func_name)
                else if (self.funcs.contains(call.func_name) or self.imported_function_signatures.contains(call.func_name))
                    call.func_name
                else
                    self.resolveFunctionAlias(call.func_name);
                if (call.associated_target == null) {
                    if (try self.tryResolveOverloadCall(expr, call, resolved_func_name, module_local_name, scope)) |ret_ty| {
                        return ret_ty;
                    }
                }

                if (self.funcs.get(resolved_func_name)) |func| {
                    if (func.ret_borrow_origin) |origin_name| {
                        try self.validateOriginArgForm(call, func.params, origin_name);
                    }
                    try self.checkCallArgsAgainstFunc(func, call.args, scope, call.func_name, false);
                    if (!std.mem.eql(u8, resolved_func_name, call.func_name) or
                        self.resolveFunctionAliasMetadata(call.func_name) != null or
                        self.resolveFunctionAliasMetadata(resolved_func_name) != null)
                    {
                        try self.recordResolvedCallSymbol(expr, call.func_name, resolved_func_name);
                    }
                    if (func.is_async) {
                        return try self.makeFutureType(func.ret_ty);
                    }
                    if (func.ret_borrow_origin) |origin_name| {
                        return try self.annotatedCallResult(expr, call, func.params, origin_name, func.ret_ty);
                    }
                    return func.ret_ty;
                }

                if (self.imported_function_signatures.get(resolved_func_name)) |signature| {
                    if (signature.ret_borrow_origin) |origin_name| {
                        try self.validateOriginArgForm(call, signature.params, origin_name);
                    }
                    try self.checkCallArgsAgainstSignature(signature.params, call.args, scope, call.func_name, false, signature.is_variadic);
                    if (!std.mem.eql(u8, resolved_func_name, call.func_name) or
                        self.resolveFunctionAliasMetadata(call.func_name) != null or
                        self.resolveFunctionAliasMetadata(resolved_func_name) != null)
                    {
                        try self.recordResolvedCallSymbol(expr, call.func_name, resolved_func_name);
                    }
                    if (signature.is_async) return try self.makeFutureType(signature.ret_ty);
                    if (signature.ret_borrow_origin) |origin_name| {
                        return try self.annotatedCallResult(expr, call, signature.params, origin_name, signature.ret_ty);
                    }
                    return signature.ret_ty;
                }

                if (self.structs.get(call.func_name)) |decl| {
                    if (decl.is_opaque) {
                        self.setError("cannot construct opaque type {s}", .{call.func_name});
                        return TypeError.NotAStruct;
                    }
                    if (decl.fields.len != call.args.len) return TypeError.InvalidArgsCount;
                    for (decl.fields, call.args) |field, arg| {
                        const arg_ty = try self.checkExpr(arg, scope);
                        // E_res: a view stored into a struct field escapes.
                        if (self.isViewExpr(arg)) {
                            self.setError("BorrowEscape: a borrow view may not be stored into struct field `{s}.{s}` (v1 borrows are non-escaping)", .{ decl.name, field.name });
                            return TypeError.BorrowEscape;
                        }
                        if (!self.typesEqual(field.ty, unwrapBorrowForCallArg(arg, arg_ty))) return TypeError.TypeMismatch;
                    }
                    const ret = try self.allocator.create(ast.Type);
                    ret.* = .{ .user_defined = .{ .name = decl.name, .generics = &.{} } };
                    return ret;
                }

                // 50156 A2: push is a write into the receiver place
                // (it reinitializes/grows the slot, whose runtime value
                // after a take is the fresh empty handle), so mirror
                // the assign write-side discipline and clear the
                // place's consumed record before the generic receiver
                // check below -- otherwise the field/index read guard
                // rejects the write itself with UseAfterMove (u03 loop
                // take+pushback). A bare identifier receiver keeps
                // whole-binding state machinery and is not cleared.
                const push_ident_recv = std.mem.eql(u8, call.func_name, "push") and call.args.len == 2 and call.args[0].* == .identifier;
                if (std.mem.eql(u8, call.func_name, "push") and call.args.len == 2) {
                    if (self.placeOfExpr(call.args[0])) |recv_place| {
                        if (recv_place.segs.len > 0) self.clearFieldMovesForPlace(scope, recv_place);
                    }
                }
                var checked_window: ?*ast.Type = null;
                if (call.args.len > 0) {
                    // 50156 A2: a push on a partially moved owner is a
                    // mutating write, not a by-value whole use: check
                    // the identifier receiver as a place base so the
                    // whole-owner guard does not reject the write,
                    // while the consumed index places stay consumed
                    // for plain reads (c04 read-back still rejects).
                    if (push_ident_recv) self.checking_place_base += 1;
                    var from_window: bool = false;
                    const recv_ty = self.checkExprForReceiver(call.args[0], scope, &from_window) catch |err| {
                        if (push_ident_recv) self.checking_place_base -= 1;
                        return err;
                    };
                    if (push_ident_recv) self.checking_place_base -= 1;
                    // Only a named integer collection or an actual checked
                    // builtin window can carry this fact. Lookup order and
                    // checks against resolved function signatures stay intact.
                    if (from_window or self.canStartTextWindow(call, recv_ty)) checked_window = recv_ty;
                    if (optionInnerType(recv_ty)) |inner_ty| {
                        if (lowering_rules.isOptionQueryCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                        if (lowering_rules.isCopiedCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            if (inner_ty.* != .borrow) return TypeError.TypeMismatch;
                            return try self.makeOptionType(inner_ty.borrow);
                        }
                        if (lowering_rules.isMapCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const closure_ty = if (call.args[1].* == .closure_literal)
                                try self.checkClosureLiteralWithContext(call.args[1], scope, &.{inner_ty}, .at_most_once)
                            else
                                try self.checkExpr(call.args[1], scope);
                            if (closure_ty.* != .closure) return TypeError.TypeMismatch;
                            if (closure_ty.closure.params.len != 1) return TypeError.InvalidArgsCount;
                            if (!self.typesEqual(closure_ty.closure.params[0], inner_ty)) return TypeError.TypeMismatch;
                            return try self.makeOptionType(closure_ty.closure.ret);
                        }
                        if (lowering_rules.isAndThenCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const closure_ty = if (call.args[1].* == .closure_literal)
                                try self.checkClosureLiteralWithContext(call.args[1], scope, &.{inner_ty}, .at_most_once)
                            else
                                try self.checkExpr(call.args[1], scope);
                            if (closure_ty.* != .closure) return TypeError.TypeMismatch;
                            if (closure_ty.closure.params.len != 1) return TypeError.InvalidArgsCount;
                            if (!self.typesEqual(closure_ty.closure.params[0], inner_ty)) return TypeError.TypeMismatch;
                            if (optionInnerType(closure_ty.closure.ret) == null) return TypeError.TypeMismatch;
                            return closure_ty.closure.ret;
                        }
                        if (lowering_rules.isUnwrapCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return inner_ty;
                        }
                        if (lowering_rules.isUnwrapOrCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const default_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(inner_ty, default_ty)) return TypeError.TypeMismatch;
                            return inner_ty;
                        }
                        if (lowering_rules.isUnwrapOrElseCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const closure_ty = if (call.args[1].* == .closure_literal)
                                try self.checkClosureLiteralWithContext(call.args[1], scope, &.{}, .at_most_once)
                            else
                                try self.checkExpr(call.args[1], scope);
                            if (closure_ty.* != .closure) return TypeError.TypeMismatch;
                            if (closure_ty.closure.params.len != 0) return TypeError.InvalidArgsCount;
                            if (!self.typesEqual(inner_ty, closure_ty.closure.ret)) return TypeError.TypeMismatch;
                            return inner_ty;
                        }
                        if (lowering_rules.isUnwrapOrDefaultCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return inner_ty;
                        }
                    }

                    if (resultOkType(recv_ty)) |ok_ty| {
                        if (lowering_rules.isResultQueryCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                        if (lowering_rules.isMapCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const err_ty = resultErrType(recv_ty) orelse return TypeError.TypeMismatch;
                            const closure_ty = if (call.args[1].* == .closure_literal)
                                try self.checkClosureLiteralWithContext(call.args[1], scope, &.{ok_ty}, .at_most_once)
                            else
                                try self.checkExpr(call.args[1], scope);
                            if (closure_ty.* != .closure) return TypeError.TypeMismatch;
                            if (closure_ty.closure.params.len != 1) return TypeError.InvalidArgsCount;
                            if (!self.typesEqual(closure_ty.closure.params[0], ok_ty)) return TypeError.TypeMismatch;
                            return try self.makeResultType(closure_ty.closure.ret, err_ty);
                        }
                        if (lowering_rules.isUnwrapCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return ok_ty;
                        }
                        if (lowering_rules.isUnwrapOrCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const default_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(ok_ty, default_ty)) return TypeError.TypeMismatch;
                            return ok_ty;
                        }
                    }

                    if (isAtomicI32Type(recv_ty)) {
                        if (lowering_rules.isLoadCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const ordering_ty = try self.checkExpr(call.args[1], scope);
                            if (!isOrderingType(ordering_ty)) return TypeError.TypeMismatch;
                            return try self.makeI32Type();
                        }
                        if (lowering_rules.isStoreCall(call)) {
                            if (call.args.len != 3) return TypeError.InvalidArgsCount;
                            const value_ty = try self.checkExpr(call.args[1], scope);
                            const ordering_ty = try self.checkExpr(call.args[2], scope);
                            if (!isNumericType(value_ty) or !isOrderingType(ordering_ty)) return TypeError.TypeMismatch;
                            const ret = try self.allocator.create(ast.Type);
                            ret.* = .{ .primitive = .void_type };
                            return ret;
                        }
                        if (lowering_rules.isFetchAddCall(call)) {
                            if (call.args.len != 3) return TypeError.InvalidArgsCount;
                            const value_ty = try self.checkExpr(call.args[1], scope);
                            const ordering_ty = try self.checkExpr(call.args[2], scope);
                            if (!isNumericType(value_ty) or !isOrderingType(ordering_ty)) return TypeError.TypeMismatch;
                            return try self.makeI32Type();
                        }
                        if (lowering_rules.isCompareExchangeCall(call)) {
                            if (call.args.len != 5) return TypeError.InvalidArgsCount;
                            const expected_ty = try self.checkExpr(call.args[1], scope);
                            const new_ty = try self.checkExpr(call.args[2], scope);
                            const success_ty = try self.checkExpr(call.args[3], scope);
                            const failure_ty = try self.checkExpr(call.args[4], scope);
                            if (!isNumericType(expected_ty) or !isNumericType(new_ty) or !isOrderingType(success_ty) or !isOrderingType(failure_ty)) return TypeError.TypeMismatch;
                            const i32_ty = try self.makeI32Type();
                            return try self.makeResultType(i32_ty, i32_ty);
                        }
                    }

                    if (isAtomicUsizeType(recv_ty)) {
                        if (lowering_rules.isLoadCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const ordering_ty = try self.checkExpr(call.args[1], scope);
                            if (!isOrderingType(ordering_ty)) return TypeError.TypeMismatch;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .usize };
                            return ty;
                        }
                        if (lowering_rules.isStoreCall(call)) {
                            if (call.args.len != 3) return TypeError.InvalidArgsCount;
                            const value_ty = try self.checkExpr(call.args[1], scope);
                            const ordering_ty = try self.checkExpr(call.args[2], scope);
                            if (!isNumericType(value_ty) or !isOrderingType(ordering_ty)) return TypeError.TypeMismatch;
                            const ret = try self.allocator.create(ast.Type);
                            ret.* = .{ .primitive = .void_type };
                            return ret;
                        }
                        if (lowering_rules.isFetchAddCall(call)) {
                            if (call.args.len != 3) return TypeError.InvalidArgsCount;
                            const value_ty = try self.checkExpr(call.args[1], scope);
                            const ordering_ty = try self.checkExpr(call.args[2], scope);
                            if (!isNumericType(value_ty) or !isOrderingType(ordering_ty)) return TypeError.TypeMismatch;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .usize };
                            return ty;
                        }
                    }

                    if (cellInnerType(recv_ty)) |inner_ty| {
                        if (lowering_rules.isGetCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return inner_ty;
                        }
                        if (lowering_rules.isSetCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const value_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(inner_ty, value_ty)) {
                                self.setError("Cell::set type mismatch: cell tag={s}, value tag={s}", .{ @tagName(inner_ty.*), @tagName(value_ty.*) });
                                return TypeError.TypeMismatch;
                            }
                            const ret = try self.allocator.create(ast.Type);
                            ret.* = .{ .primitive = .void_type };
                            return ret;
                        }
                    }

                    if (refCellInnerType(recv_ty)) |inner_ty| {
                        if (std.mem.eql(u8, call.func_name, "borrow") or std.mem.eql(u8, call.func_name, "borrow_mut")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeBorrowType(inner_ty);
                        }
                    }

                    if (mutexInnerType(recv_ty)) |inner_ty| {
                        if (std.mem.eql(u8, call.func_name, "lock")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeResultType(try self.makeMutexGuardType(inner_ty), try self.makeI32Type());
                        }
                    }

                    if (rwLockInnerType(recv_ty)) |inner_ty| {
                        if (std.mem.eql(u8, call.func_name, "read")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeResultType(try self.makeRwLockReadGuardType(inner_ty), try self.makeI32Type());
                        }
                        if (std.mem.eql(u8, call.func_name, "write")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeResultType(try self.makeRwLockWriteGuardType(inner_ty), try self.makeI32Type());
                        }
                    }

                    if (isFileType(recv_ty)) {
                        if (std.mem.eql(u8, call.func_name, "as_raw_fd")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeI32Type();
                        }
                    }

                    if (isMetadataType(recv_ty)) {
                        if (std.mem.eql(u8, call.func_name, "is_file") or std.mem.eql(u8, call.func_name, "is_dir") or std.mem.eql(u8, call.func_name, "is_symlink")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                        if (std.mem.eql(u8, call.func_name, "modified_ms") or std.mem.eql(u8, call.func_name, "created_ms")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .i64 };
                            return ty;
                        }
                    }

                    if (lowering_rules.isMetadataCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        if (isStringLikeType(recv_ty)) {
                            return try self.makeResultType(try self.makeMetadataType(), try self.makeI32Type());
                        }
                    }

                    if (joinHandleInnerType(recv_ty)) |inner_ty| {
                        if (lowering_rules.isJoinCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeResultType(inner_ty, try self.makeI32Type());
                        }
                    }

                    if (senderInnerType(recv_ty)) |inner_ty| {
                        if (lowering_rules.isCloneCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return recv_ty;
                        }
                        if (lowering_rules.isSendCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            try self.checkTextMpscWord(inner_ty, "Sender.send");
                            const value_ty = try self.checkExpr(call.args[1], scope);
                            try self.checkTextMpscWord(value_ty, "Sender.send");
                            if (!self.typesEqual(inner_ty, value_ty)) return TypeError.TypeMismatch;
                            const void_ty = try self.allocator.create(ast.Type);
                            void_ty.* = .{ .primitive = .void_type };
                            return try self.makeResultType(void_ty, try self.makeI32Type());
                        }
                    }

                    if (receiverInnerType(recv_ty)) |inner_ty| {
                        if (lowering_rules.isRecvCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            try self.checkTextMpscWord(inner_ty, "Receiver.recv");
                            return try self.makeResultType(inner_ty, try self.makeI32Type());
                        }
                    }

                    if (rcInnerType(recv_ty) != null and lowering_rules.isCloneCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        return unwrappedReceiverType(recv_ty);
                    }

                    if (arcInnerType(recv_ty) != null and lowering_rules.isCloneCall(call)) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        return unwrappedReceiverType(recv_ty);
                    }
                    // DEF-deep-copy: the explicit clone surface for value
                    // types. String/Vec/GrowVec clone deeply (Vec/GrowVec
                    // clone their elements too); a user struct clones
                    // field by field through the record copy routine. A
                    // closure reaching a map/set type is rejected by name
                    // (no clone routine exists for those). A user-defined
                    // `clone` method on the struct takes precedence.
                    if (lowering_rules.isCloneCall(call) and self.methodForType(@constCast(recv_ty), "clone") == null) {
                        if (isStringType(recv_ty)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return unwrappedReceiverType(recv_ty);
                        }
                        if (lowering_rules.vecElementType(recv_ty)) |elem_ty| {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            if (self.uncloneableTypeName(elem_ty, 0)) |bad_name| {
                                self.setError("UncloneableClone: Vec elements of type `{s}` cannot be cloned: their closure contains {s}, which has no clone", .{ typeDesc(elem_ty), bad_name });
                                return TypeError.CompileError;
                            }
                            return unwrappedReceiverType(recv_ty);
                        }
                        if (lowering_rules.growVecElementType(recv_ty)) |elem_ty| {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            if (self.uncloneableTypeName(elem_ty, 0)) |bad_name| {
                                self.setError("UncloneableClone: GrowVec elements of type `{s}` cannot be cloned: their closure contains {s}, which has no clone", .{ typeDesc(elem_ty), bad_name });
                                return TypeError.CompileError;
                            }
                            return unwrappedReceiverType(recv_ty);
                        }
                        if (self.structDeclForType(@constCast(recv_ty)) != null) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            if (self.firstUncloneableField(recv_ty)) |bad_field| {
                                self.setError("UncloneableClone: struct `{s}` cannot be cloned: field `{s}` reaches {s}, which has no clone", .{ typeDesc(recv_ty), bad_field.field, bad_field.bad });
                                return TypeError.CompileError;
                            }
                            if (self.typeIsShallowCopyCallArgValue(@constCast(recv_ty), 0) and lowering_rules.shallowCopyCallArgFieldShouldRecurse(true, @constCast(recv_ty))) {
                                return unwrappedReceiverType(recv_ty);
                            }
                        }
                    }

                    // DEF-ARC-DROP (F1): count surface typing. The std
                    // macros ARC_STRONG_COUNT / ARC_WEAK_COUNT (and the
                    // Rc mirrors) existed but no call could reach them.
                    if (rcInnerType(recv_ty) != null and (lowering_rules.isStrongCountCall(call) or lowering_rules.isWeakCountCall(call))) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        return try self.makeU64Type();
                    }

                    if (arcInnerType(recv_ty) != null and (lowering_rules.isStrongCountCall(call) or lowering_rules.isWeakCountCall(call))) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        return try self.makeU64Type();
                    }

                    // P1 as_ptr: Box/Rc/Arc `.as_ptr()` is declared in
                    // std_surface.sla_meta (BOX_AS_PTR / RC_AS_PTR /
                    // ARC_AS_PTR) and both codegens lower it, but the
                    // checker had no branch for the call and fell
                    // through to "Undefined call: as_ptr".
                    if (lowering_rules.isAsPtrCall(call)) {
                        const sp_inner = boxInnerType(recv_ty) orelse rcInnerType(recv_ty) orelse arcInnerType(recv_ty);
                        if (sp_inner) |inner_ty| {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makePointerType(inner_ty);
                        }
                    }

                    if (atomicPtrInnerType(recv_ty)) |inner_ty| {
                        if (lowering_rules.isLoadCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const ordering_ty = try self.checkExpr(call.args[1], scope);
                            if (!isOrderingType(ordering_ty)) return TypeError.TypeMismatch;
                            return try self.makePointerType(inner_ty);
                        }
                    }

                    if (vecDequeElementType(recv_ty)) |elem_ty| {
                        if (std.mem.eql(u8, call.func_name, "rotate_left")) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const count_ty = try self.checkExpr(call.args[1], scope);
                            if (!isNumericType(count_ty)) return TypeError.TypeMismatch;
                            const ret = try self.allocator.create(ast.Type);
                            ret.* = .{ .primitive = .void_type };
                            return ret;
                        }
                        if (lowering_rules.isPushBackCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const value_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(elem_ty, value_ty)) return TypeError.TypeMismatch;
                            // DEF-VECDEQUE-PUSH-CONSUME (registered probe
                            // p11, confirmed 2026-11-06): mirror the Vec
                            // push discipline — push_back MOVES a
                            // non-copy element into the deque (the
                            // emitters materialize an owned record for
                            // it), so record the consumption here; a
                            // copy-like element stays live and is copied
                            // by the emitters. Without this the same
                            // owned binding could be pushed twice,
                            // leaving two deque slots owning one value.
                            try self.checkArenaMoveArg(call.args[1], value_ty, scope, "push_back", self.arenaPlaceDomainOf(call.args[0], scope));
                            if (call.args[1].* == .identifier and value_ty.* != .infer) {
                                const copy_like = self.typeIsCopyValue(value_ty) or self.typeIsShallowCopyCallArgValue(value_ty, 0);
                                if (copy_like) {
                                    if (self.uncloneableTypeName(value_ty, 0)) |bad_name| {
                                        self.setError("UncloneableCopy: element of type `{s}` pushed here must be copied because the source stays live, but its closure contains {s}, which has no clone - move an owned value into the container instead, or keep the {s} outside the copied value", .{ typeDesc(value_ty), bad_name, bad_name });
                                        return TypeError.CompileError;
                                    }
                                } else if (lowering_rules.vecElementPushTransfersOwnership(value_ty, copy_like)) {
                                    const self_push = if (rootIdentifier(call.args[0])) |recv_name| std.mem.eql(u8, recv_name, call.args[1].identifier) else false;
                                    if (!self_push) {
                                        if (scope.lookup(call.args[1].identifier)) |sym| {
                                            if (!sym.is_const and sym.state == .active and sym.borrow_source == null) {
                                                try self.consumeBinding(scope, call.args[1].identifier, sym, "push_back element argument");
                                                sym.consumed_by_call = "push_back";
                                            }
                                        }
                                    }
                                }
                            }
                            if (elem_ty.* == .infer) {
                                if (rootIdentifier(call.args[0])) |recv_name| {
                                    if (scope.lookup(recv_name)) |sym| {
                                        const concrete_ty = try self.makeVecDequeType(value_ty);
                                        sym.ty = concrete_ty;
                                        self.expr_types.put(call.args[0], concrete_ty) catch return TypeError.OutOfMemory;
                                        try self.refreshInferredPlaceTypes(recv_name, scope);
                                    }
                                }
                            }
                            const ret = try self.allocator.create(ast.Type);
                            ret.* = .{ .primitive = .void_type };
                            return ret;
                        }
                        if (lowering_rules.isPopFrontCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            if (elem_ty.* == .infer) return TypeError.TypeMismatch;
                            return try self.makeOptionType(elem_ty);
                        }
                    }

                    if (arrayType(recv_ty)) |arr| {
                        if (lowering_rules.isAsPtrCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makePointerType(arr.elem);
                        }
                        if (std.mem.eql(u8, call.func_name, "fill")) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const value_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(arr.elem, value_ty)) return TypeError.TypeMismatch;
                            const ret = try self.allocator.create(ast.Type);
                            ret.* = .{ .primitive = .void_type };
                            return ret;
                        }
                    }

                    if (isStringLikeType(recv_ty)) {
                        if (lowering_rules.isAsPtrCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makePointerType(try self.makeU8Type());
                        }
                        if (std.mem.eql(u8, call.func_name, "as_bytes") or std.mem.eql(u8, call.func_name, "bytes")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeSliceType(try self.makeU8Type());
                        }
                        if (std.mem.eql(u8, call.func_name, "try_exists") or
                            std.mem.eql(u8, call.func_name, "is_file") or
                            std.mem.eql(u8, call.func_name, "is_dir") or
                            std.mem.eql(u8, call.func_name, "is_symlink"))
                        {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                    }

                    if (sliceElementType(recv_ty)) |elem_ty| {
                        if (lowering_rules.isAsPtrCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makePointerType(elem_ty);
                        }
                    }

                    if (recv_ty.* == .pointer and std.mem.eql(u8, call.func_name, "add")) {
                        if (call.args.len != 2) return TypeError.InvalidArgsCount;
                        const index_ty = try self.checkExpr(call.args[1], scope);
                        if (!isAnyIntegerType(index_ty)) return TypeError.TypeMismatch;
                        return recv_ty;
                    }

                    if (hashMapTypes(recv_ty)) |hm| {
                        if (lowering_rules.isInsertCall(call)) {
                            if (call.args.len != 3) return TypeError.InvalidArgsCount;
                            const key_ty = try self.refineStringLiteralArg(call.args[1], try self.checkExpr(call.args[1], scope), hm.key);
                            const value_ty = try self.refineStringLiteralArg(call.args[2], try self.checkExpr(call.args[2], scope), hm.value);
                            if (!self.typesEqual(hm.key, key_ty) or !self.typesEqual(hm.value, value_ty)) return TypeError.TypeMismatch;
                            if (rootIdentifier(call.args[0])) |recv_name| {
                                if (scope.lookup(recv_name)) |sym| {
                                    if (hm.key.* == .infer or hm.value.* == .infer) {
                                        const concrete_ty = try self.makeHashMapType(key_ty, value_ty);
                                        sym.ty = concrete_ty;
                                        self.expr_types.put(call.args[0], concrete_ty) catch return TypeError.OutOfMemory;
                                        try self.refreshInferredPlaceTypes(recv_name, scope);
                                    }
                                }
                            }
                            try self.consumeInsertArgIfMoved(scope, call.args[0], call.args[1], key_ty);
                            try self.consumeInsertArgIfMoved(scope, call.args[0], call.args[2], value_ty);
                            return try self.makeOptionType(value_ty);
                        }
                        if (lowering_rules.isGetCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.refineStringLiteralArg(call.args[1], try self.checkExpr(call.args[1], scope), hm.key);
                            if (!self.typesEqual(hm.key, key_ty)) return TypeError.TypeMismatch;
                            return try self.makeOptionType(try self.makeBorrowType(hm.value));
                        }
                        if (lowering_rules.isClearCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            _ = try self.checkExpr(call.args[0], scope);
                            const void_ty = try self.allocator.create(ast.Type);
                            void_ty.* = .{ .primitive = .void_type };
                            return void_ty;
                        }
                        // P1 HashMap surface: contains_key / remove / del /
                        // keys / values (SA-level exports exist in
                        // sa_std/hashmap.sa; the SLA method face was missing).
                        if (std.mem.eql(u8, call.func_name, "contains_key")) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.refineStringLiteralArg(call.args[1], try self.checkExpr(call.args[1], scope), hm.key);
                            if (!self.typesEqual(hm.key, key_ty)) return TypeError.TypeMismatch;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                        if (std.mem.eql(u8, call.func_name, "remove") or std.mem.eql(u8, call.func_name, "del")) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.refineStringLiteralArg(call.args[1], try self.checkExpr(call.args[1], scope), hm.key);
                            if (!self.typesEqual(hm.key, key_ty)) return TypeError.TypeMismatch;
                            return try self.makeOptionType(hm.value);
                        }
                        if (std.mem.eql(u8, call.func_name, "keys")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeVecType(hm.key);
                        }
                        if (std.mem.eql(u8, call.func_name, "values")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeVecType(hm.value);
                        }
                    }

                    if (hashSetTypes(recv_ty)) |hs| {
                        if (lowering_rules.isInsertCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.refineStringLiteralArg(call.args[1], try self.checkExpr(call.args[1], scope), hs.key);
                            if (!self.typesEqual(hs.key, key_ty)) return TypeError.TypeMismatch;
                            if (rootIdentifier(call.args[0])) |recv_name| {
                                if (scope.lookup(recv_name)) |sym| {
                                    if (hs.key.* == .infer) {
                                        const concrete_ty = try self.makeHashSetType(key_ty);
                                        sym.ty = concrete_ty;
                                        self.expr_types.put(call.args[0], concrete_ty) catch return TypeError.OutOfMemory;
                                        try self.refreshInferredPlaceTypes(recv_name, scope);
                                    }
                                }
                            }
                            try self.consumeInsertArgIfMoved(scope, call.args[0], call.args[1], key_ty);
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                        if (lowering_rules.isContainsCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.refineStringLiteralArg(call.args[1], try self.checkExpr(call.args[1], scope), hs.key);
                            if (!self.typesEqual(hs.key, key_ty)) return TypeError.TypeMismatch;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                        // P1 HashSet surface: remove (bool) / union (new set).
                        if (std.mem.eql(u8, call.func_name, "remove")) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.refineStringLiteralArg(call.args[1], try self.checkExpr(call.args[1], scope), hs.key);
                            if (!self.typesEqual(hs.key, key_ty)) return TypeError.TypeMismatch;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                        if (std.mem.eql(u8, call.func_name, "union")) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const other_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(recv_ty, other_ty)) return TypeError.TypeMismatch;
                            return recv_ty;
                        }
                    }

                    if (btreeMapTypes(recv_ty)) |bm| {
                        if (lowering_rules.isInsertCall(call)) {
                            if (call.args.len != 3) return TypeError.InvalidArgsCount;
                            const key_ty = try self.checkExpr(call.args[1], scope);
                            const value_ty = try self.checkExpr(call.args[2], scope);
                            if (!self.typesEqual(bm.key, key_ty) or !self.typesEqual(bm.value, value_ty)) return TypeError.TypeMismatch;
                            if (!self.btreeSetKeySupported(key_ty)) return TypeError.TypeMismatch;
                            if (rootIdentifier(call.args[0])) |recv_name| {
                                if (scope.lookup(recv_name)) |sym| {
                                    if (bm.key.* == .infer or bm.value.* == .infer) {
                                        const concrete_ty = try self.makeBTreeMapType(key_ty, value_ty);
                                        sym.ty = concrete_ty;
                                        self.expr_types.put(call.args[0], concrete_ty) catch return TypeError.OutOfMemory;
                                        try self.refreshInferredPlaceTypes(recv_name, scope);
                                    }
                                }
                            }
                            try self.consumeInsertArgIfMoved(scope, call.args[0], call.args[1], key_ty);
                            try self.consumeInsertArgIfMoved(scope, call.args[0], call.args[2], value_ty);
                            return try self.makeOptionType(value_ty);
                        }
                        if (lowering_rules.isGetCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(bm.key, key_ty)) return TypeError.TypeMismatch;
                            if (!self.btreeSetKeySupported(key_ty)) return TypeError.TypeMismatch;
                            return try self.makeOptionType(try self.makeBorrowType(bm.value));
                        }
                        if (lowering_rules.isClearCall(call)) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            _ = try self.checkExpr(call.args[0], scope);
                            const void_ty = try self.allocator.create(ast.Type);
                            void_ty.* = .{ .primitive = .void_type };
                            return void_ty;
                        }
                        // P1 BTreeMap surface: remove / keys.
                        if (std.mem.eql(u8, call.func_name, "remove")) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(bm.key, key_ty)) return TypeError.TypeMismatch;
                            if (!self.btreeSetKeySupported(key_ty)) return TypeError.TypeMismatch;
                            return try self.makeOptionType(bm.value);
                        }
                        if (std.mem.eql(u8, call.func_name, "keys")) {
                            if (call.args.len != 1) return TypeError.InvalidArgsCount;
                            return try self.makeVecType(bm.key);
                        }
                    }

                    if (btreeSetTypes(recv_ty)) |bs| {
                        if (lowering_rules.isInsertCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(bs.key, key_ty)) return TypeError.TypeMismatch;
                            if (!self.btreeSetKeySupported(key_ty)) return TypeError.TypeMismatch;
                            if (rootIdentifier(call.args[0])) |recv_name| {
                                if (scope.lookup(recv_name)) |sym| {
                                    if (bs.key.* == .infer) {
                                        const concrete_ty = try self.makeBTreeSetType(key_ty);
                                        sym.ty = concrete_ty;
                                        self.expr_types.put(call.args[0], concrete_ty) catch return TypeError.OutOfMemory;
                                        try self.refreshInferredPlaceTypes(recv_name, scope);
                                    }
                                }
                            }
                            try self.consumeInsertArgIfMoved(scope, call.args[0], call.args[1], key_ty);
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                        if (lowering_rules.isContainsCall(call)) {
                            if (call.args.len != 2) return TypeError.InvalidArgsCount;
                            const key_ty = try self.checkExpr(call.args[1], scope);
                            if (!self.typesEqual(bs.key, key_ty)) return TypeError.TypeMismatch;
                            if (!self.btreeSetKeySupported(key_ty)) return TypeError.TypeMismatch;
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .boolean };
                            return ty;
                        }
                    }

                    if (dynDispatchTraitName(recv_ty)) |trait_name| {
                        if (self.findTraitMethod(trait_name, call.func_name)) |method| {
                            if (method.params.len != call.args.len) return TypeError.InvalidArgsCount;
                            for (method.params[1..], call.args[1..]) |param, arg| {
                                const arg_ty = try self.checkExpr(arg, scope);
                                if (!self.typesEqual(param.ty, unwrapBorrowForCallArg(arg, arg_ty))) {
                                    self.setError("dyn method {s} argument mismatch: param tag={s}, arg tag={s}", .{ call.func_name, @tagName(param.ty.*), @tagName(arg_ty.*) });
                                    return TypeError.TypeMismatch;
                                }
                            }
                            self.dyn_call_traits.put(expr, trait_name) catch return TypeError.OutOfMemory;
                            return method.ret_ty;
                        }
                    }
                }

                if (std.mem.eql(u8, call.func_name, "push")) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    // 50156 A2: same place-base suppression as the
                    // generic receiver check for identifier receivers,
                    // so this re-check does not re-trip the
                    // whole-owner guard the write must bypass.
                    if (push_ident_recv) self.checking_place_base += 1;
                    const recv_ty = self.checkExpr(call.args[0], scope) catch |err| {
                        if (push_ident_recv) self.checking_place_base -= 1;
                        return err;
                    };
                    if (push_ident_recv) self.checking_place_base -= 1;
                    const elem_ty = lowering_rules.vecLikeElementType(recv_ty) orelse return TypeError.TypeMismatch;
                    const arg_ty = try self.checkExpr(call.args[1], scope);
                    if (!self.typesEqual(elem_ty, arg_ty)) return TypeError.TypeMismatch;
                    // F2-A C1: escape route 3, container fast path -
                    // pushing an arena-owned element into a receiver
                    // outside its domain moves it out of the arena;
                    // a same-domain receiver keeps it inside.
                    try self.checkArenaMoveArg(call.args[1], arg_ty, scope, "push", self.arenaPlaceDomainOf(call.args[0], scope));
                    // DEF-deep-copy follow-up (push consume): the
                    // emitters' push contract copies copy-like elements
                    // (vecElementPushTransfersOwnership == false; the
                    // binding stays live, the copy is materialized by
                    // pushArgCopyMaterialization) but MOVES every other
                    // owned element into the container. This branch
                    // never recorded the move, so a String/Vec element
                    // binding could be pushed twice or used after the
                    // push: the SA referee caught the text route while
                    // SAB produced binaries that aborted or segfaulted
                    // on the double ownership. Record the consumption
                    // with consumeCallArgIfMoved's discipline (a
                    // loop-carried consumption is reported by
                    // consumeBinding as LoopConditionalConsume, not
                    // left for the referee's PhiStateConflict).
                    if (call.args[1].* == .identifier and arg_ty.* != .infer) {
                        const copy_like = self.typeIsCopyValue(arg_ty) or self.typeIsShallowCopyCallArgValue(arg_ty, 0);
                        if (copy_like) {
                            if (self.uncloneableTypeName(arg_ty, 0)) |bad_name| {
                                self.setError("UncloneableCopy: element of type `{s}` pushed here must be copied because the source stays live, but its closure contains {s}, which has no clone - move an owned value into the container instead, or keep the {s} outside the copied value", .{ typeDesc(arg_ty), bad_name, bad_name });
                                return TypeError.CompileError;
                            }
                        } else if (lowering_rules.vecElementPushTransfersOwnership(arg_ty, copy_like)) {
                            const self_push = if (rootIdentifier(call.args[0])) |recv_name| std.mem.eql(u8, recv_name, call.args[1].identifier) else false;
                            if (!self_push) {
                                if (scope.lookup(call.args[1].identifier)) |sym| {
                                    if (!sym.is_const and sym.state == .active and sym.borrow_source == null) {
                                        try self.consumeBinding(scope, call.args[1].identifier, sym, "push element argument");
                                        sym.consumed_by_call = "push";
                                    }
                                }
                            }
                        }
                    }
                    if (elem_ty.* == .infer) {
                        if (rootIdentifier(call.args[0])) |recv_name| {
                            if (scope.lookup(recv_name)) |sym| {
                                const concrete_ty = if (lowering_rules.growVecElementType(recv_ty) != null)
                                    try self.makeGrowVecType(arg_ty)
                                else
                                    try self.makeVecType(arg_ty);
                                sym.ty = concrete_ty;
                                self.expr_types.put(call.args[0], concrete_ty) catch return TypeError.OutOfMemory;
                                try self.refreshInferredPlaceTypes(recv_name, scope);
                            }
                        }
                    }
                    const ret = try self.allocator.create(ast.Type);
                    ret.* = .{ .primitive = .void_type };
                    return ret;
                }

                if (std.mem.eql(u8, call.func_name, "pop")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const recv_ty = try self.checkExpr(call.args[0], scope);
                    const elem_ty = vecElementType(recv_ty) orelse return TypeError.TypeMismatch;
                    if (elem_ty.* == .infer) return TypeError.TypeMismatch;
                    return try self.makeOptionType(elem_ty);
                }

                if (std.mem.eql(u8, call.func_name, "reserve") and call.args.len >= 1) {
                    const recv_ty = try self.checkExpr(call.args[0], scope);
                    if (vecElementType(recv_ty) != null) {
                        if (call.args.len != 2) return TypeError.InvalidArgsCount;
                        const additional_ty = try self.checkExpr(call.args[1], scope);
                        if (!isNumericType(additional_ty)) return TypeError.TypeMismatch;
                        const ret = try self.allocator.create(ast.Type);
                        ret.* = .{ .primitive = .void_type };
                        return ret;
                    }
                    // Non-Vec receiver: fall through so a user-defined
                    // `reserve` method still resolves below.
                }

                if (lowering_rules.isRemoveCall(call)) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const recv_ty = try self.checkExpr(call.args[0], scope);
                    const elem_ty = vecElementType(recv_ty) orelse return TypeError.TypeMismatch;
                    const index_ty = try self.checkExpr(call.args[1], scope);
                    if (!isNumericType(index_ty)) return TypeError.TypeMismatch;
                    if (elem_ty.* == .infer) return TypeError.TypeMismatch;
                    return elem_ty;
                }

                // 1. Check Sla internal function calls
                const method_match = blk: {
                    if (call.args.len == 0) break :blk null;
                    const recv_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    const curr = lowering_rules.peelBorrowPointerType(recv_ty);
                    if (curr.* != .user_defined) break :blk null;
                    var method_buf: [256]u8 = undefined;
                    break :blk std.fmt.bufPrint(&method_buf, "{s}_{s}", .{ curr.user_defined.name, call.func_name }) catch null;
                };

                if (method_match) |method_name| {
                    if (self.funcs.get(method_name)) |func| {
                        try self.checkCallArgsAgainstFunc(func, call.args, scope, call.func_name, true);
                        const resolved = std.fmt.allocPrint(self.allocator, "{s}", .{method_name}) catch return TypeError.OutOfMemory;
                        self.resolved_call_symbols.put(expr, resolved) catch return TypeError.OutOfMemory;
                        if (func.is_async) {
                            return try self.makeFutureType(func.ret_ty);
                        }
                        return func.ret_ty;
                    }
                    if (self.imported_function_signatures.get(method_name)) |signature| {
                        try self.checkCallArgsAgainstSignature(signature.params, call.args, scope, call.func_name, true, signature.is_variadic);
                        const resolved = std.fmt.allocPrint(self.allocator, "{s}", .{method_name}) catch return TypeError.OutOfMemory;
                        self.resolved_call_symbols.put(expr, resolved) catch return TypeError.OutOfMemory;
                        if (signature.is_async) return try self.makeFutureType(signature.ret_ty);
                        return signature.ret_ty;
                    }
                }

                if (call.args.len > 0) {
                    const recv_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    if (concreteTypeName(recv_ty)) |type_name| {
                        if (try self.resolveTraitMethodSymbolForType(type_name, null, call.func_name, call.args.len)) |symbol| {
                            if (try self.checkStaticCallBySymbol(expr, symbol, call.args, scope, call.func_name, true)) |ret_ty| return ret_ty;
                            return TypeError.UndefinedVariable;
                        }
                    }
                }

                // DEF-E0: `using` static extension resolution. Fixed
                // resolution order: inherent impl methods (method_match
                // above) -> trait methods -> using extensions -> the
                // "Undefined call" fallback at the bottom of this branch.
                // Only attempted when a `using` module is in scope, so
                // programs without `using` see no behavior change.
                // Associated calls (`Type::name(...)`) are excluded:
                // routing those through `using` is a separate feature
                // (static extension members), not part of this fix.
                if (call.associated_target == null and call.args.len > 0 and call.args[0].* != .move_expr) {
                    var using_mods = self.currentUsingModules(scope);
                    const has_using = using_mods.items.len > 0;
                    using_mods.deinit();
                    if (has_using) {
                        const recv_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                        if (try self.resolveUsingMethodSymbolForType(scope, recv_ty, call.func_name, call.args.len)) |symbol| {
                            if (try self.checkUsingExtensionCall(expr, symbol, call, scope)) |ret_ty| return ret_ty;
                            return TypeError.UndefinedVariable;
                        }
                    }
                }

                if (lowering_rules.isIterOrIntoIterCall(call)) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    if (arrayType(target_ty) == null and vecElementType(target_ty) == null and lowering_rules.growVecElementType(target_ty) == null and sliceElementType(target_ty) == null) return TypeError.TypeMismatch;
                    if (plain_window) |out| out.* = checked_window != null and call.associated_target == null and
                        call.generics.len == 0 and lowering_rules.isIterCall(call);
                    return target_ty;
                }

                // P1 iter adapters: rev / skip / take are stage calls on an
                // iterator receiver; the checked type stays the source
                // collection type (the codegens reduce the chain to a
                // (start, step, count) window over the source), so chained
                // and held forms compose with sum/fold and with each other.
                if (std.mem.eql(u8, call.func_name, "rev")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    if (arrayType(target_ty) == null and vecElementType(target_ty) == null and lowering_rules.growVecElementType(target_ty) == null and sliceElementType(target_ty) == null) return TypeError.TypeMismatch;
                    if (plain_window) |out| out.* = checked_window != null and call.associated_target == null and
                        call.generics.len == 0;
                    return target_ty;
                }

                if (std.mem.eql(u8, call.func_name, "skip") or std.mem.eql(u8, call.func_name, "take")) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    if (arrayType(target_ty) == null and vecElementType(target_ty) == null and lowering_rules.growVecElementType(target_ty) == null and sliceElementType(target_ty) == null) return TypeError.TypeMismatch;
                    const count_ty = try self.checkExpr(call.args[1], scope);
                    if (!isAnyIntegerType(count_ty)) return TypeError.TypeMismatch;
                    if (plain_window) |out| out.* = checked_window != null and call.associated_target == null and
                        call.generics.len == 0 and call.args[1].* == .literal and call.args[1].literal == .int_val;
                    return target_ty;
                }

                if (std.mem.eql(u8, call.func_name, "count")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    if (iterableElementType(target_ty) == null) return TypeError.TypeMismatch;
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .primitive = .u64 };
                    return ty;
                }

                if (std.mem.eql(u8, call.func_name, "find")) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    const elem_ty = iterableElementType(target_ty) orelse return TypeError.TypeMismatch;
                    const closure_ty = if (call.args[1].* == .closure_literal)
                        try self.checkClosureLiteralWithContext(call.args[1], scope, &.{elem_ty}, .per_element)
                    else
                        try self.checkExpr(call.args[1], scope);
                    if (closure_ty.* != .closure) return TypeError.TypeMismatch;
                    try self.checkTextClosureUse(closure_ty, call.func_name, true);
                    if (closure_ty.closure.params.len != 1) return TypeError.InvalidArgsCount;
                    if (!self.typesEqual(closure_ty.closure.params[0], elem_ty)) return TypeError.TypeMismatch;
                    if (closure_ty.closure.ret.* != .primitive or closure_ty.closure.ret.primitive != .boolean) return TypeError.TypeMismatch;
                    return try self.makeOptionType(elem_ty);
                }

                if (std.mem.eql(u8, call.func_name, "max")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    const elem_ty = iterableElementType(target_ty) orelse return TypeError.TypeMismatch;
                    if (!isNumericType(elem_ty)) {
                        self.setError("iter max: element type must be numeric (float max is loudly unsupported), got {s}", .{typeDesc(elem_ty)});
                        return TypeError.TypeMismatch;
                    }
                    return try self.makeOptionType(elem_ty);
                }

                if (lowering_rules.isCopiedCall(call)) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    if (arrayType(target_ty) == null and vecElementType(target_ty) == null and lowering_rules.growVecElementType(target_ty) == null and sliceElementType(target_ty) == null) return TypeError.TypeMismatch;
                    return target_ty;
                }

                if (std.mem.eql(u8, call.func_name, "collect")) {
                    if (call.args.len != 1 or call.generics.len != 1) return TypeError.InvalidArgsCount;
                    // P1: collect<Vec<T>> collects into a fresh Vec of the
                    // iterator's element type; the String target keeps its
                    // historical u8-only form below.
                    if (call.generics[0].* == .user_defined and std.mem.eql(u8, call.generics[0].user_defined.name, "Vec")) {
                        const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                        const elem_ty = iterableElementType(target_ty) orelse return TypeError.TypeMismatch;
                        if (call.generics[0].user_defined.generics.len != 1) return TypeError.TypeMismatch;
                        if (!self.typesEqual(call.generics[0].user_defined.generics[0], elem_ty)) return TypeError.TypeMismatch;
                        return call.generics[0];
                    }
                    if (!isStringType(call.generics[0])) return TypeError.TypeMismatch;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    const elem_ty = iterableElementType(target_ty) orelse return TypeError.TypeMismatch;
                    if (!isPrimitiveType(elem_ty, .u8)) return TypeError.TypeMismatch;
                    return try self.makeStringType();
                }

                if (lowering_rules.isJoinCall(call)) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    const elem_ty = iterableElementType(target_ty) orelse return TypeError.TypeMismatch;
                    if (!isStringLikeType(elem_ty) and !isStringType(elem_ty)) return TypeError.TypeMismatch;
                    const sep_ty = try self.checkExpr(call.args[1], scope);
                    if (!isStringLikeType(sep_ty) and !isStringType(sep_ty)) return TypeError.TypeMismatch;
                    return try self.makeStringType();
                }

                if (lowering_rules.isMapCall(call)) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const source_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    const elem_ty = if (arrayType(source_ty)) |arr| arr.elem else lowering_rules.vecLikeElementType(source_ty) orelse return TypeError.TypeMismatch;
                    const closure_ty = if (call.args[1].* == .closure_literal)
                        try self.checkClosureLiteralWithContext(call.args[1], scope, &.{elem_ty}, .per_element)
                    else
                        try self.checkExpr(call.args[1], scope);
                    if (closure_ty.* != .closure) return TypeError.TypeMismatch;
                    try self.checkTextClosureUse(closure_ty, call.func_name, true);
                    if (closure_ty.closure.params.len != 1) return TypeError.InvalidArgsCount;
                    if (!self.typesEqual(closure_ty.closure.params[0], elem_ty)) return TypeError.TypeMismatch;
                    if (arrayType(source_ty)) |arr| {
                        const ty = try self.allocator.create(ast.Type);
                        ty.* = .{ .array = .{ .elem = closure_ty.closure.ret, .len = arr.len } };
                        return ty;
                    }
                    const generics = try self.allocator.alloc(*ast.Type, 1);
                    generics[0] = closure_ty.closure.ret;
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .user_defined = .{ .name = "Vec", .generics = generics } };
                    return ty;
                }

                if (std.mem.eql(u8, call.func_name, "filter")) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    const source_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    const elem_ty = if (arrayType(source_ty)) |arr| arr.elem else lowering_rules.vecLikeElementType(source_ty) orelse return TypeError.TypeMismatch;
                    const closure_ty = if (call.args[1].* == .closure_literal)
                        try self.checkClosureLiteralWithContext(call.args[1], scope, &.{elem_ty}, .per_element)
                    else
                        try self.checkExpr(call.args[1], scope);
                    if (closure_ty.* != .closure) return TypeError.TypeMismatch;
                    try self.checkTextClosureUse(closure_ty, call.func_name, true);
                    if (closure_ty.closure.params.len != 1) return TypeError.InvalidArgsCount;
                    if (!self.typesEqual(closure_ty.closure.params[0], elem_ty)) return TypeError.TypeMismatch;
                    if (closure_ty.closure.ret.* != .primitive or closure_ty.closure.ret.primitive != .boolean) return TypeError.TypeMismatch;
                    return source_ty;
                }

                if (std.mem.eql(u8, call.func_name, "fold")) {
                    if (call.args.len != 3) return TypeError.InvalidArgsCount;
                    const source_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    const elem_ty = if (arrayType(source_ty)) |arr| arr.elem else lowering_rules.vecLikeElementType(source_ty) orelse return TypeError.TypeMismatch;
                    const init_ty = try self.checkExpr(call.args[1], scope);
                    const closure_ty = if (call.args[2].* == .closure_literal)
                        try self.checkClosureLiteralWithContext(call.args[2], scope, &.{ init_ty, elem_ty }, .per_element)
                    else
                        try self.checkExpr(call.args[2], scope);
                    if (closure_ty.* != .closure) return TypeError.TypeMismatch;
                    try self.checkTextClosureUse(closure_ty, call.func_name, true);
                    if (closure_ty.closure.params.len != 2) return TypeError.InvalidArgsCount;
                    const acc_ty = closure_ty.closure.params[0];
                    if (!self.typesEqual(acc_ty, init_ty)) return TypeError.TypeMismatch;
                    if (!self.typesEqual(closure_ty.closure.params[1], elem_ty)) return TypeError.TypeMismatch;
                    if (!self.typesEqual(closure_ty.closure.ret, acc_ty)) return TypeError.TypeMismatch;
                    return acc_ty;
                }

                if (std.mem.eql(u8, call.func_name, "sum")) {
                    if (call.args.len != 1) return TypeError.InvalidArgsCount;
                    const target_ty = checked_window orelse try self.checkExpr(call.args[0], scope);
                    if (arrayType(target_ty)) |arr| {
                        const ret = try self.allocator.create(ast.Type);
                        ret.* = arr.elem.*;
                        return ret;
                    }
                    if (sliceElementType(target_ty)) |elem_ty| {
                        return elem_ty;
                    }
                    if (vecElementType(target_ty)) |elem_ty| {
                        return elem_ty;
                    }
                    if (lowering_rules.growVecElementType(target_ty)) |elem_ty| {
                        return elem_ty;
                    }
                    return TypeError.TypeMismatch;
                }

                // E_res: __slice_view(data_ptr, len) materializes a
                // non-escaping Slice<u8> view of an owner's buffer.
                // The data pointer is the result of a borrow-return
                // extern (`_data`/`_ptr`); the view's origin is the
                // owner place behind that call (or behind a plain
                // place argument). Both arguments are checked inside
                // the production, so the inner data/len calls do not
                // invalidate the view they create.
                if (std.mem.eql(u8, call.func_name, "__slice_view") and call.associated_target == null) {
                    if (call.args.len != 2) return TypeError.InvalidArgsCount;
                    self.slice_production_depth += 1;
                    const p_ty = try self.checkExpr(call.args[0], scope);
                    const n_ty = try self.checkExpr(call.args[1], scope);
                    self.slice_production_depth -= 1;
                    if (!(p_ty.* == .pointer or p_ty.* == .borrow or (p_ty.* == .primitive and p_ty.primitive == .raw_ptr))) {
                        self.setError("__slice_view: the data argument must be a raw pointer (the result of a `_data`/`_ptr` borrow extern), got {s}", .{typeDesc(p_ty)});
                        return TypeError.TypeMismatch;
                    }
                    if (!isNumericType(n_ty)) {
                        self.setError("__slice_view: the length argument must be an integer, got {s}", .{typeDesc(n_ty)});
                        return TypeError.TypeMismatch;
                    }
                    const origin = self.sliceViewOriginOf(call.args[0]) orelse {
                        self.setError("BorrowOriginNotABinding: __slice_view's data argument must borrow from an identifiable owner binding", .{});
                        return TypeError.BorrowOriginNotABinding;
                    };
                    try self.expr_view_origin.put(expr, origin);
                    const elem = try self.allocator.create(ast.Type);
                    elem.* = .{ .primitive = .u8 };
                    return try self.makeSliceType(elem);
                }

                // 2. Check FFI functions (validation shared with the
                // overload resolver's extern-contract winners).
                if (self.extern_funcs.get(call.func_name)) |ext| {
                    return try self.checkExternContractCall(ext, call, scope);
                }

                // 3. Check if it's a built-in: stack_alloc, panic
                if (std.mem.eql(u8, call.func_name, "stack_alloc") or
                    lowering_rules.isPanicBuiltinName(call.func_name))
                {
                    for (call.args) |arg| {
                        _ = try self.checkExpr(arg, scope);
                    }
                    const ret = try self.allocator.create(ast.Type);
                    ret.* = .{ .primitive = if (std.mem.eql(u8, call.func_name, "stack_alloc")) .raw_ptr else .void_type };
                    return ret;
                }

                // 4. Check user-defined macro calls
                if (self.macros.get(call.func_name)) |mac| {
                    // J-4 (leading_output_convention, Jev
                    // slasl_macro_ruling j4): a user macro with exactly
                    // one leading output parameter (the same name rule
                    // as imported SA macros) may be called with the
                    // output argument omitted; the call is then an
                    // expression whose type is the output parameter's
                    // declared type (J-3). Full-arity calls keep the
                    // statement form and return void.
                    const param_offset = userMacroOffset(mac, call.args.len) catch |err| {
                        self.setError("macro {s} expects {} args, got {}", .{ call.func_name, mac.params.len, call.args.len });
                        return err;
                    };
                    var expr_output_ty: ?*ast.Type = null;
                    if (param_offset == 1) {
                        expr_output_ty = mac.declaredParamType(0) orelse {
                            self.setError("MacroExpressionOutputUntyped: macro `{s}` is used as an expression, so its leading output parameter `{s}` must declare a type (J-3 typed macro parameters)", .{ call.func_name, mac.params[0] });
                            return TypeError.TypeMismatch;
                        };
                        if (self.check_text_outputs) try self.planTextMacroOutput(mac, expr_output_ty.?, null);
                    }
                    const effects = try self.allocator.alloc(control_flow_rules.MacroParamConsumption, call.args.len);
                    defer self.allocator.free(effects);
                    for (effects, param_offset..) |*effect, index| effect.* = try self.macroParamConsumption(mac, index);
                    const move_start = self.pending_field_moves.items.len;
                    errdefer self.pending_field_moves.shrinkRetainingCapacity(move_start);
                    try self.checkCallArgPlaceOverlaps(null, call.args, scope, call.func_name, null, 0, effects);
                    var arg_types = std.array_list.Managed(*ast.Type).init(self.allocator);
                    defer arg_types.deinit();
                    for (call.args) |arg| {
                        try arg_types.append(try self.checkExpr(arg, scope));
                    }
                    try self.flushFieldMoves(move_start); // SEG93: commit staged field moves
                    // J-3 (typed_macro_params): an argument bound to a
                    // parameter with a declared type must match that
                    // type, under the same compatibility rule as plain
                    // function call arguments.
                    for (call.args, arg_types.items, 0..) |arg, arg_ty, arg_index| {
                        const param_index = arg_index + param_offset;
                        if (mac.declaredParamType(param_index)) |declared_ty| {
                            if (!self.plainCallArgMatches(declared_ty, arg, arg_ty)) {
                                self.setError("TypeMismatch in call to macro `{s}`: parameter `{s}` is declared {s} but the argument has type {s}", .{ call.func_name, mac.params[param_index], typeDesc(declared_ty), typeDesc(arg_ty) });
                                return TypeError.TypeMismatch;
                            }
                        }
                    }
                    var propagated_args = std.StringHashMap(void).init(self.allocator);
                    defer propagated_args.deinit();
                    const has_macro_try = try self.macroHasTry(mac);
                    for (call.args, 0..) |arg, arg_index| {
                        const index = arg_index + param_offset;
                        if (!try self.macroParamIsTrySource(mac, index)) continue;
                        if (rootIdentifier(arg)) |name| try propagated_args.put(name, {});
                    }
                    if (has_macro_try) {
                        var cleanup = std.array_list.Managed([]const u8).init(self.allocator);
                        errdefer cleanup.deinit();
                        var current: ?*Scope = scope;
                        while (current) |frame| {
                            for (frame.symbols.values()) |*sym| {
                                if ((sym.state != .active and !sym.match_shell_cleanup) or isInternalSymbol(sym.name) or propagated_args.contains(sym.name)) continue;
                                try cleanup.append(sym.name);
                            }
                            current = frame.parent;
                        }
                        try self.macro_call_try_cleanups.put(&expr.call_expr, cleanup);
                    }
                    for (call.args, 0..) |arg, arg_index| {
                        const index = arg_index + param_offset;
                        const consumption = effects[arg_index];
                        if (consumption == .never) continue;
                        if (consumption == .conditional) {
                            self.setError("MacroConditionalConsume: macro `{s}` consumes parameter `{s}` only on some control-flow paths", .{ call.func_name, mac.params[index] });
                            return TypeError.CompileError;
                        }
                        if (arg.* != .identifier) continue;
                        const sym = scope.lookup(arg.identifier) orelse return TypeError.UndefinedVariable;
                        if (sym.state == .consumed) {
                            self.setError("UseAfterMove: macro {s} consumes an already moved binding {s}", .{ call.func_name, arg.identifier });
                            return TypeError.UseAfterMove;
                        }
                        try self.consumeBinding(scope, arg.identifier, sym, "user macro move");
                        sym.consumed_by_call = call.func_name;
                    }
                    if (expr_output_ty) |ty| return ty;
                    const ret = try self.allocator.create(ast.Type);
                    ret.* = .{ .primitive = .void_type };
                    return ret;
                }

                if (self.imported_macros.get(call.func_name)) |macro| {
                    // View-types stage 1: same pairwise place-overlap
                    // validation for imported macro calls; borrowed slots
                    // come from the macro's declared masks and write
                    // capability is unknown, so identical-place overlaps
                    // are rejected.
                    const move_start = self.pending_field_moves.items.len;
                    errdefer self.pending_field_moves.shrinkRetainingCapacity(move_start);
                    const borrowed = self.importedCallBorrowMask(macro, call.args.len);
                    try self.checkCallArgPlaceOverlaps(null, call.args, scope, call.func_name, null, borrowed, null);
                    var first_arg_ty: ?*ast.Type = null;
                    for (call.args, 0..) |arg, arg_index| {
                        const arg_ty = try self.checkExpr(arg, scope);
                        if (arg_index == 0) first_arg_ty = arg_ty;
                    }
                    try self.flushFieldMoves(move_start); // SEG93: commit staged field moves
                    if (call.args.len == macro.arity) {
                        const ret = try self.allocator.create(ast.Type);
                        ret.* = .{ .primitive = .void_type };
                        return ret;
                    }
                    if (lowering_rules.importedMacroUsesExpressionOutput(macro, call.args.len)) {
                        if (lowering_rules.importedMacroExpressionResultKind(call.func_name)) |kind| {
                            return try self.makeImportedMacroExpressionResultType(kind);
                        }
                        // Vec-producing collection macros (MAP_KEYS and
                        // kin): the result element type comes from the
                        // collection argument, which the fixed kind
                        // table cannot express. Derive `Vec<Elem>`
                        // instead of degrading the result to `.infer`
                        // (DEF-PROBE-A: every consumer of the produced
                        // Vec -- len, index, drops -- was left untyped).
                        if (lowering_rules.importedMacroVecResultSource(call.func_name)) |source| {
                            if (first_arg_ty) |arg_ty| {
                                const peeled = lowering_rules.peelBorrowPointerType(arg_ty);
                                const elem_ty: ?*ast.Type = switch (source) {
                                    .map_key => if (lowering_rules.hashMapTypes(peeled)) |mt| mt.key else null,
                                    .map_value => if (lowering_rules.hashMapTypes(peeled)) |mt| mt.value else null,
                                    .set_element => lowering_rules.hashSetElementType(peeled),
                                };
                                if (elem_ty) |elem| return try self.makeVecType(elem);
                            }
                        }
                        return try self.makeInferType();
                    }
                    self.setError("macro {s} expects {} args or {} args when using expression output, got {}", .{ call.func_name, macro.arity, macro.arity - 1, call.args.len });
                    return TypeError.InvalidArgsCount;
                }

                if (call.associated_target) |target_name| {
                    if (std.mem.eql(u8, target_name, "str") and std.mem.eql(u8, call.func_name, "from_utf8")) {
                        if (call.args.len != 1) return TypeError.InvalidArgsCount;
                        const bytes_ty = try self.checkExpr(call.args[0], scope);
                        const slice_elem = sliceElementType(bytes_ty) orelse {
                            if (call.args[0].* == .borrow_expr) {
                                const borrowed_ty = try self.checkExpr(call.args[0].borrow_expr.expr, scope);
                                const borrowed_arr = arrayType(borrowed_ty) orelse return TypeError.TypeMismatch;
                                if (!isPrimitiveType(borrowed_arr.elem, .u8)) return TypeError.TypeMismatch;
                                self.array_to_slice_borrow_args.put(call.args[0], {}) catch return TypeError.OutOfMemory;
                                return try self.makeResultType(try self.makeStringType(), try self.makeI32Type());
                            }
                            return TypeError.TypeMismatch;
                        };
                        if (!isPrimitiveType(slice_elem, .u8)) return TypeError.TypeMismatch;
                        return try self.makeResultType(try self.makeStringType(), try self.makeI32Type());
                    }
                }

                self.setError("Undefined call: {s}", .{call.func_name});
                if (call.args.len > 0) {
                    const recv_ty = try self.checkExpr(call.args[0], scope);
                    const curr = lowering_rules.peelBorrowPointerType(recv_ty);
                    if (curr.* == .user_defined) {
                        var method_buf: [256]u8 = undefined;
                        const method_key = std.fmt.bufPrint(&method_buf, "{s}_{s}", .{ curr.user_defined.name, call.func_name }) catch null;
                        if (method_key) |mk| {
                            if (self.funcs.get(mk)) |func| {
                                if (func.params.len != call.args.len) return TypeError.InvalidArgsCount;
                                for (func.params, call.args) |param, arg| {
                                    if (param.is_move and arg.* != .move_expr) {
                                        self.setError("Call to {s} requires move argument for parameter {s}", .{ call.func_name, param.name });
                                        return TypeError.TypeMismatch;
                                    }
                                    if (param.is_borrow) {
                                        if (dynTraitName(param.ty)) |trait_name| {
                                            const arg_ty = try self.checkExpr(arg, scope);
                                            if (dynDispatchTraitName(arg_ty)) |arg_trait_name| {
                                                if (!self.traitExtendsTrait(arg_trait_name, trait_name)) {
                                                    self.setError("Type does not implement trait {s} for parameter {s}", .{ trait_name, param.name });
                                                    return TypeError.TypeMismatch;
                                                }
                                                continue;
                                            }
                                            const concrete_ty = switch (arg_ty.*) {
                                                .borrow => |inner| inner,
                                                else => null,
                                            } orelse {
                                                self.setError("Call to {s} requires dyn borrow for parameter {s}", .{ call.func_name, param.name });
                                                return TypeError.TypeMismatch;
                                            };
                                            if (!self.typeImplementsTrait(concrete_ty, trait_name)) {
                                                self.setError("Type does not implement trait {s} for parameter {s}", .{ trait_name, param.name });
                                                return TypeError.TypeMismatch;
                                            }
                                            self.dyn_borrow_args.put(arg, trait_name) catch return TypeError.OutOfMemory;
                                            continue;
                                        }
                                    }
                                    if (param.is_borrow and arg.* != .borrow_expr) {
                                        const arg_ty = try self.checkExpr(arg, scope);
                                        if (dynTraitName(param.ty)) |target_trait| {
                                            if (dynDispatchTraitName(arg_ty)) |arg_trait_name| {
                                                if (!self.traitExtendsTrait(arg_trait_name, target_trait)) {
                                                    self.setError("Type does not implement trait {s} for parameter {s}", .{ target_trait, param.name });
                                                    return TypeError.TypeMismatch;
                                                }
                                                continue;
                                            }
                                        }
                                        if (arg_ty.* != .borrow or !self.typesEqual(param.ty, arg_ty.borrow)) {
                                            self.setError("Call to {s} requires borrow argument for parameter {s}", .{ call.func_name, param.name });
                                            return TypeError.TypeMismatch;
                                        }
                                        continue;
                                    }
                                    if (!param.is_move and !param.is_borrow and arg.* == .move_expr) {
                                        self.setError("Call to {s} passes capability argument to plain parameter {s}", .{ call.func_name, param.name });
                                        return TypeError.TypeMismatch;
                                    }
                                    const arg_ty = try self.checkExpr(arg, scope);
                                    if (!self.plainCallArgMatches(param.ty, arg, arg_ty)) return TypeError.TypeMismatch;
                                    if (!self.arrayCallArgStrictMatches(param.ty, arg_ty)) {
                                        self.setError("TypeMismatch in call to {s}: array element type mismatch (stride differs)", .{call.func_name});
                                        return TypeError.TypeMismatch;
                                    }
                                }
                                if (func.is_async) return try self.makeFutureType(func.ret_ty);
                                return func.ret_ty;
                            }
                        }
                    }
                }

                // If not found anywhere, undefined function call
                return TypeError.UndefinedVariable;
            },
            .if_expr => |*ife| {
                if (ife.let_chain) |chain| {
                    var saved_states = try self.saveScopeStates(scope);
                    defer saved_states.deinit();
                    // CB-1: snapshot field place tracking at the branch boundary.
                    const pre_places = self.snapshotBranchPlaceLens();
                    var then_moves = std.array_list.Managed(FieldMove).init(self.allocator);
                    defer then_moves.deinit();
                    var then_pending = std.array_list.Managed(FieldMove).init(self.allocator);
                    defer then_pending.deinit();
                    var then_borrows = std.array_list.Managed(FieldBorrow).init(self.allocator);
                    defer then_borrows.deinit();

                    const chain_scope = try Scope.init(self.allocator, scope);
                    try self.scope_pool.append(chain_scope);

                    for (chain) |cond| {
                        const value_ty = try self.checkExpr(cond.value, chain_scope);
                        try self.definePatternBindings(chain_scope, cond.pattern, value_ty, "if let", true);
                    }

                    _ = try self.checkBlock(ife.then_block, chain_scope, scope.lookup("return_ty_sentinel").?.ty, null, self.current_loop_scope);

                    var then_states = try self.saveScopeStates(scope);
                    defer then_states.deinit();
                    self.restoreScopeStates(scope, &saved_states);
                    // CB-1: keep the then branch's place entries aside, then
                    // roll the flat lists back so the else check starts clean.
                    try then_moves.appendSlice(self.field_moves.items[pre_places.moves..]);
                    try then_pending.appendSlice(self.pending_field_moves.items[pre_places.pending..]);
                    try then_borrows.appendSlice(self.field_borrows.items[pre_places.borrows..]);
                    self.truncateBranchPlaces(pre_places);

                    if (ife.else_block) |eb| {
                        _ = try self.checkBlock(eb, scope, scope.lookup("return_ty_sentinel").?.ty, null, self.current_loop_scope);
                    }

                    const merge_action = control_flow_rules.planBranchStateMerge(
                        blockTerminates(ife.then_block),
                        if (ife.else_block) |eb| blockTerminates(eb) else false,
                    );
                    try self.mergeBranchPlaces(pre_places, then_moves.items, then_pending.items, then_borrows.items, merge_action);
                    switch (merge_action) {
                        .restore_pre => self.restoreScopeStates(scope, &saved_states),
                        .restore_then => self.restoreScopeStates(scope, &then_states),
                        .restore_else => {},
                        .keep_current => {
                            var curr: ?*Scope = scope;
                            while (curr) |s| {
                                var iter = s.symbols.iterator();
                                while (iter.next()) |entry| {
                                    const name = entry.key_ptr.*;
                                    if (isInternalSymbol(name)) continue;
                                    const else_state = entry.value_ptr.state;
                                    const then_state = then_states.get(entry.value_ptr) orelse .active;

                                    if (then_state != else_state) {
                                        if (then_state == .uninitialized or else_state == .uninitialized) {
                                            entry.value_ptr.state = .uninitialized;
                                            continue;
                                        }
                                        entry.value_ptr.state = .consumed;
                                        if (then_state == .active) {
                                            if (ife.then_block.len > 0) {
                                                const last = ife.then_block[ife.then_block.len - 1];
                                                var list = self.phi_cleanups.get(last) orelse std.array_list.Managed([]const u8).init(self.allocator);
                                                try list.append(name);
                                                try self.phi_cleanups.put(last, list);
                                            }
                                        } else if (ife.else_block) |eb| {
                                            if (eb.len > 0) {
                                                const last = eb[eb.len - 1];
                                                var list = self.phi_cleanups.get(last) orelse std.array_list.Managed([]const u8).init(self.allocator);
                                                try list.append(name);
                                                try self.phi_cleanups.put(last, list);
                                            }
                                        }
                                    }
                                }
                                curr = s.parent;
                            }
                        },
                    }

                    const then_ty = self.blockTailExprType(ife.then_block);
                    if (ife.else_block) |eb| {
                        const else_ty = self.blockTailExprType(eb);
                        if (then_ty == null or else_ty == null) {
                            const ty = try self.allocator.create(ast.Type);
                            ty.* = .{ .primitive = .void_type };
                            return ty;
                        }
                        if (!self.typesEqual(then_ty.?, else_ty.?)) {
                            self.setError("if expression branch type mismatch", .{});
                            return TypeError.TypeMismatch;
                        }
                        return then_ty.?;
                    }

                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .primitive = .void_type };
                    return ty;
                }

                const cond_ty = try self.checkExpr(ife.cond, scope);
                // Comparisons produce integers (0/1) in SA; booleans are also fine.
                if (cond_ty.* == .infer) {
                    // Macro parameter condition; the call site supplies the concrete type.
                } else if (cond_ty.* != .primitive) {
                    return TypeError.TypeMismatch;
                } else switch (cond_ty.primitive) {
                    .boolean, .integer => {},
                    else => return TypeError.TypeMismatch,
                }

                // For branching, save active symbols and states
                // CB-1: snapshot field place tracking at the branch boundary.
                const pre_places = self.snapshotBranchPlaceLens();
                var then_moves = std.array_list.Managed(FieldMove).init(self.allocator);
                defer then_moves.deinit();
                var then_pending = std.array_list.Managed(FieldMove).init(self.allocator);
                defer then_pending.deinit();
                var then_borrows = std.array_list.Managed(FieldBorrow).init(self.allocator);
                defer then_borrows.deinit();
                var saved_states = try self.saveScopeStates(scope);
                defer saved_states.deinit();

                // Check then_block
                _ = try self.checkBlock(ife.then_block, scope, scope.lookup("return_ty_sentinel").?.ty, null, self.current_loop_scope);

                // Collect states after then_block
                var then_states = try self.saveScopeStates(scope);
                defer then_states.deinit();

                // CB-1: keep the then branch's place entries aside, then
                // roll the flat lists back so the else check starts clean.
                try then_moves.appendSlice(self.field_moves.items[pre_places.moves..]);
                try then_pending.appendSlice(self.pending_field_moves.items[pre_places.pending..]);
                try then_borrows.appendSlice(self.field_borrows.items[pre_places.borrows..]);
                self.truncateBranchPlaces(pre_places);

                // Restore scope state for else_block check
                self.restoreScopeStates(scope, &saved_states);

                // Check else_block
                if (ife.else_block) |eb| {
                    _ = try self.checkBlock(eb, scope, scope.lookup("return_ty_sentinel").?.ty, null, self.current_loop_scope);
                }

                const merge_action = control_flow_rules.planBranchStateMerge(
                    blockTerminates(ife.then_block),
                    if (ife.else_block) |eb| blockTerminates(eb) else false,
                );
                try self.mergeBranchPlaces(pre_places, then_moves.items, then_pending.items, then_borrows.items, merge_action);
                switch (merge_action) {
                    .restore_pre => self.restoreScopeStates(scope, &saved_states),
                    .restore_then => self.restoreScopeStates(scope, &then_states),
                    .restore_else => {},
                    .keep_current => {
                        // Re-align states at merge point (Phi Resolution).
                        // If a variable is active in one branch but consumed in another,
                        // release it in the active branch.
                        var curr: ?*Scope = scope;
                        while (curr) |s| {
                            var iter = s.symbols.iterator();
                            while (iter.next()) |entry| {
                                const name = entry.key_ptr.*;
                                if (isInternalSymbol(name)) continue;
                                const else_state = entry.value_ptr.state;
                                const then_state = then_states.get(entry.value_ptr) orelse .active;

                                if (then_state != else_state) {
                                    if (then_state == .uninitialized or else_state == .uninitialized) {
                                        entry.value_ptr.state = .uninitialized;
                                        continue;
                                    }
                                    entry.value_ptr.state = .consumed;

                                    if (then_state == .active) {
                                        if (ife.then_block.len > 0) {
                                            const last = ife.then_block[ife.then_block.len - 1];
                                            var list = self.phi_cleanups.get(last) orelse std.array_list.Managed([]const u8).init(self.allocator);
                                            try list.append(name);
                                            try self.phi_cleanups.put(last, list);
                                        }
                                    } else if (ife.else_block) |eb| {
                                        if (eb.len > 0) {
                                            const last = eb[eb.len - 1];
                                            var list = self.phi_cleanups.get(last) orelse std.array_list.Managed([]const u8).init(self.allocator);
                                            try list.append(name);
                                            try self.phi_cleanups.put(last, list);
                                        }
                                    }
                                }
                            }
                            curr = s.parent;
                        }
                    },
                }

                const then_ty = self.blockTailExprType(ife.then_block);
                if (ife.else_block) |eb| {
                    const else_ty = self.blockTailExprType(eb);
                    if (then_ty == null or else_ty == null) {
                        const ty = try self.allocator.create(ast.Type);
                        ty.* = .{ .primitive = .void_type };
                        return ty;
                    }
                    if (!self.typesEqual(then_ty.?, else_ty.?)) {
                        self.setError("if expression branch type mismatch", .{});
                        return TypeError.TypeMismatch;
                    }
                    return then_ty.?;
                }

                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .primitive = .void_type };
                return ty;
            },
            .switch_expr => |*swe| {
                const val_ty = try self.checkExpr(swe.val, scope);

                var saved_states = try self.saveScopeStates(scope);
                defer saved_states.deinit();
                var live_states = std.array_list.Managed(ScopeStates).init(self.allocator);
                defer {
                    for (live_states.items) |*states| states.deinit();
                    live_states.deinit();
                }
                var live_bodies = std.array_list.Managed([]const *ast.Node).init(self.allocator);
                defer live_bodies.deinit();

                for (swe.cases) |case| {
                    self.restoreScopeStates(scope, &saved_states);
                    // FB-011: switch patterns were never checked at all --
                    // undefined names and ill-typed pattern expressions
                    // passed silently, unlike match patterns. Check the
                    // pattern expression and require comparability with
                    // the scrutinee: exact type equality, the numeric
                    // family (integer literals against any integer
                    // scrutinee), or a string literal against a string
                    // scrutinee. The `default` marker parses as an
                    // identifier-shaped sentinel, not a value; skip it.
                    const is_default = case.pattern.* == .identifier and std.mem.eql(u8, case.pattern.identifier, "default");
                    if (!is_default) {
                        const pat_ty = try self.checkExpr(case.pattern, scope);
                        const comparable = self.typesEqual(val_ty, pat_ty) or
                            (isNumericType(val_ty) and isNumericType(pat_ty)) or
                            (pat_ty.* == .primitive and pat_ty.primitive == .raw_ptr and isStringType(val_ty));
                        if (val_ty.* != .infer and !comparable) {
                            self.setError("switch pattern type mismatch: pattern tag={s}, scrutinee tag={s}", .{ @tagName(pat_ty.*), @tagName(val_ty.*) });
                            return TypeError.TypeMismatch;
                        }
                    }
                    _ = try self.checkBlock(case.body, scope, scope.lookup("return_ty_sentinel").?.ty, null, self.current_loop_scope);
                    if (!blockTerminates(case.body)) {
                        var states = try self.saveScopeStates(scope);
                        errdefer states.deinit();
                        try live_bodies.append(case.body);
                        try live_states.append(states);
                    }
                }
                try self.mergeMultiBranchScopeStates(scope, &saved_states, live_states.items, live_bodies.items);

                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .primitive = .void_type };
                return ty;
            },
            .match_expr => |*mat| {
                var val_ty = try self.checkExpr(mat.val, scope);
                if (val_ty.* == .infer and mat.cases.len != 0) {
                    const first_pattern = mat.cases[0].pattern;
                    // FB-014: route on the pattern's enum_name exactly.
                    // parseEnumPattern already normalizes bare Some/None
                    // patterns to enum_name "Option" and bare Ok/Err to
                    // "Result", so exact matching preserves every builtin
                    // shorthand; the old variant-name OR clauses also
                    // captured user enums that merely have a variant named
                    // Some/None/Ok/Err (e.g. `Maybe::Some`) and misrouted
                    // them into the builtin paths. The scrutinee binding
                    // rewrite below is the match-inference backfill: the
                    // inferred type is written back so later uses of the
                    // binding see it.
                    const inferred = if (std.mem.eql(u8, first_pattern.enum_name, "Option"))
                        try self.makeOptionType(try self.makeInferType())
                    else if (std.mem.eql(u8, first_pattern.enum_name, "Result"))
                        try self.makeResultType(try self.makeInferType(), try self.makeInferType())
                    else blk: {
                        const enum_decl = self.enums.get(first_pattern.enum_name) orelse return TypeError.TypeMismatch;
                        const ty = try self.allocator.create(ast.Type);
                        ty.* = .{ .user_defined = .{ .name = enum_decl.name, .generics = &.{} } };
                        break :blk ty;
                    };
                    if (mat.val.* == .identifier) {
                        const sym = scope.lookup(mat.val.identifier) orelse return TypeError.UndefinedVariable;
                        sym.ty = inferred;
                    }
                    self.expr_types.put(mat.val, inferred) catch return TypeError.OutOfMemory;
                    val_ty = inferred;
                }
                if (optionInnerType(val_ty) != null or resultOkType(val_ty) != null) {
                    // 50156 e05: consume the scrutinee place when a
                    // case binds an owning payload by name.
                    var match_owns_payload = false;
                    for (mat.cases) |case| {
                        if (case.pattern.bindings.len != 1) continue;
                        if (std.mem.eql(u8, case.pattern.bindings[0], "_")) continue;
                        const payload_ty: ?*ast.Type = blk: {
                            if (optionInnerType(val_ty)) |inner_ty| {
                                if (std.mem.eql(u8, case.pattern.variant_name, "Some")) break :blk inner_ty;
                                break :blk null;
                            }
                            if (std.mem.eql(u8, case.pattern.variant_name, "Ok")) break :blk resultOkType(val_ty);
                            if (std.mem.eql(u8, case.pattern.variant_name, "Err")) break :blk resultErrType(val_ty);
                            break :blk null;
                        };
                        if (payload_ty) |pty| {
                            if (self.literalFieldOwnsHandles(pty, 0)) match_owns_payload = true;
                        }
                    }
                    try self.consumeMatchScrutinee(scope, mat.val, match_owns_payload);
                    var saved_states = try self.saveScopeStates(scope);
                    defer saved_states.deinit();
                    var live_states = std.array_list.Managed(ScopeStates).init(self.allocator);
                    defer {
                        for (live_states.items) |*states| states.deinit();
                        live_states.deinit();
                    }
                    var live_bodies = std.array_list.Managed([]const *ast.Node).init(self.allocator);
                    defer live_bodies.deinit();

                    var result_ty: ?*ast.Type = null;
                    var has_value_cases = true;
                    for (mat.cases) |case| {
                        self.restoreScopeStates(scope, &saved_states);

                        const pattern_scope = try Scope.init(self.allocator, scope);
                        try self.scope_pool.append(pattern_scope);
                        const binding_ty = try self.patternBindingType(case.pattern, val_ty, "match");
                        if (binding_ty) |ty| {
                            try self.defineSymbol(pattern_scope, case.pattern.bindings[0], ty, true);
                        }
                        if (case.guard) |guard| {
                            const guard_ty = try self.checkExpr(guard, pattern_scope);
                            if (guard_ty.* != .primitive) return TypeError.TypeMismatch;
                            switch (guard_ty.primitive) {
                                .boolean, .integer => {},
                                else => return TypeError.TypeMismatch,
                            }
                        }

                        _ = try self.checkBlock(case.body, pattern_scope, scope.lookup("return_ty_sentinel").?.ty, null, self.current_loop_scope);
                        const terminated = blockTerminates(case.body);
                        if (!terminated) {
                            var states = try self.saveScopeStates(scope);
                            errdefer states.deinit();
                            try live_bodies.append(case.body);
                            try live_states.append(states);
                        }
                        if (self.blockTailExprType(case.body)) |case_ty| {
                            if (terminated) continue;
                            if (result_ty) |existing| {
                                if (!self.typesEqual(existing, case_ty)) return TypeError.TypeMismatch;
                            } else {
                                result_ty = case_ty;
                            }
                        } else if (!terminated) {
                            has_value_cases = false;
                        }
                    }

                    try self.mergeMultiBranchScopeStates(scope, &saved_states, live_states.items, live_bodies.items);

                    if (has_value_cases) {
                        if (result_ty) |ty| return ty;
                    }
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .primitive = .void_type };
                    return ty;
                }

                if (val_ty.* != .user_defined) return TypeError.TypeMismatch;
                const decl = self.enums.get(val_ty.user_defined.name) orelse return TypeError.NotAStruct;

                // 50156 e05: same scrutinee consumption for user
                // enums with an owning named payload binding.
                var match_owns_payload = false;
                for (mat.cases) |case| {
                    const variant = findEnumVariant(decl, case.pattern.variant_name) orelse continue;
                    if (case.pattern.bindings.len != variant.fields.len) continue;
                    for (case.pattern.bindings, variant.fields) |binding, field| {
                        if (std.mem.eql(u8, binding, "_")) continue;
                        if (self.literalFieldOwnsHandles(field.ty, 0)) match_owns_payload = true;
                    }
                }
                try self.consumeMatchScrutinee(scope, mat.val, match_owns_payload);

                var saved_states = try self.saveScopeStates(scope);
                defer saved_states.deinit();
                var live_states = std.array_list.Managed(ScopeStates).init(self.allocator);
                defer {
                    for (live_states.items) |*states| states.deinit();
                    live_states.deinit();
                }
                var live_bodies = std.array_list.Managed([]const *ast.Node).init(self.allocator);
                defer live_bodies.deinit();

                var result_ty: ?*ast.Type = null;
                var has_value_cases = true;
                for (mat.cases) |case| {
                    self.restoreScopeStates(scope, &saved_states);

                    if (!enumNameMatchesDecl(case.pattern.enum_name, decl.name)) return TypeError.TypeMismatch;
                    const variant = findEnumVariant(decl, case.pattern.variant_name) orelse return TypeError.FieldNotFound;
                    if (case.pattern.bindings.len != variant.fields.len) return TypeError.InvalidArgsCount;

                    const pattern_scope = try Scope.init(self.allocator, scope);
                    try self.scope_pool.append(pattern_scope);
                    for (case.pattern.bindings, variant.fields) |binding, field| {
                        try self.defineSymbol(pattern_scope, binding, field.ty, true);
                    }
                    if (case.guard) |guard| {
                        const guard_ty = try self.checkExpr(guard, pattern_scope);
                        if (guard_ty.* != .primitive) return TypeError.TypeMismatch;
                        switch (guard_ty.primitive) {
                            .boolean, .integer => {},
                            else => return TypeError.TypeMismatch,
                        }
                    }
                    _ = try self.checkBlock(case.body, pattern_scope, scope.lookup("return_ty_sentinel").?.ty, null, self.current_loop_scope);

                    const terminated = blockTerminates(case.body);
                    if (!terminated) {
                        var states = try self.saveScopeStates(scope);
                        errdefer states.deinit();
                        try live_bodies.append(case.body);
                        try live_states.append(states);
                    }
                    const case_ty = self.blockTailExprType(case.body);
                    if (case_ty) |ty| {
                        if (terminated) continue;
                        if (result_ty) |existing| {
                            if (!self.typesEqual(existing, ty)) return TypeError.TypeMismatch;
                        } else {
                            result_ty = ty;
                        }
                    } else {
                        if (!terminated) has_value_cases = false;
                    }
                }

                try self.mergeMultiBranchScopeStates(scope, &saved_states, live_states.items, live_bodies.items);

                if (has_value_cases and result_ty != null) {
                    return result_ty.?;
                }

                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .primitive = .void_type };
                return ty;
            },
            .unsafe_expr => |ue| {
                self.unsafe_depth += 1;
                defer self.unsafe_depth -= 1;
                _ = try self.checkBlock(ue.body, scope, scope.lookup("return_ty_sentinel").?.ty, null, self.current_loop_scope);
                if (blockTerminates(ue.body)) {
                    const ty = try self.allocator.create(ast.Type);
                    ty.* = .{ .primitive = .void_type };
                    return ty;
                }
                if (self.blockTailExprType(ue.body)) |tail_ty| return tail_ty;
                const ty = try self.allocator.create(ast.Type);
                ty.* = .{ .primitive = .void_type };
                return ty;
            },
            .try_expr => |trye| {
                const inner_ty = try self.checkExpr(trye.expr, scope);
                if (trye.expr.* == .identifier) {
                    if (scope.lookup(trye.expr.identifier)) |source| {
                        if (!self.typeIsCopy(source.ty) and !isBorrowLikeType(source.ty)) try self.consumeBinding(scope, trye.expr.identifier, source, "try propagation");
                    }
                }

                if (inner_ty.* == .infer) return inner_ty;

                if (optionInnerType(inner_ty)) |unwrapped_ty| {
                    var try_cleanup = std.array_list.Managed([]const u8).init(self.allocator);
                    var curr: ?*Scope = scope;
                    while (curr) |s| {
                        for (s.symbols.values()) |*sym| {
                            if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                                if (exprUsesIdentifierValue(trye.expr, sym.name)) continue;
                                try try_cleanup.append(sym.name);
                            }
                        }
                        curr = s.parent;
                    }
                    if (try_cleanup.items.len > 0) {
                        try self.cleanups.put(expr, try_cleanup);
                    } else {
                        try_cleanup.deinit();
                    }
                    return unwrapped_ty;
                }

                if (resultOkType(inner_ty)) |unwrapped_ty| {
                    var try_cleanup = std.array_list.Managed([]const u8).init(self.allocator);
                    var curr: ?*Scope = scope;
                    while (curr) |s| {
                        for (s.symbols.values()) |*sym| {
                            if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                                if (exprUsesIdentifierValue(trye.expr, sym.name)) continue;
                                try try_cleanup.append(sym.name);
                            }
                        }
                        curr = s.parent;
                    }
                    if (try_cleanup.items.len > 0) {
                        try self.cleanups.put(expr, try_cleanup);
                    } else {
                        try_cleanup.deinit();
                    }
                    return unwrapped_ty;
                }

                // Unwrapped type is the type of the "value" field of the Result struct
                const struct_ty = lowering_rules.peelBorrowPointerType(inner_ty);

                if (struct_ty.* != .user_defined) return TypeError.NotAStruct;
                const struct_decl = self.structs.get(struct_ty.user_defined.name) orelse return TypeError.NotAStruct;
                var value_ty: ?*ast.Type = null;
                for (struct_decl.fields) |f| {
                    if (std.mem.eql(u8, f.name, "value")) {
                        value_ty = f.ty;
                        break;
                    }
                }
                const unwrapped_ty = value_ty orelse return TypeError.FieldNotFound;

                // Collect all currently active variables in the scope chain
                var try_cleanup = std.array_list.Managed([]const u8).init(self.allocator);
                var curr: ?*Scope = scope;
                while (curr) |s| {
                    for (s.symbols.values()) |*sym| {
                        if ((sym.state == .active or sym.match_shell_cleanup) and !isInternalSymbol(sym.name)) {
                            if (exprUsesIdentifierValue(trye.expr, sym.name)) continue;
                            try try_cleanup.append(sym.name);
                        }
                    }
                    curr = s.parent;
                }
                if (try_cleanup.items.len > 0) {
                    try self.cleanups.put(expr, try_cleanup);
                } else {
                    try_cleanup.deinit();
                }

                return unwrapped_ty;
            },
            else => return TypeError.CompileError,
        }
    }

    fn typesEqual(self: *TypeChecker, a: *ast.Type, b: *ast.Type) bool {
        if (a.* == .infer or b.* == .infer) return true;
        if (std.meta.activeTag(a.*) != std.meta.activeTag(b.*)) return false;
        switch (a.*) {
            .infer => return true,
            .primitive => |pa| {
                if (pa == b.primitive) return true;
                return switch (pa) {
                    .integer => isAnyIntegerType(b),
                    .float => isAnyFloatType(b),
                    .i8, .i16, .i32, .i64, .isize, .u8, .u16, .u32, .u64, .usize => isAnyIntegerType(b),
                    .f32, .f64 => isAnyFloatType(b),
                    else => false,
                };
            },
            .pointer => |pa| return self.typesEqual(pa, b.pointer),
            .borrow => |ba| return self.typesEqual(ba, b.borrow),
            .array => |aa| {
                return aa.len == b.array.len and self.typesEqual(aa.elem, b.array.elem);
            },
            .tuple => |ta| {
                if (ta.elems.len != b.tuple.elems.len) return false;
                for (ta.elems, b.tuple.elems) |ea, eb| {
                    if (!self.typesEqual(ea, eb)) return false;
                }
                return true;
            },
            .future => |fa| return self.typesEqual(fa, b.future),
            .closure => |ca| {
                if (ca.params.len != b.closure.params.len) return false;
                for (ca.params, b.closure.params) |pa, pb| {
                    if (!self.typesEqual(pa, pb)) return false;
                }
                return self.typesEqual(ca.ret, b.closure.ret);
            },
            .fn_ptr => |fa| {
                if (fa.abi == null) {
                    if (b.fn_ptr.abi != null) return false;
                } else if (b.fn_ptr.abi == null or !std.mem.eql(u8, fa.abi.?, b.fn_ptr.abi.?)) {
                    return false;
                }
                if (fa.is_variadic != b.fn_ptr.is_variadic) return false;
                if (fa.params.len != b.fn_ptr.params.len) return false;
                for (fa.params, b.fn_ptr.params) |pa, pb| {
                    if (!self.typesEqual(pa, pb)) return false;
                }
                return self.typesEqual(fa.ret, b.fn_ptr.ret);
            },
            .user_defined => |uda| {
                if (!std.mem.eql(u8, uda.name, b.user_defined.name)) return false;
                if (uda.generics.len != b.user_defined.generics.len) return false;
                for (uda.generics, b.user_defined.generics) |ga, gb| {
                    if (!self.typesEqual(ga, gb)) return false;
                }
                return true;
            },
        }
    }

    fn typeName(self: *TypeChecker, ty: *ast.Type) TypeError![]const u8 {
        _ = self;
        return switch (ty.*) {
            .user_defined => |ud| ud.name,
            else => TypeError.CompileError,
        };
    }

    /// Short human-readable label for diagnostics. Unlike `@tagName(ty.*)` this
    /// distinguishes primitive widths and named types, so `expected u32, actual i32`
    /// no longer collapses into `expected primitive, actual primitive`.
    fn typeDesc(ty: *const ast.Type) []const u8 {
        return switch (ty.*) {
            .infer => "infer",
            .primitive => |p| @tagName(p),
            .pointer => "pointer",
            .borrow => "borrow",
            .array => "array",
            .tuple => "tuple",
            .future => "future",
            .closure => "closure",
            .fn_ptr => "fn_ptr",
            .user_defined => |ud| ud.name,
        };
    }

    /// DEF-deep-copy: public type description for the code generators'
    /// named diagnostics.
    pub fn describeType(self: *TypeChecker, ty: *const ast.Type) []const u8 {
        _ = self;
        return typeDesc(ty);
    }

    fn checkImpl(self: *TypeChecker, impl_decl: *ast.ImplDecl) !void {
        if (impl_decl.trait_name) |trait_name| {
            try self.checkTraitImpl(trait_name, impl_decl);
        }
        for (impl_decl.methods) |method| {
            if (method.* != .func_decl) return TypeError.CompileError;
            try self.checkFunc(&method.func_decl);
        }
    }

    fn typeEqualsWithSelf(self: *TypeChecker, actual: *ast.Type, expected: *ast.Type, self_ty: *ast.Type) bool {
        if (expected.* == .user_defined and std.mem.eql(u8, expected.user_defined.name, "Self")) {
            return self.typesEqual(actual, self_ty);
        }
        if (std.meta.activeTag(actual.*) != std.meta.activeTag(expected.*)) return self.typesEqual(actual, expected);
        switch (expected.*) {
            .borrow => |inner| return actual.* == .borrow and self.typeEqualsWithSelf(actual.borrow, inner, self_ty),
            .pointer => |inner| return actual.* == .pointer and self.typeEqualsWithSelf(actual.pointer, inner, self_ty),
            .array => |arr| return actual.* == .array and actual.array.len == arr.len and self.typeEqualsWithSelf(actual.array.elem, arr.elem, self_ty),
            .tuple => |tuple| {
                if (actual.* != .tuple or actual.tuple.elems.len != tuple.elems.len) return false;
                for (actual.tuple.elems, tuple.elems) |a, e| {
                    if (!self.typeEqualsWithSelf(a, e, self_ty)) return false;
                }
                return true;
            },
            .future => |inner| return actual.* == .future and self.typeEqualsWithSelf(actual.future, inner, self_ty),
            .fn_ptr => |fn_ptr| {
                if (actual.* != .fn_ptr) return false;
                if (fn_ptr.is_variadic != actual.fn_ptr.is_variadic) return false;
                if (fn_ptr.params.len != actual.fn_ptr.params.len) return false;
                for (actual.fn_ptr.params, fn_ptr.params) |a, e| {
                    if (!self.typeEqualsWithSelf(a, e, self_ty)) return false;
                }
                return self.typeEqualsWithSelf(actual.fn_ptr.ret, fn_ptr.ret, self_ty);
            },
            .user_defined => |ud| {
                if (actual.* != .user_defined or !std.mem.eql(u8, actual.user_defined.name, ud.name) or actual.user_defined.generics.len != ud.generics.len) return false;
                for (actual.user_defined.generics, ud.generics) |a, e| {
                    if (!self.typeEqualsWithSelf(a, e, self_ty)) return false;
                }
                return true;
            },
            else => return self.typesEqual(actual, expected),
        }
    }

    fn implMethodFor(impl_decl: *ast.ImplDecl, name: []const u8) ?*ast.FuncDecl {
        for (impl_decl.methods) |method| {
            if (method.* == .func_decl and std.mem.eql(u8, method.func_decl.name, name)) return &method.func_decl;
        }
        return null;
    }

    fn checkTraitImpl(self: *TypeChecker, trait_name: []const u8, impl_decl: *ast.ImplDecl) TypeError!void {
        const trait_decl = self.traits.get(trait_name) orelse return TypeError.UndefinedVariable;
        const target_name = try self.typeName(impl_decl.target_ty);
        for (trait_decl.supertraits) |supertrait| {
            if (!self.typeDirectlyImplementsTrait(target_name, supertrait)) {
                self.setError("Trait impl `{s}` for `{s}` requires separate impl of supertrait `{s}`", .{ trait_name, target_name, supertrait });
                return TypeError.UndefinedVariable;
            }
        }
        for (impl_decl.methods) |method| {
            if (method.* != .func_decl) return TypeError.CompileError;
            if (self.findTraitOwnMethod(trait_name, method.func_decl.name) == null) {
                self.setError("Trait impl for `{s}` contains method `{s}` not declared by trait `{s}`", .{ target_name, method.func_decl.name, trait_name });
                return TypeError.TypeMismatch;
            }
        }
        for (trait_decl.methods) |trait_method| {
            const impl_method = implMethodFor(impl_decl, trait_method.name) orelse {
                self.setError("Trait impl missing method `{s}` for trait `{s}`", .{ trait_method.name, trait_name });
                return TypeError.UndefinedVariable;
            };
            if (impl_method.params.len != trait_method.params.len) return TypeError.InvalidArgsCount;
            for (impl_method.params, trait_method.params) |actual, expected| {
                if (actual.is_borrow != expected.is_borrow or actual.is_move != expected.is_move) return TypeError.TypeMismatch;
                if (!self.typeEqualsWithSelf(actual.ty, expected.ty, impl_decl.target_ty)) return TypeError.TypeMismatch;
            }
            if (!self.typeEqualsWithSelf(impl_method.ret_ty, trait_method.ret_ty, impl_decl.target_ty)) return TypeError.TypeMismatch;
        }
    }
};

test "type checker basic validation" {
    // We can write tests here if we want to build it, but user requested 'no rushing to compile'.
    // Let's ensure the semantic correctness.
}

test "type checker classifies loop local release ownership" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var int_ty = ast.Type{ .primitive = .i64 };
    const function_scope = try Scope.init(arena.allocator(), null);
    try function_scope.define("outer", &int_ty, false);
    const loop_scope = try Scope.init(arena.allocator(), function_scope);
    try loop_scope.define("item", &int_ty, false);
    const nested_scope = try Scope.init(arena.allocator(), loop_scope);
    try nested_scope.define("inner", &int_ty, false);

    try std.testing.expect(!bindingIsLocalToLoop(nested_scope, loop_scope, "outer"));
    try std.testing.expect(bindingIsLocalToLoop(nested_scope, loop_scope, "item"));
    try std.testing.expect(bindingIsLocalToLoop(nested_scope, loop_scope, "inner"));
}

test "type checker resolves registered function alias" {
    var tc = TypeChecker.init(std.testing.allocator);
    defer tc.deinit();

    try tc.registerFunctionAliasWithMetadata("dep__imported_a", "imported_a", "dep", "/tmp/dep.sla");
    try std.testing.expectEqualStrings("imported_a", tc.resolveFunctionAlias("dep__imported_a"));
    try std.testing.expectEqualStrings("plain_name", tc.resolveFunctionAlias("plain_name"));

    const metadata = tc.resolveFunctionAliasMetadata("dep__imported_a");
    try std.testing.expect(metadata != null);
    try std.testing.expectEqualStrings("dep__imported_a", metadata.?.alias);
    try std.testing.expectEqualStrings("imported_a", metadata.?.target);
    try std.testing.expect(metadata.?.namespace != null);
    try std.testing.expect(metadata.?.module_path != null);
    try std.testing.expectEqualStrings("dep", metadata.?.namespace.?);
    try std.testing.expectEqualStrings("/tmp/dep.sla", metadata.?.module_path.?);
    try std.testing.expect(tc.resolveFunctionAliasMetadata("plain_name") == null);
}

test "type checker resolves imported function signature without function body" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();

    var ret_ty = ast.Type{ .primitive = .i32 };
    try tc.registerFunctionAliasWithMetadata("dep__imported_a", "imported_a", "dep", "/tmp/dep.sla");
    try tc.registerImportedFunctionSignature("imported_a", &.{}, &ret_ty, false, false, false, null);

    var call_node = ast.Node{ .call_expr = .{
        .func_name = "dep__imported_a",
        .associated_target = null,
        .generics = &.{},
        .args = &.{},
    } };
    var expr_stmt_node = ast.Node{ .expr_stmt = &call_node };
    var test_node = ast.Node{ .test_decl = .{
        .name = "imported signature only",
        .is_ignored = false,
        .should_panic = false,
        .body = &.{&expr_stmt_node},
    } };
    var program = ast.Node{ .program = .{ .decls = &.{&test_node} } };

    try tc.checkProgram(&program);
    const call_ty = tc.expr_types.get(&call_node) orelse return error.TestUnexpectedResult;
    try std.testing.expect(call_ty.* == .primitive);
    try std.testing.expectEqual(ast.Primitive.i32, call_ty.primitive);
    try std.testing.expect(tc.funcs.get("imported_a") == null);
    try std.testing.expectEqualStrings("imported_a", tc.resolved_call_symbols.get(&call_node).?);
    const call_metadata = tc.resolved_call_alias_metadata.get(&call_node);
    try std.testing.expect(call_metadata != null);
    try std.testing.expectEqualStrings("dep__imported_a", call_metadata.?.alias);
    try std.testing.expectEqualStrings("imported_a", call_metadata.?.target);
    try std.testing.expectEqualStrings("dep", call_metadata.?.namespace.?);
    try std.testing.expectEqualStrings("/tmp/dep.sla", call_metadata.?.module_path.?);
}

test "type checker allows raw ptr bindings from pointer abi returns" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const source =
        \\fn assign_probe(data: ptr, len: u64) -> i32 {
        \\    var node: ptr;
        \\    node = abi_make_ptr(data, len);
        \\    return 0;
        \\}
        \\
        \\fn let_probe(data: ptr, len: u64) -> ptr {
        \\    let node: ptr = abi_make_ptr(data, len);
        \\    return node;
        \\}
        \\
        \\fn return_probe(data: ptr, len: u64) -> ptr {
        \\    return abi_make_ptr(data, len);
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();

    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try tc.loadContracts(
        \\@extern abi_make_ptr(data: ptr, len: u64) -> ^ptr
    , "");
    try tc.checkProgram(program);
}

test "type checker rejects scalar btreeset keys" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const bad_source =
        \\fn main() -> i32 {
        \\    let s = BTreeSet::new();
        \\    s.insert(1);
        \\    return 0;
        \\}
    ;
    var bad_parser = parser_mod.Parser.init(arena.allocator(), bad_source);
    const bad_program = try bad_parser.parseProgram();
    var bad_tc = TypeChecker.init(arena.allocator());
    defer bad_tc.deinit();
    try std.testing.expectError(error.TypeMismatch, bad_tc.checkProgram(bad_program));

    const ok_source =
        \\fn main() -> i32 {
        \\    let s = BTreeSet::new();
        \\    s.insert("a");
        \\    return 0;
        \\}
    ;
    var ok_parser = parser_mod.Parser.init(arena.allocator(), ok_source);
    const ok_program = try ok_parser.parseProgram();
    var ok_tc = TypeChecker.init(arena.allocator());
    defer ok_tc.deinit();
    try ok_tc.checkProgram(ok_program);
}

test "type checker rejects scalar btreemap keys" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const bad_source =
        \\fn main() -> i32 {
        \\    let m = BTreeMap::new();
        \\    m.insert(1, 10);
        \\    return 0;
        \\}
    ;
    var bad_parser = parser_mod.Parser.init(arena.allocator(), bad_source);
    const bad_program = try bad_parser.parseProgram();
    var bad_tc = TypeChecker.init(arena.allocator());
    defer bad_tc.deinit();
    try std.testing.expectError(error.TypeMismatch, bad_tc.checkProgram(bad_program));

    const ok_source =
        \\fn main() -> i32 {
        \\    let m = BTreeMap::new();
        \\    m.insert("a", 1);
        \\    return 0;
        \\}
    ;
    var ok_parser = parser_mod.Parser.init(arena.allocator(), ok_source);
    const ok_program = try ok_parser.parseProgram();
    var ok_tc = TypeChecker.init(arena.allocator());
    defer ok_tc.deinit();
    try ok_tc.checkProgram(ok_program);
}

test "d8 summary: transitive read-only forwarding is read-only" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const source =
        \\fn read_it(x: &i32) -> i32 {
        \\    return *x;
        \\}
        \\
        \\fn fwd(a: &i32, b: &i32) -> i32 {
        \\    let u = read_it(a);
        \\    let v = read_it(b);
        \\    return u + v;
        \\}
        \\
        \\fn main() -> i32 {
        \\    let x = 5;
        \\    let y = fwd(&x, &x);
        \\    return y;
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    // D8 (muse 37928): fwd only forwards a/b to the read-only read_it,
    // so fwd(&x, &x) must be accepted. Before D8 the forwarding counted
    // as a write and the identical-place rule rejected the call.
    try tc.checkProgram(program);
}

test "d8 summary: transitive write through a call stays a write" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const source =
        \\fn mid(m: &i32) -> i32 {
        \\    *m = 1;
        \\    return 0;
        \\}
        \\
        \\fn fwd(a: &i32, b: &i32) -> i32 {
        \\    let u = mid(a);
        \\    let v = mid(b);
        \\    return u + v;
        \\}
        \\
        \\fn main() -> i32 {
        \\    let x = 5;
        \\    let y = fwd(&x, &x);
        \\    return y;
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    // D8 control: mid writes through its param (*m = 1 is legal SLA),
    // so fwd forwarding to mid stays may-write and fwd(&x, &x) must
    // still be rejected with BorrowConflict after D8.
    try std.testing.expectError(error.InvalidBorrow, tc.checkProgram(program));
}

test "d8 summary: forwarding to an unknown callee stays a write" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const source =
        \\fn fwd(a: &i32, b: &i32) -> i32 {
        \\    let u = ext_read(a);
        \\    let v = ext_read(b);
        \\    return u + v;
        \\}
        \\
        \\fn main() -> i32 {
        \\    let x = 5;
        \\    let y = fwd(&x, &x);
        \\    return y;
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    // D8 control: ext_read is an extern (no body, no summary), so the
    // forward counts as a write (unknown -> reject) and fwd(&x, &x)
    // must still be rejected with BorrowConflict after D8.
    try tc.loadContracts(
        \\@extern ext_read(x: &i32) -> i32
    , "");
    try std.testing.expectError(error.InvalidBorrow, tc.checkProgram(program));
}

test "d8 summary: borrow origin through a call" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const source =
        \\fn read_it(x: &i32) -> i32 {
        \\    return *x;
        \\}
        \\
        \\fn get(m: &i32) -> &i32 {
        \\    return m;
        \\}
        \\
        \\fn via(m: &i32) -> &i32 {
        \\    return get(m);
        \\}
        \\
        \\fn writer(m: &i32) -> &i32 {
        \\    *m = 1;
        \\    return m;
        \\}
        \\
        \\fn main() -> i32 {
        \\    let x = 5;
        \\    let a = get(&x);
        \\    let b = via(&x);
        \\    let c = writer(&x);
        \\    return *a + *b + *c;
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try tc.checkProgram(program);
    // D8 (muse 37928): inspect the computed summaries directly.
    try tc.ensureFuncSummaries();
    const get_decl = tc.funcs.get("get") orelse return error.TestUnexpectedResult;
    const via_decl = tc.funcs.get("via") orelse return error.TestUnexpectedResult;
    const writer_decl = tc.funcs.get("writer") orelse return error.TestUnexpectedResult;
    const read_it_decl = tc.funcs.get("read_it") orelse return error.TestUnexpectedResult;
    const get_sum = tc.func_summaries.get(get_decl) orelse return error.TestUnexpectedResult;
    const via_sum = tc.func_summaries.get(via_decl) orelse return error.TestUnexpectedResult;
    const writer_sum = tc.func_summaries.get(writer_decl) orelse return error.TestUnexpectedResult;
    const read_it_sum = tc.func_summaries.get(read_it_decl) orelse return error.TestUnexpectedResult;
    // get returns its parameter directly: origin, read-only, escapes.
    try std.testing.expect(get_sum.return_origin[0]);
    try std.testing.expect(!get_sum.writes_through[0]);
    try std.testing.expect(get_sum.escapes[0]);
    try std.testing.expect(get_sum.no_spawn_capture[0]);
    // via returns get(m): the origin propagates through the call.
    try std.testing.expect(via_sum.return_origin[0]);
    try std.testing.expect(!via_sum.writes_through[0]);
    try std.testing.expect(via_sum.escapes[0]);
    // writer returns its parameter but also writes through it: origin
    // is set, and the read-only gate in noteCallInvalidation must not
    // treat it as a pure borrow origin.
    try std.testing.expect(writer_sum.return_origin[0]);
    try std.testing.expect(writer_sum.writes_through[0]);
    try std.testing.expect(writer_sum.escapes[0]);
    // read_it returns i32: no origin, no write, no escape.
    try std.testing.expect(!read_it_sum.return_origin[0]);
    try std.testing.expect(!read_it_sum.writes_through[0]);
    try std.testing.expect(!read_it_sum.escapes[0]);
    try std.testing.expect(read_it_sum.no_spawn_capture[0]);
}

test "d10 summary: alias write through a reborrowed parameter" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const source =
        \\fn f(r: &i32, q: &i32) -> i32 {
        \\    let s = &*r;
        \\    *s = 1;
        \\    return 0;
        \\}
        \\
        \\fn main() -> i32 {
        \\    return 0;
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try tc.checkProgram(program);
    // D10 Step 1b (D8-L9): the writes scan resolves s through the
    // flow-insensitive alias table to r, so f writes through r only.
    try tc.ensureFuncSummaries();
    const f_decl = tc.funcs.get("f") orelse return error.TestUnexpectedResult;
    const f_sum = tc.func_summaries.get(f_decl) orelse return error.TestUnexpectedResult;
    try std.testing.expect(f_sum.writes_through[0]);
    try std.testing.expect(!f_sum.writes_through[1]);
}

test "d10 summary: unknown-origin call result writes through all parameters" {
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const source =
        \\fn pick(c: i32, a: &i32, b: &i32) -> &i32 {
        \\    if c > 0 {
        \\        return a;
        \\    };
        \\    return b;
        \\}
        \\
        \\fn f(r: &i32, q: &i32) -> i32 {
        \\    let s = pick(1, r, q);
        \\    *s = 1;
        \\    return 0;
        \\}
        \\
        \\fn main() -> i32 {
        \\    return 0;
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try tc.checkProgram(program);
    // D10 Step 1b (D8-L9 (a)): pick returns a borrow of unknown origin
    // (two return sites), so s is ambiguous and `*s = 1` writes
    // through every parameter.
    try tc.ensureFuncSummaries();
    const pick_decl = tc.funcs.get("pick") orelse return error.TestUnexpectedResult;
    const pick_sum = tc.func_summaries.get(pick_decl) orelse return error.TestUnexpectedResult;
    try std.testing.expect(pick_sum.return_origin[1]);
    try std.testing.expect(pick_sum.return_origin[2]);
    const f_decl = tc.funcs.get("f") orelse return error.TestUnexpectedResult;
    const f_sum = tc.func_summaries.get(f_decl) orelse return error.TestUnexpectedResult;
    try std.testing.expect(f_sum.writes_through[0]);
    try std.testing.expect(f_sum.writes_through[1]);
}

test "SLA ownership ledger: a nested argument owns its suffix and respects shadowing" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    const outer = try Scope.init(arena.allocator(), null);
    defer outer.deinit();
    const inner = try Scope.init(arena.allocator(), outer);
    defer inner.deinit();
    var ty: ast.Type = .infer;
    try outer.define("invoice", &ty, false);
    try inner.define("invoice", &ty, false);
    const left = TypeChecker.FieldPlace{ .root = "invoice", .segs = &.{"billing"} };
    const right = TypeChecker.FieldPlace{ .root = "invoice", .segs = &.{"shipping"} };
    try tc.registerFieldMove(outer, left, "outer");
    const start = tc.pending_field_moves.items.len;
    try tc.registerFieldMove(inner, left, "inner");
    try tc.flushFieldMoves(start);
    try t.expect(tc.fieldPlaceConsumed(inner, left));
    try t.expect(!tc.fieldPlaceConsumed(outer, left));
    try t.expectEqual(start, tc.pending_field_moves.items.len);
    try tc.flushFieldMoves(0);
    try t.expect(tc.fieldPlaceConsumed(outer, left));
    try t.expect(!tc.fieldPlaceConsumed(outer, right));
}

test "SLA ownership ledger: move conflict is diagnosed before recording; siblings and copies remain legal" {
    // Pure checker inputs, no executable program and no allocation of
    // language-level resources. The two actual slots share one binding.
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    const scope = try Scope.init(arena.allocator(), null);
    defer scope.deinit();
    var item = ast.Type{ .user_defined = .{ .name = "String", .generics = &.{} } };
    var array = ast.Type{ .array = .{ .elem = &item, .len = 2 } };
    var scalar = ast.Type{ .primitive = .i64 };
    try scope.define("entries", &array, false);
    try scope.define("price", &scalar, true);
    var root = ast.Node{ .identifier = "entries" };
    var price = ast.Node{ .identifier = "price" };
    var zero = ast.Node{ .literal = .{ .int_val = 0 } };
    var one = ast.Node{ .literal = .{ .int_val = 1 } };
    var left = ast.Node{ .index_expr = .{ .target = &root, .index = &zero } };
    var right = ast.Node{ .index_expr = .{ .target = &root, .index = &one } };
    const effects = [_]control_flow_rules.MacroParamConsumption{ .always, .always };
    try t.expectError(TypeError.UseAfterMove, tc.checkCallArgPlaceOverlaps(null, &.{ &left, &left }, scope, "book", null, 0, &effects));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "UseAfterMove") != null);
    try t.expectError(TypeError.UseAfterMove, tc.checkCallArgPlaceOverlaps(null, &.{ &root, &right }, scope, "book", null, 0, &effects));
    try t.expectEqual(0, tc.pending_field_moves.items.len);
    try t.expectEqual(0, tc.field_moves.items.len);
    try tc.checkCallArgPlaceOverlaps(null, &.{ &price, &price }, scope, "quote", null, 0, &effects);
    try t.expectEqual(0, tc.pending_field_moves.items.len);
    try tc.checkCallArgPlaceOverlaps(null, &.{ &left, &right }, scope, "book", null, 0, &effects);
    try tc.flushFieldMoves(0);
    try t.expectEqual(2, tc.field_moves.items.len);
}

test "SLA ownership ledger: local macro output omission preserves the forwarded input position" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    var ty = ast.Type{ .primitive = .i64 };
    var value = ast.Node{ .identifier = "value" };
    var moved = ast.Node{ .move_expr = .{ .expr = &value } };
    var nested = ast.MacroDecl{ .name = "transfer", .params = &.{ "out", "value" }, .param_types = &.{ &ty, &ty }, .body = &.{&moved} };
    try tc.macros.put(nested.name, &nested);
    var input = ast.Node{ .identifier = "input" };
    var call = ast.Node{ .call_expr = .{ .func_name = "transfer", .generics = &.{}, .args = &.{&input} } };
    const wrapper = ast.MacroDecl{ .name = "relay", .params = &.{ "out", "input" }, .body = &.{&call} };
    try t.expectEqual(control_flow_rules.MacroParamConsumption.always, try tc.macroParamConsumption(&wrapper, 1));
    try t.expectEqual(control_flow_rules.MacroParamConsumption.never, try tc.macroParamConsumption(&wrapper, 0));
    try t.expectEqual(0, try TypeChecker.userMacroOffset(&nested, 2));
    try t.expectEqual(1, try TypeChecker.userMacroOffset(&nested, 1));
    try t.expectError(TypeError.InvalidArgsCount, TypeChecker.userMacroOffset(&nested, 0));
}

test "SLA text ownership: imported inputs keep their declaration roles with or without a result argument" {
    const t = std.testing;
    for ([_]bool{ false, true }) |implicit| {
        var arena = std.heap.ArenaAllocator.init(t.allocator);
        defer arena.deinit();
        var tc = TypeChecker.init(arena.allocator());
        defer tc.deinit();
        tc.check_text_outputs = true;
        const scope = try Scope.init(arena.allocator(), null);
        defer scope.deinit();
        var label = ast.Type{ .user_defined = .{ .name = "String", .generics = &.{} } };
        var labels = ast.Type{ .array = .{ .elem = &label, .len = 3 } };
        var price = ast.Type{ .primitive = .i64 };
        try scope.define("items", &labels, false);
        try scope.define("total", &price, true);
        var out = ast.Node{ .identifier = "total" };
        var source = ast.Node{ .identifier = "items" };
        var indices: [3]ast.Node = undefined;
        var inputs: [3]ast.Node = undefined;
        var args: [4]*ast.Node = undefined;
        args[0] = &out;
        for (&inputs, 0..) |*slot, i| {
            indices[i] = .{ .literal = .{ .int_val = @intCast(i) } };
            slot.* = .{ .index_expr = .{ .target = &source, .index = &indices[i] } };
            args[i + 1] = slot;
        }
        try tc.registerImportedMacro("ISSUE_LINE", 4, 1, null, 0b0010, 0b1000, 0b0001, &.{});
        var call = ast.Node{ .call_expr = .{ .func_name = "ISSUE_LINE", .generics = &.{}, .args = args[@intFromBool(implicit)..] } };
        const plan = lowering_rules.planImportedMacroCall(&tc, call.call_expr) orelse return error.TestUnexpectedResult;
        const mask = tc.importedCallBorrowMask(tc.imported_macros.get("ISSUE_LINE").?, call.call_expr.args.len);
        for (call.call_expr.args, 0..) |_, i| {
            try t.expectEqual(plan.callArgNeedsAddressableSlot(i), mask & (@as(u64, 1) << @intCast(i)) != 0);
        }
        _ = try tc.checkExpr(&call, scope);
        try t.expectEqual(0, tc.pending_field_moves.items.len);
        try t.expectEqual(1, tc.field_moves.items.len);
        for (&inputs, 0..) |*slot, i| {
            const place = tc.placeOfExpr(slot) orelse return error.TestUnexpectedResult;
            try t.expectEqual(i == 1, tc.fieldPlaceConsumed(scope, place));
        }
    }
}

test "SLA ownership ledger: overlapping nested transfers do not commit a second entry" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    const scope = try Scope.init(arena.allocator(), null);
    defer scope.deinit();
    var ty: ast.Type = .infer;
    try scope.define("invoice", &ty, false);
    const whole = TypeChecker.FieldPlace{ .root = "invoice", .segs = &.{"billing"} };
    const leaf = TypeChecker.FieldPlace{ .root = "invoice", .segs = &.{ "billing", "label" } };
    try tc.registerFieldMove(scope, whole, "outer");
    const start = tc.pending_field_moves.items.len;
    try tc.registerFieldMove(scope, leaf, "inner");
    try tc.flushFieldMoves(start);
    try t.expectError(TypeError.UseAfterMove, tc.flushFieldMoves(0));
    try t.expectEqual(1, tc.field_moves.items.len);
    try t.expect(std.mem.indexOf(u8, tc.last_error, "inner") != null);
}

test "SLA ownership ledger: ordinary nested macro output and disjoint reads typecheck" {
    const parser_mod = @import("parser.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\macro take_label(out: String, value: String) {
        \\    out = ^value;
        \\}
        \\macro ship(out: String, label: String) {
        \\    out = take_label(label);
        \\}
        \\fn courier(value: String) -> String {
        \\    return ship(value);
        \\}
        \\fn combine(left: i64, right: i64) -> i64 {
        \\    return left + right;
        \\}
        \\fn total(values: [i64; 2]) -> i64 {
        \\    return combine(values[0], values[1]);
        \\}
    ;
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try tc.checkProgram(program);
}

test "SLA text ownership: independent branch initializers and a later replacement" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var proof = std.AutoHashMap(*const ast.Node, void).init(arena.allocator());
    defer proof.deinit();
    var dest = ast.Node{ .identifier = "output" };
    var first = ast.Node{ .identifier = "north" };
    var second = ast.Node{ .identifier = "south" };
    var final = ast.Node{ .identifier = "winner" };
    var a = ast.Node{ .assign_stmt = .{ .target = &dest, .value = &first } };
    var b = ast.Node{ .assign_stmt = .{ .target = &dest, .value = &second } };
    var replace = ast.Node{ .assign_stmt = .{ .target = &dest, .value = &final } };
    var test_flag = ast.Node{ .identifier = "flag" };
    var choice = ast.Node{ .if_expr = .{ .cond = &test_flag, .then_block = &.{&a}, .else_block = &.{&b} } };
    var stmt = ast.Node{ .expr_stmt = &choice };
    try std.testing.expect(try TypeChecker.markOutputInitializers(&proof, &.{ &stmt, &replace }, "output"));
    try std.testing.expectEqual(2, proof.count());
    try std.testing.expect(proof.contains(&a));
    try std.testing.expect(proof.contains(&b));
    try std.testing.expect(!proof.contains(&replace));
    proof.clearRetainingCapacity();
    choice.if_expr.else_block = null;
    try std.testing.expectError(TypeError.UseBeforeInit, TypeChecker.markOutputInitializers(&proof, &.{&stmt}, "output"));
    try std.testing.expect(!try TypeChecker.markOutputInitializers(&proof, &.{}, "output"));
    try std.testing.expectError(TypeError.UseBeforeInit, TypeChecker.markOutputInitializers(null, &.{&stmt}, "output"));
}

test "SLA text ownership: absent proof and initialized output have distinct diagnostics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try std.testing.expect(!tc.check_text_outputs);
    const string = ast.Type{ .user_defined = .{ .name = "String", .generics = &.{} } };
    var decl = ast.MacroDecl{ .name = "label", .params = &.{"out"}, .body = &.{} };
    try std.testing.expectError(TypeError.UseBeforeInit, tc.planTextMacroOutput(&decl, &string, null));
    try std.testing.expect(std.mem.startsWith(u8, tc.last_error, "MacroOutputNotInitialized: macro label"));
    var slot = ast.Node{ .identifier = "out" };
    var text = ast.Node{ .identifier = "text" };
    var store = ast.Node{ .assign_stmt = .{ .target = &slot, .value = &text } };
    decl.body = &.{&store};
    try tc.planTextMacroOutput(&decl, &string, null);
}

test "SLA text ownership: per-element captures are read-only at owning transfer edges" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const outer = try Scope.init(alloc, null);
    defer outer.deinit();
    const frame = try Scope.init(alloc, outer);
    defer frame.deinit();
    const body = try Scope.init(alloc, frame);
    defer body.deinit();
    const label = try tc.makeStringType();
    var labels = ast.Type{ .array = .{ .elem = label, .len = 2 } };
    try outer.define("label", label, false);
    try outer.define("labels", &labels, false);
    const owner = outer.lookupLocal("label").?;
    const field = TypeChecker.FieldPlace{ .root = "labels", .segs = &.{"0"} };
    tc.text_repeated_scope = frame;
    try t.expectError(TypeError.CompileError, tc.consumeBinding(body, "label", owner, "argument"));
    try t.expect(std.mem.startsWith(u8, tc.last_error, "ClosureCaptureMove:"));
    try t.expectEqual(ValueState.active, owner.state);
    try t.expectError(TypeError.CompileError, tc.registerFieldMove(body, field, "argument"));
    try t.expectError(TypeError.CompileError, tc.commitFieldMove(body, field, "binding"));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "labels.0") != null);
    try t.expectEqual(0, tc.pending_field_moves.items.len);
    try t.expectEqual(0, tc.field_moves.items.len);
    // A same-spelled callback parameter belongs to this invocation.
    try frame.define("label", label, true);
    try tc.consumeBinding(body, "label", body.lookup("label").?, "argument");
    try t.expectEqual(ValueState.consumed, frame.lookupLocal("label").?.state);
    try t.expectEqual(ValueState.active, owner.state);
    tc.text_repeated_scope = null;
    try tc.consumeBinding(outer, "label", owner, "argument");
    try t.expectEqual(ValueState.consumed, owner.state);
}

test "SLA text ownership: one invocation right follows the closure across aliases and branches" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const origin = try Scope.init(alloc, null);
    defer origin.deinit();
    const body = try Scope.init(alloc, origin);
    defer body.deinit();
    const label = try tc.makeStringType();
    try origin.define("label", label, false);
    var capture = TypeChecker.TextCapture{ .scope = body };
    tc.text_capture = &capture;
    try tc.consumeBinding(body, "label", origin.lookupLocal("label").?, "argument");
    tc.text_capture = null;
    var ty = ast.Type{ .closure = .{ .params = &.{}, .ret = label } };
    var distinct = ty;
    try tc.recordTextOnce(&ty, origin, capture.owner.?);
    try origin.define("issue", &ty, false);
    try origin.define("alias", &ty, false);
    const alias_ty = origin.lookupLocal("alias").?.ty;
    try t.expectError(TypeError.CompileError, tc.checkTextClosureUse(alias_ty, "map", true));
    const entry = tc.snapshotBranchPlaceLens();
    tc.text_probing_overload = true;
    try tc.checkTextClosureUse(alias_ty, "alias", false);
    tc.text_probing_overload = false;
    try t.expectEqual(entry.moves, tc.field_moves.items.len);
    try tc.checkTextClosureUse(alias_ty, "alias", false);
    try t.expectError(TypeError.UseAfterMove, tc.checkTextClosureUse(&ty, "issue", false));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "label") != null);
    try t.expectEqual(entry.moves + 1, tc.field_moves.items.len);
    // The alternate branch starts at the original state, not at the end
    // of its sibling. A separate non-consuming callback stays reusable.
    tc.truncateBranchPlaces(entry);
    try tc.checkTextClosureUse(&ty, "issue", false);
    try tc.checkTextClosureUse(&distinct, "copy", false);
    try tc.checkTextClosureUse(&distinct, "copy", false);
    try t.expectEqual(entry.moves + 1, tc.field_moves.items.len);
}

test "SLA text ownership: one legal dispatch claims its literal through an alias" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const source =
        \\fn post_label(label: String, postage: u64) -> u64 {
        \\    return len(label) + postage;
        \\}
        \\fn total() -> u64 {
        \\    let cargo: String = "Train";
        \\    let dispatch = |fee: u64| post_label(cargo, fee);
        \\    let invoice = dispatch;
        \\    return invoice(3);
        \\}
    ;
    var parser = @import("parser.zig").Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    tc.check_text_outputs = true;
    try tc.checkProgram(program);
    try t.expectEqual(1, tc.text_once.count());
    var once = tc.text_once.valueIterator();
    const right = once.next().?;
    try t.expectEqualStrings("cargo", right.claim.place.root);
    try t.expect(TypeChecker.fieldMoveRecorded(tc.field_moves.items, right.claim));
}

test "SLA text ownership: channel transfer proof belongs to the consumed argument only" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    const scope = try Scope.init(alloc, null);
    defer scope.deinit();
    const label = try tc.makeStringType();
    var labels = ast.Type{ .array = .{ .elem = label, .len = 2 } };
    var count = ast.Type{ .primitive = .u64 };
    var packet = ast.Node{ .identifier = "packet" };
    var units = ast.Node{ .identifier = "units" };
    try scope.define("packet", &labels, false);
    try scope.define("units", &count, false);
    tc.check_text_outputs = true;
    try t.expect(tc.textTransferredChanArgument(&packet, scope) == null);
    const param = ast.Param{ .name = "value", .ty = &labels, .is_borrow = false, .is_move = false };
    try tc.consumeCallArgIfMoved(scope, param, &packet, &labels, "send");
    try t.expect(tc.textTransferredChanArgument(&packet, scope) == &packet);
    try t.expect(tc.textTransferredChanArgument(&units, scope) == null);
    const child = try Scope.init(alloc, scope);
    defer child.deinit();
    try child.define("packet", &labels, false);
    try t.expect(tc.textTransferredChanArgument(&packet, child) == null);
    tc.check_text_outputs = false;
    try t.expect(tc.textTransferredChanArgument(&packet, scope) == null);
}

test "SLA text returns: declaration, empty and statement-only bodies have distinct requirements" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    tc.check_text_outputs = true;
    var rate = ast.Type{ .primitive = .u64 };
    var fee = ast.FuncDecl{
        .name = "parcel_rate",
        .is_decl_only = true,
        .is_inline = false,
        .generics = &.{},
        .params = &.{},
        .ret_ty = &rate,
        .body = &.{},
    };
    try tc.checkFunc(&fee);
    fee.is_decl_only = false;
    try t.expectError(TypeError.TypeMismatch, tc.checkFunc(&fee));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "MissingReturn: function 'parcel_rate'") != null);
    var base = ast.Node{ .literal = .{ .int_val = 7 } };
    var local = ast.Node{ .let_stmt = .{ .name = "base", .ty = &rate, .value = &base } };
    fee.body = &.{&local};
    tc.last_error = "";
    try t.expectError(TypeError.TypeMismatch, tc.checkFunc(&fee));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "MissingReturn: function 'parcel_rate'") != null);
    var nothing = ast.Type{ .primitive = .void_type };
    fee.ret_ty = &nothing;
    try tc.checkFunc(&fee);
}

test "SLA text returns: an early return or a diverging block does not fall through" {
    const t = std.testing;
    var basis = ast.Node{ .literal = .{ .int_val = 7 } };
    var value = ast.Node{ .return_stmt = .{ .value = &basis } };
    var local = ast.Node{ .let_stmt = .{ .name = "base", .ty = null, .value = &basis } };
    var block = ast.Node{ .block_stmt = .{ .body = &.{ &value, &local } } };
    try t.expect(!TypeChecker.textCanReachValueEnd(&.{&block}));
    block.block_stmt.body = &.{&local};
    try t.expect(TypeChecker.textCanReachValueEnd(&.{&block}));
    var condition = ast.Node{ .literal = .{ .bool_val = true } };
    var loop = ast.Node{ .while_stmt = .{ .cond = &condition, .body = &.{&local} } };
    try t.expect(!TypeChecker.textCanReachValueEnd(&.{&loop}));
    var leave = ast.Node{ .break_stmt = .{} };
    loop.while_stmt.body = &.{&leave};
    try t.expect(TypeChecker.textCanReachValueEnd(&.{&loop}));
}

test "SLA text ownership: variant input is assigned to one constructor and shadowing is local" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const scope = try Scope.init(alloc, null);
    defer scope.deinit();
    const child = try Scope.init(alloc, scope);
    defer child.deinit();
    const label = try tc.makeStringType();
    var name = ast.Node{ .identifier = "label" };
    try scope.define("label", label, true);
    tc.global_scope = scope;
    defer tc.global_scope = null;
    try t.expectError(TypeError.InvalidBorrow, tc.consumeTextAggregateSource(scope, &name, label, "Some"));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "static constant") != null);
    try t.expectEqual(ValueState.active, scope.lookupLocal("label").?.state);
    try child.define("label", label, true);
    var sealed = ast.Node{ .call_expr = .{ .func_name = "Some", .generics = &.{}, .args = &.{&name} } };
    tc.text_probing_overload = true;
    _ = try tc.checkExpr(&sealed, child);
    try t.expectEqual(ValueState.active, child.lookupLocal("label").?.state);
    tc.text_probing_overload = false;
    _ = try tc.checkExpr(&sealed, child);
    try t.expectEqual(ValueState.active, scope.lookupLocal("label").?.state);
    try t.expectEqual(ValueState.consumed, child.lookupLocal("label").?.state);
    try t.expectError(TypeError.UseAfterMove, tc.checkExpr(&name, child));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "Some") != null);
    try t.expect(std.mem.startsWith(u8, tc.last_error, "UseAfterMove:"));
    var count = ast.Type{ .primitive = .u64 };
    var count_expr = ast.Node{ .identifier = "count" };
    try scope.define("count", &count, true);
    try tc.consumeTextAggregateSource(scope, &count_expr, &count, "Ok");
    try t.expectEqual(ValueState.active, scope.lookupLocal("count").?.state);
}

test "SLA text ownership: borrowed payload stays borrowed and its owner waits for release" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const scope = try Scope.init(alloc, null);
    defer scope.deinit();
    const label = try tc.makeStringType();
    var borrow = ast.Type{ .borrow = label };
    try scope.define("label", label, false);
    try scope.define("view", &borrow, false);
    var origin = ast.Node{ .identifier = "label" };
    var view = ast.Node{ .identifier = "view" };
    try tc.registerFieldBorrow(scope, .{ .root = "label", .segs = &.{} }, "view");
    try tc.consumeTextAggregateSource(scope, &view, &borrow, "Some");
    try t.expectEqual(ValueState.active, scope.lookupLocal("view").?.state);
    try t.expectError(TypeError.InvalidBorrow, tc.consumeTextAggregateSource(scope, &origin, label, "Err"));
    try t.expect(std.mem.startsWith(u8, tc.last_error, "BorrowConflict:"));
    try t.expectEqual(ValueState.active, scope.lookupLocal("label").?.state);
    tc.dropFieldBorrowsOf(scope, "view");
    try tc.consumeTextAggregateSource(scope, &origin, label, "Err");
    try t.expectEqual(ValueState.consumed, scope.lookupLocal("label").?.state);
}

test "SLA text ownership: constructor projections use the same held and pending place proofs" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const scope = try Scope.init(alloc, null);
    defer scope.deinit();
    const label = try tc.makeStringType();
    var pair = ast.Type{ .tuple = .{ .elems = &.{ label, label } } };
    try scope.define("pair", &pair, false);
    var root = ast.Node{ .identifier = "pair" };
    var first = ast.Node{ .field_expr = .{ .expr = &root, .field_name = "0" } };
    const left = TypeChecker.FieldPlace{ .root = "pair", .segs = &.{"0"} };
    const right = TypeChecker.FieldPlace{ .root = "pair", .segs = &.{"1"} };
    try tc.registerFieldMove(scope, right, "other");
    try t.expectError(TypeError.UseAfterMove, tc.consumeTextAggregateSource(scope, &root, &pair, "Route"));
    try t.expectEqual(ValueState.active, scope.lookupLocal("pair").?.state);
    try tc.consumeTextAggregateSource(scope, &first, label, "Route");
    try t.expect(tc.fieldPlaceConsumed(scope, left));
    try t.expect(!tc.fieldPlaceConsumed(scope, right));
    try tc.flushFieldMoves(0);
    try t.expect(tc.fieldPlaceConsumed(scope, right));
    try t.expectEqual(2, tc.field_moves.items.len);
}

test "SLA text ownership: owning tuple entries leave the source scope but scalar entries do not" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const scope = try Scope.init(alloc, null);
    defer scope.deinit();
    const text = try tc.makeStringType();
    var price = ast.Type{ .primitive = .i32 };
    var name = ast.Node{ .identifier = "name" };
    var units = ast.Node{ .identifier = "units" };
    try scope.define("name", text, true);
    try scope.define("units", &price, true);
    var line = ast.Node{ .tuple_literal = .{ .elements = &.{ &name, &units } } };
    _ = try tc.checkExpr(&line, scope);
    try t.expectEqual(ValueState.consumed, scope.lookupLocal("name").?.state);
    try t.expectEqual(ValueState.active, scope.lookupLocal("units").?.state);
    try t.expectError(TypeError.UseAfterMove, tc.checkExpr(&name, scope));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "tuple constructor") != null);
}

test "SLA text ownership: a local const record fill carries the actual store proof" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const scope = try Scope.init(alloc, null);
    defer scope.deinit();
    const text = try tc.makeStringType();
    var label = ast.Node{ .identifier = "label" };
    try scope.define("label", text, true);
    var ty = ast.Type{ .user_defined = .{ .name = "Packing", .generics = &.{} } };
    var decl = ast.StructDecl{ .name = "Packing", .generics = &.{}, .fields = &.{.{ .name = "address", .ty = text }} };
    try tc.structs.put("Packing", &decl);
    var fill = ast.Node{ .struct_literal = .{ .ty = &ty, .fields = &.{.{ .name = "address", .value = &label }} } };
    _ = try tc.checkExpr(&fill, scope);
    try t.expect(tc.literal_consumed_values.contains(&label));
    try t.expectEqual(ValueState.consumed, scope.lookupLocal("label").?.state);
    try t.expectError(TypeError.UseAfterMove, tc.checkExpr(&label, scope));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "Packing.address") != null);
}

test "SLA text ownership: builtin wrappers preserve the owned arm without adopting a borrow" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const scope = try Scope.init(alloc, null);
    defer scope.deinit();
    const label = try tc.makeStringType();
    var count = ast.Type{ .primitive = .u32 };
    var borrowed = ast.Type{ .borrow = label };
    var address = ast.Type{ .pointer = label };
    const readable = try tc.makeOptionType(&borrowed);
    const copy = try tc.makeResultType(&count, readable);
    try t.expect(!tc.literalFieldOwnsHandles(copy, 0));
    try t.expect(!tc.literalFieldOwnsHandles(try tc.makeOptionType(&address), 0));
    try t.expect(!tc.literalFieldOwnsHandles(&borrowed, 0));

    const delivery = try tc.makeResultType(&count, try tc.makeOptionType(label));
    const pickup = try tc.makeOptionType(try tc.makeResultType(label, &count));
    try t.expect(tc.literalFieldOwnsHandles(delivery, 0));
    try t.expect(tc.literalFieldOwnsHandles(pickup, 0));
    try scope.define("delivery", delivery, true);
    var source = ast.Node{ .identifier = "delivery" };
    var store = ast.Node{ .call_expr = .{ .func_name = "Some", .generics = &.{}, .args = &.{&source} } };
    _ = try tc.checkExpr(&store, scope);
    try t.expectEqual(ValueState.consumed, scope.lookupLocal("delivery").?.state);
    try t.expectError(TypeError.UseAfterMove, tc.checkExpr(&source, scope));
    try t.expect(std.mem.indexOf(u8, tc.last_error, "Some") != null);
}

test "SLA text ownership: MPSC checks the cargo word separately from the endpoint borrow" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const scope = try Scope.init(alloc, null);
    defer scope.deinit();

    var scalar = ast.Type{ .primitive = .i32 };
    var wide = ast.Type{ .primitive = .u64 };
    try tc.checkTextMpscWord(&scalar, "Sender.send");
    try tc.checkTextMpscWord(&wide, "Receiver.recv");
    const label = try tc.makeStringType();
    var view = ast.Type{ .borrow = &scalar };
    try t.expectError(TypeError.TypeMismatch, tc.checkTextMpscWord(label, "Sender.send"));
    try t.expect(std.mem.startsWith(u8, tc.last_error, "MpscPayloadUnsupported: Sender.send"));
    try t.expectError(TypeError.TypeMismatch, tc.checkTextMpscWord(&view, "Receiver.recv"));
    try t.expect(std.mem.startsWith(u8, tc.last_error, "MpscPayloadUnsupported: Receiver.recv"));

    var factory = ast.Node{ .call_expr = .{ .func_name = "channel", .associated_target = "mpsc", .generics = &.{&scalar}, .args = &.{} } };
    const pair = try tc.checkExpr(&factory, scope);
    try t.expect(pair.* == .tuple and pair.tuple.elems.len == 2);
    const sender = pair.tuple.elems[0];
    const receiver = pair.tuple.elems[1];
    try t.expect(TypeChecker.senderInnerType(sender).?.primitive == .i32);
    try t.expect(TypeChecker.receiverInnerType(receiver).?.primitive == .i32);
    try scope.define("outbox", sender, true);
    try scope.define("inbox", receiver, true);
    try scope.define("units", &scalar, true);
    var tx = ast.Node{ .identifier = "outbox" };
    var rx = ast.Node{ .identifier = "inbox" };
    var item = ast.Node{ .identifier = "units" };
    var put = ast.Node{ .call_expr = .{ .func_name = "send", .generics = &.{}, .args = &.{ &tx, &item } } };
    var get = ast.Node{ .call_expr = .{ .func_name = "recv", .generics = &.{}, .args = &.{&rx} } };
    _ = try tc.checkExpr(&put, scope);
    const received = try tc.checkExpr(&get, scope);
    try t.expect(TypeChecker.resultOkType(received).?.primitive == .i32);
    for ([_][]const u8{ "outbox", "inbox", "units" }) |name| {
        try t.expectEqual(ValueState.active, scope.lookupLocal(name).?.state);
    }

    // A different declared width cannot be silently instantiated as i32.
    var other = ast.Node{ .call_expr = .{ .func_name = "channel", .associated_target = "mpsc", .generics = &.{&wide}, .args = &.{} } };
    try t.expectError(TypeError.TypeMismatch, tc.checkExpr(&other, scope));
    try t.expect(std.mem.startsWith(u8, tc.last_error, "MpscChannelTypeUnsupported:"));
}

test "SLA text integer window: one receiver visit per frame, no sharing across scopes" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    var prices = ast.Node{ .identifier = "prices" };
    var iter = ast.Node{ .call_expr = .{ .func_name = "iter", .generics = &.{}, .args = &.{&prices} } };
    var n = ast.Node{ .literal = .{ .int_val = 2 } };
    var take = ast.Node{ .call_expr = .{ .func_name = "take", .generics = &.{}, .args = &.{ &iter, &n } } };
    var sum = ast.Node{ .call_expr = .{ .func_name = "sum", .generics = &.{}, .args = &.{&take} } };
    var narrow = ast.Type{ .primitive = .i32 };
    var wide = ast.Type{ .primitive = .u64 };
    var a = ast.Type{ .array = .{ .elem = &narrow, .len = 3 } };
    const v = try tc.makeVecType(&wide);
    for ([_]*ast.Type{ &a, v }, [_]*ast.Type{ &narrow, &wide }) |collection, elem| {
        const scope = try Scope.init(alloc, null);
        defer scope.deinit();
        try scope.define("prices", collection, false);
        tc.test_expr_visits = 0;
        const result = try tc.checkExpr(&sum, scope);
        try t.expectEqual(elem.primitive, result.primitive);
        try t.expectEqual(5, tc.test_expr_visits);
        try t.expect(tc.expr_types.get(&take).? == collection);
        try t.expect(tc.expr_types.get(&iter).? == collection);
    }
}

test "SLA text scope states: the two invoice branches both initialize the local amount" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\fn receipt(include_tax: bool) -> i32 {
        \\    var amount: i32;
        \\    var subtotal: i32;
        \\    {
        \\        var amount: i32;
        \\        if include_tax { amount = 12; } else { amount = 9; };
        \\        subtotal = amount;
        \\    }
        \\    amount = 7;
        \\    return amount + subtotal;
        \\}
    ;
    var parser = @import("parser.zig").Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    tc.check_text_outputs = true;
    try tc.checkProgram(program);
}

test "SLA text scope states: branch and loop boundaries retain separate outer obligations" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const outer = try Scope.init(alloc, null);
    defer outer.deinit();
    const inner = try Scope.init(alloc, outer);
    defer inner.deinit();
    var ty = ast.Type{ .primitive = .i32 };
    try outer.defineWithState("amount", &ty, false, .uninitialized);
    try inner.define("amount", &ty, false);
    var before = try tc.saveScopeStates(inner);
    defer before.deinit();
    const top = outer.lookupLocal("amount").?;
    const local = inner.lookupLocal("amount").?;
    top.state = .active;
    tc.restoreUninitializedFromSaved(inner, &before);
    try t.expectEqual(ValueState.uninitialized, top.state);
    try t.expectEqual(ValueState.active, local.state);
    top.state = .consumed;
    var first = try tc.saveScopeStates(inner);
    defer first.deinit();
    local.state = .uninitialized;
    var second = try tc.saveScopeStates(inner);
    defer second.deinit();
    tc.restoreScopeStates(inner, &first);
    try t.expectEqual(ValueState.consumed, top.state);
    try t.expectEqual(ValueState.active, local.state);
    try tc.mergeMultiBranchScopeStates(inner, &before, &.{ first, second }, &.{ &.{}, &.{} });
    try t.expectEqual(ValueState.consumed, top.state);
    try t.expectEqual(ValueState.uninitialized, local.state);
    var name = ast.Node{ .identifier = "amount" };
    try t.expectError(TypeError.UseBeforeInit, tc.checkExpr(&name, inner));
    try t.expectError(TypeError.UseAfterMove, tc.checkExpr(&name, outer));
}

test "SLA text local loans: distinct local price records can each lend their cents field" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\struct Rate { cents: i32, days: i32, }
        \\fn cost() -> i32 {
        \\    let price = Rate { cents: 11, days: 2 };
        \\    let charge = &price.cents;
        \\    var tax: i32;
        \\    {
        \\        let price = Rate { cents: 2, days: 1 };
        \\        let fee = &price.cents;
        \\        tax = *fee;
        \\    }
        \\    return *charge + tax;
        \\}
    ;
    var parser = @import("parser.zig").Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    var tc = TypeChecker.init(arena.allocator());
    defer tc.deinit();
    tc.check_text_outputs = true;
    try tc.checkProgram(program);
}

test "SLA text local loans: outer loan survives shadowing and ambiguous overlaps stay conflicts" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tc = TypeChecker.init(alloc);
    defer tc.deinit();
    tc.check_text_outputs = true;
    const outer = try Scope.init(alloc, null);
    defer outer.deinit();
    const inner = try Scope.init(alloc, outer);
    defer inner.deinit();
    var price = ast.Type{ .primitive = .i32 };
    var rates = ast.Type{ .array = .{ .elem = &price, .len = 2 } };
    var loan = ast.Type{ .borrow = &price };
    var first = ast.Node{ .literal = .{ .int_val = 1 } };
    var last = ast.Node{ .literal = .{ .int_val = 2 } };
    var base = ast.Node{ .array_literal = .{ .elements = &.{ &first, &last } } };
    var local = ast.Node{ .array_literal = .{ .elements = &.{ &last, &first } } };
    try outer.define("rates", &rates, false);
    outer.lookupLocal("rates").?.init_node = &base;
    try inner.define("rates", &rates, false);
    inner.lookupLocal("rates").?.init_node = &local;
    try outer.define("a", &loan, false);
    try inner.define("b", &loan, false);
    const left = TypeChecker.FieldPlace{ .root = "rates", .segs = &.{"0"} };
    const right = TypeChecker.FieldPlace{ .root = "rates", .segs = &.{"1"} };
    const unknown = TypeChecker.FieldPlace{ .root = "rates", .segs = &.{"*"} };
    try tc.registerDeclaredBorrow(outer, left, "a", true);
    try t.expect(tc.liveFieldBorrowConflict(inner, left) == null);
    try t.expect(tc.rootHasLiveFieldBorrow(inner, "rates") == null);
    try tc.registerDeclaredBorrow(inner, left, "b", true);
    for ([_]*Scope{ outer, inner }) |scope| {
        try t.expect(tc.liveFieldBorrowConflict(scope, left) != null);
        try t.expect(tc.liveFieldBorrowConflict(scope, right) == null);
        try t.expect(tc.liveFieldBorrowConflict(scope, unknown) != null);
        try t.expect(tc.rootHasLiveFieldBorrow(scope, "rates") != null);
    }
    tc.dropFieldBorrowsOf(inner, "b");
    try t.expect(tc.liveFieldBorrowConflict(inner, left) == null);
    try t.expect(tc.liveFieldBorrowConflict(outer, left) != null);
    try outer.define("alias", &loan, false);
    try tc.registerFieldBorrow(outer, left, "alias");
    try t.expect(tc.liveFieldBorrowConflict(inner, left) != null);
}
