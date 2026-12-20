import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartPbkdf2;
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

abstract interface class SyncTransport {
  Future<List<String>> list();
  Future<Map<String, dynamic>> read(String name);
  Future<void> write(String name, Map<String, dynamic> data);
  void close();
}

class SyncTransportException implements Exception {
  const SyncTransportException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _format = 'finny-sync-1';
const _maxBytes = 32 * 1024 * 1024;
const _tooLarge = SyncTransportException('单个加密同步文件不能超过 32 MiB');
const _badListing = SyncTransportException('无法识别 WebDAV 目录，请核对服务器地址');
const _conflict = SyncTransportException('云端文件已变化，请重新同步');
final _filename = RegExp(r'^[0-9a-f]{32}\.json$');

/// 开发与正式账本使用不同的网盘子目录。目录查询不会创建或修改远端文件。
class WebDavTransport implements SyncTransport {
  WebDavTransport({
    required String endpoint,
    required String username,
    required String password,
    required String passphrase,
    bool development = false,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _folder = _directory(endpoint, development),
       _passphrase = passphrase {
    if (username.trim().isEmpty || username.contains(':') || password.trim().isEmpty) {
      throw const SyncTransportException('请填写有效的 WebDAV 账号和应用密码');
    }
    if (passphrase.trim().runes.length < 12) {
      throw const SyncTransportException('同步口令至少需要 12 个字符');
    }
    final token = base64Encode(utf8.encode('${username.trim()}:$password'));
    _auth = 'Basic $token';
    _client = client ?? http.Client();
  }

  final Uri _folder;
  final String _passphrase;
  late final String _auth;
  late final http.Client _client;
  final Duration timeout;
  bool? _exists;
  final _tags = <String, String?>{};
  _FileKey? _key;

  static Uri _directory(String endpoint, bool development) {
    const invalid = SyncTransportException('请输入 HTTPS WebDAV 父目录地址，不要包含账号、密码或查询参数');
    try {
      final raw = endpoint.trim();
      final uri = Uri.parse(raw);
      if (uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.port < 1 ||
          uri.port > 65535 ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          raw.contains('\\') ||
          RegExp(r'[\x00-\x20\x7f]').hasMatch(raw)) {
        throw invalid;
      }
      final path = uri.pathSegments.toList();
      if (path.isNotEmpty && path.last.isEmpty) path.removeLast();
      if (path.any((p) => p.contains('/') || p.contains('\\'))) throw invalid;
      return uri.replace(pathSegments: [...path, development ? 'Finny-Dev' : 'Finny', '']);
    } catch (_) {
      throw invalid;
    }
  }

  Uri _file(String name) {
    if (!_filename.hasMatch(name)) throw const SyncTransportException('同步文件名无效');
    return _folder.resolve(name);
  }

  @override
  Future<List<String>> list() async {
    const body = '<propfind xmlns="DAV:"><prop><resourcetype/></prop></propfind>';
    final result = await _request(
      'PROPFIND',
      _folder,
      {207, 404},
      headers: {'Depth': '1', 'Content-Type': 'application/xml; charset=utf-8'},
      body: utf8.encode(body),
    );
    if (result.statusCode == 404) {
      _exists = false;
      return [];
    }
    try {
      final names = _parseListing(result.bodyBytes);
      _exists = true;
      return names;
    } on SyncTransportException {
      rethrow;
    } catch (_) {
      throw _badListing;
    }
  }

  List<String> _parseListing(Uint8List bytes) {
    const dav = 'DAV:';
    final text = utf8.decode(bytes);
    if (text.contains('<!DOCTYPE')) throw _badListing;
    final root = XmlDocument.parse(text).rootElement;
    if (root.localName != 'multistatus' || root.namespaceUri != dav) throw _badListing;
    final names = <String>{};
    final parent = _folder.pathSegments.toList()..removeLast();
    var recognized = false;
    for (final item in root.findElements('response', namespaceUri: dav)) {
      final href = item.findElements('href', namespaceUri: dav).single.innerText.trim();
      if (href.isEmpty) throw _badListing;
      // 服务端返回的地址只作目录匹配，绝不将认证信息发往这些地址。
      final url = _folder.resolve(href);
      if (url.origin != _folder.origin || url.hasQuery || url.hasFragment) continue;
      final parts = url.pathSegments.toList();
      if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
      if (parts.length < parent.length || parts.length > parent.length + 1) continue;
      if (!parent.asMap().entries.every((e) => parts[e.key] == e.value)) continue;
      final self = parts.length == parent.length;
      if (!self && !_filename.hasMatch(parts.last)) continue;
      final statuses = item.findAllElements('status', namespaceUri: dav);
      if (statuses.isEmpty) throw _badListing;
      for (final status in statuses) {
        final match = RegExp(r'^HTTP/\S+\s+(\d{3})\b').firstMatch(status.innerText.trim());
        if (match == null) throw _badListing;
        final code = int.parse(match[1]!);
        if (code < 200 || code >= 300) throw _httpError(code);
      }
      recognized = true;
      if (!self) {
        if (item.findAllElements('collection', namespaceUri: dav).isNotEmpty) throw _badListing;
        names.add(parts.last);
      }
    }
    if (!recognized) throw _badListing;
    return names.toList()..sort();
  }

  @override
  Future<Map<String, dynamic>> read(String name) async {
    final result = await _request('GET', _file(name), {200});
    try {
      final opened = await _decrypt(result.bodyBytes, name, _passphrase, _key);
      _key = opened.key;
      _tags[name] = result.headers['etag'];
      return opened.data;
    } catch (_) {
      throw const SyncTransportException('同步口令错误或云端文件已损坏，请核对口令');
    }
  }

  @override
  Future<void> write(String name, Map<String, dynamic> data) async {
    final uri = _file(name);
    if (_exists == null) await list();
    if (_exists == false) {
      final result = await _request('MKCOL', _folder, {201, 405, 409});
      if (result.statusCode != 201) {
        // 两台设备同时创建时，先核实目录是否已经由对方创建。
        final files = await list();
        if (_exists == false) throw _httpError(result.statusCode);
        if (files.isNotEmpty) throw _conflict;
      }
      _exists = true;
    }
    final Uint8List body;
    try {
      final sealed = await _encrypt(data, name, _passphrase, _key);
      body = sealed.bytes;
      _key = sealed.key;
    } catch (_) {
      throw const SyncTransportException('加密失败，未上传账本');
    }
    if (body.length > _maxBytes) throw _tooLarge;
    final tag = _tags[name];
    final result = await _request(
      'PUT',
      uri,
      {200, 201, 204},
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        if (!_tags.containsKey(name)) 'If-None-Match': '*',
        if (tag != null && RegExp(r'^"[^"\r\n]*"$').hasMatch(tag)) 'If-Match': tag,
      },
      body: body,
    );
    _tags[name] = result.headers['etag'];
  }

  Future<http.Response> _request(
    String method,
    Uri uri,
    Set<int> accepted, {
    Map<String, String> headers = const {},
    Uint8List? body,
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(method, uri, abortTrigger: abort.future)
      ..followRedirects = false
      ..headers.addAll({'Authorization': _auth, 'Cache-Control': 'no-cache', ...headers});
    if (body != null) request.bodyBytes = body;
    Future<http.Response> send() async {
      final response = await _client.send(request);
      final status = response.statusCode;
      final responseHeaders = response.headers.map((name, value) => MapEntry(name.toLowerCase(), value));
      if (!accepted.contains(status)) {
        await response.stream.listen(null).cancel();
        throw _httpError(status, retry: responseHeaders.containsKey('retry-after'));
      }
      final bytes = BytesBuilder(copy: false);
      final limit = method == 'GET' ? _maxBytes : 1024 * 1024;
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > limit) throw method == 'GET' ? _tooLarge : _badListing;
        bytes.add(chunk);
      }
      if (status == 200 && (responseHeaders['content-type'] ?? '').toLowerCase().contains('text/html')) {
        throw const SyncTransportException('WebDAV 返回了网页，请核对服务器地址和登录信息');
      }
      return http.Response.bytes(bytes.takeBytes(), status, headers: responseHeaders);
    }

    try {
      return await send().timeout(timeout);
    } on TimeoutException {
      abort.complete();
      throw const SyncTransportException('WebDAV 请求超时，请稍后重试');
    } on SyncTransportException {
      rethrow;
    } catch (_) {
      throw const SyncTransportException('无法连接 WebDAV，请检查网络、服务器地址和证书');
    }
  }

