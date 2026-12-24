import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../store/admin_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'extra_screens.dart';

/// FRPGH (frpgh.com) admin. Customers, wallets, orders and payment settings live on frpgh.com;
/// CityUnlock proxies them at /admin/frpgh/* (signed server-to-server).

const _frpghBlue = Color(0xFF0284C7);

Color _statusColor(String status) {
  switch (status) {
    case 'completed':
    case 'approved':
    case 'active':
      return AppColors.emerald;
    case 'processing':
      return AppColors.blue;
    case 'failed':
    case 'rejected':
    case 'blocked':
      return AppColors.danger;
    case 'cancelled':
      return AppColors.textSecondary;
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
  return '${d.day} ${months[d.month - 1]}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

const _sourceLabels = {
  'junipay': 'Junipay MoMo',
  'paystack': 'Paystack',
  'flutterwave': 'Flutterwave',
  'manual': 'Manual MoMo',
  'order': 'Order',
  'refund': 'Refund',
  'admin': 'Admin adjust',
};

/// Run an FRPGH action, show the server message, and report success.
Future<bool> _run(BuildContext context, Future<Map<String, dynamic>> Function(AdminStore s) call) async {
  try {
    final res = await call(context.read<AdminStore>());
    if (context.mounted) showSnack(context, str(res['message'], 'Done.'));
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

/// Opens the customer's MoMo payment screenshot (fetched through CityUnlock).
Future<void> _showProof(BuildContext context, int id) async {
  showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<Map<String, dynamic>>(
        future: ctx.read<AdminStore>().getJson('/admin/frpgh/funding/$id/proof'),
        builder: (ctx, snap) {
          Widget body;
          if (snap.connectionState != ConnectionState.done) {
            body = const SizedBox(height: 260, child: Center(child: CircularProgressIndicator()));
          } else if (snap.hasError) {
            final msg = snap.error is ApiException ? (snap.error as ApiException).message : 'Could not load the screenshot.';
            body = SizedBox(height: 160, child: Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(msg, textAlign: TextAlign.center))));
          } else {
            final bytes = base64Decode(str(snap.data?['data']));
            body = InteractiveViewer(
              maxScale: 5,
              child: Image.memory(bytes, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(24), child: Text('This file is not a valid image.'))),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('Payment screenshot', style: TextStyle(fontWeight: FontWeight.w800)),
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

class FrpghHomeScreen extends StatefulWidget {
  const FrpghHomeScreen({super.key});

  @override
  State<FrpghHomeScreen> createState() => _FrpghHomeScreenState();
}

class _FrpghHomeScreenState extends State<FrpghHomeScreen> {
  bool loading = true;
  String? error;
  Map<String, dynamic> stats = {};
  Map<String, dynamic> catalog = {};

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
      final data = await context.read<AdminStore>().getJson('/admin/frpgh/stats');
      if (!mounted) return;
      setState(() {
        stats = asMap(data['stats']);
        catalog = asMap(data['catalog']);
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

  @override
  Widget build(BuildContext context) {
    final counts = asMap(catalog['counts']);
    final methods = asMap(stats['payment_methods']);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('FRPGH')),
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
                      child: Text("Can't reach FRPGH: $error", style: const TextStyle(color: Color(0xFF92400E))),
                    ),
                  if (error == null) ...[
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.6,
                      children: [
                        _Tile('Orders to handle', '${asInt(stats['orders_pending']) + asInt(stats['orders_processing'])}',
                            '${asInt(stats['orders_pending'])} new', () => context.push('/frpgh/orders')),
                        _Tile('MoMo requests', '${asInt(stats['funding_pending'])}', 'awaiting approval',
                            () => context.push('/frpgh/funding')),
                        _Tile('Sales today', money.format(asDouble(stats['sales_today_ghs'])), '${asInt(stats['orders_today'])} orders',
                            () => context.push('/frpgh/orders')),
                        _Tile('Deposits today', money.format(asDouble(stats['deposits_today_ghs'])), 'all methods',
                            () => context.push('/frpgh/payments')),
                        _Tile('Customers', '${asInt(stats['users_total'])}', '+${asInt(stats['users_today'])} today',
                            () => context.push('/frpgh/users')),
                        _Tile('Balances held', money.format(asDouble(stats['wallet_liability_ghs'])), 'owed to customers',
                            () => context.push('/frpgh/payments')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: methods.entries
                          .map((e) => StatusChip(
                                '${_sourceLabels[e.key] ?? e.key} ${e.value == true ? '✓' : 'off'}',
                                color: e.value == true ? AppColors.emerald : AppColors.textMuted,
                              ))
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  _nav(Icons.list_alt_outlined, 'Orders', '/frpgh/orders'),
                  _nav(Icons.payments_outlined, 'MoMo funding requests', '/frpgh/funding'),
                  _nav(Icons.people_outline, 'Customers', '/frpgh/users'),
                  _nav(Icons.receipt_long_outlined, 'Transactions', '/frpgh/payments'),
                  _nav(Icons.storefront_outlined, 'Services on FRPGH (${asInt(counts['shown'])}/${asInt(counts['total'])})', '/frpgh/catalog'),
                  _nav(Icons.tune, 'Payments & SMS settings', '/frpgh/settings'),
                ],
              ),
            ),
    );
  }

  Widget _nav(IconData icon, String label, String route) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        elevation: 0,
        child: ListTile(
          leading: Icon(icon, color: _frpghBlue),
          title: Text(label),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await context.push(route);
            if (mounted) _load();
          },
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

// ============================================================ Orders

class FrpghOrdersScreen extends StatelessWidget {
  const FrpghOrdersScreen({super.key, this.status});

  /// Tab to open on, e.g. 'processing' (from the Home tile).
  final String? status;

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'FRPGH orders',
      path: '/admin/frpgh/orders',
      query: const {'per_page': 50},
      filters: const ['pending', 'processing', 'completed', 'failed', 'cancelled', 'all'],
      initialFilter: status,
      filterLabelFor: (o) => o == 'pending' ? 'New' : (o == 'all' ? 'All' : '${o[0].toUpperCase()}${o.substring(1)}'),
      searchHint: 'Reference, service, email, IMEI…',
      autoRefreshInterval: const Duration(seconds: 15),
      itemBuilder: (o, reload) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          title: Text(str(o['service_name']), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${str(o['reference'])} · ${str(o['user_name'])}\n${_when(o['created_at'])}'),
          isThreeLine: true,
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(money.format(asDouble(o['total_ghs'])), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              StatusChip(str(o['status']), color: _statusColor(str(o['status']))),
            ],
          ),
          onTap: () async {
            await context.push('/frpgh/orders/${asInt(o['id'])}');
            reload();
          },
        ),
      ),
    );
  }
}

class FrpghOrderDetailScreen extends StatefulWidget {
  const FrpghOrderDetailScreen({super.key, required this.id});

  final int id;

  @override
  State<FrpghOrderDetailScreen> createState() => _FrpghOrderDetailScreenState();
}

class _FrpghOrderDetailScreenState extends State<FrpghOrderDetailScreen> {
  bool loading = true;
  bool busy = false;
  String? error;
  Map<String, dynamic> order = {};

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
      final data = await context.read<AdminStore>().getJson('/admin/frpgh/orders/${widget.id}');
      if (!mounted) return;
      setState(() {
        order = asMap(data['order']);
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

  Future<void> _act(String action, [Map<String, dynamic>? body]) async {
    setState(() => busy = true);
    final ok = await _run(context, (s) => s.postJson('/admin/frpgh/orders/${widget.id}/$action', data: body ?? {}));
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) _load();
  }

  @override
  Widget build(BuildContext context) {
    final status = str(order['status']);
    final open = status == 'pending' || status == 'processing';
    final fields = asMap(order['fields']);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(str(order['reference'], 'Order'))),
      body: loading
          ? const FullPageLoader()
          : error != null
              ? ErrorRetry(message: error!, onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    Row(children: [
                      Expanded(child: Text(str(order['service_name']), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900))),
                      StatusChip(status, color: _statusColor(status)),
                    ]),
                    const SizedBox(height: 4),
                    Text('${money.format(asDouble(order['total_ghs']))} · qty ${asInt(order['quantity'])} · ${_when(order['created_at'])}',
                        style: const TextStyle(color: AppColors.textSecondary)),
                    const SizedBox(height: 16),
                    const Text('Details from customer', style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Card(
                      elevation: 0,
                      child: Column(
                        children: fields.isEmpty
                            ? [const ListTile(title: Text('No fields'))]
                            : fields.entries.map((e) {
                                final f = asMap(e.value);
                                final value = str(f['value']);
                                return ListTile(
                                  dense: true,
                                  title: Text(str(f['label'], e.key), style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                                  subtitle: SelectableText(value.isEmpty ? '—' : value,
                                      style: const TextStyle(fontFamily: 'monospace', fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                                  trailing: value.isEmpty ? null : IconButton(icon: const Icon(Icons.copy, size: 18), onPressed: () => copyText(context, value)),
                                );
                              }).toList(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      elevation: 0,
                      child: ListTile(
                        leading: const Icon(Icons.person_outline),
                        title: Text(str(order['user_name'])),
                        subtitle: Text('${str(order['user_email'])}\n${str(order['user_phone'], 'No phone')}'),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/frpgh/users/${asInt(order['user_id'])}'),
                      ),
                    ),
                    if (!open) ...[
                      const SizedBox(height: 12),
                      Card(
                        elevation: 0,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(status == 'completed' ? 'Result sent' : 'Reason', style: const TextStyle(fontWeight: FontWeight.w800)),
                            const SizedBox(height: 6),
                            SelectableText(str(order['admin_result_note'], str(order['failure_reason'], '—'))),
                            if (asInt(order['refunded']) == 1)
                              const Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Text('Refunded to wallet', style: TextStyle(color: AppColors.emerald, fontWeight: FontWeight.w700)),
                              ),
                            const SizedBox(height: 6),
                            Text('Handled by ${str(order['handled_by'], '—')}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          ]),
                        ),
                      ),
                    ],
                    if (open) ...[
                      const SizedBox(height: 16),
                      if (status == 'pending')
                        OutlinedButton.icon(
                          onPressed: busy ? null : () => _act('processing'),
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Start processing'),
                        ),
                      const SizedBox(height: 8),
                      PrimaryButton(
                        label: 'Complete with result',
                        loading: busy,
                        onPressed: () async {
                          final result = await promptText(context,
                              title: 'Complete order', label: 'Result / unlock code', action: 'Mark completed', hint: 'Sent to the customer');
                          if (result != null) _act('complete', {'result': result});
                        },
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                        onPressed: busy
                            ? null
                            : () async {
                                final reason = await promptText(context,
                                    title: 'Reject & refund ${money.format(asDouble(order['total_ghs']))}',
                                    label: 'Reason for the customer',
                                    action: 'Reject & refund');
                                if (reason != null) _act('reject', {'reason': reason});
                              },
                        child: const Text('Reject & refund'),
                      ),
                    ],
                  ],
                ),
    );
  }
}

// ============================================================ Manual MoMo funding

class FrpghFundingScreen extends StatelessWidget {
  const FrpghFundingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'FRPGH MoMo funding',
      path: '/admin/frpgh/funding',
      query: const {'per_page': 50},
      filters: const ['pending', 'approved', 'rejected', 'all'],
      filterLabelFor: (o) => '${o[0].toUpperCase()}${o.substring(1)}',
      searchHint: 'Txn ID, name, phone…',
      autoRefreshInterval: const Duration(seconds: 20),
      itemBuilder: (r, reload) {
        final status = str(r['status']);
        return Card(
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text(money.format(asDouble(r['amount_ghs'])), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
                  StatusChip(status, color: _statusColor(status)),
                ]),
                Text('${str(r['user_name'])} · ${str(r['user_phone'], str(r['user_email']))}'),
                InkWell(
                  onTap: () => copyText(context, str(r['reference']), label: 'Transaction ID copied'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text('Txn: ${str(r['reference'])}  ⧉', style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700)),
                  ),
                ),
                if (str(r['proof_note']).isNotEmpty) Text('Note: ${str(r['proof_note'])}', style: const TextStyle(color: AppColors.textSecondary)),
                if (r['has_proof'] == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: OutlinedButton.icon(
                      onPressed: () => _showProof(context, asInt(r['id'])),
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: const Text('View payment screenshot'),
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text('No screenshot attached', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  ),
                Text(
                  '${_when(r['created_at'])}${str(r['handled_by']).isNotEmpty ? ' · ${str(r['handled_by'])}' : ''}${str(r['admin_note']).isNotEmpty ? ' · ${str(r['admin_note'])}' : ''}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                if (status == 'pending') ...[
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () async {
                          final amount = await promptText(
                            context,
                            title: 'Approve — check your MoMo statement first',
                            label: 'Amount to credit (GH₵)',
                            action: 'Credit wallet',
                            initial: asDouble(r['amount_ghs']).toStringAsFixed(2),
                            keyboardType: TextInputType.number,
                          );
                          if (amount == null || !context.mounted) return;
                          final value = double.tryParse(amount);
                          if (value == null || value <= 0) return;
                          if (await _run(context, (s) => s.postJson('/admin/frpgh/funding/${asInt(r['id'])}/approve', data: {'amount': value}))) {
                            reload();
                          }
                        },
                        child: const Text('Approve'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
                        onPressed: () async {
                          final note = await promptText(context, title: 'Reject request', label: 'Reason (shown to customer)', action: 'Reject');
                          if (note == null || !context.mounted) return;
                          if (await _run(context, (s) => s.postJson('/admin/frpgh/funding/${asInt(r['id'])}/reject', data: {'note': note}))) {
                            reload();
                          }
                        },
                        child: const Text('Reject'),
                      ),
                    ),
                  ]),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

// ============================================================ Customers

class FrpghUsersScreen extends StatelessWidget {
  const FrpghUsersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      title: 'FRPGH customers',
      path: '/admin/frpgh/users',
      query: const {'per_page': 50},
      filters: const ['all', 'active', 'blocked'],
      filterLabelFor: (o) => '${o[0].toUpperCase()}${o.substring(1)}',
      searchHint: 'Name, email or phone',
      listHeader: (_) => Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => context.push('/frpgh/legacy'),
          icon: const Icon(Icons.history),
          label: const Text('Old FRPGH users'),
        ),
      ),
      itemBuilder: (u, reload) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          title: Text(str(u['name']), style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${str(u['email'])}\n${str(u['phone'], 'No phone')}'),
          isThreeLine: true,
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(money.format(asDouble(u['balance_ghs'])), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              StatusChip(str(u['status']), color: _statusColor(str(u['status']))),
            ],
          ),
          onTap: () async {
            await context.push('/frpgh/users/${asInt(u['id'])}');
            reload();
          },
        ),
      ),
    );
  }
}

