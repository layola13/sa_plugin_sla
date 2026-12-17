//! Diagnostics, mirroring `TypeError` + the `last_error` channel of
//! `type_checker.zig` (lines 7-21, 234-252).
//!
//! Zig model: a check either returns `error.<Kind>` (an error-union tag)
//! or succeeds; the human-readable text travels out-of-band in ONE fixed
//! 1024-byte buffer (`last_error_buf`), formatted by `setError`. Several
//! named sub-diagnostics have NO kind of their own and exist only as
//! message text with a `Name:` prefix (e.g. `LoopConditionalConsume`,
//! named in the 2026-11-06 census as one of the 57 checker diagnostics).
//!
//! Rust model (divergence D-C2 in docs/divergences/checker.md): the
//! diagnostic is a value. `kind` keeps the Zig `TypeError` name so kinds
//! align one-to-one; `marker` carries the named sub-diagnostics Zig
//! smuggles through message text, so they stay machine-distinguishable.

/// Mirrors Zig `TypeError`. Variant order matches type_checker.zig.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ErrorKind {
    UndefinedVariable,
    Redeclaration,
    TypeMismatch,
    UseAfterMove,
    UseBeforeInit,
    InvalidBorrow,
    DereferenceNonPointer,
    FieldNotFound,
    NotAStruct,
    InvalidArgsCount,
    AmbiguousCall,
    CompileError,
    OutOfMemory,
    // R-6 additions: variants the Zig checker gained after the original
    // port slice — `GenericOverloadConflict` (monomorphizer/checker
    // overload discipline) and the lang-gap A_min pair
    // `FallibleResultDiscarded` / `FalliblePayloadUnsupported`
    // (type_checker.zig TypeError, impl-lang-gap phase 1).
    GenericOverloadConflict,
    FallibleResultDiscarded,
    FalliblePayloadUnsupported,
    // R-3 additions: the arena domain diagnostics (F2-A C1 design;
    // the feature postdates the mirrored Zig tree, so these names
    // come from the design + corpus `// expect:` lines).
    ArenaUnsafe,
    ArenaEscape,
    ArenaDomain,
    ArenaGoroutine,
    // R-3 (J-4): expression-position use of a macro whose leading
    // output parameter declares no type.
    MacroExpressionOutputUntyped,
    // R-3 (A_min): the `T!` sugar in parameter position.
    FallibleSugarParam,
    // R-3 (borrow origins, E_res corpus): the five origin gates.
    BorrowAnnotationInvalid,
    BorrowEscape,
    BorrowOriginNotABinding,
    BorrowOriginMerge,
    BorrowUseAfterInvalidation,
    // R-3 (goroutine batch, go_diag_* corpus): the spawn/select
    // shape gates. Judged by standalone `sla check` rejection
    // (sala doc 13); kind names are form-named in this port.
    GoAsyncCallee,
    GoNonVoidCallee,
    GoArity,
    GoClosureCallee,
    GoMethodCallee,
    GoBorrowPayload,
    GoAsyncSelect,
    // (A) DEF-RUST-GO-STRUCTARG-PREMATURE-RELEASE: the spawned
    // entry receives exactly one word — a spawned function's single
    // parameter must be a pointer or word-sized scalar, mirroring
    // Zig `goParamIsWordOrPtr` (type_checker.zig:4324).
    GoNonWordParam,
    DeferNonCall,
    // R-3 closing: a syntax sugar whose callee shape the
    // desugarer cannot clone (corpus neg_desugar_failed).
    DesugarFailed,
    // R-3 (J-5 check hooks): unknown hook name, and the
    // macro_param_audit finding for an unreferenced parameter.
    UnknownCheckHook,
    MacroParamUnused,
    // R-3 (J-1 shader sublanguage): the sublanguage gates.
    SublanguageNotBound,
    ShaderDuplicateName,
    ShaderDimensionMismatch,
    ShaderStageViolation,
    Overflow,
    // LINE-ERRTAG: named sub-diagnostics promoted to kinds of their
    // own, so the machine-readable tag matches the `Name:` the
    // message already carries (error-census sub-cluster A: these
    // four were bucketed into InvalidBorrow / CompileError).
    BorrowConflict,
    LoopConditionalConsume,
    UncloneableClone,
    UncloneableCopy,
    // DEF-RUST-CONST-NOT-ENFORCED (task 74): assignment to a
    // `const` binding — the Zig side rejects this at
    // type_checker.zig:8125 ("const bindings cannot [be
    // reassigned]"); the Rust `check_assign` never consulted
    // `is_const`, so the three const forms passed check/build.
    ConstReassign,
    // contract-attr 55859 (S2): contract predicate gates. The
    // stable SLA-CONTRACT-003 / -004 codes ride in
    // `Diagnostic::marker`; kinds stay form-named like the
    // other post-Zig additions.
    ContractPredicateIllegal,
    ContractResultOldMisplaced,
    // contract-attr 55859 (S3): 1A proof obligations. The
    // stable SLA-CONTRACT-001 / -002 / -005 codes ride in
    // `Diagnostic::marker`.
    ContractRequiresUnproven,
    ContractEnsuresUnproven,
    ContractRecursive,
    // region-p3 58457 (S1): `@region` clause gates. The stable
    // SLA-REGION-001 / -002 / -005 codes ride in
    // `Diagnostic::marker`; kinds stay form-named.
    RegionNonBorrowReturn,
    RegionItemUntieable,
    RegionClauseMalformed,
    // region-p3 58457 (S2): definition-point source ties
    // (SLA-REGION-003 / -006) and call-site domain escape
    // (SLA-REGION-004), design §2.3.
    RegionReturnTie,
    RegionCallEscape,
    RegionStaticTie,
    // region-p3 58457 (S3): `region_promote` gates
    // (SLA-REGION-101..104), design §3.2.
    RegionPromoteNoDomain,
    RegionPromoteBanned,
    RegionPromoteBorrowSource,
    RegionPromoteDirection,
    // frozen-p1 58861 (S1): `freeze` gates (SLA-FROZEN-001 /
    // -003 / -004 / -006), design §5. 002 lands in S2; 005
    // reuses ArenaEscape / ArenaGoroutine (design §5).
    FreezeWithLiveBorrow,
    FreezeNonOwned,
    FreezeBannedType,
    FreezeOfFrozen,
    // frozen-p1 58861 (S2): write through a frozen projection
    // (SLA-FROZEN-002), design §3.3/§5.
    FrozenWrite,
}

