import 'package:flutter/material.dart';
import 'package:nohut_core/management_sections.dart';

import 'brand.dart';

const _sectionIcons = <IconData>[
    Icons.dashboard_outlined, Icons.table_restaurant_outlined,
    Icons.delivery_dining_outlined, Icons.toggle_on_outlined, Icons.star_outline, Icons.storefront_outlined,
    Icons.menu_book_outlined, Icons.account_balance_wallet_outlined,
    Icons.point_of_sale_outlined, Icons.bar_chart_outlined,
    Icons.account_balance_wallet_outlined, Icons.trending_up_outlined,
    Icons.settings_outlined,
  ];
  // Kasa & Ödemeler lives inside Masalar & Siparişler on Windows
  // ("Ödeme Bekleyen" tab); the shared list keeps it for the Android app.
final windowsManagementSections = [
    for (var i=0;i<managementSections.length;i++)
      if (managementSections[i].$1 != 'payments')
        (managementSections[i].$1,_sectionIcons[i],managementSections[i].$2),
  ];


/// Shared Windows navigation only. Does not construct a database, printer,
/// cloud authority, poller, or transport. Adapters decide which pages can open.
class WindowsManagementSidebar extends StatelessWidget {
  const WindowsManagementSidebar({super.key, required this.page,
    required this.onSelect, required this.canOpen, this.condensed = false});
  final String page;
  final ValueChanged<String> onSelect;
  final bool Function(String) canOpen;
  final bool condensed;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xff123e30),
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: const BoxDecoration(
                  color: NohutBrand.cream,
                  shape: BoxShape.circle,
                ),
                child: Image.asset(
                  'assets/brand/nohut-logo.webp',
                  width: 46,
                  height: 46,
                  semanticLabel: 'Nohut Falafel',
                ),
              ),
              if (!condensed) ...[
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Nohut Falafel',
                        style: TextStyle(
                          fontFamily: NohutBrand.headingFont,
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'İŞLETME PANELİ',
                        style: TextStyle(
                          color: Color(0xffb4cebc),
                          fontSize: 9,
                          letterSpacing: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            children: [
              for (final item in windowsManagementSections)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Tooltip(
                    message: item.$3,
                    child: ListTile(
                      key: ValueKey('navigation-${item.$1}'),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: condensed ? 15 : 12,
                      ),
                      dense: true,
                      leading: Icon(
                        item.$2,
                        color: page == item.$1
                            ? Colors.white
                            : const Color(0xffbfd4c4),
                      ),
                      title: condensed
                          ? null
                          : Text(
                              item.$3,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: page == item.$1
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                fontSize: 12,
                              ),
                            ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                      tileColor: page == item.$1
                          ? const Color(0xff397757)
                          : Colors.transparent,
                      enabled: canOpen(item.$1),
                      onTap: canOpen(item.$1) ? () => onSelect(item.$1) : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (!condensed)
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 24),
            child: Text(
              'Nohut Falafel · Afiyet olsun',
              style: TextStyle(
                color: Color(0xffa4c4af),
                fontSize: 10,
                height: 1.5,
              ),
            ),
          ),
      ],
    ),
  );

}
