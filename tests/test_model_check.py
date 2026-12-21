"""Exercise the real Bash/curl path against a local, deterministic HTTP server.

No real credentials or provider requests are used. Run with:
    python3 -m unittest discover -s tests -v
"""

import json
import os
from pathlib import Path
import subprocess
import sys
import signal
import time
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


SCRIPT = Path(__file__).resolve().parents[1] / "fcc-model-check.sh"
TIERS = ("FABLE", "OPUS", "SONNET", "HAIKU")
ALIASES = dict(zip(TIERS, (
    "claude-fable-5", "claude-opus-5", "claude-sonnet-4-20250514",
    "claude-haiku-4-20250514",
)))


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path != "/v1/models":
            return self.send_error(404)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'{"data":[{"id":"test/opus"}]}')

    def do_POST(self):
        state = self.server.state
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        direct = self.path == "/v1/chat/completions"
        state["requests"].append((direct, dict(self.headers), payload))
        request_id = f"req_test_{id(payload)}"
        mode = state["mode"]
        status = 200
        prompt = payload["messages"][0]["content"]
        text = prompt.removeprefix("Reply exactly: ")
        if mode == "auth":
            status = 401 if direct else 403
        elif mode == "eol":
            status = 410
        elif mode == "temporary":
            status = 503 if direct else 529
        elif mode == "rate_limit":
            status = 429

        blank = not direct and (
            mode == "blank_always" or (
                mode == "blank_once" and payload["max_tokens"] <= 256
            )
        )
        truncated = not direct and mode == "truncated" and payload["max_tokens"] <= 256
        if blank:
            text = " \n"
        if truncated:
            text = "HAIKU_ALIAS_"

        if direct:
            body = {
                "model": payload["model"],
                "choices": [{"message": {"content": text}, "finish_reason": "stop"}],
                "usage": {"completion_tokens": 8},
            }
        else:
            tier = next(tier for tier, alias in ALIASES.items() if alias == payload["model"])
            body = {
                "model": payload["model"],
                "content": [{"type": "thinking", "thinking": "private reasoning"},
                            {"type": "text", "text": text}],
                "stop_reason": "max_tokens" if blank or truncated else "end_turn",
                "usage": {"output_tokens": 256 if blank or truncated else 12},
            }
            if mode != "no_log":
                event = {"record": {"extra": {
                    "request_id": request_id, "event": "request.completed",
                    "provider_id": "nvidia_nim",
                    "model": "test/wrong-model" if mode == "mismatch" else f"test/{tier.lower()}",
                }}}
                with state["log"].open("a") as log:
                    # Unrelated and incomplete events must never override evidence.
                    log.write(json.dumps(event) + "\n")
                    event["record"]["extra"]["request_id"] = "req_unrelated"
                    event["record"]["extra"]["model"] = "test/irrelevant"
                    log.write(json.dumps(event) + "\n")

        if payload.get("tools"):
            marker = prompt.split()[-1] if mode != "wrong_tool" else "WRONG"
            args = {"marker": marker}
            if direct:
                body["choices"][0]["message"] = {"tool_calls": [{"type": "function",
                    "function": {"name": "echo_marker", "arguments": json.dumps(args)}}]}
            else:
                body["content"] = [{"type": "tool_use", "name": "echo_marker", "input": args}]
        if mode == "capable":
            tier = payload["model"].split("/")[-1].upper() if direct else tier
            marker = tier + ("_DIRECT_OK" if direct else "_ALIAS_OK")
            if payload.get("tools"):
                for suffix in ["A","B"]:
                    args = {"marker":marker+suffix}
                    if direct:
                        message = body["choices"][0]["message"]
                        if suffix == "A":
                            message["tool_calls"] = []
                        message["tool_calls"].append({"type":"function","function":{"name":"echo_marker","arguments":json.dumps(args)}})
                    else:
                        if suffix == "A":
                            body["content"] = []
                        body["content"].append({"type":"tool_use","name":"echo_marker","input":args})
            else:
                if "JSON object" in prompt:
                    marker = json.dumps({"marker":marker})
                if direct:
                    body["choices"][0]["message"]["content"] = marker
                else:
                    body["content"][-1]["text"] = marker
        if status != 200:
            body = {"error": {"message": "Provider refused the request"}}
        if mode in ("degraded","bad_request","unrelated_detail"):
            status = 400
            body = {"status":400,"detail":"Invalid parameter"}
            message = "Function ID private-id: Degraded function cannot be invoked."
            if mode == "degraded":
                body["detail"] = message
            elif mode == "unrelated_detail":
                body["input"] = message
        if mode == "invalid_json":
            encoded = b"<html>not a completion</html>"
        elif mode == "error_in_200":
            encoded = json.dumps({"error": {"message": "failed"}}).encode()
        else:
            encoded = json.dumps(body).encode()
        if payload.get("stream"):
            events = []
            for part in (text[:3], text[3:]):
                chunk = ({"choices": [{"delta": {"content": part}}]} if direct else
                         {"type": "content_block_delta", "delta": {"type": "text_delta", "text": part}})
                events.append(json.dumps(chunk))
            if mode != "cut_stream":
                events.append("[DONE]" if direct else json.dumps({"type": "message_stop"}))
            encoded = "".join(f"data: {event}\n\n" for event in events).encode()
        self.send_response(status)
        self.send_header("request-id", request_id)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)


class ModelCheckTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.env_file = self.root / ".env"
        self.log = self.root / "server.log"
        self.server.state = {"mode": "healthy", "requests": [], "log": self.log}
        self.write_config('"[\\"nvapi-first\\",\\"nvapi-second\\"]"')

    def write_config(self, key):
        self.env_file.write_text(
            f"export NVIDIA_NIM_API_KEY = {key}\n" + "\n".join(
                f"MODEL_{tier}='nvidia_nim/test/{tier.lower()}' # comment"
                for tier in TIERS
            ) + "\n"
        )

    def run_check(self, mode="healthy", strict=True, args=(), **overrides):
        self.server.state["mode"] = mode
        env = os.environ.copy()
        # Host configuration must not affect these tests.
        for key in list(env):
            if key.startswith(("FCC_", "DIRECT_", "RETRY_", "NVIDIA_")) or key == "STRICT":
                env.pop(key)
        base = f"http://127.0.0.1:{self.server.server_port}"
        env.update(
            FCC_ENV=str(self.env_file), FCC_LOG=str(self.log), FCC_URL=base,
            FCC_TOKEN="test-proxy-token", NVIDIA_URL=base + "/v1/chat/completions",
            PYTHON_BIN=sys.executable, RETRY_ATTEMPTS="2", RETRY_DELAY="0",
            DIRECT_MAX_TIME="5", FCC_MAX_TIME="5",
        )
        env.update(overrides)
        return subprocess.run(
            [os.environ.get("TEST_BASH", "bash"), str(SCRIPT), *args] + (["--strict"] if strict else []),
            env=env, text=True, capture_output=True, timeout=30,
        )

    def assert_status(self, result, expected):
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)

    def test_escaped_dotenv_array_selects_first_key_and_verifies_routes(self):
        result = self.run_check()
        self.assert_status(result, 0)
        self.assertEqual(result.stdout.count("— VERIFIED"), 4)
        self.assertEqual(result.stdout.count("Semantic      : ✅ PASS"), 8)
        for direct, headers, _ in self.server.state["requests"]:
            self.assertEqual(headers["Authorization"],
                             "Bearer nvapi-first" if direct else "Bearer test-proxy-token")
        self.assertNotIn("nvapi-first", result.stdout + result.stderr)
        self.assertNotIn("private reasoning", result.stdout)

    def test_plain_single_quoted_key_and_process_array_override(self):
        self.write_config("'nvapi-plain'")
        result = self.run_check(NVIDIA_NIM_API_KEY='["nvapi-override","nvapi-unused"]')
        self.assert_status(result, 0)
        headers = self.server.state["requests"][0][1]
        self.assertEqual(headers["Authorization"], "Bearer nvapi-override")
        self.server.state["requests"].clear()
        self.assert_status(self.run_check(), 0)
        self.assertEqual(self.server.state["requests"][0][1]["Authorization"], "Bearer nvapi-plain")

    def test_invalid_key_arrays_fail_before_requests_without_leaking_values(self):
        for key in ('[]', '["nvapi-secret",null]', '["nvapi-secret",""]', '[broken'):
            with self.subTest(key=key):
                self.write_config("'" + key + "'")
                result = self.run_check()
                self.assert_status(result, 1)
                self.assertEqual(self.server.state["requests"], [])
                self.assertNotIn("nvapi-secret", result.stdout + result.stderr)

    def test_dotenv_is_not_executed_as_shell(self):
        marker = self.root / "must-not-exist"
        with self.env_file.open("a") as env:
            env.write(f"UNRELATED=$(touch {marker})\n")
        self.assert_status(self.run_check(), 0)
        self.assertFalse(marker.exists())

    def test_auth_is_reported_separately_from_retirement(self):
        result = self.run_check("auth")
        self.assert_status(result, 1)
        self.assertEqual(result.stdout.count("AUTH ERROR"), 8)
        self.assertNotIn("HTTP 410", result.stdout)
        self.assertEqual(len(self.server.state["requests"]), 8)

    def test_eol_remains_a_hard_failure(self):
        result = self.run_check("eol", strict=False)
        self.assert_status(result, 1)
        self.assertEqual(result.stdout.count("HTTP 410 EOL"), 8)

    def test_nim_degradation_is_temporary_only_for_specific_detail(self):
        args = ("--direct-only","--tier","opus","--json","--explain","--lang","ru")
        for mode, strict, expected in [("degraded", True, 2), ("degraded", False, 0),
                                        ("bad_request", False, 1), ("unrelated_detail", True, 1)]:
            with self.subTest(mode=mode, strict=strict):
                result = self.run_check(mode, strict=strict, args=args)
                self.assert_status(result, expected)
                row = json.loads(result.stdout)["results"][0]
                self.assertEqual(row["http_status"], 400)
                self.assertEqual(row["attempts"], 1)
                self.assertNotIn("private-id", result.stdout + result.stderr)
                self.assertEqual(row["status"], "TEMPORARY" if mode == "degraded" else "ERROR")
                self.assertEqual(row["diagnosis"]["code"], "DEGRADED" if mode == "degraded" else "ERROR")

    def test_temporary_failures_retry_and_only_fail_strict_mode(self):
        self.assert_status(self.run_check("temporary"), 2)
        self.assertEqual(len(self.server.state["requests"]), 16)
        self.assert_status(self.run_check("temporary", strict=False), 0)

    def test_rate_limits_fail_strict_mode(self):
        self.assert_status(self.run_check("rate_limit"), 2)
        self.assert_status(self.run_check("rate_limit", strict=False), 0)

    def test_empty_or_truncated_text_retries_with_larger_budget(self):
        for mode in ("blank_once", "truncated"):
            with self.subTest(mode=mode):
                self.server.state["requests"].clear()
                result = self.run_check(mode, RETRY_ATTEMPTS="1")
                self.assert_status(result, 0)
                self.assertEqual(result.stdout.count("retry empty/truncated answer"), 4)
                budgets = [p["max_tokens"] for direct, _, p in self.server.state["requests"] if not direct]
                self.assertEqual(budgets, [256, 1024] * 4)
                self.assertIn("Stop reason   : max_tokens", result.stdout)
                self.assertIn('"output_tokens":256', result.stdout)

    def test_persistent_empty_text_is_not_a_strict_success(self):
        result = self.run_check("blank_always")
        self.assert_status(result, 2)
        self.assertEqual(result.stdout.count("retry empty/truncated answer"), 4)
        self.assert_status(self.run_check("blank_always", strict=False), 0)

    def test_http_200_with_invalid_json_or_error_is_hard_failure(self):
        for mode in ("invalid_json", "error_in_200"):
            with self.subTest(mode=mode):
                result = self.run_check(mode, strict=False)
                self.assert_status(result, 1)
                self.assertEqual(result.stdout.count("INVALID RESPONSE"), 8)

    def test_echoed_alias_does_not_hide_wrong_upstream_route(self):
        result = self.run_check("mismatch", strict=False)
        self.assert_status(result, 1)
        self.assertEqual(result.stdout.count("— MISMATCH"), 4)

    def test_missing_log_leaves_route_unverified(self):
        self.log.write_text("not JSON\n")
        result = self.run_check("no_log")
        self.assert_status(result, 0)
        self.assertEqual(result.stdout.count("UNVERIFIED"), 4)
        self.assertNotIn("— VERIFIED", result.stdout)

    def test_invalid_retry_budget_fails_before_requests(self):
        for name, value in (("RETRY_ATTEMPTS", "0"), ("FCC_MAX_TOKENS", "abc"), ("STRICT", "yes")):
            with self.subTest(name=name):
                result = self.run_check(strict=False, **{name: value})
                self.assert_status(result, 1)
                self.assertEqual(self.server.state["requests"], [])

    def test_header_injection_is_rejected(self):
        result = self.run_check(FCC_TOKEN="fake\nX-Extra: header")
        self.assert_status(result, 1)
        self.assertEqual(self.server.state["requests"], [])

    def test_profile(self):
        folder = self.root/".fcc/profiles/dev"
        folder.mkdir(parents=True)
        (folder/".env").write_text(self.env_file.read_text().replace("nvapi-first","nvapi-profile"))
        self.assert_status(self.run_check(args=("--profile","dev","--direct-only","--tier","opus"),
                           HOME=str(self.root), NVIDIA_NIM_API_KEY="unused"),0)
        self.assertEqual(self.server.state["requests"][0][1]["Authorization"],"Bearer nvapi-profile")
        self.assert_status(self.run_check(args=("--profile","../dev"),HOME=str(self.root)),1)

    def test_extra_probes(self):
        for kind in ["unicode","structured","conversation","system","parallel-tools","long-context"]:
            result = self.run_check(args=("--tier","opus","--capability",kind,"--json"))
            self.assert_status(result,0 if kind=="unicode" else 2)
            self.assertEqual(json.loads(result.stdout)["probe"],kind)
            if kind!="unicode":
                self.assert_status(self.run_check("capable",args=("--tier","opus","--capability",kind)),0)
        self.assertGreater(len(self.server.state["requests"][-1][2]["messages"][0]["content"]),50000)

    def test_threshold_monitor(self):
        result = self.run_check(args=("--max-latency","999999","--json","--tier","opus"))
        self.assert_status(result,0)
        self.assertEqual(json.loads(result.stdout)["threshold_failures"],[])
        self.assert_status(self.run_check(args=("--max-ttft","100")),1)
        bad = self.run_check("mismatch",args=("--max-latency","999999","--tier","opus"))
        self.assert_status(bad,1)
        self.assertIn("Check failed",bad.stderr)

    def test_history_management(self):
        history = self.root/"checks.jsonl"
        history.write_text(json.dumps(dict(timestamp="2020-01-01T00:00:00Z",results=[]))+"\n")
        flags = ("--history",str(history),"--history-prune","90d")
        before = history.read_bytes()
        self.assert_status(self.run_check(args=flags+("--dry-run",)),0)
        self.assertEqual(before,history.read_bytes())
        result = self.run_check(args=flags)
        self.assert_status(result,0)
        self.assertEqual(Path(json.loads(result.stdout)["backup"]).read_bytes(),before)
        self.assertEqual(history.read_bytes(),b"")

    def test_interactive_validation(self):
        self.assert_status(self.run_check(args=("--interactive","--watch","1")),1)
        self.assertFalse(self.server.state["requests"])

    def test_reject_conflicting_operations(self):
        for args in [("--history-rotate","--support-bundle"),("--interactive","--history-prune","1d"),
                     ("--check-keys","--explain"),("--runs","2","--max-latency","1")]:
            self.assert_status(self.run_check(args=args),1)
        self.assertFalse(self.server.state["requests"])

    def test_private_summary(self):
        path = str(self.root/"test-history")
        self.assert_status(self.run_check(args=("--history",path,"--tier","opus")),0)
        result = self.run_check(args=("--support-bundle","--history",path))
        self.assert_status(result,0)
        self.assertEqual(json.loads(result.stdout)["counts"]["samples"],2)
        for value in [path,"opus","test/","nvapi-"]:
            self.assertNotIn(value,result.stdout)

    def test_benchmark(self):
        flags = ("--benchmark","--tier","opus","--runs","2","--json")
        plan = self.run_check(args=flags+("--dry-run",))
        self.assert_status(plan,0)
        self.assertEqual(json.loads(plan.stdout)["initial_requests"],4)
        self.assertFalse(self.server.state["requests"])
        result = self.run_check(args=flags)
        self.assert_status(result,0)
        rows = json.loads(result.stdout)["benchmark"]
        self.assertEqual(rows[0]["samples"],2)
        self.assertIsNotNone(rows[1]["fcc_minus_direct_ms"])

    def test_select_keys(self):
        result = self.run_check(args=("--check-keys","--json"))
        self.assert_status(result,0)
        self.assertEqual(json.loads(result.stdout)["configured"],2)
        self.assertNotIn("nvapi-",result.stdout+result.stderr)
        self.assertEqual(self.server.state["requests"][1][1]["Authorization"],"Bearer nvapi-second")
        self.assert_status(self.run_check(args=("--key-index","3")),1)
        self.assertEqual(len(self.server.state["requests"]),2)

    def test_diagnostics(self):
        result = self.run_check("mismatch",args=("--tier","opus","--troubleshoot","--lang","ru","--json"))
        self.assert_status(result,1)
        data = json.loads(result.stdout)
        self.assertEqual(data["schema_version"],"1.0")
        self.assertIn("резервный",data["results"][-1]["diagnosis"]["advice"])

    def test_version_without_config(self):
        result = subprocess.run([os.environ.get("TEST_BASH", "bash"), str(SCRIPT), "--version"], env={},
                                capture_output=True, text=True, check=True)
        self.assertRegex(result.stdout, r"^fcc-model-check \d+\.\d+\.\d+\n$")

    def test_filtered_json(self):
        for flag, path in [("--fcc-only", "fcc"), ("--direct-only", "direct")]:
            result = self.run_check(args=("--json", "--tier", "opus", flag))
            self.assert_status(result, 0)
            data = json.loads(result.stdout)
            self.assertEqual(data["exit_code"], 0)
            self.assertEqual([(r["tier"], r["path"], r["status"]) for r in data["results"]],
                             [("OPUS", path, "PASS")])
            self.assertNotIn("nvapi", result.stdout)
        self.assertEqual(len(self.server.state["requests"]), 2)

    def test_fcc_without_nvidia_key(self):
        self.write_config("")
        self.assert_status(self.run_check(args=("--fcc-only", "--tier", "HAIKU")), 0)

    def test_invalid_filters(self):
        for args in [("--tier",), ("--tier", "all"), ("--direct-only", "--fcc-only")]:
            self.assert_status(self.run_check(args=args), 1)
        self.assertFalse(self.server.state["requests"])

    def test_parallel_order_latency_and_route(self):
        result = self.run_check(args=("--parallel", "--json", "--require-route"))
        self.assert_status(result, 0)
        rows = json.loads(result.stdout)["results"]
        self.assertEqual([(r["tier"], r["path"]) for r in rows],
                         [(tier, path) for tier in TIERS for path in ("direct", "fcc")])
        self.assertTrue(all(r["latency_ms"] >= 0 for r in rows))
        self.assertTrue(all(r["route"] == "VERIFIED" for r in rows[1::2]))

    def test_route_required(self):
        result = self.run_check("no_log", args=("--json", "--tier", "opus", "--require-route"))
        self.assert_status(result, 1)
        row = json.loads(result.stdout)["results"][-1]
        self.assertEqual((row["route"], row["status"]), ("UNVERIFIED", "ERROR"))

    def test_append_history(self):
        path = self.root / "checks.jsonl"
        for mode, code in [("healthy", 0), ("rate_limit", 2), ("auth", 1)]:
            result = self.run_check(mode, args=("--tier", "opus", "--history", str(path), "--json"))
            self.assert_status(result, code)
            self.assertEqual(path.read_text().splitlines()[-1], result.stdout.strip())
        self.assertEqual([json.loads(line)["exit_code"] for line in path.read_text().splitlines()],
                         [0, 2, 1])
        self.assertNotIn("nvapi", path.read_text())
        self.assertEqual(path.stat().st_mode & 0o077, 0)

    def test_capability_probes(self):
        for flag, mode, status in [("--stream", "healthy", 0), ("--tools", "healthy", 0),
                                   ("--stream", "cut_stream", 1), ("--tools", "wrong_tool", 2)]:
            result = self.run_check(mode, args=("--tier", "opus", flag, "--json"))
            self.assert_status(result, status)
            self.assertEqual(json.loads(result.stdout)["probe"], flag[2:])

    def test_measurements(self):
        for mode, attempts in [("healthy", 1), ("temporary", 2), ("blank_once", 2)]:
            result = self.run_check(mode, args=("--tier", "opus", "--fcc-only", "--json"))
            report = json.loads(result.stdout)
            row = report["results"][0]
            self.assertEqual(row["attempts"], attempts)
            self.assertIn(row["http_status"], [200, 529])
            self.assertGreaterEqual(report["duration_ms"], row["total_ms"])
        report = self.run_check(args=("--tier", "opus", "--stream", "--json"))
        for row in json.loads(report.stdout)["results"]:
            self.assertIsInstance(row["ttft_ms"], int)
        self.log.unlink()
        row = json.loads(self.run_check("no_log", args=("--tier", "opus", "--json")).stdout)["results"][1]
        self.assertEqual(row["route_reason"], "missing_log")

    def test_offline_analysis_and_exports(self):
        path = self.root / "history.jsonl"
        args = ("--history", str(path), "--tier", "opus")
        for mode in ("healthy", "mismatch"):
            self.run_check(mode, args=args)
        self.env_file.unlink()
        initial_count = len(self.server.state["requests"])
        result = self.run_check(args=args+("--stats","24h","--json"))
        self.assert_status(result, 0)
        rows = json.loads(result.stdout)["results"]
        self.assertEqual(rows[1]["mismatches"], 1)
        self.assertEqual(rows[1]["pass_percent"], 50)
        result = self.run_check(args=args+("--compare","--json"))
        self.assertEqual(json.loads(result.stdout)["results"][1]["previous_status"], "PASS")
        for fmt, marker in [("csv","tier,path"),("html","<table>"),("prometheus","fcc_probe_success{")]:
            result = self.run_check(args=args+("--export",fmt))
            self.assert_status(result, 0)
            self.assertIn(marker, result.stdout)
        path.write_text("invalid")
        self.assert_status(self.run_check(args=args+("--stats","7d")), 1)
        self.assertEqual(len(self.server.state["requests"]), initial_count)

    def test_watch_repeats_with_same_filters(self):
        base = f"http://127.0.0.1:{self.server.server_port}"
        path = self.root / "watch.jsonl"
        env = dict(os.environ, FCC_ENV=str(self.env_file), FCC_URL=base, FCC_LOG=str(self.log),
                   NVIDIA_URL=base+"/v1/chat/completions", PYTHON_BIN=sys.executable,
                   FCC_TOKEN="test", NVIDIA_NIM_API_KEY="nvapi-test")
        process = subprocess.Popen(
            [os.environ.get("TEST_BASH", "bash"), str(SCRIPT), "--tier", "opus", "--watch", "1",
             "--fcc-only", "--history", str(path), "--json"], env=env,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        try:
            deadline = time.monotonic()+12
            while time.monotonic()<deadline and process.poll() is None:
                if path.exists() and len(path.read_text().splitlines()) >= 2:
                    break
                time.sleep(0.1)
            self.assertIsNone(process.poll())
            lines = path.read_text().splitlines()
            self.assertGreaterEqual(len(lines), 2)
            for line in lines:
                self.assertEqual([(x["tier"],x["path"]) for x in json.loads(line)["results"]], [("OPUS","fcc")])
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
            process.wait(timeout=5)

    def test_bad_monitoring_options(self):
        for args in [("--watch","0"),("--watch","1","--dry-run"),("--stats","3"),
                     ("--export","xml"),("--stats","24h","--compare")]:
            self.assert_status(self.run_check(args=args), 1)
        self.assertFalse(self.server.state["requests"])

    def test_catalog(self):
        for tier, expected in [("opus", 0), ("opus,haiku", 1)]:
            result = self.run_check(args=("--tier", tier, "--list-models", "--json"))
            self.assert_status(result, expected)
            self.assertEqual(json.loads(result.stdout)["available"], ["test/opus"])
            self.assertNotIn("nvapi", result.stdout)
        self.assertFalse(self.server.state["requests"])

    def test_multiple_tiers_and_schema(self):
        import jsonschema
        result = self.run_check(args=("--tier", "opus,Haiku", "--all-probes", "--parallel", "--json"))
        self.assert_status(result, 0)
        data = json.loads(result.stdout)
        schema = json.loads((SCRIPT.parent / "docs/data/report.schema.json").read_text())
        jsonschema.validate(data, schema)
        self.assertEqual([(r["tier"], r["probe"], r["path"]) for r in data["results"]],
                         [(t, p, path) for t in ("OPUS", "HAIKU") for p in ("text","stream","tools")
                          for path in ("direct", "fcc")])
        for arg in ("opus,", "opus,opus", "fable,other"):
            self.assert_status(self.run_check(args=("--tier", arg)), 1)

    def test_inspection(self):
        for mode in ("--dry-run", "--doctor", "--check-config"):
            result = self.run_check(args=(mode, "--json", "--tier", "opus"))
            self.assert_status(result, 0)
            self.assertEqual(json.loads(result.stdout)["initial_requests"], 2)
            self.assertNotIn("nvapi", result.stdout + result.stderr)
        self.assertFalse(self.server.state["requests"])
        self.write_config("")
        self.assert_status(self.run_check(args=("--doctor", "--fcc-only")), 0)
        self.assert_status(self.run_check(args=("--check-config",)), 1)
        self.env_file.write_text("MODEL_OPUS=invalid\n")
        self.assert_status(self.run_check(args=("--dry-run", "--fcc-only")), 1)

    def test_help_does_not_require_a_config_file(self):
        result = subprocess.run(
            [os.environ.get("TEST_BASH", "bash"), str(SCRIPT), "--help"],
            env={**os.environ, "FCC_ENV": str(self.root / "missing.env")},
            text=True, capture_output=True, timeout=5,
        )
        self.assert_status(result, 0)
        self.assertIn("Usage:", result.stdout)

    def test_equal_token_budgets_disable_semantic_retry(self):
        result = self.run_check("blank_always", FCC_RETRY_MAX_TOKENS="256")
        self.assert_status(result, 2)
        self.assertEqual(len(self.server.state["requests"]), 8)
        self.assertNotIn("retry empty/truncated answer", result.stdout)


if __name__ == "__main__":
    unittest.main()
