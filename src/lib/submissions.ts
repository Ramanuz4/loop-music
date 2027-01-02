import { supabase } from './supabase/client';

export type SubmissionStatus = 'pending' | 'processing' | 'approved' | 'rejected';

type SubmissionRow = {
  id: string;
  artist_id: string;
  song_title: string;
  artist_name: string;
  genre: string;
  featured_artists: string | null;
  release_date: string | null;
  description: string;
  audio_path: string;
  cover_art_path: string;
  submission_date: string;
  status: SubmissionStatus;
  rejection_reason: string | null;
  reviewed_at: string | null;
  processing_started_at: string | null;
  admin_review_notes: string | null;
  approved_at: string | null;
  rejected_at: string | null;
};

type UploadSubmissionInput = {
  title: string;
  artistName: string;
  genre: string;
  featuredArtists: string;
  releaseDate: string | null;
  description: string;
  audioFile: File;
  coverArtFile: File;
};

type Track = {
  id: string | number;
  title: string;
  creator: string;
  category: string;
  bpm: number;
  key: string;
  price: string;
  color: string;
  tag: string;
  bars: number[];
  audioAvailable?: boolean;
  featuredArtists?: string;
  releaseDate?: string;
  coverArtAvailable?: boolean;
  status?: SubmissionStatus;
  description?: string;
  rejectionReason?: string;
  adminReviewNotes?: string;
  submissionDate?: string;
  processingStartedAt?: string;
  reviewedAt?: string;
  approvedAt?: string;
  rejectedAt?: string;
  audioPath?: string;
  coverArtPath?: string;
  publicApproved?: boolean;
};

export type ReviewHistoryRow = {
  id: string;
  submission_id: string;
  reviewer_id: string;
  from_status: SubmissionStatus;
  to_status: SubmissionStatus;
  rejection_reason: string | null;
  admin_notes: string | null;
  created_at: string;
};

const BUCKET = 'artist-upload';
const AUDIO_TYPES = new Set([
  'audio/mpeg',
  'audio/mp3',
  'audio/wav',
  'audio/wave',
  'audio/x-wav',
  'audio/vnd.wave',
  'audio/flac',
  'audio/x-flac',
]);
const COVER_ART_TYPES = new Set(['image/jpeg', 'image/jpg', 'image/png']);
const MAX_AUDIO_SIZE = 100 * 1024 * 1024;
const MAX_COVER_ART_SIZE = 10 * 1024 * 1024;

function requireClient() {
  if (!supabase) throw new Error('Supabase is not configured.');
  return supabase;
}

function extensionFor(file: File) {
  const extension = file.name.split('.').pop()?.toLowerCase();
  return extension || '';
}

function uniqueFilename(file: File) {
  const extension = extensionFor(file);
  return `${crypto.randomUUID()}${extension ? `.${extension}` : ''}`;
}

function validateUploadInput(input: UploadSubmissionInput) {
  if (!input.title.trim() || !input.artistName.trim() || !input.genre.trim()) {
    throw new Error('Song title, artist name, and genre are required.');
  }

  const audioExtension = extensionFor(input.audioFile);
  const coverExtension = extensionFor(input.coverArtFile);
  const audioType = input.audioFile.type.toLowerCase();
  const coverType = input.coverArtFile.type.toLowerCase();

  if (
    !['mp3', 'wav', 'flac'].includes(audioExtension)
    || !AUDIO_TYPES.has(audioType)
  ) {
    throw new Error('Choose a valid MP3, WAV, or FLAC audio file.');
  }

  if (
    !['jpg', 'jpeg', 'png'].includes(coverExtension)
    || !COVER_ART_TYPES.has(coverType)
  ) {
    throw new Error('Choose a valid JPG or PNG cover image.');
  }

  if (input.audioFile.size <= 0 || input.audioFile.size > MAX_AUDIO_SIZE) {
    throw new Error('Audio files must be between 1 byte and 100 MB.');
  }

  if (input.coverArtFile.size <= 0 || input.coverArtFile.size > MAX_COVER_ART_SIZE) {
    throw new Error('Cover art must be between 1 byte and 10 MB.');
  }
}

