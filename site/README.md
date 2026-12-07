# Herdie site

Marketing site for Herdie, built with [Astro](https://astro.build) as a static site. It ships no client-side JavaScript, loads no trackers and makes no requests to CDNs.

## Requirements

- Node.js 22.23.4 or later (Astro 7 needs it)
- npm (dependencies are pinned exactly; `package-lock.json` is committed)

## Commands

Run these from this `site/` folder:

| Command           | What it does                                     |
| ----------------- | ------------------------------------------------ |
| `npm ci`          | Install the exact locked dependencies            |
| `npm run dev`     | Start the dev server at http://localhost:4321    |
| `npm run build`   | Build the static site into `dist/`               |
| `npm run preview` | Serve the built `dist/` locally                  |
| `npm run check`   | Type-check `.astro` and `.ts` files with `astro check` |

## Layout

```
src/
  config.ts        App name, tagline, links (rename here)
  data/            Copy and demo data as typed TS modules
  styles/          tokens.css (design tokens) and global.css (resets)
  layouts/         BaseLayout: head, meta, Open Graph, skip link
  components/
    ui/            Primitives: Phone, GlassCard, AgentRow, Button, SectionHeading, Container, Icon, BrandMark
    screens/       In-phone app screens rebuilt from the Glass mockups
    sections/      One component per page section
  pages/           index, privacy, 404
public/            favicon.svg, og.png, robots.txt
```

## Before launch

- The domain `herdie.app` is **not registered yet**. `site` in `astro.config.mjs` and the `Sitemap:` line in `public/robots.txt` both use it. Update both if the final domain differs.
- Set `SITE.links.testflight` in `src/config.ts` to the real TestFlight or waitlist link. It is `#` for now.
- If the app is renamed, change `SITE.name` in `src/config.ts`, then regenerate `public/og.png`, which has the name baked in.
