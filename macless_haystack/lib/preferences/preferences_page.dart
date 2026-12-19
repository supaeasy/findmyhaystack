import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_settings_screens/flutter_settings_screens.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../findMy/endpoint.dart';
import '../google/google_find_hub.dart';
import '../left_behind/left_behind.dart';
import '../left_behind/left_behind_page.dart';
import '../location/location_model.dart';
import '../map/map.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'user_preferences_model.dart';

const repositoryUrl = 'https://github.com/supaeasy/findmyhaystack';

class PreferencesPage extends StatefulWidget {
  /// App settings, grouped like a system settings screen.
  const PreferencesPage({super.key});

  @override
  State<StatefulWidget> createState() => _PreferencesPageState();
}

enum _Check { idle, running, ok, failed }

class _PreferencesPageState extends State<PreferencesPage> {
  late final _url = TextEditingController(
      text: Settings.getValue<String>(endpointUrl, defaultValue: 'http://localhost:6176'));
  late final _user =
      TextEditingController(text: Settings.getValue<String>(endpointUser, defaultValue: ''));
  late final _pass =
      TextEditingController(text: Settings.getValue<String>(endpointPass, defaultValue: ''));
  bool _showPass = false;

  _Check _check = _Check.idle;
  String? _checkMessage;
  GoogleStatus? _google;

  @override
  void initState() {
    super.initState();
    _test(silent: true);
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  String? _validateUrl(String? url) {
    if (url != null && url.startsWith(RegExp('https?://', caseSensitive: false))) {
      return null;
    }
    return 'Starts with http:// or https://';
  }

  Future<void> _save(String key, String value) => Settings.setValue<String>(key, value);

  Future<void> _test({bool silent = false}) async {
    if (_validateUrl(_url.text) != null) return;
    setState(() {
      _check = _Check.running;
      if (!silent) _checkMessage = null;
    });
    try {
      final status = await GoogleFindHub.status();
      if (!mounted) return;
      setState(() {
        _google = status;
        _check = _Check.ok;
        _checkMessage = status.appleEnabled ? 'Connected' : 'Connected · Apple disabled on endpoint';
      });
    } on EndpointException catch (e) {
      if (!mounted) return;
      setState(() {
        _google = null;
        _check = _Check.failed;
        _checkMessage = e.message;
      });
      if (e is CertificateChanged && !silent && await _confirmCertificate() == true) {
        await Endpoint.trust(e.host, e.certificate);
        if (mounted) await _test();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _google = null;
        _check = _Check.failed;
        _checkMessage = 'Not reachable';
      });
    }
  }

