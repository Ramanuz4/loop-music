# Loop Music

A responsive Next.js portal for artists and the Loop team. Demo accounts remain browser-local; real artist submissions and media are stored through Supabase.

## Run locally

1. Install Node.js 20.9 or newer.
2. Install dependencies with `npm install`.
3. Copy `.env.example` to `.env.local`. Supabase credentials are only needed for real artist/admin authentication; the local demo flows work without them. To enable Supabase authentication and submissions, set `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`. Set `SUPABASE_SERVICE_ROLE_KEY` only on the server for public approved-music signed URLs and failed-upload cleanup.
4. Start the app with `npm run dev` and open the local address it prints.
5. Check a production build with `npm run build`.

The local `.env.local` contains private development credentials and must never be committed. Configure the same environment variables in the deployment environment before enabling admin access there. Supabase manages the authentication cookies.

The Firebase configuration in this repository is unrelated to Supabase artist/admin authorization and must not be used for Supabase role assignment.

## Supabase admin authentication

Artist and admin accounts use Supabase Auth. Admin access requires the account's `app_metadata.role` to equal `admin`. Set that role in the Supabase SQL Editor, then sign out and sign in again so the role is included in a fresh session.

The admin login route verifies the password through Supabase and checks the role on the server. The `/admin` proxy also checks the server-verified role before allowing access. Do not put an admin password or an admin email in `.env.local`.

## Supabase artist submissions

1. For a fresh Supabase project, apply `supabase/migrations/20270101171052_artist_music_submissions.sql`.
2. For a project where the original migration was already applied, apply `supabase/migrations/20270101192332_fix_supabase_storage_integration.sql`. Do not apply the original table-creation migration again.
2. In Storage, create or confirm the private `artist-upload` bucket. The migration configures 100 MiB and the supported audio/image MIME types.
3. Set `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`.
4. Set `SUPABASE_SERVICE_ROLE_KEY` only in server-side deployment configuration. It is used by `/api/music/signed-url` and failed-upload cleanup and must never be sent to browser code.
5. Assign trusted admins through `auth.users.raw_app_meta_data` as documented in the migration review workflow.

Artist audio is stored at `submissions/{authenticated_user_id}/{unique_filename}` and cover art at `covers/{authenticated_user_id}/{unique_filename}`. Supabase RLS limits artists to their own files and database submissions. Signed URLs are short-lived. Public catalog metadata comes from approved submissions only.

## Demo flows

- Create an artist demo account from **Sign Up** or use the artist demo button.
- Loop team members can sign in at `/admin/login`. Admin credentials are checked server-side; direct `/admin` routes require a valid session.
- Real artist submissions save song metadata in Supabase, MP3/WAV/FLAC audio in `submissions/{user_id}/{unique_filename}`, and JPG/PNG cover art in `covers/{user_id}/{unique_filename}`. Pending submissions are private and must not appear in the public catalog.

Artist demo authentication and data remain browser-local. Supabase authentication is used for real artist/admin accounts. Admin access should use a dedicated account and a strong unique password.
