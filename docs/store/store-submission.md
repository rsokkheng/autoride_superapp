# បញ្ជីដាក់ចូល Store — ROTEH APP

Bundle ID / package: `kh.com.finvest.roteh`

## 1. អត្ថបទសម្រាប់ Store

**Name:** ROTEH APP

**Apple subtitle (≤30):** Rides, delivery & shopping

**Google short description (≤80):** Book rides, send packages, rent vehicles and shop in Cambodia.

**Description (English)**

> ROTEH APP brings everyday transport together in one place.
>
> • Book a ride and follow your driver on the map
> • Send a package and track it to the door
> • Rent a vehicle by the day
> • Shop in the marketplace
> • Find EV charging stations in Phnom Penh
> • Pay with cash, ROTEH Pay or ABA PayWay
> • Share your trip with family and reach emergency numbers quickly
>
> Available in Khmer, English and Chinese.

**ការពិពណ៌នា (ខ្មែរ)**

> ROTEH APP រួមបញ្ចូលសេវាធ្វើដំណើរប្រចាំថ្ងៃក្នុងកម្មវិធីតែមួយ។
>
> • កក់ដំណើរ និងតាមដានអ្នកបើកបរលើផែនទី
> • ផ្ញើកញ្ចប់ និងតាមដានរហូតដល់គោលដៅ
> • ជួលយានយន្តតាមថ្ងៃ
> • ទិញទំនិញក្នុងផ្សារ
> • ស្វែងរកស្ថានីយ៍សាករថយន្តអគ្គិសនីនៅភ្នំពេញ
> • បង់ជាសាច់ប្រាក់ ROTEH Pay ឬ ABA PayWay
> • ចែករំលែកដំណើរទៅគ្រួសារ និងហៅលេខបន្ទាន់បានរហ័ស

## 2. App Privacy (Apple) និង Data Safety (Google)

ចម្លើយព្រាងតាមកូដបច្ចុប្បន្ន។ **Tracking: No. Ads: No. Encrypted in transit: Yes. Deletion available: Yes.**

| Data | Collected | Linked to user | Purpose | Google "Shared" |
|---|---|---|---|---|
| Name, email, phone | Yes | Yes | App functionality, account | ពិនិត្យខាងក្រោម |
| Precise location | Yes | Yes | App functionality | ពិនិត្យខាងក្រោម |
| Address (pickup, delivery) | Yes | Yes | App functionality | ពិនិត្យខាងក្រោម |
| Payment info / purchase history | Yes | Yes | App functionality | No |
| Messages, photos | Yes | Yes | App functionality, support | ពិនិត្យខាងក្រោម |
| Contacts (បញ្ចូលដោយដៃ) | Yes | Yes | App functionality | No |
| Driver ID and vehicle documents | Yes (drivers) | Yes | Account verification | No |
| Device ID, push token | Yes | Yes | App functionality, security | No |

- **"Shared":** Google មិនរាប់ការផ្ទេរទៅ service provider ឬការផ្ទេរដែលអ្នកប្រើចាប់ផ្តើម និងរំពឹងទុក។ បើអ្នកបើកបរជាអាជីវករឯករាជ្យ សូមសម្រេចចំណុចនេះជាមួយអ្នកពិនិត្យច្បាប់។
- **Google Play ត្រូវការ URL សម្រាប់ស្នើលុបគណនី** លើ website បន្ថែមពីលើប៊ូតុងក្នុងកម្មវិធី។

## 3. Review notes (ចម្លងទៅ App Store Connect / Play Console)

> ROTEH APP is a ride, delivery, rental and shopping service operating in Cambodia only. Bookings are limited to locations inside Cambodia, so please set the pickup point in Phnom Penh.
>
> Payments are for physical goods and real-world services. ABA PayWay is a Cambodian bank payment service.
>
> The SOS button opens the phone dialler with 117 (police) or 119 (ambulance). Please do not complete the call.
>
> Background location (drivers only): sign in with the driver account and tap the centre button to go online. While the driver is online or on a job, the app keeps sending location with the screen locked or another app open, so nearby jobs can be matched, the passenger can follow the driver, and metered fares are measured. Android shows a permanent notification; iOS shows the location indicator. It stops when the driver goes offline and has no active job. Passengers are never tracked in the background.
>
> Account deletion: Profile → Delete account.
>
> Passenger account: [EMAIL / PASSWORD]
> Driver account (approved): [EMAIL / PASSWORD]