  Future<bool?> _confirmCertificate() => showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('New certificate'),
          content: const Text('Your endpoint shows another certificate than before. Trust it only if you '
              'have just renewed it or set up the endpoint again. Otherwise someone in this network may be '
              'pretending to be your endpoint to get your password.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Trust')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = Settings.getValue<int>(numberOfDaysToFetch,
        defaultValue: defaultDaysToFetch)!;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          GroupedSection(
            header: 'Endpoint',
            footer: 'The endpoint logs in to Apple and Google for you. Apple '
                'reports are decrypted on this phone; Google reports are '
                'decrypted by the endpoint with the keys of your Google account.',
            children: [
              _field(
                controller: _url,
                label: 'URL',
                keyboardType: TextInputType.url,
                validator: _validateUrl,
                onChanged: (v) {
                  if (_validateUrl(v) == null) _save(endpointUrl, v.trim());
                },
              ),
              _field(
                controller: _user,
                label: 'User',
                onChanged: (v) => _save(endpointUser, v),
              ),
              _field(
                controller: _pass,
                label: 'Password',
                obscure: !_showPass,
                onChanged: (v) => _save(endpointPass, v),
                suffix: IconButton(
                  tooltip: _showPass ? 'Hide password' : 'Show password',
                  icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _showPass = !_showPass),
                ),
              ),
              ListTile(
                title: const Text('Test connection'),
                subtitle: _checkMessage == null ? null : Text(_checkMessage!),
                trailing: switch (_check) {
                  _Check.running => const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  _Check.ok => const Icon(Icons.check_circle, color: AppColors.success),
                  _Check.failed => const Icon(Icons.error, color: AppColors.danger),
                  _Check.idle => const Icon(Icons.chevron_right),
                },
                onTap: _check == _Check.running ? null : () => _test(),
              ),
            ],
          ),
          GroupedSection(
            header: 'Google Find Hub',
            footer: _google?.configured == true
                ? 'The endpoint keeps your Google tags announced and stores '
                    'their history, because Google only returns the latest location.'
                : 'Run endpoint/google_setup.py once on a computer with Chrome, '
                    'then copy google_secrets.json into the data folder of the endpoint.',
            children: [
              ListTile(
                leading: const Icon(Icons.travel_explore, color: AppColors.google),
                title: Text(_google == null
                    ? 'Unknown'
                    : _google!.configured
                        ? 'Signed in'
                        : 'Not set up'),
                subtitle: _google?.account != null
                    ? Text(_google!.account!)
                    : _google?.lastError != null
                        ? Text(_google!.lastError!, maxLines: 2, overflow: TextOverflow.ellipsis)
                        : null,
              ),
            ],
          ),
          GroupedSection(
            header: 'Locations',
            footer: 'Apple only keeps locations for 7 days. The app stores what it has '
                'loaded for 30 days, so refresh at least once a week for a complete Apple history. '
                'Google locations are collected by your endpoint.',
            children: [
              SwitchListTile(
                title: const Text('Refresh on startup'),
                value: Settings.getValue<bool>(fetchLocationOnStartupKey, defaultValue: true)!,
                onChanged: (v) async {
                  await Settings.setValue<bool>(fetchLocationOnStartupKey, v);
                  setState(() {});
                },
              ),
              ListTile(
                title: const Text('Fetch history'),
                trailing: DropdownButton<int>(
                  value: days,
                  underline: const SizedBox.shrink(),
                  borderRadius: BorderRadius.circular(Radii.m),
                  items: [
                    const DropdownMenuItem(value: 0, child: Text('Latest only')),
                    for (final d in {1, 2, 3, 7, 14, 30, if (days > 0) days}.toList()..sort())
                      DropdownMenuItem(value: d, child: Text(d == 1 ? '1 day' : '$d days')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    await Settings.setValue<int>(numberOfDaysToFetch, v);
                    setState(() {});
                  },
                ),
              ),
              SwitchListTile(
                title: const Text('Show my location'),
                subtitle: const Text('Used for distances and directions'),
                value: Settings.getValue<bool>(locationAccessWantedKey, defaultValue: false)!,
                onChanged: (v) async {
                  await Provider.of<UserPreferences>(context, listen: false)
                      .setLocationPreference(v);
                  if (!context.mounted) return;
                  final location = Provider.of<LocationModel>(context, listen: false);
                  v ? location.requestLocationUpdates() : location.cancelLocationUpdates();
                  setState(() {});
                },
              ),
            ],
          ),
          if (context.watch<LeftBehind>().supported)
            GroupedSection(
              header: 'Notifications',
              children: [
                ListTile(
                  title: const Text('Left behind'),
                  subtitle: const Text('When you move away from a tag'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => const LeftBehindPage())),
                ),
              ],
            ),
          GroupedSection(
            header: 'Appearance',
            footer: 'The map can be switched on its own with the sun and moon button.',
            children: [
              Padding(
                padding: const EdgeInsets.all(Space.m),
                child: SizedBox(
                  width: double.infinity,
                  child: CupertinoSlidingSegmentedControl<ThemeMode>(
                    groupValue: context.watch<UserPreferences>().themeMode,
                    children: {
                      for (final (mode, label) in const [
                        (ThemeMode.system, 'System'),
                        (ThemeMode.light, 'Light'),
                        (ThemeMode.dark, 'Dark'),
                      ])
                        mode: Padding(
                          padding: const EdgeInsets.symmetric(vertical: Space.s),
                          child: Text(label,
                              style: theme.textTheme.titleSmall?.copyWith(fontSize: 14)),
                        ),
                    },
                    onValueChanged: (mode) => context
                        .read<UserPreferences>()
                        .setThemeMode(mode ?? ThemeMode.system),
                  ),
                ),
              ),
            ],
          ),
          GroupedSection(
            header: 'About',
            footer: 'FindMyHaystack builds on Macless Haystack, OpenHaystack and '
                'GoogleFindMyTools. Licensed under AGPL-3.0.',
            children: [
              ListTile(
                title: const Text('Source code'),
                subtitle: const Text('github.com/supaeasy/findmyhaystack'),
                trailing: const Icon(Icons.open_in_new, size: 20),
                onTap: () => launchUrl(Uri.parse(repositoryUrl),
                    mode: LaunchMode.externalApplication),
              ),
              ListTile(
                title: const Text('Licenses'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'FindMyHaystack',
                ),
              ),
              ListTile(
                title: const Text('Map data'),
                subtitle: const Text('© OpenStreetMap contributors, Open Database License'),
                trailing: const Icon(Icons.open_in_new, size: 20),
                onTap: () => launchUrl(Uri.parse(osmCopyrightUrl),
                    mode: LaunchMode.externalApplication),
              ),
            ],
          ),
          SizedBox(height: Space.xxl + MediaQuery.paddingOf(context).bottom),
          Center(
            child: Text('FindMyHaystack',
                style: theme.textTheme.bodySmall?.copyWith(color: secondaryLabel(context))),
          ),
          const SizedBox(height: Space.xl),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required ValueChanged<String> onChanged,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
    bool obscure = false,
    Widget? suffix,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.s, Space.xs),
      child: Row(
        children: [
          SizedBox(width: 84, child: Text(label)),
          Expanded(
            child: TextFormField(
              controller: controller,
              keyboardType: keyboardType,
              obscureText: obscure,
              autocorrect: false,
              enableSuggestions: false,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              validator: validator,
              onChanged: onChanged,
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                hintText: label,
                suffixIcon: suffix,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
