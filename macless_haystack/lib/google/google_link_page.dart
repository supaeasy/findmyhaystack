import 'package:flutter/material.dart';

import '../findMy/endpoint.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'google_find_hub.dart';

/// What the user picked on the [GoogleLinkPage].
class GoogleLinkResult {
  final String id;
  final String name;

  /// Set when a new DIY tag was registered: its advertisement key (hex).
  final String? newEid;

  GoogleLinkResult(this.id, this.name, {this.newEid});
}

/// Lists the trackers of the Google account known to the endpoint and lets
/// the user pick one, or register a new DIY tag.
class GoogleLinkPage extends StatefulWidget {
  final String suggestedName;

  const GoogleLinkPage({super.key, this.suggestedName = ''});

  @override
  State<GoogleLinkPage> createState() => _GoogleLinkPageState();
}

class _GoogleLinkPageState extends State<GoogleLinkPage> {
  late Future<List<GoogleDevice>> _devices = GoogleFindHub.devices();
  bool _registering = false;

  Future<void> _register() async {
    final controller = TextEditingController(text: widget.suggestedName);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Register new DIY tag'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                'Creates a tracker in your Google account. You get an advertisement key to flash onto the tag.'),
            const SizedBox(height: Space.m),
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'Name, e.g. Keys'),
              onSubmitted: (value) => Navigator.pop(context, value),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Register')),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    setState(() => _registering = true);
    try {
      final registration = await GoogleFindHub.register(name.trim());
      if (!mounted) return;
      if (registration.id == null) {
        throw EndpointException(
            'The tag was registered, but Google did not list it yet. Try "Link existing tracker" in a minute.');
      }
      Navigator.pop(context,
          GoogleLinkResult(registration.id!, registration.name, newEid: registration.eid));
    } catch (e) {
      if (!mounted) return;
      setState(() => _registering = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Registration failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Google Find Hub')),
      body: FutureBuilder<List<GoogleDevice>>(
        future: _devices,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator.adaptive());
          }
          if (snapshot.hasError) {
            final error = snapshot.error;
            final notConfigured = error is EndpointException && error.notConfigured;
            return ListView(children: [
              GroupedSection(
                header: notConfigured ? 'Not set up yet' : 'Endpoint error',
                footer: notConfigured
                    ? 'Run "python endpoint/google_setup.py" on a computer with Google Chrome, '
                        'copy data/google_secrets.json into the data folder of your endpoint and restart it.'
                    : null,
                children: [
                  ListTile(
                    leading: Icon(
                        notConfigured ? Icons.key_off_outlined : Icons.cloud_off_outlined,
                        color: AppColors.warning),
                    title: Text(error.toString()),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.all(Space.l),
                child: OutlinedButton(
                  onPressed: () => setState(() => _devices = GoogleFindHub.devices()),
                  child: const Text('Try again'),
                ),
              ),
            ]);
          }
          final devices =
              snapshot.data!.where((d) => d.kind != 'android').toList()
                ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          return ListView(
            children: [
              GroupedSection(
                footer:
                    'A DIY tag (nRF51, nRF52, ESP32) can send to Apple Find My and Google Find Hub at the same time.',
                children: [
                  ListTile(
                    leading: const Icon(Icons.add_circle_outline, color: AppColors.google),
                    title: const Text('Register new DIY tag'),
                    trailing: _registering
                        ? const SizedBox(
                            width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.chevron_right),
                    onTap: _registering ? null : _register,
                  ),
                ],
              ),
              GroupedSection(
                header: 'Trackers in your Google account',
                footer: devices.isEmpty
                    ? 'No trackers found. Phones are not listed.'
                    : 'Google only returns the latest locations. The endpoint keeps the history.',
                children: [
                  for (final device in devices)
                    Pressable(
                      onTap: () =>
                          Navigator.pop(context, GoogleLinkResult(device.id, device.name)),
                      child: ListTile(
                        leading: Icon(
                          device.kind == 'custom' ? Icons.memory : Icons.sell_outlined,
                          color: AppColors.google,
                        ),
                        title: Text(device.name.isEmpty ? 'Unnamed tracker' : device.name),
                        subtitle: Text(device.kind == 'custom' ? 'DIY tag' : 'Tracker',
                            style: theme.textTheme.bodySmall),
                        trailing: const Icon(Icons.chevron_right),
                      ),
                    ),
                  if (devices.isEmpty)
                    const ListTile(title: Text('—')),
                ],
              ),
              const SizedBox(height: Space.xxl),
            ],
          );
        },
      ),
    );
  }
}
