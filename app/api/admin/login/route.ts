import { NextResponse, type NextRequest } from 'next/server';
import { createSupabaseServerClient } from '../../../../src/lib/supabase/server';
import { isSupabaseConfigured, SUPABASE_CONFIGURATION_MESSAGE } from '../../../../src/lib/supabase/config';

export async function POST(request: NextRequest) {
  if (!isSupabaseConfigured()) {
    return NextResponse.json({ error: SUPABASE_CONFIGURATION_MESSAGE }, { status: 503 });
  }

  let credentials: unknown;
  try {
    credentials = await request.json();
  } catch {
    return NextResponse.json({ error: 'Enter your email and password.' }, { status: 400 });
  }

  if (typeof credentials !== 'object' || credentials === null || !('email' in credentials) || !('password' in credentials) || typeof credentials.email !== 'string' || typeof credentials.password !== 'string') {
    return NextResponse.json({ error: 'Enter your email and password.' }, { status: 400 });
  }

  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.auth.signInWithPassword({
    email: credentials.email.trim(),
    password: credentials.password,
  });

  if (error || !data.user) {
    return NextResponse.json({ error: 'Email or password is incorrect.' }, { status: 401 });
  }

  if (data.user.app_metadata?.role !== 'admin') {
    await supabase.auth.signOut();
    return NextResponse.json({ error: 'This account does not have admin access.' }, { status: 403 });
  }

  const response = NextResponse.json({ authenticated: true, email: data.user.email });
  response.headers.set('Cache-Control', 'no-store');
  return response;
}
