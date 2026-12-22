/// Features switched off for the first App Store / Play release because the
/// server side isn't finished. Flip one to `true` once its server work is done.
class FeatureFlags {
  FeatureFlags._();

  /// "Schedule for later" on rides, deliveries and moving, and the Scheduled
  /// Rides screen. The server still offers a scheduled booking to drivers at
  /// once instead of at the booked time.
  static const scheduledBookings = false;

  /// Subscription plans. Plans are paid for, but the server never applies
  /// their benefits (ride credit, discounts, free cancellations…).
  static const subscriptions = false;

  /// Reward tier benefit lists (discounts, point multipliers…). Points and
  /// redeeming them for wallet credit work; the tier perks aren't applied.
  static const tierBenefits = false;

  /// Accessibility settings. They are saved but nothing in the app or the
  /// server uses them yet.
  static const accessibilitySettings = false;
}
