//! jihoo ③ — drop insertion (Pass A) / trimming (Pass B) separation.
//!
//! Write-first implementation, round 1 (2026-11-28, Muse 19699).
//! Design: DESIGN-drop-separation.md (Pass A/B split, invariants I1–I7),
//! PASS-A-ENUMERATION.md (insertion points A1–A12),
//! IR-SKELETON.md (drop record fields, invariants IR-I1–IR-I7),
//! RESULT-a1-source-check-round4.md (all 8 UNCONFIRMED points resolved
//! against committed plugin source b621487e).
//!
//! Round-1 scope (non-dependent parts only; the five voting questions
//! Q1/Q2/Q3/Q5/Q6 are NOT decided here — see DESIGN-DECISIONS-PENDING.md):
//!   * The drop record (the IR between Pass A and Pass B) with the
//!     fields from IR-SKELETON §1: id, local, key, site, kind,
//!     taint facts (recorded as key + clone_covered/taint_covered),
//!     flag slot (present, unfilled), origin, status.
//!   * Pass A: materialize records from a scope-exit cleanup list
//!     (insertion points A1–A6, A8–A12 as established; A7 panic edges
//!     insert nothing today — the factual part is CONFIRMED, the policy
//!     decision stays open).
//!   * Pass B: trim records to kept/deleted via the MoveFacts interface.
//!     Delete rule (round 1): the local was consumed on ALL paths to
//!     this exit AND its release is skippable (no live special handle).
//!     The all-paths part holds because branch-scoped cleanup clones
//!     and restores the consumed state (emitBranchScopedCleanupList),
//!     so consumption visible at an exit site is consumption on every
//!     path reaching it — a genuine all-paths proof from the checker's
//!     own move tracking, not from the union taint. This mirrors the
//!     fused emission's whole-local delete (emitRelease's consumed
//!     early-return) exactly, so the separated path emits byte-identical
//!     .sa to the fused path (verified by A/B diff — see
//!     RESULT-jihoo-drop-sep-round1.md).
//!   * The flag-guarded outcome exists in the vocabulary but is NOT
//!     produced this round: it needs Q2 (flag representation) and the
//!     all-paths-vs-some-paths proof procedure (Q3/Q5). Records whose
//!     key is covered by union taint carry needs_flag=true so a later
//!     round can upgrade them.
//!   * Kill switch (Q1 ruling, Muse 20831, round 2): JIHOO_DROP_SEP.
//!     Set to a non-empty value other than "0" to disable the whole ③
//!     separation and restore the fused elaborator (design I6). Unset or
//!     "0" enables the separation (default).
//!
//! Round-2 scope (Muse 20831 ballot; see DESIGN-DECISIONS-PENDING.md):
//!   * Q1: kill switch renamed JIHOO_NO_ELAB -> JIHOO_DROP_SEP.
//!   * Q5 per_field: per-field records (A11) — a deep_struct / tuple
//!     local gets one record per owned field (key "local.field" /
//!     "local.index") plus its husk record (key == local); Pass B
//!     decides each field on the checker's per-node snapshot (Q3).
//!   * Q3 checker_proof_only: a field record is deleted only on the
//!     checker's per-node snapshot covering its key at the exit;
//!     the whole-program union NEVER justifies a delete (Pass A
//!     records taint_covered=false when there is no exit node).
//!     Whole-local deletes stay on consumed_bindings as in round 1.
//!   * Q2 flag-guarded drops are DEFERRED — not implemented.
//!   * Q6 equivalence_trio: the landing gate is the equivalence trio
//!     only (unit suite name-set, A/B .sa diff, corpus runs) — no
//!     bench / memory harness.
//!
//! Deliberately NOT done this round (follow-up, see the RESULT):
//!   * Flag-guarded emission (Q2 — deferred by the ballot until the
//!     Q5 per-field scope lands and is re-discussed).
//!   * Site attribution for branch-scoped lists is best-effort A3
//!     (the checker does not stamp cleanup lists with their site yet).

const std = @import("std");
const lowering_rules = @import("lowering_rules.zig");

