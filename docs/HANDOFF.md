# Handoff log

Every AI assistant appends a dated entry when it finishes something (newest at the bottom). Keep entries short.
Format: date · who · branch/PR · what changed · files · status / what's left.

---

- 2026-12-11 · Claude · main · TV app «المفضلة TV» 1.0 (pairing, sync, library, watch, player) + iPhone «ربط التلفزيون» (3.0.126). Reviewed (design, code, sync) and fixed.
- 2026-12-11 · Claude · main · TV v2: rich watch home, player upgrades, clips section, live two-way sync, «شغّل على التلفزيون» / «كمّل على الجوال» on iPhone (3.0.132).
- 2026-12-12 · Claude · main · TV: «من المواقع» (13 sites, web player), site rows per performer, in-app WireGuard VPN (LAN excluded), remote pointer + age-gate handling. TV 1.0.28. Site parsers not verified live — waiting for the owner's report.
- 2026-12-16 · Claude · main · Added `AGENTS.md` (shared brief) and this log for working with ChatGPT/Codex.

- 2026-12-16 · Codex · codex/reliability · AgeGate, TVSync, player and photo retries, local library recovery and checks, saved filter, TV controls and light mode. CI enabled on codex branches. Test both devices before merging. No release.
