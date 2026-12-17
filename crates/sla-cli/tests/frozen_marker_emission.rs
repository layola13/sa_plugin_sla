//! frozen-p1 58861 (S2): `; sla-frozen <reg>` marker emission
//! test (D-6).
//!
//! The minim (`fixtures/frozen_minim.sla`) freezes a
//! `Vec<String>` and passes it to a `frozen Vec<String>`
//! parameter. The emitted SA must carry a `; sla-frozen <reg>`
//! marker at the freeze point in `main` and at the frozen
//! parameter entry in `count`, so the SA verifier's
//! FrozenProjection rule can re-prove immutability on the
//! emitted text (spec: docs/frozen-p1-58861/
//! FROZEN-PROJECTION-SPEC.md).
//!
//! When `SA_EXE` is set (host `sa` binary path, as in the
//! promote test), the test additionally builds the emitted
//! `.sa` to a native binary with the host and runs it end
//! to end, asserting rc=0 with `FROZEN-PASS` on stdout.

use std::path::PathBuf;
use std::process::Command;

fn sla_bin() -> PathBuf {
    PathBuf::from(env!("CARGO_BIN_EXE_sla"))
}

/// `SA_STD_DIR` / `SLA_STD_DIR`, from the environment when set,
/// else the sibling checkouts next to this repo
/// (`<repo>/../../sci/sa_std`, `<repo>/../../sa_plugin_sla/sla_std`).
fn std_dir(var: &str, sibling: &str) -> PathBuf {
    if let Ok(v) = std::env::var(var) {
        if !v.is_empty() {
            return PathBuf::from(v);
        }
    }
    let manifest = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let p = manifest.join("../../..").join(sibling);
    assert!(
        p.is_dir(),
        "{var} is not set and the default sibling checkout is missing: {}",
        p.display()
    );
    p
}

fn workdir() -> PathBuf {
    let dir = std::env::temp_dir().join(format!("frozen-marker-{}", std::process::id()));
    if dir.exists() {
        let _ = std::fs::remove_dir_all(&dir);
    }
    std::fs::create_dir_all(&dir).expect("create temp workdir");
    dir
}

fn run_checked(cmd: &mut Command, what: &str) -> std::process::Output {
    let out = cmd
        .output()
        .unwrap_or_else(|e| panic!("failed to spawn {what}: {e}"));
    assert!(
        out.status.success(),
        "{what} failed (rc={:?})\n--- stdout ---\n{}\n--- stderr ---\n{}",
        out.status.code(),
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr),
    );
    out
}

fn fn_body<'a>(text: &'a str, name: &str) -> &'a str {
    let start = text
        .find(&format!("@sla__{name}("))
        .unwrap_or_else(|| panic!("emitted .sa has no @sla__{name} function"));
    let after = &text[start..];
    let end = after[1..].find("\n@").map(|i| i + 1).unwrap_or(after.len());
    &after[..end]
}

#[test]
fn frozen_marker_emits_at_freeze_and_param_entry() {
    let dir = workdir();
    let fixture =
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/frozen_minim.sla");
    let src = std::fs::read_to_string(&fixture).expect("read frozen_minim.sla fixture");
    assert!(
        src.contains("freeze") && src.contains("FROZEN-PASS"),
        "fixture drift: expected the frozen minim content in {}",
        fixture.display()
    );
    let minim = dir.join("frozen_minim.sla");
    std::fs::write(&minim, &src).expect("copy fixture to workdir");

    let sa_std = std_dir("SA_STD_DIR", "sci/sa_std");
    let sla_std = std_dir("SLA_STD_DIR", "sa_plugin_sla/sla_std");

    // 1. Emit SA text with the standalone Rust `sla` binary.
    let sa_out = dir.join("frozen_minim.sa");
    run_checked(
        Command::new(sla_bin())
            .arg("build")
            .arg(&minim)
            .arg("--out")
            .arg(&sa_out)
            .current_dir(&dir)
            .env("SLA_NO_FRESHNESS_CACHE", "1")
            .env("SA_STD_DIR", &sa_std)
            .env("SLA_STD_DIR", &sla_std),
        "sla build",
    );
    let text = std::fs::read_to_string(&sa_out).expect("read emitted .sa");

    // 2. Markers at the freeze point and the parameter entry.
    // (`main` emits as `@main`, not `@sla__main`.)
    let main_start = text
        .find("@main(")
        .unwrap_or_else(|| panic!("emitted .sa has no @main function"));
    let main_body = &text[main_start..];
    assert!(
        main_body.contains("; sla-frozen "),
        "freeze point emitted no `; sla-frozen` marker in @sla__main:\n{main_body}"
    );
    let count_body = fn_body(&text, "count");
    assert!(
        count_body.contains("; sla-frozen cfg"),
        "frozen parameter entry emitted no `; sla-frozen cfg` marker in @sla__count:\n{count_body}"
    );

    // 3. End-to-end run through the `sa` host, when SA_EXE is set.
    let Some(sa_exe) = std::env::var("SA_EXE").ok().filter(|v| !v.is_empty()) else {
        eprintln!("note: SA_EXE unset, skipping the end-to-end host run");
        return;
    };
    run_checked(
        Command::new(&sa_exe)
            .arg("build-exe")
            .arg(&sa_out)
            .current_dir(&dir)
            .env("SLA_NO_FRESHNESS_CACHE", "1")
            .env("SA_STD_DIR", &sa_std)
            .env("SLA_STD_DIR", &sla_std),
        "sa build-exe (host, emitted .sa)",
    );
    let exe = dir.join("frozen_minim");
    assert!(exe.is_file(), "host build produced no frozen_minim binary");
    let run = Command::new(&exe)
        .current_dir(&dir)
        .output()
        .expect("run frozen_minim");
    let stdout = String::from_utf8_lossy(&run.stdout);
    assert!(
        run.status.success() && stdout.contains("FROZEN-PASS"),
        "frozen end-to-end run failed (rc={:?})\n--- stdout ---\n{}\n--- stderr ---\n{}",
        run.status.code(),
        stdout,
        String::from_utf8_lossy(&run.stderr),
    );
}
