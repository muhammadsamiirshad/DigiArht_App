import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/validators.dart';
import 'admin_api.dart';
import 'admin_app.dart' show sb;

String _dt(dynamic v) => v == null ? '-' : DateFormat('d MMM yyyy, h:mm a').format(DateTime.parse(v as String).toLocal());
String _d(dynamic v) => v == null ? '-' : DateFormat('d MMM yyyy').format(DateTime.parse(v as String).toLocal());

void _toast(BuildContext context, String text, {bool error = false}) => ScaffoldMessenger.of(context)
    .showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? Colors.red.shade700 : null));

/// A page that loads rows and shows them, with a reload button and an error line.
abstract class _ListPageState<T extends StatefulWidget> extends State<T> {
  List<Map<String, dynamic>>? rows;
  Object? error;

  Future<List<Map<String, dynamic>>> fetch();

  Future<void> load() async {
    try {
      final r = await fetch();
      if (mounted) {
        setState(() {
        rows = r;
        error = null;
      });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Widget body(BuildContext context);

  Widget toolbar(BuildContext context) => const SizedBox.shrink();

  Future<void> act(Future<void> Function() fn, String done) async {
    try {
      await fn();
      if (mounted) _toast(context, done);
      await load();
    } catch (e) {
      if (mounted) _toast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(children: [
            Expanded(child: toolbar(context)),
            IconButton(tooltip: 'Reload', onPressed: load, icon: const Icon(Icons.refresh)),
          ]),
        ),
        if (error != null) Padding(padding: const EdgeInsets.all(16), child: Text('$error', style: const TextStyle(color: Colors.red))),
        Expanded(
          child: rows == null && error == null
              ? const Center(child: CircularProgressIndicator())
              : rows != null && rows!.isEmpty
                  ? const Center(child: Text('Nothing here.'))
                  : rows == null
                      ? const SizedBox.shrink()
                      : body(context),
        ),
      ]);
}

Future<String?> _askText(BuildContext context, String title, String label, {bool required = true}) async {
  final c = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: 400, child: TextField(controller: c, maxLength: 300, decoration: InputDecoration(labelText: label))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('OK')),
      ],
    ),
  );
  if (ok != true) return null;
  final v = Validators.reason(c.text, minLetters: required ? 3 : 0);
  if (v == null && context.mounted) _toast(context, 'Write a reason of at least 3 letters.', error: true);
  return v;
}

// ---------------------------------------------------------------- UC-13 verify agents (FR-17, FR-29, SEC-08)

class VerificationsPage extends StatefulWidget {
  const VerificationsPage({super.key, required this.api});
  final AdminApi api;
  @override
  State<VerificationsPage> createState() => _VerificationsPageState();
}

class _VerificationsPageState extends _ListPageState<VerificationsPage> {
  String _status = 'pending';

  @override
  Future<List<Map<String, dynamic>>> fetch() async => List<Map<String, dynamic>>.from(await sb
      .from('verification_submissions')
      .select('id, status, note, business_name, market_name, cnic_number, submitted_at, reviewed_at, documents_deleted_at, '
          'agent:profiles!agent_id(id, full_name, phone, district)')
      .eq('status', _status)
      .order('submitted_at', ascending: _status == 'pending')
      .limit(200));

  @override
  Widget toolbar(BuildContext context) => SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'pending', label: Text('Pending')),
          ButtonSegment(value: 'approved', label: Text('Approved')),
          ButtonSegment(value: 'rejected', label: Text('Rejected')),
        ],
        selected: {_status},
        onSelectionChanged: (v) {
          setState(() {
            _status = v.first;
            rows = null;
          });
          load();
        },
      );

  @override
  Widget body(BuildContext context) => ListView.separated(
        itemCount: rows!.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final r = rows![i];
          final a = (r['agent'] as Map?) ?? const {};
          return ListTile(
            leading: const Icon(Icons.badge_outlined),
            title: Text('${a['full_name'] ?? '-'} · ${a['phone'] ?? ''}'),
            subtitle: Text('${r['business_name'] ?? '-'} · ${r['market_name'] ?? '-'} · ${a['district'] ?? ''}\n'
                'Sent ${_dt(r['submitted_at'])}${r['note'] != null ? ' · Note: ${r['note']}' : ''}'),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await showDialog(context: context, builder: (_) => _SubmissionDialog(api: widget.api, row: r));
              load();
            },
          );
        },
      );
}

