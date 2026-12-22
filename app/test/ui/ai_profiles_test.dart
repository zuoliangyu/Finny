@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'package:finny/core/classifier.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/ai/ai_client.dart';
import 'package:finny/services/backup/backup_service.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/settings/ai_profiles_card.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const a = AiConfig(id: 'a', name: '日常', baseUrl: 'https://example.invalid/v1', model: 'kimi-k3', apiKey: 'key-a');
const b = AiConfig(id: 'b', name: '备用', baseUrl: 'https://example.invalid/v1', model: 'gpt-5', apiKey: 'key-b',
    scanConcurrency: 3, scanBatchSize: 6, scanTimeoutSeconds: 97);

class _TestState extends Fake with ChangeNotifier implements AppState {
  @override
  AppSettings settings = const AppSettings();
  @override
  Future<void> updateSettings(AppSettings next) async {
    settings = next;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('旧单套配置自动保留，多套配置和当前选择重启后仍然有效', () async {
    SharedPreferences.setMockInitialValues({'ai_base_url': a.baseUrl, 'ai_model': a.model});
    FlutterSecureStorage.setMockInitialValues({'ai_api_key':a.apiKey});
    final store = DeviceSettingsStore();
    final old = await store.load();
    expect(old.activeAi!.apiKey, a.apiKey);
    final saved = old.saveProfile(b);
    expect(saved.activeAi!.model, a.model);
    await store.save(saved.copyWith(activeAiId: b.id));
    final loaded = await DeviceSettingsStore().load();
    expect(loaded.aiProfiles.map((c) => c.apiKey), [a.apiKey, b.apiKey]);
    expect(loaded.aiProfiles.map((c) => c.scanConcurrency), [5, 3]);
    expect(loaded.aiProfiles.map((c) => c.scanBatchSize), [10, 6]);
    expect(loaded.aiProfiles.map((c) => c.scanTimeoutSeconds), [60, 97]);
    expect(loaded.activeAi!.label, b.label);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().map((k) => prefs.get(k)).join(), isNot(contains('key-')));
    expect(await const FlutterSecureStorage().read(key: 'ai_api_key'), isNull);
    await store.save(loaded.removeProfile('b'));
    final remaining = await store.load();
    expect(remaining.aiConfigured, isFalse);
    expect(remaining.aiProfiles.single.model, a.model);
    await store.save(remaining.removeProfile('legacy'));
    expect((await store.load()).aiProfiles, isEmpty);
  });

  test('单笔和扫描只使用当前配置，测试其他接口不更换当前配置，备份不含密钥', () async {
    final calls = <String>[];
    final db = await FinnyDatabase.open(databaseFactoryFfi, inMemoryDatabasePath);
    final state = AppState(
      repo: Repository(db),
      settingsStore: MemorySettingsStore(const AppSettings(aiProfiles: [a,b], activeAiId: 'b')),
      aiCall: (c, note, names) async {
        calls.add(c.id);
        return const AiChoice('餐饮', []);
      },
    );
    addTearDown(() async { state.dispose(); await db.close(); });
    await state.init();
    await state.testAi(a);
    await state.suggest('未匹配内容');
    await state.repo.saveTxn(TxnDraft(amount: 100, note: 'abc', time: state.clock(),
        categoryId: state.categories.first.id, classSource: ClassSource.fallback));
    final scan = await state.prepareAiScan();
    expect(scan.config.id, 'b');
    await scan.run(() {});
    await state.updateSettings(state.settings.copyWith(activeAiId: 'a'));
    await state.suggest('未匹配内容');
    await state.updateSettings(state.settings.copyWith(activeAiId: ''));
    expect((await state.suggest('未匹配内容')).source, ClassSource.fallback);
    expect(calls, ['a','b','b','a']);
    final backup = utf8.decode(await BackupService(state).export());
    expect(backup, isNot(contains('key-')));
    expect(backup, isNot(contains('example.invalid')));
  });

