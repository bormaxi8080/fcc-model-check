#!/usr/bin/env bash

set -u

readonly VERSION='1.24.2'

if [[ "$#" -eq 1 && "$1" == "--check-update" ]]; then
    latest=$(curl -q -fsS --max-time 12 https://api.github.com/repos/bormaxi8080/fcc-model-check/releases/latest | jq -er '.tag_name | select(type=="string")') || exit 1
    [[ "$latest" =~ ^v[0-9]+[.][0-9]+[.][0-9]+$ ]] || exit 1
    printf 'Installed v%s · latest %s\n' "$VERSION" "$latest"
    exit 0
fi

if [[ "$#" -eq 1 && "$1" == "--version" ]]; then
    printf 'fcc-model-check %s\n' "$VERSION"
    exit 0
fi

# Profiles select local data files only. Never source a profile as shell code.
if [[ "${1:-}" == --profile ]]; then
    [[ "${2:-}" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$ ]] || {
        echo "Invalid profile" >&2
        exit 1
    }
    profile_dir="$HOME/.fcc/profiles/$2"
    [[ -d "$profile_dir" && ! -L "$profile_dir" ]] || {
        echo "Missing profile" >&2
        exit 1
    }
    FCC_ENV="$profile_dir/.env"
    FCC_LOG="$profile_dir/server.log"
    export FCC_ENV FCC_LOG
    export FCC_HISTORY_DEFAULT="$profile_dir/checks.jsonl"
    unset NVIDIA_NIM_API_KEY
    shift 2
fi
FCC_ENV="${FCC_ENV:-$HOME/.fcc/.env}"
FCC_URL="${FCC_URL:-http://127.0.0.1:8082}"
FCC_TOKEN="${FCC_TOKEN:-freecc}"
FCC_LOG="${FCC_LOG:-$HOME/.fcc/logs/server.log}"
PYTHON_BIN="${PYTHON_BIN:-python3}"
STRICT="${STRICT:-0}"

NVIDIA_URL="${NVIDIA_URL:-https://integrate.api.nvidia.com/v1/chat/completions}"

RETRY_ATTEMPTS="${RETRY_ATTEMPTS:-3}"
RETRY_DELAY="${RETRY_DELAY:-2}"

DIRECT_MAX_TOKENS="${DIRECT_MAX_TOKENS:-64}"
FCC_MAX_TOKENS="${FCC_MAX_TOKENS:-256}"
FCC_RETRY_MAX_TOKENS="${FCC_RETRY_MAX_TOKENS:-1024}"

DIRECT_CONNECT_TIMEOUT="${DIRECT_CONNECT_TIMEOUT:-15}"
DIRECT_MAX_TIME="${DIRECT_MAX_TIME:-180}"

FCC_CONNECT_TIMEOUT="${FCC_CONNECT_TIMEOUT:-5}"
FCC_MAX_TIME="${FCC_MAX_TIME:-180}"

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------

# Optional orchestration. Keep individual probes in the Bash engine below.
for option in "$@"; do
    case "$option" in
        --max-latency | --max-ttft | --notify | --alert-after | --history-info | --history-rotate | --history-prune | --rotate-mib | --interactive | --support-bundle | --benchmark | --runs | --baseline | --check-keys | --explain | --troubleshoot | --lang)
            exec "$PYTHON_BIN" - "$BASH" "$0" "$@" <<'PYCONTROL'
import argparse
import json
import os
import subprocess
import sys

bash, script, *argv = sys.argv[1:]
class Options(argparse.ArgumentParser):
    def error(self,message):
        self.exit(1,"ERROR: "+message+"\n")

parser = Options(prog="fcc-model-check", allow_abbrev=False, add_help=False)
parser.add_argument("--lang", choices=["en","ru"], default="en")
parser.add_argument("--explain", action="store_true")
parser.add_argument("--troubleshoot", action="store_true")
parser.add_argument("--check-keys", action="store_true")
parser.add_argument("--benchmark",action="store_true")
parser.add_argument("--runs",type=int)
parser.add_argument("--baseline")
parser.add_argument("--max-latency",type=int)
parser.add_argument("--max-ttft",type=int)
parser.add_argument("--alert-after",type=int)
parser.add_argument("--notify",choices=["desktop","webhook","discord","telegram"])
maintenance = parser.add_mutually_exclusive_group()
maintenance.add_argument("--history-info",action="store_true")
maintenance.add_argument("--history-rotate",action="store_true")
maintenance.add_argument("--history-prune")
maintenance.add_argument("--rotate-mib",type=int)
parser.add_argument("--interactive",action="store_true")
parser.add_argument("--support-bundle",action="store_true")
args, rest = parser.parse_known_args(argv)
ru = args.lang == "ru"
def tr(en, russian):
    return russian if ru else en

def run(flags):
    return subprocess.run([bash,script,*flags],text=True,capture_output=True)

# Shared with the offline guide via tools/site.py.
advice = {
 "AUTH": ["Check the selected credential and endpoint.", "Проверьте выбранный ключ и адрес сервиса."],
 "FCC-AUTH": ["Check FCC_TOKEN and the upstream credentials.", "Проверьте FCC_TOKEN и ключи провайдера."],
 "DEGRADED": ["NVIDIA reports a degraded function. Retry later or choose another model.", "NVIDIA сообщает о недоступности функции модели. Повторите позже или выберите другую модель."],
 "TEMPORARY": ["Compare both paths after a pause.", "После паузы сравните оба маршрута."],
 "RATE-LIMIT": ["Pause checks and review quota.", "Приостановите проверки и уточните квоту."],
 "404": ["Verify the endpoint and run --list-models.", "Проверьте адрес и запустите --list-models."],
 "EOL": ["Check for a replacement in --list-models.", "Найдите замену через --list-models."],
 "ERROR": ["Run --doctor and check the selected model.", "Запустите --doctor и проверьте выбранную модель."],
 "UNVERIFIED": ["Check FCC_LOG permissions and request correlation.", "Проверьте доступ к FCC_LOG и идентификаторы запросов."],
 "MISMATCH": ["Check the fallback chain and tier mapping.", "Проверьте резервный маршрут и назначение модели."],
 "INCONCLUSIVE": ["Check the token budget and repeat a text probe.", "Проверьте лимит токенов и повторите текстовую проверку."],
 "PASS": ["Probe passed.", "Проверка пройдена."]
}

machine = "--json" in rest
monitor = any(x is not None for x in (args.max_latency,args.max_ttft,args.alert_after,args.notify))
maintain = args.history_info or args.history_rotate or args.history_prune is not None or args.rotate_mib is not None
if sum(map(bool,(monitor,maintain,args.support_bundle,args.interactive,args.benchmark,
                 args.check_keys,args.explain or args.troubleshoot))) > 1:
    parser.error("Select one operation")
if not args.benchmark and (args.runs is not None or args.baseline is not None):
    parser.error("Use --benchmark")
if monitor:
    import time
    import urllib.request
    import re
    if any(x is not None and x<1 for x in (args.max_latency,args.max_ttft,args.alert_after)):
        parser.error("Thresholds must be positive")
    if any(x in rest for x in ("--stats","--compare","--export","--doctor","--list-models","--dry-run","--check-config")):
        parser.error("Use live probe flags with thresholds")
    if args.max_ttft and not any(x in rest for x in ("--all-probes","--stream")):
        parser.error("TTFT needs streaming")
    timer = Options(add_help=False,allow_abbrev=False)
    timer.add_argument("--watch",type=int)
    settings, flags = timer.parse_known_args(rest)
    interval = settings.watch
    if interval is not None and not 1<=interval<=86400:
        parser.error("Choose 1–86400 seconds")
    channel = args.notify
    url = os.getenv("FCC_WEBHOOK_URL","")
    chat = os.getenv("FCC_TELEGRAM_CHAT","")
    if channel=="telegram":
        token = os.getenv("FCC_TELEGRAM_TOKEN","")
        if not chat or not re.fullmatch(r"[0-9]+:[A-Za-z0-9_-]+",token):
            sys.exit("Configure FCC_TELEGRAM_TOKEN and FCC_TELEGRAM_CHAT")
        url = "https://api.telegram.org/bot"+token+"/sendMessage"
    if channel in ("discord","webhook") and not url.startswith("https://"):
        sys.exit("Set HTTPS FCC_WEBHOOK_URL")
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self,*unused):
            return None

    def notify(text):
        if channel=="desktop":
            command = (["osascript","-e",'display notification "'+text+'" with title "FCC Model Check"']
                       if sys.platform=="darwin" else ["notify-send","FCC Model Check",text])
            subprocess.run(command,check=True,timeout=10)
        elif channel:
            data = {"content":text} if channel=="discord" else {"text":text}
            if channel=="telegram":
                data["chat_id"]=chat
            request = urllib.request.Request(url,data=json.dumps(data).encode(),headers={"Content-Type":"application/json"})
            with urllib.request.build_opener(NoRedirect).open(request,timeout=10):
                pass
        print(text,file=sys.stderr)

    consecutive = 0
    active = False
    while True:
        result = run([*flags,"--json","--strict"])
        if not result.stdout:
            sys.exit("Monitor configuration failed")
        report = json.loads(result.stdout)
        exceeded = []
        for row in report["results"]:
            for metric,limit in (("latency_ms",args.max_latency),("ttft_ms",args.max_ttft)):
                if limit and (metric!="ttft_ms" or row["probe"]=="stream") and (row[metric] is None or row[metric]>limit):
                    exceeded.append([row["tier"],row["path"],row["probe"],metric])
        status = result.returncode or (2 if exceeded else 0)
        consecutive = consecutive+1 if status else 0
        report.update(exit_code=status,threshold_failures=exceeded)
        print(json.dumps(report) if machine else f"Exit {status} · {exceeded}",flush=True)
        try:
            if not active and consecutive >= (args.alert_after or 1):
                notify("FCC Model Check failed")
                active = True
            elif active and not status:
                notify("FCC Model Check recovered")
                active = False
        except (OSError,ValueError,subprocess.SubprocessError):
            print("Notification delivery failed",file=sys.stderr)
            if not interval:
                sys.exit(1)
        if not interval:
            sys.exit(status)
        time.sleep(interval)

