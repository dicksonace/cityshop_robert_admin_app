import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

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

/// Shows an uploaded image from RMB Wallet (ID card, payment proof, Alipay QR, receipt).
Future<void> _showFile(BuildContext context, String title, String path) async {
  showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<Map<String, dynamic>>(
        future: ctx.read<AdminStore>().getJson('$_base/file', query: {'path': path}),
        builder: (ctx, snap) {
          Widget body;
          if (snap.connectionState != ConnectionState.done) {
            body = const SizedBox(height: 260, child: Center(child: CircularProgressIndicator()));
          } else if (snap.hasError) {
            final msg = snap.error is ApiException ? (snap.error as ApiException).message : 'Could not load the file.';
            body = SizedBox(height: 160, child: Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(msg, textAlign: TextAlign.center))));
          } else if (str(snap.data?['mime']) == 'application/pdf') {
            body = const SizedBox(height: 160, child: Center(child: Text('This file is a PDF. Open it in the RMB Wallet web admin.')));
          } else {
            final bytes = base64Decode(str(snap.data?['data']));
            body = InteractiveViewer(
              maxScale: 5,
              child: Image.memory(bytes, fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(24), child: Text('This file is not a valid image.'))),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: const Text('Pinch to zoom'),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(ctx).pop()),
              ),
              Flexible(child: body),
            ],
          );
        },
      ),
    ),
  );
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final data = await context.read<AdminStore>().getJson('$_base/stats');
      if (!mounted) return;
      setState(() {
        stats = asMap(data['stats']);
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

  Future<void> _open(String route) async {
    await context.push(route);
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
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
                  if (error == null)
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.6,
                      children: [
                        _Tile('Users to approve', '${asInt(stats['users_pending'])}', '${asInt(stats['users_total'])} users',
                            () => _open('/rmb-wallet/users?status=pending')),
                        _Tile('Deposits to approve', '${asInt(stats['deposits_pending'])}', '${money.format(asDouble(stats['deposits_today_ghs']))} today',
                            () => _open('/rmb-wallet/deposits?status=pending')),
                        _Tile('Transfers open', '${asInt(stats['transfers_open'])}', '${asInt(stats['transfers_pending'])} new',
                            () => _open('/rmb-wallet/transfers?status=open')),
                        _Tile('Withdrawals open', '${asInt(stats['withdrawals_open'])}', 'GHS to MoMo', () => _open('/rmb-wallet/withdrawals?status=open')),
                        _Tile('USDT withdrawals', '${asInt(stats['usdt_withdrawals_open'])}', 'open', () => _open('/rmb-wallet/usdt-withdrawals?status=open')),
                        _Tile('Sell RMB open', '${asInt(stats['rmb_sells_open'])}', 'requests', () => _open('/rmb-wallet/rmb-sells?status=open')),
                        _Tile('Balances held', money.format(asDouble(stats['balances_ghs'])), '¥ ${asDouble(stats['balances_rmb']).toStringAsFixed(2)} RMB',
                            () => _open('/rmb-wallet/transactions')),
                      ],
                    ),
                  const SizedBox(height: 12),
                  _nav(Icons.how_to_reg_outlined, 'User approval', '/rmb-wallet/users?status=pending'),
                  _nav(Icons.account_balance_wallet_outlined, 'Deposit approval', '/rmb-wallet/deposits?status=pending'),
                  _nav(Icons.swap_horiz, 'Transfers (open)', '/rmb-wallet/transfers?status=open'),
                  _nav(Icons.history, 'Transfer history', '/rmb-wallet/transfers?status=history'),
                  _nav(Icons.outbox_outlined, 'Withdrawals (GHS to MoMo)', '/rmb-wallet/withdrawals?status=open'),
                  _nav(Icons.currency_bitcoin, 'USDT withdrawals', '/rmb-wallet/usdt-withdrawals?status=open'),
                  _nav(Icons.currency_yuan, 'Sell RMB requests', '/rmb-wallet/rmb-sells?status=open'),
                  _nav(Icons.receipt_long_outlined, 'All transactions', '/rmb-wallet/transactions'),
                  _nav(Icons.people_outline, 'All users', '/rmb-wallet/users?status=all'),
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
          onTap: () => _open(route),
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
              FittedBox(child: Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
              Text(hint, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
            ],
          ),
        ),
      ),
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
    'all': 'All',
    'deposit': 'Deposits',
    'transfer': 'Transfers',
    'withdrawal': 'Withdrawals',
    'conversion': 'Conversions',
  };
  return labels[o] ?? _label(o);
}

