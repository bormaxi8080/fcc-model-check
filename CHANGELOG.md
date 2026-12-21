# Changelog

This project follows [Semantic Versioning](https://semver.org/). The public
interface covers CLI options, configuration variables and exit codes.
The standalone script reports its version with `fcc-model-check.sh --version`.

## [Unreleased]

- Document the isolated FCC latency study, publish timing-only datasets and record follow-up experiments in ROADMAP.md and TODO.md. No CLI or configuration changes.

## [1.24.2] - 2026-12-21

- Recognize the explicit NVIDIA degraded-function HTTP 400 response as TEMPORARY without retrying it. Preserve hard failures for other direct HTTP 400 responses.
- Explain the outage in the CLI and report viewer without exposing provider identifiers.

## [1.24.1] - 2026-12-21

- Let Homebrew infer the version from the release URL to fix a redundant version declaration reported by brew audit.
- Extend brew test to load a synthetic model configuration through the installed command and verify the offline request plan.

## [1.24.0] - 2026-12-21

- Pin browser jobs to Ubuntu 24.04 after dependency download timeouts on ubuntu-latest.
- Reject conflicting operation modes, check successful capability responses and include both manuals in site search.
- Distribute a checksummed installer, tap formula, container, composite action and scheduler and Grafana examples.

## [1.23.0] - 2026-12-21

- Use system theme, offline public assets, file drops, full screen, SVG and PNG charts, print to PDF, section search and permanent release links.

## [1.22.0] - 2026-12-21

- Build benchmark and monitoring commands, select OS setup steps and use shared diagnostic advice for reports and symptoms.

## [1.21.0] - 2026-12-21

- Compare two complete local reports and inspect observed FCC routes. Record three Lighthouse runs and check their median.

## [1.20.0] - 2026-12-21

- Explore ?view=dashboard with UTC dates, probe filters, paths, retry counts, hourly errors and selectable percentile, pass rate and TTFT charts.

## [1.19.0] - 2026-12-21

- Choose a tier, probe or history export in a terminal. Confirm live requests after preview. Exports require a new file.

## [1.18.0] - 2026-12-21

- Manage JSONL history offline. Preview with --dry-run. Changes save a private full backup beside the original. Schedule --rotate-mib periodically.

## [1.17.0] - 2026-12-21

- Use --profile NAME first to select ~/.fcc/profiles/NAME/{.env,server.log,checks.jsonl}. Ignore the ambient NVIDIA key. Endpoint and FCC_TOKEN still come from the process.

## [1.16.0] - 2026-12-21

- Select one extra probe per run. Long context sends 8192 filler words and can consume substantial quota. No tool is executed.

## [1.15.0] - 2026-12-21

- Monitor strict runs with thresholds. Set FCC_WEBHOOK_URL for HTTPS or FCC_TELEGRAM_TOKEN and FCC_TELEGRAM_CHAT. Send only incident and recovery text when explicitly enabled. History retains original probes.

## [1.14.0] - 2026-12-21

- Benchmark repeated probes with P95, median TTFT, wall time, paired FCC delta and reported output tokens per transfer second. Stop on AUTH or 429.

## [1.13.0] - 2026-12-21

- Check configured direct keys sequentially on one tier. Stop on rate limiting and never print credentials.

## [1.12.0] - 2026-12-21

- Explain probe outcomes in English or Russian and identify schema 1.0 while accepting legacy reports.

## [1.11.2] - 2026-12-21

- Check CLI and browser statistics, formatting, internal links, header rendering, Lighthouse and release downloads in CI.

## [1.11.1] - 2026-12-21

- Update actions/upload-pages-artifact from v3 to v5 and actions/deploy-pages from v4 to v5 for GitHub Pages (PR #1).

## [1.11.0] - 2026-12-21

- Verify available brand sources against the pinned release, check the curl minimum in doctor and reduce the diagnostic metadata shown.
- Repeat live checks at an explicit interval, compare recent runs and calculate per-model statistics offline.
- Export history to CSV, standalone HTML or Prometheus text format. Include localized monitoring examples and check CLI reference coverage.

## [1.10.0] - 2026-12-21

- Explore local JSONL history by time range, model and path. Compare pass rates, median and P95 latency, authentication failures, rate limits and fallback routes.
- Add an accessible time chart with a data table, synthetic history and filtered offline HTML exports.

## [1.9.0] - 2026-12-21

- Read JSON reports locally, inspect timings and routes, clear results and save a standalone HTML copy.
- Check file size, reject malformed data and test that report content cannot create HTML elements or trigger requests.

## [1.8.0] - 2026-12-21

- Build validated commands, explore 14 linked scenarios, switch language and follow route evidence in the interactive guide.
- Add separate installation instructions, CLI lookup, downloads, FAQ and structured metadata. Test Chromium, Firefox and WebKit with axe-core.

## [1.7.0] - 2026-12-21

- Compare mappings with the NVIDIA catalog, accept ordered tier lists and run all three probe types in one command.
- Publish a JSON Schema for completed probe reports.

## [1.6.0] - 2026-12-21

- Measure wall time, attempt counts and time to first streamed text. Retain final HTTP status and explain missing route evidence.
- Honor bounded Retry-After hints on retryable HTTP responses.

## [1.5.0] - 2026-12-21

- Add offline --check-config and --dry-run plus a quota-free --doctor TCP check. Report shared mappings and missing route logs.

## [1.4.11] - 2026-12-21

- Verify the CLI on macOS and Linux, check public assets against OSINTech 1.17.0 and scan tracked files before deployment.
- Add Russian documentation, CodeQL, Dependabot, release notes and SHA-256 checksums. Align demo status names with the CLI.
- Suppress raw provider bodies, answers and request identifiers in diagnostics.

## [1.4.10] - 2026-12-21

- Use the OSINTech yellow Buy Me a Coffee badge and open the site link in a new tab.

## [1.4.9] - 2026-12-21

- Add a Buy Me a Coffee button linking to OSINTech in the site header.

## [1.4.8] - 2026-12-21

- Restrict fragment checks to local links and test doubled text size.

## [1.4.7] - 2026-12-21

- Publish the tested documentation directory to GitHub Pages from main.

## [1.4.6] - 2026-12-21

- Add social metadata, keyboard navigation and automated responsive browser checks.

## [1.4.5] - 2026-12-21

- Synchronize the website version and release history with the CLI and changelog.

## [1.4.4] - 2026-12-21

- Add searchable troubleshooting, exit codes, configuration and copyable commands.

## [1.4.3] - 2026-12-21

- Demonstrate six synthetic diagnostic scenarios in the interactive terminal.

## [1.4.2] - 2026-12-21

- Add responsive navigation, local setup instructions and theme switching.

## [1.4.1] - 2026-12-21

- Set up the Pages layout with verified OSINTech assets and design tokens.

## [1.4.0] - 2026-12-21

- Check streamed text or a synthetic tool call on both paths. No tools are executed.

## [1.3.0] - 2026-12-21

- Timestamp reports in UTC and append completed runs to an optional JSON Lines history file.

## [1.2.0] - 2026-12-21

- Add optional tier concurrency, HTTP timings and mandatory FCC route verification.

## [1.1.0] - 2026-12-21

- Select a tier or a single probe path. FCC-only checks no longer need a direct key.
- Emit structured JSON with exit status and route evidence.

## [1.0.1] - 2026-12-21

- Keep bearer headers out of curl arguments, disable implicit curl configuration and reject multiline FCC tokens.
- Run ShellCheck and local HTTP regression tests in GitHub Actions.

## [1.0.0] - 2026-12-21

First versioned release, based on commit `484880e`.

### Added

- Added `--version` to print the version without loading FCC settings or
  contacting a provider.

### Existing behavior

- Check FABLE, OPUS, SONNET and HAIKU directly through NVIDIA NIM and
  through their FCC aliases. Compare final text against an expected marker.
- Read plain keys and JSON key arrays from dotenv or the environment.
- Correlate FCC request IDs with log entries to detect unexpected routes.
- Retry transient failures and optionally retry empty or truncated FCC
  responses with a larger token budget.
- Return exit code 1 for hard failures. In strict mode, return 2 for
  remaining temporary, rate-limited or inconclusive results when there
  are no hard failures.
