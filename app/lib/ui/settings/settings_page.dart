import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/version.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/ai/ai_scan_page.dart';
import 'package:finny/ui/backup/backup_page.dart';
import 'package:finny/ui/budget/budget_page.dart';
import 'package:finny/ui/import/csv_import_page.dart';
import 'package:finny/ui/settings/ai_profiles_card.dart';
import 'package:finny/ui/settings/category_manage_page.dart';
import 'package:finny/ui/sync/sync_page.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([state, state.sync]),
        builder: (context, _) {
          final s = state.settings;
          final store = state.settingsStore;
          final sync = state.sync;
          final budget = state.viewingCurrent ? state.baseBudget : null;
          return Scaffold(
            appBar: AppBar(title: const Text('设置')),
            body: PageList(children: [
              const SectionTitle('记账'),
              RowGroup(children: [
                _link(context, '月预算', BudgetPage(state: state),
                    value: budget == null ? null : formatMoney(budget)),
                _link(context, '分类', CategoryManagePage(state: state), value: '${state.categories.length} 个'),
              ]),
              const SectionTitle('数据'),
              RowGroup(children: [
                _link(context, '导入账单', CsvImportPage(state: state)),
                _link(context, '个人同步', SyncPage(state: state),
                    value: sync.needsAttention ? '需要处理' : sync.connected ? '已连接' : null,
                    warn: sync.needsAttention),
                _link(context, '备份与恢复', BackupPage(state: state)),
              ]),
              AiProfilesCard(state: state),
              RowGroup(children: [
                SwitchListTile(
                  title: const Text('优先使用本地分类'),
                  subtitle: const Text('历史和关键词都没匹配上时才调用 AI'),
                  value: s.aiOnlyWhenLocalMisses,
                  onChanged: (v) => state.updateSettings(s.copyWith(aiOnlyWhenLocalMisses: v)),
                ),
                if (s.aiConfigured) _link(context, 'AI 全量扫描', AiScanPage(state: state)),
              ]),
              Text('Finny ${appVersion.replaceFirst('+', '（')}）', style: context.caption),
              if (isDesktop && store is DeviceSettingsStore)
                SelectableText(
                  '${!kReleaseMode ? '开发版 · ' : !Platform.isWindows ? '' : store.settingsFile == null ? '安装版 · ' : '便携版 · '}数据目录\n'
                  '${File(state.repo.db.path).parent.path}',
                  style: context.caption,
                ),
            ]),
          );
        },
      );

  Widget _link(BuildContext context, String title, Widget page, {String? value, bool warn = false}) => ListTile(
        title: Text(title),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (value != null)
            Text(value,
                style: TextStyle(fontSize: 13, color: warn ? context.colors.orangeText : context.colors.ink3)
                    .merge(numStyle)),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, size: 18, color: context.colors.ink3),
        ]),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
      );
}