Widget _row({
  required String title,
  required String subtitle,
  required String amount,
  required String status,
  required VoidCallback? onTap,
}) {
  return Card(
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle),
      isThreeLine: true,
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (amount.isNotEmpty) Text(amount, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          StatusChip(status, color: _statusColor(status)),
        ],
      ),
      onTap: onTap,
    ),
  );
}

class RmbUsersScreen extends StatelessWidget {
  const RmbUsersScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'RMB Wallet users',
      path: '$_base/users',
      query: const {'per_page': 50},
      filters: const ['pending', 'verified', 'blocked', 'all'],
      initialFilter: status,
      filterLabelFor: _chip,
      searchHint: 'Name, phone, email, Ghana Card…',
      autoRefreshInterval: const Duration(seconds: 20),
      itemBuilder: (u, reload) => _row(
        title: str(u['name']),
        subtitle: '${str(u['telephone'])} · ${str(u['location'], '—')}\nJoined ${_when(u['created_at'])}',
        amount: money.format(asDouble(u['balance_ghs'])),
        status: _userStatus(u),
        onTap: () async {
          await context.push('/rmb-wallet/users/${asInt(u['id'])}');
          reload();
        },
      ),
    );
  }
}

class RmbDepositsScreen extends StatelessWidget {
  const RmbDepositsScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'RMB Wallet deposits',
      path: '$_base/deposits',
      query: const {'per_page': 50},
      filters: const ['pending', 'completed', 'rejected', 'all'],
      initialFilter: status,
      filterLabelFor: _chip,
      searchHint: 'Reference, MoMo ref, name, phone…',
      autoRefreshInterval: const Duration(seconds: 15),
      itemBuilder: (d, reload) => _row(
        title: str(d['user_name'], 'User #${asInt(d['user_id'])}'),
        subtitle: '${str(d['payment_method'], str(d['type']))} · ${str(d['reference'])}\n${_when(d['created_at'])}',
        amount: _amount(d['amount'], str(d['currency'], 'GHS')),
        status: str(d['status']),
        onTap: () async {
          await context.push('/rmb-wallet/deposits/${asInt(d['id'])}');
          reload();
        },
      ),
    );
  }
}

class RmbTransfersScreen extends StatelessWidget {
  const RmbTransfersScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: status == 'history' ? 'Transfer history' : 'RMB transfers',
      path: '$_base/transfers',
      query: const {'per_page': 50},
      filters: const ['open', 'history', 'completed', 'rejected', 'all'],
      initialFilter: status,
      filterLabelFor: _chip,
      searchHint: 'Recipient, Alipay account, name…',
      autoRefreshInterval: const Duration(seconds: 15),
      itemBuilder: (t, reload) => _row(
        title: str(t['user_name'], 'User #${asInt(t['user_id'])}'),
        subtitle: 'To ${str(t['recipient_name'], str(t['alipay_account'], 'Alipay QR'))} · #${asInt(t['id'])}\n${_when(t['created_at'])}',
        amount: _amount(t['amount_rmb'], 'RMB'),
        status: str(t['status']),
        onTap: () async {
          await context.push('/rmb-wallet/transfers/${asInt(t['id'])}');
          reload();
        },
      ),
    );
  }
}

class RmbWithdrawalsScreen extends StatelessWidget {
  const RmbWithdrawalsScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'RMB Wallet withdrawals',
      path: '$_base/withdrawals',
      query: const {'per_page': 50},
      filters: const ['open', 'history', 'all'],
      initialFilter: status,
      filterLabelFor: _chip,
      searchHint: 'MoMo number, name…',
      autoRefreshInterval: const Duration(seconds: 15),
      itemBuilder: (w, reload) => _row(
        title: str(w['user_name'], 'User #${asInt(w['user_id'])}'),
        subtitle: '${str(w['mobile_money_network'])} ${str(w['mobile_money_number'])} · ${str(w['account_name'])}\n${_when(w['created_at'])}',
        amount: money.format(asDouble(w['amount_ghs'])),
        status: str(w['status']),
        onTap: () async {
          await context.push('/rmb-wallet/withdrawals/${asInt(w['id'])}');
          reload();
        },
      ),
    );
  }
}