/// Insertion points (PASS-A-ENUMERATION.md §1). A7 inserts nothing
/// today (no drops on panic edges — factual part CONFIRMED by the A1
/// round-4 check; the insert-or-not policy stays open for the
/// implementation round).
pub const DropSite = enum {
    a1_function_exit,
    a2_early_return,
    a3_block_exit,
    a4_loop_exit,
    a5_loop_body_exit,
    a6_break_continue,
    a7_panic_edge,
    a8_binding,
    a9_explicit_release,
    a10_struct_temp,
    a11_field_move,
    a12_select_arm,

    pub fn label(self: DropSite) []const u8 {
        return switch (self) {
            .a1_function_exit => "A1",
            .a2_early_return => "A2",
            .a3_block_exit => "A3",
            .a4_loop_exit => "A4",
            .a5_loop_body_exit => "A5",
            .a6_break_continue => "A6",
            .a7_panic_edge => "A7",
            .a8_binding => "A8",
            .a9_explicit_release => "A9",
            .a10_struct_temp => "A10",
            .a11_field_move => "A11",
            .a12_select_arm => "A12",
        };
    }
};

/// What a drop frees (IR-SKELETON §1 `kind`). `deep` recurses into
/// heap fields and frees the Box payload shell with an explicit
/// `call @sa_mem_free` (the Box fix's shape). `shallow` is the plain
/// `!name` / container free. `container_only` is a VEC_CLONE result:
/// free buffer + header, never the payload (design I3). `box_shell`
/// is a Box drop (shell free + cell free + payload recursion are the
/// one drop of one local, not two records — IR-SKELETON §2).
/// `box_cell` is reserved for the cell free inside a Box drop should a
/// later round need to name it separately; it is not produced here.
pub const DropKind = enum {
    deep,
    shallow,
    container_only,
    box_shell,
    box_cell,
};

/// Pass B outcome per record (design §3.2). `flag_guarded` exists in
/// the vocabulary but is NOT produced this round (needs Q2 + Q3/Q5).
pub const DropStatus = enum {
    inserted,
    kept,
    deleted,
    flag_guarded,
};

/// Which fact justified a record's status. `consumed` is the
/// all-paths move proof (consumed_bindings at the site) for a husk
/// record. `snapshot_taint` is the checker's per-node snapshot
/// covering a FIELD record's key at the exit (Q3 checker_proof_only:
/// the per-node snapshot is the checker proof for a field delete;
/// the whole-program union never justifies a delete). `clone_taint`
/// is a recorded fact, not a decision: it marks that the clone taint
/// covers the key, which is what a later round's flag-guarded
/// outcome will consult.
pub const DropEvidence = enum {
    none,
    consumed,
    snapshot_taint,
    clone_taint,
};

/// One drop Pass A inserted (IR-SKELETON §1). The skeleton's
/// `taint_refs` field is represented here as `key` + `clone_covered` /
/// `taint_covered`: the facts consulted are dropTaintCoversAt(node, key)
/// and dropCloneCoversAt(node, key), both keyed by this record's own
/// key, so the key itself is the reference. `flag` (the skeleton's
/// flag slot) is present as `needs_flag` + the decision note until Q2
/// fixes the spelling; no flag value is stored yet.
pub const DropRecord = struct {
    /// 1-based, scoped to the exit site this record belongs to.
    id: u32,
    /// The owned local (resolved register name).
    local: []const u8,
    /// Taint key for this drop unit: == local for a husk record,
    /// "local.field" / "local.index" for a per-field record (Q5,
    /// round 2 — A11). The field key is what the per-node snapshot
    /// query and the emission's per-field gate both consult.
    key: []const u8,
    /// True for a per-field record (key != local); false for the
    /// husk record of a local (key == local). Pass B's delete rule
    /// differs by shape (see trim()).
    is_field: bool,
    site: DropSite,
    kind: DropKind,
    /// Exit identity for diagnostics (caller-provided, e.g. "stmt-exit").
    origin: []const u8,
    status: DropStatus,
    evidence: DropEvidence,
    /// dropCloneCoversAt(node, key): this local is a VEC_CLONE result
    /// sharing its payload with the source (design I3).
    clone_covered: bool,
    /// dropTaintCoversAt at the exit node: the checker's per-node
    /// snapshot covers this key (moved on SOME path — the snapshot
    /// unions branch arms, so this is NOT an all-paths proof on its
    /// own; see trim() for why it still justifies a FIELD delete:
    /// the delete mirrors the emission's own per-field gate on the
    /// same query, so the separated path stays byte-identical to
    /// the fused path). False when there is no exit node — the
    /// whole-program union fallback NEVER feeds a delete (Q3).
    /// For a husk record this is recorded only and never deletes.
    taint_covered: bool,
    /// True when this kept record's key is union-taint-covered: a
    /// later round (Q2 flag spelling + Q3/Q5 proof procedure) may
    /// upgrade it to flag_guarded or deleted. False for deleted
    /// records and for records with no taint cover.
    needs_flag: bool,
    /// Short human-readable note for the decision (static string).
    decision_note: []const u8,
};