class _SubmissionDialog extends StatefulWidget {
  const _SubmissionDialog({required this.api, required this.row});
  final AdminApi api;
  final Map<String, dynamic> row;
  @override
  State<_SubmissionDialog> createState() => _SubmissionDialogState();
}

class _SubmissionDialogState extends State<_SubmissionDialog> {
  List<Map<String, dynamic>>? _docs;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.api.documents(widget.row['id'] as String).then((d) {
      if (mounted) setState(() => _docs = d);
    }, onError: (e) {
      if (mounted) setState(() => _error = e);
    });
  }

  Future<void> _decide(bool approve) async {
    String? note;
    if (!approve) {
      note = await _askText(context, 'Reject documents', 'Reason the agent will see (required)');
      if (note == null) return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.review(widget.row['id'] as String, approve: approve, note: note);
      if (!mounted) return;
      _toast(context, approve ? 'Agent verified.' : 'Submission rejected.');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) _toast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final a = (r['agent'] as Map?) ?? const {};
    return AlertDialog(
      title: Text('${a['full_name'] ?? '-'} (${a['phone'] ?? ''})'),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Business: ${r['business_name'] ?? '-'}    Market: ${r['market_name'] ?? '-'}'),
            Text('CNIC number: ${r['cnic_number'] ?? '-'}  (check it matches the card photos)'),
            Text('Sent: ${_dt(r['submitted_at'])}    Status: ${r['status']}'),
            const SizedBox(height: 4),
            const Text('Links expire after 5 minutes. Documents are deleted after the retention period.',
                style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 12),
            if (_error != null) Text('$_error', style: const TextStyle(color: Colors.red)),
            if (_docs == null && _error == null) const LinearProgressIndicator(),
            if (_docs != null && _docs!.isEmpty) const Text('No documents (already deleted).'),
            if (_docs != null)
              Wrap(spacing: 12, runSpacing: 12, children: [
                for (final d in _docs!)
                  Column(children: [
                    InkWell(
                      onTap: () => launchUrl(Uri.parse(d['url'] as String)),
                      child: Image.network(d['url'] as String, width: 220, height: 160, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox(width: 220, height: 160, child: Center(child: Text('Open')))),
                    ),
                    Text('${d['name']}'),
                  ]),
              ]),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        if (r['status'] == 'pending') ...[
          OutlinedButton(onPressed: _busy ? null : () => _decide(false), child: const Text('Reject')),
          FilledButton(onPressed: _busy ? null : () => _decide(true), child: const Text('Approve')),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------- UC-14 manage accounts (FR-30, SEC-11)

class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key, required this.api});
  final AdminApi api;
  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends _ListPageState<AccountsPage> {
  final _q = TextEditingController();
  String _role = 'all';

  @override
  Future<List<Map<String, dynamic>>> fetch() async {
    var q = sb.from('profiles').select('id, full_name, phone, role, district, verified, rating, completed_deals, '
        'failed_deals, business_name, suspended_until, suspended_reason, created_at');
    if (_role != 'all') q = q.eq('role', _role);
    final t = _q.text.trim().replaceAll(RegExp(r'[,()%*]'), '');
    if (t.isNotEmpty) q = q.or('full_name.ilike.%$t%,phone.ilike.%$t%');
    return List<Map<String, dynamic>>.from(await q.order('created_at', ascending: false).limit(200));
  }

  @override
  Widget toolbar(BuildContext context) => Row(children: [
        SizedBox(
          width: 280,
          child: TextField(
            controller: _q,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Name or phone', isDense: true),
            onSubmitted: (_) => load(),
          ),
        ),
        const SizedBox(width: 12),
        DropdownButton<String>(
          value: _role,
          items: const [
            DropdownMenuItem(value: 'all', child: Text('All roles')),
            DropdownMenuItem(value: 'farmer', child: Text('Farmers')),
            DropdownMenuItem(value: 'agent', child: Text('Agents')),
            DropdownMenuItem(value: 'admin', child: Text('Administrators')),
          ],
          onChanged: (v) {
            setState(() => _role = v!);
            load();
          },
        ),
      ]);

  bool _suspended(Map r) =>
      r['suspended_until'] != null && DateTime.parse(r['suspended_until'] as String).isAfter(DateTime.now());

  Future<void> _suspend(Map r) async {
    final reason = TextEditingController();
    final days = TextEditingController(text: '7');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Suspend ${r['full_name']}'),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: reason, maxLength: 300, decoration: const InputDecoration(labelText: 'Reason (recorded in the log)')),
            TextField(controller: days, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Days')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Suspend')),
        ],
      ),
    );
    if (ok != true) return;
    final n = Validators.wholeNumber(days.text, min: 1, max: 3650);
    final why = Validators.reason(reason.text);
    if (why == null || n == null) {
      if (mounted) _toast(context, 'Give a reason (at least 3 letters) and 1 to 3650 days.', error: true);
      return;
    }
    await act(() => widget.api.suspend(r['id'] as String, reason: why, days: n), 'Account suspended.');
  }

  @override
  Widget body(BuildContext context) => SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(columns: const [
            DataColumn(label: Text('Name')),
            DataColumn(label: Text('Phone')),
            DataColumn(label: Text('Role')),
            DataColumn(label: Text('Verified')),
            DataColumn(label: Text('Rating'), numeric: true),
            DataColumn(label: Text('Deals ✓ / ✗')),
            DataColumn(label: Text('Status')),
            DataColumn(label: Text('')),
          ], rows: [
            for (final r in rows!)
              DataRow(cells: [
                DataCell(Text('${r['full_name']}${r['business_name'] != null ? '\n${r['business_name']}' : ''}')),
                DataCell(Text('${r['phone'] ?? '-'}')),
                DataCell(Text('${r['role']}')),
                DataCell(r['role'] == 'agent' ? Icon(r['verified'] == true ? Icons.check : Icons.close, size: 18) : const Text('')),
                DataCell(Text('${r['rating']}')),
                DataCell(Text('${r['completed_deals']} / ${r['failed_deals']}')),
                DataCell(Text(_suspended(r) ? 'Suspended until ${_d(r['suspended_until'])}\n${r['suspended_reason'] ?? ''}' : 'Active',
                    style: TextStyle(color: _suspended(r) ? Colors.red.shade700 : null))),
                DataCell(r['role'] == 'admin'
                    ? const SizedBox.shrink()
                    : _suspended(r)
                        ? TextButton(
                            onPressed: () => act(() => widget.api.unsuspend(r['id'] as String), 'Suspension lifted.'),
                            child: const Text('Lift'))
                        : TextButton(onPressed: () => _suspend(r), child: const Text('Suspend'))),
              ]),
          ]),
        ),
      );
}

