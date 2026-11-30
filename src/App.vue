<script setup>
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { callPushFunction, decodeVapidKey, pushConfigured, supabase } from './supabase'

const daysTR = ['Pazartesi','Salı','Çarşamba','Perşembe','Cuma','Cumartesi','Pazar']
const statusNames = { home: 'Evdeyim', out: 'Dışarıdayım', unsure: 'Belli Değil' }
const mealNames = { home: 'Evde yemek yiyeceğim', out: 'Dışarıda yemek yiyeceğim', none: 'Yemek planım yok' }
const weekStart = ref(mondayOf(new Date()))
const weekKey = computed(() => dateKey(weekStart.value))
const weeks = ref(JSON.parse(localStorage.getItem('evplani-weeks') || '{}'))
const activeTab = ref('plan')
const view = ref('home')
const selectedDay = ref(0)
const pending = ref(true)
const toast = ref('')
const notifications = ref(JSON.parse(localStorage.getItem('evplani-notifications') || '[]'))
const history = ref(JSON.parse(localStorage.getItem('evplani-history') || '[]'))
const profile = ref(JSON.parse(localStorage.getItem('evplani-profile') || '{"name":"Barış"}'))
const form = ref(emptyPlan())
const session = ref(null)
const authReady = ref(false)
const authEmail = ref('')
const authPassword = ref('')
const authName = ref('Barış')
const authError = ref('')
const authBusy = ref(false)
const householdId = ref(null)
const realtimeChannel = ref(null)
const installPrompt = ref(null)
const installed = ref(false)
const pushState = ref('')
let authListener

const configured = Boolean(supabase)
const isIOS = /iphone|ipad|ipod/i.test(navigator.userAgent)
const isStandalone = window.matchMedia('(display-mode: standalone)').matches || window.navigator.standalone === true

