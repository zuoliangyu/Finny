@TestOn('vm')
library;

import 'dart:convert';

import 'package:finny/services/sync/sync_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _a = '0000000000000000000000000000000a.json';
const _b = '0000000000000000000000000000000b.json';
const _parent = 'https://example.invalid/dav/我的%20云盘';
const _folder = '/dav/%E6%88%91%E7%9A%84%20%E4%BA%91%E7%9B%98/Finny/';

WebDavTransport _dav(
  MockClientHandler handler, {
  String endpoint = _parent,
  String phrase = 'mock-only-encryption-passphrase',
  Duration timeout = const Duration(seconds: 30),
}) {
  final result = WebDavTransport(
    endpoint: endpoint,
    username: 'demo',
    password: 'app-password',
    passphrase: phrase,
    client: MockClient(handler),
    timeout: timeout,
  );
  addTearDown(result.close);
  return result;
}

http.Response _listing(Iterable<String> hrefs) {
  final rows = hrefs.map(
    (href) =>
        '<D:response><D:href>$href</D:href>'
        '<D:propstat><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>',
  );
  return http.Response('<D:multistatus xmlns:D="DAV:">${rows.join()}</D:multistatus>', 207);
}

Matcher _failure(String message) =>
    throwsA(isA<SyncTransportException>().having((e) => e.message, '错误提示', contains(message)));

