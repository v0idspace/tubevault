import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'app/providers.dart';
import 'app/theme.dart';
import 'features/archiver/downed_screen.dart';
import 'features/archiver/playlists_screen.dart';
import 'features/auth/auth_screen.dart';
import 'features/uploader/cloud_library_screen.dart';
import 'features/uploader/uploader_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(cleanupOrphanedTempFiles());
  runApp(const ProviderScope(child: TubeVaultApp()));
}

class TubeVaultApp extends StatelessWidget {
  const TubeVaultApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TubeVault',
      debugShowCheckedModeBanner: false,
      theme: TubeVaultTheme.light(),
      darkTheme: TubeVaultTheme.dark(),
      themeMode: ThemeMode.system,
      home: const _HomeShell(),
    );
  }
}

class _HomeShell extends StatefulWidget {
  const _HomeShell();

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  int _index = 0;

  void _openAccounts() => setState(() => _index = 4);

  @override
  Widget build(BuildContext context) {
    final pages = [
      PlaylistsScreen(onOpenAccounts: _openAccounts),
      const DownedScreen(),
      UploaderScreen(onOpenAccounts: _openAccounts),
      CloudLibraryScreen(onOpenAccounts: _openAccounts),
      const AuthScreen(),
    ];

    const destinations = [
      (icon: Icons.library_music_outlined, selected: Icons.library_music_rounded, label: 'Playlists'),
      (icon: Icons.warning_amber_outlined, selected: Icons.warning_amber_rounded, label: 'Downed'),
      (icon: Icons.cloud_upload_outlined, selected: Icons.cloud_upload_rounded, label: 'Upload'),
      (icon: Icons.cloud_done_outlined, selected: Icons.cloud_done_rounded, label: 'Library'),
      (icon: Icons.manage_accounts_outlined, selected: Icons.manage_accounts_rounded, label: 'Accounts'),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: _index,
                  onDestinationSelected: (i) => setState(() => _index = i),
                  labelType: NavigationRailLabelType.all,
                  leading: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Icon(Icons.graphic_eq_rounded, color: TubeVaultTheme.seed, size: 30),
                  ),
                  destinations: destinations
                      .map((d) => NavigationRailDestination(
                            icon: Icon(d.icon),
                            selectedIcon: Icon(d.selected),
                            label: Text(d.label),
                          ))
                      .toList(),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: IndexedStack(index: _index, children: pages)),
              ],
            ),
          );
        }

        return Scaffold(
          body: IndexedStack(index: _index, children: pages),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            destinations: destinations
                .map((d) => NavigationDestination(
                      icon: Icon(d.icon),
                      selectedIcon: Icon(d.selected),
                      label: d.label,
                    ))
                .toList(),
          ),
        );
      },
    );
  }
}
