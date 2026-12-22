# NagarSetu — full-stack neighbourhood issue resolution

NagarSetu is a responsive Next.js web application for residents to report and track local issues, and for a single assigned administrator to manage reports within each neighbourhood. It uses Supabase for Google authentication, PostgreSQL, private photo storage and database-enforced permissions. Gemini-powered report suggestions are optional.

## Included in this project

- Google OAuth sign-in through Supabase Auth.
- Multi-area membership: a resident can join more than one active neighbourhood and switch between them.
- One administrator per area, enforced by a unique database constraint. One administrator account may be assigned to more than one area.
- Resident dashboard with personal report totals, statuses and report history.
- Report creation with category, priority, location text and up to four private photos (JPG, PNG or WEBP; 10 MB per image).
- Complaint status history and a resident-facing tracker.
- Administrator portal scoped to assigned areas, with status changes and messages to residents.
- Database Row Level Security (RLS) and private Storage policies.
- Optional Gemini AI suggestions for a clearer title, short summary, category and priority. Residents review and can edit all suggestions.

## Technology

- Next.js App Router + React + TypeScript
- Supabase Auth, PostgreSQL and private Storage
- Gemini API (optional)

Use Node.js 20.9 or later. The project targets the current Next.js 16 App Router conventions, including `proxy.ts` for refreshing Supabase SSR sessions.

## 1. Create your Supabase project

1. Create a project in the Supabase Dashboard.
2. Open **SQL Editor** and run `supabase/migrations/202612210001_initial_schema.sql` in full.
3. Run `supabase/seed.sql` to add the sample Mumbai neighbourhoods, or replace those entries with the actual operating areas before inviting residents. The app supports any number of active areas.
4. In **Project Settings → API**, copy the Project URL and the publishable key.
5. Create `.env.local` in the project root by copying `.env.example`, then set:

```env
NEXT_PUBLIC_SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co
NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_YOUR_KEY

# Optional: leave empty to disable AI assistance while the rest of the app works.
GEMINI_API_KEY=
GEMINI_MODEL=gemini-2.5-flash
```

The publishable key is designed for browser use; data access is still protected by RLS. **Do not put a Supabase secret/service-role key or Gemini key in a `NEXT_PUBLIC_` variable.** This app does not require a service-role key.

## 2. Configure Google sign-in

1. In Google Cloud Console, select or create a project and configure the Google Auth Platform consent screen / audience.
2. Create an OAuth Client ID with application type **Web application**.
3. Add your local web origin under **Authorized JavaScript origins**: `http://localhost:3000`.
4. In Supabase Dashboard → **Authentication → Providers → Google**, enable Google and enter the Google Client ID and Client Secret.
5. Copy the **Callback URL** shown in Supabase's Google provider settings. Add that exact URL as an **Authorized redirect URI** in Google Cloud Console. It will look like `https://YOUR_PROJECT_REF.supabase.co/auth/v1/callback`.
6. In Supabase → **Authentication → URL Configuration**, set the local Site URL to `http://localhost:3000` and add `http://localhost:3000/auth/callback` to the Redirect URLs.
7. Before production, add your deployed site's origin in Google Cloud Console, add `https://YOUR_DOMAIN/auth/callback` to Supabase Redirect URLs, and update the Supabase Site URL to the production origin.

The app sends residents through Supabase's Google provider and exchanges the returned PKCE code at `/auth/callback`.

## 3. Configure area administrators later

There is no hard-coded administrator email and residents cannot promote themselves. Each area has one `area_admins` row; the database rejects a second administrator for the same area.

When you are ready to configure the initial administrator:

1. Ask the intended administrator to sign in to NagarSetu once with their Google account.
2. Open `supabase/configure-first-admin.sql` and replace `REPLACE_WITH_ADMIN_GMAIL` with their Gmail address and `REPLACE_WITH_AREA_SLUG` with the area slug (for example `chheda-nagar`).
3. Run the script in Supabase SQL Editor. Repeat with another area slug if the same administrator will manage several areas.

To transfer an area to a new administrator, deliberately remove the old assignment for that area in Supabase SQL Editor, then run the assignment script for the new account. Do not expose an admin assignment screen to residents.

## 4. Run NagarSetu locally

```bash
npm install
npm run dev
```

Open `http://localhost:3000`. A resident signs in, selects one or more active neighbourhoods, and is taken to the dashboard. The admin account sees the administrator portal at `/admin` after its assignment is added.

Useful checks:

```bash
npm run typecheck
npm run lint
npm run build
```

## 5. Optional AI setup

Create an API key in Google AI Studio, then set `GEMINI_API_KEY` in your local environment or hosting provider's server-side environment variables. The AI route uses the model named by `GEMINI_MODEL` (default `gemini-2.5-flash`). The endpoint checks the user's session and area membership. When no key is configured, residents can still submit reports manually; only AI suggestions are disabled.

AI outputs are writing and triage suggestions, not verified facts or government decisions. The resident chooses what to submit, and the administrator controls status updates.

## 6. Deploy

A straightforward deployment is Vercel:

1. Push this project to a private Git repository.
2. Import it into Vercel and set the three environment variables from `.env.local` (Gemini is optional).
3. Deploy, then complete the production Google OAuth origins and Supabase redirect URL steps above.
4. Run `npm run build` locally before production deployment.

The production domain, Supabase project and OAuth credentials are intentionally not preconfigured in this starter. No live service is provisioned by generating this source bundle.

## Data model

- `areas` — active neighbourhood directory.
- `profiles` — basic profile created automatically on first Google sign-in.
- `resident_areas` — many-to-many resident-to-area membership.
- `area_admins` — one administrator assignment per area.
- `complaints` — resident issues, category, priority, status and optional AI summary.
- `complaint_attachments` — metadata for private Storage images.
- `complaint_updates` — resident-visible status timeline.
- `notifications` — in-app resident update notifications (the current UI displays the unread count).

## Security notes and current scope

- RLS restricts residents to their own complaints and assigned administrators to the complaints in their areas.
- Area admin assignments can only be added from a trusted Supabase SQL session; the browser has no insert/update/delete policy for `area_admins`.
- A checked database function performs admin status changes and creates the resident notification and timeline item.
- Complaint photos are held in a private bucket; Storage policies check ownership or area admin assignment.
- Residents currently see only their own submissions, not a public neighbourhood feed. Contact details are not shown in the public UI.
- Email, SMS and push delivery are not wired up. The current notification implementation stores in-app updates and an unread count.
- AI duplicate detection, maps/geocoding, staff assignment and bulk exports are not included in this first implementation.
- Add a privacy policy, terms, contact/support details and appropriate data retention rules before opening the service to the public.

## Figma reference

The UI takes the NagarSetu teal/green visual direction and core flow from the earlier editable Figma concept: home dashboard, issue report, AI-assisted review and report tracker. This source project turns those concepts into working responsive pages rather than embedding Figma screenshots.
