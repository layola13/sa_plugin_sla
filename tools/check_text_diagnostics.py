"""Check SLA text diagnostics without generating or running the source programs."""
import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

SOURCE = """@import "sa_std/vec.sa"
fn invoice_total() -> i32 {
    let counts: Vec<i32> = Vec::new();
    counts.push(7);
    counts.push(4);
    return counts.iter().sum();
}
"""
DESK = """@import "receipt.sla"
fn desk_count() -> i32 { return 7; }
"""


def check(sla, folder, *args, success=False):
    result = subprocess.run(
        [sla, "check", *args, "--no-cache"], cwd=folder,
        capture_output=True, text=True, timeout=30,
    )
    expected = 0 if success else 1
    if result.returncode != expected:
        raise AssertionError((args, result.returncode, result.stderr))
    return result.stderr.strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sla", type=Path, help="trusted SLA executable")
    parser.add_argument("workspace", type=Path, help="owned scratch directory")
    args = parser.parse_args()
    sla = args.sla.resolve(strict=True)
    with TemporaryDirectory(dir=args.workspace, prefix="check-diag-") as work:
        folder = Path(work)
        cases = [
            ("vector.sla", SOURCE.replace("push(7)", "puhs(7)"), "UndefinedVariable", "puhs"),
            ("iterator.sla", SOURCE.replace(".sum()", ".suum()"), "UndefinedVariable", "suum"),
            ("missing.sla", DESK.replace("receipt.sla", "absent.sla"), "FileNotFound", "absent.sla"),
        ]
        (folder / "receipt.sla").write_text("fn receipt_total() -> i32 { return 11; }\n", encoding="utf-8")
        for name, text in (("prices.sla", SOURCE), ("desk.sla", DESK)):
            (folder / name).write_text(text, encoding="utf-8")
            check(sla, folder, name, success=True)
        for name, text, code, detail in cases:
            (folder / name).write_text(text, encoding="utf-8")
            plain = check(sla, folder, name)
            if code not in plain or detail not in plain:
                raise AssertionError((name, plain))
            for options in (("--json", name), (name, "--error-format=json")):
                diagnostic = json.loads(check(sla, folder, *options))
                if (diagnostic["code"] != code or diagnostic["file"] != name
                        or detail not in diagnostic["message"]
                        or not {"line", "column"}.issubset(diagnostic)):
                    raise AssertionError((name, diagnostic))
                if code == "FileNotFound" and diagnostic["message"] != plain:
                    raise AssertionError((name, diagnostic, plain))
        print("2 valid programs, 3 text diagnostics, 6 structured diagnostics")


if __name__ == "__main__":
    main()