class FrpghUserDetailScreen extends StatefulWidget {
  const FrpghUserDetailScreen({super.key, required this.id});

  final int id;

  @override
  State<FrpghUserDetailScreen> createState() => _FrpghUserDetailScreenState();
}

class _FrpghUserDetailScreenState extends State<FrpghUserDetailScreen> {
  bool loading = true;
  String? error;
  Map<String, dynamic> data = {};
  Map<String, dynamic>? legacy; // old FRPGH history, read live from the old database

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
      final d = await context.read<AdminStore>().getJson('/admin/frpgh/users/${widget.id}');
      if (!mounted) return;
      setState(() {
        data = d;
        loading = false;
      });
      _loadLegacy();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.message;
        loading = false;
      });
    }
  }

  Future<void> _adjust() async {
    final user = asMap(data['user']);
    String direction = 'credit';
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Adjust ${str(user['name'])}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'credit', label: Text('Credit'), icon: Icon(Icons.add)),
                  ButtonSegment(value: 'debit', label: Text('Debit'), icon: Icon(Icons.remove)),
                ],
                selected: {direction},
                onSelectionChanged: (v) => setSheet(() => direction = v.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount (GH₵)'),
              ),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Reason (required)')),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  if ((double.tryParse(amountCtrl.text) ?? 0) <= 0 || noteCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save adjustment'),
              ),
            ],
          ),
        ),
      ),
    );
    final amount = double.tryParse(amountCtrl.text) ?? 0;
    final note = noteCtrl.text.trim();
    amountCtrl.dispose();
    noteCtrl.dispose();
    if (ok != true || !mounted) return;
    if (await _run(context, (s) => s.postJson('/admin/frpgh/users/${widget.id}/adjust', data: {'direction': direction, 'amount': amount, 'note': note}))) {
      _load();
    }
  }

  Future<void> _loadLegacy() async {
    try {
      final l = await context.read<AdminStore>().getJson('/admin/frpgh/users/${widget.id}/legacy', receiveTimeout: const Duration(seconds: 60));
      if (mounted) setState(() => legacy = l);
    } on ApiException {
      // Old history is extra; the customer page works without it.
    }
  }

  Future<void> _delete() async {
    final user = asMap(data['user']);
    final name = str(user['name'], 'this customer');
    final balance = asDouble(user['balance_ghs']);
    if (balance > 0) {
      showSnack(context, '$name still has ${money.format(balance)}. Debit the balance to 0 first, then delete.', error: true);
      return;
    }
    final yes = await confirmAction(context,
        title: 'Delete account?',
        body: 'Delete $name for good? Their orders and wallet history are deleted too. This cannot be undone.',
        action: 'Delete');
    if (!yes || !mounted) return;
    if (await _run(context, (s) => s.postJson('/admin/frpgh/users/${widget.id}/delete', maxAttempts: 1)) && mounted) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = asMap(data['user']);
    final totals = asMap(data['totals']);
    final txs = asMaps(data['transactions']);
    final orders = asMaps(data['orders']);
    final blocked = str(user['status']) == 'blocked';
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(str(user['name'], 'Customer'))),
      body: loading
          ? const FullPageLoader()
          : error != null
              ? ErrorRetry(message: error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      Text('${str(user['email'])} · ${str(user['phone'], 'no phone')}', style: const TextStyle(color: AppColors.textSecondary)),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(colors: [Color(0xFF0B1220), Color(0xFF1E3A8A)]),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('Wallet balance', style: TextStyle(color: Colors.white70)),
                          Text(money.format(asDouble(user['balance_ghs'])),
                              style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900)),
                          const SizedBox(height: 6),
                          Text('${asInt(totals['orders'])} orders · spent ${money.format(asDouble(totals['spent']))} · last login ${_when(user['last_login_at'])}',
                              style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        ]),
                      ),
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(child: ElevatedButton.icon(onPressed: _adjust, icon: const Icon(Icons.tune), label: const Text('Adjust balance'))),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(foregroundColor: blocked ? AppColors.emerald : AppColors.danger),
                            onPressed: () async {
                              final yes = await confirmAction(context,
                                  title: blocked ? 'Activate customer?' : 'Block customer?',
                                  body: blocked ? 'They will be able to sign in again.' : 'They will not be able to sign in to FRPGH.',
                                  action: blocked ? 'Activate' : 'Block');
                              if (!yes || !context.mounted) return;
                              if (await _run(context, (s) => s.postJson('/admin/frpgh/users/${widget.id}/status', data: {'status': blocked ? 'active' : 'blocked'}))) {
                                _load();
                              }
                            },
                            child: Text(blocked ? 'Activate' : 'Block'),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 4),
                      if (str(user['totp_enabled_at']).isNotEmpty)
                        Card(
                          elevation: 0,
                          margin: const EdgeInsets.only(bottom: 4),
                          child: ListTile(
                            dense: true,
                            leading: const Icon(Icons.verified_user_outlined, color: AppColors.emerald),
                            title: const Text('Google Authenticator is on'),
                            subtitle: Text('Since ${_when(user['totp_enabled_at'])}'),
                            trailing: TextButton(
                              onPressed: () async {
                                final yes = await confirmAction(context,
                                    title: 'Turn off Google Authenticator?',
                                    body: 'Only do this if ${str(user['name'], 'the customer')} lost their phone and you are sure it is really them. '
                                        'They can sign in with their password and set it up again in Account.',
                                    action: 'Turn off');
                                if (!yes || !context.mounted) return;
                                if (await _run(context, (s) => s.postJson('/admin/frpgh/users/${widget.id}/2fa-off'))) {
                                  _load();
                                }
                              },
                              child: const Text('Turn off'),
                            ),
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                          onPressed: _delete,
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Delete account'),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text('Recent orders', style: TextStyle(fontWeight: FontWeight.w800)),
                      if (orders.isEmpty) const EmptyState('No orders yet.'),
                      ...orders.map((o) => Card(
                            elevation: 0,
                            margin: const EdgeInsets.only(top: 6),
                            child: ListTile(
                              dense: true,
                              title: Text(str(o['service_name']), maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${str(o['reference'])} · ${_when(o['created_at'])}'),
                              trailing: StatusChip(str(o['status']), color: _statusColor(str(o['status']))),
                              onTap: () => context.push('/frpgh/orders/${asInt(o['id'])}'),
                            ),
                          )),
                      const SizedBox(height: 16),
                      const Text('Wallet ledger', style: TextStyle(fontWeight: FontWeight.w800)),
                      if (txs.isEmpty) const EmptyState('No wallet movements yet.'),
                      ...txs.map((t) => _LedgerTile(t)),
                      if (legacy?['linked'] == true) ...[
                        const SizedBox(height: 16),
                        const Text('Old FRPGH history', style: TextStyle(fontWeight: FontWeight.w800)),
                        if (asMaps(legacy!['items']).isEmpty) const EmptyState('No history on the old site.'),
                        ...asMaps(legacy!['items']).map((h) => Card(
                              elevation: 0,
                              margin: const EdgeInsets.only(top: 6),
                              child: ListTile(
                                dense: true,
                                title: Text(str(h['title']), maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                    '${str(h['kind'])} · ${str(h['date'])}${str(h['reply']).isNotEmpty ? '\n${str(h['reply'])}' : ''}',
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis),
                                trailing: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                        str(h['currency']) == 'USD'
                                            ? '\$${asDouble(h['amount']).toStringAsFixed(2)}'
                                            : money.format(asDouble(h['amount'])),
                                        style: const TextStyle(fontWeight: FontWeight.w800)),
                                    Text(str(h['status'], '—'), style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                                  ],
                                ),
                              ),
                            )),
                      ],
                    ],
                  ),
                ),
    );
  }
}