impl ErrorKind {
    /// Zig error name, e.g. `error.UseAfterMove` -> `"UseAfterMove"`.
    pub fn name(self) -> &'static str {
        match self {
            ErrorKind::UndefinedVariable => "UndefinedVariable",
            ErrorKind::Redeclaration => "Redeclaration",
            ErrorKind::TypeMismatch => "TypeMismatch",
            ErrorKind::UseAfterMove => "UseAfterMove",
            ErrorKind::UseBeforeInit => "UseBeforeInit",
            ErrorKind::InvalidBorrow => "InvalidBorrow",
            ErrorKind::DereferenceNonPointer => "DereferenceNonPointer",
            ErrorKind::FieldNotFound => "FieldNotFound",
            ErrorKind::NotAStruct => "NotAStruct",
            ErrorKind::InvalidArgsCount => "InvalidArgsCount",
            ErrorKind::AmbiguousCall => "AmbiguousCall",
            ErrorKind::CompileError => "CompileError",
            ErrorKind::OutOfMemory => "OutOfMemory",
            ErrorKind::GenericOverloadConflict => "GenericOverloadConflict",
            ErrorKind::FallibleResultDiscarded => "FallibleResultDiscarded",
            ErrorKind::FalliblePayloadUnsupported => "FalliblePayloadUnsupported",
            ErrorKind::ArenaUnsafe => "ArenaUnsafe",
            ErrorKind::ArenaEscape => "ArenaEscape",
            ErrorKind::ArenaDomain => "ArenaDomain",
            ErrorKind::ArenaGoroutine => "ArenaGoroutine",
            ErrorKind::MacroExpressionOutputUntyped => {
                "MacroExpressionOutputUntyped"
            }
            ErrorKind::FallibleSugarParam => "FallibleSugarParam",
            ErrorKind::BorrowAnnotationInvalid => "BorrowAnnotationInvalid",
            ErrorKind::BorrowEscape => "BorrowEscape",
            ErrorKind::BorrowOriginNotABinding => "BorrowOriginNotABinding",
            ErrorKind::BorrowOriginMerge => "BorrowOriginMerge",
            ErrorKind::BorrowUseAfterInvalidation => {
                "BorrowUseAfterInvalidation"
            }
            ErrorKind::GoAsyncCallee => "GoAsyncCallee",
            ErrorKind::GoNonVoidCallee => "GoNonVoidCallee",
            ErrorKind::GoArity => "GoArity",
            ErrorKind::GoClosureCallee => "GoClosureCallee",
            ErrorKind::GoMethodCallee => "GoMethodCallee",
            ErrorKind::GoBorrowPayload => "GoBorrowPayload",
            ErrorKind::GoAsyncSelect => "GoAsyncSelect",
            ErrorKind::GoNonWordParam => "GoNonWordParam",
            ErrorKind::DeferNonCall => "DeferNonCall",
            ErrorKind::DesugarFailed => "DesugarFailed",
            ErrorKind::UnknownCheckHook => "UnknownCheckHook",
            ErrorKind::MacroParamUnused => "MacroParamUnused",
            ErrorKind::SublanguageNotBound => "SublanguageNotBound",
            ErrorKind::ShaderDuplicateName => "ShaderDuplicateName",
            ErrorKind::ShaderDimensionMismatch => "ShaderDimensionMismatch",
            ErrorKind::ShaderStageViolation => "ShaderStageViolation",
            ErrorKind::Overflow => "Overflow",
            ErrorKind::BorrowConflict => "BorrowConflict",
            ErrorKind::LoopConditionalConsume => "LoopConditionalConsume",
            ErrorKind::UncloneableClone => "UncloneableClone",
            ErrorKind::UncloneableCopy => "UncloneableCopy",
            ErrorKind::ConstReassign => "ConstReassign",
            ErrorKind::ContractPredicateIllegal => "ContractPredicateIllegal",
            ErrorKind::ContractResultOldMisplaced => "ContractResultOldMisplaced",
            ErrorKind::ContractRequiresUnproven => "ContractRequiresUnproven",
            ErrorKind::ContractEnsuresUnproven => "ContractEnsuresUnproven",
            ErrorKind::ContractRecursive => "ContractRecursive",
            ErrorKind::RegionNonBorrowReturn => "RegionNonBorrowReturn",
            ErrorKind::RegionItemUntieable => "RegionItemUntieable",
            ErrorKind::RegionClauseMalformed => "RegionClauseMalformed",
            ErrorKind::RegionReturnTie => "RegionReturnTie",
            ErrorKind::RegionCallEscape => "RegionCallEscape",
            ErrorKind::RegionStaticTie => "RegionStaticTie",
            ErrorKind::RegionPromoteNoDomain => "RegionPromoteNoDomain",
            ErrorKind::RegionPromoteBanned => "RegionPromoteBanned",
            ErrorKind::RegionPromoteBorrowSource => {
                "RegionPromoteBorrowSource"
            }
            ErrorKind::RegionPromoteDirection => "RegionPromoteDirection",
            ErrorKind::FreezeWithLiveBorrow => "FreezeWithLiveBorrow",
            ErrorKind::FreezeNonOwned => "FreezeNonOwned",
            ErrorKind::FreezeBannedType => "FreezeBannedType",
            ErrorKind::FreezeOfFrozen => "FreezeOfFrozen",
            ErrorKind::FrozenWrite => "FrozenWrite",
        }
    }
}

