import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/classifier.dart';

class AiConfig {
  const AiConfig({required this.baseUrl, required this.apiKey, required this.model});

  final String baseUrl;
  final String apiKey;
  final String model;

  bool get isComplete =>
      baseUrl.trim().isNotEmpty && apiKey.trim().isNotEmpty && model.trim().isNotEmpty;

  /// 兼容只填到 `/v1` 或直接填完整 `/chat/completions` 两种写法。
  Uri get endpoint {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (!base.endsWith('/chat/completions')) base = '$base/chat/completions';
    return Uri.parse(base);
  }
}

class AiException implements Exception {
  AiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 调用任意兼容 OpenAI Chat Completions 的接口做分类。
///
/// 只发送这一句描述和分类名单，不发送金额和其他账本数据。
class AiClassifierClient {
  AiClassifierClient(this.config, {http.Client? client, this.timeout = const Duration(seconds: 20)})
      : _client = client ?? http.Client();

  final AiConfig config;
  final http.Client _client;
  final Duration timeout;

  static const _system = '你是记账分类助手。根据用户的一句消费描述，从给定分类中选出最合适的一个，'
      '再按可能性给出最多两个备选。只返回一个 JSON 对象，不要其他文字：'
      '{"category":"分类名","alternatives":["分类名","分类名"]}。'
      '分类名必须原样来自列表；实在判断不了就选「其他」。';

  Future<AiChoice?> classify(String note, List<String> categoryNames) async {
    final body = jsonEncode({
      'model': config.model.trim(),
      'temperature': 0,
      'messages': [
        {'role': 'system', 'content': _system},
        {'role': 'user', 'content': '分类列表：${categoryNames.join('、')}\n消费描述：$note'},
      ],
    });
    final http.Response response;
    try {
      response = await _client
          .post(
            config.endpoint,
            headers: {
              'Content-Type': 'application/json; charset=utf-8',
              'Authorization': 'Bearer ${config.apiKey.trim()}',
            },
            body: utf8.encode(body),
          )
          .timeout(timeout);
    } on Exception catch (e) {
      throw AiException('无法连接 AI 接口：${_short(e.toString())}');
    }
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) {
      throw AiException('AI 接口返回 ${response.statusCode}：${_short(_errorMessage(text))}');
    }
    final content = _content(text);
    if (content == null) throw AiException('AI 接口返回的格式无法识别');
    return parseChoice(content, categoryNames);
  }

  /// 从模型回复里取出 JSON，并过滤掉列表里没有的分类名。
  static AiChoice? parseChoice(String content, List<String> categoryNames) {
    final match = RegExp(r'\{[\s\S]*\}').firstMatch(content);
    if (match == null) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(match[0]!);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final names = categoryNames.toSet();
    final category = decoded['category'];
    if (category is! String || !names.contains(category.trim())) return null;
    final alts = <String>[];
    final rawAlts = decoded['alternatives'];
    if (rawAlts is List) {
      for (final a in rawAlts) {
        if (a is String && names.contains(a.trim()) && a.trim() != category.trim()) {
          alts.add(a.trim());
        }
      }
    }
    return AiChoice(category.trim(), alts);
  }

  static String? _content(String body) {
    try {
      final json = jsonDecode(body);
      final choices = json is Map ? json['choices'] : null;
      if (choices is List && choices.isNotEmpty) {
        final message = choices.first['message'];
        final content = message is Map ? message['content'] : null;
        if (content is String) return content;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  static String _errorMessage(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map) {
        final error = json['error'];
        if (error is Map && error['message'] is String) return error['message'] as String;
        if (json['message'] is String) return json['message'] as String;
      }
    } on FormatException {
      // 不是 JSON，直接截取原文。
    }
    return body;
  }

  static String _short(String text) =>
      text.length > 120 ? '${text.substring(0, 120)}…' : text;

  void close() => _client.close();
}
