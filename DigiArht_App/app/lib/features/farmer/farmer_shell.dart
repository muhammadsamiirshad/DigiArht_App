import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../profile/profile_tab.dart';
import 'create_listing_screen.dart';
import 'farmer_home.dart';
import 'my_listings_tab.dart';

/// Farmer workspace (FR-02): Home, My listings, Create, Profile (screens 29, 38, 30, 39).
class FarmerShell extends ConsumerStatefulWidget {
  const FarmerShell({super.key});
  @override
  ConsumerState<FarmerShell> createState() => _FarmerShellState();
}

class _FarmerShellState extends ConsumerState<FarmerShell> {
  int _tab = 0; // 0 home, 1 listings, 2 profile
  final _opened = <int>{0}; // a tab is built the first time it is opened, then kept (faster start)

  Future<void> _create() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CreateListingScreen()));
    ref.invalidate(myListingsProvider);
  }

  void go(int tab) => setState(() {
        _tab = tab;
        _opened.add(tab);
      });

  @override
  Widget build(BuildContext context) {
    final selected = _tab == 2 ? 3 : _tab;
    return Scaffold(
      body: IndexedStack(index: _tab, children: [
        FarmerHomeTab(onCreate: _create, onSeeListings: () => go(1)),
        _opened.contains(1) ? MyListingsTab(onCreate: _create) : const SizedBox.shrink(),
        _opened.contains(2) ? const ProfileTab() : const SizedBox.shrink(),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: (i) {
          if (i == 2) {
            _create();
          } else {
            go(i == 3 ? 2 : i);
          }
        },
        destinations: [
          NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home),
              label: context.tr('nav_home')),
          NavigationDestination(icon: const Icon(Icons.inventory_2_outlined), selectedIcon: const Icon(Icons.inventory_2),
              label: context.tr('nav_my_listings')),
          NavigationDestination(icon: const Icon(Icons.add_circle, size: 34), label: context.tr('nav_create')),
          NavigationDestination(icon: const Icon(Icons.person_outline), selectedIcon: const Icon(Icons.person),
              label: context.tr('nav_profile')),
        ],
      ),
    );
  }
}
