import { NextResponse, type NextRequest } from 'next/server';
import { createClient } from '@supabase/supabase-js';

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export async function GET(request: NextRequest) {
  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const submissionId = request.nextUrl.searchParams.get('id');

  if (!supabaseUrl || !serviceRoleKey) {
    return NextResponse.json(
      { error: 'Secure playback is not configured.' },
      { status: 503, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  if (!submissionId || !UUID_PATTERN.test(submissionId)) {
    return NextResponse.json(
      { error: 'A valid submission ID is required.' },
      { status: 400, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
    },
  });

  const { data, error } = await supabase
    .from('artist_music_submissions')
    .select('audio_path,cover_art_path,status')
    .eq('id', submissionId)
    .eq('status', 'approved')
    .maybeSingle();

  if (error || !data) {
    return NextResponse.json(
      { error: 'Approved music was not found.' },
      { status: 404, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  const [audioResult, coverResult] = await Promise.all([
    supabase.storage
      .from('artist-upload')
      .createSignedUrl(data.audio_path, 60),
    supabase.storage
      .from('artist-upload')
      .createSignedUrl(data.cover_art_path, 60),
  ]);

  if (audioResult.error || !audioResult.data.signedUrl) {
    return NextResponse.json(
      { error: 'The secure audio link could not be created.' },
      { status: 503, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  return NextResponse.json({
    audioUrl: audioResult.data.signedUrl,
    coverArtUrl: coverResult.error ? null : coverResult.data.signedUrl,
  }, {
    headers: {
      'Cache-Control': 'no-store',
    },
  });
}
