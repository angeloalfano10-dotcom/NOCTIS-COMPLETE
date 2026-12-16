# Installed skills: sources

Frontend design and website-building skills, installed 2026-12-10 from the
[skills.sh](https://skills.sh) leaderboard. Each was read before install.
To update one, re-run `npx skills@1.7.0 add <repo> --skill <name> --agent claude-code --copy`
from the repo root and review the diff before committing.

| Repo (commit) | Skills |
|---|---|
| [anthropics/skills](https://github.com/anthropics/skills) `c82f95bc9d46` | frontend-design, web-artifacts-builder, webapp-testing, theme-factory |
| [vercel-labs/agent-skills](https://github.com/vercel-labs/agent-skills) `5a37a6329fba` | web-design-guidelines, vercel-react-best-practices, vercel-composition-patterns, vercel-react-view-transitions |
| [pbakaus/impeccable](https://github.com/pbakaus/impeccable) `ea6c368455ab` | impeccable |
| [leonxlnx/taste-skill](https://github.com/leonxlnx/taste-skill) `952435f63ace` | design-taste-frontend |
| [nextlevelbuilder/ui-ux-pro-max-skill](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill) `95b29e8302d4` | ui-ux-pro-max, design-system, ui-styling, brand, banner-design |
| [shadcn-ui/ui](https://github.com/shadcn-ui/ui) `c666d3cf934d` | shadcn, migrate-radix-to-base |
| [greensock/gsap-skills](https://github.com/greensock/gsap-skills) `aed9cfd32777` | gsap-core, gsap-react, gsap-scrolltrigger, gsap-timeline, gsap-performance, gsap-frameworks, gsap-utils, gsap-plugins |
| [emilkowalski/skills](https://github.com/emilkowalski/skills) `17a34418ac30` | emil-design-eng, animation-vocabulary, apple-design, improve-animations, review-animations, fix-layout-shift, animation-performance, animate, choreograph, gestures, prototype, break-ui, interrupt-ui, find-animation-opportunities, learn-taste, pick-ui-library, ask-sonner, ask-emil, remove-animations |
| [wshobson/agents](https://github.com/wshobson/agents) `31c8c6b062bf` | tailwind-design-system |

## Behaviour to know about

- **impeccable**: on first use, its launcher downloads an engine binary into `~/.impeccable`, checked against the SHA-256 values in `scripts/engine-checksums.txt`.
- **design-taste-frontend**: registers a Stop hook that runs `node scripts/gate.mjs` (up to 10 min) while the skill is active. Its scripts fetch photos from Wikimedia/picsum and icons from jsDelivr, and start headless Chrome.
- **shadcn**: pre-approves `npx shadcn@latest` commands, which download from npm.
- **web-artifacts-builder**: its scripts scaffold a Vite/React project with pnpm installs.
- **webapp-testing**: `scripts/with_server.py` runs the server command you give it through a shell.

## Left out on purpose

- `uxpilot-ai/frontend-design-skill@ui-design`: needs the UX Pilot MCP service and an account; designs use paid credits.
- `nextlevelbuilder/ui-ux-pro-max-skill@design`: sends prompts to third-party image APIs (Gemini, muapi.ai, uberllm.dev) with API keys.
