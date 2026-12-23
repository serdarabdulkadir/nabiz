# Nabız site

Static one-page site (`index.html` + icon/screenshot). Only external request: Google Fonts (Manrope).

Deploy (Cloudflare Pages):

```bash
npx wrangler pages deploy site --project-name nabiz-site
```

Expected URL: https://nabiz-site.pages.dev (verify after the first deploy).
Language: English by default, Turkish via the EN/TR switch or `#tr`.
