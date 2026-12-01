import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:strnadi/api/dio_client.dart';
import 'package:strnadi/api/services/part_analysis_api.dart';
import 'package:strnadi/auth/activated_auth_session.dart';
import 'package:strnadi/config/config.dart';

class _Transport implements HttpClientAdapter {
  _Transport(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) => respond(options);
  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'requests the active part with bearer auth and suppresses a stale response',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await Config.loadConfig();
      final token =
          'e30.${base64Url.encode(utf8.encode('{"sub":"test"}'))}.stub';
      final transition = await activatedAuthSessions.beginTokenTransition(
        token,
      );
      await activatedAuthSessions.activate(transition, 7, verified: true);
      final dio = ApiDioClient.instance;
      final original = dio.httpClientAdapter;
      addTearDown(() => dio.httpClientAdapter = original);
      dio.httpClientAdapter = _Transport((options) async {
        expect(
          options.uri.path.endsWith('/v1/recordings/part/72/spectrogram'),
          isTrue,
        );
        expect(options.headers['Authorization'], 'Bearer $token');
        expect(options.headers['Accept'], 'image/png');
        expect(options.responseType, ResponseType.bytes);
        expect(options.followRedirects, isFalse);
        return ResponseBody.fromBytes(
          [137, 80, 78, 71],
          200,
          headers: {
            'content-type': ['image/png'],
          },
        );
      });
      expect(await PartAnalysisApi.spectrogram(72, CancelToken()), [
        137,
        80,
        78,
        71,
      ]);
      final publicPaths = <String>[];
      dio.httpClientAdapter = _Transport((options) async {
        publicPaths.add(options.uri.path);
        expect(options.method, 'GET');
        expect(options.data, isNull);
        expect(options.headers.containsKey('Authorization'), isFalse);
        expect(options.headers['Accept'], 'image/png');
        expect(options.followRedirects, isFalse);
        expect(options.responseType, ResponseType.bytes);
        return ResponseBody.fromBytes([
          137,
          80,
          78,
          71,
        ], publicPaths.length == 1 ? 200 : 404);
      });
      expect(await PartAnalysisApi.filteredSpectrogram(930, CancelToken()), [
        137,
        80,
        78,
        71,
      ]);
      expect(
        await PartAnalysisApi.filteredSpectrogram(929, CancelToken()),
        isNull,
      );
      expect(publicPaths.map((path) => path.substring(path.indexOf('/v1/'))), [
        '/v1/recordings/filtered/930/spectrogram',
        '/v1/recordings/filtered/929/spectrogram',
      ]);
      var calls = 0;
      dio.httpClientAdapter = _Transport((options) async {
        calls++;
        expect(options.method, 'GET');
        expect(options.uri, PartAnalysisApi.endpoint(Config.host, 72));
        expect(options.headers['Authorization'], 'Bearer $token');
        expect(options.followRedirects, isFalse);
        if (calls == 2) await activatedAuthSessions.invalidate();
        return ResponseBody.fromString(
          '{"segments":[]}',
          200,
          headers: {
            'content-type': ['application/json'],
          },
        );
      });
      expect(
        (await PartAnalysisApi.fetch(72, CancelToken()))!.segments,
        isEmpty,
      );
      await expectLater(
        PartAnalysisApi.fetch(72, CancelToken()),
        throwsStateError,
      );
      await expectLater(
        PartAnalysisApi.fetch(72, CancelToken()),
        throwsStateError,
      );
      await expectLater(
        PartAnalysisApi.spectrogram(83, CancelToken()),
        throwsStateError,
      );
      expect(calls, 2);
    },
  );
}