if maintain:
    import datetime as dt
    import fcntl
    import tempfile
    import re
    import stat
    from pathlib import Path
    io = Options(allow_abbrev=False)
    io.add_argument("--history",default=os.getenv("FCC_HISTORY_DEFAULT") or os.path.expanduser("~/.fcc/checks.jsonl"))
    io.add_argument("--json",action="store_true")
    io.add_argument("--strict",action="store_true")
    io.add_argument("--dry-run",action="store_true")
    settings = io.parse_args(rest)
    path = Path(settings.history)
    if args.history_prune is not None and not re.fullmatch("[1-9][0-9]{0,4}d",args.history_prune):
        parser.error("Use a positive window such as 90d")
    if args.rotate_mib is not None and args.rotate_mib < 1:
        parser.error("Expected a positive MiB count")
    now = dt.datetime.now(dt.timezone.utc)
    cutoff = now-dt.timedelta(days=int(args.history_prune[:-1])) if args.history_prune else None
    try:
        with os.fdopen(os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),"rb") as src:
            fcntl.flock(src,fcntl.LOCK_EX)
            meta = os.fstat(src.fileno())
            if not stat.S_ISREG(meta.st_mode) or meta.st_nlink!=1 or not os.path.samestat(meta,path.lstat()):
                raise ValueError
            rotate = args.history_rotate or (args.rotate_mib and meta.st_size >= args.rotate_mib*1048576)
            stats = dict(bytes=meta.st_size,runs=0,selected=0)
            with tempfile.NamedTemporaryFile(dir=path.parent,delete=False) as tmp:
                try:
                    for line in src:
                        record = json.loads(line)
                        time = dt.datetime.fromisoformat(record["timestamp"].replace("Z","+00:00"))
                        if not time.tzinfo or not isinstance(record["results"],list):
                            raise ValueError
                        stats["runs"]+=1
                        if rotate or (cutoff and time<cutoff):
                            stats["selected"]+=1
                        elif cutoff:
                            tmp.write(line)
                    if stats["selected"] and not settings.dry_run:
                        tmp.flush()
                        os.fsync(tmp.fileno())
                        backup = str(path)+"."+now.strftime("%Y%m%dT%H%M%S%fZ")+".bak"
                        with os.fdopen(os.open(backup,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600),"wb") as dest:
                            src.seek(0)
                            import shutil
                            shutil.copyfileobj(src,dest)
                            dest.flush()
                            os.fsync(dest.fileno())
                        os.replace(tmp.name,path)
                        stats["backup"]=backup
                finally:
                    Path(tmp.name).unlink(missing_ok=True)
        print(json.dumps(stats))
    except (ValueError,TypeError,OSError,KeyError,AttributeError):
        sys.exit("Cannot safely process this history")
    sys.exit(0)

if args.interactive:
    if rest:
        parser.error("Use --interactive on its own")
    from pathlib import Path
    default = os.getenv("FCC_HISTORY_DEFAULT") or os.path.expanduser("~/.fcc/checks.jsonl")
    def choose(label,choices):
        print(label,flush=True)
        for i,item in enumerate(choices,1):
            print(i,item)
        while True:
            answer = input("> ").strip()
            if answer in [str(i) for i in range(1,len(choices)+1)]:
                return choices[int(answer)-1]
    try:
        with open("/dev/tty") as tty:
            sys.stdin = tty
            action = choose(tr("Action","Действие"),["doctor","probe","stats","export","quit"])
            if action=="quit":
                sys.exit(0)
            if action=="export":
                fmt = choose(tr("Format","Формат"),["html","csv","prometheus"])
                result = run(["--export",fmt,"--history",default])
                if result.returncode:
                    sys.exit(result.stderr)
                dest = Path(input(tr("New file > ","Новый файл > "))).expanduser()
                with os.fdopen(os.open(dest,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),"w") as out:
                    out.write(result.stdout)
                print(dest)
                sys.exit(0)
            tier = choose(tr("Tier","Уровень"),["opus","sonnet","haiku","fable","all"])
            flags = [] if tier=="all" else ["--tier",tier]
            if action=="stats":
                flags += ["--stats",choose(tr("Period","Период"),["24h","7d","30d"])]
            elif action=="doctor":
                flags += ["--doctor"]
            else:
                path = choose(tr("Path","Маршрут"),["direct","fcc","both"])
                if path!="both":
                    flags.append("--"+path+"-only")
                kind = choose(tr("Probe","Проверка"),["text","stream","tools","all-probes","structured","system","conversation","unicode","parallel-tools","long-context"])
                if kind!="text":
                    flags += ["--"+kind] if kind in ("stream","tools","all-probes") else ["--capability",kind]
                if subprocess.call([bash,script,*flags,"--dry-run"]):
                    sys.exit(1)
                if choose(tr("Use live quota?","Расходовать квоту?"),["no","yes"])!="yes":
                    sys.exit(0)
                if choose(tr("Save history?","Записать историю?"),["no","yes"])=="yes":
                    flags += ["--history",default]
            sys.exit(subprocess.call([bash,script,*flags]))
    except (OSError,EOFError,KeyboardInterrupt):
        sys.exit(tr("Check terminal or output path","Проверьте терминал и путь файла"))

if args.support_bundle:
    import collections
    import platform
    flags = Options(allow_abbrev=False)
    flags.add_argument("--history")
    flags.add_argument("--strict",action="store_true")
    file = flags.parse_args(rest).history
    result = run(["--stats","30d","--json"]+(["--history",file] if file else []))
    if result.returncode:
        sys.exit("No readable history in the last 30 days")
    totals = collections.Counter()
    for row in json.loads(result.stdout)["results"]:
        for name in ("samples","auth","rate_limits","mismatches"):
            totals[name]+=row[name]
    print(json.dumps(dict(os=platform.system(),version=run(["--version"]).stdout.strip(),
                     python=platform.python_version(),days=30,counts=totals),indent=2))
    sys.exit(0)

if args.benchmark:
    import math
    import statistics
    import collections
    count = args.runs if args.runs is not None else 3
    if not 1 <= count <= 50 or any(x in rest for x in
            ("--stats","--compare","--watch","--list-models","--doctor","--check-config","--export","--history")):
        parser.error("Benchmark needs 1–50 runs and live probe options")
    flags = [x for x in rest if x not in ("--dry-run","--json")] + ["--json"]
    pre = run([*flags,"--dry-run"])
    if pre.returncode:
        sys.exit("Invalid benchmark configuration")
    plan = json.loads(pre.stdout)
    initial = plan["initial_requests"]*count
    if "--dry-run" in rest:
        print(json.dumps(dict(runs=count,initial_requests=initial)))
        sys.exit(0)
    previous = {}
    if args.baseline:
        try:
            with open(args.baseline) as f:
                previous = {r["id"]:r["p95_ms"] for r in json.load(f)["benchmark"]}
            if any(type(x) not in (int,float,type(None)) for x in previous.values()):
                raise ValueError
        except (ValueError,TypeError,KeyError,OSError):
            sys.exit("Invalid benchmark baseline")
    print(tr("Initial requests","Первичных запросов"),initial,file=sys.stderr)
    groups = collections.defaultdict(list)
    codes = []
    for i in range(count):
        result = run(flags)
        if not result.stdout:
            sys.exit("Benchmark setup failed")
        codes.append(result.returncode)
        for row in json.loads(result.stdout)["results"]:
            groups[row["tier"],row["model"],row["probe"],row["path"]].append(row)
        if any(rs[-1]["status"] in ("AUTH","RATE-LIMIT") for rs in groups.values()):
            break
    output = []
    def median(values):
        items = [v for v in values if v is not None]
        return round(statistics.median(items),2) if items else None
    for key, rows in groups.items():
        identity = "/".join(key)
        times = sorted(r["latency_ms"] for r in rows if r["latency_ms"] is not None)
        p95 = times[math.ceil(len(times)*.95)-1] if times else None
        prior = previous.get(identity)
        direct = groups.get((*key[:3],"direct"),[]) if key[-1]=="fcc" else []
        delta = median(b["latency_ms"]-a["latency_ms"] for a,b in zip(direct,rows)
                       if a["status"]==b["status"]=="PASS" and None not in (a["latency_ms"],b["latency_ms"]))
        output.append(dict(id=identity,samples=len(rows),pass_percent=round(100*sum(r["status"]=="PASS" for r in rows)/len(rows),2),
            p95_ms=p95,median_ms=median(times),ttft_ms=median(r["ttft_ms"] for r in rows),
            total_ms=median(r["total_ms"] for r in rows),fcc_minus_direct_ms=delta,
            p95_change_ms=p95-prior if None not in (prior,p95) else None,
            tokens_per_second=median(1000*r["output_tokens"]/r["latency_ms"] for r in rows
                if r.get("output_tokens") and r["latency_ms"] and r["status"]=="PASS")))
    if machine:
        print(json.dumps(dict(benchmark=output)))
    else:
        for item in output:
            print(" ".join(f"{k}={v}" for k,v in item.items()))
    sys.exit(1 if 1 in codes else max(codes))
if args.check_keys:
    # One selected tier, one attempt per configured credential. Stop on quota.
    keys_parser = Options(allow_abbrev=False)
    keys_parser.add_argument("--tier",default="haiku",type=str.lower,choices=["opus","sonnet","fable","haiku"])
    for flag in ["--strict","--json","--direct-only"]:
        keys_parser.add_argument(flag,action="store_true")
    selected = keys_parser.parse_args(rest)
    try:
        from dotenv import dotenv_values
        cfg = dotenv_values(os.getenv("FCC_ENV") or os.path.expanduser("~/.fcc/.env"))
        raw = (os.getenv("NVIDIA_NIM_API_KEY") or cfg.get("NVIDIA_NIM_API_KEY") or "").strip()
        keys = json.loads(raw) if raw.startswith("[") else [raw]
        if not isinstance(keys,list) or not 1 <= len(keys) <= 16:
            raise ValueError
    except (ImportError,ValueError,OSError):
        sys.exit("Expected 1–16 configured keys")
    os.environ["RETRY_ATTEMPTS"] = "1"
    rows = []
    for index in range(1,len(keys)+1):
        result = run(["--direct-only","--tier",selected.tier,"--key-index",str(index),"--json","--strict"])
        if not result.stdout:
            sys.exit("Check configuration with --check-config")
        row = json.loads(result.stdout)["results"][0]
        rows.append(dict(index=index,status=row["status"],latency_ms=row["latency_ms"]))
        if row["status"] == "RATE-LIMIT":
            break
    if machine:
        print(json.dumps(dict(configured=len(keys),results=rows)))
    else:
        for row in rows:
            print("#"+str(row["index"]),row["status"],row["latency_ms"],"ms")
        print(tr("Passed","Успешно"),sum(r["status"]=="PASS" for r in rows),"/",len(keys))
    sys.exit(int(any(r["status"]!="PASS" for r in rows)))

if any(x in rest for x in ("--watch","--stats","--compare","--export","--check-config","--doctor","--dry-run","--list-models","--help","-h")):
    parser.error(tr("Choose a single live check.","Выберите одиночную проверку модели."))
if not machine:
    rest.append("--json")
if args.troubleshoot:
    if "--history" in rest:
        parser.error("--troubleshoot conflicts with --history")
    for mode in ["--check-config","--doctor"]:
        step = run([*rest,mode])
        print(mode, tr("failed","ошибка") if step.returncode else "OK", file=sys.stderr)
        if step.returncode:
            sys.exit(step.stderr or step.stdout)
result = run(rest)
if not result.stdout:
    sys.exit(tr("Setup failed. Run --doctor.","Ошибка настройки. Запустите --doctor."))
report = json.loads(result.stdout)
for row in report["results"]:
    code = row["status"]
    if row["route"] == "MISMATCH" or (code == "PASS" and row["route"] == "UNVERIFIED"):
        code = row["route"]
    elif code == "TEMPORARY" and row["path"] == "direct" and row["http_status"] == 400:
        code = "DEGRADED"
    elif code == "AUTH" and row["path"] == "fcc":
        code = "FCC-AUTH"
    url = "https://bormaxi8080.github.io/fcc-model-check/?lang="+args.lang+"#diag-"+code
    note = tr(*advice[code])
    row["diagnosis"] = dict(code=code, advice=note, url=url)
    if not machine:
        print(row["tier"],row["path"],row["probe"],row["status"],note)
        if code != "PASS":
            print(url)