/// One drop unit Pass A is asked to materialize. The caller (codegen)
/// supplies the kind and the recorded taint facts; Pass A only assigns
/// ids and the initial status (it knows nothing about moves).
pub const DropItem = struct {
    local: []const u8,
    key: []const u8,
    /// True for a per-field item (key "local.field" / "local.index");
    /// false (default) for the husk item of a local (key == local).
    is_field: bool = false,
    kind: DropKind,
    clone_covered: bool,
    taint_covered: bool,
    origin: []const u8,
};

/// The move facts Pass B may consult (design §3.3). Both are
/// emission-time facts at the exit site:
///   * is_consumed: the local is in consumed_bindings — consumed on
///     all paths reaching this site (branch-scoped cleanup restores
///     the consumed state, so branch-local consumption never leaks
///     to a merge).
///   * can_skip: skipping this local's emitRelease is a pure no-op —
///     no live special handle (mutex/refcell/rwlock/file/borrow-temp/
///     mpsc/iter-chain) and no mutex guards to flush for it. The
///     adapter in codegen.zig implements this by checking the same
///     maps emitRelease's arms consult.
pub const MoveFacts = struct {
    ctx: *anyopaque,
    is_consumed: *const fn (ctx: *anyopaque, name: []const u8) bool,
    can_skip: *const fn (ctx: *anyopaque, name: []const u8) bool,

    pub fn isConsumed(self: *const MoveFacts, name: []const u8) bool {
        return self.is_consumed(self.ctx, name);
    }

    pub fn canSkip(self: *const MoveFacts, name: []const u8) bool {
        return self.can_skip(self.ctx, name);
    }
};

/// Pass A — insertion (design §3.1). Materialize one record per drop
/// unit, unconditionally, knowing nothing about moves. Ids are
/// 1-based, scoped to this exit site. Every record starts
/// `inserted`; Pass B must set exactly one outcome per record.
pub fn buildRecords(
    allocator: std.mem.Allocator,
    items: []const DropItem,
    site: DropSite,
) ![]DropRecord {
    const records = try allocator.alloc(DropRecord, items.len);
    for (items, 0..) |item, i| {
        records[i] = .{
            .id = @intCast(i + 1),
            .local = item.local,
            .key = item.key,
            .is_field = item.is_field,
            .site = site,
            .kind = item.kind,
            .origin = item.origin,
            .status = .inserted,
            .evidence = .none,
            .clone_covered = item.clone_covered,
            .taint_covered = item.taint_covered,
            .needs_flag = false,
            .decision_note = "inserted by Pass A; awaiting Pass B",
        };
    }
    return records;
}

