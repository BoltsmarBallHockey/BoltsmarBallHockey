# Boltsmar website — Cloudflare Pages deployment

This is the existing Boltsmar React/Vite website prepared for deployment outside Replit.
The design and app source are preserved. The build config now has normal Vite defaults,
and `_redirects` enables the site's client-side routes on Cloudflare Pages.

## Important: your live data is still in Supabase

The ZIP contains the website code and public image assets. It does not contain the
records stored in your Supabase database. Keep using the existing Supabase project;
do not create a new database or run the SQL migrations again just to host the site.

## Cloudflare Pages settings

Connect the GitHub repository containing this project to Cloudflare Pages, then use:

- Framework preset: **None**
- Root directory: `/` (repository root)
- Build command: `pnpm install --frozen-lockfile && pnpm --filter @workspace/boltsmar-hockey-tournament build`
- Build output directory: `artifacts/boltsmar-hockey-tournament/dist/public`
- Node.js version: `22`

Set these as **build environment variables** in Cloudflare Pages:

- `VITE_SUPABASE_URL` = your existing Supabase project URL
- `VITE_SUPABASE_ANON_KEY` = your existing Supabase publishable/anon key
- `PORT` = `5173`
- `BASE_PATH` = `/`

Get the two VITE values from the existing Replit Secrets or Supabase project settings.
Use only the Supabase publishable/anon key in the browser app. Never put a Supabase
service-role/secret key in a `VITE_` variable or in website code.

## After the first deployment

1. Open the new `*.pages.dev` address and test Home, Players, Draft, Teams, and Admin sign-in.
2. Confirm that player/team/draft data loads from the existing Supabase project.
3. Only after everything works, update `public/sitemap.xml` and `public/robots.txt`
   to use the new public website address, commit the changes, and redeploy.
4. Add the new site address to Google Search Console and request indexing.

Keep the Replit deployment available until the Cloudflare site has been fully tested.