if machine:
    print(json.dumps(report,ensure_ascii=False))
sys.exit(result.returncode)
PYCONTROL
            ;;
    esac
done

key_index=1
tiers=(FABLE OPUS SONNET HAIKU)
direct=1
fcc=1
json=0
probe=text
parallel=0
history_file=""
require_route=0
inspection=""
original=("$@")
watch=""
stats_window=""
format=""
compare=0
while (($#)); do
    case "$1" in
        --watch)
            if [[ -n "$watch" || ! "${2:-}" =~ ^[1-9][0-9]{0,7}$ ]]; then
                echo "ERROR: --watch needs positive seconds" >&2
                exit 1
            fi
            watch_index=$((${#original[@]} - $#))
            watch="$2"
            shift
            ;;
        --stats)
            if [[ ! "${2:-}" =~ ^[1-9][0-9]{0,5}[hd]$ ]]; then
                echo "ERROR: --stats needs a window such as 24h or 7d" >&2
                exit 1
            fi
            stats_window="$2"
            shift
            ;;
        --compare) compare=1 ;;
        --export)
            case "${2:-}" in csv | html | prometheus)
                format="$2"
                shift
                ;;
            *)
                echo "ERROR: choose csv, html or prometheus" >&2
                exit 1
                ;;
            esac
            ;;
        --doctor | --check-config | --dry-run | --list-models)
            if [[ -n "$inspection" ]]; then
                echo "Choose one inspection mode" >&2
                exit 1
            fi
            inspection="$1"
            ;;
        --key-index)
            [[ "${2:-}" =~ ^[1-9][0-9]{0,5}$ ]] || exit 1
            key_index="$2"
            shift
            ;;
        --strict) STRICT=1 ;;
        --history)
            shift
            if [[ -z "${1:-}" || "${1:-}" == -* ]]; then
                echo "ERROR: --history needs a file path" >&2
                exit 1
            fi
            history_file="$1"
            ;;
        --capability)
            [[ "$probe" == text ]] || exit 1
            case "${2:-}" in
                structured | system | conversation | unicode | parallel-tools | long-context)
                    probe="$2"
                    shift
                    ;;
                *)
                    echo "Invalid capability" >&2
                    exit 1
                    ;;
            esac
            ;;
        --stream | --tools | --all-probes)
            if [[ "$probe" != text ]]; then
                echo "ERROR: select one probe type" >&2
                exit 1
            fi
            case "$1" in --stream) probe=stream ;; --tools) probe=tools ;; *) probe=all ;; esac
            ;;
        --parallel) parallel=1 ;;
        --require-route) require_route=1 ;;
        --json) json=1 ;;
        --direct-only) fcc=0 ;;
        --fcc-only) direct=0 ;;
        --tier)
            shift
            (($#)) || {
                echo "ERROR: missing tier" >&2
                exit 1
            }
            tier=$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')
            if [[ ! "$tier" =~ ^(FABLE|OPUS|SONNET|HAIKU)(,(FABLE|OPUS|SONNET|HAIKU))*$ ]]; then
                echo "ERROR: expected comma-separated tiers" >&2
                exit 1
            fi
            IFS=, read -r -a tiers <<<"$tier"
            seen=","
            for selected in "${tiers[@]}"; do
                if [[ "$seen" == *",$selected,"* ]]; then
                    echo "Duplicate tier" >&2
                    exit 1
                fi
                seen="$seen$selected,"
            done
            ;;
        --help | -h)
            echo "Usage: $0 [--strict] [--json] [--stream | --tools | --all-probes] [--history FILE] [--parallel] [--require-route] [--tier NAME[,NAME...]] [--direct-only | --fcc-only] | --version"
            echo "Direct credentials: --key-index N | --check-keys [--tier NAME]"
            echo "Benchmark: --benchmark [--runs N] [--baseline FILE] [--dry-run]"
            echo "Monitor limits: --max-latency MS --max-ttft MS --notify CHANNEL --alert-after N"
            echo "Extended probe: --capability structured|system|conversation|unicode|parallel-tools|long-context"
            echo "Select files: --profile NAME (first option)"
            echo "Maintenance: --history-info | --history-rotate | --history-prune 90d | --rotate-mib N [--dry-run]"
            echo "Terminal menu: --interactive [--lang ru]"
            echo "Maintenance: --check-update | --support-bundle [--history FILE]"
            echo "Review before sharing. No upload."
            echo "Diagnostics: --explain | --troubleshoot [--lang en|ru]"
            echo "Monitor: --watch SECONDS (repeat live probes until interrupted)"
            echo "Offline: [--stats 24h|7d | --compare] [--history FILE] [--json | --export csv|html|prometheus]"
            echo "Catalog: --list-models [--json]"
            echo "Inspection: --doctor (FCC reachability), --check-config or --dry-run (offline)"
            echo "Strict mode: exit 2 for temporary failures or inconclusive semantics."
            exit 0
            ;;
        *)
            echo "ERROR: unknown argument: $1" >&2
            exit 1
            ;;
    esac
    shift
done
if ((!direct && !fcc)); then
    echo "ERROR: choose one probe mode" >&2
    exit 1
fi
if ((require_route && !fcc)); then
    echo "ERROR: --require-route needs the FCC path" >&2
    exit 1
fi
if [[ -n "$stats_window" || "$compare" == 1 || -n "$format" ]]; then
    if [[ -n "$inspection" || -n "$watch" || (-n "$stats_window" && "$compare" == 1) ||
        (-n "$format" && "$json" == 1) || "$probe" != text || "$parallel" == 1 || "$require_route" == 1 ]]; then
        echo "ERROR: choose one history operation and one output format without probe options." >&2
        exit 1
    fi
    "$PYTHON_BIN" - "${history_file:-${FCC_HISTORY_DEFAULT:-$HOME/.fcc/checks.jsonl}}" "$stats_window" "$compare" "$format" "$json" "$direct" "$fcc" "${tiers[@]}" <<'PYANALYZE'
import csv
import datetime as dt
import fcntl
import html
import json
import math
import os
import stat
import statistics
import sys
import time
from collections import defaultdict, deque

path, window, compare, fmt, machine, direct, fcc, *tiers = sys.argv[1:]
paths = [p for p, enabled in [('direct', direct), ('fcc', fcc)] if int(enabled)]
mode = 'stats' if window else 'compare' if int(compare) else 'latest'
cutoff = time.time() - int(window[:-1]) * (3600 if window.endswith('h') else 86400) if window else 0
recent = deque(maxlen=2 if mode == 'compare' else 1)
groups = defaultdict(list)
identity = ['tier','path','probe']
def key(row):
    return tuple(row[k] for k in identity)

def read_run(line):
    report = json.loads(line)
    if report.get('schema_version','1.0') != '1.0':
        raise ValueError
    timestamp = dt.datetime.fromisoformat(report['timestamp'].replace('Z','+00:00'))
    if timestamp.tzinfo is None or not isinstance(report['results'], list):
        raise ValueError
    if timestamp.timestamp() < cutoff:
        return []
    rows = []
    for item in report['results']:
        if item['tier'] not in tiers or item['path'] not in paths:
            continue
        row = {k:item.get(k) for k in ('tier','path','model','status','route','latency_ms','total_ms','ttft_ms','attempts')}
        row.update(probe=item.get('probe',report.get('probe','text')), timestamp=report['timestamp'])
        if not all(isinstance(row[k],str) for k in ('model','status','probe')) or any(
                row[k] is not None and (type(row[k]) is not int or row[k]<0)
                for k in ('latency_ms','total_ms','ttft_ms','attempts')):
            raise ValueError
        if row['status'] not in ('PASS','ERROR','AUTH','RATE-LIMIT','TEMPORARY','404','INCONCLUSIVE','EOL') or row['probe'] not in ('text', 'stream', 'tools', 'structured', 'unicode', 'system', 'conversation', 'parallel-tools', 'long-context') or row['route'] not in (None,'MISMATCH','VERIFIED','UNVERIFIED'):
            raise ValueError
        rows.append(row)
    return rows

line_no = 0
try:
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, encoding='utf-8') as source:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise ValueError
        fcntl.flock(fd, fcntl.LOCK_SH)
        for line_no, line in enumerate(source, 1):
            if not line.strip():
                continue
            rows = read_run(line)
            if not rows:
                continue
            if mode == 'stats':
                for row in rows:
                    groups[key(row)+(row['model'],)].append(row)
            else:
                recent.append({key(row):row for row in rows})
except (OSError, ValueError, TypeError, AttributeError, KeyError, OverflowError, RecursionError):
    sys.exit(f"ERROR: cannot read history or invalid report at line {line_no}")

output = []
if mode == 'stats':
    for group, rows in groups.items():
        times = sorted(r['latency_ms'] for r in rows if r['latency_ms'] is not None)
        passed = sum(r['status']=='PASS' for r in rows)
        output.append(dict(zip(identity + ['model'], group), samples=len(rows),
            pass_percent=round(100*passed/len(rows), 2),
            mean_ms=round(statistics.mean(times), 2) if times else None,
            median_ms=statistics.median(times) if times else None,
            p95_ms=times[math.ceil(0.95*len(times))-1] if times else None,
            auth=sum(r['status']=='AUTH' for r in rows),
            rate_limits=sum(r['status']=='RATE-LIMIT' for r in rows),
            mismatches=sum(r['route']=='MISMATCH' for r in rows)))
elif mode == 'compare':
    if len(recent) != 2:
        sys.exit("ERROR: two matching runs required")
    before, after = recent
    for group in sorted(before.keys() | after.keys()):
        old, new = before.get(group, {}), after.get(group, {})
        a, b = old.get('latency_ms'), new.get('latency_ms')
        output.append(dict(zip(identity,group), previous_model=old.get('model'), model=new.get('model'),
            previous_status=old.get('status'), status=new.get('status'),
            previous_route=old.get('route'), route=new.get('route'),
            delta_ms=b-a if a is not None and b is not None else None))
elif recent:
    output = list(recent[-1].values())
if not output:
    sys.exit("ERROR: no matching history")
fields = list(output[0])
def cell(value):
    return '-' if value is None else ''.join(c if c.isprintable() else ' ' for c in str(value))
if int(machine):
    print(json.dumps(dict(mode=mode,window=window or None,results=output)))
elif fmt == 'html':
    print('<!doctype html><html lang="en"><meta charset="utf-8"><title>FCC Model Check</title>')
    print('<style>body{font:16px system-ui;color:#142c2a}td,th{padding:.6rem;border-bottom:1px solid #ccc;text-align:left}</style>')
    print('<h1>FCC Model Check</h1><table><caption>'+mode+' '+window+'</caption>')
    print('<tr>'+''.join('<th>'+f+'</th>' for f in fields)+'</tr>')
    for row in output:
        print('<tr>'+''.join('<td>'+html.escape(cell(row[f]))+'</td>' for f in fields)+'</tr>')
    print('</table></html>')