/// Map a DropPlan to the record kind (IR-SKELETON §1). A clone-covered
/// local is always `container_only` (design I3): the clone shares its
/// payload with the source, so its drop frees the container and must
/// never free the payload — regardless of the plan.
pub fn kindForPlan(
    plan: *const lowering_rules.DropPlan,
    clone_covered: bool,
) DropKind {
    if (clone_covered) return .container_only;
    return switch (plan.kind()) {
        .none, .buffer, .buffer_growvec => .shallow,
        .deep_vec, .deep_growvec, .deep_struct, .arc_ptr, .rc_ptr => .deep,
        .box_ptr => .box_shell,
    };
}

/// Pass B — trimming (design §3.2). For each record, exactly one
/// outcome:
///   * `deleted` — the local was consumed on all paths to this exit
///     (MoveFacts.isConsumed) AND its release is skippable
///     (MoveFacts.canSkip). This is the all-paths move proof the
///     design requires, taken from the checker's own move tracking.
///     Clone coverage NEVER deletes a record on its own (design I3 /
///     IR-SKELETON §3.3): a clone shares the payload, it does not own
///     it — the clone fact only sets the kind (see kindForPlan).
///   * `kept` — otherwise (conservative default). A kept record whose
///     key is union-taint-covered gets needs_flag=true: the current
///     system would shallow/skip parts of its emission via the taint
///     gates inside emitRelease, and a later round (Q2 + Q3/Q5) may
///     upgrade it to flag_guarded or deleted once the flag exists and
///     the all-paths proof procedure is decided.
///   * `flag_guarded` — NOT produced this round (pending Q2 flag
///     spelling + Q3/Q5 proof procedure). The enum value exists so
///     the vocabulary is complete; trim() never sets it.
/// Pass B — trimming (design §3.2). For each record, exactly one
/// outcome:
///   * Husk record (key == local) — round-1 rule, unchanged:
///     `deleted` iff the local was consumed on all paths to this exit
///     (MoveFacts.isConsumed) AND its release is skippable
///     (MoveFacts.canSkip). This is the all-paths move proof the
///     design requires, taken from the checker's own move tracking.
///     Clone coverage NEVER deletes a record on its own (design I3 /
///     IR-SKELETON §3.3): a clone shares the payload, it does not own
///     it — the clone fact only sets the kind (see kindForPlan).
///   * Field record (key == "local.field" / "local.index", Q5
///     per_field, round 2) — `deleted` iff the checker's per-node
///     snapshot covers this field key at the exit (rec.taint_covered,
///     recorded by Pass A from dropTaintCoversAt at the exit node —
///     the Q3 checker proof for a field) AND the owning local's
///     release is skippable (MoveFacts.canSkip). This mirrors the
///     emission's own per-field gate exactly (emitDeepValueDropText
///     suppresses the field's deep drop on the same
///     dropTaintCoversAt query), so the separated path emits
///     byte-identical .sa to the fused path (Q6 equivalence trio).
///     Soundness note: the per-node snapshot is some-paths after
///     branches (the taint walk unions arms), so a field deleted on
///     snapshot coverage can leak on a path where the field was not
///     moved — exactly the leak the fused taint gate already
///     produces. The delete introduces no NEW unsoundness class (a
///     deleted drop can never double-free), and the A/B .sa diff
///     proves the separation changed nothing.
///   * `kept` — otherwise (conservative default). A kept record whose
///     key is snapshot-covered gets needs_flag=true: the current
///     system would shallow/skip parts of its emission via the taint
///     gates inside emitRelease, and a later round (Q2, deferred)
///     may upgrade it to flag_guarded once the flag exists.
///   * `flag_guarded` — NOT produced this round (Q2 deferred).
///     The enum value exists so the vocabulary is complete;
///     trim() never sets it.
pub fn trim(records: []DropRecord, facts: *const MoveFacts) void {
    for (records) |*rec| {
        if (rec.is_field) {
            // A11 per-field (Q5 + Q3): delete iff the checker
            // per-node snapshot covers this field key at the exit
            // AND the owner local's release is skippable. Clone
            // coverage alone never deletes: dropTaintCoversAt
            // ignores "clone:" keys, so a purely cloned field has
            // taint_covered=false and is kept (design I3).
            if (rec.taint_covered and facts.canSkip(rec.local)) {
                rec.status = .deleted;
                rec.evidence = .snapshot_taint;
                rec.needs_flag = false;
                rec.decision_note = "deleted: checker per-node snapshot covers this field key at this exit; owner release skippable";
            } else {
                rec.status = .kept;
                rec.evidence = .none;
                rec.needs_flag = rec.taint_covered and (rec.kind == .deep or rec.kind == .box_shell);
                rec.decision_note = if (rec.needs_flag)
                    "kept: field still owned on some path; snapshot covers key — flag-guard candidate (Q2 deferred)"
                else
                    "kept: field still owned on some path; conservative keep";
            }
            continue;
        }
        if (facts.isConsumed(rec.local) and facts.canSkip(rec.local)) {
            rec.status = .deleted;
            rec.evidence = .consumed;
            rec.needs_flag = false;
            rec.decision_note = "deleted: consumed on all paths to this exit; release skippable (no live handle)";
        } else {
            rec.status = .kept;
            rec.evidence = .none;
            // A taint-covered deep or Box drop is a flag-guard
            // candidate: its emission is taint-sensitive (the deep
            // recursion / Box payload recursion is shallow-gated on
            // the taint inside emitRelease). Shallow and
            // container-only drops have no taint-sensitive sub-drops.
            rec.needs_flag = rec.taint_covered and (rec.kind == .deep or rec.kind == .box_shell);
            rec.decision_note = if (rec.needs_flag)
                "kept: still owned on some path; taint covers key — flag-guard candidate (Q2 deferred)"
            else
                "kept: still owned on some path; conservative keep";
        }
    }
}

