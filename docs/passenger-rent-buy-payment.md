# Passenger marketplace purchase and rental payment workflow

This guide covers marketplace purchases and product rentals paid by ABA Pay or ACLEDA, plus vehicle rentals created from the marketplace or the standalone car-rental screen. It describes current app behavior; creating an order or rental is separate from PayWay confirming its payment.

## Marketplace purchase or product rental

1. Select a marketplace item and configure the order: purchase or rent, quantity, rental dates where applicable, accessories, delivery/pickup details, and any coupon.
2. Choose a payment method. Cash and ABA Pay/ACLEDA are available; signed-in users can also choose the in-app wallet. Guests do not have the wallet option and must verify their phone before ordering.
3. Submit the order. The app creates the marketplace order first. For ABA Pay/ACLEDA, it then requests a PayWay checkout using the order ID and `marketplace` type. The gateway amount is computed by the server, not sent by the app.
4. Complete the KHQR payment. PayWay status is checked until a terminal status is returned. A paid result shows confirmation; closing, cancellation, expiry, or a checkout-creation error returns an unpaid result.
5. The app then displays its order-success dialog and offers navigation to order history or Home. **Current behavior:** this dialog follows the payment attempt even when PayWay did not confirm payment, so it means the order was created, not necessarily paid. Check the order/payment status and use the order's Pay action where available.

## Vehicle rental

The marketplace order screen and the standalone `CarRentalScreen` both create a car-rental record first, then use PayWay with type `car_rental` for ABA Pay/ACLEDA. The standalone screen lets the passenger select a vehicle, dates, pickup/delivery location, coupon, and payment method; it offers cash, wallet, ABA Pay, and ACLEDA. Guests provide contact information and verify their phone, then use a guest token for checkout. As with marketplace orders, the app shows a rental confirmation after the payment attempt even if the gateway did not confirm payment.

## Cart behavior and limitations

- A single marketplace item sets its order ID for the immediate PayWay step.
- For a multi-item cart, the app first attempts an atomic marketplace checkout. If that API call succeeds, it takes the first returned order ID into the PayWay call.
- If the cart checkout API returns HTTP 404 or 405, the app falls back to placing each item as a separate order. In that fallback branch, it does not set the order ID used by the immediate PayWay step, so ABA Pay/ACLEDA checkout is skipped and the success dialog still appears. Because the fallback sends separate order requests, a later item failure can also occur after an earlier item was created.
- PayWay creation errors are surfaced as a message, but they do not prevent the marketplace/rental confirmation flow from continuing. A confirmed payment is only established by a `paid` response from the PayWay status endpoint.

## Shared PayWay behavior

The app requests an order checkout from `POST /v1/payments/payway/order`; the server computes the amount. The KHQR screen polls `GET /v1/payments/payway/{tranId}` every three seconds and checks again when the app resumes. It returns success only after the server reports `paid`; failed, cancelled, or expired checkouts return false. Network errors during status polling are treated as transient and polling continues.

## Sources

- [Marketplace order creation, cart fallback, and payment step](../lib/screens/passenger/marketplace_screen.dart#L2762)
- [Marketplace payment choices and guest wallet restriction](../lib/screens/passenger/marketplace_screen.dart#L3009)
- [Standalone car-rental booking and PayWay call](../lib/screens/passenger/car_rental_screen.dart#L563)
- [Shared order payment helper](../lib/services/payway_pay.dart#L8)
- [PayWay order creation and status API](../lib/services/api_service.dart#L3914)
- [Shared KHQR checkout screen](../lib/screens/shared/payway_checkout_screen.dart#L26)