elif fmt == 'prometheus':
    for row in output:
        labels = ','.join(k+'='+json.dumps(cell(row[k]), ensure_ascii=False)
                          for k in identity + ['model'])
        for name, val in row.items():
            if isinstance(val,(int,float)):
                print('fcc_'+name+'{'+labels+'}',val)
        if 'status' in row:
            print('fcc_probe_success{'+labels+'}',int(row['status']=='PASS'))
            print('fcc_route_mismatch{'+labels+'}',int(row['route']=='MISMATCH'))
else:
    writer = csv.writer(sys.stdout, delimiter=',' if fmt=='csv' else '\t', lineterminator='\n')
    writer.writerow(fields)
    for row in output:
        values = []
        for f in fields:
            value = cell(row[f])
            if fmt == 'csv' and isinstance(row[f],str) and value.lstrip().startswith(('=', '+', '-', '@')):
                value = "'" + value
            values.append(value)
        writer.writerow(values)
PYANALYZE
    exit $?
fi
if [[ -n "$watch" ]]; then
    if [[ -n "$inspection" ]]; then
        echo "ERROR: watch requires live probes" >&2
        exit 1
    fi
    unset "original[$watch_index]" "original[$((watch_index + 1))]"
    trap 'exit 130' INT
    trap 'exit 143' TERM
    while true; do
        "$BASH" "$0" ${original[@]+"${original[@]}"}
        sleep "$watch" || exit 1
    done
fi
if [[ -n "$inspection" && -n "$history_file" ]]; then
    echo "Inspection cannot write probe history" >&2
    exit 1
fi
if [[ "$inspection" == --doctor ]]; then
    if ! curl -q --version | awk 'NR == 1 {split($2,v,"."); ok=(v[1]>7 || (v[1]==7 && v[2]>=55))} END {exit !ok}'; then
        echo "ERROR: curl 7.55+ required" >&2
        exit 1
    fi
    printf 'Bash %s · Python %s · curl %s · jq %s\n' "$BASH_VERSION" "$PYTHON_BIN" \
        "$(curl -q --version | awk 'NR==1 {print $2}')" "$(jq --version)" >&2
fi
# Keep setup diagnostics separate from machine-readable results.
exec 3>&1
if ((json)); then exec 1>&2; fi

if [[ ! -f "$FCC_ENV" ]]; then
    echo "ERROR: FCC env file not found: $FCC_ENV"
    exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
    echo "ERROR: curl is not installed."
    exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
    echo "ERROR: jq is not installed."
    exit 1
fi

if [[ "$STRICT" != 0 && "$STRICT" != 1 ]]; then
    echo "ERROR: STRICT must be 0 or 1." >&2
    exit 1
fi
for name in RETRY_ATTEMPTS DIRECT_MAX_TOKENS FCC_MAX_TOKENS FCC_RETRY_MAX_TOKENS; do
    value="${!name}"
    if [[ ! "$value" =~ ^[1-9][0-9]*$ || ${#value} -gt 9 ]]; then
        echo "ERROR: $name must be a positive integer (at most 9 digits)." >&2
        exit 1
    fi
done
for name in RETRY_DELAY DIRECT_CONNECT_TIMEOUT DIRECT_MAX_TIME FCC_CONNECT_TIMEOUT FCC_MAX_TIME; do
    if [[ ! "${!name}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
        echo "ERROR: $name must be a non-negative number." >&2
        exit 1
    fi
done

if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
    echo "ERROR: Python 3 is required (set PYTHON_BIN if necessary)." >&2
    exit 1
fi

# Do not source .env: it contains data, not trusted shell commands. dotenv handles
# quoting/escaping; FCC stores credentials as a JSON array inside that value.
config="$(
    "$PYTHON_BIN" - "$FCC_ENV" "$direct" "$key_index" <<'PYCONFIG'
import json
import os
import sys
try:
    from dotenv import dotenv_values
except ImportError:
    sys.exit("ERROR: python-dotenv is required by PYTHON_BIN (python3 -m pip install python-dotenv).")
try:
    values = dotenv_values(sys.argv[1])
    raw = os.environ.get("NVIDIA_NIM_API_KEY") or values.get("NVIDIA_NIM_API_KEY") or ""
    raw = raw.strip() if sys.argv[2] == "1" else "unused"
    keys = json.loads(raw) if raw.startswith("[") else [raw]
    if not isinstance(keys, list) or not keys or any(
        not isinstance(key, str) or not key.strip() or "\r" in key or "\n" in key
        for key in keys
    ):
        raise ValueError
    result = {key: values.get(key) or "" for key in (
        "MODEL_FABLE", "MODEL_OPUS", "MODEL_SONNET", "MODEL_HAIKU"
    )}
    for value in result.values():
        if value.startswith(("nvapi-", "github_pat_")) or any(ord(c) < 32 for c in value):
            raise ValueError
    index = int(sys.argv[3])-1
    if index >= len(keys):
        sys.exit("ERROR: key index out of range")
    result["NVIDIA_NIM_API_KEY"] = keys[index].strip()
    print(json.dumps(result))
except (ValueError, OSError):
    sys.exit("ERROR: Cannot read FCC config or NVIDIA_NIM_API_KEY; expected a key or a non-empty JSON array of keys.")
PYCONFIG
)" || exit 1

get_env() {
    jq -r --arg key "$1" '.[$key] // ""' <<<"$config"
}
NVIDIA_NIM_API_KEY="$(get_env NVIDIA_NIM_API_KEY)"
# curl reads the header from stdin. Keep credentials out of child environments.
export -n NVIDIA_NIM_API_KEY FCC_TOKEN
if ((fcc)) && [[ "$FCC_TOKEN" == *$'\r'* || "$FCC_TOKEN" == *$'\n'* ]]; then
    echo "ERROR: Invalid FCC_TOKEN" >&2
    exit 1
fi
export -n config

if [[ "$inspection" == --list-models ]]; then
    if ((!direct)); then
        echo "Catalog requires direct access" >&2
        exit 1
    fi
    catalog_url="${NVIDIA_MODELS_URL:-${NVIDIA_URL%/chat/completions}/models}"
    catalog=$(curl -q -fsS --connect-timeout "$DIRECT_CONNECT_TIMEOUT" --max-time "$DIRECT_MAX_TIME" \
        -H @- "$catalog_url" <<<"Authorization: Bearer $NVIDIA_NIM_API_KEY") || exit 1
    mappings=$(jq -c 'del(.NVIDIA_NIM_API_KEY)' <<<"$config") || exit 1
    selected=$(printf '%s\n' "${tiers[@]}" | jq -Rn '[inputs]')
    result=$(jq -ce --argjson models "$mappings" --argjson selected "$selected" '
        if (.data | type) != "array" then error("Invalid catalog") else . end |
        [.data[] | .id | strings] | unique as $ids |
        {available:$ids, configured:[$selected[] as $tier |
          ($models["MODEL_"+$tier] | sub("^nvidia_nim/";"")) as $id |
          {tier:$tier, model:$id, listed:($ids | index($id) != null)}]}' <<<"$catalog") || exit 1
    if ((json)); then
        printf '%s\n' "$result" >&3
    else
        jq -r '.available[], (.configured[] | [.tier, .model, (if .listed then "LISTED" else "NOT LISTED" end)] | @tsv)' <<<"$result"
    fi
    jq -e 'all(.configured[]; .listed)' <<<"$result" >/dev/null || exit 1
    exit 0
fi
if [[ -n "$inspection" ]]; then
    # Configuration is passed through a private descriptor, never command arguments.
    "$PYTHON_BIN" - "$inspection" "$direct" "$fcc" "$probe" "$json" "$require_route" "$FCC_LOG" "$FCC_URL" "${tiers[@]}" >&3 4<<<"$config" <<'PYINSPECT'
import json, os, re, socket, sys
from urllib.parse import urlsplit

mode, direct, fcc, probe, machine, require, log, url, *tiers = sys.argv[1:]
with os.fdopen(4) as source:
    config = json.load(source)
paths = [name for name, enabled in [("direct", direct), ("fcc", fcc)] if int(enabled)]
errors, warnings, models, seen = [], [], {}, {}
for tier in tiers:
    model = config["MODEL_" + tier]
    if not re.fullmatch(r"(?:nvidia_nim/)?[A-Za-z0-9._-]+(?:/[A-Za-z0-9._:-]+)+", model):
        errors.append("Missing or invalid MODEL_" + tier)
        continue
    models[tier] = model
    if model in seen:
        warnings.append(tier + " shares a model with " + seen[model])
    seen[model] = tier
if int(fcc):
    if not os.path.isfile(log) or not os.access(log, os.R_OK):
        (errors if int(require) else warnings).append("FCC_LOG is missing or unreadable")
    try:
        endpoint = urlsplit(url)
        if endpoint.scheme not in ("http", "https") or not endpoint.hostname:
            raise ValueError
        port = endpoint.port or (443 if endpoint.scheme == "https" else 80)
        if mode == "--doctor":
            with socket.create_connection((endpoint.hostname, port), timeout=3):
                pass
    except (ValueError, OSError):
        errors.append("Invalid or unreachable FCC endpoint")
report = dict(mode=mode[2:], paths=paths, models=models, probe=probe, errors=errors,
              warnings=warnings, initial_requests=len(models)*len(paths)*(3 if probe == "all" else 1),
              direct_key_checked=bool(int(direct)), ok=not errors)
if int(machine):
    print(json.dumps(report))
else:
    print("Configuration and dependencies:", "OK" if not errors else "FAILED")
    if int(direct):
        print("NVIDIA key configured (not authenticated)")
    if int(fcc) and mode == "--doctor" and not errors:
        print("FCC TCP endpoint reachable")
    for tier, model in models.items():
        print(tier, model, " / ".join(paths), probe)
    print("Planned requests before retries:", report["initial_requests"])
    for message in warnings:
        print("Warning:", message)
    for message in errors:
        print("Error:", message)
sys.exit(int(bool(errors)))
PYINSPECT
    exit $?
fi

tmp_dir="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp_dir"' EXIT

print_line() {
    printf '%*s\n' 110 '' | tr ' ' '-'
}

normalize_text() {
    printf '%s' "$1" |
        tr -d '\r' |
        sed \
            -e 's/^[[:space:]]*//' \
            -e 's/[[:space:]]*$//'
}

print_json_error_compact() {
    printf '(provider response withheld)'
}

print_fcc_error() {
    print_json_error_compact
}

# Direct NVIDIA transient HTTP responses.
is_transient_nvidia_http() {
    case "$1" in
        500 | 502 | 503 | 504)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# FCC may map upstream temporary failures to HTTP 529.
is_transient_fcc_http() {
    case "$1" in
        500 | 502 | 503 | 504 | 529)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# curl exit codes that normally indicate a temporary transport/network problem.
#
# 6  = could not resolve host
# 7  = failed to connect
# 18 = partial file
# 28 = operation timeout
# 35 = TLS connect error
# 52 = empty reply
# 55 = send failure
# 56 = receive failure
curl_is_temporary() {
    case "$1" in
        6 | 7 | 18 | 28 | 35 | 52 | 55 | 56)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# FCC sometimes wraps the real upstream status in HTTP 529 or another
# compatibility-layer response. Inspect the message too.
fcc_body_is_temporary() {
    local body="$1"

    [[ -s "$body" ]] || return 1

    if grep -Eqi \
        'service[_ ]unavailable|temporarily overloaded|provider is currently overloaded|please retry|upstream.*503|code["'\'': ]+503' \
        "$body"; then
        return 0
    fi

    return 1
}

# -----------------------------------------------------------------------------
# Result codes
#
# 0 = PASS
# 1 = UNAVAILABLE / 404
# 2 = RATE LIMIT / 429
# 3 = ERROR
# 4 = SEMANTIC INCONCLUSIVE
# 5 = EOL / 410
# 6 = TEMPORARY UPSTREAM / TRANSPORT FAILURE
# 7 = AUTH / HTTP 401 or 403
# -----------------------------------------------------------------------------

RC_PASS=0
RC_UNAVAILABLE=1
RC_RATE_LIMIT=2
RC_ERROR=3
RC_INCONCLUSIVE=4
RC_EOL=5
RC_TEMPORARY=6
RC_AUTH=7

# -----------------------------------------------------------------------------
# Counters
# -----------------------------------------------------------------------------

direct_ok=0
direct_inconclusive=0
direct_eol=0
direct_unavailable=0
direct_rate_limit=0
direct_temporary=0
direct_error=0
direct_auth=0

alias_ok=0
alias_inconclusive=0
alias_eol=0
alias_unavailable=0
alias_rate_limit=0
alias_temporary=0
alias_error=0
alias_auth=0

# Print metadata even when HTTP 200 contains no usable final text.
print_response_diagnostics() {
    jq -r '
        "  Stop reason   : \((.stop_reason // .choices[0].finish_reason) as $s | if (["stop","length","end_turn","max_tokens","stop_sequence","tool_use","tool_calls","refusal","content_filter"] | index($s)) then $s else "?" end)",
        "  Usage         : \((.usage // {}) | with_entries(select(.key | test("^(input|output|prompt|completion|total)_tokens$"))) | map_values(select(type == "number")) | tojson)",
        "  Content types : \([.content[]? | objects | .type | select(.=="text" or .=="tool_use" or .=="thinking")] | join(", "))"
    ' "$1" 2>/dev/null
}

verify_fcc_route() {
    local headers="$1" expected="$2" request_id actual
    request_id="$(awk 'tolower($1) == "request-id:" || tolower($1) == "x-request-id:" {gsub("\r", "", $2); id=$2} END {print id}' "$headers")"
    if [[ -n "$request_id" ]]; then echo "  Request ID    : supplied"; fi
    actual="$(
        "$PYTHON_BIN" - "$FCC_LOG" "$request_id" <<'PYROUTE'
import json
import sys
import time
from pathlib import Path
path, request_id = Path(sys.argv[1]), sys.argv[2]
if not request_id or not path.is_file():
    print("!missing_request_id" if not request_id else "!missing_log")
    sys.exit(0)
# Only request-correlated, completed inference events are evidence. Response
# .model may simply echo the alias. Poll briefly for asynchronous log writes.
for attempt in range(5):
    try:
        with path.open("rb") as stream:
            stream.seek(0, 2)
            stream.seek(max(0, stream.tell() - 1048576))
            lines = stream.read().splitlines()
        for line in reversed(lines):
            try:
                record = json.loads(line).get("record", {})
                extra = record.get("extra", {})
                if extra.get("request_id") == request_id and extra.get("event") == "request.completed":
                    provider, model = extra.get("provider_id"), extra.get("model")
                    if provider and model:
                        print(f"{provider}/{model}")
                        sys.exit(0)
            except (ValueError, AttributeError):
                continue
    except OSError:
        print("!unreadable_log")
        sys.exit(0)
    if attempt < 4:
        time.sleep(0.1)
PYROUTE
    )"
    route_reason=""
    if [[ "$actual" == '!'* ]]; then
        route_reason="${actual#!}"
        actual=""
    fi
    actual_route="$actual"
    if [[ -z "$actual" ]]; then
        route=UNVERIFIED
        route_reason="${route_reason:-event_not_found}"
        echo "  Route         : UNVERIFIED ($route_reason)"
        if ((require_route)); then return 1; fi
    elif [[ "$actual" == "$expected" ]]; then
        route=VERIFIED
        printf "  Actual route  : %s — VERIFIED\n" "$actual"
    else
        route=MISMATCH
        printf "  Actual route  : %s — MISMATCH (expected %s)\n" "$actual" "$expected"
        return 1
    fi
}

# -----------------------------------------------------------------------------
# Direct NVIDIA test
# -----------------------------------------------------------------------------

prepare_probe() {
    case "$probe" in
        stream) jq -c '.stream=true' ;;
        structured | system | conversation | unicode | long-context)
            jq -c --arg path "$1" --arg marker "$2" --arg kind "$probe" '
              if $kind=="structured" then
                .messages[0].content=("Reply with exactly this JSON object: "+({marker:$marker}|tojson)) |
                if $path=="direct" then .response_format={type:"json_object"} else . end
              elif $kind=="system" then
                .messages[0].content="Return the assigned verification marker." |
                if $path=="direct" then .messages=[{role:"system",content:("Reply exactly: "+$marker)}]+.messages
                else .system=("Reply exactly: "+$marker) end
              elif $kind=="conversation" then
                .messages=[{role:"user",content:("Remember "+$marker)},{role:"assistant",content:"OK"},
                  {role:"user",content:"Return only the marker I asked you to remember."}]
              elif $kind=="long-context" then
                .messages[0].content=("Remember marker "+$marker+"\\n"+(" example"*8192)+"\\nReturn the marker only.")
              else .messages[0].content=("Reply exactly: Проверка_"+$marker) end'
            ;;
        tools | parallel-tools)
            jq -c --arg kind "$probe" --arg path "$1" --arg marker "$2" '
                .messages[0].content = ("Call echo_marker with marker " + $marker) |
                {type:"object", properties:{marker:{type:"string"}}, required:["marker"]} as $schema |
                if $path == "direct" then
                    .tools=[{type:"function",function:{name:"echo_marker",parameters:$schema}}] |
                    .tool_choice={type:"function",function:{name:"echo_marker"}}
                else
                    .tools=[{name:"echo_marker",input_schema:$schema}] |
                    .tool_choice={type:"tool",name:"echo_marker"}
                end |
                if $kind=="parallel-tools" then
                  .messages[0].content=("In one response call echo_marker twice with markers "+$marker+"A and "+$marker+"B") |
                  if $path=="direct" then .parallel_tool_calls=true else . end
                else . end'
            ;;
    esac
}

