import 'package:autoride_superapp/services/booking_ringer.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int starts, stops;
  final r = BookingRinger.instance;

  setUp(() {
    starts = 0;
    stops = 0;
    r.debugStart = () async => starts++;
    r.debugStop = () async => stops++;
  });

  tearDown(() => r.stopAll());

  test('two cards share one ring that ends with the last card', () async {
    final a = Object(), b = Object();
    await r.start(a);
    await r.start(b);
    expect(starts, 1);

    await r.stop(a);
    expect(r.isRinging, isTrue);
    expect(stops, 0);

    await r.stop(b);
    expect(r.isRinging, isFalse);
    expect(stops, 1);
  });

  test('stopping an unknown card does nothing', () async {
    await r.stop(Object());
    expect(stops, 0);
  });

  test('ring never goes on past 30 seconds', () {
    fakeAsync((clock) {
      r.start(Object());
      clock.elapse(const Duration(seconds: 29));
      expect(r.isRinging, isTrue);
      clock.elapse(const Duration(seconds: 2));
      expect(r.isRinging, isFalse);
      expect(stops, 1);
    });
  });
}
