import 'package:flutter/material.dart';
import 'package:macless_haystack/dashboard/dashboard.dart';
import 'package:provider/provider.dart';
import 'package:macless_haystack/accessory/accessory_registry.dart';
import 'package:macless_haystack/left_behind/left_behind.dart';
import 'package:macless_haystack/location/location_model.dart';
import 'package:macless_haystack/preferences/user_preferences_model.dart';
import 'package:macless_haystack/splashscreen.dart';
import 'package:macless_haystack/theme/app_theme.dart';
import 'package:flutter_settings_screens/flutter_settings_screens.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  Settings.init();
  initializeDateFormatting();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (ctx) => AccessoryRegistry()),
        ChangeNotifierProvider(create: (ctx) => UserPreferences()),
        ChangeNotifierProvider(create: (ctx) => LocationModel()),
        ChangeNotifierProvider(
            lazy: false, create: (ctx) => LeftBehind(ctx.read<AccessoryRegistry>())),
      ],
      child: Consumer<UserPreferences>(
        builder: (context, preferences, home) => MaterialApp(
          title: 'FindMyHaystack',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: preferences.themeMode,
          home: home,
        ),
        child: const AppLayout(),
      ),
    );
  }
}

class AppLayout extends StatefulWidget {
  const AppLayout({super.key});

  @override
  State<AppLayout> createState() => _AppLayoutState();
}

class _AppLayoutState extends State<AppLayout> {
  @override
  initState() {
    super.initState();

    var accessoryRegistry =
        Provider.of<AccessoryRegistry>(context, listen: false);
    accessoryRegistry.loadAccessories();
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    // Precache logo for faster load times (e.g. on the splash screen)
    precacheImage(const AssetImage('assets/OpenHaystackIcon.png'), context);
    super.didChangeDependencies();
  }

  @override
  Widget build(BuildContext context) {
    bool isInitialized = context.watch<UserPreferences>().initialized;
    bool isLoading = context.watch<AccessoryRegistry>().loading;
    if (!isInitialized || isLoading) {
      return const Splashscreen();
    }

    if (context.watch<AccessoryRegistry>().loadError != null) {
      return const StorageErrorPage();
    }

    return const Dashboard();
  }
}

/// Shown instead of an empty list: whatever is stored now would replace the tags.
class StorageErrorPage extends StatelessWidget {
  const StorageErrorPage({super.key});

  Future<void> _startOver(BuildContext context) async {
    final registry = context.read<AccessoryRegistry>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete all tags?'),
        content: const Text('This deletes the keys of all tags from this phone. You need an exported file '
            'or FindMyHaystack Studio to add them again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed == true) await registry.startOver();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Space.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Your tags could not be read', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: Space.m),
              const Text('The encrypted storage of this phone did not answer. Nothing was deleted. Try again, '
                  'or restart the phone. If you moved the app from another phone, start over and import your tags.'),
              const SizedBox(height: Space.xl),
              FilledButton(
                  onPressed: context.read<AccessoryRegistry>().loadAccessories,
                  child: const Text('Try again')),
              TextButton(onPressed: () => _startOver(context), child: const Text('Start over')),
            ],
          ),
        ),
      ),
    );
  }
}