# Translate completed SSE text deltas into the same final-text check as JSON.
read_stream() {
    "$PYTHON_BIN" - "$1" "$2" <<'PYSSE'
import json
from pathlib import Path
import sys

path = Path(sys.argv[1])
direct = sys.argv[2] == "direct"
parts = []
complete = False
try:
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.startswith("data:"):
            continue
        data = line[5:].strip()
        if direct and data == "[DONE]":
            complete = True
            break
        event = json.loads(data)
        if event.get("error") or event.get("type") == "error":
            raise ValueError
        if direct:
            for choice in event.get("choices", []):
                if choice.get("index", 0) == 0:
                    parts.append(choice.get("delta", {}).get("content") or "")
        elif event.get("type") == "message_stop":
            complete = True
            break
        elif event.get("type") == "content_block_delta":
            delta = event["delta"]
            if delta.get("type") == "text_delta":
                parts.append(delta["text"])
    if not complete:
        raise ValueError
    message = {"content": "".join(parts)}
    result = {"choices": [{"message": message}]} if direct else message
    path.write_text(json.dumps(result))
except (ValueError, KeyError, TypeError, AttributeError, OSError):
    sys.exit("ERROR: invalid or incomplete event stream")
PYSSE
}

check_tool() {
    if [[ "$probe" == parallel-tools ]]; then
        if jq -e --arg marker "$2" --arg path "$3" '
          (if $path=="direct" then [.choices[0].message.tool_calls[].function | {name,input:(.arguments|fromjson)}]
           else [.content[]|select(.type=="tool_use")|{name,input}] end) |
          sort_by(.input.marker)==[("A","B") as $suffix | {name:"echo_marker",input:{marker:($marker+$suffix)}}]' "$1" >/dev/null 2>&1; then
            return "$RC_PASS"
        fi
        return "$RC_INCONCLUSIVE"
    fi
    if jq -e --arg marker "$2" --arg path "$3" '
        if $path == "direct" then
            .choices[0].message.tool_calls |
            length == 1 and .[0].type == "function" and
            .[0].function.name == "echo_marker" and
            (.[0].function.arguments | fromjson) == {marker:$marker}
        else
            [.content[] | select(.type == "tool_use")] |
            length == 1 and .[0].name == "echo_marker" and .[0].input == {marker:$marker}
        end' "$1" >/dev/null 2>&1; then
        echo "  Tool call     : PASS"
        return "$RC_PASS"
    fi
    echo "  Tool call     : INCONCLUSIVE"
    return "$RC_INCONCLUSIVE"
}

# Keep curl's write-out separate from the SSE body. Observe only nonempty
# text deltas, not the time to headers, role events or thinking blocks.
transfer() {
    if [[ "$probe" != stream ]]; then
        curl -q -sS -o "$body" -w "%{http_code} %{time_total}" "$@"
        return $?
    fi
    "$PYTHON_BIN" - "$body" "$@" 4<&0 <<'PYTIME'
import json, subprocess, sys, time
from pathlib import Path
body = Path(sys.argv[1])
start = time.monotonic()
first = None
cmd = ["curl", "-q", "-sS", "-N", "-w", "\n%{http_code} %{time_total}", *sys.argv[2:]]
with subprocess.Popen(cmd, stdin=4, stdout=subprocess.PIPE) as proc, body.open("wb") as dest:
    for line in proc.stdout:
        if line.startswith(b"data:") and first is None:
            try:
                event = json.loads(line[5:])
                delta = event.get("delta", {})
                if (delta.get("type") == "text_delta" and delta.get("text")) or any(
                    c.get("index", 0) == 0 and c.get("delta", {}).get("content")
                    for c in event.get("choices", [])
                ):
                    first = round(1000 * (time.monotonic() - start))
            except (ValueError, TypeError, AttributeError):
                pass  # read_stream validates the full response later
        if line.endswith(b"\n"):
            dest.write(line)
        else:
            print(line.decode("ascii", "replace"))
if first is not None:
    Path(str(body) + ".ttft").write_text(str(first))
sys.exit(proc.returncode)
PYTIME
}

