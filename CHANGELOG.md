# Changelog

## v1.0.0 — 2026-02-22

### Added

- **List Hosts** — retrieve all Checkmk hosts with optional folder filtering
- **Add Host** — create host + service discovery (fix_all) + activate changes in one step
- **Remove Host** — delete host + activate changes
- Secret vault support for connection parameters (`CHECKMK_SERVER`, `CHECKMK_SITE`, `CHECKMK_USERNAME`, `CHECKMK_SECRET`)
- HTTP (default) and HTTPS protocol support
- Input data support from previous xyOps workflow steps
- CSV and Markdown file output for host listings
- Activation wait/poll — waits for Checkmk to fully activate changes before completing
- Automatic retry on activation conflict (409)
