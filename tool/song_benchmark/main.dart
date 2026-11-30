import 'dart:convert';
import 'dart:io';
import 'dart:ffi' show sizeOf, IntPtr;
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:strnadi/song_analysis/song_analyzer.dart';
import 'package:strnadi/song_analysis/song_browser.dart';
import 'package:strnadi/song_analysis/song_decoder.dart';

import 'benchmark_audio.dart';
import 'benchmark_backend.dart';

const _channel = MethodChannel('strnadi/benchmark');
const benchmarkVersion = '1.1 · 9a1be79';
const _durations = [4, 20, 60];
const _collectDeviceReport = bool.fromEnvironment('STRNADI_BENCHMARK_RUN');
File get _reportFile =>
    File('${Directory.systemTemp.path}/song-benchmark-1.1.json');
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

Future<(Uint8List, Uint8List)> _models() async {
  final assets = await Future.wait([
    rootBundle.load(detectorAsset),
    rootBundle.load(classifierAsset),
  ]);
  Uint8List bytes(ByteData d) =>
      d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
  return (bytes(assets[0]), bytes(assets[1]));
}

class BenchmarkPage extends StatefulWidget {
  const BenchmarkPage({super.key});
  @override
  State<BenchmarkPage> createState() => _BenchmarkPageState();
}

class _BenchmarkPageState extends State<BenchmarkPage> {
  String _model = '', _system = '', _failure = '';
  int _seconds = 0, _trial = 0;
  bool _busy = false;
  BenchmarkBackend _active = BenchmarkBackend.cpu;
  final _times = <BenchmarkBackend, Map<int, List<int>>>{};
  final _stages = <BenchmarkBackend, List<int>>{};
  final _windows = <BenchmarkBackend, String>{};
  final _errors = <BenchmarkBackend, String>{};
  final _assignments = <BenchmarkBackend, List<int>>{};
  final _mismatches = <BenchmarkBackend>{};
  final _songs = <int, List<DetectedSong>>{};
  List<BenchmarkBackend> get _backends =>
      Platform.isAndroid ? BenchmarkBackend.android : BenchmarkBackend.ios;

