import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../core/period.dart';
import '../data/subscription_model.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// 首页顶部：订阅卡片堆叠 + 时间轴 + 快速记账栏。
class SubscriptionDeck extends StatefulWidget {
  const SubscriptionDeck({
    super.key,
    required this.state,
    required this.onRecord,
    required this.onManage,
  });

  final AppState state;
  final VoidCallback onRecord;
  final VoidCallback onManage;

  @override
  State<SubscriptionDeck> createState() => _SubscriptionDeckState();
}

class _SubscriptionDeckState extends State<SubscriptionDeck> {
  int _focused = 0;

  AppState get state => widget.state;

  @override
  void didUpdateWidget(SubscriptionDeck old) {
    super.didUpdateWidget(old);
    final subs = state.subscriptions.where((s) => s.isActive).toList();
    if (_focused >= subs.length) _focused = 0;
  }

  @override
  Widget build(BuildContext context) {
    final subs = state.subscriptions.where((s) => s.isActive).toList();
    subs.sort((a, b) => a.nextDue.compareTo(b.nextDue));
    final today = state.clock();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 顶部日期行
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 16, 0),
          child: Row(children: [
            GestureDetector(
              onTap: widget.onManage,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    subs.isEmpty
                        ? '暂无订阅'
                        : '${subs[_focused.clamp(0, subs.length - 1)].daysUntilDue(today)} 天后',
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _dateLabel(today),
                    style: const TextStyle(fontSize: 14, color: FinnyColors.ink2),
                  ),
                ],
              ),
            ),
            const Spacer(),
            _TopButton(icon: Icons.add, onTap: widget.onManage),
          ]),
        ),
        const SizedBox(height: 16),
        // 卡片堆叠区
        if (subs.isEmpty)
          GestureDetector(
            onTap: widget.onManage,
            child: Container(
              height: 200,
              margin: const EdgeInsets.symmetric(horizontal: 32),
              decoration: BoxDecoration(
                color: FinnyColors.card,
                borderRadius: BorderRadius.circular(24),
                boxShadow: const [
                  BoxShadow(color: Color(0x14000000), blurRadius: 20, offset: Offset(0, 6)),
                ],
              ),
              child: const Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.add_circle_outline, color: FinnyColors.ink3, size: 36),
                  SizedBox(height: 8),
                  Text('添加订阅', style: TextStyle(color: FinnyColors.ink2, fontSize: 15)),
                ]),
              ),
            ),
          )
        else
          GestureDetector(
            onHorizontalDragEnd: (d) {
              if (d.primaryVelocity == null) return;
              setState(() {
                if (d.primaryVelocity! < -100) {
                  _focused = (_focused + 1).clamp(0, subs.length - 1);
                } else if (d.primaryVelocity! > 100) {
                  _focused = (_focused - 1).clamp(0, subs.length - 1);
                }
              });
            },
            child: SizedBox(
              height: 240,
              child: _CardStack(
                subs: subs,
                focused: _focused,
                today: today,
                onTap: (i) => setState(() => _focused = i),
              ),
            ),
          ),
        const SizedBox(height: 12),
        // 时间轴
        if (subs.isNotEmpty)
          _Timeline(subs: subs, focused: _focused, today: today, onTap: (i) => setState(() => _focused = i)),
        const SizedBox(height: 8),
      ],
    );
  }

  String _dateLabel(DateTime d) =>
      '${_weekdayFull[d.weekday - 1]} · ${d.month}月${d.day}日';

  static const _weekdayFull = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
}

class _TopButton extends StatelessWidget {
  const _TopButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: FinnyColors.card,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, size: 20, color: FinnyColors.ink2),
          ),
        ),
      );
}

/// 扇形卡片堆叠——所有卡以底部中心为轴旋转，像手握扑克牌。
class _CardStack extends StatelessWidget {
  const _CardStack({
    required this.subs,
    required this.focused,
    required this.today,
    required this.onTap,
  });

  final List<Subscription> subs;
  final int focused;
  final DateTime today;
  final ValueChanged<int> onTap;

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
              _SubIcon(sub: sub, size: 44),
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

/// 时间轴：显示未来 14 天，有订阅的日期标出来。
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
    // 居中显示以 focused 订阅的 nextDue 为中心的 ±7 天
    final focusedDue = subs[focused.clamp(0, subs.length - 1)].nextDue;
    final center = DateTime(focusedDue.year, focusedDue.month, focusedDue.day);
    final start = center.subtract(const Duration(days: 7));
    final days = List.generate(15, (i) => start.add(Duration(days: i)));

    // 哪些日期有订阅
    final dueMap = <DateTime, List<Subscription>>{};
    for (final s in subs) {
      final d = DateTime(s.nextDue.year, s.nextDue.month, s.nextDue.day);
      dueMap.putIfAbsent(d, () => []).add(s);
    }

    return SizedBox(
      height: 56,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: days.length,
        itemBuilder: (context, i) {
          final day = days[i];
          final isToday = dateOnly(today) == day;
          final isFocused = day == center;
          final daySubs = dueMap[day] ?? [];
          return GestureDetector(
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
          );
        },
      ),
    );
  }
}

/// 订阅图标：emoji 或首字母色块。
class _SubIcon extends StatelessWidget {
  const _SubIcon({required this.sub, this.size = 38});
  final Subscription sub;
  final double size;

  @override
  Widget build(BuildContext context) {
    final icon = sub.icon;
    // 如果是 URL
    if (icon.startsWith('http')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Image.network(icon, width: size, height: size, fit: BoxFit.cover,
            errorBuilder: (_, e, s) => _fallback()),
      );
    }
    if (icon.endsWith('.svg')) {
      return SvgPicture.asset(icon, width: size, height: size);
    }
    return _fallback();
  }

  Widget _fallback() => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Color(sub.color),
          borderRadius: BorderRadius.circular(size * 0.28),
        ),
        child: Text(
          sub.icon.length <= 2 ? sub.icon : sub.name.characters.first,
          style: TextStyle(fontSize: size * 0.4, color: Colors.white),
        ),
      );
}
