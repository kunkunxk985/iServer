"""Exercise build guards against disposable source files only."""
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]


def run(args, expected=0):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if result.returncode != expected:
        raise SystemExit(f"FAIL {args}: expected {expected}, got {result.returncode}\n{result.stdout}")
    return result.stdout


with tempfile.TemporaryDirectory(prefix="iServer tests ") as folder:
    work = Path(folder)
    source = work / "sample.swift"
    scanner = [sys.executable, root / "scripts/check-swift-redeclarations.py", source]
    fixture = '''let value = 1
let message = """
"quoted" { let value = 2
let value = 3
"""
let raw = #"""
""" let value = 3
"""#
/* outer /* nested */ let value = 4 */
'''
    source.write_text(fixture, encoding="utf-8")
    run(scanner)
    source.write_text(fixture + "let value = 2\n", encoding="utf-8")
    if "sample.swift:10: redeclaration of 'value' (first declared at line 1)" not in run(scanner, 1):
        raise SystemExit("FAIL Swift literal stripping changed line numbers or scope")

    scripts = work / "scripts"
    scripts.mkdir()
    lint = scripts / "lint-no-hardcoded-colors.sh"
    shutil.copy(root / "scripts" / lint.name, lint)
    views = work / "Sources/iServer/Views"
    (views / "DesignSystem").mkdir(parents=True)
    (views / "DesignSystem/Theme.swift").write_text("let paper = Color.white\n")
    component = views / "SharedComponents.swift"
    component.write_text("let trim = .whitespaces\nbitmap.setFillColor(gray: 1, alpha: 1)\n")
    run(["bash", lint])
    for color in (".white", "Color.white", "Color(red: 1, green: 1, blue: 1)", "0xFFFFFF"):
        component.write_text(f"let invalid = {color}\n")
        if component.name not in run(["bash", lint], 1):
            raise SystemExit(f"FAIL missing color diagnostic for {color}")

print("PASS multiline Swift literals, nested comments and color guard fixtures")
