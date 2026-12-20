import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../core/period.dart';
import '../data/subscription_model.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// 订阅管理页的扣款卡片与时间轴。
class SubscriptionDeck extends StatefulWidget {
  const SubscriptionDeck({super.key, required this.state});

  final AppState state;

  @override
  State<SubscriptionDeck> createState() => _SubscriptionDeckState();
}

class _SubscriptionDeckState extends State<SubscriptionDeck> {
  int _focused = 0;

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final subs = state.subscriptions.where((s) => s.isActive).toList();
    if (subs.isEmpty) return const SizedBox.shrink();
    final index = _focused.clamp(0, subs.length - 1);
    final today = state.clock();
    final days = subs[index].daysUntilDue(today);
    final label = days < 0 ? '已逾期 ${-days} 天' : days == 0 ? '今天到期' : '$days 天后';
    void focus(int i) => setState(() => _focused = i.clamp(0, subs.length - 1));
    return Column(children: [
      Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
        if (subs.length > 1) ...[
          IconButton(tooltip: '上一项', onPressed: index > 0 ? () => focus(index - 1) : null,
              icon: const Icon(Icons.chevron_left)),
          Text('${index + 1} / ${subs.length}'),
          IconButton(tooltip: '下一项', onPressed: index + 1 < subs.length ? () => focus(index + 1) : null,
              icon: const Icon(Icons.chevron_right)),
        ],
      ]),
      GestureDetector(
        onHorizontalDragEnd: (d) {
          final speed = d.primaryVelocity ?? 0;
          if (speed.abs() > 100) focus(index + (speed < 0 ? 1 : -1));
        },
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.only(top: 34, left: 12),
            child: _CardStack(subs: subs, focused: index, today: today),
          ),
        ),
      ),
      _Timeline(subs: subs, focused: index, today: today, onTap: focus),
      const SizedBox(height: 14),
    ]);
  }
}

/// 扇形卡片堆叠——所有卡以底部中心为轴旋转，像手握扑克牌。
class _CardStack extends StatelessWidget {
  const _CardStack({
    required this.subs,
    required this.focused,
    required this.today,
  });

  final List<Subscription> subs;
  final int focused;
  final DateTime today;

  static const _cardW = 300.0;
  static const _cardH = 185.0;

  // 每一层的旋转角度（弧度）和颜色透明度，index 0 = 最底层
  static const _layers = [
    (angle: 0.22, alpha: 0.35),   // 最底层，转最多
    (angle: 0.12, alpha: 0.55),   // 中层
  ];

  @override
  Widget build(BuildContext context) {
    final sub = subs[focused.clamp(0, subs.length - 1)];
    final baseColor = Color(sub.color);

    return SizedBox(
      width: _cardW + 60,   // 给扇形留右侧空间
      height: _cardH + 40,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 背景卡（从最底层画起，以底部中心为旋转轴）
          for (var i = _layers.length - 1; i >= 0; i--)
            Positioned(
              left: 0, top: 0,
              child: Transform(
                alignment: Alignment.bottomCenter,
                transform: Matrix4.rotationZ(_layers[i].angle),
                child: Opacity(
                  opacity: _layers[i].alpha,
                  child: Container(
                    width: _cardW,
                    height: _cardH,
                    decoration: BoxDecoration(
                      color: baseColor.withValues(alpha: 0.25 - i * 0.05),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [
                        BoxShadow(
                          color: baseColor.withValues(alpha: 0.15),
                          blurRadius: 12,
                          offset: const Offset(4, 6),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // 前景主卡，微微左倾（-3度）
          Positioned(
            left: 0, top: 0,
            child: Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.rotationZ(-0.04),
              child: _FrontCard(sub: sub, today: today),
            ),
          ),
        ],
      ),
    );
  }
}

class _FrontCard extends StatelessWidget {
  const _FrontCard({required this.sub, required this.today});
  final Subscription sub;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final days = sub.daysUntilDue(today);
    final overdue = days < 0;
    final dueColor = overdue ? FinnyColors.red : (days <= 3 ? FinnyColors.orange : FinnyColors.ink);
    return Container(
      width: 320,
      height: 190,
      decoration: BoxDecoration(
        color: FinnyColors.card,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(color: Color(0x20000000), blurRadius: 24, offset: Offset(0, 8)),
        ],
      ),
      child: Column(
        children: [
          // 顶部：图标 + 名称 + 日期
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: Row(children: [
              SubscriptionIcon(sub: sub, size: 44),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(sub.name,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(
                      '${sub.nextDue.month}月${sub.nextDue.day}日  周${weekdayNames[sub.nextDue.weekday - 1]}',
                      style: TextStyle(fontSize: 13, color: dueColor),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: overdue ? const Color(0xFFFBE7E4) : FinnyColors.greenSoft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  sub.cycleLabel,
                  style: TextStyle(
                      fontSize: 11,
                      color: overdue ? FinnyColors.red : FinnyColors.green,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ]),
          ),
          // 虚线分隔
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: _DashedDivider(),
          ),
          // 金额
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                      text: sub.currency == 'CNY' ? '¥' : sub.currency,
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500),
                    ),
                    TextSpan(
                      text: formatYuan(sub.amountCents),
                      style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700, height: 1),
                    ),
                  ]),
                  style: const TextStyle().merge(numStyle),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedDivider extends StatelessWidget {
  const _DashedDivider();

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size(double.infinity, 1),
        painter: _DashedLinePainter(),
      );
}

class _DashedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = FinnyColors.line
      ..strokeWidth = 1.5;
    var x = 0.0;
    while (x < size.width) {
      canvas.drawLine(Offset(x, 0), Offset((x + 6).clamp(0, size.width), 0), p);
      x += 10;
    }
  }

