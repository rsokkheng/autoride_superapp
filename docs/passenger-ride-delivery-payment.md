# Passenger ride and delivery payment workflow

This guide describes ABA Pay/ACLEDA payment processing for rides and deliveries. The app creates or completes the service record independently of PayWay confirmation; an unpaid checkout must not be interpreted as a paid ride or delivery.

## Ride payment

1. The passenger selects a payment method when booking. At trip completion, the app fetches the final ride details and uses the server's saved fare and payment method.
2. If the ride uses ABA Pay or ACLEDA, the app opens PayWay checkout for the ride ID (`type: ride`). The server calculates the amount.
3. If PayWay confirms `paid`, the checkout shows confirmation. If the passenger closes the QR or checkout creation/status cannot confirm payment, the app still proceeds to the rating flow and then the trip receipt.
4. For ABA/ACLEDA rides, the receipt loads the ride payment status. When it is not paid, it shows a **Pay now** action that can reopen PayWay. After a successful retry, the receipt marks the payment paid locally.

## Delivery payment

1. Enter pickup/drop-off and package details, choose who pays and a payment method, and confirm the delivery request. The default method is cash; ABA Pay and ACLEDA are also supported.
2. The app creates the delivery first. If ABA Pay or ACLEDA was selected, it immediately opens PayWay for that delivery ID (`type: delivery`).
3. Whether checkout is paid, cancelled, or fails to start, the app continues to the delivery tracking screen after the attempt. The tracking screen shows **Pay now** for a non-cancelled ABA/ACLEDA delivery unless its status is `paid` or `prepaid`.
4. A successful retry refreshes the delivery record. The tracking view receives status updates over realtime and uses five-second polling as a fallback, so the displayed payment state can refresh from server data.

## Shared PayWay behavior and important distinctions

- Order payments use `POST /v1/payments/payway/order` with the order type and ID; the server computes the amount. The app checks `GET /v1/payments/payway/{tranId}` every three seconds and checks again when returning to the app from a bank app.
- The shared payment helper returns true only after PayWay reports `paid`. Checkout creation errors are shown as a message; status polling network errors are treated as transient and polling continues.
- The service record may exist before payment is confirmed. Ride rating/receipt or delivery tracking can still be reached after an unpaid checkout; use the receipt/tracking **Pay now** action to retry where it is offered.
- Cash is not processed through the PayWay KHQR screen.

## Sources

- [Ride completion and immediate PayWay attempt](../lib/screens/passenger/trip_tracking_screen.dart#L907)
- [Ride receipt unpaid status and retry button](../lib/screens/passenger/trip_receipt_screen.dart#L623)
- [Delivery submission and payment attempt](../lib/screens/passenger/delivery_screen.dart#L187)
- [Delivery tracking retry behavior](../lib/screens/passenger/delivery_tracking_screen.dart#L312)
- [Shared PayWay payment helper](../lib/services/payway_pay.dart#L8)
- [PayWay order and status API](../lib/services/api_service.dart#L3914)
- [KHQR display and transaction polling](../lib/screens/shared/payway_checkout_screen.dart#L26)