/// Debug report env var. When JIHOO_DROP_SEP_DEBUG is set to a
/// non-empty value other than "0", every Pass A + Pass B decision is
/// printed to stderr (one line per record: id, local, site, kind,
/// status, evidence, needs_flag). This is the audit trail that makes
/// the delete path observable end to end: the A/B .sa diff alone
/// cannot distinguish "Pass B deleted the record" from "Pass B kept
/// it and emitRelease early-returned" (both emit nothing), so the
/// debug report is what proves the delete decisions actually fire.
/// Mirrors PROOF_ELIM_REPORT (sci src/proof_elim/pass.zig).
pub const debug_env_name: [:0]const u8 = "JIHOO_DROP_SEP_DEBUG";

pub fn debugEnabled() bool {
    const cstr = std.c.getenv(debug_env_name) orelse return false;
    const v = std.mem.span(cstr);
    if (v.len == 0) return false;
    if (std.mem.eql(u8, v, "0")) return false;
    return true;
}

/// Print one line per record to stderr (no-op unless debugEnabled()).
/// Called by the codegen wiring after Pass B trims the records.
pub fn debugPrintRecords(records: []const DropRecord) void {
    if (!debugEnabled()) return;
    for (records) |rec| {
        std.debug.print("[drop-sep] {s} d{d} {s} key={s} site={s} kind={s} status={s} evidence={s} needs_flag={}\n", .{
            rec.origin,
            rec.id,
            rec.local,
            rec.key,
            rec.site.label(),
            @tagName(rec.kind),
            @tagName(rec.status),
            @tagName(rec.evidence),
            rec.needs_flag,
        });
    }
}

/// Kill switch (Q1 ruling, Muse 20831, round 2: renamed from
/// JIHOO_NO_ELAB). Set JIHOO_DROP_SEP to a non-empty value other
/// than "0" to disable the whole ③ separation and restore the fused
/// elaborator (design I6). Unset or "0" enables the separation
/// (default). The name now shares its prefix with the debug report
/// var JIHOO_DROP_SEP_DEBUG. Mirrors the PROOF_ELIM=0 pattern
/// (sci src/proof_elim/pass.zig).
pub const kill_switch_env_name: [:0]const u8 = "JIHOO_DROP_SEP";

/// Pure part of the kill-switch decision (unit-testable without
/// touching process env): true iff the env value disables separation.
pub fn isSeparationDisabledValue(env_value: ?[]const u8) bool {
    const v = env_value orelse return false;
    if (v.len == 0) return false;
    if (std.mem.eql(u8, v, "0")) return false;
    return true;
}

