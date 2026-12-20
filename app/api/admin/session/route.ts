import { NextResponse, type NextRequest } from 'next/server';
import { createSupabaseServerClient } from '../../../../src/lib/supabase/server';
import { isSupabaseConfigured, SUPABASE_CONFIGURATION_MESSAGE } from '../../../../src/lib/supabase/config';

export async function GET(_request: NextRequest) {
  if (!isSupabaseConfigured()) {
    return NextResponse.json({ error: SUPABASE_CONFIGURATION_MESSAGE }, { status: 503 });
  }

  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.auth.getUser();
  const user = data.user;
  const authenticated = !error && user?.app_metadata?.role === 'admin';
  const response = NextResponse.json(
    authenticated ? { authenticated, email: user.email } : { authenticated },
    { status: authenticated ? 200 : 401 },
  );
  response.headers.set('Cache-Control', 'no-store');
  return response;
}

export async function DELETE() {
  if (!isSupabaseConfigured()) {
    return NextResponse.json({ error: SUPABASE_CONFIGURATION_MESSAGE }, { status: 503 });
  }

  const supabase = await createSupabaseServerClient();
  await supabase.auth.signOut();
  const response = NextResponse.json({ authenticated: false });
  response.headers.set('Cache-Control', 'no-store');
  return response;
}
