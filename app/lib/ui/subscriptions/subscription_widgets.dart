import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/ui/theme/widgets.dart';

String subscriptionPrice(Subscription s) =>
    s.currency == 'CNY' ? formatMoney(s.amountCents) : '${s.currency} ${formatYuan(s.amountCents)}';

String subscriptionStatus(Subscription s, DateTime today) {
  if (s.status == SubStatus.paused) return '已暂停';
  if (s.status == SubStatus.cancelled) return '已停用';
  final days = s.daysUntilDue(today);
  return switch (days) {
    < 0 => '逾期 ${-days} 天',
    0 => '今天扣款',
    1 => '明天扣款',
    <= 7 => '$days 天后扣款',
    _ => '${s.nextDue.year == today.year ? '' : '${s.nextDue.year}年'}${s.nextDue.month}月${s.nextDue.day}日扣款',
  };
}

/// emoji 或名称首字，底色取订阅颜色的浅色。
class SubscriptionIcon extends StatelessWidget {
  const SubscriptionIcon({super.key, required this.sub, this.size = 32});
  final Subscription sub;
  final double size;

  @override
  Widget build(BuildContext context) => CategoryBadge(
        name: '',
        icon: sub.icon.characters.length == 1 ? sub.icon : sub.name.characters.firstOrNull ?? '·',
        color: sub.color,
        size: size,
      );
}