void main() {
  test('开发版 WebDAV 使用独立子目录', () async {
    final client = WebDavTransport(
      endpoint: 'https://example.invalid/dav/', username: 'demo', password: 'test',
      passphrase: 'mock-only-encryption-passphrase', development: true,
      client: MockClient((r) async {
        expect(r.url.path, '/dav/Finny-Dev/');
        return _listing(['/dav/Finny-Dev/', '/dav/Finny/$_a']);
      }),
    );
    addTearDown(client.close);
    expect(await client.list(), isEmpty);
  });

  test('两台设备各写自己的加密文件，口令错误、换名和篡改均拒绝读取', () async {
    final requests = <http.Request>[];
    final stored = <String, String>{};
    var exists = false;
    Future<http.Response> server(http.Request request) async {
      requests.add(request);
      final name = request.url.pathSegments.last;
      switch (request.method) {
        case 'PROPFIND':
          if (!exists) return http.Response('', 404);
          return _listing([_folder, ...stored.keys]);
        case 'MKCOL':
          exists = true;
          return http.Response('', 201);
        case 'PUT':
          stored[name] = utf8.decode(request.bodyBytes);
          return http.Response('', 204, headers: {'ETag': '"v1"'});
        case 'GET':
          return http.Response(stored[name]!, 200, headers: {'ETag': '"v1"'});
        default:
          return http.Response('', 405);
      }
    }

    final a = _dav(server);
    final b = _dav(server);
    expect(await a.list(), isEmpty);
    expect(requests.map((r) => r.method), ['PROPFIND']);
    expect(requests.single.headers['depth'], '1');
    final data = {'note': '模拟午饭', 'amount': 3900};
    await a.write(_a, data);
    expect(requests.map((r) => r.method), ['PROPFIND', 'MKCOL', 'PUT']);
    expect(requests.last.headers['if-none-match'], '*');
    expect(stored[_a], isNot(contains('模拟午饭')));
    expect(stored[_a], isNot(contains('app-password')));
    expect(await b.list(), [_a]);
    expect(await b.read(_a), data);
    await b.write(_b, {'note': '手机'});
    expect(await a.read(_b), {'note': '手机'});
    final before = stored[_a];
    await a.write(_a, data);
    expect(requests.last.headers['if-match'], '"v1"');
    expect(stored[_a], isNot(before));
    expect(await b.read(_a), data);
    final bad = _dav(server, phrase: 'another-passphrase');
    await expectLater(bad.read(_a), _failure('口令'));
    stored[_b] = stored[_a]!;
    await expectLater(b.read(_b), _failure('损坏'));
    final envelope = jsonDecode(stored[_a]!) as Map<String, dynamic>;
    final bytes = base64Decode(envelope['box'] as String);
    bytes[bytes.length - 1] ^= 1;
    envelope['box'] = base64Encode(bytes);
    stored[_a] = jsonEncode(envelope);
    await expectLater(b.read(_a), _failure('损坏'));
    for (final r in requests) {
      expect(r.followRedirects, isFalse);
      expect(r.url.host, 'example.invalid');
      expect(r.url.path, isIn([_folder, '$_folder$_a', '$_folder$_b']));
      expect(r.headers['authorization'], 'Basic ${base64Encode(utf8.encode('demo:app-password'))}');
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('仅接受 HTTPS 父目录与合法设备文件名', () async {
    Future<http.Response> server(http.Request r) async => http.Response('', 500);
    for (final address in ['http://example.invalid', 'https://demo:a@example.invalid', '$_parent?key=1']) {
      expect(() => _dav(server, endpoint: address), throwsA(isA<SyncTransportException>()));
    }
    expect(() => _dav(server, phrase: 'short'), throwsA(isA<SyncTransportException>()));
    final dav = _dav(server);
    await expectLater(dav.read('../$_a'), _failure('文件名'));
    await expectLater(dav.write(_a.toUpperCase(), {}), _failure('文件名'));
  });

  test('解析命名空间、绝对地址，忽略旁路目录和非设备文件', () async {
    const unrelated = '0000000000000000000000000000000c.json';
    final dav = _dav(
      (r) async => _listing([
        _folder,
        'https://example.invalid$_folder$_b',
        '$_folder$_a',
        '$_folder$_a',
        'https://elsewhere.invalid$_folder$unrelated',
        '${_folder}child/$unrelated',
        'note.txt',
      ]),
    );
    expect(await dav.list(), [_a, _b]);
    final other = _dav(
      (r) async => http.Response(
        '<multistatus xmlns="DAV:"><response><href>$_folder</href>'
        '<status>HTTP/1.1 200 OK</status></response></multistatus>',
        207,
      ),
    );
    expect(await other.list(), isEmpty);
  });

  test('重定向、权限、限流、损坏的目录及文件丢失均有明确提示', () async {
    for (final entry in {302: '重定向', 401: '认证', 403: '权限', 429: '受限', 507: '空间'}.entries) {
      var called = 0;
      final dav = _dav((r) async {
        called++;
        return http.Response('private', entry.key, headers: {'Location': 'https://elsewhere.invalid/'});
      });
      await expectLater(dav.list(), _failure(entry.value));
      expect(called, 1);
    }
    final missing = _dav((r) async => http.Response('', 404));
    await expectLater(missing.read(_a), _failure('404'));
    final broken = _dav((r) async => http.Response('<html>private</html>', 207));
    await expectLater(broken.list(), _failure('目录'));
    final denied = _dav(
      (r) async => http.Response(
        '<multistatus xmlns="DAV:"><response><href>$_folder$_a</href>'
        '<status>HTTP/1.1 403 Forbidden</status></response></multistatus>',
        207,
      ),
    );
    await expectLater(denied.list(), _failure('权限'));
  });

  test('并发建目录若已有其他文件则先暂停，要求重新同步', () async {
    var created = false;
    final dav = _dav((r) async {
      if (r.method == 'MKCOL') {
        created = true;
        return http.Response('', 405);
      }
      return created ? _listing([_folder, _a]) : http.Response('', 404);
    });
    await expectLater(dav.write(_b, {}), _failure('重新同步'));
  });

  test('网络错误不包含原始地址或凭据，超时可退出', () async {
    final failed = _dav((r) async => throw http.ClientException('private'));
    await expectLater(
      failed.list(),
      throwsA(isA<SyncTransportException>().having((e) => e.message, '错误提示', isNot(contains('private')))),
    );
    final slow = _dav(
      (r) => Future.delayed(const Duration(milliseconds: 30), () => http.Response('', 404)),
      timeout: const Duration(milliseconds: 5),
    );
    await expectLater(slow.list(), _failure('超时'));
  });
}