pub fn isSeparationDisabled() bool {
    const cstr = std.c.getenv(kill_switch_env_name) orelse return false;
    return isSeparationDisabledValue(std.mem.span(cstr));
}

// ---------------------------------------------------------------------------
// IR unit tests (design §6 step 2): Pass B is independently testable on
// IR — feed records in, assert outcomes out. No type checker, no
// codegen, no program run. Each test also asserts the two properties:
// (i) no double-free — a record is deleted only on a consumed proof;
// (ii) no dropped drop — every still-owned record is kept.
// ---------------------------------------------------------------------------

const FakeFacts = struct {
    consumed: []const []const u8,
    unskippable: []const []const u8,

    fn isConsumed(ctx: *anyopaque, name: []const u8) bool {
        const self: *FakeFacts = @ptrCast(@alignCast(ctx));
        for (self.consumed) |n| {
            if (std.mem.eql(u8, n, name)) return true;
        }
        return false;
    }

    fn canSkip(ctx: *anyopaque, name: []const u8) bool {
        const self: *FakeFacts = @ptrCast(@alignCast(ctx));
        for (self.unskippable) |n| {
            if (std.mem.eql(u8, n, name)) return false;
        }
        return true;
    }

    fn facts(self: *FakeFacts) MoveFacts {
        return .{ .ctx = self, .is_consumed = isConsumed, .can_skip = canSkip };
    }
};

test "drop_sep Pass A assigns ids and inserted status" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "v", .key = "v", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "stmt-exit" },
        .{ .local = "w", .key = "w", .kind = .container_only, .clone_covered = true, .taint_covered = false, .origin = "stmt-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    try std.testing.expectEqual(@as(usize, 2), records.len);
    try std.testing.expectEqual(@as(u32, 1), records[0].id);
    try std.testing.expectEqual(@as(u32, 2), records[1].id);
    try std.testing.expect(records[0].status == .inserted);
    try std.testing.expect(records[1].status == .inserted);
    try std.testing.expect(records[0].site == .a1_function_exit);
    try std.testing.expectEqualStrings("A1", DropSite.a1_function_exit.label());
    try std.testing.expectEqualStrings("A12", DropSite.a12_select_arm.label());
}

test "drop_sep Pass B keeps a live local (corpus 01/05 shape)" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "b", .key = "b", .kind = .box_shell, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    var fake = FakeFacts{ .consumed = &.{}, .unskippable = &.{} };
    trim(records, &fake.facts());
    // (ii) no dropped drop: the still-owned value keeps its drop.
    try std.testing.expect(records[0].status == .kept);
    try std.testing.expect(records[0].evidence == .none);
    try std.testing.expect(!records[0].needs_flag);
}

test "drop_sep Pass B deletes a consumed local (corpus 12 shape)" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "v", .key = "v", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    var fake = FakeFacts{ .consumed = &.{"v"}, .unskippable = &.{} };
    trim(records, &fake.facts());
    // (i) no double-free: deleted only on the consumed proof.
    try std.testing.expect(records[0].status == .deleted);
    try std.testing.expect(records[0].evidence == .consumed);
    try std.testing.expect(!records[0].needs_flag);
}

test "drop_sep Pass B keeps a consumed local with a live handle" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "g", .key = "g", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "stmt-exit" },
    };
    const records = try buildRecords(alloc, &items, .a3_block_exit);
    defer alloc.free(records);
    // Consumed, but its release has side effects (live handle) — the
    // fused emission would still run emitRelease for it, so Pass B
    // must not delete it.
    var fake = FakeFacts{ .consumed = &.{"g"}, .unskippable = &.{"g"} };
    trim(records, &fake.facts());
    try std.testing.expect(records[0].status == .kept);
}

