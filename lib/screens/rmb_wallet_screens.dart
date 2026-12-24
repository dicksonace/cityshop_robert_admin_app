import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../store/admin_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'extra_screens.dart';

/// RMB Wallet (rmb-wallet.net) admin. Users, wallets, deposits and transfers live on RMB Wallet;
/// CityUnlock proxies them at /admin/rmb-wallet/* (signed server-to-server). Every approve / reject
/// runs RMB Wallet's own web admin code, so it behaves exactly like its web admin.

const _rmbRed = Color(0xFFDC2626);
const _base = '/admin/rmb-wallet';

Color _statusColor(String status) {
  switch (status) {
    case 'completed':
    case 'approved':
    case 'verified':
    case 'active':
      return AppColors.emerald;
    case 'processing':
      return AppColors.blue;
    case 'failed':
    case 'rejected':
    case 'blocked':
      return AppColors.danger;
    default:
      return AppColors.accent;
  }
}

String _when(dynamic value) {
  final raw = str(value);
  if (raw.isEmpty) return '—';
  final d = DateTime.tryParse(raw.replaceFirst(' ', 'T'));
  if (d == null) return raw;
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${months[d.month - 1]} ${d.year}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// "GH₵ 40.00", "¥ 10.00" or "$ 5.00" depending on the currency.
String _amount(dynamic value, String currency) {
  final n = asDouble(value);
  switch (currency.toUpperCase()) {
    case 'RMB':
      return '¥ ${n.toStringAsFixed(2)}';
    case 'USDT':
      return '\$ ${n.toStringAsFixed(2)}';
    default:
      return money.format(n);
  }
}

String _userStatus(Map<String, dynamic> u) {
  if (asInt(u['is_blocked']) == 1) return 'blocked';
  switch (asInt(u['is_verified'])) {
    case 1:
      return 'verified';
    case 2:
      return 'rejected';
    default:
      return 'pending';
  }
}

String _label(String key) {
  final t = key.replaceAll('_', ' ').trim();
  return t.isEmpty ? key : '${t[0].toUpperCase()}${t.substring(1)}';
}

bool _isUpload(String v) => v.startsWith('uploads/');

/// Run an RMB Wallet action, show its message, and report success.
Future<bool> _run(BuildContext context, String path, [Map<String, dynamic>? body]) async {
  try {
    final res = await context.read<AdminStore>().postJson(path, data: body ?? {});
    if (context.mounted) showSnack(context, str(res['message'], 'Done.'));
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

/// One input of an action sheet: a text box, or a choice when [options] is set.
class _Field {
  const _Field(this.key, this.label, {this.required = false, this.hint, this.number = false, this.options});

  final String key;
  final String label;
  final bool required;
  final String? hint;
  final bool number;
  final Map<String, String>? options;
}

class _FormResult {
  const _FormResult(this.fields, this.filePath);

  final Map<String, String> fields;
  final String? filePath;
}

/// Bottom sheet with the action's inputs and, when [fileLabel] is set, an "Attach screenshot" button.
Future<_FormResult?> _actionForm(
  BuildContext context, {
  required String title,
  String? body,
  List<_Field> fields = const [],
  String? fileLabel,
  bool fileRequired = false,
  required String button,
  bool danger = false,
}) {
  return showModalBottomSheet<_FormResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    builder: (_) => _ActionForm(
        title: title, body: body, fields: fields, fileLabel: fileLabel, fileRequired: fileRequired, button: button, danger: danger),
  );
}

class _ActionForm extends StatefulWidget {
  const _ActionForm({
    required this.title,
    this.body,
    required this.fields,
    this.fileLabel,
    required this.fileRequired,
    required this.button,
    required this.danger,
  });

  final String title;
  final String? body;
  final List<_Field> fields;
  final String? fileLabel;
  final bool fileRequired;
  final String button;
  final bool danger;

  @override
  State<_ActionForm> createState() => _ActionFormState();
}

class _ActionFormState extends State<_ActionForm> {
  late final Map<String, TextEditingController> _text = {
    for (final f in widget.fields)
      if (f.options == null) f.key: TextEditingController(),
  };
  late final Map<String, String> _choice = {
    for (final f in widget.fields)
      if (f.options != null) f.key: f.options!.keys.first,
  };
  String? _filePath;
  String? _fileName;
  String? _error;

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take a photo'), onTap: () => Navigator.pop(ctx, ImageSource.camera)),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose a screenshot'), onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
        ]),
      ),
    );
    if (source == null || !mounted) return;
    final f = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 2000);
    if (f == null || !mounted) return;
    setState(() {
      _filePath = f.path;
      _fileName = f.name;
      _error = null;
    });
  }

  void _submit() {
    final out = <String, String>{};
    for (final f in widget.fields) {
      var v = f.options != null ? _choice[f.key]! : _text[f.key]!.text.trim();
      if (f.number) v = v.replaceAll(',', '');
      if (f.required && v.isEmpty) {
        setState(() => _error = 'Enter ${f.label.toLowerCase()}.');
        return;
      }
      if (f.number && v.isNotEmpty && double.tryParse(v) == null) {
        setState(() => _error = '${f.label} must be a number.');
        return;
      }
      if (v.isNotEmpty) out[f.key] = v;
    }
    if (widget.fileRequired && _filePath == null) {
      setState(() => _error = 'Attach the screenshot.');
      return;
    }
    Navigator.pop(context, _FormResult(out, _filePath));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            if (widget.body != null) ...[
              const SizedBox(height: 6),
              Text(widget.body!, style: const TextStyle(color: AppColors.textSecondary, height: 1.4)),
            ],
            for (final f in widget.fields) ...[
              const SizedBox(height: 12),
              if (f.options != null)
                DropdownButtonFormField<String>(
                  initialValue: _choice[f.key],
                  decoration: InputDecoration(labelText: f.label),
                  items: f.options!.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
                  onChanged: (v) => setState(() => _choice[f.key] = v ?? _choice[f.key]!),
                )
              else
                TextField(
                  controller: _text[f.key],
                  keyboardType: f.number ? const TextInputType.numberWithOptions(decimal: true, signed: true) : TextInputType.text,
                  maxLines: f.number ? 1 : null,
                  decoration: InputDecoration(labelText: f.label, hintText: f.hint),
                ),
            ],
            if (widget.fileLabel != null) ...[
              const SizedBox(height: 14),
              if (_filePath == null)
                OutlinedButton.icon(onPressed: _pick, icon: const Icon(Icons.attach_file), label: Text(widget.fileLabel!))
              else
                Row(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(File(_filePath!), width: 56, height: 56, fit: BoxFit.cover),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(_fileName ?? 'Screenshot', maxLines: 2, overflow: TextOverflow.ellipsis)),
                  IconButton(tooltip: 'Remove', icon: const Icon(Icons.close), onPressed: () => setState(() => _filePath = null)),
                ]),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              style: widget.danger ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
              onPressed: _submit,
              child: Text(widget.button),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================ Files (ID cards, proofs, QR codes, receipts)

/// Pictures are fetched once per app session (they never change for a path).
final Map<String, Future<Map<String, dynamic>>> _fileCache = {};

Future<Map<String, dynamic>> _loadFile(BuildContext context, String path) {
  return _fileCache.putIfAbsent(path, () {
    final f = context.read<AdminStore>().getJson('$_base/file', query: {'path': path});
    f.catchError((Object _) {
      _fileCache.remove(path);
      return <String, dynamic>{};
    });
    return f;
  });
}

Future<void> _saveImage(BuildContext context, Uint8List bytes, String name) async {
  try {
    if (!await Gal.hasAccess(toAlbum: true) && !await Gal.requestAccess(toAlbum: true)) {
      if (context.mounted) showSnack(context, 'Allow photo access to save the picture.', error: true);
      return;
    }
    await Gal.putImageBytes(bytes, name: name.replaceAll(RegExp(r'[^\w\-]+'), '_'), album: 'RMB Wallet');
    if (context.mounted) showSnack(context, 'Saved to Photos (album "RMB Wallet").');
  } catch (e) {
    if (context.mounted) showSnack(context, 'Could not save: $e', error: true);
  }
}

/// Full-screen view of an uploaded picture, with Save to Photos.
Future<void> _showFile(BuildContext context, String title, String path) async {
  showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<Map<String, dynamic>>(
        future: _loadFile(ctx, path),
        builder: (ctx, snap) {
          Widget body;
          Uint8List? bytes;
          if (snap.connectionState != ConnectionState.done) {
            body = const SizedBox(height: 260, child: Center(child: CircularProgressIndicator()));
          } else if (snap.hasError) {
            final msg = snap.error is ApiException ? (snap.error as ApiException).message : 'Could not load the file.';
            body = SizedBox(height: 160, child: Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(msg, textAlign: TextAlign.center))));
          } else if (str(snap.data?['mime']) == 'application/pdf') {
            body = const SizedBox(height: 160, child: Center(child: Text('This file is a PDF. Open it in the RMB Wallet web admin.')));
          } else {
            bytes = base64Decode(str(snap.data?['data']));
            body = InteractiveViewer(
              maxScale: 6,
              child: Image.memory(bytes, fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(24), child: Text('This file is not a valid image.'))),
            );
          }
          final saveBytes = bytes;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: const Text('Pinch to zoom'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (saveBytes != null)
                    IconButton(tooltip: 'Save to Photos', icon: const Icon(Icons.download), onPressed: () => _saveImage(ctx, saveBytes, '${title}_$path')),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(ctx).pop()),
                ]),
              ),
              Flexible(child: body),
            ],
          );
        },
      ),
    ),
  );
}

