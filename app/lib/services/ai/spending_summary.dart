import 'dart:convert';

import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/state/app_state.dart';

String _money(int cents) => '¥${formatYuan(cents, grouping: false)}';
String _date(DateTime day) => day.toIso8601String().split('T').first;
String _change(int cents) => cents == 0 ? '持平' : '${cents > 0 ? '增加' : '减少'}${_money(cents.abs())}';

String _breakdown(SpendingTotals totals) => totals.categories.entries.map((e) =>
    '${jsonEncode(e.key)} ${_money(e.value.cents)}（${e.value.count} 笔）').join('、');

String _period(String label, DateTime start, DateTime end, SpendingTotals totals) {
  final last = DateTime(end.year, end.month, end.day - 1);
  return '$label（${_date(start)} 至 ${_date(last)}）共 ${totals.count} 笔，支出 ${_money(totals.cents)}'
      '${totals.count == 0 ? '' : '。各分类合计为 ${_breakdown(totals)}'}';
}

/// 本地展示和问答请求共用这一份白名单，禁止把账单、订阅或配置对象直接序列化。
Future<List<String>> spendingSummary(AppState state) async {
  final period = state.selectedPeriod;
  final status = state.status;
  if (status == null || status.period != period) throw StateError('账本正在切换月份');
  final today = dateOnly(state.clock());
  final current = period.contains(today);
  final days = current ? period.dayIndexOf(today) + 1 : period.days;
  final end = period.dayAt(days);
  final prev = period.previous;
  final compareDays = days.clamp(1, prev.days);
  final pending = current ? state.subscriptionSummary : null;
  final base = state.baseBudget;
  final available = status.budget;
  final read = state.repo.spendingTotals;
  final selected = await read(period.start, end);
  final previous = await read(prev.start, prev.end);
  final left = compareDays == days ? selected : await read(period.start, period.dayAt(compareDays));
  final right = compareDays == prev.days ? previous : await read(prev.start, prev.dayAt(compareDays));
  final changes = <String>[];
  for (final name in {...left.categories.keys, ...right.categories.keys}) {
    final delta = (left.categories[name]?.cents ?? 0) - (right.categories[name]?.cents ?? 0);
    if (delta != 0) changes.add('${jsonEncode(name)} ${_change(delta)}');
  }
  final lines = [
    '所选预算周期 ${period.historyLabel}，${current ? '统计到今天' : '已结束'}。币种为人民币。',
    _period('本期', period.start, end, selected),
    _period('上期全期', prev.start, prev.end, previous),
    '各取前 $compareDays 天，本期 ${_money(left.cents)}，上期 ${_money(right.cents)}，'
        '${_change(left.cents - right.cents)}。${changes.join('、')}',
    if (available == null || base == null)
      '本期未设预算'
    else ...[
      '基础预算 ${_money(base)}，往期转入 ${_money(available - base)}，'
          '可用预算 ${_money(available)}，扣除已记支出后余额 ${_money(available - selected.cents)}。',
      if (current) '含今天剩余 ${period.days - days + 1} 天。',
    ],
    '本期已入账订阅 ${selected.subscriptionCount} 笔，合计 ${_money(selected.subscriptionCents)}，已计入支出。',
    if (pending != null)
      '本期待扣人民币订阅 ${pending.count} 笔，合计 ${_money(pending.cents)}，另有外币 ${pending.foreignCount} 笔未折算。'
          '${available == null ? '' : '预留人民币待扣后余额 ${_money(available - selected.cents - pending.cents)}。'}',
  ];
  if (current) {
    final monday = weekStart(today);
    final lastMonday = DateTime(monday.year, monday.month, monday.day - 7);
    lines.add(_period('上周', lastMonday, monday, await read(lastMonday, monday)));
  }
  return lines;
}