test "drop_sep clone kind is container-only and never deleted on clone alone (corpus 06 shape)" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "w", .key = "w", .kind = .container_only, .clone_covered = true, .taint_covered = false, .origin = "let w = v" },
        .{ .local = "v", .key = "v", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "let v = Vec::new()" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    var fake = FakeFacts{ .consumed = &.{}, .unskippable = &.{} };
    trim(records, &fake.facts());
    // IR-SKELETON §3.3: both records kept; the buffer is freed exactly
    // once via the clone-taint decision, not by deleting a record.
    try std.testing.expect(records[0].status == .kept);
    try std.testing.expect(records[1].status == .kept);
    try std.testing.expect(records[0].kind == .container_only);
    try std.testing.expect(records[1].kind == .deep);
}

test "drop_sep taint-covered kept record is a flag-guard candidate" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "p", .key = "p", .kind = .deep, .clone_covered = false, .taint_covered = true, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    var fake = FakeFacts{ .consumed = &.{}, .unskippable = &.{} };
    trim(records, &fake.facts());
    // Union taint covers the key (moved on SOME path). This round keeps
    // the drop (conservative) and marks it for the Q2/Q3/Q5 upgrade;
    // it must NOT be deleted on union evidence alone.
    try std.testing.expect(records[0].status == .kept);
    try std.testing.expect(records[0].needs_flag);
    try std.testing.expect(records[0].taint_covered);
}

test "drop_sep kindForPlan maps every plan tag" {
    const inner: lowering_rules.DropPlan = .buffer;
    const none_plan: lowering_rules.DropPlan = .none;
    const buffer_plan: lowering_rules.DropPlan = .buffer;
    const vec_plan: lowering_rules.DropPlan = .{ .deep_vec = &inner };
    const struct_plan: lowering_rules.DropPlan = .{ .deep_struct = &[_]lowering_rules.FieldDropPlan{} };
    const box_plan: lowering_rules.DropPlan = .{ .box_ptr = &inner };
    const arc_plan: lowering_rules.DropPlan = .{ .arc_ptr = &inner };
    try std.testing.expect(kindForPlan(&none_plan, false) == .shallow);
    try std.testing.expect(kindForPlan(&buffer_plan, false) == .shallow);
    try std.testing.expect(kindForPlan(&vec_plan, false) == .deep);
    try std.testing.expect(kindForPlan(&struct_plan, false) == .deep);
    try std.testing.expect(kindForPlan(&box_plan, false) == .box_shell);
    try std.testing.expect(kindForPlan(&arc_plan, false) == .deep);
    // Clone coverage overrides any plan (design I3).
    try std.testing.expect(kindForPlan(&vec_plan, true) == .container_only);
    try std.testing.expect(kindForPlan(&box_plan, true) == .container_only);
}

test "drop_sep kill switch value parsing" {
    try std.testing.expect(!isSeparationDisabledValue(null));
    try std.testing.expect(!isSeparationDisabledValue(""));
    try std.testing.expect(!isSeparationDisabledValue("0"));
    try std.testing.expect(isSeparationDisabledValue("1"));
    try std.testing.expect(isSeparationDisabledValue("yes"));
}

