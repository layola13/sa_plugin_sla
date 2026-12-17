//! region-p3 58457 (S3): `region_promote` emission test.
//!
//! The minim (`fixtures/promote_minim.sla`) promotes a
//! `Vec<String>`, an enum with a String payload, and an
//! `Option<String>` out of arena blocks and uses the values
//! afterwards. The emitted SA must deep-copy on every
//! promote: `EXPAND VEC_CLONE` for the Vec buffer,
//! `EXPAND STRING_BUF_CLONE` for the String elements /
//! payloads, and the `L_PROMOTE_ENUM` / `L_PROMOTE_OPTION`
//! tag dispatches for the enum and Option payloads. An
//! aliased (shallow) lowering would hand back buffers the
//! arena exit frees.
//!
//! When `SA_EXE` is set (host `sa` binary path, as in the
//! t16 test), the test additionally builds the emitted
//! `.sa` to a native binary with the host and runs it end
//! to end, asserting rc=0 with `PROMOTE-PASS` on stdout.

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
    let dir = std::env::temp_dir().join(format!("region-promote-{}", std::process::id()));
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
fn region_promote_emits_deep_copies() {
    let dir = workdir();
    let fixture =
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/promote_minim.sla");
    let src = std::fs::read_to_string(&fixture).expect("read promote_minim.sla fixture");
    assert!(
        src.contains("region_promote") && src.contains("PROMOTE-PASS"),
        "fixture drift: expected the promote minim content in {}",
        fixture.display()
    );
    let minim = dir.join("promote_minim.sla");
    std::fs::write(&minim, &src).expect("copy fixture to workdir");

    let sa_std = std_dir("SA_STD_DIR", "sci/sa_std");
    let sla_std = std_dir("SLA_STD_DIR", "sa_plugin_sla/sla_std");

    // 1. Emit SA text with the standalone Rust `sla` binary.
    let sa_out = dir.join("promote_minim.sa");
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

    // 2. Each promote lowers to its deep copy.
    let vec_body = fn_body(&text, "promote_vec");
    assert!(
        vec_body.contains("EXPAND VEC_CLONE"),
        "promote of Vec<String> emitted no VEC_CLONE in @sla__promote_vec"
    );
    assert!(
        vec_body.contains("EXPAND STRING_BUF_CLONE"),
        "promote of Vec<String> emitted no STRING_BUF_CLONE for its elements in @sla__promote_vec"
    );
    let pick_body = fn_body(&text, "promote_pick");
    assert!(
        pick_body.contains("L_PROMOTE_ENUM"),
        "promote of enum Pick emitted no L_PROMOTE_ENUM tag dispatch in @sla__promote_pick"
    );
    assert!(
        pick_body.contains("EXPAND STRING_BUF_CLONE"),
        "promote of enum Pick emitted no STRING_BUF_CLONE for its payload in @sla__promote_pick"
    );
    let opt_body = fn_body(&text, "promote_opt");
    assert!(
        opt_body.contains("L_PROMOTE_OPTION"),
        "promote of Option<String> emitted no L_PROMOTE_OPTION tag dispatch in @sla__promote_opt"
    );
    assert!(
        opt_body.contains("EXPAND STRING_BUF_CLONE"),
        "promote of Option<String> emitted no STRING_BUF_CLONE for its payload in @sla__promote_opt"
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
    let exe = dir.join("promote_minim");
    assert!(exe.is_file(), "host build produced no promote_minim binary");
    let run = Command::new(&exe)
        .current_dir(&dir)
        .output()
        .expect("run promote_minim");
    let stdout = String::from_utf8_lossy(&run.stdout);
    assert!(
        run.status.success() && stdout.contains("PROMOTE-PASS"),
        "promote end-to-end run failed (rc={:?})\n--- stdout ---\n{}\n--- stderr ---\n{}",
        run.status.code(),
        stdout,
        String::from_utf8_lossy(&run.stderr),
    );
}
