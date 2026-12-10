import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'cloud.dart';
import 'google_auth.dart';
import 'domain.dart';
import 'kit.dart';
import 'kit2.dart';
import 'lock.dart';
import 'pages.dart';
import 'pages2.dart';
import 'platform.dart';
import 'reports_ui.dart';
import 'settings.dart';
import 'shop.dart';
import 'sheets.dart';
import 'store.dart';

class PrefsPersist implements Persist {
  PrefsPersist(this.prefs);
  final SharedPreferences prefs;
  @override
  Future<String?> read() async => prefs.getString('pesa_state');
  @override
  Future<void> write(String s) async {
    await prefs.setString('pesa_state', s);
  }
}

class ThemeController extends ChangeNotifier {
  ThemeController(this.prefs) {
    final m = prefs.getString('pesa_theme');
    mode = m == 'light' ? ThemeMode.light : (m == 'dark' ? ThemeMode.dark : ThemeMode.system);
  }
  final SharedPreferences prefs;
  ThemeMode mode = ThemeMode.system;
  Future<void> set(ThemeMode m) async {
    mode = m;
    notifyListeners();
    await prefs.setString('pesa_theme', m == ThemeMode.light ? 'light' : (m == ThemeMode.dark ? 'dark' : 'system'));
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  await Plat.init();
  final store = Store(PrefsPersist(prefs));
  await store.load();
  final ls = LockState(prefs);
  final tc = ThemeController(prefs);
  // Re-schedule the phone reminders whenever the data changes (and once at start).
  Timer? nt;
  void sched() {
    nt?.cancel();
    nt = Timer(const Duration(seconds: 2), () => Plat.schedule(store.notifSchedule(DateTime.now())));
  }
  store.addListener(sched);
  sched();
  Cloud.keepFile(store);
  unawaited(GoogleAuth.instance.init(prefs)); // restores the previous Google login silently
  runApp(PesaApp(store: store, theme: tc, ls: ls, prefs: prefs));
}

class PesaApp extends StatelessWidget {
  const PesaApp({super.key, required this.store, required this.theme, required this.ls, required this.prefs});
  final Store store;
  final ThemeController theme;
  final LockState ls;
  final SharedPreferences prefs;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: theme,
        builder: (context, _) => MaterialApp(
          title: 'Pesa',
          debugShowCheckedModeBanner: false,
          themeMode: theme.mode,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          home: Intro(
            child: LockGate(
              ls: ls,
              onForgot: () async {
                await ls.removePin();
                await store.eraseAll();
              },
              child: Shell(store: store, tc: theme, ls: ls, prefs: prefs),
            ),
          ),
        ),
      );
}

// ---------- animated app-name intro ----------
class Intro extends StatefulWidget {
  const Intro({super.key, required this.child});
  final Widget child;
  @override
  State<Intro> createState() => _IntroState();
}

class _IntroState extends State<Intro> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2300));
  bool done = false;

  @override
  void initState() {
    super.initState();
    c.forward().whenComplete(() {
      if (mounted) setState(() => done = true);
    });
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (done) return widget.child;
    final t = Tk.of(context);
    const letters = ['P', 'e', 's', 'a'];
    return Stack(children: [
      widget.child,
      Positioned.fill(
        child: GestureDetector(
          onTap: () => c.animateTo(1.0, duration: const Duration(milliseconds: 300)),
          child: AnimatedBuilder(
            animation: c,
            builder: (context, _) {
              final fade = 1.0 - Curves.easeIn.transform(((c.value - 0.82) / 0.18).clamp(0.0, 1.0));
              final bar = Curves.easeInOut.transform(((c.value - 0.4) / 0.3).clamp(0.0, 1.0));
              return Opacity(
                opacity: fade,
                child: Container(
                  color: t.bg,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      for (var i = 0; i < letters.length; i++)
                        Builder(builder: (context) {
                          final p = Curves.easeOutCubic.transform(((c.value - (0.06 + 0.055 * i)) / 0.26).clamp(0.0, 1.0));
                          return Opacity(
                            opacity: p,
                            child: Transform.translate(
                              offset: Offset(0, 16 * (1 - p)),
                              child: Text(letters[i], style: TextStyle(fontSize: 56, fontWeight: FontWeight.w700, color: i == 0 ? brand : t.ink, decoration: TextDecoration.none)),
                            ),
                          );
                        }),
                    ]),
                    const SizedBox(height: 12),
                    Container(width: 64 * bar, height: 3, decoration: BoxDecoration(color: brand, borderRadius: BorderRadius.circular(2))),
                  ]),
                ),
              );
            },
          ),
        ),
      ),
    ]);
  }
}

// ---------- main shell with the floating pill navigation ----------
class Shell extends StatefulWidget {
  const Shell({super.key, required this.store, required this.tc, required this.ls, required this.prefs});
  final Store store;
  final ThemeController tc;
  final LockState ls;
  final SharedPreferences prefs;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int i = 0;

