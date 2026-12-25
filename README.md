# HomeDesk

Multi-tenant web app for companies that run home services or home deliveries. It sits beside the client's own billing software and never does billing, stock or payment collection.

Stack: Next.js (TypeScript), Supabase (Mumbai), Vercel. `main` is the live site (production): there is no staging copy, so every check must pass before a change lands (DL-5311).

## Working on it

```
npm ci
npm run dev          # http://localhost:3000
npm run typecheck && npm run lint && npm test
npm run build && npx playwright test   # browser gates (needs Chromium)
```

Folder map, naming and rules: see `docs/` and the Builder Playbook (project files). Highlights:

- Toggles only. There is no tick-box anywhere; a test fails the build if one appears.
- All screen text lives in `src/locales/en/<module>.json`.
- Every screen builds from `@/core/ui`, which wraps the design system in `src/core/ui/ds/`.
- No secrets in git. `.env.example` lists names only; values live in Vercel and Supabase settings.
- No sideways scrolling at any width.
