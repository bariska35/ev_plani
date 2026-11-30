import { createClient } from 'npm:@supabase/supabase-js@2'
import webpush from 'npm:web-push@3.6.7'

const cors = {
  'Access-Control-Allow-Origin': Deno.env.get('APP_ORIGIN') || '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)
  const authorization = req.headers.get('Authorization')
  const token = authorization?.replace(/^Bearer\s+/i, '')
  if (!token) return json({ error: 'Authentication required' }, 401)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')!
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') || Deno.env.get('SUPABASE_PUBLISHABLE_KEY')!
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  const publicKey = Deno.env.get('VAPID_PUBLIC_KEY')!
  const privateKey = Deno.env.get('VAPID_PRIVATE_KEY')!
  const subject = Deno.env.get('VAPID_SUBJECT') || 'mailto:admin@evplani.app'
  if (!supabaseUrl || !anonKey || !serviceKey || !publicKey || !privateKey) return json({ error: 'Push backend secrets are not configured' }, 503)

  const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: `Bearer ${token}` } }, auth: { persistSession: false } })
  const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } })
  const { data: { user }, error: authError } = await userClient.auth.getUser(token)
  if (authError || !user) return json({ error: 'Invalid session' }, 401)

  try {
    const body = await req.json()
    if (body.type === 'subscribe') {
      const endpoint = body.subscription?.endpoint
      if (typeof endpoint !== 'string' || !endpoint.startsWith('https://') || !body.subscription?.keys?.p256dh || !body.subscription?.keys?.auth) return json({ error: 'Invalid push subscription' }, 400)
      const { data: existing } = await admin.from('push_subscriptions').select('user_id').eq('endpoint', endpoint).maybeSingle()
      if (existing && existing.user_id !== user.id) return json({ error: 'This push endpoint is already linked to another account' }, 409)
      const { error } = await admin.from('push_subscriptions').upsert({ user_id: user.id, endpoint, subscription: body.subscription, updated_at: new Date().toISOString() }, { onConflict: 'endpoint' })
      if (error) throw error
      return json({ ok: true })
    }
    if (body.type === 'unsubscribe') {
      if (typeof body.endpoint !== 'string') return json({ error: 'Endpoint required' }, 400)
      const { error } = await admin.from('push_subscriptions').delete().eq('user_id', user.id).eq('endpoint', body.endpoint)
      if (error) throw error
      return json({ ok: true })
    }
    if (!['plan_created', 'plan_updated', 'plan_approved'].includes(body.type) || typeof body.planId !== 'string') return json({ error: 'Unsupported event' }, 400)

    const { data: plan, error: planError } = await userClient.from('daily_plans').select('id,household_id,plan_date,status,meal,return_time,note,created_by,updated_by,approval_status,approved_by').eq('id', body.planId).single()
    if (planError || !plan) return json({ error: 'Plan not found or access denied' }, 404)
    const actorId = body.type === 'plan_approved' ? plan.approved_by : plan.updated_by
    if (actorId !== user.id) return json({ error: 'Event actor does not match the authenticated user' }, 403)
    const { data: actor } = await userClient.from('household_members').select('display_name').eq('household_id', plan.household_id).eq('user_id', user.id).single()
    const expectedActor = body.type === 'plan_approved' ? 'Fatoş' : 'Barış'
    if (actor?.display_name !== expectedActor) return json({ error: `Only ${expectedActor} may submit this event` }, 403)
    if (body.type === 'plan_approved' && plan.approval_status !== 'approved') return json({ error: 'Plan is not approved' }, 409)

    const recipientName = body.type === 'plan_approved' ? 'Barış' : 'Fatoş'
    const { data: recipients, error: memberError } = await admin.from('household_members').select('user_id').eq('household_id', plan.household_id).eq('display_name', recipientName)
    if (memberError) throw memberError
    const recipientIds = (recipients || []).map((item: { user_id: string }) => item.user_id)
    if (!recipientIds.length) return json({ ok: true, sent: 0, reason: 'Recipient is not linked to this household yet' })
    const { data: subscriptions, error: subscriptionError } = await admin.from('push_subscriptions').select('endpoint,subscription').in('user_id', recipientIds)
    if (subscriptionError) throw subscriptionError
    if (!subscriptions?.length) return json({ ok: true, sent: 0, reason: 'Recipient has no active push subscriptions' })

    webpush.setVapidDetails(subject, publicKey, privateKey)
    const date = new Date(`${plan.plan_date}T12:00:00`).toLocaleDateString('tr-TR', { weekday: 'long', day: 'numeric', month: 'long' })
    const status = ({ home: 'Evdeyim', out: 'Dışarıdayım', unsure: 'Belli Değil' } as Record<string, string>)[plan.status] || plan.status
    const title = body.type === 'plan_approved' ? 'Planınız onaylandı' : body.type === 'plan_updated' ? 'Plan değiştirildi' : 'Yeni günlük plan'
    const bodyText = body.type === 'plan_approved' ? `Fatoş, ${date} planını onayladı.` : `${date}: ${status}${plan.return_time ? ` · Eve dönüş ${String(plan.return_time).slice(0, 5)}` : ''}${plan.note ? ` · ${plan.note}` : ''}`
    const payload = JSON.stringify({ title, body: bodyText, url: '/', tag: `plan-${plan.id}` })
    const results = await Promise.allSettled(subscriptions.map(async (item: { endpoint: string; subscription: webpush.PushSubscription }) => {
      try { await webpush.sendNotification(item.subscription, payload) }
      catch (error: unknown) {
        const statusCode = (error as { statusCode?: number })?.statusCode
        if (statusCode === 404 || statusCode === 410) await admin.from('push_subscriptions').delete().eq('endpoint', item.endpoint)
        throw error
      }
    }))
    const sent = results.filter(item => item.status === 'fulfilled').length
    if (!sent) return json({ error: 'All push deliveries failed' }, 502)
    return json({ ok: true, sent })
  } catch (error) {
    console.error('push-event error', error)
    return json({ error: error instanceof Error ? error.message : 'Unexpected server error' }, 500)
  }
})
