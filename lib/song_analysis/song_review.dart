import 'dart:async';
import 'dart:isolate';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:strnadi/localization/localization.dart';
import 'package:strnadi/logging/app_logger.dart';
import 'song_analyzer.dart';
import 'song_browser.dart';
import 'song_audio.dart';
import 'song_decoder.dart';

final _logger = AppLogger(scope: 'songAnalysis');
// A minute of mono PCM16 completed within two seconds on the measured iPhone.
const autoAnalysisSecondsIOS = 60;
const autoAnalysisSecondsAndroid = 20;

Future<List<DetectedSong>> _work(
  String path,
  Uint8List detector,
  Uint8List classifier,
  SendPort ready,
) => Isolate.run(() async {
  var cancelled = false;
  final control = ReceivePort()
    ..listen((_) {
      cancelled = true;
    });
  ready.send(control.sendPort);
  try {
    return await analyzeSongs(
      path,
      detector,
      classifier,
      cancelled: () => cancelled,
    );
  } finally {
    control.close();
  }
});

/// Scoped to the open form. Leaving the form stops the scan at a block boundary.
class SongReview extends StatefulWidget {
  const SongReview({super.key, required this.path, this.automatic = true});
  final String path;
  final bool automatic;
  @override
  State<SongReview> createState() => _SongReviewState();
}

class _SongReviewState extends State<SongReview> {
  bool _busy = true, _failed = false;
  List<DetectedSong>? _songs;
  SendPort? _cancel;

  @override
  void initState() {
    super.initState();
    _busy = widget.automatic;
    if (widget.automatic) unawaited(_run(automatic: true));
  }

  @override
  void dispose() {
    _cancel?.send(true);
    super.dispose();
  }

  Future<void> _run({bool automatic = false}) async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    ReceivePort? ready;
    try {
      final source = await SongAudio.open(widget.path);
      final autoAnalysisSeconds = Platform.isIOS
          ? autoAnalysisSecondsIOS
          : autoAnalysisSecondsAndroid;
      if (!mounted ||
          automatic && source.length > autoAnalysisSeconds * modelRate) {
        return;
      }
      final models = await Future.wait([
        rootBundle.load(detectorAsset),
        rootBundle.load(classifierAsset),
      ]);
      if (!mounted) return;
      ready = ReceivePort()
        ..listen((port) {
          _cancel = port as SendPort;
          if (!mounted) _cancel?.send(true);
        });
      Uint8List bytes(ByteData data) =>
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final result = await _work(
        widget.path,
        bytes(models[0]),
        bytes(models[1]),
        ready.sendPort,
      );
      if (mounted) _songs = result;
    } catch (error, stack) {
      _logger.e(
        'Offline song analysis failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) _failed = true;
    } finally {
      ready?.close();
      _cancel = null;
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final songs = _songs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.graphic_eq, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t('songAnalysis.title'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_busy) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(t('songAnalysis.running')),
              ] else if (songs != null && songs.isNotEmpty)
                SongBrowser(songs: songs, translate: t)
              else if (songs != null)
                Text(t('songAnalysis.empty'))
              else ...[
                if (_failed) Text(t('songAnalysis.error')),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.graphic_eq),
                    onPressed: _run,
                    label: Text(
                      t(_failed ? 'songAnalysis.retry' : 'songAnalysis.start'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
