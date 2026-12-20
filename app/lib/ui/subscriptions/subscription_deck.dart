import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/theme.dart';

/// 桌面首页每页两张竖卡，紧凑布局的订阅管理页附带时间轴。
class SubscriptionDeck extends StatefulWidget {
  const SubscriptionDeck({super.key, required this.state}) : onOpen = null;
  const SubscriptionDeck.home({super.key, required this.state, required this.onOpen});

  final AppState state;
  final ValueChanged<Subscription>? onOpen;

  @override
  State<SubscriptionDeck> createState() => _SubscriptionDeckState();
}

class _SubscriptionDeckState extends State<SubscriptionDeck> {
  int _focused = 0;
  final _pages = PageController(keepPage: false);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final subs = state.subscriptions.where((s) => s.isActive).toList();
    if (subs.isEmpty) return const SizedBox.shrink();
    if (widget.onOpen != null) return _homeDeck(subs);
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

  Widget _homeDeck(List<Subscription> subs) {
    final count = (subs.length + 1) ~/ 2;
    final page = _focused.clamp(0, count - 1);
    final today = state.clock();
    final scroll = ScrollConfiguration.of(context);

    void turn(int step) {
      _pages.animateToPage(
        (page + step) % count,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 16),
      child: Column(children: [
        SizedBox(
          height: 40,
          child: Row(children: [
            const Expanded(
              child: Text('我的订阅', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            if (count > 1) ...[
              IconButton(tooltip: '上一页', onPressed: () => turn(-1), icon: const Icon(Icons.chevron_left)),
              Text('${page + 1} / $count', style: numStyle.copyWith(fontSize: 13, color: FinnyColors.ink2)),
              IconButton(tooltip: '下一页', onPressed: () => turn(1), icon: const Icon(Icons.chevron_right)),
            ],
          ]),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, box) {
          const gap = 14.0;
          final width = (box.maxWidth - gap) / 2;
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          return SizedBox(
            height: math.max(width * 1.15, 234 * scale),
            child: PageView.builder(
              controller: _pages,
              scrollBehavior: scroll.copyWith(dragDevices: {...scroll.dragDevices, PointerDeviceKind.mouse}),
              onPageChanged: (i) => setState(() => _focused = i),
              itemCount: count,
              itemBuilder: (context, i) => Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: gap,
                children: [
                  for (final sub in subs.skip(i * 2).take(2))
                    SizedBox(
                      width: width,
                      child: _HomeCard(
                        sub: sub,
                        today: today,
                        category: sub.categoryId == null ? '其他' : state.categoryById(sub.categoryId!).name,
                        onTap: () => widget.onOpen!(sub),
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
      ]),
    );
  }
}

class _HomeCard extends StatelessWidget {
  const _HomeCard({required this.sub, required this.today, required this.category, required this.onTap});

  final Subscription sub;
  final DateTime today;
  final String category;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final date = sub.nextDue;
    final days = sub.daysUntilDue(today);
    final due = days < 0 ? '逾期 ${-days} 天' : days == 0 ? '今天到期' : days == 1 ? '明天到期' : '$days 天后';
    final accent = Color(sub.color);
    final status = days < 0 ? FinnyColors.red : days <= 3 ? FinnyColors.orangeText : FinnyColors.ink2;
    final currency = sub.currency == 'CNY' ? '¥' : '${sub.currency} ';
    const muted = TextStyle(fontSize: 12, color: FinnyColors.ink2);

    return Material(
      key: ValueKey('home-sub-${sub.id}'),
      color: FinnyColors.card,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Color.alphaBlend(accent.withValues(alpha: .06), FinnyColors.line)),
      ),
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: const Alignment(-.35, -1),
            end: const Alignment(0, .14),
            colors: [Color.lerp(Colors.white, accent, .17)!, Colors.white],
          ),
        ),
        child: InkWell(
          onTap: onTap,
          hoverColor: accent.withValues(alpha: .04),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SubscriptionIcon(sub: sub, size: 46),
                const SizedBox(width: 6),
                Expanded(
                  child: Align(
                    alignment: Alignment.topRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: days <= 3 ? status.withValues(alpha: .10) : Colors.white70,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(due, style: muted.copyWith(color: status, fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 14),
              Text(sub.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('$category · ${sub.autoRecord ? '自动记账' : '手动确认'}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
              const Spacer(),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: '$currency${formatYuan(sub.amountCents)}',
                      style: numStyle.copyWith(fontSize: 26, fontWeight: FontWeight.w700)),
                  TextSpan(text: '  ${sub.cycleLabel}', style: muted),
                ])),
              ),
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Row(children: [
                const Icon(Icons.calendar_today_outlined, size: 14, color: FinnyColors.ink2),
                const SizedBox(width: 6),
                Flexible(child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('下次扣款  ${date.year}/${date.month}/${date.day}', style: muted),
                )),
              ]),
            ]),
          ),
        ),
      ),
    );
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
