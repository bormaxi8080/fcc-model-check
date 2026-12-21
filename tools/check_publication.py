"""Check tracked content and approved local brand files without displaying secrets."""
import hashlib
import os
import json
from pathlib import Path
import re
import subprocess

lock = json.loads(Path("brand.lock.json").read_text())
# CI has the public pin. A maintainer checkout can also verify the source.
source = Path(os.environ.get("OSINTECH_BRAND_ROOT", "../osintech-brand"))
if source.is_dir() or "OSINTECH_BRAND_ROOT" in os.environ:
    revision = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip()
    if revision != lock["revision"] or (source / "VERSION").read_text().strip() != lock["version"]:
        raise SystemExit("Review the new OSINTech release before updating the brand lock.")
    approved = {hashlib.sha256(path.read_bytes()).hexdigest()
                for folder in ("assets", "components", "design-system")
                for path in (source / folder).rglob("*") if path.is_file() and not path.is_symlink()}
    if not set(lock["files"].values()) <= approved:
        raise SystemExit("Review OSINTech originals and local hashes")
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
