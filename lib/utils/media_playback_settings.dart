import 'package:shared_preferences/shared_preferences.dart';

/// Persists per-media-item playback settings (speed and pitch) with fallback
/// to legacy piece-level keys for backward compatibility.
class MediaPlaybackSettings {
  static const String audioSpeedPrefix = 'audio_speed_';
  static const String audioPitchPrefix = 'audio_pitch_';
  static const String videoSpeedPrefix = 'video_playback_speed_';
  static const String videoPitchPrefix = 'video_pitch_';

  /// Reads a setting stored under `$prefix$mediaItemId`, falling back to the
  /// legacy `$prefix$musicPieceId` key if unset, and then to [defaultValue].
  static double getDouble(
    SharedPreferences prefs, {
    required String prefix,
    required String mediaItemId,
    required String musicPieceId,
    required double defaultValue,
  }) {
    return prefs.getDouble('$prefix$mediaItemId') ??
        prefs.getDouble('$prefix$musicPieceId') ??
        defaultValue;
  }

  /// Writes a setting specifically for [mediaItemId].
  static Future<void> setDouble(
    SharedPreferences prefs, {
    required String prefix,
    required String mediaItemId,
    required double value,
  }) async {
    await prefs.setDouble('$prefix$mediaItemId', value);
  }
}
