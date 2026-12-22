import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

import '../utils/app_log.dart';

/// Rings while a new ride / delivery / rental request is on the driver's
/// screen, so a driver with the phone on a dashboard mount actually hears it.
///
/// One ring at a time: a second request card takes over the same ring, and
/// the ring ends when the last card that started it stops it (accept,
/// decline, time-out) or after [maxRing], whichever comes first.
class BookingRinger {
  BookingRinger._();
  static final BookingRinger instance = BookingRinger._();

  static const maxRing = Duration(seconds: 30);

  AudioPlayer? _player;
  final Set<Object> _owners = {};
  Timer? _cutoff;
  Timer? _buzz;

  /// Test seam: replaces real playback.
  Future<void> Function()? debugStart;
  Future<void> Function()? debugStop;

  bool get isRinging => _owners.isNotEmpty;

  Future<void> start(Object owner) async {
    final wasRinging = isRinging;
    _owners.add(owner);
    if (wasRinging) return;

    _cutoff?.cancel();
    _cutoff = Timer(maxRing, stopAll);
    _buzz?.cancel();
    HapticFeedback.heavyImpact();
    _buzz = Timer.periodic(const Duration(seconds: 2), (_) => HapticFeedback.heavyImpact());

    if (debugStart != null) return debugStart!();
    try {
      final p = _player ??= AudioPlayer(playerId: 'booking_ringer');
      await p.setAudioContext(AudioContext(
        // Ring through the silent switch / at ring volume, like a phone call.
        iOS: AudioContextIOS(
          category: AVAudioSessionCategory.playback,
          options: const {AVAudioSessionOptions.duckOthers},
        ),
        android: const AudioContextAndroid(
          usageType: AndroidUsageType.notificationRingtone,
          contentType: AndroidContentType.sonification,
          audioFocus: AndroidAudioFocus.gainTransientMayDuck,
        ),
      ));
      await p.setReleaseMode(ReleaseMode.loop);
      if (!isRinging) return; // stopped while setting up
      await p.play(AssetSource('sounds/booking.wav'), volume: 1.0);
    } catch (e) {
      AppLog.w('Ringer', 'could not play booking ring: $e');
    }
  }

  Future<void> stop(Object owner) async {
    if (!_owners.remove(owner) || isRinging) return;
    await _silence();
  }

  Future<void> stopAll() async {
    if (_owners.isEmpty && _cutoff == null) return;
    _owners.clear();
    await _silence();
  }

  Future<void> _silence() async {
    _cutoff?.cancel();
    _cutoff = null;
    _buzz?.cancel();
    _buzz = null;
    if (debugStop != null) return debugStop!();
    try {
      await _player?.stop();
    } catch (e) {
      AppLog.w('Ringer', 'could not stop booking ring: $e');
    }
  }
}
