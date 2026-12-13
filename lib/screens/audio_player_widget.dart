import 'package:flutter/material.dart';
import 'dart:async';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:repertoire/services/pitch_controllable_player.dart'; // Import the new player
import 'package:repertoire/utils/media_playback_settings.dart';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/app_logger.dart';
import 'package:repertoire/l10n/l10n.dart';
import '../models/music_piece.dart'; // Import MusicPiece
import '../models/bookmark.dart'; // Import Bookmark
import '../database/music_piece_repository.dart'; // Import MusicPieceRepository
import 'package:uuid/uuid.dart'; // For generating unique IDs
import '../models/media_type.dart'; // Used in _initAudio
import 'package:audio_service/audio_service.dart'; // Import for MediaItem

class AudioPlayerWidget extends StatefulWidget {
  final MusicPiece musicPiece; // The music piece containing audio and bookmarks
  final int mediaItemIndex; // Index of the audio media item to play

  const AudioPlayerWidget({
    super.key,
    required this.musicPiece,
    required this.mediaItemIndex,
  });

  @override
  State<AudioPlayerWidget> createState() => _AudioPlayerWidgetState();
}

/// The state class for [AudioPlayerWidget].
/// Manages the audio player, its state, and the speed/pitch controls.
class _AudioPlayerWidgetState extends State<AudioPlayerWidget> {
  final PitchControllablePlayer _player =
      PitchControllablePlayer(); // Use the new player
  double _speed = 1.0; // Current playback speed.
  double _pitch = 0.0; // Current pitch in half-step units.
  bool _isInitialized =
      false; // Whether the audio source was successfully initialized.
  String? _errorMessage; // Specific error message if initialization fails.
  List<Bookmark> _bookmarks = []; // List of bookmarks for the current audio.
  final MusicPieceRepository _repository =
      MusicPieceRepository(); // Repository for saving music piece.
  final Uuid _uuid = Uuid(); // For generating unique bookmark IDs.
  late Future<void> _playerInitFuture;
  Timer? _skipTimer;
  Timer? _delayTimer;
  double _delaySeconds = 0.0;
  bool _isSettingDelay = false;
  bool _isCountingDown = false;
  double? _dragValue;
  Duration? _targetSeekPosition;

  String get _currentMediaItemId =>
      widget.musicPiece.mediaItems[widget.mediaItemIndex].id;

  bool get _isCurrentlyLoadedInPlayer =>
      _player.currentMediaId == _currentMediaItemId;

  @override
  void initState() {
    super.initState();
    final currentMediaId = _currentMediaItemId;
    _bookmarks = widget.musicPiece.bookmarks
        .where((b) => b.mediaItemId == currentMediaId || b.mediaItemId == null)
        .toList();
    _playerInitFuture = _initializeSequence();
  }