/// A picture shown right on the page (like the web admin), tap to zoom, with Save.
class _InlineImage extends StatelessWidget {
  const _InlineImage(this.title, this.path, {this.height = 240, this.big = false});

  final String title;
  final String path;
  final double height;
  final bool big;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 12),
      child: FutureBuilder<Map<String, dynamic>>(
        future: _loadFile(context, path),
        builder: (ctx, snap) {
          Widget body;
          Uint8List? bytes;
          if (snap.connectionState != ConnectionState.done) {
            body = SizedBox(height: height, child: const Center(child: CircularProgressIndicator()));
          } else if (snap.hasError) {
            body = SizedBox(height: 80, child: Center(child: Text(snap.error is ApiException ? (snap.error as ApiException).message : 'Could not load the picture.')));
          } else if (str(snap.data?['mime']) == 'application/pdf') {
            body = const SizedBox(height: 80, child: Center(child: Text('PDF file: open it in the RMB Wallet web admin.')));
          } else {
            bytes = base64Decode(str(snap.data?['data']));
            body = GestureDetector(
              onTap: () => _showFile(context, title, path),
              child: Container(
                color: const Color(0xFFF1F5F9),
                height: height,
                width: double.infinity,
                child: Image.memory(bytes, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Center(child: Text('Not a valid image.'))),
              ),
            );
          }
          final saveBytes = bytes;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
              child: Row(children: [
                Expanded(child: Text(title, style: TextStyle(fontWeight: FontWeight.w800, fontSize: big ? 16 : 14))),
                if (saveBytes != null)
                  big
                      ? FilledButton.icon(
                          onPressed: () => _saveImage(context, saveBytes, '${title}_$path'),
                          icon: const Icon(Icons.download, size: 18),
                          label: const Text('Save'),
                        )
                      : IconButton(tooltip: 'Save to Photos', icon: const Icon(Icons.download), onPressed: () => _saveImage(context, saveBytes, '${title}_$path')),
                IconButton(tooltip: 'Full screen', icon: const Icon(Icons.open_in_full), onPressed: () => _showFile(context, title, path)),
              ]),
            ),
            body,
          ]);
        },
      ),
    );
  }
}

// ============================================================ Small pieces

Future<void> _copy(BuildContext context, String text, [String what = 'Copied']) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) showSnack(context, '$what.');
}

Future<void> _open(BuildContext context, Uri uri) async {
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && context.mounted) {
    showSnack(context, 'Could not open $uri', error: true);
  }
}

String _waNumber(String phone) {
  var d = phone.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('0') && d.length == 10) d = '233${d.substring(1)}';
  return d;
}

/// One labelled line of a record; copy / call / WhatsApp buttons when useful.
class _Kv extends StatelessWidget {
  const _Kv(this.label, this.value, {this.copy = false, this.phone = false, this.strong = false, this.color});

  final String label;
  final String value;
  final bool copy;
  final bool phone;
  final bool strong;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(width: 118, child: Text(label, style: const TextStyle(color: AppColors.textSecondary, fontSize: 13))),
        Expanded(
          child: SelectableText(value,
              style: TextStyle(fontSize: strong ? 17 : 14.5, fontWeight: strong ? FontWeight.w900 : FontWeight.w600, color: color ?? AppColors.textPrimary)),
        ),
        if (phone) ...[
          _MiniIcon(Icons.call, 'Call', () => _open(context, Uri.parse('tel:$value'))),
          _MiniIcon(Icons.chat, 'WhatsApp', () => _open(context, Uri.parse('https://wa.me/${_waNumber(value)}'))),
        ],
        if (copy || phone) _MiniIcon(Icons.copy, 'Copy', () => _copy(context, value, '$label copied')),
      ]),
    );
  }
}

class _MiniIcon extends StatelessWidget {
  const _MiniIcon(this.icon, this.tip, this.onTap);

  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tip,
        icon: Icon(icon, size: 19, color: _rmbRed),
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        padding: EdgeInsets.zero,
        onPressed: onTap,
      );
}

class _InfoCard extends StatelessWidget {
  const _InfoCard(this.title, this.children, {this.icon});

  final String title;
  final List<Widget> children;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              if (icon != null) ...[Icon(icon, size: 18, color: _rmbRed), const SizedBox(width: 6)],
              Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
            ]),
            const SizedBox(height: 6),
            ...children,
          ]),
        ),
      );
}

/// Created → processing → completed / rejected, like the web admin's timeline.
Widget _timeline(Map<String, dynamic> r) {
  const steps = [
    ['created_at', 'Submitted'],
    ['processing_started_at', 'Processing started'],
    ['verified_at', 'Verified'],
    ['completed_at', 'Completed'],
    ['rejected_at', 'Rejected'],
    ['blocked_at', 'Blocked'],
    ['processed_at', 'Last action by admin'],
  ];
  final rows = steps.where((s) => str(r[s[0]]).isNotEmpty).map((s) => _Kv(s[1], _when(r[s[0]]))).toList();
  if (rows.isEmpty) return const SizedBox.shrink();
  return _InfoCard('Timeline', rows, icon: Icons.schedule);
}

/// "TxHash: abc" → "abc"
String _txHash(Map<String, dynamic> r) {
  final m = RegExp(r'TxHash:\s*(\S+)').firstMatch(str(r['admin_note']));
  return m?.group(1) ?? '';
}

/// A "Receipt: uploads/..." admin note (deposits) → the picture path.
String _noteReceipt(Map<String, dynamic> r) {
  final m = RegExp(r'(uploads/[A-Za-z0-9_./ -]+\.(?:png|jpe?g|gif|webp|pdf))', caseSensitive: false).firstMatch(str(r['admin_note']));
  return m?.group(1) ?? '';
}

String _rmbTotal(Map<String, dynamic> u) => (asDouble(u['balance_rmb_ghs']) + asDouble(u['balance_rmb_usdt']) + asDouble(u['balance_rmb'])).toStringAsFixed(2);

// ============================================================ Counters (same as the top of each web admin page)

class _StatsStrip extends StatefulWidget {
  const _StatsStrip(this.items);

  /// [label, stats key, format: n (count) | ghs | rmb | usdt]
  final List<List<String>> items;

  @override
  State<_StatsStrip> createState() => _StatsStripState();
}

class _StatsStripState extends State<_StatsStrip> {
  Map<String, dynamic> stats = {};
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await context.read<AdminStore>().getJson('$_base/stats');
      if (mounted) setState(() => stats = asMap(d['stats']));
    } on ApiException {
      // the list itself shows connection problems
    }
  }

  String _fmt(String key, String kind) {
    final v = stats[key];
    switch (kind) {
      case 'ghs':
        return money.format(asDouble(v));
      case 'rmb':
        return '¥ ${asDouble(v).toStringAsFixed(2)}';
      case 'usdt':
        return '\$ ${asDouble(v).toStringAsFixed(2)}';
      default:
        return '${asInt(v)}';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (stats.isEmpty) return const SizedBox(height: 4);
    return SizedBox(
      height: 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
        itemCount: widget.items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final it = widget.items[i];
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(it[0].toUpperCase(), style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: AppColors.textMuted)),
              Text(_fmt(it[1], it[2]), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
            ]),
          );
        },
      ),
    );
  }
}

// ============================================================ Overview

class RmbHomeScreen extends StatefulWidget {
  const RmbHomeScreen({super.key});

  @override
  State<RmbHomeScreen> createState() => _RmbHomeScreenState();
}

