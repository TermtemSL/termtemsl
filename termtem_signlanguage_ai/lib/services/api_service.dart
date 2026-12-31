import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart' as fp;
import 'package:http/http.dart' as http;

import '../core/config/app_config.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

class ApiService {
  ApiService({
    required this.tokenProvider,
    http.Client? client,
    String? baseUrl,
  }) : _client = client ?? http.Client(),
       _baseUrl = baseUrl ?? AppConfig.apiBaseUrl;
  final Future<String> Function() tokenProvider;
  final http.Client _client;
  final String _baseUrl;

  static Future<fp.PlatformFile?> pickVideo() async {
    final result = await fp.FilePicker.pickFiles(
      type: fp.FileType.custom,
      allowedExtensions: ['mp4', 'mov', 'avi', 'mkv', 'webm'],
      withData: false,
      withReadStream: true,
    );
    if (result == null || result.files.isEmpty) return null;
    return readVideo(result.files.first);
  }

  // Read chunks only after checking the reported size. This avoids holding
  // an oversized file (and a duplicate object URL on web) in browser memory.
  static Future<fp.PlatformFile> readVideo(fp.PlatformFile file) async {
    if (file.size > maxVideoBytes) {
      throw const ApiException('Video exceeds 32 MiB. Choose a shorter clip.');
    }
    final stream = file.readStream;
    if (stream == null) throw const ApiException('Select a readable video.');
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (buffer.length + chunk.length > maxVideoBytes) {
        throw const ApiException(
          'Video exceeds 32 MiB. Choose a shorter clip.',
        );
      }
      buffer.add(chunk);
    }
    if (buffer.isEmpty || buffer.length != file.size) {
      throw const ApiException('Select a readable video.');
    }
    return fp.PlatformFile(
      name: file.name,
      path: file.path,
      size: file.size,
      bytes: buffer.takeBytes(),
    );
  }

  static const maxVideoBytes = 32 * 1024 * 1024;
  static const _invalid = ApiException(
    'The server returned an invalid result.',
  );

  // Keep tokens on the configured API origin. Allow local HTTP for development
  // and the Android emulator. A real server needs HTTPS.
  Uri _uri(String path) {
    final origin = Uri.tryParse(_baseUrl);
    const local = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
    if (origin == null ||
        origin.host.isEmpty ||
        origin.userInfo.isNotEmpty ||
        origin.hasQuery ||
        origin.hasFragment ||
        origin.path.isNotEmpty ||
        !(origin.scheme == 'https' ||
            (origin.scheme == 'http' && local.contains(origin.host)))) {
      throw const ApiException(
        'Check the API address. Remote servers require HTTPS.',
      );
    }
    return origin.resolve('/api/$path');
  }

  Future<Map<String, dynamic>> uploadSelectedVideo(
    fp.PlatformFile file, {
    String source = 'upload',
    bool saveHistory = false,
  }) async {
    final bytes = file.bytes;
    if (file.size == 0 || bytes == null || bytes.isEmpty) {
      throw const ApiException('Select a readable video.');
    }
    if (file.size > maxVideoBytes || bytes.length > maxVideoBytes) {
      throw const ApiException('Video exceeds 32 MiB. Choose a shorter clip.');
    }
    final request = http.MultipartRequest('POST', _uri('videos/process'))
      ..fields['source'] = source
      ..fields['save_history'] = (saveHistory && source != 'live').toString()
      ..files.add(
        http.MultipartFile.fromBytes('video', bytes, filename: file.name),
      );
    final result = await _send(request, timeout: const Duration(seconds: 135));
    if (result['success'] != true || result['data'] is! Map<String, dynamic>) {
      throw _invalid;
    }
    final prediction = result['data']['prediction'];
    if (prediction is! Map<String, dynamic> ||
        prediction['label'] is! String ||
        (prediction['label'] as String).trim().isEmpty ||
        prediction['confidence'] is! num ||
        prediction['confidence'] < 0 ||
        prediction['confidence'] > 1 ||
        !const {'model', 'mock'}.contains(prediction['mode'])) {
      throw _invalid;
    }
    return result;
  }

  Future<bool> isAdmin() async =>
      (await _send(http.Request('GET', _uri('me'))))['is_admin'] == true;

  Future<List<Map<String, dynamic>>> history({int offset = 0}) =>
      _list('history?offset=$offset');

  Future<void> deleteHistory(String id) async {
    if (!RegExp(r'^[0-9a-f-]{36}$').hasMatch(id)) throw _invalid;
    await _send(http.Request('DELETE', _uri('history/$id')));
  }

  Future<List<Map<String, dynamic>>> lessons() => _list('lessons');

  Future<int> advance(String id, int currentSteps) async {
    if (!RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(id)) throw _invalid;
    final request = http.Request('POST', _uri('lessons/$id/progress'))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({'expected_steps': currentSteps});
    final result = await _send(request);
    if (result['steps_done'] is! int) throw _invalid;
    return result['steps_done'] as int;
  }

  Future<List<Map<String, dynamic>>> users(int offset) =>
      _list('admin/users?offset=$offset');

  Future<List<Map<String, dynamic>>> _list(String path) async {
    final data = (await _send(http.Request('GET', _uri(path))))['data'];
    if (data is! List || data.any((item) => item is! Map<String, dynamic>)) {
      throw _invalid;
    }
    return data.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> _send(
    http.BaseRequest request, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    // Live sessions can outlast the original token, so read it for every clip.
    late final String token;
    try {
      token = await tokenProvider().timeout(const Duration(seconds: 12));
      if (token.isEmpty) throw const ApiException('Sign in again to continue.');
    } catch (_) {
      throw const ApiException(
        'Could not refresh your session. Sign in again.',
        statusCode: 401,
      );
    }
    request.followRedirects = false;
    request.headers['Authorization'] = 'Bearer $token';
    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
      if (response.statusCode == 204 && request.method == 'DELETE') return {};
      if (response.statusCode != 200) {
        final message = switch (response.statusCode) {
          401 => 'Your session was rejected. Sign out and sign in again.',
          403 => 'Access denied.',
          404 => 'This item is no longer available.',
          413 => 'Video exceeds the upload limit. Choose a shorter clip.',
          422 => 'Could not process video. Use a readable clip with visible hands and upper body.',
          429 => 'Translation is busy. Wait a moment and try again.',
          502 => 'AI service is unavailable. Please try again later.',
          503 => 'Saved data is unavailable. Please try again later.',
          504 => 'Processing took too long. Try a shorter clip.',
          _ => 'Request failed. Please try again.',
        };
        throw ApiException(message, statusCode: response.statusCode);
      }
      // Thai labels are UTF-8 even if an intermediary drops the charset.
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map<String, dynamic>) throw _invalid;
      return body;
    } on TimeoutException {
      throw const ApiException('The request timed out. Please try again.');
    } on FormatException {
      throw _invalid;
    } on http.ClientException {
      throw const ApiException(
        'Cannot reach the server. Check your connection.',
      );
    }
  }

  void close() => _client.close();
}
