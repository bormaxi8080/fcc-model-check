"""Generate the static reference from the public CLI documentation."""
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
data = root / "docs/data"
readme = (root / "README.md").read_text()


def table(header):
    lines = readme.split("| " + header + " |", 1)[1].split("\n\n", 1)[0].splitlines()
    for row in lines[2:]:
        yield [value.strip().replace(chr(96), "") for value in row.strip("|").split("|")]


reference = [
    ["VERIFIED", "The correlated FCC event confirms the configured model."],
    ["MISMATCH", "Check the fallback route. A different model answered. Exit 1 even when the marker matches."],
    ["UNVERIFIED", "Check FCC_LOG, request-id and file permissions. Use --require-route to fail on missing evidence."],
]
for name, meaning, retry in table("Result"):
    reference.append([name, f"{meaning}. Retry policy — {retry}."])
for code, normal, strict in table("Exit"):
    reference.append([f"Exit {code}", f"Default mode — {normal}. Strict mode — {strict}."])
for name, default, purpose in table("Variable"):
    reference.append([name, f"{purpose}. Default — {default}."])
(data / "reference.json").write_text(json.dumps(reference, indent=2, ensure_ascii=False) + "\n")

# Preserve the ordering of releases in the changelog. Ignore Unreleased.
import re
import subprocess

version = subprocess.check_output(["bash", str(root / "fcc-model-check.sh"), "--version"],
                                  text=True).strip().split()[-1]
entries = []
for section in (root / "CHANGELOG.md").read_text().split("\n## ")[1:]:
    header, _, body = section.partition("\n")
    if header == "[Unreleased]":
        continue
    match = re.fullmatch(r"\[(\d+\.\d+\.\d+)\] - (\d{4}-\d{2}-\d{2})", header)
    if not match:
        raise ValueError(header)
    entries.append(dict(version=match[1], date=match[2], notes=body.strip()))
if entries[0]["version"] != version:
    raise ValueError("Script and changelog versions disagree")
(data / "releases.json").write_text(json.dumps(entries, indent=2, ensure_ascii=False) + "\n")

# Do not ship a stale option reference or omit a translation.
flags = json.loads((data / "flags.json").read_text())
translated = json.loads((data / "reference.ru.json").read_text())
help_text = subprocess.check_output(["bash", str(root / "fcc-model-check.sh"), "--help"], text=True)
missing = set(re.findall(r"--[a-z][a-z-]+", help_text)) - {item[0] for item in flags}
if missing or any(title not in translated for title, _ in reference):
    raise ValueError(f"Check CLI reference and Russian translations {missing}")

source = (root / "fcc-model-check.sh").read_text()
advice = json.loads(source.split("advice = ",1)[1].split("\n}",1)[0]+"}")
(data/"advice.json").write_text(json.dumps(advice,ensure_ascii=False,indent=2)+"\n")

manuals = [dict(name=name,text=" ".join((root/name).read_text().split()))
           for name in ("README.md","README.ru.md","INTEGRATIONS.md","CONTRIBUTING.md","SECURITY.md")]
(data/"manuals.json").write_text(json.dumps(manuals,ensure_ascii=False,indent=2)+"\n")
files = sorted(str(p.relative_to(root/"docs")) for p in (root/"docs").rglob("*")
               if p.is_file() and p.name not in ("sw.js","precache.js") and not p.name.startswith("."))
(root/"docs/precache.js").write_text("self.preCache = "+json.dumps(dict(version=version,files=files),indent=2)+";\n")

import hashlib
digest = hashlib.sha256((root/"fcc-model-check.sh").read_bytes()).hexdigest()
(root/"Formula").mkdir(exist_ok=True)
(root/"Formula/fcc-model-check.rb").write_text(
    (root/"tools/formula.rb.in").read_text().replace("@VERSION@",version).replace("@SHA256@",digest))