class RmbUsdtWithdrawalsScreen extends StatelessWidget {
  const RmbUsdtWithdrawalsScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'USDT withdrawals',
      path: '$_base/usdt-withdrawals',
      query: const {'per_page': 50},
      filters: const ['open', 'history', 'all'],
      initialFilter: status,
      filterLabelFor: _chip,
      searchHint: 'Wallet address, name, phone…',
      autoRefreshInterval: const Duration(seconds: 15),
      itemBuilder: (w, reload) {
        final address = str(w['wallet_address']);
        final short = address.length > 14 ? '${address.substring(0, 6)}…${address.substring(address.length - 6)}' : address;
        return _row(
          title: str(w['user_name'], 'User #${asInt(w['user_id'])}'),
          subtitle: '${str(w['network'], 'USDT')} $short · #${asInt(w['id'])}\n${_when(w['created_at'])}',
          amount: _amount(w['amount_usdt'], 'USDT'),
          status: str(w['status']),
          onTap: () async {
            await context.push('/rmb-wallet/usdt-withdrawals/${asInt(w['id'])}');
            reload();
          },
        );
      },
    );
  }
}

class RmbSellsScreen extends StatelessWidget {
  const RmbSellsScreen({super.key, this.status});

  final String? status;

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'Sell RMB requests',
      path: '$_base/rmb-sells',
      query: const {'per_page': 50},
      filters: const ['open', 'history', 'all'],
      initialFilter: status,
      filterLabelFor: _chip,
      searchHint: 'Name, phone, email…',
      autoRefreshInterval: const Duration(seconds: 15),
      itemBuilder: (r, reload) {
        final rmb = r['amount_rmb'] ?? r['rmb_amount'];
        return _row(
          title: str(r['user_name'], 'User #${asInt(r['user_id'])}'),
          subtitle: '#${asInt(r['id'])} · ${str(r['payout_method'], str(r['method'], 'Sell RMB'))}\n${_when(r['created_at'])}',
          amount: rmb == null ? '' : _amount(rmb, 'RMB'),
          status: str(r['status']),
          onTap: () async {
            await context.push('/rmb-wallet/rmb-sells/${asInt(r['id'])}');
            reload();
          },
        );
      },
    );
  }
}

