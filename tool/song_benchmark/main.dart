import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:strnadi/song_analysis/song_analyzer.dart';
import 'package:strnadi/song_analysis/song_browser.dart';
import 'package:strnadi/song_analysis/song_decoder.dart';

import 'benchmark_audio.dart';

const _channel = MethodChannel('strnadi/benchmark');
const benchmarkVersion = '1.0 · 9a1be79';
const _durations = [4, 20, 60];
late final Map<String, dynamic> _strings;
String t(String key) {
  dynamic value = _strings;
  for (final field in key.split('.')) {
    value = value[field];
  }
  return value as String;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final language =
      WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  final locale = ['en', 'de', 'cs'].contains(language) ? language : 'cs';
  _strings = jsonDecode(
    await rootBundle.loadString('assets/lang/$locale.json'),
  );
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xffa18413)),
      home: const BenchmarkPage(),
    ),
  );
}

Future<Uint8List> _generateWav(int seconds) =>
    Isolate.run(() => benchmarkWav(seconds));

Future<List<DetectedSong>> _measure(
  String path,
  Uint8List detector,
  Uint8List classifier,
) => Isolate.run(() => analyzeSongs(path, detector, classifier));

class BenchmarkPage extends StatefulWidget {
  const BenchmarkPage({super.key});
  @override
  State<BenchmarkPage> createState() => _BenchmarkPageState();
}

class _BenchmarkPageState extends State<BenchmarkPage> {
  String _model = '', _system = '', _failure = '';
  int _seconds = 0, _trial = 0;
  bool _busy = false;
  final _times = <int, List<int>>{};
  final _songs = <int, List<DetectedSong>>{};
  final _watch = Stopwatch();

  @override
  void initState() {
    super.initState();
    _loadDevice();
  }

  Future<void> _loadDevice() async {
    try {
      final device = (await _channel.invokeMapMethod<String, dynamic>(
        'device',
      ))!;
      final gib = (device['ram'] as int) / 1073741824;
      if (!mounted) return;
      setState(() {
        _model = device['model'] as String;
        _system =
            'Android ${device['android']} · API ${device['api']} · ${device['abi']} · ${gib.toStringAsFixed(1)} GiB';
      });
    } catch (e) {
      if (mounted) setState(() => _system = Platform.operatingSystemVersion);
    }
  }

  Future<void> _run() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failure = '';
      _seconds = 4;
      _trial = 0;
      _times.clear();
      _songs.clear();
    });
    Directory? folder;
    try {
      await _channel.invokeMethod<void>('keepScreenOn', true);
      folder = await Directory.systemTemp.createTemp('song-benchmark');
      for (final seconds in _durations) {
        setState(() {
          _seconds = seconds;
          _trial = 0;
        });
        final file = File('${folder.path}/$seconds.wav');
        await file.writeAsBytes(await _generateWav(seconds));
        final times = <int>[];
        for (int trial = 1; trial <= 3; trial++) {
          setState(() => _trial = trial);
          _watch
            ..reset()
            ..start();
          final models = await Future.wait([
            rootBundle.load(detectorAsset),
            rootBundle.load(classifierAsset),
          ]);
          Uint8List bytes(ByteData d) =>
              d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
          final songs = await _measure(
            file.path,
            bytes(models[0]),
            bytes(models[1]),
          );
          _watch.stop();
          times.add(_watch.elapsedMilliseconds);
          _songs[seconds] = songs;
        }
        setState(() => _times[seconds] = times);
      }
    } catch (e) {
      _watch.stop();
      setState(() => _failure = e.toString().split('\n').first);
    } finally {
      try {
        if (folder != null) await folder.delete(recursive: true);
      } finally {
        await _channel.invokeMethod<void>('keepScreenOn', false);
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  void _browse(List<DetectedSong> songs) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(t('songAnalysis.title'))),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SongBrowser(songs: songs, translate: t),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final completed =
        _times.length == _durations.length && !_busy && _failure.isEmpty;
    final shown = _songs[60] ?? const <DetectedSong>[];
    String time(int milliseconds) =>
        '${(milliseconds / 1000).toStringAsFixed(2)} s';
    Widget line(String text, {bool heading = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: heading
            ? theme.textTheme.labelMedium
            : theme.textTheme.bodyMedium,
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(t('songBenchmark.title'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          children: [
            Text(_model, style: theme.textTheme.titleLarge),
            Text(_system),
            const SizedBox(height: 4),
            Text(
              'ONNX · $benchmarkVersion · CPU',
              style: theme.textTheme.labelMedium,
            ),
            const Divider(height: 24),
            Text(t('songBenchmark.input')),
            const SizedBox(height: 12),
            if (_busy) ...[
              LinearProgressIndicator(
                value: (_times.length * 3 + (_trial > 0 ? _trial - 1 : 0)) / 9,
              ),
              const SizedBox(height: 6),
              Text('${t('songBenchmark.running')} · $_seconds s · $_trial/3'),
            ] else
              Text(
                t(
                  completed
                      ? 'songBenchmark.done'
                      : _failure.isEmpty
                      ? 'songBenchmark.ready'
                      : 'songBenchmark.failed',
                ),
                style: theme.textTheme.titleMedium,
              ),
            if (_failure.isNotEmpty)
              SelectableText('$_seconds s · $_trial/3 · $_failure'),
            const SizedBox(height: 8),
            Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const {
                0: FlexColumnWidth(1.15),
                1: FlexColumnWidth(1.1),
              },
              border: TableBorder(
                horizontalInside: BorderSide(
                  color: theme.dividerColor,
                  width: .5,
                ),
              ),
              children: [
                TableRow(
                  children: [
                    for (final key in ['duration', 'median', 'max', 'songs'])
                      line(t('songBenchmark.$key'), heading: true),
                  ],
                ),
                for (final sec in _durations)
                  TableRow(
                    children: [
                      line('$sec s'),
                      line(
                        _times[sec] == null
                            ? '—'
                            : time((List.of(_times[sec]!)..sort())[1]),
                      ),
                      line(
                        _times[sec] == null
                            ? '—'
                            : time(
                                _times[sec]!.reduce((a, b) => a > b ? a : b),
                              ),
                      ),
                      line(
                        _times[sec] == null ? '—' : '${_songs[sec]!.length}',
                      ),
                    ],
                  ),
              ],
            ),
            if (_times[4] != null)
              Text(
                '${t('songBenchmark.first')}: ${_times[4]!.first} ms',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            if (completed) Text(t('songBenchmark.screenshot')),
            if (!_busy)
              FilledButton(
                onPressed: _run,
                child: Text(
                  t(
                    completed || _failure.isNotEmpty
                        ? 'songBenchmark.again'
                        : 'songBenchmark.start',
                  ),
                ),
              ),
            if (completed && shown.isNotEmpty)
              OutlinedButton(
                onPressed: () => _browse(shown),
                child: Text(t('songBenchmark.browse')),
              ),
          ],
        ),
      ),
    );
  }
}
