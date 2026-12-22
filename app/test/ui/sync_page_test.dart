import 'package:finny/services/sync/sync_config.dart';
import 'package:finny/services/sync/sync_controller.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/sync/sync_page.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _State extends Fake implements AppState {
  @override
  final _Controller sync = _Controller();
}

class _Controller extends Fake with ChangeNotifier implements SyncController {
  @override
  bool get busy => false;
  @override
  String get status => '';
  @override
  DateTime? get lastSuccess => null;

  final plan = _Plan();
  SyncConfig? submitted;
  Map<String, bool>? choices;

  @override
  Future<SyncPreview> preview(SyncConfig config, {bool automatic = false}) async {
    submitted = config;
    return plan;
  }

  @override
  Future<void> confirm(SyncPreview preview, Map<String, bool> choices) async {
    this.choices = choices;
    await submitted!.save();
    preview.close();
  }

  @override
  Future<void> disconnect() => SyncConfig.clear();

  @override
  Future<void> setAutoSync(bool enabled) async {
    final config = submitted!;
    await SyncConfig(
      endpoint: config.endpoint,
      username: config.username,
      password: config.password,
      passphrase: config.passphrase,
      autoSync: enabled,
    ).save();
  }
}

class _Plan extends Fake implements SyncPreview {
  @override
  int get localCount => 3;
  @override
  int get remoteCount => 4;
  @override
  int get mergedCount => 5;
  @override
  int countWith(Map<String, bool> choices) => mergedCount;
  @override
  List<SyncConflict> get conflicts => [_Conflict()];

  bool closed = false;
  @override
  void close() => closed = true;
}

class _Conflict extends Fake implements SyncConflict {
  @override
  String get key => 'test';
  @override
  bool get hasOwn => true;
  @override
  String get title => '午餐';
  @override
  String get local => '本机备注';
  @override
  String get remote => '云端备注';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<_State> open(WidgetTester tester) async {
    final state = _State();
    await tester.pumpWidget(MaterialApp(home: SyncPage(state: state)));
    await tester.pumpAndSettle();
    return state;
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester) async {
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'demo@example.invalid');
    await tester.enterText(fields.at(1), 'fake-app-password');
    await tester.enterText(fields.at(2), 'demo-passphrase');
  }

  testWidgets('坚果云预览取消不保存，拒绝非 HTTPS 目录和过短口令', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    final state = await open(tester);
    await fill(tester);
    await tester.enterText(find.byType(TextField).last, 'too-short');
    await tap(tester, '预览同步');
    expect(state.sync.submitted, isNull);
    await tester.enterText(find.byType(TextField).last, 'demo-passphrase');
    await tap(tester, '预览同步');
    expect(state.sync.submitted!.endpoint, SyncConfig.jianguoyun);
    expect(state.sync.submitted!.autoSync, isFalse);
    await tap(tester, '取消');
    expect(state.sync.plan.closed, isTrue);
    expect(await SyncConfig.load(), isNull);
    await tap(tester, '自定义 WebDAV');
    await tester.enterText(find.byType(TextField).first, 'http://example.invalid');
    await tap(tester, '预览同步');
    expect(find.textContaining('请填写 HTTPS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同步逐个选定冲突才能确认，保存凭据后可断开', (tester) async {
    final state = await open(tester);
    await fill(tester);
    await tap(tester, '预览同步');
    expect(find.textContaining('本机 3 笔 · 云端 4 笔'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, '确认同步');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tap(tester, '云端备注');
    await tap(tester, '确认同步');
    expect(state.sync.choices, {'test': false});
    expect((await SyncConfig.load())!.password, 'fake-app-password');
    expect(find.byType(TextField), findsNothing);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect((await SyncConfig.load())!.autoSync, isTrue);
    await tap(tester, '断开同步');
    await tap(tester, '断开');
    expect(await SyncConfig.load(), isNull);
    expect(find.byType(TextField), findsNWidgets(3));
  });
}
