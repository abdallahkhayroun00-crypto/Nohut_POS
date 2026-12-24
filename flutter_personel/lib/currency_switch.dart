/// ₺ / € / MAD on the home card and on the salary slip: one choice for both.
library;

import 'currency.dart';
import 'pos_api.dart' show money;
import 'style.dart';
import 'tr.dart';
import 'week_look.dart' show ltrText, weekDeep, weekGold;
import 'work_page.dart' show WorkFormat;

class CurrencySwitch extends StatelessWidget {
  const CurrencySwitch({super.key, this.keyPrefix = 'home-currency-', this.onDark = true, this.enabled = true, this.second = false});
  final String keyPrefix;
  final bool onDark, enabled;
  /// The slip: lira always, and the chosen one next to it.
  final bool second;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: appCurrency, builder: (context, _) => Container(padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: onDark ? Colors.black.withValues(alpha: .22) : context.nohut.card, borderRadius: BorderRadius.circular(11),
        border: onDark ? null : Border.all(color: context.nohut.outline)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [for (final c in CurrencyChoice.codes) Material(
      color: c == appCurrency.picked ? weekGold : Colors.transparent, borderRadius: BorderRadius.circular(8), clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey('$keyPrefix$c'), onTap: enabled ? () => appCurrency.pick(c) : null, child: Semantics(selected: c == appCurrency.picked, button: true,
        child: Container(constraints: const BoxConstraints(minWidth: 38, minHeight: 34), alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Text(switch (c) { 'TRY' => '₺', 'EUR' => second ? '₺ + €' : '€', _ => second ? '₺ + $c' : c }, style: TextStyle(fontFamily: 'Barlow', fontSize: 14, fontWeight: FontWeight.w800,
              color: c == appCurrency.picked ? weekDeep : onDark ? Colors.white : context.nohut.ink))))))])));
}

/// "1 € = 50,00 ₺ · Çar 23 Ara · yaklaşık", or why the sums are still in lira.
String rateLine() => switch (appCurrency.rates[appCurrency.shown]) {
  final r? => '${ltrText(rateText(r))}${r.date.isEmpty ? '' : ' · ${WorkFormat.day(r.date)}'} · yaklaşık',
  _ => appCurrency.failed ? 'Kur alınamadı.' : 'Kur alınıyor…',
};

/// "1 € = 50,00 ₺"
String rateText(Rate r, [String? code]) => '1 ${(code ?? appCurrency.shown) == 'EUR' ? '€' : code ?? appCurrency.shown} = ${money((r.lira * 100).round())}';
