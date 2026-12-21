# Passenger wallet top-up workflow

This guide describes the passenger wallet top-up flow currently implemented in `WalletScreen`. The amount, payment choices, approval process, and PayWay handling are shared with driver top-up; driver-only online eligibility behavior is covered in [Driver wallet top-up workflow](driver-top-up.md).

## Flow

1. **Open Wallet and select Top Up.** The wallet first loads the server balance and checks for a pending top-up. If a pending request is detected, tapping Top Up opens that request's status rather than submitting another one.
2. **Choose amount and method.** Choose a preset (KHR 5,000, 10,000, 20,000, 50,000, or 100,000) or enter a custom amount. The minimum is KHR 1,000. Available methods are cash, ABA Pay, and ACLEDA.
3. **Pay or submit a request.**
   - **Cash:** a request is submitted and enters the admin-approval workflow. The app opens its status screen; submission itself does not mean the wallet has been credited.
   - **ABA Pay / ACLEDA:** the app requests a KHQR checkout, then displays the QR and provides an ABA Mobile link. It waits for PayWay to report `paid`; on confirmation, the server credits the wallet and the app refreshes wallet data.
4. **Follow an approval request.** The status screen checks the request immediately, subscribes for a matching user `topup.updated` event, and polls every four seconds as a fallback. Approved displays the added amount. Rejected displays the admin note when present. Check later or backing out returns without claiming approval; the wallet refreshes when the user returns.

## Payment and failure behavior

- Manual requests use `POST /v1/wallet/topup` and begin as `pending`; status is obtained from `GET /v1/wallet/topup/{id}`.
- PayWay top-up creation uses `POST /v1/payments/payway/khqr`; the transaction status is checked at `GET /v1/payments/payway/{tranId}` every three seconds and immediately when the app resumes.
- If PayWay creation returns HTTP 503 or throws a non-API exception such as a network error, the current sheet falls back to submitting a manual request even when ABA Pay or ACLEDA was selected. Other API errors are shown and do not fall back. If a checkout was created but the passenger leaves before payment is confirmed, that is not a successful top-up.
- The wallet remembers the last submitted manual-request ID in device preferences to recover a pending request that is absent from the wallet response. This restore check is asynchronous, so a user who opens Top Up before it finishes may not yet see the remembered request. The preference key is a single shared key, not scoped to the signed-in user; use the server's wallet/request status as the source of truth.
- The documented API statuses include `pending`, `paid`, `failed`, `cancelled`, `expired`, and `refunded`. The checkout UI has explicit failed/cancelled and expired states; other non-pending statuses are not all presented distinctly, so verify the server transaction state rather than interpreting a waiting view as payment confirmation.

## Sources

- [Passenger wallet and pending top-up checks](../lib/screens/passenger/wallet_screen.dart#L53)
- [Top-up sheet amount, method, and fallback behavior](../lib/screens/passenger/wallet_screen.dart#L724)
- [Top-up status screen](../lib/screens/passenger/wallet_screen.dart#L1027)
- [Wallet top-up and PayWay API methods](../lib/services/api_service.dart#L3867)
- [Shared PayWay QR and status polling](../lib/screens/shared/payway_checkout_screen.dart#L26)
