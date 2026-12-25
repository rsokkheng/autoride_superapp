# App Review reply — Guideline 2.1 Information Needed

Paste into the App Store Connect reply AND into App Review Information → Notes.
Put real passwords only in App Store Connect, never in this file (the repo is public).
Create the two demo accounts on the server with `php artisan app:review-accounts`
(it asks for the password; default emails review.passenger@roteh.app / review.driver@roteh.app).
Requires build 1.0.0 (3) or later and the backend deployed with migration 2026_12_25_000001.

---

Hello App Review team,

Thank you for reviewing ROTEH APP. Below is the information you asked for.

**1. Screen recording**
Attached: a recording on a physical iPhone running the latest iOS. It starts at app launch and shows: registration (including agreeing to the Terms of Service), email login, booking a ride (passenger), accepting and finishing the ride (driver), in-trip chat, reporting a message and blocking the other person, rating the driver, sending a package, a marketplace order, a ROTEH Pay top-up with ABA PayWay, the SOS screen, and account deletion (Profile → Delete account).

**2. Purpose and target audience**
ROTEH APP is a transport and delivery service app for people in Cambodia, mainly Phnom Penh. In one app, passengers can book rides (motorbike, tuk-tuk, car, van), send packages, rent vehicles by the day, buy products from the ROTEH marketplace and find EV charging stations. Drivers use the same app, with a driver account, to go online, receive jobs and navigate to them. Businesses can register as Partners to send packages in bulk. The app gives Cambodian users one trusted place for everyday transport. Fares are shown before booking, trips are tracked live and payment is local (cash or a Cambodian bank).

**3. How to access the main features**
Log in with email and password on the login screen. Do not use phone OTP, because it needs a Cambodian SIM.

- Passenger account: review.passenger@roteh.app / [PASSWORD]
- Driver account (already approved, wallet funded): review.driver@roteh.app / [PASSWORD]

Bookings only work inside Cambodia, so set the pickup point in Phnom Penh. If location access is denied, you can choose the point on the map.

To see a full trip: (a) sign in as the passenger and book a ride in Phnom Penh; (b) on a second device, sign in as the driver and tap the centre button to go online; (c) accept the request, start the trip and complete it; (d) rate the driver as the passenger. Our team also keeps a test driver online during your review window, so a booking made from the passenger account will be accepted.

Account deletion: Profile tab → Delete account → confirm. The account and its personal data are removed, and the account can no longer sign in.

SOS opens the phone dialler with 117 (police) or 119 (ambulance). Please do not place the call.

Background location (driver accounts only): while a driver is online or on a job, location keeps being sent so jobs can be matched, the passenger can follow the driver and metered fares are measured. It stops when the driver goes offline. Passengers are never tracked in the background.

**4. External services**
- Firebase (Google): Authentication (phone OTP), Cloud Messaging (push notifications), Firestore and Storage (chat messages and photos)
- Google Maps Platform: maps, places search, routes and distance
- ABA PayWay (ABA Bank, Cambodia): KHQR bank payments and ROTEH Pay top-ups
- Our own backend (Laravel), hosted by us: accounts, bookings, pricing, dispatch and realtime updates
- SMS provider: alerts to emergency contacts when SOS is used or a trip is shared

No AI services, no advertising SDKs and no tracking.

**5. Regional differences**
The service operates only in Cambodia. Users anywhere can download the app, register and browse, but rides, deliveries and rentals can only be booked for locations inside Cambodia. The features are the same in every region. The app is available in Khmer, English and Chinese.

**6. Regulated industry and authorization**
ROTEH APP is operated by Futuristic Investment Co., Ltd., a company registered in Cambodia. We were not able to enroll the company in the Apple Developer Program as an organization, so the app is published through the individual account of Sovathana Suong. The company has authorized this in writing. Attached:
- the company's business registration certificate (Ministry of Commerce);
- a letter from Futuristic Investment Co., Ltd., signed and stamped, authorizing Sovathana Suong to publish and manage ROTEH APP on the App Store on the company's behalf.

We plan to move the app to an organization account once the company's enrollment is complete. Payments are processed by ABA Bank's PayWay service under the company's merchant agreement. The app never handles card data itself.

**7. In-App Purchase**
The app has no In-App Purchase and no digital content. Every payment is for physical goods or real-world services used outside the app: rides, package delivery, vehicle rental and marketplace products. Payment is by cash, ABA PayWay or ROTEH Pay. ROTEH Pay is a prepaid balance that can be spent only on these real-world services and goods (Guideline 3.1.3(e) / 3.1.5(a)).

**User-generated content (Guideline 1.2)**
Passengers and drivers can send chat messages within a trip and leave rating comments. Chat is private and one-to-one, between the passenger and driver of the same booking. Safeguards:
- **Terms:** users must agree to the Terms of Service when they sign up (checkbox on the registration screen). The terms state zero tolerance for objectionable content and abusive users: https://auto-supperapp.com/terms
- **Filtering:** offensive words are masked automatically in chat messages and rating comments, both in the app and on the server.
- **Reporting:** in any chat, tap ⋮ → Report, or long-press a message → Report message. After a trip, the rating screen has "Report a problem with this person".
- **Blocking:** in any chat, tap ⋮ → Block. The blocked person's messages disappear at once, the two can no longer chat, and they are never matched for rides or deliveries again. Blocked people are listed under Settings → Blocked people, where they can be unblocked.
- **Moderation:** every report alerts our admin team immediately. Admins review each report within 24 hours in the admin panel. They remove the content and suspend the offending account, which signs that user out and stops them from signing in again.

Thank you,
ROTEH team