  @override
  bool shouldRepaint(_DashedLinePainter _) => false;
}

/// 时间轴：展示扣款日前后三天。
class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.subs,
    required this.focused,
    required this.today,
    required this.onTap,
  });

  final List<Subscription> subs;
  final int focused;
  final DateTime today;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    // 居中显示以 focused 订阅的 nextDue 为中心的 ±3 天
    final focusedDue = subs[focused.clamp(0, subs.length - 1)].nextDue;
    final center = DateTime(focusedDue.year, focusedDue.month, focusedDue.day);
    final days = List.generate(7, (i) => DateTime(center.year, center.month, center.day + i - 3));

    // 哪些日期有订阅
    final dueMap = <DateTime, List<Subscription>>{};
    for (final s in subs) {
      final d = DateTime(s.nextDue.year, s.nextDue.month, s.nextDue.day);
      dueMap.putIfAbsent(d, () => []).add(s);
    }

    return SizedBox(
      height: 56,
      child: Row(
        children: List.generate(days.length, (i) {
          final day = days[i];
          final isToday = dateOnly(today) == day;
          final isFocused = day == center;
          final daySubs = dueMap[day] ?? [];
          return Expanded(child: GestureDetector(
            onTap: () {
              if (daySubs.isNotEmpty) {
                final subIdx = subs.indexOf(daySubs.first);
                if (subIdx >= 0) onTap(subIdx);
              }
            },
            child: Container(
              width: 36,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: isFocused ? FinnyColors.ink : (isToday ? FinnyColors.greenSoft : null),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '${day.day}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: isFocused ? Colors.white : (isToday ? FinnyColors.green : FinnyColors.ink2),
                    ),
                  ),
                  const SizedBox(height: 3),
                  if (daySubs.isNotEmpty)
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: isFocused ? Colors.white : Color(daySubs.first.color),
                        shape: BoxShape.circle,
                      ),
                    )
                  else
                    const SizedBox(height: 6),
                ],
              ),
            ),
          ));
        }),
      ),
    );
  }
}

/// 订阅图标：emoji 或首字母色块。
class SubscriptionIcon extends StatelessWidget {
  const SubscriptionIcon({super.key, required this.sub, required this.size});
  final Subscription sub;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Color(sub.color),
          borderRadius: BorderRadius.circular(size * 0.28),
        ),
        child: Text(
          sub.icon.characters.length == 1 ? sub.icon : sub.name.characters.first,
          style: TextStyle(fontSize: size * 0.4, color: Colors.white),
        ),
      );
  }
}
