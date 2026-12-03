// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'booth_sign_in.dart';
import 'sheet_destinations.dart';
import 'sync.dart';

class SheetSettingsPage extends StatefulWidget {
  const SheetSettingsPage({
    super.key,
    required this.configured,
    required this.pending,
    this.sync,
    this.store = const SheetDestinationStore(),
  });

  final bool configured;
  final int pending;
  final BadgeSync? sync;
  final SheetDestinationStore store;

  @override
  State<SheetSettingsPage> createState() => _SheetSettingsPageState();
}

class _SheetSettingsPageState extends State<SheetSettingsPage> {
  SheetDestinations? _destinations;
  bool _busy = false;
  bool _loadFailed = false;
  GoogleConnectionStatus? _google;
  String? _onlineMessage;
  bool _checking = false;
  bool _syncing = false;
  SheetDestination? _assignedSheet;
  late int _pending = widget.pending;

  bool get _public => widget.sync?.publicUploads == true;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.configured && !_public) _checkConnection(showStatus: false);
  }

  Future<void> _checkConnection({
    bool showStatus = true,
    bool organizer = false,
  }) async {
    final sync = widget.sync;
    if (_checking || _busy || sync == null) return;
    setState(() {
      _checking = true;
      _onlineMessage = null;
    });
    try {
      final assignedSheet = await sync.assignedSheet();
      if (!mounted) return;
      setState(() => _assignedSheet = assignedSheet);
      if (assignedSheet != null && !organizer && _google?.admin != true) {
        if (showStatus) {
          await sync.checkPhoneAccess();
          if (mounted) {
            setState(
              () => _onlineMessage =
                  'This phone can sync to the shared booth sheet.',
            );
          }
        }
        return;
      }
      final status = await sync.googleStatus();
      if (mounted) {
        setState(() {
          _google = status;
          if (showStatus) {
            _onlineMessage = switch (status) {
              (admin: true, ready: false, connected: _) =>
                'Google setup is incomplete. Ask the booth owner to finish setup.',
              (admin: true, ready: true, connected: false) =>
                'Signed in. Tap Connect Google to enable creating sheets.',
              (admin: _, ready: _, connected: true) =>
                'Your booth account and Google are connected.',
              _ => 'Your booth account is connected. Select a sheet to sync.',
            };
          }
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _google = null;
          _onlineMessage = _googleMessage(error);
        });
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  String _googleMessage(Object error) => error is GoogleSheetIssue
      ? error.message
      : 'Google Sheets is unavailable. Check the connection and try again.';

  Future<void> _signIn() async {
    final sync = widget.sync;
    if (_busy || _checking || sync == null) return;
    final signedIn = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => BoothSignInPage(sync: sync)),
    );
    if (mounted && signedIn == true) await _checkConnection(organizer: true);
  }

  Future<void> _setUpPhone() async {
    final sync = widget.sync;
    if (_busy || sync == null) return;
    final form = GlobalKey<FormState>();
    var name = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Set up this phone for staff'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This phone will sync to the shared booth sheet. You’ll be signed out as organizer when setup is complete.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                decoration: const InputDecoration(
                  labelText: 'Phone name',
                  hintText: 'Booth phone 1',
                ),
                maxLength: 60,
                onSaved: (value) => name = value!.trim(),
                validator: (value) => (value ?? '').trim().isEmpty
                    ? 'Enter a name so you can identify this phone later'
                    : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.pop(dialog, true);
            },
            child: const Text('Set up phone'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _busy = true;
      _onlineMessage = null;
    });
    try {
      final sheet = await sync.setUpPhone(name);
      if (mounted) {
        setState(() {
          _assignedSheet = sheet;
          _google = null;
          _onlineMessage =
              'Phone ready. Staff can scan offline and sync when connected.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _onlineMessage = _googleMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _managePhones() async {
    final sync = widget.sync;
    if (_busy || sync == null) return;
    setState(() => _busy = true);
    try {
      final phones = await sync.boothPhones();
      if (!mounted) return;
      final chosen = await showDialog<BoothPhone>(
        context: context,
        builder: (dialog) => SimpleDialog(
          title: const Text('Authorized phones'),
          children: [
            if (phones.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                child: Text('No staff phones are set up yet.'),
              ),
            for (final phone in phones)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, phone),
                child: Text(phone.name),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      if (!mounted || chosen == null) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Remove sync access?'),
          content: Text(
            '${chosen.name} will keep its saved badges. It will need organizer setup to upload again.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Remove access'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await sync.revokePhone(chosen.id);
      if (mounted) {
        setState(
          () => _onlineMessage = 'Sync access removed for ${chosen.name}.',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _onlineMessage = _googleMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncScans() async {
    final sync = widget.sync;
    if (_busy || _checking || sync == null) return;
    setState(() {
      _busy = true;
      _syncing = true;
      _onlineMessage = null;
    });
    try {
      final result = await sync.sync();
      if (mounted) setState(() => _onlineMessage = result);
    } catch (error) {
      if (mounted) {
        setState(
          () => _onlineMessage = error is GoogleSheetIssue
              ? error.message
              : 'Sync interrupted. Check your internet connection. Unsynced scans are still saved on this phone.',
        );
      }
    } finally {
      try {
        final count = await sync.store.pendingCount();
        if (mounted) setState(() => _pending = count);
      } catch (_) {
        // Keep the previous count if local storage is temporarily unavailable.
      } finally {
        if (mounted) {
          setState(() {
            _busy = false;
            _syncing = false;
          });
        }
      }
    }
  }

  Future<void> _connectGoogle() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final url = await widget.sync!.connectGoogle();
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw const GoogleSheetIssue(
          'Could not open Google approval in the browser.',
        );
      }
      if (mounted) {
        setState(() {
          _onlineMessage =
              'Approve access in your browser, then tap Check connection here.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _onlineMessage = _googleMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createSheet(SheetDestinations current) async {
    final form = GlobalKey<FormState>();
    var title = '';
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Create Google Sheet'),
        content: Form(
          key: form,
          child: TextFormField(
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Sheet name'),
            onSaved: (value) => title = value!.trim(),
            validator: (value) {
              final name = value?.trim() ?? '';
              if (name.isEmpty || name.length > 80) {
                return 'Enter a name of up to 80 characters.';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.pop(dialog, title);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (!mounted || name == null || _busy) return;
    setState(() {
      _busy = true;
      _onlineMessage = null;
    });
    try {
      final requestId = await widget.store.creationId(name);
      final sheet = await widget.sync!.createGoogleSheet(name, requestId);
      final next = SheetDestinations(
        sheets: [...current.sheets.where((item) => item.id != sheet.id), sheet],
        selectedId: sheet.id,
      );
      await widget.store.save(next);
      if (mounted) {
        setState(() {
          _destinations = next;
          _onlineMessage =
              'Sheet created and selected. Copy its link for the booth phones.';
        });
      }
      await widget.store.finishCreation();
    } catch (error) {
      if (mounted) setState(() => _onlineMessage = _googleMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copySheet(SheetDestination sheet) async {
    await Clipboard.setData(ClipboardData(text: sheet.url.toString()));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sheet link copied.')));
    }
  }

  Future<void> _inviteStaff() async {
    final form = GlobalKey<FormState>();
    var email = '';
    final submitted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Invite staff by email'),
        content: Form(
          key: form,
          child: TextFormField(
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Email address'),
            keyboardType: TextInputType.emailAddress,
            onSaved: (value) => email = value!.trim(),
            validator: (value) =>
                RegExp(
                  r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                ).hasMatch(value?.trim() ?? '')
                ? null
                : 'Enter a valid email.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.pop(dialog, true);
            },
            child: const Text('Send invitation'),
          ),
        ],
      ),
    );
    if (!mounted || submitted != true || _busy) return;
    setState(() {
      _busy = true;
      _onlineMessage = null;
    });
    try {
      final message = await widget.sync!.inviteBoothMember(email);
      if (mounted) setState(() => _onlineMessage = message);
    } catch (error) {
      if (mounted) setState(() => _onlineMessage = _googleMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    try {
      final saved = await widget.store.load(
        defaultSheet: _public ? widget.sync?.defaultPublicSheet : null,
      );
      if (mounted) setState(() => _destinations = saved);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _save(SheetDestinations updated) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.store.save(updated);
      if (mounted) setState(() => _destinations = updated);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save sheet settings. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addSheet(SheetDestinations current) async {
    var sheet = await showDialog<SheetDestination>(
      context: context,
      builder: (_) => _AddSheetDialog(existing: current.sheets),
    );
    if (!mounted || sheet == null) return;
    if (_public) {
      setState(() {
        _busy = true;
        _onlineMessage = null;
      });
      try {
        sheet = await widget.sync!.approveSheetLink(sheet);
      } catch (error) {
        if (mounted) setState(() => _onlineMessage = _googleMessage(error));
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    if (!mounted) return;
    await _save(
      SheetDestinations(
        sheets: [...current.sheets, sheet],
        selectedId: current.selected?.id ?? sheet.id,
      ),
    );
  }

  Future<void> _removeSheet(
    SheetDestinations current,
    SheetDestination sheet,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remove sheet?'),
        content: Text(
          'Remove ${sheet.name} from this phone’s sync list. Its rows stay in Google Sheets.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _save(
      SheetDestinations(
        sheets: current.sheets.where((entry) => entry.id != sheet.id).toList(),
        selectedId: current.selectedId == sheet.id ? null : current.selectedId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final destinations = _destinations;
    final selected = destinations?.selected;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Google Sheets sync')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    widget.configured
                        ? '$_pending waiting to sync'
                        : 'Setup required',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (!widget.configured) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Save sheet links here. Scans stay on this phone until Google Sheets is connected. CSV export works offline.',
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (_loadFailed)
                    const Text(
                      'Could not load saved sheets. Reopen Sync to try again.',
                    )
                  else if (destinations == null)
                    const Center(child: CircularProgressIndicator())
                  else ...[
                    if (_assignedSheet case final sheet?) ...[
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.check_circle_outline),
                          title: Text(sheet.name),
                          subtitle: const Text(
                            'Assigned by your booth organizer',
                          ),
                          trailing: IconButton(
                            onPressed: () => _copySheet(sheet),
                            tooltip: 'Copy link for ${sheet.name}',
                            icon: const Icon(Icons.link),
                          ),
                        ),
                      ),
                    ] else ...[
                      if (destinations.sheets.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Text('No sheets added'),
                        ),
                      for (final sheet in destinations.sheets)
                        Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            selected: selected?.id == sheet.id,
                            leading: Icon(
                              selected?.id == sheet.id
                                  ? Icons.check_circle_outline
                                  : Icons.circle_outlined,
                            ),
                            title: Text(sheet.name),
                            subtitle: Text(
                              selected?.id == sheet.id
                                  ? 'Selected · ${sheet.shortId}'
                                  : sheet.shortId,
                            ),
                            onTap: _busy
                                ? null
                                : () => _save(
                                    SheetDestinations(
                                      sheets: destinations.sheets,
                                      selectedId: sheet.id,
                                    ),
                                  ),
                            trailing: Wrap(
                              children: [
                                IconButton(
                                  onPressed: () => _copySheet(sheet),
                                  tooltip: 'Copy link for ${sheet.name}',
                                  icon: const Icon(Icons.link),
                                ),
                                IconButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _removeSheet(destinations, sheet),
                                  tooltip: 'Remove ${sheet.name}',
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                              ],
                            ),
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _addSheet(destinations),
                        icon: const Icon(Icons.add),
                        label: const Text('Add Google Sheet'),
                      ),
                      if (!_public)
                        OutlinedButton.icon(
                          onPressed: _google?.connected == true && !_busy
                              ? () => _createSheet(destinations)
                              : null,
                          icon: const Icon(Icons.post_add_outlined),
                          label: const Text('Create Google Sheet'),
                        ),
                    ],
                    if (widget.configured) ...[
                      const SizedBox(height: 16),
                      if (_google?.admin == true && _google?.ready == true)
                        TextButton(
                          onPressed: _busy ? null : _connectGoogle,
                          child: const Text('Connect Google'),
                        ),
                      if (_google?.admin == true && _google?.ready != true)
                        const Text(
                          'The booth owner must finish Google Cloud setup.',
                        ),
                      if (_google?.admin == true) ...[
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _setUpPhone,
                          icon: const Icon(Icons.phone_android_outlined),
                          label: const Text('Set up this phone for staff'),
                        ),
                        TextButton(
                          onPressed: _busy ? null : _managePhones,
                          child: const Text('Manage authorized phones'),
                        ),
                        TextButton(
                          onPressed: _busy ? null : _inviteStaff,
                          child: const Text('Invite staff by email'),
                        ),
                      ],
                      if (!_public)
                        TextButton(
                          onPressed: _checking || _busy
                              ? null
                              : () => _checkConnection(),
                          child: Text(
                            _checking
                                ? 'Checking connection…'
                                : 'Check connection',
                          ),
                        ),
                      FilledButton(
                        onPressed: _checking || _busy ? null : _syncScans,
                        child: Text(_syncing ? 'Syncing…' : 'Sync now'),
                      ),
                      if (!_public && _google == null)
                        TextButton(
                          onPressed: _checking || _busy ? null : _signIn,
                          child: const Text('Organizer sign-in'),
                        ),
                      if (_onlineMessage case final message?)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(message),
                          ),
                        ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AddSheetDialog extends StatefulWidget {
  const _AddSheetDialog({required this.existing});

  final List<SheetDestination> existing;

  @override
  State<_AddSheetDialog> createState() => _AddSheetDialogState();
}

class _AddSheetDialogState extends State<_AddSheetDialog> {
  final _form = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _name = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final id = SheetDestination.idFromUrl(_url.text)!;
    final name = _name.text.trim();
    Navigator.pop(
      context,
      SheetDestination(
        id,
        name.isEmpty ? 'Sheet ${id.substring(id.length - 6)}' : name,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Add Google Sheet'),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _url,
            decoration: const InputDecoration(labelText: 'Google Sheets link'),
            keyboardType: TextInputType.url,
            validator: (value) {
              final id = SheetDestination.idFromUrl(value ?? '');
              if (id == null) return 'Paste a Google Sheets link.';
              if (widget.existing.any((sheet) => sheet.id == id)) {
                return 'This sheet is already added.';
              }
              return null;
            },
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name (optional)'),
            validator: (value) => (value?.trim().length ?? 0) > 80
                ? 'Use up to 80 characters.'
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(onPressed: _submit, child: const Text('Add sheet')),
    ],
  );
}