  testWidgets('自定义站点自动获取，搜索选中 GPT 并保存，过期返回不会覆写新列表', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final state = _TestState();
    final old = Completer<http.Response>();
    final hosts = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AiProfilesCard(
      state: state,
      modelClient: (config) => AiClassifierClient(config, client: MockClient((r) async {
        hosts.add(r.url.host);
        expect(r.url.path, '/v1/model');
        if (r.url.host == 'old.invalid') return old.future;
        expect(r.headers['authorization'], 'Bearer new-key');
        return http.Response('{"models":["openai/gpt-5","kimi-k3"]}', 200);
      })),
    ))));
    await tester.tap(find.text('添加配置'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), 'https://old.invalid');
    await tester.enterText(fields.at(2), 'old-key');
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(fields.at(1), 'https://new.invalid/v1');
    expect(tester.widget<TextField>(fields.at(2)).controller!.text, isEmpty);
    await tester.enterText(fields.at(2), 'new-key');
    await tester.pump(const Duration(seconds: 1));
    old.complete(http.Response('["old-model"]', 200));
    await tester.pumpAndSettle();
    expect(hosts, ['old.invalid', 'new.invalid']);
    expect(find.textContaining('已获取 2 个模型'), findsOneWidget);
    await tester.tap(find.byTooltip('选择模型'));
    await tester.pumpAndSettle();
    expect(find.text('kimi-k3'), findsOneWidget);
    await tester.enterText(fields.last, 'GPT');
    await tester.pumpAndSettle();
    expect(find.text('kimi-k3'), findsNothing);
    await tester.tap(find.text('openai/gpt-5'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Responses 优先'), findsOneWidget);
    await tester.tap(find.text('保存并启用'));
    await tester.pumpAndSettle();
    expect(state.settings.activeAi!.model, 'openai/gpt-5');
    expect(state.settings.activeAi!.endpoint.toString(), 'https://new.invalid/v1/responses');
  });

  testWidgets('仅填地址即可查公开列表，单模型自动填写，刷新不覆盖手填值', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AiProfilesCard(
      state: _TestState(),
      modelClient: (config) => AiClassifierClient(config, client: MockClient((r) async {
        expect(r.headers.containsKey('authorization'), isFalse);
        return http.Response('{"data":[{"id":"gpt-5"}]}', 200);
      })),
    ))));
    await tester.tap(find.text('添加配置'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), 'https://public.invalid');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(fields.at(3)).controller!.text, 'gpt-5');
    await tester.enterText(fields.at(3), 'my-model');
    await tester.tap(find.byTooltip('刷新模型列表'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(fields.at(3)).controller!.text, 'my-model');
  });

  testWidgets('扫描超时默认 60 秒，拒绝越界值，重新编辑时保留自定义秒数', (tester) async {
    final state = _TestState()..settings = const AppSettings(aiProfiles: [a], activeAiId: 'a');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListenableBuilder(
      listenable: state, builder: (_, _) => AiProfilesCard(state: state),
    ))));
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tap(find.byTooltip('编辑 日常'));
    final field = find.widgetWithText(TextField, '超时（秒）');
    expect(tester.widget<TextField>(field).controller!.text, '60');
    for (final invalid in ['', '0', '601', '1.2']) {
      await tester.enterText(field, invalid);
      await tap(find.text('保存'));
      expect(find.textContaining('扫描超时请填写'), findsOneWidget);
      expect(state.settings.activeAi!.scanTimeoutSeconds, 60);
    }
    await tester.enterText(field, '87');
    await tap(find.text('保存'));
    expect(state.settings.activeAi!.scanTimeoutSeconds, 87);
    await tap(find.byTooltip('编辑 日常'));
    expect(tester.widget<TextField>(field).controller!.text, '87');
  });

  testWidgets('自定义地址未填模型时不预判协议，改模型后立即更新提示', (tester) async {
    final state = _TestState();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AiProfilesCard(state: state))));
    await tester.tap(find.text('添加配置'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), 'https://relay.invalid/v1');
    await tester.pump();
    expect(find.text('选择或填写模型后自动匹配协议'), findsOneWidget);
    expect(find.textContaining('Messages 优先'), findsNothing);
    for (final (model, label) in [
      ('openai/GPT-5-mini', 'Responses 优先'),
      ('deepseek-chat', 'Messages 优先'),
      ('[渠道A]gpt-5', 'Responses 优先'),
      ('', '选择或填写模型后自动匹配协议'),
    ]) {
      await tester.enterText(fields.at(3), model);
      await tester.pump();
      expect(find.textContaining(label), findsOneWidget);
    }
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
  });

  testWidgets('同一服务商可保存两套配置，点选当前项，切换服务商时清除旧密钥', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 800);
    addTearDown(tester.view.reset);
    final state = _TestState();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListenableBuilder(
      listenable: state, builder: (_, _) => AiProfilesCard(state: state),
    ))));
    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    Future<void> pick(String label, String query) async {
      await tap(find.text(label).last);
      await tester.enterText(find.byType(TextField).last, query);
      await tester.pumpAndSettle();
      await tap(find.text(query).last);
    }
    for (final c in [a, b]) {
      await tap(find.text('添加配置'));
      await pick('选择预设或自定义接口', 'DeepSeek 深度求索');
      if (c == b) {
        await tap(find.byType(DropdownButton<int>).first);
        await tap(find.text('3').last);
        await tap(find.byType(DropdownButton<int>).last);
        await tap(find.text('8').last);
      }
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), c.label);
      expect(tester.widget<TextField>(fields.at(1)).controller!.text, contains('api.deepseek.com'));
      await tester.enterText(fields.at(2), c.apiKey);
      await tap(find.text(c == a ? '保存并启用' : '保存'));
    }
    expect(state.settings.aiProfiles, hasLength(2));
    expect(state.settings.aiProfiles.map((c) => c.scanConcurrency), [5, 3]);
    expect(state.settings.aiProfiles.map((c) => c.scanBatchSize), [10, 8]);
    expect(state.settings.activeAi!.apiKey, a.apiKey);
    await tap(find.text(b.label));
    expect(state.settings.activeAi!.apiKey, b.apiKey);
    await tap(find.byTooltip('编辑 备用'));
    await pick('DeepSeek 深度求索', 'OpenAI GPT');
    expect(tester.widget<TextField>(find.byType(TextField).at(2)).controller!.text, isEmpty);
    expect(find.textContaining('Responses 优先'), findsOneWidget);
    await tap(find.byType(CloseButton));
    // 有未保存的修改时先确认。
    await tap(find.text('放弃'));
    expect(state.settings.activeAi!.apiKey, b.apiKey);
    await tap(find.text('仅用本地分类'));
    expect(state.settings.aiConfigured, isFalse);
    expect(state.settings.aiProfiles, hasLength(2));
  });
}
