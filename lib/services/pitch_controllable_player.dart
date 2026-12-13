import 'dart:async';
import 'dart:math';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'audio_handler.dart';

class PitchControllablePlayer {
  static final PitchControllablePlayer _instance = PitchControllablePlayer._internal();
  factory PitchControllablePlayer() => _instance;
  
  PitchControllablePlayer._internal();

  static AudioPlayerHandler? _handler;
  static Future<void>? _initFuture;
  
  AudioPlayer get player {
    if (_handler == null) throw Exception("PitchControllablePlayer not initialized. Call initialize() first.");
    return _handler!.player;
  }

  Future<void> initialize() async {
    if (_handler != null) return;

    _initFuture ??= _initializeHandler();
    await _initFuture;
  }

  Future<void> _initializeHandler() async {
    _handler = await AudioService.init(
      builder: () => AudioPlayerHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.repertoire.audio',
        androidNotificationChannelName: 'Repertoire Audio',
        androidNotificationOngoing: true,
        androidNotificationIcon: 'drawable/ic_launcher_monochrome',
      ),
    );
  }

  Future<void> setPitch(double semitones) async {
    if (_handler == null) return;
    final pitchMultiplier = pow(2.0, semitones / 12.0).toDouble();
    await _handler!.player.setPitch(pitchMultiplier);
  }

  Future<void> setSpeed(double speed) async {
    if (_handler == null) return;
    await _handler!.player.setSpeed(speed);
  }

  Future<void> setUrl(
    String url, {
    String? mediaItemId,
    String? title,
    String? artist,
    Uri? artUri,
  }) async {
    if (_handler == null) return;
    
    // Update notification info first so it's ready when duration is available
    final item = MediaItem(
      id: mediaItemId ?? url,
      title: title ?? url.split('/').last,
      artist: artist,
      artUri: artUri,
    );
    await _handler!.updateMediaItem(item);

    await _handler!.setUrl(url);
  }

  /// Returns the currently loaded audio [MediaItem.id], if any.
  String? get currentMediaId => _handler?.mediaItem.value?.id;

  Future<void> play() async => _handler?.play();
  Future<void> pause() async => _handler?.pause();
  Future<void> stop() async => _handler?.stop();

  Stream<PlayerState> get playerStateStream => _handler?.player.playerStateStream ?? Stream.empty();
  Stream<Duration?> get durationStream => _handler?.player.durationStream ?? Stream.empty();
  Stream<Duration> get positionStream => _handler?.player.positionStream ?? Stream.empty();
  Stream<MediaItem?> get mediaItemStream => _handler?.mediaItem ?? Stream.empty();

  Future<void> dispose() async {
    await stop();
  }
}