  @override
  void initState() {
    super.initState();
    // Ask once for permission to show reminders.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (widget.prefs.getBool('asked_notif') != true) {
        await widget.prefs.setBool('asked_notif', true);
        await Plat.notifPermission();
      }
      if (mounted) await offerRestoreOnStart(context, widget.store, widget.prefs);
    });
  }

  void _more() {
    final s = widget.store;
    final t = Tk.of(context);
    final items = <(String, String, IconData, Widget Function())>[
      ('Shopping', 'Lists and prices', Icons.shopping_bag_outlined, () => ShoppingPage(s: s)),
      ('Planned', 'Recurring payments', Icons.calendar_month_outlined, () => PlansPage(s: s)),
      ('Goals', 'Savings targets', Icons.flag_outlined, () => GoalsPage(s: s)),
      ('Debts', 'Lent and borrowed', Icons.swap_horiz, () => DebtsPage(s: s)),
      ('Reminders', 'Due and overdue', Icons.notifications_none, () => RemindersPage(s: s)),
      ('Records', 'Every transaction', Icons.receipt_long_outlined, () => RecordsPage(s: s)),
      ('Accounts', 'Cash, bank, mobile money', Icons.account_balance_wallet_outlined, () => AccountsPage(s: s)),
      ('Settings', 'Theme, lock, backup', Icons.settings_outlined, () => AnimatedBuilder(animation: widget.tc, builder: (context, _) => SettingsPage(s: s, mode: widget.tc.mode, onMode: widget.tc.set, ls: widget.ls, prefs: widget.prefs))),
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.card,
      shape: sheetShape,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('More', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: t.ink)),
            const SizedBox(height: 14),
            LayoutBuilder(builder: (context, c) {
              final w = (c.maxWidth - 10) / 2;
              return Wrap(spacing: 10, runSpacing: 10, children: [
                for (final it in items)
                  SizedBox(
                    width: w,
                    child: PCard(
                      margin: EdgeInsets.zero,
                      padding: const EdgeInsets.all(12),
                      onTap: () {
                        Navigator.pop(ctx);
                        openSub(context, it.$1, it.$4());
                      },
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Container(width: 34, height: 34, decoration: BoxDecoration(color: t.hov, borderRadius: BorderRadius.circular(8)), child: Icon(it.$3, size: 18, color: t.mut)),
                        const SizedBox(height: 8),
                        Text(it.$1, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.ink)),
                        Text(it.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: t.mut)),
                      ]),
                    ),
                  ),
              ]);
            }),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final s = widget.store;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: Stack(children: [
        Column(children: [
          SafeArea(
            bottom: false,
            child: Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(color: t.card, border: Border(bottom: BorderSide(color: t.line))),
              child: Row(children: [
                Text('Pesa', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: t.ink)),
                const Spacer(),
                IconButton(
                  tooltip: 'Switch light or dark mode',
                  onPressed: () => widget.tc.set(dark ? ThemeMode.light : ThemeMode.dark),
                  icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, color: t.ink),
                ),
                StoreBuilder(
                  store: s,
                  builder: (context) {
                    final n = s.reminders(DateTime.now()).length;
                    return Stack(clipBehavior: Clip.none, children: [
                      IconButton(tooltip: 'Reminders', onPressed: () => openSub(context, 'Reminders', RemindersPage(s: s)), icon: Icon(Icons.notifications_none, color: t.ink)),
                      if (n > 0)
                        Positioned(
                          right: 4,
                          top: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(color: t.exp, borderRadius: BorderRadius.circular(99)),
                            child: Text('$n', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                        ),
                    ]);
                  },
                ),
              ]),
            ),
          ),
          Expanded(child: IndexedStack(index: i, children: [HomePage(s: s), BudgetPage(s: s), ReportsPage(s: s)])),
        ]),
        Positioned(left: 0, right: 0, bottom: 0, child: PillNav(index: i, onTap: (v) => setState(() => i = v), onMore: _more, onAdd: () => showTxSheet(context, s))),
      ]),
    );
  }
}

class PillNav extends StatelessWidget {
  const PillNav({super.key, required this.index, required this.onTap, required this.onMore, required this.onAdd});
  final int index;
  final ValueChanged<int> onTap;
  final VoidCallback onMore, onAdd;

  Widget _item(BuildContext context, IconData icon, String label, bool on, VoidCallback f) {
    final t = Tk.of(context);
    return Expanded(
      child: InkWell(
        onTap: f,
        borderRadius: BorderRadius.circular(24),
        child: SizedBox(
          height: 64,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 22, color: on ? t.acc : t.mut),
            const SizedBox(height: 3),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: on ? FontWeight.w600 : FontWeight.w500, color: on ? t.acc : t.mut)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: SizedBox(
          height: 78,
          child: Stack(clipBehavior: Clip.none, alignment: Alignment.bottomCenter, children: [
            Container(
              height: 64,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: t.card,
                borderRadius: BorderRadius.circular(32),
                border: Border.all(color: t.line),
                boxShadow: const [BoxShadow(color: Color(0x1F101828), blurRadius: 24, offset: Offset(0, 6))],
              ),
              child: Row(children: [
                _item(context, Icons.home_outlined, 'Home', index == 0, () => onTap(0)),
                _item(context, Icons.pie_chart_outline, 'Budget', index == 1, () => onTap(1)),
                const SizedBox(width: 72),
                _item(context, Icons.bar_chart, 'Reports', index == 2, () => onTap(2)),
                _item(context, Icons.more_horiz, 'More', false, onMore),
              ]),
            ),
            Positioned(
              top: 0,
              child: GestureDetector(
                onTap: onAdd,
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: t.card, width: 4),
                    gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF7B4DF0), Color(0xFF5A35D8)]),
                    boxShadow: const [BoxShadow(color: Color(0x66673DE6), blurRadius: 16, offset: Offset(0, 6))],
                  ),
                  child: const Icon(Icons.add, color: Colors.white, size: 28),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