test "drop_sep trim decides a whole exit list (no double-free, no dropped drop)" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "v", .key = "v", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
        .{ .local = "w", .key = "w", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
        .{ .local = "b", .key = "b", .kind = .box_shell, .clone_covered = false, .taint_covered = true, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    var fake = FakeFacts{ .consumed = &.{"w"}, .unskippable = &.{} };
    trim(records, &fake.facts());
    // (i) no double-free: only the consumed one is deleted.
    try std.testing.expect(records[0].status == .kept);
    try std.testing.expect(records[1].status == .deleted);
    // (ii) no dropped drop: every still-owned value keeps its drop.
    try std.testing.expect(records[2].status == .kept);
    // The taint-covered kept record is flagged for the future upgrade.
    try std.testing.expect(records[2].needs_flag);
    // Every record got exactly one outcome (no record left `inserted`).
    for (records) |rec| try std.testing.expect(rec.status != .inserted);
}

test "drop_sep Pass B deletes a taint-covered field record (corpus 14 shape)" {
    const alloc = std.testing.allocator;
    // p: Pair { a: Vec, b: Vec }; consume(p.a) moved field a out.
    // Pass A builds the husk record plus one record per field.
    const items = [_]DropItem{
        .{ .local = "p", .key = "p", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
        .{ .local = "p", .key = "p.a", .is_field = true, .kind = .deep, .clone_covered = false, .taint_covered = true, .origin = "fn-exit" },
        .{ .local = "p", .key = "p.b", .is_field = true, .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    var fake = FakeFacts{ .consumed = &.{}, .unskippable = &.{} };
    trim(records, &fake.facts());
    // The husk survives (p itself was not consumed); field a's drop
    // is deleted on the per-node snapshot proof, field b's is kept.
    try std.testing.expect(records[0].status == .kept);
    try std.testing.expect(!records[0].is_field);
    try std.testing.expect(records[1].status == .deleted);
    try std.testing.expect(records[1].evidence == .snapshot_taint);
    try std.testing.expect(records[1].is_field);
    try std.testing.expect(records[2].status == .kept);
    try std.testing.expect(!records[2].needs_flag);
}

test "drop_sep Pass B keeps a taint-covered field record when the owner is unskippable" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "p", .key = "p.a", .is_field = true, .kind = .deep, .clone_covered = false, .taint_covered = true, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    // Snapshot covers the field, but the owner local has a live
    // handle, so its release is not skippable: keep (conservative).
    var fake = FakeFacts{ .consumed = &.{}, .unskippable = &.{"p"} };
    trim(records, &fake.facts());
    try std.testing.expect(records[0].status == .kept);
    try std.testing.expect(records[0].needs_flag);
}

test "drop_sep Pass B never deletes a field on clone coverage alone" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "w", .key = "w.f", .is_field = true, .kind = .container_only, .clone_covered = true, .taint_covered = false, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    var fake = FakeFacts{ .consumed = &.{}, .unskippable = &.{} };
    trim(records, &fake.facts());
    // Clone coverage is not a delete proof (design I3): a purely
    // cloned field is kept. (dropTaintCoversAt ignores "clone:"
    // keys, so a cloned field carries taint_covered=false.)
    try std.testing.expect(records[0].status == .kept);
    try std.testing.expect(records[0].kind == .container_only);
}

test "drop_sep Pass B deletes husk and field together when both proofs hold" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "p", .key = "p", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
        .{ .local = "p", .key = "p.a", .is_field = true, .kind = .deep, .clone_covered = false, .taint_covered = true, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    var fake = FakeFacts{ .consumed = &.{"p"}, .unskippable = &.{} };
    trim(records, &fake.facts());
    try std.testing.expect(records[0].status == .deleted);
    try std.testing.expect(records[0].evidence == .consumed);
    try std.testing.expect(records[1].status == .deleted);
    try std.testing.expect(records[1].evidence == .snapshot_taint);
    for (records) |rec| try std.testing.expect(rec.status != .inserted);
}

test "drop_sep per-field records carry is_field and the key split" {
    const alloc = std.testing.allocator;
    const items = [_]DropItem{
        .{ .local = "p", .key = "p", .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
        .{ .local = "p", .key = "p.a", .is_field = true, .kind = .deep, .clone_covered = false, .taint_covered = true, .origin = "fn-exit" },
        .{ .local = "t", .key = "t.0", .is_field = true, .kind = .deep, .clone_covered = false, .taint_covered = false, .origin = "fn-exit" },
    };
    const records = try buildRecords(alloc, &items, .a1_function_exit);
    defer alloc.free(records);
    try std.testing.expect(!records[0].is_field);
    try std.testing.expectEqualStrings("p", records[0].key);
    try std.testing.expect(records[1].is_field);
    try std.testing.expectEqualStrings("p.a", records[1].key);
    try std.testing.expectEqualStrings("p", records[1].local);
    try std.testing.expect(records[2].is_field);
    try std.testing.expectEqualStrings("t.0", records[2].key);
    try std.testing.expectEqualStrings("t", records[2].local);
}
