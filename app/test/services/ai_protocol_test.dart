import 'dart:async';
import 'dart:convert';

import 'package:finny/services/ai/ai_client.dart';
import 'package:finny/services/ai/ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _names = ['餐饮', '购物', '其他'];
const _choice = '{"category":"餐饮","alternatives":["购物","不存在"]}';

AiConfig _config(String model, {String url = 'https://gateway.invalid/v1'}) =>
    AiConfig(baseUrl: url, apiKey: 'test-token', model: model);

http.Response _json(Object data) => http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
http.Response _chat() => _json({
  'choices': [{'message': {'content': _choice}}],
});

void main() {
  test('全量扫描单独使用每套配置的超时，单笔和测试连接仍用原超时', () {
    const custom = AiConfig(baseUrl: 'https://gateway.invalid', apiKey: 'fake', model: 'm', scanTimeoutSeconds: 97);
    final normal = AiClassifierClient(custom);
    final scan = AiClassifierClient.forScan(custom);
    final defaults = AiClassifierClient.forScan(_config('gpt-5'));
    addTearDown(normal.close);
    addTearDown(scan.close);
    addTearDown(defaults.close);
    expect(normal.timeout, const Duration(seconds: 20));
    expect(scan.timeout, const Duration(seconds: 97));
    expect(defaults.timeout, const Duration(seconds: 60));
  });

  testWidgets('模拟慢响应按配置秒数中断并显示实际超时', (tester) async {
    const config = AiConfig(baseUrl: 'https://gateway.invalid', apiKey: 'fake', model: 'm', scanTimeoutSeconds: 87);
    final gate = Completer<http.Response>();
    final client = AiClassifierClient.forScan(config, client: MockClient((_) => gate.future));
    addTearDown(client.close);
    var finished = false;
    final result = expectLater(client.classifyBatch(['午餐', '晚餐'], _names).whenComplete(() => finished = true),
        throwsA(isA<AiException>().having((e) => e.scanReason, 'reason', contains('超时（87 秒）'))));
    await tester.pump(const Duration(seconds: 86));
    expect(finished, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(finished, isTrue);
    await result;
    gate.complete(http.Response('late', 200));
    await tester.pump();
  });

  test('批量 Messages 按临时编号匹配，乱序、漏项、重复和未知分类不会串账', () async {
    final notes = ['早餐', '地铁', '礼物', '超市', '奶茶', '水果'];
    final client = AiClassifierClient(_config('deepseek-flash'), client: MockClient((r) async {
      expect(r.url.path, '/v1/messages');
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      final input = jsonDecode(body['messages'].single['content']);
      expect(input['categories'], _names);
      expect(input['items'], [
        for (var i = 0; i < notes.length; i++) {'id': 'n${i + 1}', 'note': notes[i]},
      ]);
      final reply = jsonEncode({'results': [
        {'id': 'n4', 'category': '购物'},
        {'id': 'n2', 'category': '其他'},
        {'id': 'n1', 'category': '餐饮'},
        {'id': 'n2', 'category': '餐饮'},
        {'id': 'n5', 'category': '未定义'},
        {'id': 'n9', 'category': '购物'},
        {'category': '餐饮'},
      ]});
      return _json({'content': [{'type': 'text', 'text': '```json\n$reply\n```'}]});
    }));
    addTearDown(client.close);
    expect(await client.classifyBatch(notes, _names), ['餐饮', null, null, '购物', null, null]);
  });

  test('批量 Responses 支持正常结果，损坏或缺少编号的回复不会按顺序猜测', () async {
    var reply = '{"results":[{"id":"n2","category":"购物"},{"id":"n1","category":"餐饮"}]}';
    final client = AiClassifierClient(_config('gpt-5'), client: MockClient((r) async {
      expect(r.url.path, '/v1/responses');
      return _json({'output_text': reply});
    }));
    addTearDown(client.close);
    const notes = ['早餐', '鞋子'];
    expect(await client.classifyBatch(notes, _names), ['餐饮', '购物']);
    for (final invalid in ['{', '{"results":[{"category":"购物"}]}']) {
      reply = invalid;
      await expectLater(client.classifyBatch(notes, _names), throwsA(isA<AiException>()));
    }
  });

  test('批量 Responses 与 Chat 共用原始输入，首选不支持才回退', () async {
    final paths = <String>[];
    String? input;
    final client = AiClassifierClient(_config('gpt-5'), client: MockClient((r) async {
      paths.add(r.url.path);
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      if (paths.length == 1) {
        input = body['input'];
        expect(body['instructions'], contains('results'));
        return http.Response('unsupported endpoint', 405);
      }
      expect(body['messages'].first['content'], contains('results'));
      expect(body['messages'].last['content'], input);
      return _json({'choices': [{'message': {'content': '{"results":[{"id":"n2","category":"购物"}]}'}}]});
    }));
    addTearDown(client.close);
    for (var i = 0; i < 2; i++) {
      expect(await client.classifyBatch(['早餐', '鞋子'], _names), [null, '购物']);
    }
    expect(paths, ['/v1/responses', '/v1/chat/completions', '/v1/chat/completions']);
  });

  test('批量遇到 429 保留 Retry-After，不切换协议或自动重发', () async {
    var calls = 0;
    final client = AiClassifierClient(_config('gpt-5'), client: MockClient((r) async {
      calls++;
      return http.Response('rate limit', 429, headers: {'Retry-After': '7'});
    }));
    addTearDown(client.close);
    await expectLater(client.classifyBatch(['早餐', '午餐'], _names), throwsA(isA<AiException>()
        .having((e) => e.retryAfter, '暂停', const Duration(seconds: 7))));
    expect(calls, 1);
  });

  test('自定义地址查询和 GPT 共用版本路径，保留代理前缀和查询参数', () {
    for (final suffix in ['', '/', '/v1/', '/v1/model', '/v1/models', '/v1/chat/completions/', '/responses']) {
      final c = _config('gpt-5', url: 'https://gateway.invalid/team$suffix?group=a');
      expect(c.modelEndpoints.map((u) => u.toString()), [
        'https://gateway.invalid/team/v1/model?group=a',
        'https://gateway.invalid/team/v1/models?group=a',
      ]);
      expect(c.endpoint.toString(), 'https://gateway.invalid/team/v1/responses?group=a');
      expect(c.endpointFor(AiProtocol.chat).path, '/team/v1/chat/completions');
    }
    for (final base in ['https://gateway.invalid', 'https://gateway.invalid/v1/']) {
      expect(_config('', url: base).modelEndpoints.first.path, '/v1/model');
      expect(_config('gpt-5', url: base).endpoint.path, '/v1/responses');
    }
    expect(_config('gpt-5', url: 'https://gateway.invalid/v10').endpoint.path, '/v10/v1/responses');
    expect(_config('gpt-5', url: 'https://gateway.invalid/v1/team').endpoint.path, '/v1/team/responses');
  });

  test('预设模型列表跟随同源套餐，DeepSeek 使用官方根路径', () async {
    for (final (id, path) in [
      ('deepseek', '/models'), ('openai', '/v1/models'), ('kimi', '/v1/models'),
      ('qwen-dashscope', '/compatible-mode/v1/models'), ('volc-coding', '/api/coding/v3/models'),
      ('zhipu', '/api/coding/paas/v4/models'), ('longcat', '/openai/v1/models'),
    ]) {
      final preset = AiPreset.find(id)!;
      final c = _config('', url: preset.baseUrl);
      expect(c.modelEndpoints.single.origin, Uri.parse(preset.baseUrl).origin);
      expect(c.modelEndpoints.single.path, path);
    }
    expect(_config('', url: 'https://api.deepseek.com').modelEndpoints.single.path, '/models');
    expect(_config('', url: 'https://api.deepseek.com.example.invalid').modelEndpoints.first.path, '/v1/model');
    final client = AiClassifierClient(_config('', url: 'https://api.deepseek.com/anthropic/v1'),
        client: MockClient((r) async {
      expect(r.url.toString(), 'https://api.deepseek.com/models');
      expect(r.headers['authorization'], 'Bearer test-token');
      expect(r.headers.containsKey('x-api-key'), isFalse);
      return _json({'data': [{'id': 'deepseek-chat', 'name': 'DeepSeek Chat'}]});
    }));
    addTearDown(client.close);
    expect(await client.listModels(), ['deepseek-chat']);
  });

  test('中转站优先 GET 单数路径，缺失时兼容复数，解析模型 ID 并去重', () async {
    for (final status in [200, 404, 405]) {
      final urls = <String>[];
      final client = AiClassifierClient(_config(''), client: MockClient((r) async {
        urls.add(r.url.path);
        expect(r.method, 'GET');
        expect(r.body, isEmpty);
        expect(r.followRedirects, isFalse);
        expect(r.headers['authorization'], 'Bearer test-token');
        if (urls.length == 1) return http.Response('<html>not found</html>', status);
        return _json({'data': [{'id': ' openai/gpt-5 '}, 'kimi-k3', 'kimi-k3', {}, null, '']});
      }));
      addTearDown(client.close);
      expect(await client.listModels(), ['openai/gpt-5', 'kimi-k3']);
      expect(urls, ['/v1/model', '/v1/models']);
    }
  });

  test('列表的密钥、限流、重定向与服务异常不回退或泄露原文', () async {
    for (final status in [200, 302, 401, 403, 429, 500]) {
      var calls = 0;
      final client = AiClassifierClient(_config(''), client: MockClient((r) async {
        calls++;
        return http.Response('test-token', status);
      }));
      addTearDown(client.close);
      await expectLater(client.listModels(), throwsA(isA<AiException>()
          .having((e) => e.message, 'message', isNot(contains('test-token')))));
      expect(calls, 1);
    }
  });

  test('全部预设均有模型，首选与兜底同源，套餐路径独立', () {
    expect(aiPresets.map((p) => p.id).toSet(), hasLength(aiPresets.length));
    for (final p in aiPresets) {
      expect(p.models, isNotEmpty);
      for (final model in p.models) {
        expect(model, isNot(contains('[1m]')));
        final c = _config(model, url: p.baseUrl);
        final suffix = model.toLowerCase().startsWith('gpt-') ? 'responses' : 'messages';
        expect(c.endpoint.toString(), '${p.baseUrl}/$suffix', reason: p.label);
        final fallback = c.endpointFor(AiProtocol.chat);
        expect(fallback.origin, c.endpoint.origin);
        expect(fallback.path, endsWith('/chat/completions'));
      }
    }
    for (final (id, path) in [
      ('volc-agent', '/api/plan/v3'), ('volc-coding', '/api/coding/v3'),
      ('doubao', '/api/v3'), ('qwen', '/compatible-mode/v1'), ('zhipu', '/api/coding/paas/v4'),
      ('baidu-token', '/v2/tokenplan/personal'), ('tencent-token', '/plan/v3'),
    ]) {
      final preset = AiPreset.find(id)!;
      expect(_config(preset.models.first, url: preset.baseUrl).endpointFor(AiProtocol.chat).path,
          '$path/chat/completions');
    }
  });

  test('同一中转地址按模型名选择协议，保留原始渠道标记和地址前缀', () async {
    const url = 'https://gpt-relay.invalid/team/v1?group=a';
    for (final (model, protocol) in [
      ('gpt-5', AiProtocol.responses),
      ('openai/GPT-5-mini', AiProtocol.responses),
      ('[渠道A]gpt-5', AiProtocol.responses),
      ('relay-gpt-4o', AiProtocol.responses),
      ('gpt-relay/claude-sonnet', AiProtocol.messages),
      ('deepseek-chat', AiProtocol.messages),
    ]) {
      final config = _config(model, url: url);
      final client = AiClassifierClient(config, client: MockClient((request) async {
        expect(request.url.toString(), 'https://gpt-relay.invalid/team/v1/${protocol.suffix}?group=a');
        final body = jsonDecode(utf8.decode(request.bodyBytes));
        expect(body['model'], model);
        return protocol == AiProtocol.responses
            ? _json({'output_text': _choice})
            : _json({'content': [{'type': 'text', 'text': _choice}]});
      }));
      addTearDown(client.close);
      expect((await client.classify('奶茶', _names))!.category, '餐饮');
      expect(client.lastProtocol, protocol);
    }
  });

  test('非 GPT 发送 Messages，请求和解析忽略思考内容', () async {
    final client = AiClassifierClient(_config('glm-5.4'), client: MockClient((r) async {
      expect(r.url.path, '/v1/messages');
      expect(r.followRedirects, isFalse);
      expect(r.headers['x-api-key'], 'test-token');
      expect(r.headers['anthropic-version'], '2023-06-01');
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      expect(body['system'], isNotEmpty);
      expect(body['max_tokens'], greaterThan(0));
      expect(body['messages'].single['role'], 'user');
      expect(body['messages'].single['content'], contains('午餐'));
      return _json({'content': [
        {'type': 'thinking', 'thinking': '{"category":"购物"}'},
        {'type': 'text', 'text': _choice},
      ]});
    }));
    addTearDown(client.close);
    final answer = await client.classify('午餐', _names);
    expect(answer!.category, '餐饮');
    expect(answer.alternatives, ['购物']);
  });

  test('GPT 使用 Responses，包括供应商前缀、大写和完整路径', () async {
    final full = _config('gpt-5', url: 'https://gateway.invalid/chat/completions');
    expect(full.endpointFor(AiProtocol.chat).path, '/chat/completions');
    expect(full.endpoint.path, '/v1/responses');
    final c = _config('openai/GPT-5-mini', url: 'https://gateway.invalid/prefix/v1/chat/completions/');
    final client = AiClassifierClient(c, client: MockClient((r) async {
      expect(r.url.path, '/prefix/v1/responses');
      expect(r.headers['authorization'], 'Bearer test-token');
      expect(r.headers.containsKey('x-api-key'), isFalse);
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      expect(body['input'], contains('早餐'));
      expect(body['instructions'], isNotEmpty);
      expect(body['store'], isFalse);
      expect(body['messages'], isNull);
      return _json({'output': [
        {'type': 'reasoning'},
        {'type': 'message', 'content': [{'type': 'output_text', 'text': _choice}]},
      ]});
    }));
    addTearDown(client.close);
    expect((await client.classify('早餐', _names))!.category, '餐饮');
    expect(_config('chatgpt-4o-latest').primary, AiProtocol.responses);
    expect(_config('notgpt-5').primary, AiProtocol.messages);
  });

  test('两种首选协议均仅在不支持时回退 Chat，同轮不反复探测', () async {
    for (final model in ['gpt-5', 'deepseek-flash']) {
      final config = _config(model);
      final paths = <String>[];
      final client = AiClassifierClient(config, client: MockClient((r) async {
        paths.add(r.url.path);
        if (paths.length == 1) {
          return model == 'gpt-5' ? http.Response('unknown endpoint', 404)
              : http.Response('{"error":{"code":"unsupported_endpoint"}}', 400);
        }
        expect(r.headers.containsKey('x-api-key'), isFalse);
        expect(r.headers['authorization'], 'Bearer test-token');
        expect(jsonDecode(utf8.decode(r.bodyBytes))['messages'].first['role'], 'system');
        return _chat();
      }));
      addTearDown(client.close);
      for (final note in ['早饭', '晚饭']) {
        expect((await client.classify(note, _names))!.category, '餐饮');
      }
      expect(paths, [config.endpoint.path, '/v1/chat/completions', '/v1/chat/completions']);
      expect(client.lastProtocol, AiProtocol.chat);
    }
  });

  test('扫描错误区分超时、模型权限、限流、网页和无效分类，不回显接口内容', () async {
    for (final (code, body, hint) in [
      (0, '', '请求超时'),
      (404, '{"error":{"code":"model_not_found","message":"secret-note"}}', '模型不存在'),
      (429, 'secret-note', '请求受限'),
      (429, '{"error":{"code":"insufficient_quota"}}', '可用额度不足'),
      (200, '<html>secret-note</html>', '返回了网页'),
      (200, '{"output_text":"secret-note"}', '分类 JSON'),
    ]) {
      final client = AiClassifierClient(_config('gpt-5'), client: MockClient((request) async {
        if (code == 0) throw TimeoutException('secret-note');
        return http.Response(body, code);
      }));
      addTearDown(client.close);
      await expectLater(client.classify('secret-note', _names), throwsA(isA<AiException>()
          .having((e) => e.scanReason, 'reason', allOf([contains('Responses'), contains(hint),
              if (code != 0) contains('HTTP $code'), isNot(contains('secret-note'))]))));
    }
  });

  test('鉴权、模型、限流、超时、重定向及空回复均不重复发送', () async {
    for (final code in [0, 200, 302, 400, 401, 403, 404, 429, 500, 503]) {
      var calls = 0;
      final client = AiClassifierClient(_config('gpt-5'), client: MockClient((r) async {
        calls++;
        if (code == 0) throw TimeoutException('offline');
        return http.Response(code == 404 ? '{"error":{"code":"model_not_found"}}' : 'test-token', code);
      }));
      addTearDown(client.close);
      await expectLater(client.classify('午饭', _names),
          throwsA(isA<AiException>().having((e) => e.message, 'message', isNot(contains('test-token')))));
      expect(calls, 1, reason: 'status $code');
    }
  });
}