class _RmbHomeScreenState extends State<RmbHomeScreen> {
  bool loading = true;
  String? error;
  Map<String, dynamic> stats = {};
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _load(silent: true)); // like the web dashboard
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final data = await context.read<AdminStore>().getJson('$_base/stats');
      if (!mounted) return;
      setState(() {
        stats = asMap(data['stats']);
        loading = false;
        error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent) error = e.message;
        loading = false;
      });
    }
  }

  Future<void> _go(String route) async {
    await context.push(route);
    if (mounted) _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    String rmb(String k) => '¥ ${asDouble(stats[k]).toStringAsFixed(2)}';
    String usd(String k) => '\$ ${asDouble(stats[k]).toStringAsFixed(2)}';
    final recent = asMaps(stats['recent_users']);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('RMB Wallet')),
      body: loading
          ? const FullPageLoader()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (error != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: const Color(0xFFFFFBEB), borderRadius: BorderRadius.circular(14)),
                      child: Text("Can't reach RMB Wallet: $error", style: const TextStyle(color: Color(0xFF92400E))),
                    ),
                  if (error == null) ...[
                    const Text('To do', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                    const SizedBox(height: 8),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.6,
                      children: [
                        _Tile('Transfers open', '${asInt(stats['transfers_open'])}', '${asInt(stats['transfers_pending'])} new · ${rmb('transfers_open_rmb')}',
                            () => _go('/rmb-wallet/transfers?status=open')),
                        _Tile('Sell RMB open', '${asInt(stats['rmb_sells_open'])}', '${money.format(asDouble(stats['rmb_sells_open_ghs']))} to pay',
                            () => _go('/rmb-wallet/rmb-sells?status=open')),
                        _Tile('Deposits to approve', '${asInt(stats['deposits_pending'])}', '${money.format(asDouble(stats['deposits_pending_ghs']))} pending',
                            () => _go('/rmb-wallet/deposits?status=pending')),
                        _Tile('Withdrawals open', '${asInt(stats['withdrawals_open'])}', '${money.format(asDouble(stats['withdrawals_open_ghs']))} to MoMo',
                            () => _go('/rmb-wallet/withdrawals?status=open')),
                        _Tile('USDT withdrawals', '${asInt(stats['usdt_withdrawals_open'])}', '${usd('usdt_withdrawals_open_usdt')} open',
                            () => _go('/rmb-wallet/usdt-withdrawals?status=open')),
                        _Tile('Users to approve', '${asInt(stats['users_pending'])}', '${asInt(stats['users_total'])} users',
                            () => _go('/rmb-wallet/users?status=pending')),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _InfoCard('Balances held for customers', [
                      _Kv('GHS', money.format(asDouble(stats['balances_ghs'])), strong: true),
                      _Kv('RMB (from GHS)', rmb('balances_rmb_ghs')),
                      _Kv('RMB (from USDT)', rmb('balances_rmb_usdt')),
                      _Kv('USDT', usd('balances_usdt')),
                    ], icon: Icons.account_balance_wallet_outlined),
                    _InfoCard('All-time totals', [
                      _Kv('GHS deposits', money.format(asDouble(stats['total_deposits_ghs']))),
                      _Kv('USDT deposits', usd('total_deposits_usdt')),
                      _Kv('RMB transfers', rmb('total_transfers_rmb')),
                      _Kv('GHS withdrawals', money.format(asDouble(stats['total_withdrawals_ghs']))),
                      _Kv('USDT withdrawals', usd('total_usdt_withdrawals')),
                      _Kv('RMB sold', rmb('total_rmb_sells_rmb')),
                    ], icon: Icons.insights_outlined),
                    _InfoCard('Users', [
                      _Kv('Total', '${asInt(stats['users_total'])} (${asInt(stats['users_today'])} today)'),
                      _Kv('Pending', '${asInt(stats['users_pending'])}'),
                      _Kv('Approved', '${asInt(stats['users_verified'])}'),
                      _Kv('Rejected', '${asInt(stats['users_rejected'])}'),
                      _Kv('Blocked', '${asInt(stats['users_blocked'])}'),
                    ], icon: Icons.people_outline),
                    if (recent.isNotEmpty)
                      _InfoCard('Newest registrations', [
                        for (final u in recent)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(str(u['name']), style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('${str(u['telephone'])} · ${_when(u['created_at'])}'),
                            trailing: StatusChip(_userStatus(u), color: _statusColor(_userStatus(u))),
                            onTap: () => _go('/rmb-wallet/users/${asInt(u['id'])}'),
                          ),
                      ], icon: Icons.person_add_alt),
                  ],
                  const SizedBox(height: 4),
                  _nav(Icons.swap_horiz, 'Transfers to Alipay', '/rmb-wallet/transfers?status=open'),
                  _nav(Icons.currency_yuan, 'Sell RMB requests', '/rmb-wallet/rmb-sells?status=open'),
                  _nav(Icons.account_balance_wallet_outlined, 'Deposits', '/rmb-wallet/deposits?status=pending'),
                  _nav(Icons.outbox_outlined, 'Withdrawals (GHS to MoMo)', '/rmb-wallet/withdrawals?status=open'),
                  _nav(Icons.currency_bitcoin, 'USDT withdrawals', '/rmb-wallet/usdt-withdrawals?status=open'),
                  _nav(Icons.how_to_reg_outlined, 'Users', '/rmb-wallet/users?status=pending'),
                  _nav(Icons.add_card, 'Add funds', '/rmb-wallet/add-funds'),
                  _nav(Icons.receipt_long_outlined, 'All transactions', '/rmb-wallet/transactions'),
                  _nav(Icons.tune, 'Settings & rates', '/rmb-wallet/settings'),
                ],
              ),
            ),
    );
  }

  Widget _nav(IconData icon, String label, String route) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        elevation: 0,
        child: ListTile(
          leading: Icon(icon, color: _rmbRed),
          title: Text(label),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _go(route),
        ),
      );
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value, this.hint, this.onTap);

  final String label;
  final String value;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hot = value != '0';
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label.toUpperCase(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.textMuted)),
              const SizedBox(height: 4),
              FittedBox(child: Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: hot ? _rmbRed : AppColors.textPrimary))),
              Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================ Actions (same steps as the web admin)

enum _Kind { primary, normal, danger }

class _Act {
  const _Act(this.label, this.icon, this.run, {this.kind = _Kind.normal, this.inList = true});

  final String label;
  final IconData icon;
  final VoidCallback run;
  final _Kind kind;

  /// Also shown as a one-tap button on the list row.
  final bool inList;
}