// ---------------------------------------------------------------- deals and reports (FR-26, disputes)

class DealsPage extends StatefulWidget {
  const DealsPage({super.key});
  @override
  State<DealsPage> createState() => _DealsPageState();
}

class _DealsPageState extends _ListPageState<DealsPage> {
  String _filter = 'failed';

  @override
  Future<List<Map<String, dynamic>>> fetch() async {
    var q = sb.from('deals').select('id, status, disputed, price_per_40kg, quantity_kg, window_ends_at, farmer_confirmed, '
        'agent_confirmed, report_reason, created_at, closed_at, '
        'farmer:profiles!farmer_id(full_name, phone), agent:profiles!agent_id(full_name, phone)');
    q = switch (_filter) {
      'disputed' => q.eq('disputed', true),
      'all' => q,
      _ => q.eq('status', _filter),
    };
    return List<Map<String, dynamic>>.from(await q.order('created_at', ascending: false).limit(200));
  }

  @override
  Widget toolbar(BuildContext context) => SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'failed', label: Text('Reported')),
          ButtonSegment(value: 'disputed', label: Text('Disputed')),
          ButtonSegment(value: 'in_fulfilment', label: Text('In fulfilment')),
          ButtonSegment(value: 'all', label: Text('All')),
        ],
        selected: {_filter},
        onSelectionChanged: (v) {
          setState(() {
            _filter = v.first;
            rows = null;
          });
          load();
        },
      );

  @override
  Widget body(BuildContext context) => ListView.separated(
        itemCount: rows!.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final r = rows![i];
          final f = (r['farmer'] as Map?) ?? const {};
          final a = (r['agent'] as Map?) ?? const {};
          return ListTile(
            leading: Icon(r['disputed'] == true ? Icons.report_problem : Icons.handshake_outlined,
                color: r['disputed'] == true ? Colors.orange.shade800 : null),
            title: Text('Rs ${r['price_per_40kg']} / 40 kg × ${r['quantity_kg']} kg · ${r['status']}'),
            subtitle: Text('Farmer: ${f['full_name'] ?? '-'} (${f['phone'] ?? ''}) · Agent: ${a['full_name'] ?? '-'} (${a['phone'] ?? ''})\n'
                'Started ${_dt(r['created_at'])} · window ends ${_dt(r['window_ends_at'])} · '
                'confirmed: farmer ${r['farmer_confirmed'] == true ? '✓' : '✗'}, agent ${r['agent_confirmed'] == true ? '✓' : '✗'}'
                '${r['report_reason'] != null ? '\nReport: ${r['report_reason']}' : ''}'),
            isThreeLine: true,
          );
        },
      );
}