/// Old frpgh.com database: preview what moves over, then move customers and balances in one go.
class FrpghLegacyScreen extends StatefulWidget {
  const FrpghLegacyScreen({super.key});

  @override
  State<FrpghLegacyScreen> createState() => _FrpghLegacyScreenState();
}

class _FrpghLegacyScreenState extends State<FrpghLegacyScreen> {
  bool loading = true;
  bool moving = false;
  String? error;
  Map<String, dynamic> p = {};

  static const _tableLabel = {'users': 'Old main site', 'frp_users': 'Old FRP section'};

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
      final d = await context.read<AdminStore>().getJson('/admin/frpgh/legacy', receiveTimeout: const Duration(seconds: 120));
      if (!mounted) return;
      setState(() {
        p = d;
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

  int get _left => asInt(p['would_create']) + asInt(p['would_merge']);

  Future<void> _move() async {
    final yes = await confirmAction(context,
        title: 'Move old users?',
        body: 'Move $_left old account(s) into frpgh.com and credit ${money.format(asDouble(p['total_ghs']))} in balances?\n\n'
            'Accounts with the same email are merged. Already moved accounts are skipped, so this is safe to run again.',
        action: 'Move');
    if (!yes || !mounted) return;
    setState(() => moving = true);
    try {
      final r = await context.read<AdminStore>().postJson('/admin/frpgh/legacy/import',
          data: {'confirm': 'MOVE-OLD-USERS'}, maxAttempts: 1, receiveTimeout: const Duration(minutes: 5));
      if (!mounted) return;
      final errors = r['errors'] is List ? (r['errors'] as List).length : 0;
      showSnack(context,
          '${str(r['message'], 'Done.')} New ${asInt(r['created'])}, merged ${asInt(r['merged'])}, credited ${money.format(asDouble(r['credited_ghs']))}.${errors > 0 ? ' $errors could not be moved.' : ''}');
      _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => moving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final byTable = asMap(p['by_table']);
    final tops = asMaps(p['top_balances']);
    Widget stat(String k, String v) => Expanded(
          child: Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(k, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                const SizedBox(height: 4),
                Text(v, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
              ]),
            ),
          ),
        );
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Old FRPGH users')),
      body: loading
          ? const FullPageLoader()
          : error != null
              ? ErrorRetry(message: error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      const Text('Customers and balances from the old frpgh.com database. Nothing changes until you press Move.',
                          style: TextStyle(color: AppColors.textSecondary)),
                      const SizedBox(height: 8),
                      Row(children: [stat('Old accounts', '${asInt(p['legacy_users'])}'), stat('Still to move', '$_left')]),
                      Row(children: [stat('Already moved', '${asInt(p['already_moved'])}'), stat('Balances', money.format(asDouble(p['total_ghs'])))]),
                      ...byTable.entries.map((e) {
                        final t = asMap(e.value);
                        return Card(
                          elevation: 0,
                          child: ListTile(
                            dense: true,
                            title: Text(_tableLabel[e.key] ?? e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('${asInt(t['accounts'])} accounts · ${asInt(t['with_balance'])} with balance · ${money.format(asDouble(t['total_ghs']))}'),
                          ),
                        );
                      }),
                      const SizedBox(height: 6),
                      Text(
                        'New accounts: ${asInt(p['would_create'])} · merged (same email): ${asInt(p['would_merge'])}\n'
                        'Active ${asInt(p['active'])} · blocked ${asInt(p['blocked'])} · with username ${asInt(p['with_username'])}'
                        '${asInt(p['invalid_email']) > 0 ? '\nSkipped, no valid email: ${asInt(p['invalid_email'])}' : ''}'
                        '${asInt(p['unknown_currency_balance']) > 0 ? '\nSkipped, unknown currency: ${asInt(p['unknown_currency_balance'])}' : ''}\n'
                        'Old customers keep their password and sign in with email, phone or username.',
                        style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: moving || _left == 0 ? null : _move,
                        icon: moving
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.move_down),
                        label: Text(moving ? 'Moving… keep this open' : _left == 0 ? 'Everything is moved' : 'Move $_left old users'),
                      ),
                      if (tops.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const Text('Biggest balances still to move', style: TextStyle(fontWeight: FontWeight.w800)),
                        ...tops.map((t) => Card(
                              elevation: 0,
                              margin: const EdgeInsets.only(top: 6),
                              child: ListTile(
                                dense: true,
                                title: Text(str(t['email'])),
                                subtitle: Text('${_tableLabel[str(t['table'])] ?? str(t['table'])} · ${t['merge'] == true ? 'merge' : 'new'}'),
                                trailing: Text(money.format(asDouble(t['ghs'])), style: const TextStyle(fontWeight: FontWeight.w800)),
                              ),
                            )),
                      ],
                    ],
                  ),
                ),
    );
  }
}