function mondayOf(d) { const x = new Date(d); x.setHours(0,0,0,0); x.setDate(x.getDate() - (x.getDay()+6)%7); return x }
function dateKey(d) { return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}` }
function emptyPlan() { return { status:'', meal:'', time:'', note:'', approved:false } }
const currentDays = computed(() => daysTR.map((name,i) => { const date=new Date(weekStart.value); date.setDate(date.getDate()+i); const plan=weeks.value[weekKey.value]?.[i] || emptyPlan(); return {name,date,plan} }))
const plannedCount = computed(() => currentDays.value.filter(x=>x.plan.status).length)
const weekLabel = computed(() => { const a=currentDays.value[0].date,b=currentDays.value[6].date; const fmt=d=>`${d.getDate()} ${d.toLocaleDateString('tr-TR',{month:'long'})}`; return `${fmt(a)} – ${fmt(b)} ${b.getFullYear()}` })
const dateLabel = computed(() => currentDays.value[selectedDay.value].date.toLocaleDateString('tr-TR',{weekday:'long',day:'numeric',month:'long',year:'numeric'}))
const pendingDay = computed(() => currentDays.value.find(x=>x.plan.status && !x.plan.approved))
watch([weeks,notifications,history,profile],()=>{ localStorage.setItem('evplani-weeks',JSON.stringify(weeks.value)); localStorage.setItem('evplani-notifications',JSON.stringify(notifications.value)); localStorage.setItem('evplani-history',JSON.stringify(history.value)); localStorage.setItem('evplani-profile',JSON.stringify(profile.value)) },{deep:true})
function openDay(i) { if(session.value&&profile.value.name!=='Barış'){toast.value='Planları Barış düzenler; Fatoş onay verir.';setTimeout(()=>toast.value='',2600);return} selectedDay.value=i; const p=weeks.value[weekKey.value]?.[i] || emptyPlan(); form.value={...emptyPlan(),...p}; view.value='edit' }
function notify(message) { notifications.value.unshift({message,when:new Date().toLocaleString('tr-TR')}); toast.value=message; setTimeout(()=>toast.value='',2800) }
function savePlan() {
  if (!form.value.status) { toast.value='Lütfen günlük durumunuzu seçin.'; setTimeout(()=>toast.value='',2500); return }
  const prior=weeks.value[weekKey.value]?.[selectedDay.value]
  const changed=prior && JSON.stringify([prior.status,prior.meal,prior.time,prior.note])!==JSON.stringify([form.value.status,form.value.meal,form.value.time,form.value.note])
  const saved={...form.value,approved:false,updatedAt:new Date().toISOString()}
  if (!weeks.value[weekKey.value]) weeks.value[weekKey.value]={}
  weeks.value[weekKey.value][selectedDay.value]=saved
  if (session.value && supabase && householdId.value) {
    const date=dateKey(currentDays.value[selectedDay.value].date)
    void saveRemotePlan(date,saved,prior)
  }
  history.value.unshift({day:dateLabel.value,action:changed?'Plan güncellendi':'Plan oluşturuldu',details:`${statusNames[saved.status]}${saved.time?' · '+saved.time:''}`,when:new Date().toLocaleString('tr-TR')})
  notify(changed ? 'Plan değişikliği Fatoş’a iletildi.' : 'Yeni plan Fatoş’un onayına gönderildi.')
  view.value='home'
}
function approve() { if(!pendingDay.value)return; const i=currentDays.value.indexOf(pendingDay.value); weeks.value[weekKey.value][i]={...pendingDay.value.plan,approved:true}; if(session.value&&supabase) void approveRemote(currentDays.value[i].date,pendingDay.value.plan); history.value.unshift({day:pendingDay.value.name,action:'Plan Fatoş tarafından onaylandı',details:statusNames[pendingDay.value.plan.status],when:new Date().toLocaleString('tr-TR')}); notify('Plan onaylandı.'); }
function shiftWeek(n) { weekStart.value=new Date(weekStart.value); weekStart.value.setDate(weekStart.value.getDate()+n*7); view.value='home' }
function setTab(tab) { activeTab.value=tab; view.value=tab==='plan'?'home':tab;if(tab==='history'&&session.value)void loadRemoteHistory() }

function explainError(error) { return error?.message || 'İşlem tamamlanamadı.' }
async function authenticate(mode='login') {
  if(!supabase)return
  authBusy.value=true; authError.value=''
  try {
    const result=mode==='signup'
      ? await supabase.auth.signUp({email:authEmail.value,password:authPassword.value,options:{data:{name:authName.value}}})
      : await supabase.auth.signInWithPassword({email:authEmail.value,password:authPassword.value})
    if(result.error)throw result.error
    if(mode==='signup'&&!result.data.session)authError.value='E-posta doğrulaması gerekli. Gelen bağlantıya tıklayıp sonra giriş yapın.'
    else if(mode==='signup')authError.value='Hesap oluşturuldu. Ev üyeliği için yöneticinin SQL kurulum adımlarını tamamlaması gerekir.'
  } catch(error){authError.value=explainError(error)} finally{authBusy.value=false}
}
async function loadRemotePlans() {
  if(!supabase||!session.value||!householdId.value)return
  const start=dateKey(weekStart.value), endDate=new Date(weekStart.value); endDate.setDate(endDate.getDate()+6)
  const {data,error}=await supabase.from('daily_plans').select('*').eq('household_id',householdId.value).gte('plan_date',start).lte('plan_date',dateKey(endDate))
  if(error){toast.value='Planlar alınamadı: '+error.message;setTimeout(()=>toast.value='',4000);return}
  const mapped={}
  for(const row of data||[]){const i=currentDays.value.findIndex(x=>dateKey(x.date)===row.plan_date);if(i<0)continue;mapped[i]={status:row.status,meal:row.meal||'',time:row.return_time||'',note:row.note||'',approved:row.approval_status==='approved',planId:row.id,createdBy:row.created_by}}
  weeks.value[weekKey.value]=mapped
  if(activeTab.value==='history')await loadRemoteHistory()
}
async function loadRemoteHistory(){if(!supabase||!householdId.value)return;const {data,error}=await supabase.from('plan_history').select('action,actor_id,new_data,created_at').eq('household_id',householdId.value).order('created_at',{ascending:false}).limit(100);if(error)return;history.value=(data||[]).map(item=>({day:new Date(`${item.new_data.plan_date}T12:00:00`).toLocaleDateString('tr-TR',{weekday:'long',day:'numeric',month:'long'}),action:item.action==='created'?'Plan oluşturuldu':item.action==='approved'?'Plan onaylandı':'Plan güncellendi',details:statusNames[item.new_data.status]||'',when:new Date(item.created_at).toLocaleString('tr-TR')}))}
async function initializeSession(user) {
  authError.value=''
  session.value=user
  if(!user||!supabase){householdId.value=null;return}
  profile.value.name=user.user_metadata?.name||(user.email?.toLowerCase().includes('fatos')?'Fatoş':'Barış')
  const {data,error}=await supabase.from('household_members').select('household_id,display_name').eq('user_id',user.id).maybeSingle()
  if(error){authError.value=error.message;return}
  if(!data){householdId.value=null;authError.value='Hesabınız henüz ortak Ev Planı hanesine eklenmemiş. README kurulumundaki üyelik adımını tamamlayın.';return}
  householdId.value=data.household_id
  profile.value.name=data.display_name||profile.value.name
  await loadRemotePlans()
  if(realtimeChannel.value)supabase.removeChannel(realtimeChannel.value)
  realtimeChannel.value=supabase.channel('household-plans-'+data.household_id).on('postgres_changes',{event:'*',schema:'public',table:'daily_plans',filter:`household_id=eq.${data.household_id}`},()=>loadRemotePlans()).subscribe()
}
async function saveRemotePlan(date,plan,prior) {
  const payload={household_id:householdId.value,plan_date:date,status:plan.status,meal:plan.meal||null,return_time:plan.time||null,note:plan.note||null,updated_by:session.value.id}
  const query=prior?.planId
    ? supabase.from('daily_plans').update(payload).eq('id',prior.planId).select('id').single()
    : supabase.from('daily_plans').insert({...payload,created_by:session.value.id}).select('id').single()
  const {data,error}=await query
  if(error){toast.value='Sunucuya kaydedilemedi: '+error.message;setTimeout(()=>toast.value='',5000);return}
  const stored=weeks.value[weekKey.value]?.[selectedDay.value];if(stored)stored.planId=data.id
  try{await callPushFunction({type:prior?'plan_updated':'plan_created',planId:data.id})}catch(err){console.error(err);toast.value='Plan kaydedildi; push bildirimi gönderilemedi.';setTimeout(()=>toast.value='',4000)}
}
async function approveRemote(date,plan) {
  const {data,error}=await supabase.from('daily_plans').update({approval_status:'approved',approved_by:session.value.id,updated_by:session.value.id}).eq('household_id',householdId.value).eq('plan_date',date).select('id').single()
  if(error){toast.value='Onay kaydedilemedi: '+error.message;setTimeout(()=>toast.value='',5000);return}
  try{await callPushFunction({type:'plan_approved',planId:data.id})}catch(err){console.error(err);toast.value='Onay kaydedildi; push bildirimi gönderilemedi.';setTimeout(()=>toast.value='',4000)}
}
async function togglePush() {
  if(!pushConfigured||!session.value){pushState.value='Supabase veya VAPID public key yapılandırılmamış.';return}
  if(isIOS&&!isStandalone){pushState.value='iPhone’da önce Safari paylaşım menüsünden Ana Ekrana Ekle yapın, sonra uygulamayı açıp bildirim izni verin.';return}
  if(!('serviceWorker'in navigator)||!('PushManager'in window)||!('Notification'in window)){pushState.value='Bu tarayıcı Web Push bildirimlerini desteklemiyor.';return}
  try{
    const permission=await Notification.requestPermission()
    if(permission!=='granted'){pushState.value='Bildirim izni verilmedi.';return}
    const registration=await navigator.serviceWorker.ready
    const subscription=await registration.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:decodeVapidKey(import.meta.env.VITE_VAPID_PUBLIC_KEY)})
    const {error}=await supabase.functions.invoke('push-event',{body:{type:'subscribe',subscription:subscription.toJSON()}})
    if(error)throw error
    pushState.value='Bildirimler bu cihaz için açıldı.'
  }catch(error){pushState.value='Bildirimler açılamadı: '+explainError(error)}
}
async function logout() {
  if(!supabase)return
  try{const registration=await navigator.serviceWorker?.getRegistration();const sub=await registration?.pushManager.getSubscription();if(sub){await supabase.functions.invoke('push-event',{body:{type:'unsubscribe',endpoint:sub.endpoint}});await sub.unsubscribe()}}catch(error){console.warn('Push aboneliği kaldırılamadı',error)}
  await supabase.auth.signOut();session.value=null;householdId.value=null;weeks.value={};history.value=[];notifications.value=[]
}
function installApp(){if(installPrompt.value){installPrompt.value.prompt();installPrompt.value=null}}
onMounted(async()=>{
  window.addEventListener('beforeinstallprompt',e=>{e.preventDefault();installPrompt.value=e})
  installed.value=isStandalone
  if(supabase){const {data}=await supabase.auth.getSession();await initializeSession(data.session?.user||null);authListener=supabase.auth.onAuthStateChange((_event,next)=>{queueMicrotask(()=>initializeSession(next?.user||null))}).data.subscription}
  authReady.value=true
  if(isStandalone&&'Notification'in window)pushState.value=Notification.permission==='granted'?'Bildirim izni açık.':'Bildirim izni henüz alınmadı.'
})
onUnmounted(()=>{if(authListener)authListener.unsubscribe();if(realtimeChannel.value&&supabase)supabase.removeChannel(realtimeChannel.value)})
watch(weekKey,()=>{if(session.value)void loadRemotePlans()})
</script>

<template>
  <main class="app-shell">
    <section v-if="configured && authReady && !session" class="auth-screen"><div class="brand auth-brand"><div class="brand-mark">⌂<span>♥</span></div><div><h1>Ev Planı</h1><p>Birlikte daha düzenli <b>♥</b></p></div></div><div class="auth-card"><h2>Ortak planınıza giriş yapın</h2><p>Barış ve Fatoş kendi hesaplarıyla aynı ev planını görür.</p><label class="section-title" for="auth-email">E-posta</label><input id="auth-email" v-model="authEmail" type="email" autocomplete="username" placeholder="ornek@email.com"/><label class="section-title" for="auth-password">Şifre</label><input id="auth-password" v-model="authPassword" type="password" autocomplete="current-password" placeholder="En az 8 karakter"/><label class="section-title" for="auth-name">Yeni hesap adı</label><select id="auth-name" v-model="authName"><option>Barış</option><option>Fatoş</option></select><p v-if="authError" class="auth-error">{{ authError }}</p><button class="save-button" :disabled="authBusy" @click="authenticate('login')">{{ authBusy?'Bekleyin…':'Giriş Yap' }}</button><button class="signup-button" :disabled="authBusy" @click="authenticate('signup')">İlk kez mi? Hesap oluştur</button><p class="demo-note">Hesap oluşturduktan sonra aynı haneye eklenmeniz gerekir. Yönetici kurulum yönergeleri proje README dosyasında.</p></div></section>
    <div v-else-if="!configured || session">
    <header class="topbar" v-if="view==='home'"><div class="brand"><div class="brand-mark">⌂<span>♥</span></div><div><h1>Ev Planı</h1><p>Birlikte daha düzenli <b>♥</b></p></div></div><button class="icon-button" aria-label="Profil" @click="setTab('profile')">⚙</button></header>
    <header class="subbar" v-else><button class="back" @click="view='home';activeTab='plan'">‹</button><h2>{{ view==='edit'?'Plan Ekle / Düzenle':view==='notifications'?'Bildirimler':view==='history'?'Geçmiş':'Profil' }}</h2><span class="head-icon">{{ view==='edit'?'▦':'' }}</span></header>

    <template v-if="view==='home'">
      <div v-if="session&&!householdId" class="setup-warning">{{ authError || 'Hesabınız ortak haneye henüz bağlanmadı.' }}</div>
      <section class="week-card"><div class="calendar-icon">▦</div><div class="week-info"><strong>{{ weekLabel }}</strong><span>Bu hafta için planlarınız</span></div><span class="week-badge"><i></i>Aktif Hafta</span><button class="week-arrow prev" @click="shiftWeek(-1)" aria-label="Önceki hafta">‹</button><button class="week-arrow next" @click="shiftWeek(1)" aria-label="Sonraki hafta">›</button><div class="progress-caption">{{ plannedCount }} / 7 gün planlandı</div><div class="progress"><i :style="{width:`${plannedCount/7*100}%`}"></i></div></section>
      <div class="day-list"><button v-for="(day,i) in currentDays" :key="i" class="day-row" :class="[day.plan.status||'unset', {today:dateKey(day.date)===dateKey(new Date())}]" @click="openDay(i)"><span class="day-symbol">{{ day.plan.status==='home'?'⌂':day.plan.status==='out'?'♨':day.plan.status==='unsure'?'?':'▦' }}</span><span class="day-text"><strong>{{ day.name }}</strong><small>{{ day.plan.status ? statusNames[day.plan.status]+(day.plan.time?' · '+day.plan.time:'') : 'Henüz belirlenmedi' }}</small></span><span class="day-tag" :class="day.plan.status||'unset'">{{ day.plan.status==='home'?'Evde':day.plan.status==='out'?'Planlı':day.plan.status==='unsure'?'Belli Değil':'Bekliyor' }}</span><span class="chevron">›</span></button></div>
      <button v-if="pendingDay" class="approval-banner" @click="pending=false"><span class="bell">♟</span><span><strong>Fatoş'un onayı bekleniyor</strong><small>{{ pendingDay.name }} günü için plan henüz onaylanmadı.</small></span><span class="chevron">›</span></button>
      <section v-if="pending" class="approval-card"><div><b>Fatoş olarak mı bakıyorsunuz?</b><p>Bu cihazdaki demo görünümünde planı onaylayabilirsiniz.</p></div><button @click="approve">Onayla</button></section>
      <button class="add-plan" @click="openDay(new Date().getDay()===0?6:new Date().getDay()-1)">＋ Günlük plan ekle</button>
    </template>

    <template v-else-if="view==='edit'"><section class="edit-form"><button class="date-select" @click="selectedDay=(selectedDay+1)%7"><span class="calendar-icon">▦</span><strong>{{ dateLabel }}</strong><span class="chevron">⌄</span></button><label class="section-title">Durumunuz</label><div class="choice-grid status-grid"><button v-for="(label,key) in statusNames" :key="key" class="choice" :class="[key,{selected:form.status===key}]" @click="form.status=key"><span class="choice-icon">{{ key==='home'?'⌂':key==='out'?'♨':'?' }}</span>{{ label }}<i v-if="form.status===key" class="check">✓</i></button></div><label class="section-title">Yemek Durumu</label><div class="choice-grid meal-grid"><button v-for="(label,key) in mealNames" :key="key" class="choice meal" :class="{selected:form.meal===key}" @click="form.meal=key"><span>{{ key==='home'?'♨':key==='out'?'♧':'◉' }}</span>{{ key==='home'?'Evde yiyeceğim':key==='out'?'Dışarıda yiyeceğim':'Yemek planım yok' }}<i v-if="form.meal===key" class="check">✓</i></button></div><label class="section-title" for="time">Eve Dönüş Saati</label><div class="time-input"><span>◷</span><input id="time" type="time" v-model="form.time" aria-label="Eve dönüş saati"/><span>⌄</span></div><label class="section-title note-title" for="note">▱ &nbsp;Açıklama <small>(isteğe bağlı)</small></label><textarea id="note" v-model="form.note" maxlength="300" placeholder="Planınız hakkında kısa bir not..."></textarea><button class="save-button" @click="savePlan">✓ &nbsp; Kaydet</button><div class="summary-card"><div><span>▥</span> &nbsp;Bu Haftanın Özeti <span class="chevron">›</span></div><p>Planlanan Gün: <b>{{ plannedCount }} / 7</b><span>● {{ currentDays.filter(d=>d.plan.status==='unsure').length }} Belli Değil</span></p></div></section></template>

    <template v-else-if="view==='notifications'"><section class="content-page"><div v-if="!notifications.length" class="empty-state">Henüz bildiriminiz yok.</div><article v-for="(n,i) in notifications" :key="i" class="feed-card"><span class="feed-icon">♟</span><div><b>{{ n.message }}</b><small>{{ n.when }}</small></div></article><p class="demo-note">Bildirimler bu cihazda saklanır. Gerçek Web Push sonraki aşamada eklenecek.</p></section></template>
    <template v-else-if="view==='history'"><section class="content-page"><div v-if="!history.length" class="empty-state">Henüz geçmiş kaydı yok.</div><article v-for="(h,i) in history" :key="i" class="feed-card"><span class="feed-icon">◷</span><div><b>{{ h.action }} · {{ h.day }}</b><small>{{ h.details }}<br>{{ h.when }}</small></div></article></section></template>
    <template v-else-if="view==='profile'"><section class="content-page profile-page"><div class="avatar">{{ profile.name==='Barış'?'B':'F' }}</div><h3>{{ profile.name }}</h3><p>{{ session?.email || 'Yerel demo profili' }}</p><label v-if="!session" class="section-title">Bu cihazda görünüm</label><div v-if="!session" class="choice-grid"><button class="choice" :class="{selected:profile.name==='Barış'}" @click="profile.name='Barış'">Barış</button><button class="choice" :class="{selected:profile.name==='Fatoş'}" @click="profile.name='Fatoş'">Fatoş</button></div><button v-if="session" class="save-button" @click="togglePush">{{ pushState.includes('açık')?'Bildirim izni durumu':'Bildirimleri Aç' }}</button><p v-if="session" class="demo-note">{{ pushState || (isIOS&&!isStandalone?'iPhone’da bildirimler için Safari’de paylaş → Ana Ekrana Ekle. Uygulamayı ana ekrandan açın.':'Bildirim iznini bu cihazda açın.') }}</p><button v-if="session" class="signup-button" @click="logout">Çıkış yap ve bu cihazın bildirim aboneliğini kaldır</button><button v-if="installPrompt" class="signup-button" @click="installApp">Uygulamayı yükle</button><p v-if="isIOS&&!isStandalone" class="demo-note">iPhone: Safari paylaşım menüsü → Ana Ekrana Ekle → Ev Planı simgesinden aç → Profil → Bildirimleri Aç.</p></section></template>

    <nav class="bottom-nav"><button :class="{active:activeTab==='plan'}" @click="setTab('plan')"><span>⌂</span>Planım</button><button :class="{active:activeTab==='notifications'}" @click="setTab('notifications')"><span>♧<i v-if="notifications.length">{{ Math.min(notifications.length,9) }}</i></span>Bildirimler</button><button :class="{active:activeTab==='history'}" @click="setTab('history')"><span>◴</span>Geçmiş</button><button :class="{active:activeTab==='profile'}" @click="setTab('profile')"><span>♙</span>Profil</button></nav>
    <div v-if="toast" class="toast">{{ toast }}</div>
    </div>
  </main>
</template>
