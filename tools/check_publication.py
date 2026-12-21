"""Check tracked content and approved local brand files without displaying secrets."""
import hashlib
import json
from pathlib import Path
import re
import subprocess

lock = json.loads(Path("brand.lock.json").read_text())
for name, digest in lock["files"].items():
    if hashlib.sha256(Path(name).read_bytes()).hexdigest() != digest:
        raise SystemExit(f"Review changed OSINTech asset: {name}")
risk = re.compile(rb"nvapi-[A-Za-z0-9_-]{24,}|github_pat_\w{25,}|gh[pousr]_\w{25,}|-----BEGIN [A-Z ]*PRIVATE KEY-----")
for item in subprocess.check_output(["git", "ls-files", "-z"]).split(b"\0"):
    if not item:
        continue
    p = Path(item.decode())
    if p.is_symlink() or p.name.startswith(".env") or p.suffix in (".jsonl", ".log", ".pem", ".key"):
        raise SystemExit("Remove private or local files before publication")
    if risk.search(p.read_bytes()):
        raise SystemExit(f"Review possible credentials in {p}")
subprocess.run(["python3", "tools/check_coffee.py", "--site", "docs/index.html"], check=True)
