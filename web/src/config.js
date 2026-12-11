// Public values only. The publishable (anon) key is designed to be shipped to browsers:
// every table is protected by Row Level Security and every change goes through
// database functions that check the user's role.
// On our own server the build gets them from GitHub (vars SITE_DOMAIN / SERVER_ANON_KEY → VITE_*);
// without them the build keeps pointing at the Supabase cloud project.
export const SUPABASE_URL =
  import.meta.env.VITE_SUPABASE_URL || 'https://bgabkydrmvzsstwozwnz.supabase.co'
export const SUPABASE_PUBLISHABLE_KEY =
  import.meta.env.VITE_SUPABASE_KEY || 'sb_publishable_eECi0s6j-JrumbBdJIu6jQ_2tEdQKHJ'
