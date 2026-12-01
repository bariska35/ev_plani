# Ev Planı

Vue 3 + Vite arayüzü; ana ekrana kurulabilir PWA, Supabase Auth/Postgres/Realtime ve Web Push için hazırlanan ilk dağıtım sürümüdür.

## Yerel geliştirme

```sh
npm install
npm run dev
```

Supabase değişkenleri olmadan eski yerel demo görünümü açılır. Bu görünüm kullanıcılar arasında senkronize olmaz ve gerçek push göndermez.

## Supabase kurulumu

1. Supabase projesi oluşturun. Authentication > URL Configuration bölümüne HTTPS alan adınızı ekleyin. E-posta ile giriş/kayıt özelliğini etkinleştirin.
2. SQL Editor'da `supabase/migrations/202611300001_ev_plani_push.sql` dosyasını bir kez çalıştırın.
3. Barış ve Fatoş uygulamadan ayrı e-posta hesaplarıyla kayıt olsun. Supabase Dashboard > Authentication > Users bölümünden iki kullanıcı UUID'sini bulun.
4. SQL Editor'da aşağıdaki sorgudaki UUID yer tutucularını değiştirip çalıştırın. Üyelik yalnızca bu yönetici adımıyla verilir:

```sql
insert into public.households (id, name) values ('11111111-1111-4111-8111-111111111111', 'Evimiz');
insert into public.household_members (household_id, user_id, display_name) values
('11111111-1111-4111-8111-111111111111', 'BARIS_AUTH_USER_UUID', 'Barış'),
('11111111-1111-4111-8111-111111111111', 'FATOS_AUTH_USER_UUID', 'Fatoş');
```

5. VAPID anahtar çifti oluşturun. Private key yalnızca Supabase Function secret olarak kalmalıdır. Örneğin yerel bilgisayarda `npx --yes web-push generate-vapid-keys` komutunu kullanın.
6. Proje kökünde `.env.local` oluşturun ve yalnızca browser-safe değerleri girin:

```dotenv
VITE_SUPABASE_URL=https://PROJECT_REF.supabase.co
VITE_SUPABASE_ANON_KEY=SUPABASE_PUBLISHABLE_OR_ANON_KEY
VITE_VAPID_PUBLIC_KEY=VAPID_PUBLIC_KEY
```