retry_wait() {
    local pause="$RETRY_DELAY"
    if [[ -s "$headers" ]]; then
        pause="$(
            "$PYTHON_BIN" - "$headers" "$pause" <<'PYWAIT'
import email.utils, sys, time
delay = float(sys.argv[2])
with open(sys.argv[1], encoding="latin1") as lines:
    for line in lines:
        if line.lower().startswith("retry-after:"):
            val = line.split(":", 1)[1].strip()
            try:
                secs = int(val) if val.isdigit() else email.utils.parsedate_to_datetime(val).timestamp() - time.time()
                delay = max(delay, min(60, secs))
            except (TypeError, ValueError, OverflowError, OSError):
                pass
print(delay)
PYWAIT
        )"
    fi
    sleep "$pause"
}

begin_probe() {
    started=$(jq -n 'now * 1000 | floor')
    attempts=0
    latency=""
    http_code=""
    ttft=null
    route_reason=""
}

test_nvidia() {
    local tier="$1"
    local fcc_model="$2"

    local real_model="${fcc_model#nvidia_nim/}"
    local headers="$tmp_dir/nvidia-$tier.headers"
    local body="$tmp_dir/nvidia-${tier}.json"
    local expected="${tier}_DIRECT_OK"

    local payload
    http_code=""
    local curl_exit=0
    local attempt

    payload="$(
        jq -nc \
            --arg model "$real_model" \
            --arg prompt "Reply exactly: ${expected}" \
            --argjson max_tokens "$DIRECT_MAX_TOKENS" \
            '{
                model: $model,
                messages: [
                    {
                        role: "user",
                        content: $prompt
                    }
                ],
                max_tokens: $max_tokens,
                temperature: 0,
                stream: false,
                chat_template_kwargs: {
                    enable_thinking: false
                }
            }'
    )"

    if [[ "$probe" != text ]]; then
        payload="$(prepare_probe direct "$expected" <<<"$payload")" || return "$RC_ERROR"
    fi

    for ((attempt = 1; attempt <= RETRY_ATTEMPTS; attempt++)); do
        : >"$body"

        attempts=$((attempts + 1))
        : >"$body.ttft"
        : >"$headers"
        http_code="$(
            transfer \
                --connect-timeout "$DIRECT_CONNECT_TIMEOUT" \
                --max-time "$DIRECT_MAX_TIME" \
                -D "$headers" \
                "$NVIDIA_URL" \
                -H @- \
                -H "Content-Type: application/json" \
                -d "$payload" <<<"Authorization: Bearer $NVIDIA_NIM_API_KEY"
        )"

        curl_exit=$?
        ttft=null
        if [[ -s "$body.ttft" ]]; then ttft=$(cat "$body.ttft"); fi
        latency="${http_code#* }"
        http_code="${http_code%% *}"
        printf '  HTTP time     : %s s\n' "$latency"

        if [[ "$curl_exit" -ne 0 ]]; then
            if curl_is_temporary "$curl_exit"; then
                if [[ "$attempt" -lt "$RETRY_ATTEMPTS" ]]; then
                    printf "  DIRECT NVIDIA : 🟠 CURL ERROR %s — retry %d/%d\n" \
                        "$curl_exit" \
                        "$attempt" \
                        "$RETRY_ATTEMPTS"

                    retry_wait
                    continue
                fi

                printf "  DIRECT NVIDIA : 🟠 CURL ERROR %s after %d attempt(s)\n" \
                    "$curl_exit" \
                    "$attempt"
                printf "  Transport     : 🟠 TEMPORARY TRANSPORT FAILURE\n"
                printf "  NVIDIA model  : %s\n" "$real_model"

                return "$RC_TEMPORARY"
            fi

            printf "  DIRECT NVIDIA : 🔴 CURL ERROR %s\n" "$curl_exit"
            printf "  Transport     : ❌ FAILED\n"
            printf "  NVIDIA model  : %s\n" "$real_model"

            return "$RC_ERROR"
        fi

        # NIM can report function degradation as a bad request. Do not
        # retry a 400 or expose the provider's function identifier.
        if [[ "$http_code" == 400 ]] && jq -es '
            length == 1 and (.[0].detail | strings |
                test("degraded function cannot be invoked[. ]*$"; "i"))
        ' "$body" >/dev/null 2>&1; then
            echo "  DIRECT NVIDIA : HTTP 400 TEMPORARY (degraded function)"
            return "$RC_TEMPORARY"
        fi

        if is_transient_nvidia_http "$http_code" &&
            [[ "$attempt" -lt "$RETRY_ATTEMPTS" ]]; then

            printf "  DIRECT NVIDIA : 🟠 HTTP %s — retry %d/%d\n" \
                "$http_code" \
                "$attempt" \
                "$RETRY_ATTEMPTS"

            retry_wait
            continue
        fi

        break
    done

    case "$http_code" in
        200)
            if [[ "$probe" == stream ]]; then
                read_stream "$body" direct || return "$RC_ERROR"
            fi
            if ! jq -e 'type == "object" and .error == null and
                (.choices | type == "array" and length > 0)' "$body" >/dev/null 2>&1; then
                echo "  DIRECT NVIDIA : HTTP 200 INVALID RESPONSE (expected chat completion JSON)"
                return "$RC_ERROR"
            fi
            local response_text
            local normalized

            response_text="$(
                jq -r '
                    .choices[0].message.content
                    // .choices[0].text
                    // "?"
                ' "$body" 2>/dev/null
            )"

            normalized="$(normalize_text "$response_text")"

            printf "  DIRECT NVIDIA : ✅ HTTP 200\n"
            printf "  Transport     : ✅ HEALTHY\n"
            printf "  NVIDIA model  : %s\n" "$real_model"
            printf "  Expected      : %s\n" "$expected"
            print_response_diagnostics "$body"

            if [[ "$probe" == tools || "$probe" == parallel-tools ]]; then
                check_tool "$body" "$expected" direct
                return $?
            fi
            if [[ "$probe" == structured ]]; then
                jq -se --arg marker "$expected" '. == [{marker:$marker}]' <<<"$response_text" >/dev/null 2>&1 && return "$RC_PASS"
                return "$RC_INCONCLUSIVE"
            fi
            if [[ "$probe" == unicode ]]; then expected="Проверка_$expected"; fi
            if [[ "$normalized" == "$expected" ]]; then
                printf "  Semantic      : ✅ PASS\n"
                return "$RC_PASS"
            fi

            printf "  Semantic      : 🟡 INCONCLUSIVE\n"
            printf "                  HTTP transport is healthy, but the exact semantic\n"
            printf "                  probe was not returned as requested.\n"

            return "$RC_INCONCLUSIVE"
            ;;

        401 | 403)
            printf "  DIRECT NVIDIA : HTTP %s AUTH ERROR\n" "$http_code"
            echo "  Authentication: NVIDIA rejected the selected credential; this is not model EOL."
            printf "  Error         : "
            print_json_error_compact "$body"
            echo
            return "$RC_AUTH"
            ;;

        404)
            printf "  DIRECT NVIDIA : ❌ HTTP 404 UNAVAILABLE\n"
            printf "  Transport     : ❌ FAILED\n"
            printf "  NVIDIA model  : %s\n" "$real_model"
            printf "  Error         : "
            print_json_error_compact "$body"
            echo

            return "$RC_UNAVAILABLE"
            ;;

        410)
            printf "  DIRECT NVIDIA : ☠️  HTTP 410 EOL\n"
            printf "  Transport     : ❌ FAILED\n"
            printf "  NVIDIA model  : %s\n" "$real_model"
            printf "  Error         : "
            print_json_error_compact "$body"
            echo

            return "$RC_EOL"
            ;;

        429)
            printf "  DIRECT NVIDIA : 🟡 HTTP 429 RATE LIMITED\n"
            printf "  Transport     : 🟡 TEMPORARILY LIMITED\n"
            printf "  NVIDIA model  : %s\n" "$real_model"
            printf "  Error         : "
            print_json_error_compact "$body"
            echo

            return "$RC_RATE_LIMIT"
            ;;

        500 | 502 | 503 | 504)
            printf "  DIRECT NVIDIA : 🟠 HTTP %s after %d attempt(s)\n" \
                "$http_code" \
                "$attempt"
            printf "  Transport     : 🟠 TEMPORARY UPSTREAM FAILURE\n"
            printf "  NVIDIA model  : %s\n" "$real_model"
            printf "  Error         : "
            print_json_error_compact "$body"
            echo

            return "$RC_TEMPORARY"
            ;;

        *)
            printf "  DIRECT NVIDIA : 🔴 HTTP %s ERROR\n" "$http_code"
            printf "  Transport     : ❌ FAILED\n"
            printf "  NVIDIA model  : %s\n" "$real_model"
            printf "  Error         : "
            print_json_error_compact "$body"
            echo

            return "$RC_ERROR"
            ;;
    esac
}

# -----------------------------------------------------------------------------
# FCC alias test
# -----------------------------------------------------------------------------

test_fcc_alias() {
    local result
    fcc_semantic_retry=0
    probe_fcc_alias "$1" "$2" "$3" "$FCC_MAX_TOKENS"
    result=$?
    if [[ "$result" -eq "$RC_INCONCLUSIVE" && "$fcc_semantic_retry" -eq 1 &&
        "$FCC_RETRY_MAX_TOKENS" -gt "$FCC_MAX_TOKENS" ]]; then
        printf "  FCC ALIAS     : retry empty/truncated answer with max_tokens=%s\n" "$FCC_RETRY_MAX_TOKENS"
        probe_fcc_alias "$1" "$2" "$3" "$FCC_RETRY_MAX_TOKENS"
        return $?
    fi
    return "$result"
}

