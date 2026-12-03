import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
// Keep compatibility with Flutter releases that ship Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker, ImageSource;
import 'package:uuid/uuid.dart';

import 'badge.dart';
import 'booth_theme.dart';
import 'capture.dart' if (dart.library.js_interop) 'capture_web.dart';
import 'capture_result.dart';
import 'csv_export.dart' if (dart.library.js_interop) 'csv_export_web.dart';
import 'sheet_settings.dart';
import 'store.dart';
import 'sync.dart';

void main() => runApp(const BoothScanApp());

class BoothScanApp extends StatelessWidget {
  const BoothScanApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Booth Scan',
    debugShowCheckedModeBanner: false,
    theme: BoothTheme.build(),
    home: const BoothHome(),
  );
}

class BoothHome extends StatefulWidget {
  const BoothHome({super.key, this.openStore = BadgeStore.open});

  final Future<BadgeStore> Function() openStore;

  @override
  State<BoothHome> createState() => _BoothHomeState();
}

enum _SavedBadgeAction { edit, delete }

enum _ExportDestination { csv, sheets }

class _BoothHomeState extends State<BoothHome> with WidgetsBindingObserver {
  BadgeStore? _store;
  BadgeSync? _sync;
  List<BadgeRecord> _badges = [];
  final _search = TextEditingController();
  bool _oldestFirst = false;
  Timer? _timer;
  bool _syncing = false;
  bool _managingBadge = false;
  bool _managingSheets = false;
  bool _foreground = true;
  bool _storageFailed = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final store = await widget.openStore();
      final badges = await store.list();
      if (!mounted) return;
      setState(() {
        _store = store;
        _badges = badges;
        _sync = BadgeSync(store);
      });
      _timer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (_foreground) unawaited(_syncNow(quiet: true));
      });
      unawaited(_syncNow(quiet: true));
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        unawaited(_recoverPhoto());
      }
    } catch (_) {
      if (mounted) setState(() => _storageFailed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) unawaited(_syncNow(quiet: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _reload() async {
    final records = await _store!.list();
    if (mounted) setState(() => _badges = records);
  }

  Future<void> _syncNow({bool quiet = false}) async {
    final sync = _sync;
    if (!mounted ||
        _syncing ||
        _managingBadge ||
        _managingSheets ||
        sync == null) {
      return;
    }
    if (quiet && !sync.configured) {
      return;
    }
    setState(() => _syncing = true);
    try {
      if (quiet && await sync.store.pendingCount() == 0) return;
      final result = await sync.sync();
      if (!quiet && mounted) setState(() => _message = result);
    } catch (_) {
      if (!quiet && mounted) {
        setState(
          () => _message =
              'Sync interrupted. Unsynced scans remain on this phone.',
        );
      }
    } finally {
      try {
        await _reload();
      } finally {
        if (mounted) setState(() => _syncing = false);
      }
    }
  }

  Future<void> _showSyncStatus() async {
    if (_syncing) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Wait for sync to finish.')));
      return;
    }
    _managingSheets = true;
    try {
      final pending = await _store!.pendingCount();
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SheetSettingsPage(
            configured: _sync?.configured == true,
            pending: pending,
            sync: _sync,
          ),
        ),
      );
    } finally {
      _managingSheets = false;
    }
    if (mounted) await _reload();
  }

  Future<void> _recoverPhoto() async {
    try {
      final recovered = await ImagePicker().retrieveLostData();
      if (!mounted) return;
      final photo = recovered.files?.firstOrNull;
      if (photo != null) {
        await _capture(gallery: true, recoveredPhoto: photo);
      } else if (recovered.exception != null) {
        setState(
          () => _message =
              'The last photo selection was interrupted. Choose the badge photo again.',
        );
      }
    } catch (error) {
      reportCaptureFailure('photo recovery', error);
    }
  }

  Future<BadgeRecord?> _openReview(
    BuildContext origin,
    BadgeRead? result, {
    BadgeRecord? existing,
  }) async {
    final store = _store;
    if (store == null) return null;
    final record = await Navigator.of(origin).push<BadgeRecord>(
      MaterialPageRoute(
        builder: (_) => ReviewPage(
          rawText: existing?.rawText ?? result?.text ?? '',
          initialFields: existing?.fields ?? result?.fields,
          existing: existing,
          suggestions: result?.suggestions ?? const {},
          store: store,
        ),
      ),
    );
    if (mounted && record != null) await _refreshAfterCapture();
    return record;
  }

  Future<void> _capture({
    bool manual = false,
    bool gallery = false,
    XFile? recoveredPhoto,
  }) async {
    if (_store == null) return;
    if (manual) {
      await _openReview(context, null);
    } else {
      var photo = recoveredPhoto;
      if (kIsWeb && gallery && photo == null) {
        try {
          photo = await ImagePicker().pickImage(
            source: ImageSource.gallery,
            requestFullMetadata: false,
          );
          if (photo == null) return;
        } catch (error) {
          reportCaptureFailure('photo picker', error);
          if (mounted) {
            setState(
              () => _message =
                  'Could not open that photo. Choose an image stored on this phone.',
            );
          }
          return;
        }
      }
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CapturePage(
            review: _openReview,
            galleryOnly: gallery,
            recoveredPhoto: photo,
          ),
        ),
      );
    }
  }

  Future<void> _refreshAfterCapture() async {
    await _reload();
    unawaited(_syncNow(quiet: true));
  }

  Future<void> _export(BuildContext buttonContext) async {
    final box = buttonContext.findRenderObject() as RenderBox?;
    try {
      await exportBadgeCsv(
        badgesCsv(_badges),
        box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Could not open the share menu. Try again.');
      }
    }
  }

  Future<void> _showExport(BuildContext buttonContext) async {
    final selected = await showModalBottomSheet<_ExportDestination>(
      context: context,
      showDragHandle: true,
      builder: (menu) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('CSV'),
              subtitle: const Text('Export saved scans offline'),
              enabled: _badges.isNotEmpty,
              onTap: _badges.isEmpty
                  ? null
                  : () => Navigator.pop(menu, _ExportDestination.csv),
            ),
            ListTile(
              leading: const Icon(Icons.table_chart_outlined),
              title: const Text('Google Sheets'),
              subtitle: const Text('Add, create, or sync a sheet'),
              onTap: () => Navigator.pop(menu, _ExportDestination.sheets),
            ),
          ],
        ),
      ),
    );
    if (!mounted || !buttonContext.mounted) return;
    if (selected == _ExportDestination.csv) await _export(buttonContext);
    if (selected == _ExportDestination.sheets) await _showSyncStatus();
  }

  Future<void> _showBadge(BadgeRecord badge) async {
    final action = await showModalBottomSheet<_SavedBadgeAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .72,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(
                  badge.fields['name'] ?? 'Saved badge',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text(
                  badge.synced
                      ? 'Synced to Google Sheets'
                      : 'Saved on this phone',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () =>
                          Navigator.pop(context, _SavedBadgeAction.edit),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          Navigator.pop(context, _SavedBadgeAction.delete),
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.error,
                      ),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete'),
                    ),
                  ],
                ),
                for (final field in badgeFields.entries)
                  if (badge.fields.containsKey(field.key))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(field.value),
                      subtitle: SelectableText(badge.fields[field.key]!),
                    ),
                if (badge.rawText.isNotEmpty)
                  ExpansionTile(
                    title: const Text('Original badge text'),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: SelectableText(badge.rawText),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (_syncing) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Wait for sync or sign-in to finish, then try again.'),
        ),
      );
      return;
    }
    _managingBadge = true;
    try {
      if (action == _SavedBadgeAction.edit) {
        await _openReview(context, null, existing: badge);
      } else {
        await _deleteBadge(badge);
      }
    } finally {
      _managingBadge = false;
      if (mounted) unawaited(_syncNow(quiet: true));
    }
  }

  Future<void> _deleteBadge(BadgeRecord badge) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete saved badge?'),
        content: Text(
          badge.editsSync
              ? 'This removes the badge from this phone and clears its original Google Sheets row when sync runs.'
              : badge.synced
              ? 'This removes the badge from this phone. Any copy already uploaded to Google Sheets stays there.'
              : 'This removes the badge from this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await _store!.delete(badge.id);
      await _reload();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not refresh saved badges. Reopen the app to check.',
            ),
          ),
        );
      }
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Badge deleted.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final type = Theme.of(context).textTheme;
    final cloudConfigured = _sync?.configured == true;
    final pending = _badges.where((badge) => !badge.synced).length;
    final query = _search.text.trim().toLowerCase();
    final source = _oldestFirst ? _badges.reversed : _badges;
    final visible = source
        .where(
          (badge) =>
              query.isEmpty ||
              badge.fields.values.any(
                (value) => value.toLowerCase().contains(query),
              ),
        )
        .toList();
    final count =
        '${_badges.length} ${_badges.length == 1 ? 'badge' : 'badges'}';
    return Scaffold(
      appBar: AppBar(
        title: const Text('Booth Scan'),
        actions: [
          IconButton(
            onPressed: _store == null ? null : () => _capture(manual: true),
            icon: const Icon(Icons.person_add_alt_1_outlined),
            tooltip: 'Enter details manually',
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              itemCount: visible.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                if (index > 0) {
                  final badge = visible[index - 1];
                  final name = badge.fields['name'];
                  final company = badge.fields['company'];
                  return Card(
                    margin: EdgeInsets.zero,
                    elevation: 0,
                    color: colors.surfaceContainer,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 3,
                      ),
                      leading: CircleAvatar(
                        backgroundColor: colors.primaryContainer,
                        foregroundColor: colors.onPrimaryContainer,
                        child: const Icon(Icons.badge_outlined),
                      ),
                      trailing: Icon(
                        badge.synced
                            ? Icons.cloud_done_outlined
                            : Icons.chevron_right,
                        semanticLabel: badge.synced ? 'Synced' : null,
                      ),
                      title: Text(
                        name ?? company ?? 'Saved badge',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: company != null && name != null
                          ? Text(
                              company,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : null,
                      onTap: () => _showBadge(badge),
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(20, 22, 20, 24),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            BoothTheme.violet.withValues(alpha: .56),
                            BoothTheme.surface,
                            BoothTheme.roseGradientEnd.withValues(alpha: .17),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: BoothTheme.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.asset(
                                  'assets/branding/booth-scan-mark.png',
                                  width: 48,
                                  height: 48,
                                  excludeFromSemantics: true,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Booth Scan',
                                  style: type.headlineLarge?.copyWith(
                                    fontVariations: BoothTheme.medium,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            cloudConfigured
                                ? '$count · $pending waiting to sync'
                                : '$count on this phone',
                            style: type.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _search,
                            onChanged: (_) => setState(() {}),
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              hintText: 'Search saved badges',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: _search.text.isEmpty
                                  ? null
                                  : IconButton(
                                      onPressed: () => setState(_search.clear),
                                      tooltip: 'Clear search',
                                      icon: const Icon(Icons.close),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.outlined(
                          onPressed: _badges.length < 2
                              ? null
                              : () => setState(
                                  () => _oldestFirst = !_oldestFirst,
                                ),
                          tooltip: _oldestFirst
                              ? 'Sort newest first'
                              : 'Sort oldest first',
                          icon: Icon(
                            _oldestFirst
                                ? Icons.arrow_upward
                                : Icons.arrow_downward,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                        ),
                      ],
                    ),
                    if (_message != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(_message!),
                        ),
                      ),
                    if (_storageFailed)
                      const Padding(
                        padding: EdgeInsets.only(top: 20),
                        child: Text(
                          'Phone storage could not open. Reopen Booth Scan to retry.',
                        ),
                      )
                    else if (_store == null)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    else if (visible.isEmpty)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 42),
                          child: Column(
                            children: [
                              Icon(
                                _badges.isEmpty
                                    ? Icons.badge_outlined
                                    : Icons.search_off,
                                size: 38,
                                color: BoothTheme.softRose,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _badges.isEmpty
                                    ? 'No badges scanned yet'
                                    : 'No matching badges',
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                  ],
                );
              },
            ),
          ),
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          color: BoothTheme.surface,
          border: Border(top: BorderSide(color: BoothTheme.line)),
        ),
        child: SafeArea(
          top: false,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: _BarAction(
                        icon: Icons.photo_library_outlined,
                        label: 'Gallery',
                        onPressed: _store == null
                            ? null
                            : () => _capture(gallery: true),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _store == null ? null : () => _capture(),
                        icon: const Icon(Icons.document_scanner_outlined),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Scan', maxLines: 1, softWrap: false),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Builder(
                        builder: (buttonContext) => _BarAction(
                          icon: Icons.ios_share,
                          label: 'Export',
                          onPressed: () => _showExport(buttonContext),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarAction extends StatelessWidget {
  const _BarAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    const labelSize = 14.0;
    const lineHeight = 1.2;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 24),
          const SizedBox(height: 4),
          SizedBox(
            height:
                MediaQuery.textScalerOf(context).scale(labelSize) * lineHeight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(fontSize: labelSize, height: lineHeight),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ReviewPage extends StatefulWidget {
  const ReviewPage({
    super.key,
    required this.rawText,
    required this.store,
    this.initialFields,
    this.existing,
    this.suggestions = const {},
  });

  final String rawText;
  final BadgeStore store;
  final Map<String, String>? initialFields;
  final BadgeRecord? existing;
  final Map<String, List<String>> suggestions;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  late final Map<String, TextEditingController> _fields;
  late final Map<String, List<String>> _suggestions;
  late final String _capturedAt;
  late final String _id;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _capturedAt =
        widget.existing?.capturedAt ?? DateTime.now().toUtc().toIso8601String();
    _id = widget.existing?.id ?? const Uuid().v4();
    final initial = widget.existing?.fields ?? widget.initialFields;
    final scored = initial == null ? scoreBadge(widget.rawText) : null;
    final parsed = initial ?? scored!.fields;
    _suggestions = {...(scored?.suggestions ?? widget.suggestions)};
    _fields = {
      for (final field in badgeFields.keys)
        field: TextEditingController(text: parsed[field]),
    };
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final values = {
      for (final field in _fields.entries)
        if (field.value.text.trim().isNotEmpty)
          field.key: field.value.text.trim(),
    };
    if (values.isEmpty) {
      setState(() => _error = 'Enter at least one badge detail.');
      return;
    }
    if (values.entries.any(
      (field) => field.value.length > (field.key == 'additional' ? 4000 : 320),
    )) {
      setState(
        () => _error =
            'Use up to 320 characters per field and 4,000 for other details.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final badge = BadgeRecord(
      id: _id,
      capturedAt: _capturedAt,
      fields: values,
      rawText: widget.rawText,
      synced: widget.existing?.synced ?? false,
    );
    try {
      if (widget.existing == null) {
        await widget.store.add(badge);
      } else {
        await widget.store.updateFields(badge.id, values);
      }
      if (!mounted) return;
      unawaited(HapticFeedback.lightImpact());
      Navigator.pop(context, badge);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save. Try again.';
        });
      }
    }
  }

  Future<void> _pickText(String key) async {
    final suggestions = _suggestions[key] ?? const [];
    final choices = {
      ...suggestions,
      ...widget.rawText.split(RegExp(r'[\r\n]+')).map((line) => line.trim()),
    }.where((line) => line.isNotEmpty).toList();
    if (choices.isEmpty) return;
    FocusScope.of(context).unfocus();
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: choices.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Choose text for ${badgeFields[key]!.toLowerCase()}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            );
          }
          final text = choices[index - 1];
          return ListTile(
            title: Text(text),
            onTap: () => Navigator.pop(sheet, text),
          );
        },
      ),
    );
    if (!mounted || chosen == null) return;
    setState(() {
      _fields[key]!.text = chosen;
      _suggestions.remove(key);
      final other = _fields['additional']!;
      if (key != 'additional') {
        other.text = other.text
            .split('\n')
            .where((line) => line != chosen)
            .join('\n');
      }
    });
  }

  Widget _field(String key) {
    final needsCheck = _suggestions.containsKey(key);
    final canChoose =
        needsCheck ||
        ((key == 'name' || key == 'company') && widget.rawText.isNotEmpty);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: _fields[key],
        readOnly: _saving,
        onChanged: needsCheck
            ? (_) => setState(() => _suggestions.remove(key))
            : null,
        decoration: InputDecoration(
          labelText: badgeFields[key],
          helperText: needsCheck ? 'Check this' : null,
          suffixIcon: canChoose
              ? IconButton(
                  onPressed: _saving ? null : () => _pickText(key),
                  tooltip:
                      'Choose captured text for ${badgeFields[key]!.toLowerCase()}',
                  icon: const Icon(Icons.text_snippet_outlined),
                )
              : null,
        ),
        keyboardType: switch (key) {
          'phone' => TextInputType.phone,
          'email' => TextInputType.emailAddress,
          'website' => TextInputType.url,
          _ => TextInputType.text,
        },
        minLines: key == 'additional' ? 2 : 1,
        maxLines: key == 'additional' ? 5 : 1,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<BadgeRecord>(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Review badge' : 'Edit badge'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    children: [
                      if (widget.rawText.isNotEmpty ||
                          widget.existing?.synced == true)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Text(
                            widget.existing?.synced == true
                                ? 'Changes are saved on this phone. The copy in Google Sheets stays as it is.'
                                : 'Check the details before saving.',
                          ),
                        ),
                      _field('name'),
                      _field('company'),
                      ExpansionTile(
                        initiallyExpanded: _fields.entries
                            .skip(2)
                            .any(
                              (item) =>
                                  item.value.text.isNotEmpty ||
                                  _suggestions.containsKey(item.key),
                            ),
                        title: const Text('More badge details'),
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(top: 6),
                        children: [
                          for (final key in badgeFields.keys.skip(2))
                            _field(key),
                        ],
                      ),
                      if (widget.rawText.isNotEmpty)
                        ExpansionTile(
                          title: const Text('Original badge text'),
                          tilePadding: EdgeInsets.zero,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: SelectableText(widget.rawText),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: const Icon(Icons.check),
                        label: Text(
                          _saving
                              ? 'Saving…'
                              : widget.existing == null
                              ? 'Save on phone'
                              : 'Save changes',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
