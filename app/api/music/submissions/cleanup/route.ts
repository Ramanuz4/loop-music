import { NextResponse, type NextRequest } from 'next/server';
import { createClient } from '@supabase/supabase-js';
import { createSupabaseServerClient } from '../../../../../src/lib/supabase/server';

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type CleanupRequest = {
  submissionId?: unknown;
};

type SupabaseErrorDetails = {
  code?: string;
  message?: string;
  details?: string;
  hint?: string;
};

function logCleanupDiagnostic(
  stage: string,
  submissionId: string,
  error: SupabaseErrorDetails,
  rpcName?: string,
) {
  console.error('Music submission cleanup diagnostic', {
    stage,
    submissionId,
    rpcName,
    code: error.code ?? 'unknown',
    message: error.message ?? 'unknown',
    details: error.details ?? null,
    hint: error.hint ?? null,
  });
}

export async function POST(request: NextRequest) {
  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

  if (!supabaseUrl || !serviceRoleKey) {
    return NextResponse.json(
      { error: 'Automatic upload cleanup is not configured.' },
      { status: 503, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  let body: CleanupRequest;
  try {
    body = await request.json() as CleanupRequest;
  } catch {
    return NextResponse.json(
      { error: 'A submission ID is required.' },
      { status: 400, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  const submissionId = body.submissionId;
  if (typeof submissionId !== 'string' || !UUID_PATTERN.test(submissionId)) {
    return NextResponse.json(
      { error: 'A valid submission ID is required.' },
      { status: 400, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  const userClient = await createSupabaseServerClient();
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) {
    return NextResponse.json(
      { error: 'Authentication required.' },
      { status: 401, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
    },
  });

  const { data: cleanupRows, error: cleanupError } = await userClient.rpc(
    'request_failed_artist_music_submission_cleanup',
    { p_submission_id: submissionId },
  );

  if (cleanupError || !cleanupRows?.length) {
    logCleanupDiagnostic(
      'request cleanup RPC',
      submissionId,
      cleanupError ?? {
        code: 'pending_submission_not_found',
        message: 'The cleanup RPC returned no rows.',
      },
      'request_failed_artist_music_submission_cleanup',
    );
    return NextResponse.json(
      { error: 'The pending upload record could not be cleaned up.' },
      { status: 409, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  const submission = cleanupRows[0] as {
    audio_path: string;
    cover_art_path: string;
  };

  let storageError: SupabaseErrorDetails | null = null;
  for (let attempt = 0; attempt < 3; attempt += 1) {
    const result = await adminClient.storage
      .from('artist-upload')
      .remove([submission.audio_path, submission.cover_art_path]);
    storageError = result.error;
    if (!storageError) break;

    logCleanupDiagnostic(
      'Storage audio deletion',
      submissionId,
      storageError,
    );
    logCleanupDiagnostic(
      'Storage cover deletion',
      submissionId,
      storageError,
    );

    if (attempt < 2) {
      await new Promise((resolve) => setTimeout(resolve, 250 * (attempt + 1)));
    }
  }

  if (storageError) {
    const { error: failedFinalizeError } = await userClient.rpc('finalize_failed_artist_music_submission_cleanup', {
      p_submission_id: submissionId,
      p_cleanup_succeeded: false,
      p_error: 'storage_remove_failed',
    });
    if (failedFinalizeError) {
      logCleanupDiagnostic(
        'finalize cleanup RPC',
        submissionId,
        failedFinalizeError,
        'finalize_failed_artist_music_submission_cleanup',
      );
    }
    return NextResponse.json(
      {
        error: 'Uploaded files could not be cleaned up. The cleanup request is retained for retry.',
      },
      { status: 503, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  const { error: finalizeError } = await userClient.rpc(
    'finalize_failed_artist_music_submission_cleanup',
    {
      p_submission_id: submissionId,
      p_cleanup_succeeded: true,
      p_error: null,
    },
  );

  if (finalizeError) {
    logCleanupDiagnostic(
      'finalize cleanup RPC',
      submissionId,
      finalizeError,
      'finalize_failed_artist_music_submission_cleanup',
    );
    return NextResponse.json(
      {
        error: 'Files were removed, but the submission cleanup could not be finalized.',
      },
      { status: 500, headers: { 'Cache-Control': 'no-store' } },
    );
  }

  return NextResponse.json(
    { cleaned: true },
    { headers: { 'Cache-Control': 'no-store' } },
  );
}
