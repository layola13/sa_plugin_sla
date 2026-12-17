# FrozenProjection — SA-side frozen marker specification

frozen-p1 58861 (S2, D-6). This document specifies what the SLA
text backend emits for `frozen` values and what the SA verifier
(sci side) is asked to enforce. The SLA checker already rejects
every write through a frozen projection at check time
(SLA-FROZEN-002); the marker exists so the SA verifier can
re-prove the same property on the emitted text, independently of
the checker that produced it.

## 1. Marker syntax

The text backend emits a marker line

```
; sla-frozen <reg>
```

- immediately after the register `<reg>` is produced by a
  `freeze(^x)` lowering (the lowering itself is the identity:
  freezing is representation-identical to the payload), and
- at function entry (`L_ENTRY:`) for every parameter whose
  declared type is frozen-headed (`frozen T` or `&frozen T`),
  naming the parameter register.

The marker is a comment line in SA text. Until the verifier
consumes it, it is inert; consumers must treat an unrecognized
`; sla-frozen` line as a marker, not as free commentary, so the
grammar stays stable.

## 2. FrozenProjection rule (verifier)

A register named by a `; sla-frozen <reg>` marker is a *frozen
root*. The verifier rule **FrozenProjection** states:

1. Every projection of a frozen root — field load, index load,
   dereference, payload extraction (Option/Result unwrap, map
   get, iterator element), and pointer arithmetic derived from
   it — is itself frozen.
2. No instruction may write through a frozen register: no
   `store` to an address derived from a frozen register, no
   mutating runtime call (`VEC_PUSH`, `MAP_INSERT`, …) whose
   container register is frozen-derived, and no release/free of
   frozen storage (frozen storage is immortal; it has no
   reclamation point).
3. A frozen register may be passed as a spawn argument or a
   channel payload without a lifetime inclusion proof: with no
   reclamation point, the concurrency-lifetime rule's `T ⊆ D`
   condition is vacuous for frozen cargo.
4. The only way to obtain a mutable value from a frozen one is
   a deep copy (`clone` / `region_promote` lowering); the copy
   is a fresh register and is not frozen.

A violation is a verifier rejection naming the marker line and
the writing instruction.

## 3. SAB encoding (pending)

The SAB binary backend does not yet encode the marker: the
encoding is a sci-side format decision. Until it is ruled, the
SAB backend stops loudly on `freeze` (it never silently emits a
mutable value). When the encoding lands, it must carry the same
information as §1: which registers are frozen roots, at freeze
points and at frozen parameter entries.

## 4. Checker-side correspondence

| SLA checker gate | SA-side counterpart |
|---|---|
| SLA-FROZEN-001 (freeze with live borrow) | — (checker-only; the marker is only emitted for accepted freezes) |
| SLA-FROZEN-002 (write through frozen projection) | FrozenProjection §2.1–2.2 |
| SLA-FROZEN-003/004/006 (freeze legality) | — (checker-only) |
| SLA-FROZEN-005 (arena-domain frozen escape, reuses ArenaEscape/ArenaGoroutine) | arena verifier rules (unchanged) |
| spawn/chan sharing of frozen values | FrozenProjection §2.3 |