async function hasExpectedFileSignature(file: File, kind: 'audio' | 'cover') {
  const header = new Uint8Array(await file.slice(0, 12).arrayBuffer());

  if (kind === 'cover') {
    const isPng =
      header[0] === 0x89
      && header[1] === 0x50
      && header[2] === 0x4e
      && header[3] === 0x47
      && header[4] === 0x0d
      && header[5] === 0x0a
      && header[6] === 0x1a
      && header[7] === 0x0a;
    const isJpeg =
      header[0] === 0xff
      && header[1] === 0xd8
      && header[2] === 0xff;
    return isPng || isJpeg;
  }

  const isMp3 =
    (header[0] === 0x49 && header[1] === 0x44 && header[2] === 0x33)
    || (header[0] === 0xff && (header[1] & 0xe0) === 0xe0);
  const isFlac =
    header[0] === 0x66
    && header[1] === 0x4c
    && header[2] === 0x61
    && header[3] === 0x43;
  const isWav =
    header[0] === 0x52
    && header[1] === 0x49
    && header[2] === 0x46
    && header[3] === 0x46
    && header[8] === 0x57
    && header[9] === 0x41
    && header[10] === 0x56
    && header[11] === 0x45;

  return isMp3 || isFlac || isWav;
}

function trackFromRow(row: SubmissionRow): Track {
  const seed = row.song_title.length + row.genre.length;
  return {
    id: row.id,
    title: row.song_title,
    creator: row.artist_name,
    category: row.genre,
    bpm: 90,
    key: '',
    price: '$10',
    color: ['sage', 'peach', 'blue', 'lavender'][seed % 4],
    tag:
      row.status === 'approved'
        ? 'APPROVED'
        : row.status === 'rejected'
          ? 'REJECTED'
          : row.status === 'processing'
            ? 'PROCESSING'
            : 'PENDING',
    bars: Array.from({ length: 24 }, (_, index) => 18 + ((index * 19 + seed) % 30)),
    audioAvailable: true,
    featuredArtists: row.featured_artists ?? '',
    releaseDate: row.release_date ?? '',
    coverArtAvailable: true,
    status: row.status,
    description: row.description,
    rejectionReason: row.rejection_reason ?? '',
    adminReviewNotes: row.admin_review_notes ?? '',
    submissionDate: row.submission_date,
    processingStartedAt: row.processing_started_at ?? '',
    reviewedAt: row.reviewed_at ?? '',
    approvedAt: row.approved_at ?? '',
    rejectedAt: row.rejected_at ?? '',
    audioPath: row.audio_path,
    coverArtPath: row.cover_art_path,
  };
}

export function mapSubmission(row: SubmissionRow) {
  return trackFromRow(row);
}

export async function fetchSubmissions(admin: boolean): Promise<Track[]> {
  const client = requireClient();
  let query = client
    .from('artist_music_submissions')
    .select('*')
    .order('submission_date', { ascending: false });

  if (!admin) {
    const { data: userData, error: userError } = await client.auth.getUser();
    if (userError || !userData.user) throw new Error('Sign in again before loading submissions.');
    query = query.eq('artist_id', userData.user.id);
  }

  const { data, error } = await query;
  if (error) throw new Error(error.message);
  return (data as SubmissionRow[]).map(trackFromRow);
}

export async function fetchReviewHistory(): Promise<ReviewHistoryRow[]> {
  const client = requireClient();
  const { data, error } = await client
    .from('artist_music_submission_reviews')
    .select('*')
    .order('created_at', { ascending: false });
  if (error) throw new Error(error.message);
  return data as ReviewHistoryRow[];
}

