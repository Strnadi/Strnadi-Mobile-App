import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:strnadi/api/models/classification_result.dart';
import 'package:strnadi/api/services/part_analysis_api.dart';
import 'package:strnadi/config/config.dart';
import 'package:strnadi/localization/localization.dart';
import 'package:strnadi/logging/telemetry_session.dart';
import 'song_browser.dart';

/// The part id and song times both belong to the original server audio part.
class ServerSongReview extends StatefulWidget {
  const ServerSongReview({
    super.key,
    required this.partId,
    required this.partNumber,
    required this.environment,
    this.load = PartAnalysisApi.fetch,
  });
  final int partId, partNumber;
  final String environment;
  final Future<ClassificationResult?> Function(int, CancelToken) load;
  @override
  State<ServerSongReview> createState() => _ServerSongReviewState();
}

class _ServerSongReviewState extends State<ServerSongReview> {
  final _generation = TelemetrySession.foreground.generation;
  AsyncSnapshot<ClassificationResult?> _result = const AsyncSnapshot.nothing();
  CancelToken? _cancel;
  bool get _isCurrent =>
      widget.environment == Config.dataEnvironment &&
      _generation == TelemetrySession.foreground.generation;

  void _reset() {
    _cancel?.cancel();
    _cancel = null;
    _result = const AsyncSnapshot.nothing();
  }

  Future<void> _load(bool open) async {
    setState(_reset);
    if (!open || !_isCurrent) return;
    final cancel = CancelToken();
    _cancel = cancel;
    setState(() => _result = const AsyncSnapshot.waiting());
    final AsyncSnapshot<ClassificationResult?> snapshot;
    try {
      final result = await widget.load(widget.partId, cancel);
      snapshot = AsyncSnapshot.withData(ConnectionState.done, result);
    } catch (error, stack) {
      if (mounted && !cancel.isCancelled && _isCurrent) {
        setState(
          () => _result = AsyncSnapshot.withError(
            ConnectionState.done,
            error,
            stack,
          ),
        );
      }
      return;
    }
    if (mounted && !cancel.isCancelled && _isCurrent) {
      setState(() => _result = snapshot);
    }
  }

  @override
  void didUpdateWidget(ServerSongReview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.partId != widget.partId) _reset();
  }

  @override
  void dispose() {
    _reset();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isCurrent) return const SizedBox.shrink();
    return ExpansionTile(
      key: ValueKey(widget.partId),
      title: Text('${t('songAnalysis.serverPart')} ${widget.partNumber}'),
      onExpansionChanged: _load,
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      children: [
        if (_result.connectionState != ConnectionState.none) _content(),
      ],
    );
  }

  Widget _content() {
    if (_result.connectionState != ConnectionState.done) {
      return const LinearProgressIndicator();
    }
    if (_result.hasError) {
      return Column(
        children: [
          Text(t('songAnalysis.serverError')),
          TextButton(
            onPressed: () => _load(true),
            child: Text(t('songAnalysis.retry')),
          ),
        ],
      );
    }
    final result = _result.data;
    if (result == null) {
      return Text(t('songAnalysis.serverUnavailable'));
    }
    if (result.segments.isEmpty) {
      return Text(t('songAnalysis.serverEmpty'));
    }
    return SongBrowser(
      songs: result.segments,
      translate: t,
      segmentDetails: (index) {
        final segment = result.segments[index];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (segment.isRepresentant == true)
              Text(t('songAnalysis.representative')),
            if (segment.elementSequence case final sequence?
                when sequence.isNotEmpty)
              Text('${t('songAnalysis.sequence')} · $sequence'),
          ],
        );
      },
    );
  }
}
