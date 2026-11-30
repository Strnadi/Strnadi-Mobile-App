import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:strnadi/api/dio_client.dart';
import 'package:strnadi/api/models/classification_result.dart';
import 'package:strnadi/auth/activated_auth_session.dart';
import 'package:strnadi/config/config.dart';

class PartAnalysisApi {
  static Uri endpoint(String base, int partId) =>
      _endpoint(base, partId, 'analysis');

  static Uri _endpoint(String base, int partId, String resource) {
    final prefix = apiBaseUri(base).pathSegments.where((s) => s.isNotEmpty);
    final version = prefix.lastOrNull == 'v1' ? '' : '/v1';
    return apiEndpointUri(base, '$version/recordings/part/$partId/$resource');
  }

  static Future<ClassificationResult?> fetch(
    int partId,
    CancelToken cancel,
  ) async {
    return decode(await _get(partId, 'analysis', cancel));
  }

  static Future<Uint8List> spectrogram(int partId, CancelToken cancel) async {
    final response = await _get(partId, 'spectrogram', cancel, image: true);
    final bytes = response.data;
    if (bytes is! Uint8List || bytes.isEmpty) {
      throw const FormatException('Missing spectrogram image');
    }
    return bytes;
  }

  static Future<Response<dynamic>> _get(
    int partId,
    String resource,
    CancelToken cancel, {
    bool image = false,
  }) async {
    final host = Config.host;
    final environment = Config.dataEnvironment;
    final session = await activatedAuthSessions.capture();
    if ((!image && session == null) ||
        environment != Config.dataEnvironment ||
        host != Config.host) {
      throw StateError('Active recording session required');
    }
    final response = await ApiDioClient.instance.getUri<dynamic>(
      _endpoint(host, partId, resource),
      cancelToken: cancel,
      options: Options(
        followRedirects: false,
        maxRedirects: 0,
        headers: {
          if (session != null) 'Authorization': 'Bearer ${session.accessToken}',
          if (image) 'Accept': 'image/png',
        },
        responseType: image ? ResponseType.bytes : ResponseType.json,
        extra: {'authRequired': session != null},
        validateStatus: (code) => code == 200 || (!image && code == 204),
      ),
    );
    // The tenant interceptor may rotate the bearer within the same login.
    final current = await activatedAuthSessions.capture();
    if (current?.sessionId != session?.sessionId ||
        host != Config.host ||
        environment != Config.dataEnvironment) {
      throw StateError('Recording session changed');
    }
    return response;
  }

  static ClassificationResult? decode(Response<dynamic> response) {
    if (response.statusCode == 204) return null;
    if (response.statusCode != 200) {
      throw StateError('Analysis HTTP ${response.statusCode}');
    }
    final data = response.data is String
        ? jsonDecode(response.data as String)
        : response.data;
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid classification response');
    }
    return ClassificationResult.fromJson(data);
  }
}
