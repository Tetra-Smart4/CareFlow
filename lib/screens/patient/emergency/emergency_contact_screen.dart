import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/core/utils/phone_utils.dart';
import 'package:careflow/repositories/emergency_repository.dart';

class EmergencyContactScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialContactsForTesting;

  const EmergencyContactScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialContactsForTesting,
  });

  @override
  State<EmergencyContactScreen> createState() => _EmergencyContactScreenState();
}

class _EmergencyContactScreenState extends State<EmergencyContactScreen> {
  final EmergencyRepository _repo = EmergencyRepository();
  bool _loading = true;
  List<Map<String, dynamic>> _contacts = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialContactsForTesting != null) {
      _contacts = List<Map<String, dynamic>>.from(
        widget.initialContactsForTesting!,
      );
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _fetch();
    }
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      user = null;
    }
    if (user != null) {
      final list = await _repo.list(patientId: user.id);
      if (mounted) setState(() => _contacts = list);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _toggleNotifyOnMissed(
    Map<String, dynamic> contact,
    bool value,
  ) async {
    final id = contact['id']?.toString();
    setState(() {
      _contacts = _contacts.map((c) {
        if (c['id']?.toString() == id) {
          return {...c, 'notify_on_missed_dose': value};
        }
        return c;
      }).toList();
    });
    if (id != null && id.isNotEmpty) {
      try {
        await _repo.update(id, {'notify_on_missed_dose': value});
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not update alert setting: $e')),
          );
        }
      }
    }
  }

  static const List<String> _relationshipChoices = [
    'Father',
    'Mother',
    'Son',
    'Daughter',
    'Spouse',
    'Guardian',
  ];

  static const List<String> _patientSelfRelationChoices = [
    'Son',
    'Daughter',
    'Spouse',
    'Parent',
    'Family member',
  ];

  void _showAddDialog() {
    final nameCtrl = TextEditingController();
    final relationCtrl = TextEditingController(text: 'Father');
    final phoneCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    String selectedRelation = 'Father';
    String patientRelationLabel = 'Family member';
    bool notifyMissed = true;
    String? dialogError;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add Emergency Contact'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (dialogError != null) ...[
                  Text(
                    dialogError!,
                    style: const TextStyle(
                      color: Color(0xFFDC2626),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  key: const Key('emergency_name_field'),
                  controller: nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Full Name *'),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Relationship',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _relationshipChoices.map((rel) {
                    final selected = selectedRelation == rel;
                    return ChoiceChip(
                      key: Key('emergency_rel_chip_$rel'),
                      label: Text(
                        rel,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? Colors.white
                              : const Color(0xFF1E293B),
                        ),
                      ),
                      selected: selected,
                      selectedColor: const Color(0xFF1976D2),
                      backgroundColor: const Color(0xFFF1F5F9),
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setDialogState(() {
                        selectedRelation = rel;
                        relationCtrl.text = rel;
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('emergency_relation_field'),
                  controller: relationCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Relationship label',
                    hintText: 'Father, Mother, Son, Daughter, Spouse, Guardian',
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'In alerts sent to them, you are their:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _patientSelfRelationChoices.map((label) {
                    final selected = patientRelationLabel == label;
                    return ChoiceChip(
                      key: Key('emergency_patient_rel_$label'),
                      label: Text(
                        label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? Colors.white
                              : const Color(0xFF1E293B),
                        ),
                      ),
                      selected: selected,
                      selectedColor: const Color(0xFF0F766E),
                      backgroundColor: const Color(0xFFF1F5F9),
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setDialogState(() {
                        patientRelationLabel = label;
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('emergency_phone_field'),
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Phone Number *',
                    prefixText: '+91 ',
                    hintText: '98765 43210',
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('emergency_email_field'),
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'CareFlow Account Email (optional)',
                    hintText: 'family@example.com',
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Push alerts reach emergency contacts only if they install CareFlow and sign in with this email or phone number. Phone-only contacts do not get automatic SMS.',
                  style: TextStyle(fontSize: 11.5, color: Colors.black54),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  key: const Key('emergency_notify_missed_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Notify on missed dose'),
                  value: notifyMissed,
                  onChanged: (val) => setDialogState(() => notifyMissed = val),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              key: const Key('emergency_save_btn'),
              onPressed: () async {
                final cleanName = nameCtrl.text.trim();
                final rawPhone = phoneCtrl.text.trim();
                final normalizedPhone = PhoneUtils.normalizePhoneIn(rawPhone);
                if (cleanName.isEmpty || rawPhone.isEmpty) {
                  setDialogState(() {
                    dialogError = 'Please enter full name and phone number.';
                  });
                  return;
                }
                if (normalizedPhone == null) {
                  setDialogState(() {
                    dialogError = 'Please enter a valid 10-digit mobile number.';
                  });
                  return;
                }

                User? user;
                try {
                  user = Supabase.instance.client.auth.currentUser;
                } catch (_) {}
                if (user != null) {
                  final email = emailCtrl.text.trim().toLowerCase();
                  final relText = relationCtrl.text.trim().isNotEmpty
                      ? relationCtrl.text.trim()
                      : selectedRelation;
                  await _repo.create({
                    'patient_id': user.id,
                    'name': cleanName,
                    'relationship': relText,
                    'patient_relation_label':
                        patientRelationLabel == 'Family member'
                            ? null
                            : patientRelationLabel,
                    'phone': normalizedPhone,
                    'phone_normalized': normalizedPhone,
                    if (email.isNotEmpty) 'caretaker_email': email,
                    'notify_on_missed_dose': notifyMissed,
                  });
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                  }
                  if (mounted) {
                    _fetch();
                  }
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Emergency Contacts'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _fetch),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _contacts.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.contact_emergency_outlined,
                          size: 56,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'No Emergency Contacts',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Add a trusted emergency contact to receive private alerts if scheduled medication doses are missed.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Push alerts reach emergency contacts only if they install CareFlow and sign in with this email or phone number. Phone-only contacts do not get automatic SMS.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          onPressed: _showAddDialog,
                          icon: const Icon(Icons.add),
                          label: const Text('Add Contact'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: Color(0xFF1D4ED8),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Push alerts reach emergency contacts only if they install CareFlow and sign in with this email or phone number. Phone-only contacts do not get automatic SMS.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Color(0xFF1E3A8A),
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ..._contacts.map((c) {
                      final contactId = (c['id'] ?? '').toString();
                      final email = (c['caretaker_email'] ?? '').toString().trim();
                      final notifyOn = c['notify_on_missed_dose'] != false;
                      final linkedUserId =
                          (c['linked_caretaker_user_id'] ?? c['caretaker_user_id'] ?? '')
                              .toString()
                              .trim();
                      final isLinked = linkedUserId.isNotEmpty;
                      final displayPhone =
                          PhoneUtils.formatPhoneDisplay(c['phone']?.toString());
                      return Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const CircleAvatar(
                                    child: Icon(Icons.person),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          c['name'] ?? 'Contact',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 15,
                                          ),
                                        ),
                                        if ((c['relationship'] ?? '')
                                            .toString()
                                            .trim()
                                            .isNotEmpty)
                                          Text(
                                            c['relationship'].toString(),
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: Colors.black54,
                                            ),
                                          ),
                                        Text(
                                          displayPhone,
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                        if (email.isNotEmpty)
                                          Text(
                                            email,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF1D4ED8),
                                            ),
                                          ),
                                        const SizedBox(height: 6),
                                        Container(
                                          key: Key('emergency_link_pill_$contactId'),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isLinked
                                                ? const Color(0xFFDCFCE7)
                                                : const Color(0xFFFEF3C7),
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            border: Border.all(
                                              color: isLinked
                                                  ? const Color(0xFF86EFAC)
                                                  : const Color(0xFFFCD34D),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                isLinked
                                                    ? Icons.check_circle_rounded
                                                    : Icons.schedule_rounded,
                                                size: 13,
                                                color: isLinked
                                                    ? const Color(0xFF15803D)
                                                    : const Color(0xFFB45309),
                                              ),
                                              const SizedBox(width: 4),
                                              Flexible(
                                                child: Text(
                                                  isLinked
                                                      ? 'Linked to CareFlow account'
                                                      : 'Will link automatically when they register',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: isLinked
                                                        ? const Color(0xFF166534)
                                                        : const Color(0xFF92400E),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove contact',
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      color: Colors.red,
                                    ),
                                    onPressed: () async {
                                      if (contactId.isNotEmpty) {
                                        await _repo.delete(contactId);
                                        _fetch();
                                      }
                                    },
                                  ),
                                ],
                              ),
                              const Divider(height: 16),
                              Row(
                                children: [
                                  const Expanded(
                                    child: Text(
                                      'Notify on missed dose',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  Switch(
                                    key: Key('emergency_toggle_$contactId'),
                                    value: notifyOn,
                                    onChanged: (val) =>
                                        _toggleNotifyOnMissed(c, val),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    const Text(
                      'Privacy-First Alerts',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Missed-dose alerts share only your first name and reminder time—never diagnoses or medicine names.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],
                ),
      floatingActionButton: FloatingActionButton(
        onPressed: _showAddDialog,
        child: const Icon(Icons.add),
      ),
    );
  }
}