/// Shared by the detail screen and the list rows, so both do exactly the same thing.
mixin _RmbActions<T extends StatefulWidget> on State<T> {
  String get resource;
  int get recordId;
  bool busy = false;

  /// Reload after an action, or leave when the record is gone (user rejected).
  void afterAction({bool leave = false});

  String get _path => '$_base/$resource/$recordId';

  Future<void> act(String action, {Map<String, dynamic>? body, bool leave = false}) async {
    setState(() => busy = true);
    final ok = await _run(context, '$_path/$action', body);
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) afterAction(leave: leave);
  }

  Future<void> confirmThen(String action, {required String title, required String body, String button = 'Confirm'}) async {
    if (await confirmAction(context, title: title, body: body, action: button)) act(action);
  }

  Future<void> form(
    String action, {
    required String title,
    String? body,
    List<_Field> fields = const [],
    String? fileLabel,
    bool fileRequired = false,
    required String button,
    bool danger = false,
    bool leave = false,
  }) async {
    final r = await _actionForm(context,
        title: title, body: body, fields: fields, fileLabel: fileLabel, fileRequired: fileRequired, button: button, danger: danger);
    if (r == null || !mounted) return;
    setState(() => busy = true);
    final store = context.read<AdminStore>();
    try {
      final res = r.filePath == null
          ? await store.postJson('$_path/$action', data: r.fields)
          : await store.postForm('$_path/$action', r.fields, fileField: 'file', filePath: r.filePath);
      if (!mounted) return;
      showSnack(context, str(res['message'], 'Done.'));
      afterAction(leave: leave);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<_Act> actionsFor(Map<String, dynamic> r) {
    final status = str(r['status']);
    final name = str(r['name'], str(r['user_name'], 'the customer'));
    switch (resource) {
      case 'users':
        final verified = asInt(r['is_verified']);
        final blocked = asInt(r['is_blocked']) == 1;
        return [
          if (verified == 0) ...[
            _Act('Approve', Icons.check, () => confirmThen('approve', title: 'Approve $name?', body: 'They can use their wallet straight away and get an email.', button: 'Approve'),
                kind: _Kind.primary),
            _Act('Reject', Icons.close, () {
              form('reject',
                  title: 'Reject $name',
                  body: 'Their account and ID pictures are deleted, like in the web admin.',
                  fields: const [_Field('reason', 'Reason (emailed to them)', required: true)],
                  button: 'Reject & delete',
                  danger: true,
                  leave: true);
            }, kind: _Kind.danger),
          ],
          if (verified != 2)
            blocked
                ? _Act('Unblock user', Icons.lock_open, () => confirmThen('unblock', title: 'Unblock $name?', body: 'They can sign in and use their wallet again.', button: 'Unblock'),
                    inList: false)
                : _Act('Block user', Icons.block, () {
                    form('block', title: 'Block $name', fields: const [_Field('reason', 'Reason', required: true)], button: 'Block', danger: true);
                  }, kind: _Kind.danger, inList: false),
          if (verified != 2)
            _Act('Add / remove funds', Icons.account_balance_wallet_outlined, () => _fundsForm(), inList: false),
          if (str(r['transfer_pin_set_at']).isNotEmpty)
            _Act('Reset transfer PIN', Icons.pin_outlined, () {
              confirmThen('pinreset',
                  title: 'Reset the transfer PIN?',
                  body: 'Only when $name cannot get the SMS code and you are sure it is really them. They create a new PIN (with their password) at their next transfer or withdrawal.',
                  button: 'Reset PIN');
            }, inList: false),
          if (str(r['totp_enabled_at']).isNotEmpty)
            _Act('Turn off Google Authenticator', Icons.security, () {
              confirmThen('authoff',
                  title: 'Turn off Google Authenticator?',
                  body: 'Only after checking it is really $name (for example they lost their phone). They sign in with their password and can set it up again.',
                  button: 'Turn off');
            }, kind: _Kind.danger, inList: false),
        ];
      case 'deposits':
        if (status != 'pending') return [];
        final usdt = str(r['type']) == 'usdt_deposit' || str(r['currency']).toUpperCase() == 'USDT';
        final amount = _amount(r['amount'], str(r['currency'], 'GHS'));
        return [
          _Act('Approve', Icons.check, () {
            confirmThen('approve',
                title: 'Approve $amount?',
                body: usdt ? 'USDT deposit: credits $amount to their USDT wallet. They get an email / SMS.' : '$amount is credited to their GHS wallet. They get an email / SMS.',
                button: 'Approve');
          }, kind: _Kind.primary),
          _Act('Change amount', Icons.edit_outlined, () async {
            final v = await promptText(context, title: 'Change amount', label: 'Amount actually received', action: 'Save', initial: asDouble(r['amount']).toStringAsFixed(2));
            final n = double.tryParse((v ?? '').replaceAll(',', ''));
            if (n != null && n > 0) act('amount', body: {'amount': n});
          }, inList: false),
          _Act('Reject', Icons.close, () {
            form('reject', title: 'Reject deposit', fields: const [_Field('note', 'Reason (sent to the user)', required: true)], button: 'Reject', danger: true);
          }, kind: _Kind.danger),
        ];
      case 'transfers':
        final amount = _amount(r['amount_rmb'], 'RMB');
        final to = str(r['recipient_name'], str(r['alipay_account'], 'the Alipay QR code'));
        if (status == 'completed' || status == 'rejected') {
          return [_Act('Sync transaction status', Icons.sync, () => act('sync'), inList: false)];
        }
        return [
          if (status == 'pending') _Act('Start processing', Icons.play_arrow, () => act('processing'), kind: _Kind.primary),
          if (status == 'processing')
            _Act('Mark completed', Icons.check, () {
              form('complete',
                  title: 'Transfer sent?',
                  body: '$amount sent to $to. The customer gets an email / SMS.',
                  fields: const [_Field('note', 'Note to the customer (optional)')],
                  fileLabel: 'Attach payment receipt (Alipay screenshot)',
                  button: 'Mark completed');
            }, kind: _Kind.primary),
          _Act('Reject', Icons.close, () {
            form('reject',
                title: 'Reject transfer',
                fields: const [_Field('note', 'Reason (sent to the user)', required: true)],
                fileLabel: 'Attach evidence (optional)',
                button: 'Reject',
                danger: true);
          }, kind: _Kind.danger),
        ];
      case 'withdrawals':
        if (status != 'pending' && status != 'processing') return [];
        return [
          _Act('Mark paid', Icons.check, () {
            form('complete',
                title: 'Mark ${money.format(asDouble(r['amount_ghs']))} paid',
                body: 'To ${str(r['mobile_money_network'])} ${str(r['mobile_money_number'])} (${str(r['account_name'])}).',
                fields: const [_Field('reference', 'MoMo transaction reference (optional)')],
                fileLabel: 'Attach MoMo receipt (optional)',
                button: 'Mark paid');
          }, kind: _Kind.primary),
          _Act('Reject', Icons.close, () {
            form('reject',
                title: 'Reject withdrawal',
                body: 'The amount goes back to their GHS wallet, like in the web admin.',
                fields: const [_Field('reason', 'Reason (sent to the user)', required: true)],
                fileLabel: 'Attach evidence (optional)',
                button: 'Reject',
                danger: true);
          }, kind: _Kind.danger),
        ];
      case 'usdt-withdrawals':
        if (status != 'pending' && status != 'processing') return [];
        final address = str(r['wallet_address']);
        return [
          _Act('Copy address', Icons.copy, () => _copy(context, address, 'Wallet address copied')),
          if (status == 'pending')
            _Act('Process', Icons.play_arrow, () {
              confirmThen('processing', title: 'Start processing?', body: 'Marks USDT withdrawal #$recordId as processing.', button: 'Process');
            }),
          _Act('Mark sent', Icons.check, () {
            form('complete',
                title: 'USDT sent?',
                body: '${_amount(r['amount_usdt'], 'USDT')} to ${str(r['network'], 'USDT')} $address. The customer is told.',
                fields: const [_Field('tx_hash', 'Transaction hash / TxID (optional)')],
                fileLabel: 'Attach screenshot (optional)',
                button: 'Mark sent');
          }, kind: _Kind.primary),
          _Act('Reject', Icons.close, () {
            form('reject',
                title: 'Reject USDT withdrawal',
                body: 'RMB Wallet refunds the USDT to their wallet, like in the web admin.',
                fields: const [_Field('reason', 'Reason (sent to the user)', required: true)],
                button: 'Reject',
                danger: true);
          }, kind: _Kind.danger),
        ];
      default: // rmb-sells
        final hasProof = _isUpload(str(r['payout_proof_path']));
        final momo = '${str(r['momo_network'])} ${str(r['momo_number'])} · ${str(r['momo_account_name'])}'.trim();
        final ghs = money.format(asDouble(r['ghs_amount']));
        final proof = _Act(hasProof ? 'Replace payout proof' : 'Add payout proof', Icons.add_photo_alternate_outlined, () {
          form('proof',
              title: hasProof ? 'Replace payout proof' : 'Add payout proof',
              body: 'The customer sees it in their history.',
              fileLabel: 'Attach payout screenshot',
              fileRequired: true,
              button: 'Save proof');
        }, inList: false);
        if (status == 'completed') return [proof];
        if (status != 'pending' && status != 'processing') return [];
        return [
          if (status == 'pending')
            _Act('Process', Icons.play_arrow, () {
              confirmThen('processing',
                  title: 'Start processing?',
                  body: 'Check the Alipay payment proof first. Next: send $ghs to $momo, then approve.',
                  button: 'Process');
            }, kind: _Kind.primary),
          if (status == 'processing')
            _Act('Approve (MoMo sent)', Icons.check, () {
              form('complete',
                  title: 'Sent $ghs?',
                  body: 'To $momo. Marks this Sell RMB request completed, like in the web admin.',
                  fields: const [_Field('note', 'Note to the customer (optional)')],
                  fileLabel: hasProof ? 'Replace MoMo receipt (optional)' : 'Attach MoMo receipt (optional)',
                  button: 'Approve');
            }, kind: _Kind.primary),
          if (status == 'processing') proof,
          _Act('Reject', Icons.close, () {
            form('reject', title: 'Reject Sell RMB request', fields: const [_Field('note', 'Reason (sent to the user)', required: true)], button: 'Reject', danger: true);
          }, kind: _Kind.danger),
        ];
    }
  }

  void _fundsForm() {
    form('funds',
        title: 'Add or remove funds',
        body: 'Like Add Funds in the web admin. Use a minus amount (for example -50) to remove funds. The customer is told by email / SMS.',
        fields: const [
          _Field('currency', 'Wallet', options: {
            'GHS': 'GHS wallet',
            'RMB': 'RMB wallet (from GHS)',
            'RMB_USDT': 'RMB wallet (from USDT)',
            'USDT': 'USDT wallet',
          }),
          _Field('amount', 'Amount', required: true, number: true, hint: 'e.g. 50 or -50'),
          _Field('reason', 'Reason', required: true),
        ],
        button: 'Save');
  }

  /// Full-width buttons (detail screen).
  List<Widget> bigButtons(List<_Act> acts) => [
        for (final a in acts) ...[
          switch (a.kind) {
            _Kind.primary => PrimaryButton(label: a.label, loading: busy, onPressed: busy ? null : a.run),
            _Kind.normal => OutlinedButton.icon(onPressed: busy ? null : a.run, icon: Icon(a.icon), label: Text(a.label)),
            _Kind.danger => TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                onPressed: busy ? null : a.run,
                icon: Icon(a.icon),
                label: Text(a.label)),
          },
          const SizedBox(height: 8),
        ],
      ];

  /// Small one-tap buttons on a list row.
  Widget smallButtons(List<_Act> acts) {
    final shown = acts.where((a) => a.inList).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: busy
          ? const LinearProgressIndicator()
          : Wrap(spacing: 8, runSpacing: 6, children: [
              for (final a in shown)
                switch (a.kind) {
                  _Kind.primary => FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: _rmbRed, visualDensity: VisualDensity.compact),
                      onPressed: a.run,
                      icon: Icon(a.icon, size: 18),
                      label: Text(a.label)),
                  _Kind.normal => OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: a.run,
                      icon: Icon(a.icon, size: 18),
                      label: Text(a.label)),
                  _Kind.danger => TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: AppColors.danger, visualDensity: VisualDensity.compact),
                      onPressed: a.run,
                      icon: Icon(a.icon, size: 18),
                      label: Text(a.label)),
                },
            ]),
    );
  }
}

// ============================================================ Lists

String _chip(String o) {
  const labels = {
    'pending': 'Pending',
    'open': 'Open',
    'history': 'History',
    'verified': 'Approved',
    'blocked': 'Blocked',
    'processing': 'Processing',
    'completed': 'Completed',
    'rejected': 'Rejected',
    'failed': 'Failed',
    'all': 'All',
    'deposit': 'GHS deposits',
    'usdt_deposit': 'USDT deposits',
    'transfer': 'Transfers',
    'withdrawal': 'Withdrawals',
    'usdt_withdrawal': 'USDT withdrawals',
    'conversion': 'Conversions',
    'usdt_conversion': 'USDT conversions',
    'rmb_sell': 'Sell RMB',
    'refund': 'Refunds',
  };
  return labels[o] ?? _label(o);
}

/// A list row with the important fields (like the web table) and one-tap actions.
class _RmbRow extends StatefulWidget {
  const _RmbRow({super.key, required this.resource, required this.item, required this.reload});

  final String resource;
  final Map<String, dynamic> item;
  final VoidCallback reload;

  @override
  State<_RmbRow> createState() => _RmbRowState();
}

class _RmbRowState extends State<_RmbRow> with _RmbActions<_RmbRow> {
  @override
  String get resource => widget.resource;

  @override
  int get recordId => asInt(widget.item['id']);

  @override
  void afterAction({bool leave = false}) => widget.reload();