7. Function secrets ekleyin (gerçek değerleri shell history veya Git'e koymayın):

```sh
supabase secrets set VAPID_PUBLIC_KEY="..." VAPID_PRIVATE_KEY="..." VAPID_SUBJECT="mailto:you@example.com" APP_ORIGIN="https://YOUR_DOMAIN"
```

Supabase projesinin Function ortamındaki `SUPABASE_URL`, `SUPABASE_ANON_KEY`/`SUPABASE_PUBLISHABLE_KEY` ve `SUPABASE_SERVICE_ROLE_KEY` değişkenleri kullanılır. Service role key ve VAPID private key hiçbir `VITE_` değişkenine yazılmamalıdır.

8. Supabase CLI ile hosted projeye bağlanıp migration ve function'ı dağıtın:

```sh
npx supabase login
npx supabase link --project-ref PROJECT_REF
npx supabase db push
npx supabase functions deploy push-event
```

Windows PowerShell'de gerekirse `npx` yerine `npx.cmd` kullanın. CLI girişinde Supabase Dashboard hesabınızla oturum açın; proje erişim token'ını uygulama dosyalarına koymayın.

9. `.env.local` değerleriyle siteyi üretin ve HTTPS destekli bir host'a (ör. Vercel) dağıtın. Bu projede Vercel yapılandırması `vercel.json` içinde hazır. Vercel hesabına giriş yaptıktan sonra `npx vercel --prod` komutuyla yayınlayabilirsiniz. Vercel dağıtımda `.vercel.app` URL'si atar; özel alan adı zorunlu değildir. Vercel dokümanına göre her deployment bu alan adında otomatik bir URL alır ([domains](https://vercel.com/docs/domains/working-with-domains)).

## Telefona yükleme ve push

- **iPhone/iPad:** iOS/iPadOS 16.4 veya üstü, Safari ile HTTPS alan adını açın → Paylaş → Ana Ekrana Ekle. Oluşan Ev Planı simgesini açıp giriş yapın → Profil → Bildirimleri Aç. iOS Web Push iznini ana ekrana eklenmiş web uygulamasından istemeyi gerektirir.
- **Android:** güncel Chrome ile HTTPS adresini açın → menüden Uygulamayı yükle / Ana ekrana ekle. PWA'yı açıp giriş yapın → Profil → Bildirimleri Aç.
- Her iki cihazda da kullanıcı hesabına giriş yapılmalı ve Barış/Fatoş hane üyeliği kurulmuş olmalı. Bildirim abonelikleri kullanıcı kimliğiyle saklanır; çıkışta o cihazın aboneliği silinir.
- Günlük plan verisi `daily_plans` tablosunda ortak tutulur. Barış ve Fatoş aynı güne kendilerine ait ayrı plan girebilir; çizelgede iki kişinin de evde/dışarıda durumu ayrı satırda görünür. Her kullanıcı yalnızca kendi planını düzenler ve onay gerekmez. Realtime değişiklikleri diğer açık oturuma iletir. Push altyapısı etkin olduğunda yeni plan ve değişiklik bildirimi planı düzenleyen kişinin diğer hane üyesine gönderilir. Değişiklik geçmişi `plan_history` tablosunda tutulur.

## Bu Supabase projesine dağıtım

Supabase projesinin URL ve publishable key değerleri `.env.local` içinde yapılandırılmıştır. Veritabanı migration'ı çalıştırılmış, Barış ve Fatoş kullanıcıları `Evimiz` hanesine eklenmiştir. VAPID anahtar çifti yerel olarak üretildi; yalnızca public key `.env.local` dosyasına kondu. Private key geçici dosyada tutulur ve Supabase'e yüklendikten sonra script tarafından silinir.

1. Vercel CLI ile giriş yapın (`npx.cmd vercel login`) ve proje kökünden `npx.cmd vercel --prod` çalıştırın. Vercel'in verdiği `https://....vercel.app` adresi özel alan adı gerektirmez.
2. Vercel proje ayarlarının Production Environment Variables bölümüne `.env.local` içindeki `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` ve `VITE_VAPID_PUBLIC_KEY` değerlerini ekleyip Production deployment'ı yeniden dağıtın.
3. Supabase Dashboard > Authentication > URL Configuration bölümünde Site URL ve Redirect URLs alanlarına verilen HTTPS adresini ekleyin.
4. Terminalde `npx.cmd supabase login` ile Supabase CLI oturumunu açın. Project Access Token'ı kimseyle paylaşmayın ve proje dosyalarına yazmayın.
5. Uygulamanın gerçek HTTPS adresini kullanarak aşağıdaki komutu çalıştırın:

```powershell
.\scripts\deploy-supabase-push.ps1 -AppOrigin "https://YOUR-PROJECT.vercel.app" -VapidSubject "mailto:YOUR-EMAIL"
```

Script VAPID private key'i yalnızca Supabase Function secret olarak kaydeder, ardından `push-event` Edge Function'ı dağıtır. Projenin service role key'i Supabase tarafından Function ortamına sağlanır; istemciye veya `.env` dosyasına eklenmez. SQL migration Dashboard'dan daha önce uygulandığı için tekrar `db push` çalıştırmayın.

6. İki telefonda da HTTPS adresini açın ve ayrı hesaplarla giriş yapın. iPhone'da Safari > Paylaş > Ana Ekrana Ekle; ana ekrandaki uygulamayı açıp Profil > Bildirimleri Aç. Android'de Chrome menüsünden uygulamayı yükleyip aynı şekilde izin verin. Gerçek push testi için alıcı cihaz uygulama olarak kurulmuş ve bildirim izni verilmiş olmalı.

Canlı HTTPS dağıtımı ve arka planda push teslimatı Vercel hesabında deployment, Supabase CLI oturumu ve gerçek cihaz testi gerektirir. Push teslimatı tarayıcı/işletim sistemi izinlerine bağlıdır.