  @override
  void didUpdateWidget(AudioPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaItemIndex < oldWidget.musicPiece.mediaItems.length) {
      final oldMediaId =
          oldWidget.musicPiece.mediaItems[oldWidget.mediaItemIndex].id;
      final newMediaId = _currentMediaItemId;
      if (oldMediaId != newMediaId) {
        _bookmarks = widget.musicPiece.bookmarks
            .where((b) => b.mediaItemId == newMediaId || b.mediaItemId == null)
            .toList();
        _loadSettings();
      }
    }
  }

  Future<void> _playAudio(bool isMyAudio) async {
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      if (!_isInitialized || !isMyAudio) {
        await _initAudio();
      } else {
        await _player.play();
      }
    } catch (e) {
      AppLogger.log('AudioPlayerWidget: Error in play button: $e');
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.errorPlayingAudio(e.toString()))),
      );
    }
  }

  void _startSettingDelay() {
    setState(() {
      _isSettingDelay = true;
      _delaySeconds = 0.0;
    });
    
    _delayTimer?.cancel();
    _delayTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (mounted) {
        setState(() {
          _delaySeconds += 0.10; // Count up at double speed (2 seconds per real second)
        });
      }
    });
  }

  void _stopSettingDelayAndStartCountdown(bool isMyAudio) {
    _delayTimer?.cancel();
    if (_delaySeconds < 0.5) {
      // Didn't hold long enough, treat as a normal tap
      setState(() {
        _isSettingDelay = false;
        _isCountingDown = false;
      });
      _playAudio(isMyAudio);
      return;
    }

    setState(() {
      _isSettingDelay = false;
      _isCountingDown = true;
      _delaySeconds = _delaySeconds.ceilToDouble(); // Start cleanly at full seconds
    });

    _delayTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (mounted) {
        setState(() {
          _delaySeconds -= 0.05;
          if (_delaySeconds <= 0) {
            _delaySeconds = 0;
            _isCountingDown = false;
            timer.cancel();
            _playAudio(isMyAudio);
          }
        });
      }
    });
  }

  void _cancelDelay() {
    _delayTimer?.cancel();
    if (mounted) {
      setState(() {
        _isSettingDelay = false;
        _isCountingDown = false;
        _delaySeconds = 0.0;
      });
    }
  }

  void _skip(bool forward, {int seconds = 1, bool fine = false}) {
    if (!_isInitialized) return;
    
    // Use target seek position if a seek is already in progress, 
    // otherwise use the player's actual position.
    final current = _targetSeekPosition ?? _player.player.position;
    final duration = _player.player.duration ?? Duration.zero;
    final amount = fine
        ? const Duration(milliseconds: 200)
        : Duration(seconds: seconds);

    Duration newPos;
    if (forward) {
      newPos = current + amount;
      if (newPos > duration) newPos = duration;
    } else {
      newPos = current - amount;
      if (newPos < Duration.zero) newPos = Duration.zero;
    }

    _targetSeekPosition = newPos;
    _player.player.seek(newPos).then((_) {
      if (mounted && _targetSeekPosition == newPos) {
        // Clear target once the exact seek completes
        _targetSeekPosition = null;
      }
    });
  }

  bool _wasPlayingBeforeScrub = false;

  void _startSkipTimer(bool forward, bool fine) {
    _skipTimer?.cancel();
    
    // Remember play state and pause to avoid jittery audio playback during continuous scrub
    _wasPlayingBeforeScrub = _player.player.playing;
    if (_wasPlayingBeforeScrub) {
      _player.player.pause();
    }
    
    _skip(forward, fine: fine);

    // Use a periodic timer for rapid skipping
    _skipTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      _skip(forward, fine: fine);
    });
  }

  void _stopSkipTimer() {
    _skipTimer?.cancel();
    _skipTimer = null;
    
    // Resume playback if it was playing before scrubbing
    if (_wasPlayingBeforeScrub) {
      _player.player.play();
      _wasPlayingBeforeScrub = false;
    }
  }

  Future<void> _initializeSequence() async {
    await _player.initialize();
    await _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final mediaId = _currentMediaItemId;

    final speed = MediaPlaybackSettings.getDouble(
      prefs,
      prefix: MediaPlaybackSettings.audioSpeedPrefix,
      mediaItemId: mediaId,
      musicPieceId: widget.musicPiece.id,
      defaultValue: 1.0,
    );
    final pitch = MediaPlaybackSettings.getDouble(
      prefs,
      prefix: MediaPlaybackSettings.audioPitchPrefix,
      mediaItemId: mediaId,
      musicPieceId: widget.musicPiece.id,
      defaultValue: 0.0,
    );

    if (mounted) {
      setState(() {
        _speed = speed;
        _pitch = pitch;
      });
    }

    // Only apply to the shared singleton player if this widget's audio is loaded
    if (_isCurrentlyLoadedInPlayer) {
      try {
        await _player.setSpeed(_speed);
        await _player.setPitch(_pitch); // Directly set semitones
        AppLogger.log(
          'AudioPlayerWidget: Settings loaded and applied - Speed: $_speed, Pitch: $_pitch',
        );
      } catch (e) {
        AppLogger.log('AudioPlayerWidget: Error applying settings: $e');
      }
    } else {
      AppLogger.log(
        'AudioPlayerWidget: Settings loaded - Speed: $_speed, Pitch: $_pitch',
      );
    }
  }

  /// Saves the current speed and pitch settings to [SharedPreferences].
  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final mediaId = _currentMediaItemId;
    await MediaPlaybackSettings.setDouble(
      prefs,
      prefix: MediaPlaybackSettings.audioSpeedPrefix,
      mediaItemId: mediaId,
      value: _speed,
    ); // Save current playback speed.
    await MediaPlaybackSettings.setDouble(
      prefs,
      prefix: MediaPlaybackSettings.audioPitchPrefix,
      mediaItemId: mediaId,
      value: _pitch,
    ); // Save current pitch setting.
    AppLogger.log(
      'AudioPlayerWidget: Settings saved for $mediaId - Speed: $_speed, Pitch: $_pitch',
    );
  }

  Future<void> _initAudio() async {
    // Removed audioPlayerService parameter
    try {
      final audioMediaItem =
          widget.musicPiece.mediaItems[widget.mediaItemIndex];
      if (audioMediaItem.type != MediaType.audio) {
        throw Exception(
          'Media item at index ${widget.mediaItemIndex} is not an audio type.',
        );
      }

      final audioPath = audioMediaItem.pathOrUrl;

      AppLogger.log(
        'AudioPlayerWidget: Initializing audio with path: $audioPath',
      );

      if (Platform.isWindows &&
          (audioPath.startsWith('http') || audioPath.contains('%'))) {
        AppLogger.log(
          'AudioPlayerWidget: Windows limitation with URL/encoded paths',
        );
      }

      // Validate file extension
      final validExtensions = [
        '.mp3',
        '.wav',
        '.aac',
        '.m4a',
        '.ogg',
        '.flac',
        '.wma',
        '.amr',
      ];
      final hasValidExtension = validExtensions.any(
        (ext) => audioPath.toLowerCase().endsWith(ext),
      );

      if (!hasValidExtension) {
        AppLogger.log(
          'AudioPlayerWidget: Invalid audio file extension: $audioPath',
        );
        if (mounted) {
          setState(() {
            _errorMessage = context.l10n.invalidAudioFileType(
              validExtensions.join(', '),
            );
            _isInitialized = false;
          });
        }
        return;
      }

      // Validate file path for special characters that might cause issues
      if (audioPath.contains('*') ||
          audioPath.contains('?') ||
          audioPath.contains('<') ||
          audioPath.contains('>')) {
        AppLogger.log(
          'AudioPlayerWidget: Warning - File path contains special characters that may cause issues',
        );
      }

      // Check if file exists
      final file = File(audioPath);
      if (!await file.exists()) {
        AppLogger.log(
          'AudioPlayerWidget: Audio file does not exist: $audioPath',
        );
        setState(() {
          _errorMessage = context.l10n.audioFileDoesNotExist;
          _isInitialized = false;
        });
        return;
      }

      AppLogger.log(
        'AudioPlayerWidget: Audio file exists, size: ${await file.length()} bytes',
      );

      if (!mounted) return;

      // Load and play the audio with error handling for threading issues
      Uri? artUri;
      if (widget.musicPiece.thumbnailPath != null) {
        final file = File(widget.musicPiece.thumbnailPath!);
        if (await file.exists()) {
          artUri = Uri.file(widget.musicPiece.thumbnailPath!);
        }
      }

      await _player.setUrl(
        audioPath,
        mediaItemId: audioMediaItem.id,
        title: widget.musicPiece.title,
        artist: widget.musicPiece.artistComposer,
        artUri: artUri,
      ); // Use setUrl from PitchControllablePlayer

      if (!mounted) return;

      await _player.play();

      // Small delay to allow the player to stabilize (helps with threading issues)
      await Future.delayed(const Duration(milliseconds: 150));

      if (!mounted) return;

      // Apply current speed and pitch settings after loading
      await _player.setSpeed(_speed);
      await _player.setPitch(_pitch); // Directly set semitones

      AppLogger.log('AudioPlayerWidget: Audio initialized successfully');
      if (mounted) {
        setState(() {
          _isInitialized = true;
          _errorMessage = null;
        });
      }
    } catch (e) {
      AppLogger.log('AudioPlayerWidget: Error initializing audio: $e');
      if (mounted) {
        setState(() {
          _errorMessage = context.l10n.errorInitializingAudio(e.toString());
          _isInitialized = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _saveBookmarks(); // Save bookmarks when the widget is disposed.
    _skipTimer?.cancel();
    _delayTimer?.cancel();
    // Only stop the shared singleton player if this widget's audio is loaded
    if (_isCurrentlyLoadedInPlayer) {
      _player.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final audioMediaItem = widget.musicPiece.mediaItems[widget.mediaItemIndex];

    return FutureBuilder<void>(
      future: _playerInitFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(
                context.l10n.errorInitializingPlayer(snapshot.error.toString()),
                style: const TextStyle(color: Colors.red),
                textAlign: TextAlign.center,
              ),
            ),
          );
        }

        // Show error state if audio failed to initialize
        if (_errorMessage != null) {
          return Column(
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 64.0),
              const SizedBox(height: 8.0),
              Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.red),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8.0),
              Text(
                context.l10n.pathValue(audioMediaItem.pathOrUrl),
                style: const TextStyle(fontSize: 12.0, color: Colors.grey),
                textAlign: TextAlign.center,
              ),
            ],
          );
        }

        return StreamBuilder<MediaItem?>(
          stream: _player.mediaItemStream,
          builder: (context, mediaItemSnapshot) {
            final currentMediaId = mediaItemSnapshot.data?.id;
            // Check if this widget is the one currently loaded in the player
            final isMyAudio = currentMediaId == audioMediaItem.id;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StreamBuilder<ja.PlayerState>(
                  stream: _player.playerStateStream, // Use new player's stream
                  builder: (context, snapshot) {
                    final playerState = snapshot.data;
                    final processingState = playerState?.processingState;
                    final playing = playerState?.playing;

                    // Only show loading/playing state if it's OUR audio
                    final isProcessing =
                        isMyAudio &&
                        (processingState == ja.ProcessingState.loading ||
                            processingState == ja.ProcessingState.buffering);
                    final isPlaying = isMyAudio && (playing == true);
                    final isCompleted =
                        isMyAudio &&
                        (processingState == ja.ProcessingState.completed);

                    // Define the main control button based on state
                    Widget mainButton;
                    if (isProcessing) {
                      mainButton = const SizedBox(
                        width: 80.0,
                        height: 80.0,
                        child: Center(child: CircularProgressIndicator()),
                      );
                    } else if (isCompleted) {
                      mainButton = IconButton(
                        icon: const Icon(Icons.replay),
                        iconSize: 64.0,
                        onPressed: () => _player.player.seek(Duration.zero),
                      );
                    } else if (isPlaying) {
                      mainButton = IconButton(
                        icon: const Icon(Icons.pause),
                        iconSize: 64.0,
                        onPressed: _player.pause,
                      );
                    } else {
                      mainButton = GestureDetector(
                        onTap: (_isSettingDelay || _isCountingDown) ? _cancelDelay : () => _playAudio(isMyAudio),
                        onLongPressStart: (_isSettingDelay || _isCountingDown) ? null : (_) => _startSettingDelay(),
                        onLongPressEnd: _isSettingDelay ? (_) => _stopSettingDelayAndStartCountdown(isMyAudio) : null,
                        child: (_isSettingDelay || _isCountingDown)
                            ? SizedBox(
                                width: 80.0,
                                height: 80.0,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    SizedBox(
                                      width: 64.0,
                                      height: 64.0,
                                      child: CircularProgressIndicator(
                                        value: (_delaySeconds % 1.0 == 0.0 && _delaySeconds > 0) ? 1.0 : (_delaySeconds % 1.0),
                                        strokeWidth: 6.0,
                                        backgroundColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.2),
                                        valueColor: AlwaysStoppedAnimation<Color>(Theme.of(context).colorScheme.primary),
                                      ),
                                    ),
                                    Text(
                                      _delaySeconds.toStringAsFixed(2),
                                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              )
                            : const Padding(
                                padding: EdgeInsets.all(8.0),
                                child: Icon(Icons.play_arrow, size: 64.0),
                              ),
                      );
                    }

                    // Return the Row with Skip buttons and Main button
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Rewind 5s Button
                        IconButton(
                          icon: const Icon(Icons.replay_5),
                          iconSize: 32.0,
                          tooltip: context.l10n.rewind5s,
                          onPressed: isMyAudio
                              ? () => _skip(false, seconds: 5)
                              : null,
                        ),
                        // Rewind 1s / Fine Button (Hold for fine)
                        Tooltip(
                          message: context.l10n.rewind1sHoldFor50msFineSkip,
                          child: GestureDetector(
                            onTap: isMyAudio ? () => _skip(false) : null,
                            onLongPressStart: isMyAudio
                                ? (_) => _startSkipTimer(false, true)
                                : null,
                            onLongPressEnd: (_) => _stopSkipTimer(),
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Icon(
                                Icons.chevron_left,
                                size: 28.0,
                                color: isMyAudio
                                    ? colorScheme.primary
                                    : colorScheme.onSurface.withValues(
                                        alpha: 0.3,
                                      ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        mainButton,
                        const SizedBox(width: 8),
                        // Forward 1s / Fine Button (Hold for fine)
                        Tooltip(
                          message: context.l10n.forward1sHoldFor50msFineSkip,
                          child: GestureDetector(
                            onTap: isMyAudio ? () => _skip(true) : null,
                            onLongPressStart: isMyAudio
                                ? (_) => _startSkipTimer(true, true)
                                : null,
                            onLongPressEnd: (_) => _stopSkipTimer(),
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Icon(
                                Icons.chevron_right,
                                size: 28.0,
                                color: isMyAudio
                                    ? colorScheme.primary
                                    : colorScheme.onSurface.withValues(
                                        alpha: 0.3,
                                      ),
                              ),
                            ),
                          ),
                        ),
                        // Forward 5s Button
                        isCompleted
                            ? const SizedBox(width: 48.0)
                            : IconButton(
                                icon: const Icon(Icons.forward_5),
                                iconSize: 32.0,
                                tooltip: context.l10n.forward5s,
                                onPressed: isMyAudio
                                    ? () => _skip(true, seconds: 5)
                                    : null,
                              ),
                      ],
                    );
                  },
                ),

                // Position/Duration Slider
                StreamBuilder<Duration?>(
                  // Changed to Duration?
                  stream: _player
                      .durationStream, // Use new player's duration stream
                  builder: (context, snapshot) {
                    // Only show duration if it's my audio
                    final duration = isMyAudio
                        ? (snapshot.data ?? Duration.zero)
                        : Duration.zero;

                    return StreamBuilder<Duration>(
                      stream: _player
                          .positionStream, // Use new player's position stream
                      builder: (context, snapshot) {
                        // Only show position if it's my audio
                        final position = isMyAudio
                            ? (snapshot.data ?? Duration.zero)
                            : Duration.zero;

                        final min = 0.0;
                        final max = duration.inMilliseconds.toDouble();
                        final value = position.inMilliseconds
                            .clamp(min, max)
                            .toDouble();

                        return Column(
                          children: [
                            Slider(
                              min: min,
                              max: max > 0
                                  ? max
                                  : 1.0, // Prevent division by zero
                              value: _dragValue ?? (max > 0 ? value : 0.0),
                              onChangeStart: (isMyAudio && max > 0)
                                  ? (value) {
                                      setState(() {
                                        _dragValue = value;
                                      });
                                    }
                                  : null,
                              onChanged: (isMyAudio && max > 0)
                                  ? (value) {
                                      setState(() {
                                        _dragValue = value;
                                      });
                                    }
                                  : null,
                              onChangeEnd: (isMyAudio && max > 0)
                                  ? (value) {
                                      _player.player.seek(
                                        Duration(milliseconds: value.toInt()),
                                      ); // Use new player's seek
                                      setState(() {
                                        _dragValue = null;
                                      });
                                    }
                                  : null, // Disable slider if not my audio
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16.0,
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(_formatDuration(position)),
                                  Text(_formatDuration(duration)),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),

                // Speed Control
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Row(
                    children: [
                      Text(context.l10n.speed),
                      Expanded(
                        child: Slider(
                          min: 0.2,
                          max: 2.5,
                          value: _speed,
                          divisions: 23, // 0.2 to 2.5 in 0.1 increments
                          label: _speed.toStringAsFixed(1),
                          onChanged: (value) async {
                            setState(() {
                              _speed = value;
                            });
                            // Only apply to player if we are currently controlling it
                            if (isMyAudio) {
                              await _player.setSpeed(value);
                            }
                            await _saveSettings();
                          },
                        ),
                      ),
                      Text(
                        context.l10n.speedMultiplier(_speed.toStringAsFixed(1)),
                      ),
                    ],
                  ),
                ),

                // Pitch Control
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Row(
                    children: [
                      Text(context.l10n.pitch),
                      Expanded(
                        child: Slider(
                          min: -12.0, // One octave down
                          max: 12.0, // One octave up
                          value: _pitch,
                          divisions: 24,
                          label: _getPitchDisplayString(_pitch),
                          onChanged: (value) async {
                            setState(() {
                              _pitch = value;
                            });
                            // Only apply to player if we are currently controlling it
                            if (isMyAudio) {
                              await _player.setPitch(value);
                            }
                            await _saveSettings();
                          },
                        ),
                      ),
                      Text(_getPitchDisplayString(_pitch)),
                    ],
                  ),
                ),

                // Reset Controls Button
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      setState(() {
                        _speed = 1.0;
                        _pitch = 0.0;
                      });
                      if (isMyAudio) {
                        await _player.setSpeed(1.0);
                        await _player.setPitch(0.0);
                      }
                      await _saveSettings();
                    },
                    icon: const Icon(Icons.restore),
                    label: Text(context.l10n.resetControls),
                  ),
                ),

                // Add Bookmark Button
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 8.0,
                  ),
                  child: ElevatedButton.icon(
                    onPressed: isMyAudio
                        ? _addBookmark
                        : null, // Disable if not playing
                    icon: const Icon(Icons.bookmark_add),
                    label: Text(context.l10n.addBookmark),
                  ),
                ),

                // Bookmarks List
                if (_bookmarks.isNotEmpty)
                  ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _bookmarks.length,
                    itemBuilder: (context, index) {
                      final bookmark = _bookmarks[index];
                      return Dismissible(
                        key: Key(bookmark.id),
                        direction: DismissDirection.endToStart,
                        onDismissed: (direction) {
                          _removeBookmark(bookmark.id);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                context.l10n.bookmarkDismissed(bookmark.name),
                              ),
                            ),
                          );
                        },
                        background: Container(
                          color: Colors.red,
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.symmetric(horizontal: 20.0),
                          child: const Icon(Icons.delete, color: Colors.white),
                        ),
                        child: GestureDetector(
                          onDoubleTap: () async {
                            final controller = TextEditingController(
                              text: bookmark.name,
                            );
                            final newName = await showDialog<String>(
                              context: context,
                              builder: (context) => AlertDialog(
                                title: Text(context.l10n.renameBookmark),
                                content: TextField(
                                  controller: controller,
                                  autofocus: true,
                                  onSubmitted: (value) =>
                                      Navigator.of(context).pop(value),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
                                    child: Text(context.l10n.cancel),
                                  ),
                                  TextButton(
                                    onPressed: () => Navigator.of(
                                      context,
                                    ).pop(controller.text),
                                    child: Text(context.l10n.rename),
                                  ),
                                ],
                              ),
                            );
                            if (newName != null &&
                                newName.isNotEmpty &&
                                newName != bookmark.name) {
                              _renameBookmark(bookmark.id, newName);
                            }
                          },
                          child: ListTile(
                            title: Text(bookmark.name),
                            subtitle: Text(_formatDuration(bookmark.timestamp)),
                            onTap: isMyAudio
                                ? () => _seekToBookmark(bookmark.timestamp)
                                : null, // Disable if not my audio
                            trailing: IconButton(
                              icon: const Icon(Icons.delete),
                              tooltip: context.l10n.deleteBookmark,
                              onPressed: () {
                                _removeBookmark(bookmark.id);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      context.l10n.bookmarkDeleted(
                                        bookmark.name,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        );
      },
    );
  }

  String _getPitchDisplayString(double semitones) {
    if (semitones == 0) return context.l10n.normal;
    return '${semitones > 0 ? '+' : ''}${semitones.round()} st';
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    String oneDigitMillis = (duration.inMilliseconds.remainder(1000) ~/ 100).toString();
    if (duration.inHours > 0) {
      return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds.$oneDigitMillis";
    } else {
      return "$twoDigitMinutes:$twoDigitSeconds.$oneDigitMillis";
    }
  }

  // Bookmark Management Methods
  Future<void> _addBookmark() async {
    // Guard: ensure audio is loaded before adding a bookmark
    if (!_isInitialized || _player.player.duration == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.audioNotLoadedYetPleaseWait)),
        );
      }
      return;
    }
    final currentMediaId =
        widget.musicPiece.mediaItems[widget.mediaItemIndex].id;
    final currentPosition =
        _player.player.position; // Use new player's position
    final newBookmark = Bookmark(
      id: _uuid.v4(),
      timestamp: currentPosition,
      name: context.l10n.bookmarkDefaultName(_bookmarks.length + 1),
      mediaItemId: currentMediaId,
    );

    setState(() {
      _bookmarks.add(newBookmark);
      _bookmarks.sort(
        (a, b) => a.timestamp.compareTo(b.timestamp),
      ); // Keep sorted
    });
    await _saveBookmarks();
  }

  Future<void> _removeBookmark(String bookmarkId) async {
    setState(() {
      _bookmarks.removeWhere((bookmark) => bookmark.id == bookmarkId);
    });
    await _saveBookmarks();
  }

  Future<void> _renameBookmark(String bookmarkId, String newName) async {
    setState(() {
      final index = _bookmarks.indexWhere(
        (bookmark) => bookmark.id == bookmarkId,
      );
      if (index != -1) {
        _bookmarks[index] = _bookmarks[index].copyWith(name: newName);
      }
    });
    await _saveBookmarks();
  }

  void _seekToBookmark(Duration timestamp) {
    _player.player.seek(timestamp); // Use new player's seek
  }

  Future<void> _saveBookmarks() async {
    // Fetch latest piece to avoid overwriting other widgets' changes
    final latestPiece = await _repository.getMusicPieceById(
      widget.musicPiece.id,
    );
    if (latestPiece == null) return;

    final currentMediaId =
        widget.musicPiece.mediaItems[widget.mediaItemIndex].id;

    // Get bookmarks that do NOT belong to this audio file (preserve them)
    // We are managing bookmarks with (id == current OR id == null).
    // So "others" are those where (id != current AND id != null).
    final otherBookmarks = latestPiece.bookmarks
        .where((b) => b.mediaItemId != currentMediaId && b.mediaItemId != null)
        .toList();

    // Combine with our current list (which includes new ones and legacy ones)
    final allBookmarks = [...otherBookmarks, ..._bookmarks];

    final updatedMusicPiece = latestPiece.copyWith(bookmarks: allBookmarks);
    await _repository.updateMusicPiece(updatedMusicPiece);
    AppLogger.log(
      'AudioPlayerWidget: Bookmarks saved for ${widget.musicPiece.title}',
    );
  }
}
