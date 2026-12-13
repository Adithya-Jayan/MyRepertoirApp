import 'package:flutter_test/flutter_test.dart';
import 'package:repertoire/utils/media_playback_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('MediaPlaybackSettings', () {
    const pieceId = 'piece-1';
    const mediaIdA = 'media-a';
    const mediaIdB = 'media-b';

    test('returns default value when neither item nor piece key exists', () async {
      final prefs = await SharedPreferences.getInstance();

      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioPitchPrefix,
          mediaItemId: mediaIdA,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        0.0,
      );
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioSpeedPrefix,
          mediaItemId: mediaIdA,
          musicPieceId: pieceId,
          defaultValue: 1.0,
        ),
        1.0,
      );
    });

    test('isolates pitch and speed per mediaItem within the same piece', () async {
      final prefs = await SharedPreferences.getInstance();

      await MediaPlaybackSettings.setDouble(
        prefs,
        prefix: MediaPlaybackSettings.audioPitchPrefix,
        mediaItemId: mediaIdA,
        value: 3.0,
      );
      await MediaPlaybackSettings.setDouble(
        prefs,
        prefix: MediaPlaybackSettings.audioSpeedPrefix,
        mediaItemId: mediaIdA,
        value: 0.8,
      );

      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioPitchPrefix,
          mediaItemId: mediaIdA,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        3.0,
      );
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioSpeedPrefix,
          mediaItemId: mediaIdA,
          musicPieceId: pieceId,
          defaultValue: 1.0,
        ),
        0.8,
      );

      // Sibling audio item in the same piece remains at defaults.
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioPitchPrefix,
          mediaItemId: mediaIdB,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        0.0,
      );
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioSpeedPrefix,
          mediaItemId: mediaIdB,
          musicPieceId: pieceId,
          defaultValue: 1.0,
        ),
        1.0,
      );
    });

    test('isolates video pitch and speed per mediaItem within the same piece', () async {
      final prefs = await SharedPreferences.getInstance();

      await MediaPlaybackSettings.setDouble(
        prefs,
        prefix: MediaPlaybackSettings.videoPitchPrefix,
        mediaItemId: mediaIdA,
        value: -2.0,
      );
      await MediaPlaybackSettings.setDouble(
        prefs,
        prefix: MediaPlaybackSettings.videoSpeedPrefix,
        mediaItemId: mediaIdA,
        value: 1.2,
      );

      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.videoPitchPrefix,
          mediaItemId: mediaIdA,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        -2.0,
      );
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.videoPitchPrefix,
          mediaItemId: mediaIdB,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        0.0,
      );
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.videoSpeedPrefix,
          mediaItemId: mediaIdB,
          musicPieceId: pieceId,
          defaultValue: 1.0,
        ),
        1.0,
      );
    });

    test('falls back to legacy piece-level key and lets per-item writes override independently', () async {
      SharedPreferences.setMockInitialValues({
        '${MediaPlaybackSettings.audioPitchPrefix}$pieceId': 2.0,
        '${MediaPlaybackSettings.videoPitchPrefix}$pieceId': -1.0,
      });
      final prefs = await SharedPreferences.getInstance();

      // Both items inherit legacy piece-level pitch before being edited.
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioPitchPrefix,
          mediaItemId: mediaIdA,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        2.0,
      );
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioPitchPrefix,
          mediaItemId: mediaIdB,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        2.0,
      );

      // Updating item A (even resetting to 0.0) overrides only item A.
      await MediaPlaybackSettings.setDouble(
        prefs,
        prefix: MediaPlaybackSettings.audioPitchPrefix,
        mediaItemId: mediaIdA,
        value: 0.0,
      );

      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioPitchPrefix,
          mediaItemId: mediaIdA,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        0.0,
      );
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.audioPitchPrefix,
          mediaItemId: mediaIdB,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        2.0,
      );
      expect(
        MediaPlaybackSettings.getDouble(
          prefs,
          prefix: MediaPlaybackSettings.videoPitchPrefix,
          mediaItemId: mediaIdA,
          musicPieceId: pieceId,
          defaultValue: 0.0,
        ),
        -1.0,
      );
    });
  });
}