  @override
  Widget build(BuildContext context) {
    final r = widget.item;
    final status = widget.resource == 'users' ? _userStatus(r) : str(r['status']);
    String title = str(r['user_name'], 'User #${asInt(r['user_id'])}');
    String amount = '';
    String amountSub = '';
    final lines = <String>[];
    switch (widget.resource) {
      case 'users':
        title = str(r['name']);
        amount = money.format(asDouble(r['balance_ghs']));
        amountSub = '¥ ${_rmbTotal(r)}';
        lines.add('${str(r['telephone'])}${str(r['whatsapp']).isNotEmpty && str(r['whatsapp']) != str(r['telephone']) ? ' · WA ${str(r['whatsapp'])}' : ''}');
        lines.add('${str(r['email'])} · ${str(r['location'], str(r['country'], '—'))}');
        break;
      case 'deposits':
        final usdt = str(r['type']) == 'usdt_deposit';
        amount = _amount(r['amount'], str(r['currency'], 'GHS'));
        amountSub = usdt ? 'USDT TRC20' : str(r['payment_method'], 'Manual');
        lines.add('${str(r['user_phone'])} · ${str(r['user_email'])}');
        lines.add('Ref ${str(r['payment_reference'], str(r['reference']))}');
        break;
      case 'transfers':
        amount = _amount(r['amount_rmb'], 'RMB');
        amountSub = 'Bal ¥ ${asDouble(r['user_balance_rmb_ghs']).toStringAsFixed(2)}';
        final to = [str(r['recipient_name']), str(r['alipay_account'])].where((s) => s.isNotEmpty).join(' · ');
        lines.add(to.isEmpty ? 'To the Alipay QR code' : 'To $to');
        lines.add('#${asInt(r['id'])} · ${str(r['user_phone'])}');
        break;
      case 'withdrawals':
        amount = money.format(asDouble(r['amount_ghs']));
        amountSub = 'Bal ${money.format(asDouble(r['user_balance_ghs']))}';
        lines.add('${str(r['mobile_money_network'])} ${str(r['mobile_money_number'])}');
        lines.add('${str(r['account_name'])} · #${asInt(r['id'])}');
        break;
      case 'usdt-withdrawals':
        final a = str(r['wallet_address']);
        amount = _amount(r['amount_usdt'], 'USDT');
        amountSub = str(r['network'], 'USDT');
        lines.add(a.length > 18 ? '${a.substring(0, 8)}…${a.substring(a.length - 8)}' : a);
        lines.add('#${asInt(r['id'])} · ${str(r['user_phone'])}');
        break;
      default: // rmb-sells
        amount = _amount(r['rmb_amount'], 'RMB');
        amountSub = '→ ${money.format(asDouble(r['ghs_amount']))} @ ${asDouble(r['rate_used']).toStringAsFixed(4)}';
        lines.add('MoMo ${str(r['momo_network'])} ${str(r['momo_number'])} · ${str(r['momo_account_name'])}');
        lines.add('From Alipay ${str(r['sender_alipay_name'])} ${str(r['sender_alipay_id'])} · ${str(r['reference'])}');
    }
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          await context.push('/rmb-wallet/${widget.resource}/${asInt(r['id'])}');
          widget.reload();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  for (final l in lines.where((l) => l.trim().isNotEmpty))
                    Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
                ]),
              ),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(amount, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: _rmbRed)),
                if (amountSub.isNotEmpty) Text(amountSub, style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
              ]),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              StatusChip(status, color: _statusColor(status)),
              const Spacer(),
              Text(_when(r['created_at']), style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
            ]),
            smallButtons(actionsFor(r)),
          ]),
        ),
      ),
    );
  }
}

AdminResourceList _list({
  required String resource,
  required String title,
  required List<String> filters,
  required String searchHint,
  String? status,
  List<List<String>> counters = const [],
  Duration refresh = const Duration(seconds: 15),
}) {
  return AdminResourceList(
    title: title,
    path: '$_base/$resource',
    query: const {'per_page': 50},
    filters: filters,
    initialFilter: status,
    filterLabelFor: _chip,
    searchHint: searchHint,
    autoRefreshInterval: refresh,
    listHeader: counters.isEmpty ? null : (_) => _StatsStrip(counters),
    itemBuilder: (item, reload) => _RmbRow(key: ValueKey('$resource-${asInt(item['id'])}-${str(item['status'])}'), resource: resource, item: item, reload: reload),
  );
}

class RmbUsersScreen extends StatelessWidget {
  const RmbUsersScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) => _list(
        resource: 'users',
        title: 'RMB Wallet users',
        filters: const ['pending', 'verified', 'rejected', 'blocked', 'all'],
        status: status,
        searchHint: 'Name, phone, email, Ghana Card…',
        refresh: const Duration(seconds: 20),
        counters: const [
          ['Total', 'users_total', 'n'],
          ['Pending', 'users_pending', 'n'],
          ['Approved', 'users_verified', 'n'],
          ['Rejected', 'users_rejected', 'n'],
          ['Blocked', 'users_blocked', 'n'],
        ],
      );
}

class RmbDepositsScreen extends StatelessWidget {
  const RmbDepositsScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) => _list(
        resource: 'deposits',
        title: 'RMB Wallet deposits',
        filters: const ['pending', 'history', 'completed', 'rejected', 'failed', 'all'],
        status: status,
        searchHint: 'Reference, MoMo ref, name, phone…',
        counters: const [
          ['Pending', 'deposits_pending', 'n'],
          ['GHS pending', 'deposits_pending_ghs', 'ghs'],
          ['USDT pending', 'deposits_pending_usdt', 'usdt'],
          ['GHS today', 'deposits_today_ghs', 'ghs'],
        ],
      );
}

class RmbTransfersScreen extends StatelessWidget {
  const RmbTransfersScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) => _list(
        resource: 'transfers',
        title: status == 'history' ? 'Transfer history' : 'RMB transfers',
        filters: const ['open', 'pending', 'processing', 'history', 'completed', 'rejected', 'all'],
        status: status,
        searchHint: 'Recipient, Alipay account, name…',
        counters: const [
          ['Pending', 'transfers_pending', 'n'],
          ['Processing', 'transfers_processing', 'n'],
          ['Open total', 'transfers_open_rmb', 'rmb'],
        ],
      );
}

class RmbWithdrawalsScreen extends StatelessWidget {
  const RmbWithdrawalsScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) => _list(
        resource: 'withdrawals',
        title: 'Withdrawals (GHS to MoMo)',
        filters: const ['open', 'pending', 'processing', 'history', 'completed', 'rejected', 'all'],
        status: status,
        searchHint: 'MoMo number, name…',
        counters: const [
          ['Pending', 'withdrawals_pending', 'n'],
          ['Processing', 'withdrawals_processing', 'n'],
          ['Open total', 'withdrawals_open_ghs', 'ghs'],
          ['USDT open', 'usdt_withdrawals_open', 'n'],
          ['Paid out', 'withdrawals_paid_ghs', 'ghs'],
        ],
      );
}

class RmbUsdtWithdrawalsScreen extends StatelessWidget {
  const RmbUsdtWithdrawalsScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) => _list(
        resource: 'usdt-withdrawals',
        title: 'USDT withdrawals',
        filters: const ['open', 'pending', 'processing', 'history', 'completed', 'rejected', 'all'],
        status: status,
        searchHint: 'Wallet address, name, phone…',
        counters: const [
          ['Open', 'usdt_withdrawals_open', 'n'],
          ['Open total', 'usdt_withdrawals_open_usdt', 'usdt'],
          ['Paid out', 'total_usdt_withdrawals', 'usdt'],
        ],
      );
}

class RmbSellsScreen extends StatelessWidget {
  const RmbSellsScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) => _list(
        resource: 'rmb-sells',
        title: 'Sell RMB requests',
        filters: const ['open', 'processing', 'pending', 'history', 'completed', 'rejected', 'all'],
        status: status,
        searchHint: 'Name, phone, email, reference…',
        counters: const [
          ['Send MoMo now', 'rmb_sells_processing', 'n'],
          ['Awaiting review', 'rmb_sells_pending', 'n'],
          ['¥ open', 'rmb_sells_open_rmb', 'rmb'],
          ['GH₵ to pay', 'rmb_sells_open_ghs', 'ghs'],
        ],
      );
}

/// All transactions, with type chips plus currency and status choices (like the web filters).
class RmbTransactionsScreen extends StatefulWidget {
  const RmbTransactionsScreen({super.key});

  @override
  State<RmbTransactionsScreen> createState() => _RmbTransactionsScreenState();
}

class _RmbTransactionsScreenState extends State<RmbTransactionsScreen> {
  String currency = 'all';
  String state = 'all';

  Widget _drop(String value, Map<String, String> options, ValueChanged<String> onChanged) => Expanded(
        child: DropdownButtonFormField<String>(
          initialValue: value,
          isDense: true,
          decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
          items: options.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
          onChanged: (v) => setState(() => onChanged(v ?? 'all')),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      key: ValueKey('tx-$currency-$state'),
      title: 'RMB Wallet transactions',
      path: '$_base/transactions',
      query: {'per_page': 50, if (currency != 'all') 'currency': currency, if (state != 'all') 'tx_status': state},
      filters: const ['all', 'deposit', 'usdt_deposit', 'transfer', 'withdrawal', 'usdt_withdrawal', 'conversion', 'usdt_conversion', 'rmb_sell', 'refund'],
      filterLabelFor: _chip,
      searchHint: 'Reference, description, name…',
      autoRefreshInterval: const Duration(seconds: 30),
      listHeader: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Row(children: [
          _drop(currency, const {'all': 'All currencies', 'GHS': 'GHS', 'RMB': 'RMB', 'USDT': 'USDT'}, (v) => currency = v),
          const SizedBox(width: 8),
          _drop(state, const {'all': 'All statuses', 'pending': 'Pending', 'processing': 'Processing', 'completed': 'Completed', 'rejected': 'Rejected', 'failed': 'Failed'},
              (v) => state = v),
        ]),
      ),
      itemBuilder: (t, reload) {
        final amount = asDouble(t['amount']);
        final cur = str(t['currency'], 'GHS');
        return Card(
          elevation: 0,
          margin: EdgeInsets.zero,
          child: ListTile(
            title: Text(str(t['description'], _label(str(t['type']))), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${str(t['user_name'], 'User #${asInt(t['user_id'])}')} · ${_chip(str(t['type']))}\n${str(t['reference'])} · ${_when(t['created_at'])}'),
            isThreeLine: true,
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_amount(t['amount'], cur), style: TextStyle(fontWeight: FontWeight.w800, color: amount < 0 ? AppColors.danger : AppColors.emerald)),
                if (t['balance_after'] != null) Text('Bal ${_amount(t['balance_after'], cur)}', style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                const SizedBox(height: 2),
                StatusChip(str(t['status']), color: _statusColor(str(t['status']))),
              ],
            ),
            onTap: () => _showRecord(context, 'Transaction #${asInt(t['id'])}', t),
          ),
        );
      },
    );
  }
}

