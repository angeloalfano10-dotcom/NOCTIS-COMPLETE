# NOCTIS monorepo: notes for Claude

Read README.md first (folder map). Each part keeps its own guide: `firmware/AGENTS.md`, `apps/ios/README.md`,
`apps/android/README.md`, `website/README.md`.

- Run `scripts/check.sh` before saying anything works.
- Never commit secrets (see README, "Things to know").
- Wording rules: NOCTIS wakes with sound and vibration (no sunrise light); voice is hold-to-ask, no wake word; the price is
  EUR 80 launch, EUR 100 regular, never higher; plain words a friend or parent would understand.
- Workflows live in `.github/workflows` and use `apps/ios` / `apps/android` as working directories.
- The website deploys from Nick's `Nickx777/offhours-website` repo until Vercel's Root Directory is switched to `website`.
