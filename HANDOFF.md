# Handoff: NoXray competitor review → next steps

Repo: `/Users/hosi/NoXray` (branch `ipv6-tun`, clean at session start). No repo files were changed in this session.

## What was done

1. Ranked open-source Xray clients by GitHub stars and release downloads (live `gh api`, 2026-12-09). Top 5: v2rayN, v2rayNG, Hiddify, V2rayU, Qv2ray.
2. Compared their features with NoXray's code (Flutter app in `app/lib`) and mined each client's GitHub issues (sorted by reactions and comments) for its top 3 frustrations.
3. Published the result as a private artifact page. **This page is the record of findings; read it instead of redoing the research:**
   - URL: https://claude.ai/artifact/31xKDioW31gya3gCnAQ2UX
   - slug `10545da9-18ed-4b08-9987-ece14e5121e8`, live version `1796830100-f512` (use as `base_version` when republishing)
   - Source file: `/private/tmp/claude-501/s/483814920094/scratchpad/xray-clients/index.html` (session scratchpad, may be cleared; if missing, `read_artifact` the slug)
   - Contents: gap bars, feature matrix with a NoXray column (half dot = partial, "No" = missing, notes under each), frustrations table with issue links.
   - Not yet checked visually in a browser (the browser pane couldn't screenshot the local file). The script passes `node --check`.

## Open work

- **Automatic server failover** (the user said "Yes, add failover", then interrupted to ask for the table; not started). It is the top gap NoXray shares with 4 of 5 clients. Plan sketch:
  - Use Xray's native `balancer` + `observatory` (or `burstObservatory`) in the routing config. No new core needed.
  - Today the proxy target is `Target` with `TargetKind { node, chain }` in `app/lib/core/models.dart`; routing rules use `RuleOutboundKind { proxy, direct, block, node, chain }`. A group/balancer kind would extend both.
  - Config is built in `app/lib/core/config_builder.dart`; the existing one-shot "Use fastest" and real-delay tests live in `app/lib/state/app_state.dart` and `app/lib/platform/engine.dart` (`LatencyTester.realDelay`).
  - Strategies offered by competitors: least ping, fallback, round robin, random, least load (v2rayN `EMultipleLoad`).
  - Every config kind is checked against the bundled core by `flutter test test/core_config_test.dart` (`xray run -test`); add the new balancer config there.
  - Confirm scope with the user first (UI for creating groups? which strategies?).
- Other findings worth raising with the user (all on the artifact page):
  - macOS build is only ad-hoc signed (`app/tool/build_macos.sh`, `codesign --sign -`), not notarized; Windows builds unsigned. That's V2rayU's top complaint category.
  - Hiddify (also Flutter) gets blank/black windows on older GPUs; NoXray uses custom shaders (`app/lib/ui/liquid_glass.dart`), so test on old GPUs and on Linux without GPU acceleration.
  - On Android NoXray already skips the SOCKS inbound (v2rayNG's top issue), but the password-protected HTTP inbound still listens on 127.0.0.1, so a port scan can still detect a proxy (`_inbounds()` in `config_builder.dart`).

## Notes on the user

- Follow `/Users/hosi/CLAUDE.md`: prefix shell commands with `rtk`.
- Global instruction: run prose meant for people (docs, README, PR text) through the humanizer skill.
- Memory notes exist for Android builds on this network and GPU benchmarking (see the memory index).

## Suggested skills

- `mattpocock-skills:tdd` — for the failover config-builder work and its `core_config_test.dart` coverage.
- `run` — to launch the app and see failover working.
- `humanizer` — for any README or PR text describing the feature.
- `artifact-design` guidance via `mcp__claude-artifacts__guide` (topics `pages`, `design`) if the comparison page needs more changes.