void _showRecord(BuildContext context, String title, Map<String, dynamic> record) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (ctx, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          _AllDetails(record: record),
        ],
      ),
    ),
  );
}

// ============================================================ Detail

/// Every field of a record, so nothing RMB Wallet stores is hidden from the admin.
class _AllDetails extends StatelessWidget {
  const _AllDetails({required this.record});

  final Map<String, dynamic> record;

  @override
  Widget build(BuildContext context) {
    final entries = record.entries.where((e) => e.value is! Map && e.value is! List && str(e.value).isNotEmpty).toList();
    return Card(
      elevation: 0,
      child: Column(
        children: entries.map((e) {
          final v = str(e.value);
          return ListTile(
            dense: true,
            title: Text(_label(e.key), style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            subtitle: SelectableText(v, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
            trailing: _isUpload(v)
                ? IconButton(icon: const Icon(Icons.image_outlined), tooltip: 'View', onPressed: () => _showFile(context, _label(e.key), v))
                : null,
          );
        }).toList(),
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard(this.user, {this.focus = 'all'});

  final Map<String, dynamic> user;

  /// Which balance matters for this request: ghs | rmb | usdt | all
  final String focus;

  @override
  Widget build(BuildContext context) {
    if (user.isEmpty) return const SizedBox.shrink();
    return _InfoCard('Customer', [
      InkWell(
        onTap: () => context.push('/rmb-wallet/users/${asInt(user['id'])}'),
        child: Row(children: [
          Expanded(child: Text(str(user['name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: _rmbRed))),
          const Icon(Icons.chevron_right, color: AppColors.textMuted),
        ]),
      ),
      _Kv('Phone', str(user['telephone']), phone: true),
      _Kv('Email', str(user['email']), copy: true),
      if (focus == 'ghs' || focus == 'all') _Kv('GHS balance', money.format(asDouble(user['balance_ghs']))),
      if (focus == 'rmb' || focus == 'all') ...[
        _Kv('RMB (from GHS)', '¥ ${asDouble(user['balance_rmb_ghs']).toStringAsFixed(2)}'),
        _Kv('RMB (from USDT)', '¥ ${asDouble(user['balance_rmb_usdt']).toStringAsFixed(2)}'),
      ],
      if (focus == 'usdt' || focus == 'all') _Kv('USDT balance', '\$ ${asDouble(user['balance_usdt']).toStringAsFixed(2)}'),
    ], icon: Icons.person_outline);
  }
}

/// Loads /{resource}/{id} and shows it laid out like the web admin's detail window, with the actions.
class RmbRecordScreen extends StatefulWidget {
  const RmbRecordScreen({super.key, required this.resource, required this.id});

  final String resource;
  final int id;

  @override
  State<RmbRecordScreen> createState() => _RmbRecordScreenState();
}

class _RmbRecordScreenState extends State<RmbRecordScreen> with _RmbActions<RmbRecordScreen> {
  bool loading = true;
  String? error;
  Map<String, dynamic> data = {};

  static const _recordKey = {
    'users': 'user',
    'deposits': 'deposit',
    'transfers': 'transfer',
    'withdrawals': 'withdrawal',
    'usdt-withdrawals': 'withdrawal',
    'rmb-sells': 'sell',
  };

  @override
  String get resource => widget.resource;

  @override
  int get recordId => widget.id;

  @override
  void afterAction({bool leave = false}) {
    if (leave) {
      context.pop();
    } else {
      _load();
    }
  }

  Map<String, dynamic> get record => asMap(data[_recordKey[widget.resource]]);
  Map<String, dynamic> get user => widget.resource == 'users' ? {} : asMap(data['user']);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = data.isEmpty;
      error = null;
    });
    try {
      final d = await context.read<AdminStore>().getJson('$_base/${widget.resource}/${widget.id}');
      if (!mounted) return;
      setState(() {
        data = d;
        loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.message;
        loading = false;
      });
    }
  }

  String get _title {
    switch (widget.resource) {
      case 'users':
        return str(record['name'], 'User');
      case 'deposits':
        return 'Deposit #${widget.id}';
      case 'transfers':
        return 'Transfer #${widget.id}';
      case 'withdrawals':
        return 'Withdrawal #${widget.id}';
      case 'usdt-withdrawals':
        return 'USDT withdrawal #${widget.id}';
      default:
        return 'Sell RMB #${widget.id}';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(loading ? 'Loading…' : _title)),
      body: loading
          ? const FullPageLoader()
          : error != null && data.isEmpty
              ? ErrorRetry(message: error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      _hero(),
                      const SizedBox(height: 12),
                      ...bigButtons(actionsFor(record)),
                      const SizedBox(height: 4),
                      ..._body(),
                      if (user.isNotEmpty)
                        _UserCard(user,
                            focus: switch (widget.resource) {
                              'transfers' => 'rmb',
                              'usdt-withdrawals' => 'usdt',
                              'deposits' => str(record['type']) == 'usdt_deposit' ? 'usdt' : 'ghs',
                              _ => 'ghs',
                            }),
                      _timeline(record),
                      ..._otherFiles(),
                      if (widget.resource == 'users') ..._userTransactions(),
                      const SizedBox(height: 4),
                      Card(
                        elevation: 0,
                        child: ExpansionTile(
                          title: const Text('All details', style: TextStyle(fontWeight: FontWeight.w800)),
                          shape: const Border(),
                          children: [_AllDetails(record: record)],
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }

  /// Big amount + status, like the top of the web detail window.
  Widget _hero() {
    final r = record;
    String status = str(r['status']);
    String big;
    String sub = '';
    switch (widget.resource) {
      case 'users':
        status = _userStatus(r);
        big = money.format(asDouble(r['balance_ghs']));
        sub = 'RMB ¥ ${_rmbTotal(r)} · USDT \$ ${asDouble(r['balance_usdt']).toStringAsFixed(2)}';
        break;
      case 'deposits':
        big = _amount(r['amount'], str(r['currency'], 'GHS'));
        sub = str(r['type']) == 'usdt_deposit' ? 'USDT TRC20 deposit → credits the USDT wallet' : '${str(r['payment_method'], 'Manual')} deposit → credits the GHS wallet';
        break;
      case 'transfers':
        big = _amount(r['amount_rmb'], 'RMB');
        sub = 'Transfer to Alipay';
        break;
      case 'withdrawals':
        big = money.format(asDouble(r['amount_ghs']));
        sub = 'Withdrawal to MoMo';
        break;
      case 'usdt-withdrawals':
        big = _amount(r['amount_usdt'], 'USDT');
        sub = 'USDT withdrawal · ${str(r['network'], 'TRC20')}';
        break;
      default:
        big = _amount(r['rmb_amount'], 'RMB');
        sub = 'Pay ${money.format(asDouble(r['ghs_amount']))} by MoMo · rate ${asDouble(r['rate_used']).toStringAsFixed(4)}';
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(big, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _rmbRed))),
          StatusChip(status, color: _statusColor(status)),
        ]),
        const SizedBox(height: 4),
        Text(sub, style: const TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
        if (str(r['admin_note']).isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Admin note: ${str(r['admin_note'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
        if (str(r['notes']).isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('Customer note: ${str(r['notes'])}'),
        ],
        if (widget.resource == 'users' && str(r['blocked_reason']).isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Blocked: ${str(r['blocked_reason'])}', style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
        ],
        if (widget.resource == 'users' && str(r['rejection_reason']).isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Rejected: ${str(r['rejection_reason'])}', style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
        ],
      ]),
    );
  }

  /// The fields the admin works with, per type, plus the main pictures inline.
  List<Widget> _body() {
    final r = record;
    switch (widget.resource) {
      case 'users':
        return [
          _InfoCard('Contact', [
            _Kv('Phone', str(r['telephone']), phone: true),
            _Kv('WhatsApp', str(r['whatsapp']), phone: true),
            _Kv('Email', str(r['email']), copy: true),
            _Kv('Address', str(r['address'])),
            _Kv('Location', [str(r['location']), str(r['country'])].where((s) => s.isNotEmpty).join(', ')),
            _Kv('ID number', str(r['card_number']), copy: true),
            _Kv('ID type', _label(str(r['id_document_type']))),
            _Kv('Registered', _when(r['created_at'])),
          ], icon: Icons.badge_outlined),
          _InfoCard('Wallets', [
            _Kv('GHS', money.format(asDouble(r['balance_ghs'])), strong: true),
            _Kv('RMB (from GHS)', '¥ ${asDouble(r['balance_rmb_ghs']).toStringAsFixed(2)}'),
            _Kv('RMB (from USDT)', '¥ ${asDouble(r['balance_rmb_usdt']).toStringAsFixed(2)}'),
            _Kv('USDT', '\$ ${asDouble(r['balance_usdt']).toStringAsFixed(2)}'),
          ], icon: Icons.account_balance_wallet_outlined),
          _InfoCard('Security', [
            _Kv('Transfer PIN', str(r['transfer_pin_set_at']).isEmpty ? 'Not set yet' : 'Set ${_when(r['transfer_pin_set_at'])}'),
            _Kv('Authenticator', str(r['totp_enabled_at']).isEmpty ? 'Off' : 'On since ${_when(r['totp_enabled_at'])}'),
          ], icon: Icons.lock_outline),
          if (_isUpload(str(r['id_card_front_path']))) _InlineImage('ID card (front)', str(r['id_card_front_path'])),
          if (_isUpload(str(r['id_card_back_path']))) _InlineImage('ID card (back)', str(r['id_card_back_path'])),
        ];
      case 'deposits':
        final receipt = _noteReceipt(r);
        return [
          _InfoCard('Deposit', [
            _Kv('Method', str(r['type']) == 'usdt_deposit' ? 'USDT TRC20' : str(r['payment_method'], 'Manual')),
            _Kv('Payment ref', str(r['payment_reference']), copy: true),
            _Kv('Reference', str(r['reference']), copy: true),
            _Kv('Description', str(r['description'])),
          ], icon: Icons.account_balance_wallet_outlined),
          if (_isUpload(str(r['payment_proof']))) _InlineImage('Payment proof', str(r['payment_proof']), height: 360),
          if (receipt.isNotEmpty) _InlineImage('Admin receipt', receipt),
        ];
      case 'transfers':
        return [
          if (_isUpload(str(r['alipay_qr_code']))) _InlineImage('Alipay QR code', str(r['alipay_qr_code']), height: 340, big: true),
          _InfoCard('Send to', [
            _Kv('Recipient', str(r['recipient_name'], '—')),
            _Kv('Alipay account', str(r['alipay_account'], '—'), copy: str(r['alipay_account']).isNotEmpty),
            _Kv('Amount', _amount(r['amount_rmb'], 'RMB'), strong: true, color: _rmbRed),
            _Kv('Paid from', _label(str(r['rmb_source']))),
          ], icon: Icons.send_outlined),
          if (_isUpload(str(r['evidence_path'])))
            _InlineImage(str(r['status']) == 'rejected' ? 'Rejection evidence' : 'Payment receipt', str(r['evidence_path'])),
        ];
      case 'withdrawals':
        return [
          _InfoCard('Pay to MoMo', [
            _Kv('Network', str(r['mobile_money_network'])),
            _Kv('Number', str(r['mobile_money_number']), phone: true),
            _Kv('Account name', str(r['account_name'])),
            _Kv('Amount', money.format(asDouble(r['amount_ghs'])), strong: true, color: _rmbRed),
          ], icon: Icons.phone_android),
          if (_isUpload(str(r['receipt_path']))) _InlineImage(str(r['status']) == 'rejected' ? 'Rejection evidence' : 'MoMo receipt', str(r['receipt_path'])),
        ];
      case 'usdt-withdrawals':
        final hash = _txHash(r);
        return [
          _InfoCard('Send USDT to', [
            _Kv('Network', str(r['network'], 'TRC20')),
            _Kv('Address', str(r['wallet_address']), copy: true),
            _Kv('Amount', _amount(r['amount_usdt'], 'USDT'), strong: true, color: _rmbRed),
            if (hash.isNotEmpty) _Kv('TxID', hash, copy: true),
            if (hash.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _open(context, Uri.parse('https://tronscan.org/#/transaction/$hash')),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Verify on Tronscan'),
                ),
              ),
          ], icon: Icons.currency_bitcoin),
          if (_isUpload(str(r['receipt_path']))) _InlineImage('Screenshot', str(r['receipt_path'])),
        ];
      default: // rmb-sells
        return [
          _InfoCard('Pay by MoMo', [
            _Kv('Network', str(r['momo_network'])),
            _Kv('Number', str(r['momo_number']), phone: true),
            _Kv('Account name', str(r['momo_account_name'])),
            _Kv('Pay', money.format(asDouble(r['ghs_amount'])), strong: true, color: _rmbRed),
          ], icon: Icons.phone_android),
          _InfoCard('Customer sent RMB', [
            _Kv('Amount', _amount(r['rmb_amount'], 'RMB')),
            _Kv('Rate', asDouble(r['rate_used']).toStringAsFixed(4)),
            _Kv('From Alipay', str(r['sender_alipay_name'])),
            _Kv('Alipay ID', str(r['sender_alipay_id']), copy: true),
            _Kv('Payment ref', str(r['payment_reference']), copy: true),
            _Kv('Reference', str(r['reference']), copy: true),
          ], icon: Icons.currency_yuan),
          if (_isUpload(str(r['payment_proof']))) _InlineImage('Customer\'s Alipay payment proof', str(r['payment_proof']), height: 360),
          if (_isUpload(str(r['payout_proof_path']))) _InlineImage('MoMo payout proof', str(r['payout_proof_path'])),
        ];
    }
  }

  /// Any other uploaded file on the record that the layout above doesn't show.
  List<Widget> _otherFiles() {
    const shown = {'id_card_front_path', 'id_card_back_path', 'payment_proof', 'alipay_qr_code', 'evidence_path', 'receipt_path', 'payout_proof_path'};
    final r = record;
    final others = r.entries.where((e) => !shown.contains(e.key) && _isUpload(str(e.value))).toList();
    if (others.isEmpty) return [];
    return [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in others)
          OutlinedButton.icon(onPressed: () => _showFile(context, _label(e.key), str(e.value)), icon: const Icon(Icons.image_outlined, size: 18), label: Text(_label(e.key))),
      ]),
      const SizedBox(height: 12),
    ];
  }

  List<Widget> _userTransactions() {
    final txs = asMaps(data['transactions']);
    if (txs.isEmpty) return [];
    return [
      const Text('Latest transactions', style: TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      ...txs.map((t) => Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 6),
            child: ListTile(
              dense: true,
              title: Text(str(t['description'], _chip(str(t['type']))), maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text('${_chip(str(t['type']))} · ${_when(t['created_at'])}'),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(_amount(t['amount'], str(t['currency'], 'GHS')),
                    style: TextStyle(fontWeight: FontWeight.w800, color: asDouble(t['amount']) < 0 ? AppColors.danger : AppColors.emerald)),
                StatusChip(str(t['status']), color: _statusColor(str(t['status']))),
              ]),
              onTap: () => _showRecord(context, 'Transaction #${asInt(t['id'])}', t),
            ),
          )),
      const SizedBox(height: 8),
    ];
  }
}

// ============================================================ Add funds (standalone, like the web page)

class RmbAddFundsScreen extends StatefulWidget {
  const RmbAddFundsScreen({super.key});

  @override
  State<RmbAddFundsScreen> createState() => _RmbAddFundsScreenState();
}

class _RmbAddFundsScreenState extends State<RmbAddFundsScreen> {
  final _search = TextEditingController();
  bool searching = false;
  List<Map<String, dynamic>> found = [];
  List<Map<String, dynamic>> recent = [];
  bool loadingRecent = true;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final d = await context.read<AdminStore>().getJson('$_base/funds/recent');
      if (mounted) setState(() => recent = asMaps(d['data']));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => loadingRecent = false);
    }
  }

  Future<void> _find() async {
    final q = _search.text.trim();
    if (q.length < 2) return;
    setState(() => searching = true);
    try {
      final d = await context.read<AdminStore>().getJson('$_base/users', query: {'q': q, 'status': 'all', 'per_page': 20});
      if (mounted) setState(() => found = asMaps(d['data']));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => searching = false);
    }
  }

  Future<void> _addTo(Map<String, dynamic> u) async {
    final r = await _actionForm(context,
        title: 'Add or remove funds',
        body: '${str(u['name'])}\nGHS ${money.format(asDouble(u['balance_ghs']))} · RMB (GHS) ¥ ${asDouble(u['balance_rmb_ghs']).toStringAsFixed(2)} · '
            'RMB (USDT) ¥ ${asDouble(u['balance_rmb_usdt']).toStringAsFixed(2)} · USDT \$ ${asDouble(u['balance_usdt']).toStringAsFixed(2)}\n'
            'Use a minus amount (for example -50) to remove funds.',
        fields: const [
          _Field('currency', 'Wallet', options: {
            'GHS': 'GHS wallet',
            'RMB': 'RMB wallet (from GHS)',
            'RMB_USDT': 'RMB wallet (from USDT)',
            'USDT': 'USDT wallet',
          }),
          _Field('amount', 'Amount', required: true, number: true, hint: 'e.g. 50 or -50'),
          _Field('reason', 'Reason', required: true),
        ],
        button: 'Save');
    if (r == null || !mounted) return;
    final ok = await _run(context, '$_base/users/${asInt(u['id'])}/funds', r.fields);
    if (ok && mounted) {
      _loadRecent();
      _find();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Add funds')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AdminSearchField(controller: _search, hintText: 'Find the customer: name, phone, email…', onSearch: _find),
          if (searching) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
          for (final u in found)
            Card(
              elevation: 0,
              margin: const EdgeInsets.only(top: 8),
              child: ListTile(
                title: Text(str(u['name']), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${str(u['telephone'])} · ${str(u['email'])}\n'
                    'GHS ${money.format(asDouble(u['balance_ghs']))} · RMB ¥ ${_rmbTotal(u)} · USDT \$ ${asDouble(u['balance_usdt']).toStringAsFixed(2)}'),
                isThreeLine: true,
                trailing: FilledButton(style: FilledButton.styleFrom(backgroundColor: _rmbRed), onPressed: () => _addTo(u), child: const Text('Add')),
              ),
            ),
          const SizedBox(height: 18),
          const Text('Recent manual fund additions', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
          const SizedBox(height: 6),
          if (loadingRecent) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
          if (!loadingRecent && recent.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('None yet.')),
          for (final t in recent)
            Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                dense: true,
                title: Text(str(t['user_name'], 'User #${asInt(t['user_id'])}'), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${str(t['description'])}\n${_when(t['created_at'])}'),
                isThreeLine: true,
                trailing: Text(_amount(t['amount'], str(t['currency'], 'GHS')),
                    style: TextStyle(fontWeight: FontWeight.w800, color: asDouble(t['amount']) < 0 ? AppColors.danger : AppColors.emerald)),
              ),
            ),
        ],
      ),
    );
  }
}