class _LedgerTile extends StatelessWidget {
  const _LedgerTile(this.t, {this.onRecheck, this.onTap});

  final Map<String, dynamic> t;
  final VoidCallback? onRecheck;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final credit = str(t['direction']) == 'credit';
    final status = str(t['status']);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(top: 6),
      child: ListTile(
        dense: true,
        onTap: onTap,
        title: Text(str(t['description'], _sourceLabels[str(t['source'])] ?? str(t['source'])), maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text('${str(t['user_name']).isNotEmpty ? '${str(t['user_name'])} · ' : ''}${str(t['reference'])}\n'
            '${_when(t['created_at'])}${t['balance_after'] != null && status == 'completed' ? ' · Bal ${money.format(asDouble(t['balance_after']))}' : ''}'),
        isThreeLine: true,
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('${credit ? '+' : '−'}${money.format(asDouble(t['amount_ghs']))}',
                style: TextStyle(fontWeight: FontWeight.w800, color: credit ? AppColors.emerald : AppColors.textPrimary)),
            if (status != 'completed')
              onRecheck != null
                  ? GestureDetector(onTap: onRecheck, child: const Text('Re-check', style: TextStyle(color: _frpghBlue, fontWeight: FontWeight.w800, fontSize: 12)))
                  : StatusChip(status, color: _statusColor(status)),
          ],
        ),
      ),
    );
  }
}