បង្កើតគណនីថ្មីសម្រាប់អ្នកត្រួតពិនិត្យ។ **បញ្ចូលពាក្យសម្ងាត់តែក្នុង Store Console កុំសរសេរក្នុងឯកសារនេះ ព្រោះ repo ជា public។** កុំប្រើគណនី admin។

### Google Play: Foreground service declaration

Play Console → App content → Foreground service permissions → **Location**៖

- **Task:** User-initiated location sharing: a driver goes online or accepts a job, and passengers follow the driver live.
- **បើត្រូវបានផ្អាក ឬពន្យារ៖** the passenger's map freezes, metered fares lose distance and the driver misses nearby jobs.
- **វីដេអូ (ត្រូវថត)៖** Online → សារពន្យល់ទីតាំង → អនុញ្ញាត → ចាក់សោអេក្រង់ ឬបើកកម្មវិធីផ្សេង → បង្ហាញ notification → Offline → notification បាត់។

កម្មវិធី **មិន** សុំ `ACCESS_BACKGROUND_LOCATION` ទេ ដូច្នេះមិនចាំបាច់បំពេញទម្រង់ Background location ឡើយ។

## 4. សាកលើទូរស័ព្ទពិត

សាកលើ Android មួយ និង iPhone មួយ ដោយប្រើ release build។

- [ ] ចុះឈ្មោះ និងចូលតាមអ៊ីមែល
- [ ] ចូលតាម OTP ហើយលេខកូដមិនបង្ហាញលើអេក្រង់
- [ ] Google login លើ Android, គ្មានប៊ូតុង Google/Apple លើ iPhone
- [ ] Face ID / ស្នាមម្រាមដៃ
- [ ] Push ពេលកម្មវិធីបើក បិទ និងពេលអេក្រង់ចាក់សោ
- [ ] កក់ដំណើរពេញលេញ៖ កក់ → ទទួល → ដឹក → បញ្ចប់ → វាយតម្លៃ
- [ ] **ទីតាំង background៖** អ្នកបើកបរ Online ចាក់សោអេក្រង់ ហើយធ្វើដំណើរ ៣០ នាទី។ ទីតាំងនៅតែផ្លាស់ទី ហើយគណនីមិនចេញឯង
- [ ] ពេលដឹក បើក Google Maps ហើយបើកបរ៖ អ្នកដំណើរឃើញឡានផ្លាស់ទី ហើយចម្ងាយ និងថ្លៃត្រឹមត្រូវ
- [ ] ក្រោយបញ្ចប់ដំណើរ ទីតាំង Online នៅតែដំណើរការ
- [ ] Offline ឬចេញពីគណនី៖ notification (Android) និងសញ្ញាទីតាំង (iPhone) បាត់
- [ ] សាកលើ Samsung, Xiaomi, Oppo ឬ Vivo ព្រោះម៉ាកទាំងនេះអាចបិទកម្មវិធី background (ដាក់ Battery → Unrestricted បើចាំបាច់)
- [ ] ដឹកជញ្ជូន និងស្កេន QR
- [ ] ABA PayWay ចំនួនតិច
- [ ] ជួលយានយន្ត និងបញ្ជាទិញទំនិញ
- [ ] SOS បើកកម្មវិធីទូរស័ព្ទ (**កុំហៅចេញ**)
- [ ] ណែនាំមិត្ត៖ កូដត្រឹមត្រូវ និងប្រាក់រង្វាន់ត្រូវ
- [ ] លុបគណនី ហើយចូលវិញមិនបាន
- [ ] បដិសេធទីតាំង/កាមេរ៉ា/ការជូនដំណឹង ហើយកម្មវិធីមិនគាំង
- [ ] ភាសាខ្មែរ អង់គ្លេស ចិន និង Dark mode

## 5. មុនចុច Submit

- [ ] ផ្សាយ Privacy Policy និង Terms រួចបំពេញ `PRIVACY_URL` និង `TERMS_URL` ក្នុង `.env`
- [ ] Backend៖ deploy, `php artisan migrate`, `APP_DEBUG=false`
- [ ] គណនីសាកល្បងចាស់ត្រូវបានលុប ឬប្តូរពាក្យសម្ងាត់
- [ ] Firebase៖ SHA របស់ debug, upload និង Play App Signing
- [ ] Google Maps keys ត្រូវបានកំណត់តាមកម្មវិធី
- [ ] បង្កើនលេខ version ក្នុង `pubspec.yaml` រាល់ពេល upload
- [ ] រូបថតអេក្រង់ iPhone (6.9"), និង Android (ទូរស័ព្ទ ២-៨ សន្លឹក) + Feature graphic 1024×500 សម្រាប់ Play