// ============================================================ Settings & rates

class _Setting {
  const _Setting(this.key, this.label, [this.hint, this.long = false]);

  final String key;
  final String label;
  final String? hint;
  final bool long;
}

class _SettingGroup {
  const _SettingGroup(this.title, this.items, [this.note]);

  final String title;
  final List<_Setting> items;
  final String? note;
}

/// The business settings of RMB Wallet's web admin. API keys, SMS and email stay in the web admin.
const _settingGroups = [
  _SettingGroup('Rates', [
    _Setting('ghs_to_rmb_rate', 'GHS to RMB rate', 'e.g. 0.565'),
    _Setting('rmb_to_ghs_rate', 'RMB to GHS rate', 'e.g. 1.7702'),
    _Setting('usdt_to_rmb_rate', 'USDT to RMB rate', '7.20 means 1 USDT = 7.20 RMB'),
    _Setting('rmb_to_usdt_rate', 'RMB to USDT rate', '0.139 means 1 RMB = 0.139 USDT'),
  ]),
  _SettingGroup('Deposit limits (GHS)', [
    _Setting('min_deposit_amount', 'Minimum manual deposit', 'Manual Payment (MoMo proof upload) only'),
    _Setting('max_deposit_amount', 'Maximum deposit'),
    _Setting('online_deposit_min_amount', 'Online checkout minimum', 'Paystack, Flutterwave or BluPay'),
    _Setting('online_deposit_max_amount', 'Online checkout maximum', 'Use Manual Payment above this'),
  ]),
  _SettingGroup('Payment methods', [
    _Setting('manual_payment_enabled', 'Manual payment (MoMo + proof)'),
    _Setting('paystack_enabled', 'Paystack'),
    _Setting('flutterwave_enabled', 'Flutterwave'),
    _Setting('blupay_enabled', 'BluPay'),
    _Setting('junipay_enabled', 'JuniPay'),
  ], 'Which ways customers can deposit GHS. Their API keys are set in the web admin.'),
  _SettingGroup('Manual payment (MoMo)', [
    _Setting('manual_payment_provider', 'Payment provider'),
    _Setting('manual_payment_number', 'Payment number'),
    _Setting('manual_payment_account_name', 'Account name'),
  ]),
  _SettingGroup('USDT', [
    _Setting('usdt_deposit_enabled', 'USDT deposits on'),
    _Setting('usdt_wallet_address', 'USDT wallet address'),
    _Setting('usdt_network', 'USDT network', 'e.g. TRC20'),
    _Setting('binance_id', 'Binance ID'),
    _Setting('min_usdt_deposit', 'Minimum USDT deposit'),
    _Setting('usdt_withdrawal_fee', 'USDT withdrawal fee', 'Flat fee in USDT per withdrawal'),
  ]),
  _SettingGroup('Deposit locks', [
    _Setting('ghs_auto_deposit_locked', 'Lock GHS auto deposit (Paystack / Flutterwave)'),
    _Setting('ghs_auto_deposit_lock_message', 'Message when auto is locked (optional)', null, true),
    _Setting('ghs_deposit_locked', 'Lock GHS online checkout'),
    _Setting('ghs_deposit_lock_message', 'Message (manual payment still allowed)', null, true),
    _Setting('usdt_deposit_locked', 'Lock USDT deposits'),
    _Setting('usdt_deposit_lock_message', 'USDT lock message', null, true),
  ], 'When GHS auto deposit is locked, customers only see Manual Payment.'),
];