// ============================================================ Payments / ledger

class FrpghPaymentsScreen extends StatefulWidget {
  const FrpghPaymentsScreen({super.key});

  @override
  State<FrpghPaymentsScreen> createState() => _FrpghPaymentsScreenState();
}

class _FrpghPaymentsScreenState extends State<FrpghPaymentsScreen> {
  /// '' = every type; otherwise one ledger source (order, refund, admin, manual, junipay ...).
  String source = '';

  static const _types = ['', 'order', 'refund', 'admin', 'manual', 'junipay', 'paystack', 'flutterwave'];

  Widget _typeChips() => SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(bottom: 6),
          children: [
            for (final t in _types)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(t.isEmpty ? 'All types' : (_sourceLabels[t] ?? t)),
                  selected: source == t,
                  onSelected: (_) => setState(() => source = t),
                ),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AdminResourceList(
      key: ValueKey('frpgh-tx-$source'),
      title: 'FRPGH transactions',
      path: '/admin/frpgh/payments',
      query: {'per_page': 50, if (source.isNotEmpty) 'source': source},
      filters: const ['all', 'completed', 'pending', 'failed'],
      filterLabelFor: (o) => '${o[0].toUpperCase()}${o.substring(1)}',
      searchHint: 'Reference, provider ref, email',
      listHeader: (_) => _typeChips(),
      itemBuilder: (t, reload) {
        final online = ['junipay', 'paystack', 'flutterwave'].contains(str(t['source']));
        final uid = asInt(t['user_id']);
        return _LedgerTile(
          t,
          onTap: uid > 0 ? () => context.push('/frpgh/users/$uid') : null,
          onRecheck: online && str(t['status']) == 'pending'
              ? () async {
                  if (await _run(context, (s) => s.postJson('/admin/frpgh/payments/${asInt(t['id'])}/recheck'))) reload();
                }
              : null,
        );
      },
    );
  }
}