// ---------------------------------------------------------------- market data (VAR-12, FR-33)

class MarketRatePage extends StatefulWidget {
  const MarketRatePage({super.key, required this.api});
  final AdminApi api;
  @override
  State<MarketRatePage> createState() => _MarketRatePageState();
}

class _MarketRatePageState extends _ListPageState<MarketRatePage> {
  final _low = TextEditingController();
  final _high = TextEditingController();
  final _note = TextEditingController();
  DateTime _date = DateTime.now();
  Map<String, dynamic>? _amis;

  @override
  Future<List<Map<String, dynamic>>> fetch() async {
    final m = await sb.from('markets').select('id').eq('name', 'Okara').maybeSingle();
    if (m == null) return [];
    final amis = await sb.from('market_prices').select('price_date, price_per_40kg').eq('market_id', m['id'] as String)
        .order('price_date', ascending: false).limit(1).maybeSingle();
    if (mounted) setState(() => _amis = amis);
    return List<Map<String, dynamic>>.from(await sb
        .from('market_rates')
        .select('rate_low, rate_high, rate_date, source_note, created_at, admin:profiles!entered_by(full_name)')
        .eq('market_id', m['id'] as String)
        .order('rate_date', ascending: false)
        .order('created_at', ascending: false)
        .limit(60));
  }

  Future<void> _save() async {
    final lo = Validators.wholeNumber(_low.text, min: 300, max: 30000);
    final hi = Validators.wholeNumber(_high.text, min: 300, max: 30000);
    if (lo == null || hi == null || hi < lo) {
      return _toast(context, 'Enter the grade A rate per 40 kg: low and high between Rs 300 and 30,000, low not above high.',
          error: true);
    }
    await act(() => widget.api.addRate(market: 'Okara', low: lo, high: hi, date: _date, note: _note.text.trim().isEmpty ? null : _note.text.trim()),
        'Rate saved. New price estimates use it.');
    _low.clear();
    _high.clear();
    _note.clear();
  }

  @override
  Widget toolbar(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Text('Okara grade A rate (Rs per 40 kg):', style: TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(width: 110, child: TextField(controller: _low, decoration: const InputDecoration(labelText: 'Low', isDense: true))),
            SizedBox(width: 110, child: TextField(controller: _high, decoration: const InputDecoration(labelText: 'High', isDense: true))),
            OutlinedButton.icon(
              icon: const Icon(Icons.event),
              label: Text(DateFormat('d MMM yyyy').format(_date)),
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: _date,
                    firstDate: DateTime.now().subtract(const Duration(days: 30)), lastDate: DateTime.now());
                if (d != null) setState(() => _date = d);
              },
            ),
            SizedBox(width: 220, child: TextField(controller: _note, decoration: const InputDecoration(labelText: 'Source note (optional)', isDense: true))),
            FilledButton(onPressed: _save, child: const Text('Save rate')),
            if (_amis != null)
              Text('Last stored AMIS price: Rs ${_amis!['price_per_40kg']} (${_amis!['price_date']})',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
          ]),
        ),
      );

  @override
  Widget body(BuildContext context) => ListView(children: [
        for (final r in rows!)
          ListTile(
            dense: true,
            leading: const Icon(Icons.price_change_outlined),
            title: Text('${r['rate_date']}:  Rs ${r['rate_low']} – ${r['rate_high']}'),
            subtitle: Text('Entered by ${(r['admin'] as Map?)?['full_name'] ?? '-'} · ${_dt(r['created_at'])}'
                '${r['source_note'] != null ? ' · ${r['source_note']}' : ''}'),
          ),
      ]);
}