class RmbTransactionsScreen extends StatelessWidget {
  const RmbTransactionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'RMB Wallet transactions',
      path: '$_base/transactions',
      query: const {'per_page': 50},
      filters: const ['all', 'deposit', 'transfer', 'withdrawal', 'conversion'],
      filterLabelFor: _chip,
      searchHint: 'Reference, description, name…',
      autoRefreshInterval: const Duration(seconds: 30),
      itemBuilder: (t, reload) {
        final amount = asDouble(t['amount']);
        return Card(
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text(str(t['description'], _label(str(t['type']))), maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${str(t['user_name'], 'User #${asInt(t['user_id'])}')} · ${_label(str(t['type']))}\n${str(t['reference'])} · ${_when(t['created_at'])}'),
            isThreeLine: true,
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_amount(t['amount'], str(t['currency'], 'GHS')),
                    style: TextStyle(fontWeight: FontWeight.w800, color: amount < 0 ? AppColors.danger : AppColors.emerald)),
                const SizedBox(height: 4),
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

// ============================================================ Detail (shared)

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
  const _UserCard(this.user);

  final Map<String, dynamic> user;

  @override
  Widget build(BuildContext context) {
    if (user.isEmpty) return const SizedBox.shrink();
    return Card(
      elevation: 0,
      child: ListTile(
        leading: const Icon(Icons.person_outline),
        title: Text(str(user['name'])),
        subtitle: Text('${str(user['telephone'])} · ${str(user['email'])}\n'
            'GHS ${money.format(asDouble(user['balance_ghs']))} · RMB ¥ ${(asDouble(user['balance_rmb_ghs']) + asDouble(user['balance_rmb_usdt']) + asDouble(user['balance_rmb'])).toStringAsFixed(2)}'),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/rmb-wallet/users/${asInt(user['id'])}'),
      ),
    );
  }
}

/// Loads /{resource}/{id}, shows a header, the customer, every field, and action buttons.
class RmbRecordScreen extends StatefulWidget {
  const RmbRecordScreen({super.key, required this.resource, required this.id});

  final String resource;
  final int id;

  @override
  State<RmbRecordScreen> createState() => _RmbRecordScreenState();
}

class _RmbRecordScreenState extends State<RmbRecordScreen> {
  bool loading = true;
  bool busy = false;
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

  Map<String, dynamic> get record => asMap(data[_recordKey[widget.resource]]);
  Map<String, dynamic> get user => widget.resource == 'users' ? {} : asMap(data['user']);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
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

  /// After a user is rejected RMB Wallet deletes the account, so leave the screen instead of reloading.
  Future<void> _act(String action, [Map<String, dynamic>? body, bool leave = false]) async {
    setState(() => busy = true);
    final ok = await _run(context, '$_base/${widget.resource}/${widget.id}/$action', body);
    if (!mounted) return;
    setState(() => busy = false);
    if (!ok) return;
    if (leave) {
      context.pop();
    } else {
      _load();
    }
  }

  Future<void> _ask(String action, {required String title, required String label, String? hint, String field = 'note', String button = 'Submit', bool leave = false}) async {
    final text = await promptText(context, title: title, label: label, action: button, hint: hint);
    if (text != null && text.trim().isNotEmpty) _act(action, {field: text.trim()}, leave);
  }

  Future<void> _confirm(String action, {required String title, required String body, String button = 'Confirm'}) async {
    if (await confirmAction(context, title: title, body: body, action: button)) _act(action);
  }

  /// An action with inputs and maybe a screenshot (sent as an upload when one is attached).
  Future<void> _form(
    String action, {
    required String title,
    String? body,
    List<_Field> fields = const [],
    String? fileLabel,
    bool fileRequired = false,
    required String button,
    bool danger = false,
  }) async {
    final r = await _actionForm(context,
        title: title, body: body, fields: fields, fileLabel: fileLabel, fileRequired: fileRequired, button: button, danger: danger);
    if (r == null || !mounted) return;
    setState(() => busy = true);
    final store = context.read<AdminStore>();
    final path = '$_base/${widget.resource}/${widget.id}/$action';
    try {
      final res = r.filePath == null
          ? await store.postJson(path, data: r.fields)
          : await store.postForm(path, r.fields, fileField: 'file', filePath: r.filePath);
      if (!mounted) return;
      showSnack(context, str(res['message'], 'Done.'));
      _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String get _title {
    final r = record;
    switch (widget.resource) {
      case 'users':
        return str(r['name'], 'User');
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
          : error != null
              ? ErrorRetry(message: error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      ..._header(),
                      if (user.isNotEmpty) ...[const SizedBox(height: 12), _UserCard(user)],
                      ..._files(),
                      const SizedBox(height: 16),
                      ..._actions(),
                      const SizedBox(height: 16),
                      const Text('All details', style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      _AllDetails(record: record),
                      if (widget.resource == 'users') ..._userTransactions(),
                    ],
                  ),
                ),
    );
  }

  List<Widget> _header() {
    final r = record;
    String status;
    String big;
    String sub;
    switch (widget.resource) {
      case 'users':
        status = _userStatus(r);
        big = money.format(asDouble(r['balance_ghs']));
        sub = 'RMB ¥ ${(asDouble(r['balance_rmb_ghs']) + asDouble(r['balance_rmb_usdt']) + asDouble(r['balance_rmb'])).toStringAsFixed(2)}'
            '${r['balance_usdt'] != null ? ' · USDT \$ ${asDouble(r['balance_usdt']).toStringAsFixed(2)}' : ''}\n'
            '${str(r['telephone'])} · ${str(r['email'])}\nJoined ${_when(r['created_at'])}'
            '${str(r['totp_enabled_at']).isNotEmpty ? '\nGoogle Authenticator: on' : ''}';
        break;
      case 'deposits':
        status = str(r['status']);
        big = _amount(r['amount'], str(r['currency'], 'GHS'));
        sub = '${str(r['payment_method'], str(r['type']))} · Ref ${str(r['payment_reference'], str(r['reference']))}\n${_when(r['created_at'])}';
        break;
      case 'transfers':
        status = str(r['status']);
        big = _amount(r['amount_rmb'], 'RMB');
        sub = 'To ${str(r['recipient_name'], '—')} · Alipay ${str(r['alipay_account'], '—')}\n${_when(r['created_at'])}';
        break;
      case 'withdrawals':
        status = str(r['status']);
        big = money.format(asDouble(r['amount_ghs']));
        sub = '${str(r['mobile_money_network'])} ${str(r['mobile_money_number'])}\n${str(r['account_name'])} · ${_when(r['created_at'])}';
        break;
      case 'usdt-withdrawals':
        status = str(r['status']);
        big = _amount(r['amount_usdt'], 'USDT');
        sub = '${str(r['network'], 'USDT')} · ${str(r['wallet_address'])}\n${_when(r['created_at'])}';
        break;
      default:
        status = str(r['status']);
        final rmb = r['amount_rmb'] ?? r['rmb_amount'];
        big = rmb == null ? '#${widget.id}' : _amount(rmb, 'RMB');
        sub = _when(r['created_at']);
    }
    return [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(big, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
            StatusChip(status, color: _statusColor(status)),
          ]),
          const SizedBox(height: 6),
          Text(sub, style: const TextStyle(color: AppColors.textSecondary, height: 1.4)),
          if (str(r['admin_note']).isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Admin note: ${str(r['admin_note'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
          if (str(r['notes']).isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('Customer note: ${str(r['notes'])}'),
          ],
        ]),
      ),
    ];
  }

  /// Buttons for the pictures admins need to check (ID cards, payment proof, Alipay QR, receipts).
  List<Widget> _files() {
    const names = {
      'id_card_front_path': 'ID card (front)',
      'id_card_back_path': 'ID card (back)',
      'payment_proof': 'Payment proof',
      'alipay_qr_code': 'Alipay QR code',
      'receipt_path': 'Receipt',
      'evidence_path': 'Receipt',
      'payout_proof_path': 'Payout proof',
    };
    final r = record;
    String nameFor(MapEntry<String, String> e) =>
        (e.key == 'receipt_path' || e.key == 'evidence_path') && str(r['status']) == 'rejected' ? 'Rejection evidence' : e.value;
    final found = names.entries.where((e) => _isUpload(str(r[e.key]))).toList();
    if (found.isEmpty) return [];
    return [
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: found
            .map((e) => OutlinedButton.icon(
                  onPressed: () => _showFile(context, nameFor(e), str(r[e.key])),
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: Text(nameFor(e)),
                ))
            .toList(),
      ),
    ];
  }

  Widget _danger(String label, VoidCallback onPressed) => TextButton(
        style: TextButton.styleFrom(foregroundColor: AppColors.danger),
        onPressed: busy ? null : onPressed,
        child: Text(label),
      );

  List<Widget> _actions() {
    final r = record;
    final status = str(r['status']);
    switch (widget.resource) {
      case 'users':
        final verified = asInt(r['is_verified']);
        final blocked = asInt(r['is_blocked']) == 1;
        return [
          if (verified == 0) ...[
            PrimaryButton(
              label: 'Approve user',
              loading: busy,
              onPressed: () => _confirm('approve', title: 'Approve ${str(r['name'])}?', body: 'They can use their wallet straight away and get an email.', button: 'Approve'),
            ),
            const SizedBox(height: 8),
            _danger('Reject and delete registration', () {
              _ask('reject',
                  title: 'Reject ${str(r['name'])}',
                  label: 'Reason (emailed to them)',
                  hint: 'Their account and ID pictures are deleted, like in the web admin.',
                  field: 'reason',
                  button: 'Reject & delete',
                  leave: true);
            }),
          ],
          if (verified == 1)
            blocked
                ? OutlinedButton.icon(
                    onPressed: busy ? null : () => _confirm('unblock', title: 'Unblock ${str(r['name'])}?', body: 'They can sign in and use their wallet again.', button: 'Unblock'),
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Unblock user'))
                : _danger('Block user', () => _ask('block', title: 'Block ${str(r['name'])}', label: 'Reason', field: 'reason', button: 'Block')),
          if (verified != 2) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () => _form('funds',
                      title: 'Add or remove funds',
                      body: 'Like Add Funds in the web admin. Use a minus amount (for example -50) to remove funds.',
                      fields: const [
                        _Field('currency', 'Wallet', options: {
                          'GHS': 'GHS wallet',
                          'RMB': 'RMB wallet (bought with GHS)',
                          'RMB_USDT': 'RMB wallet (bought with USDT)',
                          'USDT': 'USDT wallet',
                        }),
                        _Field('amount', 'Amount', required: true, number: true, hint: 'e.g. 50 or -50'),
                        _Field('reason', 'Reason', required: true),
                      ],
                      button: 'Save'),
              icon: const Icon(Icons.account_balance_wallet_outlined),
              label: const Text('Add / remove funds'),
            ),
          ],
          if (str(r['totp_enabled_at']).isNotEmpty) ...[
            const SizedBox(height: 8),
            _danger(
                'Turn off Google Authenticator',
                () => _confirm('authoff',
                    title: 'Turn off Google Authenticator?',
                    body: 'Only after checking it is really ${str(r['name'], 'the customer')} (for example they lost their phone). '
                        'They sign in with their password and can set it up again in their wallet.',
                    button: 'Turn off')),
          ],
        ];
      case 'deposits':
        if (status != 'pending') return [];
        final amount = _amount(r['amount'], str(r['currency'], 'GHS'));
        return [
          PrimaryButton(
            label: 'Approve $amount',
            loading: busy,
            onPressed: () => _confirm('approve', title: 'Approve deposit?', body: '$amount is credited to ${str(user['name'], 'the user')} and they get an email / SMS.', button: 'Approve'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: busy
                ? null
                : () async {
                    final v = await promptText(context, title: 'Change amount', label: 'Amount actually received', action: 'Save', initial: asDouble(r['amount']).toStringAsFixed(2));
                    final n = double.tryParse((v ?? '').replaceAll(',', ''));
                    if (n != null && n > 0) _act('amount', {'amount': n});
                  },
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Change amount'),
          ),
          const SizedBox(height: 8),
          _danger('Reject deposit', () => _ask('reject', title: 'Reject deposit', label: 'Reason (sent to the user)', button: 'Reject')),
        ];
      case 'transfers':
        if (status != 'pending' && status != 'processing') return [];
        return [
          if (status == 'pending') ...[
            OutlinedButton.icon(onPressed: busy ? null : () => _act('processing'), icon: const Icon(Icons.play_arrow), label: const Text('Mark processing')),
            const SizedBox(height: 8),
          ],
          PrimaryButton(
            label: 'Mark completed (sent)',
            loading: busy,
            onPressed: () => _form('complete',
                title: 'Transfer sent?',
                body: '${_amount(r['amount_rmb'], 'RMB')} sent to ${str(r['recipient_name'], 'the recipient')}. The user gets an email / SMS.',
                fields: const [_Field('note', 'Note to the customer (optional)')],
                fileLabel: 'Attach payment receipt (Alipay screenshot)',
                button: 'Mark completed'),
          ),
          const SizedBox(height: 8),
          _danger(
              'Reject transfer',
              () => _form('reject',
                  title: 'Reject transfer',
                  fields: const [_Field('note', 'Reason (sent to the user)', required: true)],
                  fileLabel: 'Attach evidence (optional)',
                  button: 'Reject',
                  danger: true)),
        ];
      case 'withdrawals':
        if (status != 'pending' && status != 'processing') return [];
        return [
          PrimaryButton(
            label: 'Mark paid',
            loading: busy,
            onPressed: () => _form('complete',
                title: 'Mark ${money.format(asDouble(r['amount_ghs']))} paid',
                body: 'To ${str(r['mobile_money_network'])} ${str(r['mobile_money_number'])} (${str(r['account_name'])}).',
                fields: const [_Field('reference', 'MoMo transaction reference', required: true)],
                fileLabel: 'Attach MoMo receipt (optional)',
                button: 'Mark paid'),
          ),
          const SizedBox(height: 8),
          _danger(
              'Reject withdrawal',
              () => _form('reject',
                  title: 'Reject withdrawal',
                  fields: const [_Field('reason', 'Reason (sent to the user)', required: true)],
                  fileLabel: 'Attach evidence (optional)',
                  button: 'Reject',
                  danger: true)),
        ];
      case 'usdt-withdrawals':
        if (status != 'pending' && status != 'processing') return [];
        final address = str(r['wallet_address']);
        return [
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: address));
              if (mounted) showSnack(context, 'Wallet address copied.');
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copy wallet address'),
          ),
          const SizedBox(height: 8),
          if (status == 'pending') ...[
            OutlinedButton.icon(onPressed: busy ? null : () => _act('processing'), icon: const Icon(Icons.play_arrow), label: const Text('Mark processing')),
            const SizedBox(height: 8),
          ],
          PrimaryButton(
            label: 'Mark sent',
            loading: busy,
            onPressed: () => _form('complete',
                title: 'USDT sent?',
                body: '${_amount(r['amount_usdt'], 'USDT')} to ${str(r['network'], 'USDT')} $address. The customer is told.',
                fields: const [_Field('tx_hash', 'Transaction hash (TxID)', required: true)],
                fileLabel: 'Attach screenshot (optional)',
                button: 'Mark sent'),
          ),
          const SizedBox(height: 8),
          _danger(
              'Reject withdrawal',
              () => _form('reject',
                  title: 'Reject USDT withdrawal',
                  body: 'RMB Wallet refunds the USDT to their wallet, like in the web admin.',
                  fields: const [_Field('reason', 'Reason (sent to the user)', required: true)],
                  button: 'Reject',
                  danger: true)),
        ];
      default: // rmb-sells
        final hasProof = _isUpload(str(r['payout_proof_path']));
        final proofButton = OutlinedButton.icon(
          onPressed: busy
              ? null
              : () => _form('proof',
                  title: hasProof ? 'Replace payout proof' : 'Add payout proof',
                  body: 'The customer sees it in their history.',
                  fileLabel: 'Attach payout screenshot',
                  fileRequired: true,
                  button: 'Save proof'),
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: Text(hasProof ? 'Replace payout proof' : 'Add payout proof'),
        );
        if (status == 'completed') return [proofButton];
        if (status != 'pending' && status != 'processing') return [];
        return [
          if (status == 'pending') ...[
            OutlinedButton.icon(onPressed: busy ? null : () => _act('processing'), icon: const Icon(Icons.play_arrow), label: const Text('Mark processing')),
            const SizedBox(height: 8),
          ],
          PrimaryButton(
            label: 'Mark completed (paid out)',
            loading: busy,
            onPressed: () => _form('complete',
                title: 'Paid out?',
                body: 'Marks this Sell RMB request completed, like in the web admin.',
                fields: const [_Field('note', 'Note to the customer (optional)')],
                fileLabel: hasProof ? 'Replace payout screenshot (optional)' : 'Attach payout screenshot (optional)',
                button: 'Mark completed'),
          ),
          if (status == 'processing') ...[const SizedBox(height: 8), proofButton],
          const SizedBox(height: 8),
          _danger('Reject request', () => _ask('reject', title: 'Reject Sell RMB request', label: 'Reason (sent to the user)', button: 'Reject')),
        ];
    }
  }

  List<Widget> _userTransactions() {
    final txs = asMaps(data['transactions']);
    if (txs.isEmpty) return [];
    return [
      const SizedBox(height: 16),
      const Text('Latest transactions', style: TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      ...txs.map((t) => Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 6),
            child: ListTile(
              dense: true,
              title: Text(str(t['description'], _label(str(t['type']))), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${str(t['reference'])} · ${_when(t['created_at'])}'),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(_amount(t['amount'], str(t['currency'], 'GHS')), style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(str(t['status']), style: TextStyle(fontSize: 11, color: _statusColor(str(t['status'])))),
                ],
              ),
              onTap: () => _showRecord(context, 'Transaction #${asInt(t['id'])}', t),
            ),
          )),
    ];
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
  _SettingGroup('Manual payment (MoMo)', [
    _Setting('manual_payment_enabled', 'Manual payment on'),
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
                          'Customers send RMB to this Alipay and get GHS. The Alipay QR picture is changed in the web admin.',
                          [
                            _switch('sell_enabled', 'Sell RMB on'),
                            _input('sell_alipay_account_name', 'Alipay account name'),
                            _input('sell_alipay_account_id', 'Alipay ID / phone / email'),
                            _input('sell_rmb_to_ghs_rate', 'Sell rate (GHS per ¥1)', number: true),
                            _input('sell_min_rmb_amount', 'Minimum RMB amount', number: true),
                            _input('sell_instructions', 'Instructions for users', long: true),
                            if (_isUpload(str(sell['qr_image_path'])))
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: () => _showFile(context, 'Alipay QR code', str(sell['qr_image_path'])),
                                  icon: const Icon(Icons.qr_code_2),
                                  label: const Text('View Alipay QR code'),
                                ),
                              ),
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