export async function fetchApprovedPublicSubmissions(): Promise<Track[]> {
  const client = requireClient();
  const { data, error } = await client
    .from('approved_artist_music_catalog')
    .select('id,song_title,artist_name,genre,featured_artists,release_date,description,approved_at')
    .order('approved_at', { ascending: false });

  if (error) throw new Error(error.message);

  return ((data ?? []) as Array<{
    id: string;
    song_title: string;
    artist_name: string;
    genre: string;
    featured_artists: string | null;
    release_date: string | null;
    description: string;
  }>).map((row) => ({
    id: row.id,
    title: row.song_title,
    creator: row.artist_name,
    category: row.genre,
    bpm: 90,
    key: '',
    price: '$10',
    color: ['sage', 'peach', 'blue', 'lavender'][row.song_title.length % 4],
    tag: 'APPROVED',
    bars: Array.from({ length: 24 }, (_, index) => 18 + ((index * 19 + row.song_title.length) % 30)),
    audioAvailable: true,
    featuredArtists: row.featured_artists ?? '',
    releaseDate: row.release_date ?? '',
    status: 'approved',
    publicApproved: true,
  }));
}

export async function createSignedUrl(path: string, expiresIn = 300) {
  const client = requireClient();
  const { data, error } = await client.storage
    .from(BUCKET)
    .createSignedUrl(path, expiresIn);
  if (error) throw new Error(error.message);
  return data.signedUrl;
}

export async function uploadSubmission(input: UploadSubmissionInput) {
  const client = requireClient();
  validateUploadInput(input);

  const [validAudioSignature, validCoverSignature] = await Promise.all([
    hasExpectedFileSignature(input.audioFile, 'audio'),
    hasExpectedFileSignature(input.coverArtFile, 'cover'),
  ]);
  if (!validAudioSignature) {
    throw new Error('The audio file content does not match MP3, WAV, or FLAC.');
  }
  if (!validCoverSignature) {
    throw new Error('The cover-art file content does not match JPG or PNG.');
  }

  const { data: userData, error: userError } = await client.auth.getUser();
  if (userError || !userData.user) throw new Error('Sign in again before submitting a song.');

  const userId = userData.user.id;
  const submissionId = crypto.randomUUID();
  const audioPath = `submissions/${userId}/${uniqueFilename(input.audioFile)}`;
  const coverArtPath = `covers/${userId}/${uniqueFilename(input.coverArtFile)}`;

  const { error: insertError } = await client
    .from('artist_music_submissions')
    .insert({
      id: submissionId,
      artist_id: userId,
      song_title: input.title,
      artist_name: input.artistName,
      genre: input.genre,
      featured_artists: input.featuredArtists || null,
      release_date: input.releaseDate,
      description: input.description,
      audio_path: audioPath,
      cover_art_path: coverArtPath,
    })
    .select('id')
    .single();

  if (insertError) throw new Error(insertError.message);

  try {
    const { error: audioError } = await client.storage.from(BUCKET).upload(audioPath, input.audioFile, {
      cacheControl: '3600',
      contentType: input.audioFile.type,
      upsert: false,
    });
    if (audioError) throw new Error(audioError.message);
    const { error: coverError } = await client.storage.from(BUCKET).upload(coverArtPath, input.coverArtFile, {
      cacheControl: '3600',
      contentType: input.coverArtFile.type,
      upsert: false,
    });
    if (coverError) throw new Error(coverError.message);

    return { submissionId, audioPath, coverArtPath };
  } catch (error) {
    const cleanupResponse = await fetch('/api/music/submissions/cleanup', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ submissionId }),
    });

    if (!cleanupResponse.ok) {
      throw new Error(
        `Upload failed and automatic cleanup did not complete. Submission reference: ${submissionId}. Please contact support.`,
      );
    }

    throw error instanceof Error
      ? error
      : new Error('The upload failed. Please try again.');
  }
}

export async function reviewSubmission(
  submissionId: string,
  status: Extract<SubmissionStatus, 'processing' | 'approved' | 'rejected'>,
  rejectionReason?: string,
  adminNotes?: string,
) {
  const client = requireClient();
  const { error } = await client.rpc('review_artist_music_submission', {
    p_submission_id: submissionId,
    p_status: status,
    p_rejection_reason: rejectionReason ?? null,
    p_admin_notes: adminNotes ?? null,
  });
  if (error) throw new Error(error.message);
}