// ---------------------------------------------------------------- rules (NFR-10)

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.api});
  final AdminApi api;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends _ListPageState<SettingsPage> {
  static const editable = {
    'fulfilment_window_hours', 'penalty_days', 'photos_required', 'min_bid_increment', 'max_bid',
    'rating_penalty', 'rating_reward', 'rate_stale_days', 'retention_days', 'one_account_per_phone',
  };
  /// text settings (0009): app update and support contacts
  static const editableText = {'min_app_version', 'apk_url', 'support_phone', 'support_email'};

  @override
  Future<List<Map<String, dynamic>>> fetch() async =>
      List<Map<String, dynamic>>.from(await sb.from('app_settings').select('key, value, description, updated_at').order('key'));

  Future<void> _edit(Map r) async {
    final c = TextEditingController(text: r['value'] is String ? r['value'] as String : '${r['value']}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${r['key']}'),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (r['description'] != null) Text('${r['description']}'),
            TextField(
                controller: c,
                keyboardType: editableText.contains(r['key']) ? TextInputType.text : TextInputType.number,
                decoration: const InputDecoration(labelText: 'Value')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    if (editableText.contains(r['key'])) {
      await act(() => widget.api.setTextSetting(r['key'] as String, c.text.trim()), 'Setting saved.');
      return;
    }
    final v = num.tryParse(c.text.trim());
    if (v == null) {
      if (mounted) _toast(context, 'Enter a number.', error: true);
      return;
    }
    await act(() => widget.api.setSetting(r['key'] as String, v), 'Setting saved.');
  }

  @override
  Widget body(BuildContext context) => ListView(children: [
        for (final r in rows!)
          ListTile(
            title: Text('${r['key']} = ${r['value']}'),
            subtitle: Text('${r['description'] ?? ''}  · changed ${_dt(r['updated_at'])}'),
            trailing: editable.contains(r['key']) || editableText.contains(r['key']) ? IconButton(icon: const Icon(Icons.edit), onPressed: () => _edit(r)) : null,
          ),
      ]);
}

// ---------------------------------------------------------------- append-only action log (SEC-11)

class ActionLogPage extends StatefulWidget {
  const ActionLogPage({super.key});
  @override
  State<ActionLogPage> createState() => _ActionLogPageState();
}

class _ActionLogPageState extends _ListPageState<ActionLogPage> {
  @override
  Future<List<Map<String, dynamic>>> fetch() async => List<Map<String, dynamic>>.from(await sb
      .from('admin_actions')
      .select('id, action, target_type, target_id, reason, details, created_at, admin:profiles!admin_id(full_name)')
      .order('created_at', ascending: false)
      .limit(300));

  @override
  Widget toolbar(BuildContext context) =>
      const Text('Every administrator action is recorded here and cannot be edited or deleted.',
          style: TextStyle(color: Colors.black54));

  @override
  Widget body(BuildContext context) => ListView.separated(
        itemCount: rows!.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final r = rows![i];
          return ListTile(
            dense: true,
            title: Text('${r['action']} · ${r['target_type'] ?? ''} ${r['target_id'] ?? ''}'),
            subtitle: Text('${(r['admin'] as Map?)?['full_name'] ?? '-'} · ${_dt(r['created_at'])}'
                '${r['reason'] != null ? ' · ${r['reason']}' : ''}'
                '${(r['details'] as Map?)?.isNotEmpty == true ? '\n${r['details']}' : ''}'),
          );
        },
      );
}
