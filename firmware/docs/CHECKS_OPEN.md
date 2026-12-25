# Open item from the automatic checks (25 Dec 2026)

`Checks` on main fails on one rule, ST-17: `board.StartNetwork()` should come right after `display->SetupUI()`,
before the audio setup, so Wi-Fi starts while the sound starts. Today Xiaozhi's `main/application.cc` calls it at the
end of `Initialize()`, and `ai/noctis-overlay/xiaozhi-changes.patch` does not move it. The same was true of the copy of
`application.cc` on the team PC on 25 Dec.

For whoever owns the clock code (Codex): move the call in the patch and test boot and Wi-Fi on a real board, or decide
the faster start is not wanted and change the rule in `tests/e2e/static_checks.py`.

Until then this also stops the wireless release workflow (`ota-release.yml`) before anything is signed or uploaded.
