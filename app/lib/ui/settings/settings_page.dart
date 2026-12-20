import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'package:finny/data/models.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/ai/ai_scan_page.dart';
import 'package:finny/ui/backup/backup_page.dart';
import 'package:finny/ui/budget/budget_page.dart';
import 'package:finny/ui/import/csv_import_page.dart';
import 'package:finny/ui/settings/ai_profiles_card.dart';
import 'package:finny/ui/settings/category_manage_page.dart';
import 'package:finny/ui/subscriptions/subscription_page.dart';
import 'package:finny/ui/sync/sync_page.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.state});
  final AppState state;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppState get state => widget.state;

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final s = state.settings;
        final store = state.settingsStore;
        return Scaffold(
          appBar: AppBar(title: const Text('设置')),
          body: Narrow(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                FCard(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  child: Column(children: [
                    _link('月预算', BudgetPage(state: state)),
                    const Divider(height: 1),
                    _link('订阅管理', SubscriptionListPage(state: state)),
                    const Divider(height: 1),
                    _link('导入账单', CsvImportPage(state: state)),
                    const Divider(height: 1),
                    _link('个人同步', SyncPage(state: state)),
                    const Divider(height: 1),
                    _link('备份与恢复', BackupPage(state: state)),
                  ]),
                ),
                if (Platform.isWindows && store is DeviceSettingsStore)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                    child: SelectableText(
                      '${!kReleaseMode ? '开发版' : store.settingsFile == null ? '安装版' : '便携版'} · 数据目录\n'
                      '${File(state.repo.db.path).parent.path}',
                      style: const TextStyle(fontSize: 12, color: FinnyColors.ink2),
                    ),
                  ),
                AiProfilesCard(state: state),
                FCard(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('只在本地匹配不上时调用 AI', style: TextStyle(fontSize: 15)),
                            SizedBox(height: 2),
                            Text('关掉后，关键词没命中历史时也先问 AI',
                                style: TextStyle(fontSize: 12, color: FinnyColors.ink3)),
                          ],
                        ),
                      ),
                      Switch(
                        value: s.aiOnlyWhenLocalMisses,
                        activeThumbColor: Colors.white,
                        activeTrackColor: FinnyColors.green,
                        onChanged: (v) => state.updateSettings(s.copyWith(aiOnlyWhenLocalMisses: v)),
                      ),
                    ],
                  ),
                ),
                if (s.aiConfigured)
                  FCard(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: ListTile(
                      leading: const Icon(Icons.auto_awesome_outlined, color: FinnyColors.violet),
                      title: const Text('AI 全量扫描'),
                      subtitle: Text('使用 ${s.activeAi!.label}，先预览再确认'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(AiScanPage(state: state)),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(child: _groupTitle('分类')),
                    TextButton(
                      onPressed: () => _open(CategoryManagePage(state: state)),
                      child: const Text('管理 ›'),
                    ),
                  ],
                ),
                FCard(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 12,
                    children: [
                      for (final c in state.categories)
                        SizedBox(
                          width: 72,
                          child: Column(children: [
                            CategoryBadge(name: c.name, icon: c.icon, color: c.color),
                            const SizedBox(height: 5),
                            Text(c.name, style: const TextStyle(fontSize: 12, color: FinnyColors.ink2)),
                          ]),
                        ),
                    ],
                  ),
                ),
                _groupTitle('学到的分类（${state.learned.length}）'),
                FCard(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  child: _learnedList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _learnedList() {
    if (state.learned.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('保存记录后，这里会列出「描述 → 分类」，下次直接沿用。',
            style: TextStyle(color: FinnyColors.ink3, fontSize: 13)),
      );
    }
    final items = state.learned.take(50).toList();
    return Column(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const Divider(),
          _learnedRow(items[i]),
        ],
        if (state.learned.length > 50)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text('只显示最近 50 条', style: TextStyle(fontSize: 12, color: FinnyColors.ink3)),
          ),
      ],
    );
  }

  Widget _learnedRow(LearnedMapping m) {
    final c = state.categoryById(m.categoryId);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(m.key, style: const TextStyle(fontSize: 14), overflow: TextOverflow.ellipsis)),
          const Text(' → ', style: TextStyle(color: FinnyColors.ink3)),
          CategoryBadge(name: c.name, icon: c.icon, color: c.color, size: 22),
          const SizedBox(width: 6),
          Text(c.name, style: const TextStyle(fontSize: 14)),
          const SizedBox(width: 8),
          Text('${m.hits} 次', style: const TextStyle(fontSize: 12, color: FinnyColors.ink3)),
          IconButton(
            tooltip: '忘掉',
            icon: const Icon(Icons.close, size: 16, color: FinnyColors.ink3),
            onPressed: () => state.forget(m.key),
          ),
        ],
      ),
    );
  }

  Widget _link(String title, Widget page) => ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title, style: const TextStyle(fontSize: 15)),
        trailing: const Icon(Icons.chevron_right, size: 18),
        onTap: () => _open(page),
      );

  Widget _groupTitle(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
        child: Text(text, style: const TextStyle(fontSize: 13, color: FinnyColors.ink3)),
      );

}