  @override
  void close() {
    _client.close();
    _key = null;
  }
}

SyncTransportException _httpError(int status, {bool retry = false}) {
  final message = switch (status) {
    >= 300 && < 400 => '为保护账号已拒绝重定向，请填写最终 HTTPS 地址',
    401 => '认证失败，请检查账号和应用密码',
    429 => '请求受限，请稍后重试',
    503 || 403 when retry => '请求受限，请稍后重试',
    403 => '没有访问权限，请检查目录权限和请求频率',
    404 => '云端文件或父目录不存在，请重新同步',
    405 => '服务器不支持该 WebDAV 操作，请检查目录地址',
    409 => '请先确认 WebDAV 父目录存在',
    412 => _conflict.message,
    423 => '云端文件被锁定，请稍后重试',
    507 => '云端存储空间不足',
    _ => 'WebDAV 请求失败，请稍后重试',
  };
  return SyncTransportException('$message（HTTP $status）');
}

// v1 固定使用 PBKDF2-HMAC-SHA256 和 AES-256-GCM，不采纳远端提供的算法或迭代次数。
// 密钥仅在当前连接复用，盐随文件保存，每次写入均由加密库生成新的随机 nonce。
typedef _FileKey = ({String salt, Uint8List bytes});

Future<_FileKey> _derive(String passphrase, String salt) async {
  final bytes = base64Decode(salt);
  if (bytes.length != 16) throw const FormatException();
  final kdf = DartPbkdf2(macAlgorithm: Hmac.sha256(), iterations: 600000, bits: 256, pauseFrequency: 0);
  final key = await kdf.deriveKeyFromPassword(password: passphrase, nonce: bytes);
  return (salt: salt, bytes: Uint8List.fromList(await key.extractBytes()));
}

String _newSalt() {
  final random = Random.secure();
  return base64Encode(List.generate(16, (_) => random.nextInt(256)));
}

// 隔离 CPU 密集的密钥派生和大文件编解码，避免闭包携带 HTTP 客户端。
Future<({Uint8List bytes, _FileKey key})> _encrypt(
  Map<String, dynamic> data,
  String name,
  String passphrase,
  _FileKey? cached,
) => Isolate.run(() async {
  final key = cached ?? await _derive(passphrase, _newSalt());
  final box = await AesGcm.with256bits().encrypt(
    utf8.encode(jsonEncode(data)),
    secretKey: SecretKey(key.bytes),
    aad: utf8.encode('$_format/$name'),
  );
  final envelope = {'format': _format, 'salt': key.salt, 'box': base64Encode(box.concatenation())};
  return (bytes: utf8.encode(jsonEncode(envelope)), key: key);
});

Future<({Map<String, dynamic> data, _FileKey key})> _decrypt(
  Uint8List bytes,
  String name,
  String passphrase,
  _FileKey? cached,
) => Isolate.run(() async {
  final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  if (envelope['format'] != _format) throw const FormatException();
  final salt = envelope['salt'] as String;
  if (salt.length != 24) throw const FormatException();
  final cipher = AesGcm.with256bits();
  final box = SecretBox.fromConcatenation(
    base64Decode(envelope['box'] as String),
    nonceLength: cipher.nonceLength,
    macLength: cipher.macAlgorithm.macLength,
  );
  final key = cached != null && salt == cached.salt ? cached : await _derive(passphrase, salt);
  final cleartext = await cipher.decrypt(
    box,
    secretKey: SecretKey(key.bytes),
    aad: utf8.encode('$_format/$name'),
  );
  return (data: jsonDecode(utf8.decode(cleartext)) as Map<String, dynamic>, key: key);
});