probe_fcc_alias() {
    local tier="$1"
    local alias="$2"
    local expected_model="$3"
    local max_tokens="$4"
    route=""
    actual_route=""
    local headers="$tmp_dir/fcc-${tier}.headers"

    local body="$tmp_dir/fcc-${tier}.json"
    local expected="${tier}_ALIAS_OK"

    local payload
    http_code=""
    local curl_exit=0
    local attempt

    payload="$(
        jq -nc \
            --arg model "$alias" \
            --arg prompt "Reply exactly: ${expected}" \
            --argjson max_tokens "$max_tokens" \
            '{
                model: $model,
                max_tokens: $max_tokens,
                messages: [
                    {
                        role: "user",
                        content: $prompt
                    }
                ]
            }'
    )"

    if [[ "$probe" != text ]]; then
        payload="$(prepare_probe fcc "$expected" <<<"$payload")" || return "$RC_ERROR"
    fi

    for ((attempt = 1; attempt <= RETRY_ATTEMPTS; attempt++)); do
        : >"$body"
        attempts=$((attempts + 1))
        : >"$body.ttft"
        : >"$headers"
        http_code="$(
            transfer \
                --connect-timeout "$FCC_CONNECT_TIMEOUT" \
                --max-time "$FCC_MAX_TIME" \
                -D "$headers" \
                "$FCC_URL/v1/messages" \
                -H @- \
                -H "Content-Type: application/json" \
                -H "anthropic-version: 2023-06-01" \
                -d "$payload" <<<"Authorization: Bearer $FCC_TOKEN"
        )"

        curl_exit=$?
        ttft=null
        if [[ -s "$body.ttft" ]]; then ttft=$(cat "$body.ttft"); fi
        latency="${http_code#* }"
        http_code="${http_code%% *}"
        printf '  HTTP time     : %s s\n' "$latency"

        if [[ "$curl_exit" -ne 0 ]]; then
            if curl_is_temporary "$curl_exit"; then
                if [[ "$attempt" -lt "$RETRY_ATTEMPTS" ]]; then
                    printf "  FCC ALIAS     : 🟠 CURL ERROR %s — retry %d/%d\n" \
                        "$curl_exit" \
                        "$attempt" \
                        "$RETRY_ATTEMPTS"

                    retry_wait
                    continue
                fi

                printf "  FCC ALIAS     : 🟠 CURL ERROR %s after %d attempt(s)\n" \
                    "$curl_exit" \
                    "$attempt"
                printf "  Transport     : 🟠 TEMPORARY TRANSPORT FAILURE\n"
                printf "  Alias         : %s\n" "$alias"
                printf "  Expected route: %s\n" "$expected_model"

                return "$RC_TEMPORARY"
            fi

            printf "  FCC ALIAS     : 🔴 CURL ERROR %s\n" "$curl_exit"
            printf "  Transport     : ❌ FAILED\n"
            printf "  Alias         : %s\n" "$alias"
            printf "  Expected route: %s\n" "$expected_model"

            return "$RC_ERROR"
        fi

        if is_transient_fcc_http "$http_code" &&
            [[ "$attempt" -lt "$RETRY_ATTEMPTS" ]]; then

            printf "  FCC ALIAS     : 🟠 HTTP %s — retry %d/%d\n" \
                "$http_code" \
                "$attempt" \
                "$RETRY_ATTEMPTS"

            retry_wait
            continue
        fi

        break
    done

    case "$http_code" in
        200)
            if [[ "$probe" == stream ]]; then
                read_stream "$body" fcc || return "$RC_ERROR"
            fi
            if ! jq -e 'type == "object" and .error == null and
                ((.content | type) == "array" or (.content | type) == "string" or
                 (.choices | type) == "array")' "$body" >/dev/null 2>&1; then
                echo "  FCC ALIAS     : HTTP 200 INVALID RESPONSE (expected message JSON)"
                return "$RC_ERROR"
            fi
            local response_text
            local normalized

            response_text="$(
                jq -r '
                    if (.content | type) == "array" then
                        [
                            .content[]
                            | select(.type == "text")
                            | .text
                        ] | join("")
                    elif (.content | type) == "string" then
                        .content
                    elif .choices[0].message.content? then
                        .choices[0].message.content
                    elif .choices[0].text? then
                        .choices[0].text
                    else
                        ""
                    end
                ' "$body" 2>/dev/null
            )"

            normalized="$(normalize_text "$response_text")"

            printf "  FCC ALIAS     : ✅ HTTP 200\n"
            printf "  Transport     : ✅ HEALTHY\n"
            printf "  Alias         : %s\n" "$alias"
            printf "  Expected route: %s\n" "$expected_model"
            printf "  Expected      : %s\n" "$expected"
            print_response_diagnostics "$body"

            if ! verify_fcc_route "$headers" "$expected_model"; then
                return "$RC_ERROR"
            fi
            if [[ "$probe" == tools || "$probe" == parallel-tools ]]; then
                check_tool "$body" "$expected" fcc
                return $?
            fi
            if [[ "$probe" == structured ]]; then
                jq -se --arg marker "$expected" '. == [{marker:$marker}]' <<<"$response_text" >/dev/null 2>&1 && return "$RC_PASS"
                return "$RC_INCONCLUSIVE"
            fi
            if [[ "$probe" == unicode ]]; then expected="Проверка_$expected"; fi
            if [[ "$normalized" == "$expected" ]]; then
                printf "  Semantic      : ✅ PASS\n"
                return "$RC_PASS"
            fi

            local stop_reason
            stop_reason="$(jq -r '.stop_reason // .choices[0].finish_reason // ""' "$body")"
            if [[ -z "$normalized" || "$stop_reason" == max_tokens || "$stop_reason" == length ]]; then
                fcc_semantic_retry=1
            fi
            printf "  Semantic      : 🟡 INCONCLUSIVE\n"
            echo "                  HTTP succeeded, but final text did not match the validation token."

            return "$RC_INCONCLUSIVE"
            ;;

        401 | 403)
            printf "  FCC ALIAS     : HTTP %s AUTH ERROR\n" "$http_code"
            echo "  Authentication: FCC/proxy or upstream credential was rejected; check the error below."
            printf "  Error         : "
            print_fcc_error "$body"
            echo
            return "$RC_AUTH"
            ;;

        404)
            printf "  FCC ALIAS     : ❌ HTTP 404 UNAVAILABLE\n"
            printf "  Transport     : ❌ FAILED\n"
            printf "  Alias         : %s\n" "$alias"
            printf "  Expected route: %s\n" "$expected_model"
            printf "  Error         : "
            print_fcc_error "$body"
            echo

            return "$RC_UNAVAILABLE"
            ;;

        410)
            printf "  FCC ALIAS     : ☠️  HTTP 410 EOL\n"
            printf "  Transport     : ❌ FAILED\n"
            printf "  Alias         : %s\n" "$alias"
            printf "  Expected route: %s\n" "$expected_model"
            printf "  Error         : "
            print_fcc_error "$body"
            echo

            return "$RC_EOL"
            ;;

        429)
            printf "  FCC ALIAS     : 🟡 HTTP 429 RATE LIMITED\n"
            printf "  Transport     : 🟡 TEMPORARILY LIMITED\n"
            printf "  Alias         : %s\n" "$alias"
            printf "  Expected route: %s\n" "$expected_model"
            printf "  Error         : "
            print_fcc_error "$body"
            echo

            return "$RC_RATE_LIMIT"
            ;;

        500 | 502 | 503 | 504 | 529)
            printf "  FCC ALIAS     : 🟠 HTTP %s after %d attempt(s)\n" \
                "$http_code" \
                "$attempt"
            printf "  Transport     : 🟠 TEMPORARY UPSTREAM FAILURE\n"
            printf "  Alias         : %s\n" "$alias"
            printf "  Expected route: %s\n" "$expected_model"
            printf "  Error         : "
            print_fcc_error "$body"
            echo

            return "$RC_TEMPORARY"
            ;;

        *)
            # Some FCC/provider combinations may use a non-standard HTTP status
            # while the body still clearly describes an upstream 503/overload.
            if fcc_body_is_temporary "$body"; then
                printf "  FCC ALIAS     : 🟠 HTTP %s TEMPORARY\n" "$http_code"
                printf "  Transport     : 🟠 TEMPORARY UPSTREAM FAILURE\n"
                printf "  Alias         : %s\n" "$alias"
                printf "  Expected route: %s\n" "$expected_model"
                printf "  Error         : "
                print_fcc_error "$body"
                echo

                return "$RC_TEMPORARY"
            fi

            printf "  FCC ALIAS     : 🔴 HTTP %s ERROR\n" "$http_code"
            printf "  Transport     : ❌ FAILED\n"
            printf "  Alias         : %s\n" "$alias"
            printf "  Expected route: %s\n" "$expected_model"
            printf "  Error         : "
            print_fcc_error "$body"
            echo

            return "$RC_ERROR"
            ;;
    esac
}

# -----------------------------------------------------------------------------
# Counter helpers
# -----------------------------------------------------------------------------

count_direct_result() {
    local result="$1"

    case "$result" in
        "$RC_PASS")
            direct_ok=$((direct_ok + 1))
            ;;
        "$RC_AUTH")
            direct_auth=$((direct_auth + 1))
            ;;
        "$RC_INCONCLUSIVE")
            direct_inconclusive=$((direct_inconclusive + 1))
            ;;
        "$RC_EOL")
            direct_eol=$((direct_eol + 1))
            ;;
        "$RC_UNAVAILABLE")
            direct_unavailable=$((direct_unavailable + 1))
            ;;
        "$RC_RATE_LIMIT")
            direct_rate_limit=$((direct_rate_limit + 1))
            ;;
        "$RC_TEMPORARY")
            direct_temporary=$((direct_temporary + 1))
            ;;
        *)
            direct_error=$((direct_error + 1))
            ;;
    esac
}

count_alias_result() {
    local result="$1"

    case "$result" in
        "$RC_PASS")
            alias_ok=$((alias_ok + 1))
            ;;
        "$RC_AUTH")
            alias_auth=$((alias_auth + 1))
            ;;
        "$RC_INCONCLUSIVE")
            alias_inconclusive=$((alias_inconclusive + 1))
            ;;
        "$RC_EOL")
            alias_eol=$((alias_eol + 1))
            ;;
        "$RC_UNAVAILABLE")
            alias_unavailable=$((alias_unavailable + 1))
            ;;
        "$RC_RATE_LIMIT")
            alias_rate_limit=$((alias_rate_limit + 1))
            ;;
        "$RC_TEMPORARY")
            alias_temporary=$((alias_temporary + 1))
            ;;
        *)
            alias_error=$((alias_error + 1))
            ;;
    esac
}

# -----------------------------------------------------------------------------
# Header
# -----------------------------------------------------------------------------