class RmbSettingsScreen extends StatefulWidget {
  const RmbSettingsScreen({super.key});

  @override
  State<RmbSettingsScreen> createState() => _RmbSettingsScreenState();
}

class _RmbSettingsScreenState extends State<RmbSettingsScreen> {
  bool loading = true;
  String? error;
  String? saving;
  Map<String, dynamic> types = {};
  Map<String, dynamic> sell = {};
  bool hasSell = false;
  final Map<String, TextEditingController> text = {};
  final Map<String, bool> flags = {};

  static const _sellText = ['alipay_account_name', 'alipay_account_id', 'rmb_to_ghs_rate', 'min_rmb_amount', 'instructions'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in text.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(String key) => text.putIfAbsent(key, TextEditingController.new);

  /// "1.70000000" → "1.7"
  String _plain(dynamic v) {
    final s = str(v);
    if (!RegExp(r'^-?\d+\.\d+$').hasMatch(s)) return s;
    return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final d = await context.read<AdminStore>().getJson('$_base/settings');
      if (!mounted) return;
      final values = asMap(d['settings']);
      types = asMap(d['types']);
      for (final e in values.entries) {
        if (types[e.key] == 'bool') {
          flags[e.key] = str(e.value) == '1';
        } else {
          _ctl(e.key).text = str(e.value);
        }
      }
      sell = asMap(d['sell']);
      hasSell = sell.isNotEmpty;
      flags['sell_enabled'] = asInt(sell['enabled']) == 1;
      for (final k in _sellText) {
        _ctl('sell_$k').text = _plain(sell[k]);
      }
      setState(() => loading = false);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.message;
        loading = false;
      });
    }
  }

  Future<void> _save(String section, String path, Map<String, dynamic> body) async {
    setState(() => saving = section);
    try {
      final res = await context.read<AdminStore>().postJson(path, data: body);
      if (mounted) showSnack(context, str(res['message'], 'Saved.'));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => saving = null);
    }
  }

  void _saveGroup(_SettingGroup g) {
    final values = <String, dynamic>{};
    for (final s in g.items) {
      if (!types.containsKey(s.key)) continue;
      values[s.key] = types[s.key] == 'bool' ? (flags[s.key] ?? false) : _ctl(s.key).text.trim().replaceAll(',', types[s.key] == 'number' ? '' : ',');
    }
    _save(g.title, '$_base/settings', {'settings': values});
  }

  Future<void> _uploadQr() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 95);
    if (f == null || !mounted) return;
    setState(() => saving = 'sell');
    try {
      final res = await context.read<AdminStore>().postForm('$_base/settings/rmb-sell-qr', {}, fileField: 'file', filePath: f.path);
      if (!mounted) return;
      showSnack(context, str(res['message'], 'Saved.'));
      _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => saving = null);
    }
  }

  void _saveSell() {
    _save('sell', '$_base/settings/rmb-sell', {
      'enabled': flags['sell_enabled'] ?? false,
      for (final k in _sellText) k: _ctl('sell_$k').text.trim(),
    });
  }

  Widget _input(String key, String label, {String? hint, bool number = false, bool long = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: _ctl(key),
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.multiline,
          maxLines: long ? 3 : 1,
          minLines: 1,
          decoration: InputDecoration(labelText: label, helperText: hint),
        ),
      );

  Widget _switch(String key, String label) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: flags[key] ?? false,
        onChanged: (v) => setState(() => flags[key] = v),
      );

  Widget _card(String title, String? note, List<Widget> children, VoidCallback onSave, String section) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            if (note != null) ...[const SizedBox(height: 4), Text(note, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary))],
            const SizedBox(height: 10),
            ...children,
            const SizedBox(height: 4),
            PrimaryButton(label: 'Save ${title.toLowerCase()}', loading: saving == section, onPressed: saving == null ? onSave : null),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('RMB Wallet settings')),
      body: loading
          ? const FullPageLoader()
          : error != null
              ? ErrorRetry(message: error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      const Text('API keys, SMS and email settings are changed in the RMB Wallet web admin.',
                          style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                      const SizedBox(height: 10),
                      for (final g in _settingGroups)
                        _card(
                          g.title,
                          g.note,
                          [
                            for (final s in g.items.where((s) => types.containsKey(s.key)))
                              types[s.key] == 'bool'
                                  ? _switch(s.key, s.label)
                                  : _input(s.key, s.label, hint: s.hint, number: types[s.key] == 'number', long: s.long),
                          ],
                          () => _saveGroup(g),
                          g.title,
                        ),
                      if (hasSell)
                        _card(
                          'Sell RMB',
                          'Customers send RMB to this Alipay and get GHS.',
                          [
                            _switch('sell_enabled', 'Sell RMB on'),
                            _input('sell_alipay_account_name', 'Alipay account name'),
                            _input('sell_alipay_account_id', 'Alipay ID / phone / email'),
                            _input('sell_rmb_to_ghs_rate', 'Sell rate (GHS per ¥1)', number: true),
                            _input('sell_min_rmb_amount', 'Minimum RMB amount', number: true),
                            _input('sell_instructions', 'Instructions for users', long: true),
                            if (_isUpload(str(sell['qr_image_path']))) _InlineImage('Alipay QR code customers pay to', str(sell['qr_image_path']), height: 220),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: saving == null ? _uploadQr : null,
                                icon: const Icon(Icons.qr_code_2),
                                label: Text(_isUpload(str(sell['qr_image_path'])) ? 'Change QR code picture' : 'Upload QR code picture'),
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          _saveSell,
                          'sell',
                        ),
                    ],
                  ),
                ),
    );
  }
}