// ============================================================ Catalog (which GSM services show on FRPGH)

class FrpghCatalogScreen extends StatefulWidget {
  const FrpghCatalogScreen({super.key});

  @override
  State<FrpghCatalogScreen> createState() => _FrpghCatalogScreenState();
}

class _FrpghCatalogScreenState extends State<FrpghCatalogScreen> {
  bool loading = true;
  bool syncing = false;
  String? error;
  String type = '';
  String search = '';
  List<Map<String, dynamic>> services = [];
  Map<String, dynamic> counts = {};
  Map<String, dynamic>? lastSync;
  final Set<int> busyIds = {};
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = services.isEmpty;
      error = null;
    });
    try {
      final d = await context.read<AdminStore>().getJson('/admin/frpgh/catalog', query: {
        if (type.isNotEmpty) 'type': type,
        if (search.isNotEmpty) 'q': search,
      });
      if (!mounted) return;
      setState(() {
        services = asMaps(d['services']);
        counts = asMap(d['counts']);
        lastSync = d['last_sync'] is Map ? asMap(d['last_sync']) : null;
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

  Future<void> _toggle(Map<String, dynamic> s, bool show) async {
    final id = asInt(s['id']);
    setState(() {
      busyIds.add(id);
      s['show_on_frpgh'] = show;
    });
    try {
      await context.read<AdminStore>().postJson('/admin/frpgh/catalog/visibility', data: {'ids': [id], 'show': show});
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => s['show_on_frpgh'] = !show);
        showSnack(context, e.message, error: true);
      }
    }
    if (!mounted) return;
    setState(() => busyIds.remove(id));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Services on FRPGH'),
        actions: [
          IconButton(
            tooltip: 'Sync now',
            icon: syncing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync),
            onPressed: syncing
                ? null
                : () async {
                    setState(() => syncing = true);
                    await _run(context, (s) => s.postJson('/admin/frpgh/catalog/sync'));
                    if (mounted) setState(() => syncing = false);
                    _load();
                  },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${asInt(counts['shown'])} of ${asInt(counts['total'])} services live on FRPGH · same price as CityUnlock',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              if (lastSync != null)
                Text('Last sync ${_when(lastSync!['at'])} · ${lastSync!['ok'] == true ? 'OK' : str(lastSync!['message'])}',
                    style: TextStyle(fontSize: 12, color: lastSync!['ok'] == true ? AppColors.textMuted : AppColors.danger)),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final t in const ['', 'imei', 'server', 'remote', 'file'])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(t.isEmpty ? 'All' : t.toUpperCase()),
                          selected: type == t,
                          onSelected: (_) {
                            setState(() => type = t);
                            _load();
                          },
                        ),
                      ),
                  ],
                ),
              ),
              AdminSearchField(
                controller: _searchCtrl,
                hintText: 'Search services',
                onSearch: () {
                  search = _searchCtrl.text.trim();
                  _load();
                },
              ),
            ]),
          ),
          Expanded(
            child: loading
                ? const FullPageLoader()
                : error != null
                    ? ErrorRetry(message: error!, onRetry: _load)
                    : services.isEmpty
                        ? const EmptyState('No GSM services found.')
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                              itemCount: services.length,
                              itemBuilder: (_, i) {
                                final s = services[i];
                                final show = s['show_on_frpgh'] == true;
                                return Card(
                                  elevation: 0,
                                  margin: const EdgeInsets.only(bottom: 6),
                                  child: SwitchListTile(
                                    value: show,
                                    activeThumbColor: AppColors.emerald,
                                    onChanged: busyIds.contains(asInt(s['id'])) ? null : (v) => _toggle(s, v),
                                    title: Text(str(s['name']), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                                    subtitle: Text(
                                      '${str(s['service_type']).toUpperCase()} · ${str(s['group_name'], 'No group')} · ${money.format(asDouble(s['price_ghs']))}${s['active'] == true ? '' : ' · disabled in CityUnlock'}',
                                      style: TextStyle(fontSize: 12, color: s['active'] == true ? AppColors.textSecondary : AppColors.accent),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}

// ============================================================ Settings (payments + SMS)

class FrpghSettingsScreen extends StatefulWidget {
  const FrpghSettingsScreen({super.key});

  @override
  State<FrpghSettingsScreen> createState() => _FrpghSettingsScreenState();
}

class _FrpghSettingsScreenState extends State<FrpghSettingsScreen> {
  bool loading = true;
  bool saving = false;
  String? error;
  Map<String, dynamic> settings = {};
  Map<String, dynamic> secretsSet = {};
  Map<String, dynamic> live = {};
  final Map<String, TextEditingController> ctrl = {};
  final Map<String, bool> flags = {};
  final List<TextEditingController> alertPhones = List.generate(5, (_) => TextEditingController());

  static const _flagKeys = [
    'junipay_enabled', 'junipay_sandbox', 'paystack_enabled', 'flutterwave_enabled', 'manual_enabled',
    'sms_on_deposit', 'sms_on_order_update', 'sms_admin_on_order', 'sms_admin_on_funding', 'formula_dc_test_mode',
  ];
  static const _textKeys = [
    'junipay_client_id', 'paystack_public_key', 'flutterwave_public_key', 'momo_number', 'momo_name',
    'deposit_min_ghs', 'deposit_max_ghs', 'sms_sender', 'txtconnect_base_url', 'admin_alert_phones',
  ];
  static const _secretKeys = [
    'junipay_private_key', 'paystack_secret_key', 'flutterwave_secret_key', 'flutterwave_secret_hash',
    'formula_dc_api_key', 'txtconnect_api_key',
  ];
  String smsProvider = 'off';

  @override
  void initState() {
    super.initState();
    for (final k in [..._textKeys, ..._secretKeys]) {
      ctrl[k] = TextEditingController();
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in [...ctrl.values, ...alertPhones]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final d = await context.read<AdminStore>().getJson('/admin/frpgh/settings');
      if (!mounted) return;
      setState(() {
        settings = asMap(d['settings']);
        secretsSet = asMap(d['secrets_set']);
        live = asMap(d['methods_live']);
        for (final k in _flagKeys) {
          final def = (k == 'manual_enabled' || k.startsWith('sms_on') || k.startsWith('sms_admin')) ? '1' : '0';
          flags[k] = str(settings[k], def) == '1';
        }
        for (final k in _textKeys) {
          ctrl[k]!.text = str(settings[k]);
        }
        for (final k in _secretKeys) {
          ctrl[k]!.clear();
        }
        final phones = str(settings['admin_alert_phones']).split(RegExp(r'[,;\n]+')).map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
        for (var i = 0; i < alertPhones.length; i++) {
          alertPhones[i].text = i < phones.length ? phones[i] : '';
        }
        smsProvider = str(settings['sms_provider'], 'off');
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

  Future<void> _save() async {
    setState(() => saving = true);
    ctrl['admin_alert_phones']!.text = alertPhones.map((c) => c.text.trim()).where((p) => p.isNotEmpty).join(', ');
    final body = <String, dynamic>{
      for (final k in _flagKeys) k: flags[k] == true,
      for (final k in _textKeys) k: ctrl[k]!.text.trim(),
      for (final k in _secretKeys)
        if (ctrl[k]!.text.trim().isNotEmpty) k: ctrl[k]!.text.trim(),
      'sms_provider': smsProvider,
    };
    final ok = await _run(context, (s) => s.postJson('/admin/frpgh/settings', data: body));
    if (!mounted) return;
    setState(() => saving = false);
    if (ok) _load();
  }

  Widget _section(String title, List<Widget> children, {String? liveKey}) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
              if (liveKey != null)
                StatusChip(live[liveKey] == true ? 'live' : 'off', color: live[liveKey] == true ? AppColors.emerald : AppColors.textMuted),
            ]),
            ...children,
          ]),
        ),
      );

  Widget _flag(String key, String label, [String? hint]) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: flags[key] == true,
        activeThumbColor: AppColors.emerald,
        title: Text(label),
        subtitle: hint == null ? null : Text(hint, style: const TextStyle(fontSize: 12)),
        onChanged: (v) => setState(() => flags[key] = v),
      );

  Widget _text(String key, String label, {TextInputType? keyboard}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: TextField(controller: ctrl[key], keyboardType: keyboard, decoration: InputDecoration(labelText: label)),
      );

  Widget _secret(String key, String label, {bool multiline = false}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: TextField(
          controller: ctrl[key],
          obscureText: !multiline,
          maxLines: multiline ? 3 : 1,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: label,
            helperText: secretsSet[key] == true ? 'Saved ✓ — leave blank to keep' : 'Not set',
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('FRPGH payments & SMS'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'import') {
                final yes = await confirmAction(context,
                    title: 'Use CityUnlock keys?',
                    body: "Copies CityUnlock's Junipay, Paystack, Flutterwave and SMS keys to FRPGH. Existing FRPGH keys are replaced.",
                    action: 'Copy keys');
                if (!yes || !context.mounted) return;
                if (await _run(context, (s) => s.postJson('/admin/frpgh/settings/import'))) _load();
              } else if (v == 'junipay') {
                await _run(context, (s) => s.postJson('/admin/frpgh/settings/test/junipay'));
              } else if (v == 'sms') {
                final phone = await promptText(context, title: 'Send test SMS', label: 'Phone number', action: 'Send', keyboardType: TextInputType.phone);
                if (phone == null || !context.mounted) return;
                await _run(context, (s) => s.postJson('/admin/frpgh/settings/test/sms', data: {'phone': phone}));
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'import', child: Text('Use CityUnlock keys')),
              PopupMenuItem(value: 'junipay', child: Text('Test Junipay connection')),
              PopupMenuItem(value: 'sms', child: Text('Send test SMS')),
            ],
          ),
        ],
      ),
      body: loading
          ? const FullPageLoader()
          : error != null
              ? ErrorRetry(message: error!, onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                  children: [
                    _section('Junipay — MoMo prompt', [
                      _flag('junipay_enabled', 'Show to customers', 'Customer approves the payment on their phone'),
                      _flag('junipay_sandbox', 'Sandbox mode'),
                      _text('junipay_client_id', 'Client ID'),
                      _secret('junipay_private_key', 'RSA private key', multiline: true),
                    ], liveKey: 'junipay'),
                    _section('Paystack', [
                      _flag('paystack_enabled', 'Show to customers', 'MoMo or card via Paystack'),
                      _text('paystack_public_key', 'Public key'),
                      _secret('paystack_secret_key', 'Secret key'),
                    ], liveKey: 'paystack'),
                    _section('Flutterwave', [
                      _flag('flutterwave_enabled', 'Show to customers', 'MoMo or card via Flutterwave'),
                      _text('flutterwave_public_key', 'Public key'),
                      _secret('flutterwave_secret_key', 'Secret key'),
                      _secret('flutterwave_secret_hash', 'Webhook secret hash'),
                    ], liveKey: 'flutterwave'),
                    _section('Manual MoMo', [
                      _flag('manual_enabled', 'Show to customers', 'Customer sends MoMo, you approve under MoMo funding'),
                      _text('momo_number', 'MoMo number', keyboard: TextInputType.phone),
                      _text('momo_name', 'Account name'),
                      _text('deposit_min_ghs', 'Online top-up min (GH₵)', keyboard: TextInputType.number),
                      _text('deposit_max_ghs', 'Online top-up max (GH₵)', keyboard: TextInputType.number),
                    ], liveKey: 'manual'),
                    _section('SMS to customers', [
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        initialValue: smsProvider,
                        decoration: const InputDecoration(labelText: 'Provider'),
                        items: const [
                          DropdownMenuItem(value: 'off', child: Text('Off')),
                          DropdownMenuItem(value: 'formula_dc', child: Text('Formula DC')),
                          DropdownMenuItem(value: 'txtconnect', child: Text('TxtConnect')),
                        ],
                        onChanged: (v) => setState(() => smsProvider = v ?? 'off'),
                      ),
                      _text('sms_sender', 'Sender ID (approved, max 11)'),
                      _flag('sms_on_deposit', 'SMS on wallet credit'),
                      _flag('sms_on_order_update', 'SMS on order updates'),
                      const Padding(
                        padding: EdgeInsets.only(top: 10),
                        child: Text('Admin alert numbers (up to 5)', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      for (var i = 0; i < alertPhones.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: TextField(
                            controller: alertPhones[i],
                            keyboardType: TextInputType.phone,
                            decoration: InputDecoration(labelText: 'Alert number ${i + 1}', hintText: '024XXXXXXX'),
                          ),
                        ),
                      _flag('sms_admin_on_order', 'Alert admins on new orders'),
                      _flag('sms_admin_on_funding', 'Alert admins on MoMo top-up requests'),
                      _secret('formula_dc_api_key', 'Formula DC API key'),
                      _flag('formula_dc_test_mode', 'Formula DC test mode'),
                      _secret('txtconnect_api_key', 'TxtConnect API key'),
                      _text('txtconnect_base_url', 'TxtConnect base URL'),
                    ]),
                  ],
                ),
      bottomNavigationBar: loading || error != null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: PrimaryButton(label: 'Save settings', loading: saving, onPressed: _save),
              ),
            ),
    );
  }
}