statuses=(PASS 404 RATE-LIMIT ERROR INCONCLUSIVE EOL TEMPORARY AUTH)
record_probe() {
    local elapsed tokens=null source="$tmp_dir/fcc-${tier}.json"
    if [[ "$1" == direct ]]; then source="$tmp_dir/nvidia-${tier}.json"; fi
    if [[ "$2" == 0 && "$probe" != stream && -s "$source" ]]; then
        tokens=$(jq -s '.[0].usage | (.output_tokens // .completion_tokens) | if type == "number" and . >= 0 then . else null end' "$source" 2>/dev/null) || tokens=null
    fi
    elapsed=$(jq -n --argjson start "$started" '[0, ((now * 1000 | floor) - $start)] | max')
    printf '  Attempts      : %s · total %s ms · TTFT %s ms\n' "$attempts" "$elapsed" "$ttft"
    jq -nc --argjson tokens "$tokens" --arg kind "$probe" --argjson elapsed "$elapsed" --argjson attempts "$attempts" --argjson ttft "$ttft" \
        --arg http "$http_code" --arg reason "$route_reason" --arg tier "$tier" --arg model "$model" --arg path "$1" \
        --arg seconds "$latency" --argjson code "$2" --arg status "${statuses[$2]}" --arg route "$route" --arg actual "$actual_route" \
        '{output_tokens:$tokens,code:$code,probe:$kind,tier:$tier,model:$model,path:$path,status:$status,
          total_ms:$elapsed,attempts:$attempts,ttft_ms:$ttft,
          http_status:(try ($http | tonumber | if . == 0 then null else . end) catch null),
          route_reason:($reason | select(length>0) // null),
          latency_ms:(try ($seconds | tonumber * 1000 | round) catch null),
          route:($route | select(length>0) // null),actual_route:($actual | select(length>0) // null)}' \
        >>"$tmp_dir/$tier.results" || exit 1
}

run_start=$(jq -n "now * 1000 | floor")
if ((json)); then exec >/dev/null; fi
echo
echo "FCC / NVIDIA MODEL HEALTH CHECK"
echo "Date: $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "ENV : $FCC_ENV"
echo "Retries: $RETRY_ATTEMPTS attempt(s), ${RETRY_DELAY}s delay"
echo "Direct semantic probe: thinking disabled"
echo "FCC semantic retry: ${FCC_MAX_TOKENS} -> ${FCC_RETRY_MAX_TOKENS} tokens"
echo "Probe: $probe"
echo "Strict mode: $STRICT"
echo "FCC route evidence: $FCC_LOG"
echo

# -----------------------------------------------------------------------------
# Main loop
# -----------------------------------------------------------------------------

run_tier() {
    local selection="$probe" kind
    if [[ "$selection" == all ]]; then
        for kind in text stream tools; do
            run_single "$1" "$kind" || return 1
        done
    else
        run_single "$1" "$selection"
    fi
}

run_single() {
    local probe="$2"
    local attempts=0 started=0 ttft=null http_code="" route_reason=""
    begin_probe
    local tier="$1" route="" actual_route="" latency=""
    case "$tier" in
        FABLE)
            model="$(get_env MODEL_FABLE)"
            alias="claude-fable-5"
            ;;
        OPUS)
            model="$(get_env MODEL_OPUS)"
            alias="claude-opus-5"
            ;;
        SONNET)
            model="$(get_env MODEL_SONNET)"
            alias="claude-sonnet-4-20250514"
            ;;
        HAIKU)
            model="$(get_env MODEL_HAIKU)"
            alias="claude-haiku-4-20250514"
            ;;
    esac

    print_line

    echo "[$tier]"
    printf "  Config        : %s\n" "${model:-NOT CONFIGURED}"
    printf "  Alias         : %s\n" "$alias"

    if [[ -z "${model:-}" ]]; then
        echo "  🔴 MODEL_${tier} is not configured."

        if ((direct)); then record_probe direct "$RC_ERROR"; fi
        if ((fcc)); then record_probe fcc "$RC_ERROR"; fi
        return 0
    fi

    if ((direct)); then
        begin_probe
        test_nvidia "$tier" "$model"
        record_probe direct "$?"
        echo
    fi
    if ((fcc)); then
        begin_probe
        test_fcc_alias "$tier" "$alias" "$model"
        record_probe fcc "$?"
        echo
    fi
}

if ((parallel)); then
    pids=()
    for tier in "${tiers[@]}"; do
        run_tier "$tier" >"$tmp_dir/$tier.output" &
        pids+=("$!")
    done
    failed=0
    for pid in "${pids[@]}"; do
        wait "$pid" || failed=1
    done
    ((failed == 0)) || exit 1
else
    for tier in "${tiers[@]}"; do
        run_tier "$tier"
    done
fi

for tier in "${tiers[@]}"; do
    if ((parallel)); then cat "$tmp_dir/$tier.output"; fi
    cat "$tmp_dir/$tier.results" >>"$tmp_dir/all" || exit 1
    while read -r path result; do
        if [[ "$path" == direct ]]; then
            count_direct_result "$result"
        else
            count_alias_result "$result"
        fi
    done < <(jq -r '[.path,.code] | @tsv' "$tmp_dir/$tier.results")
done

finish() {
    if ((json)) || [[ -n "$history_file" ]]; then
        jq -cs --argjson start "$run_start" --arg probe "$probe" --arg version "$VERSION" --argjson exit_code "$1" \
            '{schema_version:"1.0",duration_ms:([0, ((now * 1000 | floor)-$start)]|max),version:$version, probe:$probe, timestamp:(now | todateiso8601), exit_code:$exit_code,
              results:map(del(.code))}' "$tmp_dir/all" >"$tmp_dir/report" || exit 1
        if ((json)); then cat "$tmp_dir/report" >&3 || exit 1; fi
        if [[ -n "$history_file" ]]; then
            "$PYTHON_BIN" - "$history_file" "$tmp_dir/report" <<'PYHISTORY' || exit 1
import fcntl
import os
from pathlib import Path
import stat
import sys

try:
    fd = os.open(sys.argv[1], os.O_WRONLY | os.O_APPEND | os.O_CREAT |
                 os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    with os.fdopen(fd, "wb") as out:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            sys.exit("ERROR: history requires a regular file")
        fcntl.flock(fd, fcntl.LOCK_EX)
        if not os.path.samestat(os.fstat(fd),os.lstat(sys.argv[1])):
            sys.exit("ERROR: history rotated, retry the write")
        out.write(Path(sys.argv[2]).read_bytes())
except OSError as exc:
    sys.exit(f"ERROR: cannot write history: {exc}")
PYHISTORY
        fi
    fi
    exit "$1"
}

# -----------------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------------

print_line

echo
echo "SUMMARY"
echo

printf "%-20s %5s %12s %5s %5s %10s %10s %6s %6s\n" \
    "" \
    "PASS" \
    "INCONCLUSIVE" \
    "EOL" \
    "404" \
    "RATE-LIMIT" \
    "TEMPORARY" \
    "ERROR" \
    "AUTH"

printf "%-20s %5d %12d %5d %5d %10d %10d %6d %6d\n" \
    "Direct NVIDIA" \
    "$direct_ok" \
    "$direct_inconclusive" \
    "$direct_eol" \
    "$direct_unavailable" \
    "$direct_rate_limit" \
    "$direct_temporary" \
    "$direct_error" \
    "$direct_auth"

printf "%-20s %5d %12d %5d %5d %10d %10d %6d %6d\n" \
    "FCC aliases" \
    "$alias_ok" \
    "$alias_inconclusive" \
    "$alias_eol" \
    "$alias_unavailable" \
    "$alias_rate_limit" \
    "$alias_temporary" \
    "$alias_error" \
    "$alias_auth"

echo
print_line

# -----------------------------------------------------------------------------
# Interpretation
# -----------------------------------------------------------------------------

hard_fail=0
temporary_problem=0
semantic_note=0

if [[ "$direct_auth" -gt 0 || "$alias_auth" -gt 0 ]]; then
    echo "AUTH errors: check the selected NVIDIA key and FCC proxy authentication."
    echo "These failures do not establish model availability or retirement."
    echo
    hard_fail=1
fi

if [[ "$direct_eol" -gt 0 ]]; then
    echo "☠️  Direct NVIDIA 410 / EOL:"
    echo "   One or more configured models have reached end-of-life."
    echo "   Replace them in:"
    echo "   $FCC_ENV"
    echo

    hard_fail=1
fi

if [[ "$alias_eol" -gt 0 ]]; then
    echo "☠️  FCC alias 410 / EOL:"
    echo "   FCC reached an upstream model that is no longer available."
    echo "   The corresponding MODEL_* configuration must be replaced."
    echo

    hard_fail=1
fi

if [[ "$direct_unavailable" -gt 0 ]]; then
    echo "❌ Direct NVIDIA 404:"
    echo "   One or more configured model IDs are unavailable through NVIDIA."
    echo "   Verify the model name and current provider availability."
    echo

    hard_fail=1
fi

if [[ "$alias_unavailable" -gt 0 ]]; then
    echo "❌ FCC alias 404:"
    echo "   An FCC alias, route, or corresponding upstream model is unavailable."
    echo

    hard_fail=1
fi

if [[ "$direct_error" -gt 0 ]]; then
    echo "🔴 Direct NVIDIA errors:"
    echo "   One or more direct API requests failed for reasons other than known"
    echo "   temporary provider or transport conditions."
    echo

    hard_fail=1
fi

if [[ "$alias_error" -gt 0 ]]; then
    echo "🔴 FCC errors:"
    echo "   One or more FCC API requests failed for reasons other than known"
    echo "   temporary provider or transport conditions."
    echo

    hard_fail=1
fi

if [[ "$direct_rate_limit" -gt 0 ]]; then
    echo "🟡 Direct NVIDIA rate limiting:"
    echo "   NVIDIA is reachable but returned HTTP 429."
    echo

    temporary_problem=1
fi

if [[ "$alias_rate_limit" -gt 0 ]]; then
    echo "🟡 FCC alias rate limiting:"
    echo "   FCC reached the provider, but the upstream provider returned HTTP 429."
    echo

    temporary_problem=1
fi

if [[ "$direct_temporary" -gt 0 ]]; then
    echo "🟠 Direct NVIDIA temporary failures:"
    echo "   Temporary NVIDIA service or transport failure. Try again later."
    echo

    temporary_problem=1
fi

if [[ "$alias_temporary" -gt 0 ]]; then
    echo "🟠 FCC temporary failures:"
    echo "   FCC returned a temporary server/upstream/transport failure."
    echo "   HTTP 529 is treated as temporary because FCC may use it to expose"
    echo "   an upstream NVIDIA 503/service_unavailable condition."
    echo
    echo "   Compare the direct NVIDIA result for the same model:"
    echo
    echo "      Direct fails + FCC fails -> probably NVIDIA/upstream."
    echo "      Direct works + FCC fails -> FCC/provider path is temporarily unstable."
    echo

    temporary_problem=1
fi

if [[ "$direct_inconclusive" -gt 0 ]]; then
    echo "🟡 Direct semantic checks inconclusive:"
    echo "   HTTP transport succeeded, but one or more models did not return"
    echo "   only the exact expected validation token."
    echo "   Thinking is disabled for this probe, so repeated failures are worth"
    echo "   investigating, but they are not considered transport failures."
    echo

    semantic_note=1
fi

if [[ "$alias_inconclusive" -gt 0 ]]; then
    echo "🟡 FCC semantic checks inconclusive:"
    echo "   FCC returned HTTP 200; final-text validation remains inconclusive."
    echo "   The model did not return only the expected validation token."
    echo "   Reasoning/thinking output may be exposed through the compatibility layer,"
    echo "   Strict mode treats this condition as a failed check."
    echo

    semantic_note=1
fi

# -----------------------------------------------------------------------------
# Final status
# -----------------------------------------------------------------------------

if [[ "$hard_fail" -eq 1 ]]; then
    echo "🔴 HARD FAILURES DETECTED"
    finish 1
fi

if [[ "$STRICT" -eq 1 && ("$temporary_problem" -eq 1 || "$semantic_note" -eq 1) ]]; then
    echo "STRICT CHECK FAILED: temporary failures or inconclusive semantic probes"
    finish 2
fi

if [[ "$temporary_problem" -eq 1 && "$semantic_note" -eq 1 ]]; then
    echo "🟠 ROUTES ARE CONFIGURED, BUT TEMPORARY PROVIDER/TRANSPORT ISSUES AND SEMANTIC NOTES WERE DETECTED"
    finish 0
fi

if [[ "$temporary_problem" -eq 1 ]]; then
    echo "🟠 ROUTES ARE CONFIGURED, BUT TEMPORARY PROVIDER/TRANSPORT ISSUES WERE DETECTED"
    finish 0
fi

if [[ "$semantic_note" -eq 1 ]]; then
    echo "🟡 TRANSPORT IS HEALTHY; SEMANTIC PROBES WERE INCONCLUSIVE"
    finish 0
fi

echo "✅ ALL HTTP AND SEMANTIC PROBES PASSED (see route verification above)"

finish 0