/// One checker diagnostic. Zig keeps exactly one of these at a time
/// (first error aborts the whole check); this port keeps that contract:
/// checking stops at the first `Err`.
/// contract-attr 55859 (S4b): one labelled source point of a
/// diagnostic. Contract diagnostics carry two: the contract
/// declaration line (role `"contract"`) plus the failing
/// call site (role `"call-site"`) or exit point (role
/// `"exit"`). Line 0 (synthetic/test nodes) is never emitted
/// as a point.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DiagPoint {
    pub role: &'static str,
    pub line: u32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Diagnostic {
    pub kind: ErrorKind,
    /// Human-readable text, mirroring what Zig's `setError` formatted
    /// into `last_error` (wording is best-effort; kinds align first).
    pub message: String,
    /// Named sub-diagnostic that Zig encodes only as a message prefix
    /// (e.g. `"LoopConditionalConsume"`, `"MacroConditionalConsume"`),
    /// or `"OutOfSlice"` for node forms this slice does not implement.
    pub marker: Option<&'static str>,
    /// contract-attr 55859 (S4b): labelled source points;
    /// empty for diagnostics without structured points.
    pub points: Vec<DiagPoint>,
}

impl Diagnostic {
    pub fn new(kind: ErrorKind, message: impl Into<String>) -> Diagnostic {
        Diagnostic {
            kind,
            message: message.into(),
            marker: None,
            points: Vec::new(),
        }
    }

