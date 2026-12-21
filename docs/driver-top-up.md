# Driver wallet top-up workflow

This guide describes the driver top-up behavior currently implemented in the app. The wallet screens and top-up sheet are shared with passengers; the driver-specific part is the minimum-balance gate for going online.

## Flow

1. **Open Wallet.** A driver can open Wallet from the profile's **Top up wallet** action or from the earnings balance card. If the server says the wallet is below the configurable minimum, the app shows a top-up-required dialog with the balance shortfall. **Top up now** opens Wallet; the driver then chooses Top Up. The shortfall is shown in the dialog but is not currently passed as a preselected top-up amount.
2. **Choose amount and method.** Presets are KHR 5,000, 10,000, 20,000, 50,000, and 100,000, or enter a custom amount. The minimum accepted amount is KHR 1,000. Methods are cash, ABA Pay, and ACLEDA.
3. **Complete the selected method.**
   - **Cash:** the app submits a wallet top-up request. It starts as pending and waits for admin approval; no credit is confirmed at submission time.
   - **ABA Pay / ACLEDA:** the app requests a PayWay KHQR, displays the QR and ABA Mobile link, and checks for server-confirmed payment. Once paid, the server credits the wallet automatically; there is no admin-approval status screen for this successful payment route.
4. **Track a manual request.** For a submitted pending request, the status screen listens for a matching `topup.updated` event and polls the request every four seconds as a fallback. Approved shows the credited amount; rejected shows the admin note when available. Check later or leaving the screen does not report approval.
5. **Return to driving.** On return from Wallet or when the app resumes, the driver status is checked again. The server remains authoritative for online eligibility. If balance is still under the minimum, the driver cannot go online; an online driver may be taken offline by the server when the balance falls below the threshold.

## Payment and failure behavior

- Manual requests use `POST /v1/wallet/topup`; request status is checked with `GET /v1/wallet/topup/{id}`.
- PayWay top-up checkout uses `POST /v1/payments/payway/khqr` with the amount and top-up purpose. The checkout status is read from `GET /v1/payments/payway/{tranId}` every three seconds, with an immediate check when the app resumes.
- If PayWay creation returns HTTP 503 or throws a non-API exception such as a network error, the current top-up sheet falls back to a manual request for ABA/ACLEDA. Other API errors are shown to the driver and do not fall back.
- While a pending request is detected, Wallet opens its status instead of starting another request. Restoring the locally remembered request is asynchronous, so a top-up opened before that check finishes may not yet see it. The app stores the last submitted request ID in local preferences under a key that is not user-scoped; treat the server wallet/request status as authoritative.
- Closing an unpaid/expired checkout is not confirmation. The wallet balance and online gate must be refreshed from the server.

## Sources

- [Driver online gate and low-balance dialog](../lib/screens/driver/driver_home.dart#L142)
- [Driver profile Wallet action](../lib/screens/driver/driver_home.dart#L3496)
- [Driver earnings Wallet action](../lib/screens/driver/driver_home.dart#L3141)
- [Wallet pending request and top-up submission](../lib/screens/passenger/wallet_screen.dart#L156)
- [Top-up request and PayWay API methods](../lib/services/api_service.dart#L3867)
- [Shared PayWay checkout and polling](../lib/screens/shared/payway_checkout_screen.dart#L26)
