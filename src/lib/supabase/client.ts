
import { createBrowserClient } from '@supabase/ssr'
import { isSupabaseConfigured } from './config'

export const supabase = isSupabaseConfigured()
  ? createBrowserClient(
      process.env.NEXT_PUBLIC_SUPABASE_URL!,
      process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    )
  : null
