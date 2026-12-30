# Loop Music

A responsive Next.js portal for artists and the Loop team. Artist demo accounts and uploads are browser-local; uploaded audio files are saved in IndexedDB.

## Run locally

1. Install Node.js 20.9 or newer.
2. Install dependencies with `npm install`.
3. Copy `.env.example` to `.env.local`. Supabase credentials are only needed for real artist/admin authentication; the local demo flows work without them. To enable Supabase authentication, set `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` to your Supabase project's values.
4. Start the app with `npm run dev` and open the local address it prints.
5. Check a production build with `npm run build`.

The local `.env.local` contains private development credentials and must never be committed. Configure the same environment variables in the deployment environment before enabling admin access there. Supabase manages the authentication cookies.

To grant a Firebase custom `admin` claim to an existing Firebase Auth user, set `ADMIN_EMAIL` in your shell or another private environment source and add the Firebase service-account values shown in `.env.example`, then run `node scripts/make-admin.mjs`. Keep the service-account private key secret.

## Supabase admin authentication

Artist and admin accounts use Supabase Auth. Admin access requires the account's `app_metadata.role` to equal `admin`. Set that role in the Supabase SQL Editor, then sign out and sign in again so the role is included in a fresh session.

The admin login route verifies the password through Supabase and checks the role on the server. The `/admin` proxy also checks the server-verified role before allowing access. Do not put an admin password or an admin email in `.env.local`.

## Demo flows

- Create an artist demo account from **Sign Up** or use the artist demo button.
- Loop team members can sign in at `/admin/login`. Admin credentials are checked server-side; direct `/admin` routes require a valid session.
- The artist upload form saves the song title, artist, optional featured artists and release date, genre, JPG/PNG cover art, and MP3/WAV/FLAC audio (up to 100 MB) in this browser. Song metadata is stored in localStorage and media files in IndexedDB.

Artist demo authentication and data are browser-local. Supabase authentication is used for real artist and admin accounts. Admin access should use a dedicated account, a strong unique password, and rate limiting before production use.