    pub fn marked(
        kind: ErrorKind,
        marker: &'static str,
        message: impl Into<String>,
    ) -> Diagnostic {
        Diagnostic {
            kind,
            message: message.into(),
            marker: Some(marker),
            points: Vec::new(),
        }
    }

    /// contract-attr 55859 (S4b): attach one labelled point.
    /// Line 0 (synthetic/test nodes) attaches nothing.
    /// frozen-p1 58861 (S1, muse 59002): points are kept in
    /// ascending line order (stable for equal lines) so the
    /// JSON form and every consumer see one canonical order —
    /// the p2 ordering deviation ([10,9]) is fixed here, at
    /// the single insertion point.
    pub fn with_point(mut self, role: &'static str, line: u32) -> Diagnostic {
        if line > 0 {
            let pos = self
                .points
                .iter()
                .position(|p| p.line > line)
                .unwrap_or(self.points.len());
            self.points.insert(pos, DiagPoint { role, line });
        }
        self
    }

    /// contract-attr 55859 (S4b): the `; fix: ...` tail of the
    /// message as a standalone hint, when present.
    pub fn hint(&self) -> Option<&str> {
        self.message.split_once("; fix: ").map(|(_, h)| h)
    }

    /// contract-attr 55859 (S4b): machine-readable form for
    /// `--error-format=json`, field-aligned with the psa
    /// diagnostic口径: stable `code` (the SLA-CONTRACT-*
    /// marker when present, else the kind name), `kind`,
    /// one-line `message`, executable `hint`, and the
    /// labelled `points`.
    pub fn to_json(&self) -> String {
        let code = self.marker.unwrap_or_else(|| self.kind.name());
        let mut out = String::new();
        out.push_str("{\"code\":");
        push_json_str(&mut out, code);
        out.push_str(",\"kind\":");
        push_json_str(&mut out, self.kind.name());
        out.push_str(",\"message\":");
        push_json_str(&mut out, &self.message);
        out.push_str(",\"hint\":");
        match self.hint() {
            Some(h) => push_json_str(&mut out, h),
            None => out.push_str("null"),
        }
        out.push_str(",\"points\":[");
        for (i, pt) in self.points.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            out.push_str("{\"role\":");
            push_json_str(&mut out, pt.role);
            out.push_str(&format!(",\"line\":{}}}", pt.line));
        }
        out.push_str("]}");
        out
    }

    /// Node form outside this checker's slice (see the crate's
    /// not-covered list). Zig checks these forms; the slice refuses
    /// loudly instead of approximating them.
    pub fn out_of_slice(what: &str) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::CompileError,
            "OutOfSlice",
            format!("sla-checker slice: unsupported node form: {what}"),
        )
    }
}

pub type CheckResult<T> = Result<T, Diagnostic>;

/// contract-attr 55859 (S4b): minimal JSON string writer
/// (no serde dependency in this crate).
fn push_json_str(out: &mut String, s: &str) {
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
}
