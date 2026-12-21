"""Run in CI against a temporary loopback server serving only the Pages directory."""
import json
import os
import sys
import subprocess
import tempfile
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread

from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parents[1]
handler = partial(SimpleHTTPRequestHandler, directory=str(root / "docs"))
with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, sync_playwright() as pw:
    Thread(target=server.serve_forever, daemon=True).start()
    engine = sys.argv[1] if len(sys.argv) > 1 else "chromium"
    browser = getattr(pw, engine).launch()
    for width in [320, 768, 1440]:
        page = browser.new_page(color_scheme="dark", viewport={"width": width, "height": 900})
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.on("response", lambda response: errors.append(response.url) if response.status >= 400 else None)
        page.goto(f"http://127.0.0.1:{server.server_port}/")
        page.wait_for_selector("#scenario:enabled")
        page.wait_for_selector("#releases details")
        assert page.locator("#version").text_content() == "v" + json.loads((root/"docs/data/releases.json").read_text())[0]["version"]
        for url in page.locator("a[href]").evaluate_all("nodes=>nodes.map(n=>n.getAttribute('href'))"):
            if url.startswith("#") and len(url)>1:
                assert page.evaluate("id=>!!document.getElementById(id)",url[1:]),url
            elif ":" not in url and not url.startswith(("#","?","/")):
                assert (root/"docs"/url.split("#")[0].split("?")[0]).exists(),url
        # Check responsive geometry even when a container clips its contents.
        for selector in ["header", "header img", "#viewer", "#builder"]:
            for box in page.locator(selector).all():
                rect = box.bounding_box()
                if rect:
                    assert rect["x"] >= -1 and rect["x"]+rect["width"] <= width+1, (selector, rect)
        if os.environ.get("CI"):
            page.locator("header").first.screenshot(path=f"visual/{engine}-{width}.png")
        assert page.locator("#scenario option").count() == 14
        for i, code in enumerate([1, 0, 1, 2, 1, 2, 0, 2, 1, 2, 2, 0, 1, 2]):
            page.select_option("#scenario", index=i)
            assert f"Exit {code}" in page.inner_text("#result")
            assert page.locator("#result tbody tr").count() == 4
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
        page.wait_for_selector("#diag-AUTH")
        assert page.evaluate("new Set([...document.querySelectorAll('[id]')].map(e=>e.id)).size===document.querySelectorAll('[id]').length")
        page.select_option("#symptom","SLOW")
        assert "--stats" in page.inner_text("#remedy")
        page.select_option("[name=mode]","--benchmark")
        assert "--runs 3" in page.inner_text("#output")
        page.select_option("[name=mode]","")
        page.wait_for_selector("#reference details")
        page.select_option("select[name=path]", "--direct-only")
        assert page.is_disabled("[name=require-route]")
        page.check("[name=history]")
        page.check("[name=dry-run]")
        assert "--history" not in page.inner_text("#output")
        assert "--dry-run" in page.inner_text("#output")
        assert page.locator("#monitor article").count() == 6
        page.click("#sample")
        page.wait_for_selector("#report .metrics strong")
        assert "MISMATCH" in page.inner_text("#report")
        assert page.locator(".bar-value").count() > 1
        page.select_option("#measure","p99")
        assert "P99" in page.inner_text("#report")
        page.select_option("#tier-filter","OPUS")
        assert page.locator(".metrics strong").first.inner_text()=="48"
        page.select_option("#tier-filter","")
        page.select_option("#period", "24")
        page.select_option("#path-filter", "direct")
        assert page.locator("#report td.warn").count() == 0
        page.click("#clear")
        assert not page.locator("#report table").count()
        if width == 1440:
            page.click("#sample")
            for fmt in ("svg","png"):
                with page.expect_download() as chart:
                    page.click("#"+fmt)
                assert chart.value.path().stat().st_size>300
            fixture = page.evaluate("sampleReport()")
            # Feed the same legacy observations to both statistics engines.
            with tempfile.TemporaryDirectory() as tmp:
                history = Path(tmp) / "history"
                runs = [dict(fixture, results=[dict(fixture["results"][0], latency_ms=t,
                         status="PASS" if i else "ERROR")]) for i,t in enumerate([None,0,1,8,17])]
                history.write_text("".join(json.dumps(run)+"\n" for run in runs))
                cli = json.loads(subprocess.check_output(["bash","fcc-model-check.sh","--stats","24h",
                                 "--json","--history",str(history)]))["results"][0]
                web = page.evaluate("runs=>numbers(runs.flatMap(r=>validate(r).results))",runs)
                assert (web["median"],web["p95"],web["pass"],web["count"]) == (
                    cli["median_ms"],cli["p95_ms"],f"{cli['pass_percent']:.1f}%",cli["samples"])
            fixture["results"][0]["model"] = "<img src=x onerror=alert(1)>"
            sent = []
            page.on("request", lambda req: sent.append(req.url))
            page.set_input_files("#report-file", {"name":"run.json", "mimeType":"application/json",
                                  "buffer":json.dumps(fixture).encode()})
            page.wait_for_selector("#report .metrics strong")
            assert not page.locator("#report img").count()
            assert not sent, sent
            page.set_input_files("#baseline", {"name":"before.json", "mimeType":"application/json",
                                  "buffer":json.dumps(fixture).encode()})
            page.wait_for_selector("#comparison table")
            assert "MISMATCH" in page.inner_text(".routes")
            assert not sent
            previous = dict(fixture, timestamp="2020-01-01T00:00:00Z")
            page.set_input_files("#report-file", {"name":"history.jsonl", "mimeType":"text/plain",
                                    "buffer":(json.dumps(previous)+"\n"+json.dumps(fixture)).encode()})
            page.wait_for_function("document.querySelector('.metrics strong')?.textContent === '16'")
            page.select_option("#period", "168")
            assert page.locator(".metrics strong").first.inner_text() == "8"
            assert not sent, sent
            with page.expect_download() as saved:
                page.click("#export")
            html = saved.value.path().read_text()
            assert "&lt;img" in html and "<script" not in html
            page.set_input_files("#report-file", {"name":"bad.json", "mimeType":"application/json", "buffer":b"{}"})
            page.wait_for_function("document.querySelector('#file-status').textContent.includes('Invalid')")
            assert page.is_disabled("#export")
            page.click("#sample")
            page.add_script_tag(path=os.getenv("AXE_PATH", "node_modules/axe-core/axe.min.js"))
            violations = page.evaluate("""async () => (await axe.run(document, {
                runOnly:{type:'tag', values:['wcag2a','wcag2aa','wcag21a','wcag21aa']}
            })).violations.map(v => [v.id, v.nodes.map(n => n.target)])""")
            assert not violations, violations
        coffee = page.get_by_role("link", name="Buy Me a Coffee", exact=True)
        assert coffee.is_visible()
        assert coffee.get_attribute("href") == "https://buymeacoffee.com/osintech"
        assert coffee.locator("img").evaluate("img => img.naturalWidth === 200")
        original = page.url
        destination = coffee.get_attribute("href")
        page.context.route(destination, lambda route: route.fulfill(status=200, body="Support"))
        with page.context.expect_page() as opened:
            coffee.click()
        support = opened.value
        support.wait_for_url(destination)
        assert support.evaluate("window.opener === null")
        assert page.url == original
        support.close()
        page.click("#theme")
        assert coffee.is_visible()
        assert page.get_attribute("body", "data-theme") == "light"
        page.fill("#search", "FCC_LOG")
        assert page.locator("#reference details:visible").count() > 0
        page.fill("#search", "no_such_config")
        assert page.locator("#reference details:visible").count() == 0
        page.fill("#search", "")
        assert page.locator("#reference details:visible").count() >= 31
        missing = page.evaluate("""Array.from(document.links)
            .filter(a => a.origin === location.origin && a.pathname === location.pathname && a.hash)
            .map(a => a.hash.slice(1)).filter(id => !document.getElementById(id))""")
        assert not missing, missing
        page.evaluate("document.documentElement.style.fontSize = '200%'")
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
        page.goto(f"http://127.0.0.1:{server.server_port}/?lang=ru&demo=timeout#ref-fcc_log")
        page.wait_for_selector("#ref-fcc_log[open]")
        page.wait_for_selector("#scenario:enabled")
        assert page.input_value("#scenario") == "timeout"
        assert page.text_content("#scenario option:checked") == "Тайм-аут"
        assert "Код 2" in page.inner_text("#result")
        assert page.get_attribute("html", "lang") == "ru"
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
        page.goto(f"http://127.0.0.1:{server.server_port}/?view=releases&lang=ru#v1.12.0")
        page.wait_for_selector('[id="v1.12.0"][open]')
        assert page.is_visible("#changes h1")
        assert not errors, errors
        page.close()
    browser.close()
    server.shutdown()