  @override
  void initState() {
    super.initState();
    _loadDevice();
    if (_collectDeviceReport) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!await _reportFile.exists() && mounted) await _run();
      });
    }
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
        _system = Platform.isIOS
            ? 'iOS ${device['ios']} · ${gib.toStringAsFixed(1)} GiB'
            : 'Android ${device['android']} · API ${device['api']} · ${device['abi']} · ${gib.toStringAsFixed(1)} GiB';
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
      _active = BenchmarkBackend.cpu;
      _windows.clear();
      _errors.clear();
      _assignments.clear();
      _mismatches.clear();
      _stages.clear();
      _times.clear();
      _songs.clear();
    });
    Directory? folder;
    try {
      await _channel.invokeMethod<void>('keepScreenOn', true);
      folder = await Directory.systemTemp.createTemp('song-benchmark');
      for (final seconds in _durations) {
        await File(
          '${folder.path}/$seconds.wav',
        ).writeAsBytes(await _generateWav(seconds));
      }
      for (final backend in _backends) {
        setState(() {
          _active = backend;
          _seconds = 4;
          _trial = 0;
        });
        try {
          if (backend == BenchmarkBackend.gpu) {
            if (sizeOf<IntPtr>() == 4) {
              _errors[backend] = t('songBenchmark.gpu32');
              continue;
            }
            registerBenchmarkGpu();
          }
          if (backend != BenchmarkBackend.cpu) {
            final (detector, classifier) = await _models();
            final counts = await probeBackend(
              backend,
              '${folder.path}/4.wav',
              detector,
              classifier,
              folder.path,
            );
            _assignments[backend] = counts;
            if (counts.every((n) => n == 0)) {
              _errors[backend] = t('songBenchmark.noKernels');
              continue;
            }
          }
          final modelCache = backend.isCoreMl
              ? (await Directory(
                  '${folder.path}/${backend.name}',
                ).create()).path
              : null;
          for (final seconds in _durations) {
            final runs = <({int ms, List<int> stages})>[];
            for (int trial = 1; trial <= 3; trial++) {
              setState(() {
                _seconds = seconds;
                _trial = trial;
              });
              final watch = Stopwatch()..start();
              final (detector, classifier) = await _models();
              final sample = await measureSongs(
                '${folder.path}/$seconds.wav',
                detector,
                classifier,
                backend,
                modelCache: modelCache,
              );
              watch.stop();
              if (seconds == 60 && trial == 1) {
                _windows[backend] = '${sample.kept} / ${sample.total}';
              }
              runs.add((ms: watch.elapsedMilliseconds, stages: sample.stages));
              if (backend == BenchmarkBackend.cpu && trial == 1) {
                _songs[seconds] = sample.songs;
              }
              if (_songs[seconds]!.length != seconds ~/ 4 ||
                  !equivalentDetections(_songs[seconds]!, sample.songs)) {
                _mismatches.add(backend);
              }
            }
            (_times[backend] ??= {})[seconds] = runs.map((r) => r.ms).toList();
            if (seconds == 60) {
              runs.sort((a, b) => a.ms.compareTo(b.ms));
              _stages[backend] = [
                ...runs[1].stages,
                runs[1].ms - runs[1].stages.fold(0, (a, b) => a + b),
              ];
            }
            setState(() {});
          }
        } catch (error) {
          if (backend == BenchmarkBackend.cpu) rethrow;
          setState(() => _errors[backend] = error.toString().split('\n').first);
        }
      }
    } catch (e) {
      setState(() => _failure = e.toString().split('\n').first);
    } finally {
      try {
        if (folder != null) await folder.delete(recursive: true);
        if (_collectDeviceReport) {
          await _reportFile.writeAsString(
            jsonEncode({
              'device': _model,
              'system': _system,
              'version': benchmarkVersion,
              'failure': _failure,
              'results': {
                for (final e in _times.entries)
                  e.key.name: {
                    for (final r in e.value.entries) r.key.toString(): r.value,
                  },
              },
              'errors': {for (final e in _errors.entries) e.key.name: e.value},
              'kernels': {
                for (final e in _assignments.entries) e.key.name: e.value,
              },
              'windows': {
                for (final e in _windows.entries) e.key.name: e.value,
              },
              'mismatches': _mismatches.map((b) => b.name).toList(),
              'stages': {for (final e in _stages.entries) e.key.name: e.value},
            }),
            flush: true,
          );
        }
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
        (_times[BenchmarkBackend.cpu]?.length == _durations.length) &&
        !_busy &&
        _failure.isEmpty;
    final shown = _songs[60] ?? const <DetectedSong>[];
    String time(int milliseconds) =>
        '${(milliseconds / 1000).toStringAsFixed(2)} s';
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
              'ONNX · $benchmarkVersion',
              style: theme.textTheme.labelMedium,
            ),
            const Divider(height: 24),
            Text(t('songBenchmark.input')),
            if (Platform.isIOS) Text(t('songBenchmark.coreMlPlacement')),
            const SizedBox(height: 12),
            if (_busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 6),
              Text(
                '${t('songBenchmark.running')} · ${_active.label} · $_seconds s · $_trial/3',
              ),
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
            BenchmarkTable(
              backends: _backends,
              times: _times,
              medianLabel: t('songBenchmark.median'),
            ),
            if (completed) ...[
              Text(
                '${t('songBenchmark.songs')} · ${_durations.map((s) => _songs[s]!.length).join(' / ')} (CPU)',
              ),
              for (final backend in _backends.where(
                (b) => b != BenchmarkBackend.cpu && _stages.containsKey(b),
              ))
                Text(
                  '${backend.label} · ${t(_mismatches.contains(backend) ? 'songBenchmark.different' : 'songBenchmark.match')}',
                ),
              if (_mismatches.contains(BenchmarkBackend.cpu))
                Text('CPU · ${t('songBenchmark.different')}'),
            ],
            for (final e in _errors.entries)
              Text(
                '${e.key.label} · ${e.value}',
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            if (completed)
              ExpansionTile(
                title: Text(t('songBenchmark.details')),
                children: [
                  for (final backend in _backends)
                    if (_times[backend] != null)
                      ListTile(
                        title: Text(backend.label),
                        subtitle: Text(
                          [
                            '${t('songBenchmark.first')} · ${_times[backend]![4]?.first} ms',
                            '${t('songBenchmark.max')} · ${_durations.map((s) => _times[backend]![s]).whereType<List<int>>().map((r) => time((List.of(r)..sort()).last)).join(' / ')}',
                            if (_assignments[backend] case final counts?)
                              '${t('songBenchmark.kernels')} · ${counts.join(' / ')}',
                            if (_windows[backend] case final windows?)
                              '${t('songBenchmark.windows')} · $windows',
                            if (_stages[backend] case final stages?)
                              '${t('songBenchmark.stages')}\n${stages.map(time).join(' / ')}',
                          ].join('\n'),
                        ),
                      ),
                  for (final e in _errors.entries)
                    SelectableText('${e.key.label} · ${e.value}'),
                ],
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

class BenchmarkTable extends StatelessWidget {
  const BenchmarkTable({
    super.key,
    required this.backends,
    required this.times,
    required this.medianLabel,
  });
  final List<BenchmarkBackend> backends;
  final Map<BenchmarkBackend, Map<int, List<int>>> times;
  final String medianLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget line(String text, {bool heading = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: heading
            ? theme.textTheme.labelMedium
            : theme.textTheme.bodyMedium,
      ),
    );
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const {0: FlexColumnWidth(1.15), 1: FlexColumnWidth(1.1)},
      border: TableBorder(
        horizontalInside: BorderSide(color: theme.dividerColor, width: .5),
      ),
      children: [
        TableRow(
          children: [
            line(medianLabel, heading: true),
            for (final backend in backends) line(backend.label, heading: true),
          ],
        ),
        for (final sec in _durations)
          TableRow(
            children: [
              line('$sec s'),
              for (final backend in backends)
                line(
                  times[backend]?[sec] == null
                      ? '—'
                      : '${((List.of(times[backend]![sec]!)..sort())[1] / 1000).toStringAsFixed(2)} s',
                ),
            ],
          ),
      ],
    );
  }
}
