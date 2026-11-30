import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL
const key = import.meta.env.VITE_SUPABASE_ANON_KEY
export const supabase = url && key ? createClient(url, key, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } }) : null
export const pushConfigured = Boolean(supabase && import.meta.env.VITE_VAPID_PUBLIC_KEY)

export function decodeVapidKey(value) {
  const base = value.replace(/-/g, '+').replace(/_/g, '/')
  const raw = atob(base.padEnd(base.length + (4 - base.length % 4) % 4, '='))
  return Uint8Array.from(raw, char => char.charCodeAt(0))
}

export async function callPushFunction(payload) {
  if (!supabase) throw new Error('Supabase yapılandırması bulunamadı.')
  const { data, error } = await supabase.functions.invoke('push-event', { body: payload })
  if (error) throw error
  return data
}
