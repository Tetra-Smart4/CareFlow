import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../models/medicine_item.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../repositories/inventory_repository.dart';
import '../../../repositories/medicine_repository.dart';
import '../../shared/medicine/medicine_details_screen.dart';

/// Unified Catalog & Inventory screen merging:
/// 1. Clinic Inventory
/// 2. Medicine Catalog (National reference database)
/// 3. Regular Alerts (Low Stock / Expiry + CDSCO Advisories)
/// 4. Supplier Info (Clinic distributors + QA policy)
class InventoryScreen extends StatefulWidget {
  final int initialTabIndex;
  final bool? initialLoadingForTesting;

  const InventoryScreen({
    super.key,
    this.initialTabIndex = 0,
    this.initialLoadingForTesting,
  });

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen>
    with SingleTickerProviderStateMixin {
  final _inventoryRepo = InventoryRepository();
  final _clinicRepo = ClinicRepository();
  final _medicineRepo = MedicineRepository();

  final _searchController = TextEditingController();
  final _catalogSearchController = TextEditingController();

  late TabController _tabController;

  late bool _loading;
  String? _clinicId;
  List<Map<String, dynamic>> _allItems = [];
  List<Map<String, dynamic>> _filteredItems = [];
  String _activeFilter = 'all'; // 'all', 'low_stock', 'expiring_soon'

  // Medicine Catalog state
  List<MedicineItem> _catalogResults = [];
  bool _catalogLoading = false;
  String _selectedDosageForm = 'All';
  Timer? _catalogDebounce;

  static const List<String> _dosageForms = [
    'All',
    'Tablet',
    'Capsule',
    'Inhaler',
    'Syrup',
    'Injection',
    'Ointment',
    'Drops',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 3),
    );
    _loading = widget.initialLoadingForTesting ?? true;
    if (widget.initialLoadingForTesting != false) {
      _loadInventory();
    }
    _searchCatalog('');
  }

  @override
  void dispose() {
    _catalogDebounce?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    _catalogSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadInventory() async {
    setState(() => _loading = true);
    try {
      String? userId;
      try {
        userId = Supabase.instance.client.auth.currentUser?.id;
      } catch (_) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      final cid = await _clinicRepo.getCurrentUserClinicId() ?? userId;
      _clinicId = cid;

      if (cid != null) {
        final items = await _inventoryRepo.listItems(cid);
        if (mounted) {
          setState(() {
            _allItems = items;
            _applyFilters();
            _loading = false;
          });
        }
      } else {
        if (mounted) setState(() => _loading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applyFilters() {
    final query = _searchController.text.trim().toLowerCase();
    final thresholdDate = DateTime.now().add(const Duration(days: 90));

    _filteredItems = _allItems.where((item) {
      final name = (item['medicine_name'] ?? '').toString().toLowerCase();
      final generic = (item['generic_name'] ?? '').toString().toLowerCase();
      final batch = (item['batch_number'] ?? '').toString().toLowerCase();
      final supplier = (item['supplier'] ?? '').toString().toLowerCase();

      final matchesSearch = query.isEmpty ||
          name.contains(query) ||
          generic.contains(query) ||
          batch.contains(query) ||
          supplier.contains(query);

      if (!matchesSearch) return false;

      final stock = (item['stock_quantity'] as num?)?.toInt() ?? 0;
      final threshold = (item['reorder_threshold'] as num?)?.toInt() ?? 10;
      final expStr = item['expiry_date']?.toString();
      final expDate =
          expStr != null && expStr.isNotEmpty ? DateTime.tryParse(expStr) : null;

      if (_activeFilter == 'low_stock') {
        return stock <= threshold;
      } else if (_activeFilter == 'expiring_soon') {
        return expDate != null && expDate.isBefore(thresholdDate);
      }

      return true;
    }).toList();
  }

  Future<void> _searchCatalog(String query) async {
    setState(() => _catalogLoading = true);
    try {
      final items = await _medicineRepo.searchMedicines(
        query: query,
        dosageForm: _selectedDosageForm == 'All' ? null : _selectedDosageForm,
        limit: 30,
      );
      if (mounted) {
        setState(() {
          _catalogResults = items;
          _catalogLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _catalogLoading = false);
    }
  }

  void _onCatalogQueryChanged(String val) {
    _catalogDebounce?.cancel();
    _catalogDebounce = Timer(const Duration(milliseconds: 280), () {
      _searchCatalog(val);
    });
  }

  List<Map<String, dynamic>> get _lowStockItems => _allItems.where((it) {
        final stock = (it['stock_quantity'] as num?)?.toInt() ?? 0;
        final threshold = (it['reorder_threshold'] as num?)?.toInt() ?? 10;
        return stock <= threshold;
      }).toList();

  List<Map<String, dynamic>> get _expiringSoonItems {
    final thresholdDate = DateTime.now().add(const Duration(days: 90));
    return _allItems.where((it) {
      final expStr = it['expiry_date']?.toString();
      if (expStr == null || expStr.isEmpty) return false;
      final exp = DateTime.tryParse(expStr);
      return exp != null && exp.isBefore(thresholdDate);
    }).toList();
  }

  Future<void> _showAdjustStockDialog(Map<String, dynamic> item) async {
    final qtyController = TextEditingController();
    final notesController = TextEditingController();
    String selectedType = 'received';
    final currentStock = (item['stock_quantity'] as num?)?.toInt() ?? 0;
    final itemId = item['id'].toString();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Adjust Stock: ${item['medicine_name']}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Current Stock: $currentStock ${item['dosage_form'] ?? 'units'}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ColorTokens.primaryBlue,
                  ),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  initialValue: selectedType,
                  decoration: InputDecoration(
                    labelText: 'Movement Type',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'received',
                      child: Text('Stock Received (Add)'),
                    ),
                    DropdownMenuItem(
                      value: 'dispensed',
                      child: Text('Dispensed to Patient (Deduct)'),
                    ),
                    DropdownMenuItem(
                      value: 'return',
                      child: Text('Supplier Return (Deduct)'),
                    ),
                    DropdownMenuItem(
                      value: 'adjustment',
                      child: Text('Stock Count Correction'),
                    ),
                    DropdownMenuItem(
                      value: 'wastage',
                      child: Text('Expired / Damaged (Deduct)'),
                    ),
                  ],
                  onChanged: (val) {
                    if (val != null) setDialogState(() => selectedType = val);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: qtyController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Quantity',
                    hintText: 'e.g. 50',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesController,
                  decoration: InputDecoration(
                    labelText: 'Reason / Reference Note',
                    hintText: 'e.g. Invoice #9842 or Physical Audit',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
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
              onPressed: () async {
                final qty = int.tryParse(qtyController.text.trim());
                if (qty == null || qty <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Please enter a valid positive quantity.'),
                    ),
                  );
                  return;
                }

                int newStock = currentStock;
                if (selectedType == 'received') {
                  newStock += qty;
                } else if (selectedType == 'adjustment') {
                  newStock = qty;
                } else {
                  if (qty > currentStock) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Cannot deduct more than available stock.'),
                      ),
                    );
                    return;
                  }
                  newStock -= qty;
                }

                if (_clinicId != null) {
                  await _inventoryRepo.recordTransaction(
                    itemId: itemId,
                    clinicId: _clinicId!,
                    type: selectedType,
                    quantity: qty,
                    previousStock: currentStock,
                    newStock: newStock,
                    notes: notesController.text.trim(),
                  );
                }

                if (ctx.mounted) Navigator.pop(ctx);
                _loadInventory();
              },
              child: const Text('Save Transaction'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddMedicineDialog({
    MedicineItem? prefill,
    String? prefillSupplier,
  }) async {
    final nameCtrl = TextEditingController(text: prefill?.name ?? '');
    final genericCtrl = TextEditingController(text: prefill?.genericName ?? '');
    final compCtrl = TextEditingController(
      text: prefill != null
          ? (prefill.ingredients.isNotEmpty
              ? prefill.ingredients.join(', ')
              : prefill.strength)
          : '',
    );
    final batchCtrl = TextEditingController();
    final stockCtrl = TextEditingController(text: '0');
    final thresholdCtrl = TextEditingController(text: '10');
    final supplierCtrl = TextEditingController(
      text: prefillSupplier ?? prefill?.manufacturer ?? '',
    );
    const allowedForms = [
      'Tablet',
      'Capsule',
      'Syrup',
      'Injection',
      'Ointment',
      'Drops',
    ];
    String dosageForm = prefill != null && allowedForms.contains(prefill.dosageForm)
        ? prefill.dosageForm
        : 'Tablet';
    DateTime? selectedExpiry;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Add Medicine to Inventory'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Brand / Medicine Name *',
                  ),
                ),
                TextField(
                  controller: genericCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Generic / Chemical Name',
                  ),
                ),
                TextField(
                  controller: compCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Composition / Strength (e.g. 500mg)',
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: dosageForm,
                  decoration: const InputDecoration(labelText: 'Dosage Form'),
                  items: const [
                    DropdownMenuItem(value: 'Tablet', child: Text('Tablet')),
                    DropdownMenuItem(value: 'Capsule', child: Text('Capsule')),
                    DropdownMenuItem(value: 'Syrup', child: Text('Syrup / Liquid')),
                    DropdownMenuItem(value: 'Injection', child: Text('Injection')),
                    DropdownMenuItem(value: 'Ointment', child: Text('Ointment / Gel')),
                    DropdownMenuItem(value: 'Drops', child: Text('Drops')),
                  ],
                  onChanged: (val) {
                    if (val != null) setDialogState(() => dosageForm = val);
                  },
                ),
                TextField(
                  controller: batchCtrl,
                  decoration: const InputDecoration(labelText: 'Batch Number'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    selectedExpiry == null
                        ? 'Select Expiry Date'
                        : 'Expiry: ${selectedExpiry!.year}-${selectedExpiry!.month.toString().padLeft(2, '0')}-${selectedExpiry!.day.toString().padLeft(2, '0')}',
                  ),
                  trailing: const Icon(Icons.calendar_today_rounded, size: 20),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: DateTime.now().add(const Duration(days: 365)),
                      firstDate:
                          DateTime.now().subtract(const Duration(days: 30)),
                      lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
                    );
                    if (picked != null) {
                      setDialogState(() => selectedExpiry = picked);
                    }
                  },
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: stockCtrl,
                        keyboardType: TextInputType.number,
                        decoration:
                            const InputDecoration(labelText: 'Initial Stock'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: thresholdCtrl,
                        keyboardType: TextInputType.number,
                        decoration:
                            const InputDecoration(labelText: 'Reorder Alert'),
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: supplierCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Supplier / Distributor',
                  ),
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
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Medicine brand name is required.'),
                    ),
                  );
                  return;
                }

                if (_clinicId == null) return;

                final stock = int.tryParse(stockCtrl.text.trim()) ?? 0;
                final threshold = int.tryParse(thresholdCtrl.text.trim()) ?? 10;
                final expStr = selectedExpiry != null
                    ? '${selectedExpiry!.year}-${selectedExpiry!.month.toString().padLeft(2, '0')}-${selectedExpiry!.day.toString().padLeft(2, '0')}'
                    : null;

                await _inventoryRepo.addItem(
                  clinicId: _clinicId!,
                  medicineName: name,
                  genericName: genericCtrl.text.trim(),
                  composition: compCtrl.text.trim(),
                  dosageForm: dosageForm,
                  batchNumber: batchCtrl.text.trim(),
                  expiryDate: expStr,
                  stockQuantity: stock,
                  reorderThreshold: threshold,
                  supplier: supplierCtrl.text.trim(),
                );

                if (ctx.mounted) Navigator.pop(ctx);
                _loadInventory();
              },
              child: const Text('Add Medicine'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lowCount = _lowStockItems.length;
    final expCount = _expiringSoonItems.length;
    final totalAlerts = lowCount + expCount;

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('Catalog & Inventory'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadInventory,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: ColorTokens.primaryBlue,
          unselectedLabelColor: ColorTokens.textSecondary,
          indicatorColor: ColorTokens.primaryBlue,
          tabs: [
            const Tab(text: 'Clinic Inventory'),
            const Tab(text: 'Medicine Catalog'),
            Tab(
              text: totalAlerts > 0
                  ? 'Alerts ($totalAlerts)'
                  : 'Regular Alerts',
            ),
            const Tab(text: 'Supplier Info'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddMedicineDialog(),
        backgroundColor: ColorTokens.primaryBlue,
        icon: const Icon(Icons.add_rounded, color: Colors.white),
        label: const Text(
          'Add Medicine',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildInventoryTab(),
                _buildMedicineCatalogTab(),
                _buildAlertsTab(),
                _buildSuppliersTab(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInventoryTab() {
    final totalSkus = _allItems.length;
    final lowStockCount = _lowStockItems.length;
    final expiringSoonCount = _expiringSoonItems.length;

    return RefreshIndicator(
      onRefresh: _loadInventory,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              _kpiBox(
                value: '$totalSkus',
                label: 'Total Medicines',
                color: ColorTokens.darkNavy,
              ),
              const SizedBox(width: 8),
              _kpiBox(
                value: '$lowStockCount',
                label: 'Low Stock Alerts',
                color: ColorTokens.warning,
              ),
              const SizedBox(width: 8),
              _kpiBox(
                value: '$expiringSoonCount',
                label: 'Expiring Soon',
                color: ColorTokens.error,
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search medicines by brand, generic, batch, or supplier...',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: ColorTokens.border),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
            ),
            onChanged: (_) => setState(_applyFilters),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('All Items'),
                  selected: _activeFilter == 'all',
                  onSelected: (_) => setState(() {
                    _activeFilter = 'all';
                    _applyFilters();
                  }),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Low Stock'),
                  selected: _activeFilter == 'low_stock',
                  onSelected: (_) => setState(() {
                    _activeFilter = 'low_stock';
                    _applyFilters();
                  }),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Expiring Soon'),
                  selected: _activeFilter == 'expiring_soon',
                  onSelected: (_) => setState(() {
                    _activeFilter = 'expiring_soon';
                    _applyFilters();
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_filteredItems.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Column(
                  children: [
                    const Icon(
                      Icons.inventory_2_outlined,
                      size: 54,
                      color: ColorTokens.muted,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'No Medicine Records Found',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: ColorTokens.darkNavy,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Add medicines manually or import directly from the Medicine Catalog tab.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: ColorTokens.muted, fontSize: 13),
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: () => _tabController.animateTo(1),
                      icon: const Icon(Icons.menu_book_rounded, size: 18),
                      label: const Text('Browse Medicine Catalog'),
                    ),
                  ],
                ),
              ),
            )
          else
            ..._filteredItems.map(_buildInventoryItemCard),
          const SizedBox(height: 60),
        ],
      ),
    );
  }

  Widget _kpiBox({
    required String value,
    required String label,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ColorTokens.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: ColorTokens.muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInventoryItemCard(Map<String, dynamic> item) {
    final name = (item['medicine_name'] ?? 'Unnamed Medicine').toString();
    final generic = (item['generic_name'] ?? '').toString();
    final composition = (item['composition'] ?? '').toString();
    final dosageForm = (item['dosage_form'] ?? 'Tablet').toString();
    final stock = (item['stock_quantity'] as num?)?.toInt() ?? 0;
    final threshold = (item['reorder_threshold'] as num?)?.toInt() ?? 10;
    final batch = (item['batch_number'] ?? 'N/A').toString();
    final expiry = (item['expiry_date'] ?? 'N/A').toString();
    final supplier = (item['supplier'] ?? '').toString().trim();

    final isLow = stock <= threshold;
    final isOut = stock == 0;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ColorTokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: isOut
                      ? ColorTokens.error.withValues(alpha: 0.12)
                      : isLow
                          ? ColorTokens.lightWarning
                          : ColorTokens.lightGreen,
                  child: Icon(
                    Icons.medication_outlined,
                    color: isOut
                        ? ColorTokens.error
                        : isLow
                            ? ColorTokens.warning
                            : ColorTokens.careGreen,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: ColorTokens.darkNavy,
                        ),
                      ),
                      if (generic.isNotEmpty || composition.isNotEmpty)
                        Text(
                          [
                            if (generic.isNotEmpty) generic,
                            if (composition.isNotEmpty) composition,
                          ].join(' • '),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: ColorTokens.muted,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        'Batch: $batch • Expiry: $expiry${supplier.isNotEmpty ? ' • $supplier' : ''}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: ColorTokens.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isOut
                        ? ColorTokens.error.withValues(alpha: 0.12)
                        : isLow
                            ? ColorTokens.lightWarning
                            : ColorTokens.lightGreen,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    isOut
                        ? 'OUT OF STOCK'
                        : isLow
                            ? 'LOW STOCK'
                            : 'IN STOCK',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: isOut
                          ? ColorTokens.error
                          : isLow
                              ? ColorTokens.warning
                              : ColorTokens.careGreen,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1, color: ColorTokens.border),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Available Stock: $stock $dosageForm',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: isOut ? ColorTokens.error : ColorTokens.darkNavy,
                  ),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.sync_alt_rounded, size: 16),
                  label: const Text('Adjust Stock'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                  onPressed: () => _showAdjustStockDialog(item),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMedicineCatalogTab() {
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Column(
            children: [
              TextField(
                controller: _catalogSearchController,
                onChanged: _onCatalogQueryChanged,
                onSubmitted: _searchCatalog,
                decoration: InputDecoration(
                  hintText: 'Search national medicine catalog by brand or generic...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: ColorTokens.background,
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: ColorTokens.border),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _dosageForms.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final form = _dosageForms[idx];
                    final selected = _selectedDosageForm == form;
                    return ChoiceChip(
                      label: Text(form),
                      selected: selected,
                      onSelected: (_) {
                        setState(() => _selectedDosageForm = form);
                        _searchCatalog(_catalogSearchController.text);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _catalogLoading
              ? const Center(child: CircularProgressIndicator())
              : _catalogResults.isEmpty
                  ? const Center(
                      child: Text(
                        'No catalog medicines matched your search.',
                        style: TextStyle(color: ColorTokens.muted),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
                      itemCount: _catalogResults.length,
                      itemBuilder: (_, i) {
                        final med = _catalogResults[i];
                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: const BorderSide(color: ColorTokens.border),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            med.name,
                                            style: const TextStyle(
                                              fontSize: 15.5,
                                              fontWeight: FontWeight.w800,
                                              color: ColorTokens.darkNavy,
                                            ),
                                          ),
                                          if (med.genericName.isNotEmpty)
                                            Text(
                                              '${med.genericName} • ${med.dosageForm} (${med.strength})',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: ColorTokens.textSecondary,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: ColorTokens.lightGreen,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        med.verificationStatus.displayName,
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: ColorTokens.careGreen,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if ((med.manufacturer ?? '').isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Manufacturer: ${med.manufacturer}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: ColorTokens.muted,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    TextButton(
                                      onPressed: () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => MedicineDetailsScreen(
                                              medicine: med,
                                              role: 'clinic',
                                            ),
                                          ),
                                        );
                                      },
                                      child: const Text('View Details'),
                                    ),
                                    const SizedBox(width: 8),
                                    ElevatedButton.icon(
                                      onPressed: () =>
                                          _showAddMedicineDialog(prefill: med),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: ColorTokens.primaryBlue,
                                        foregroundColor: Colors.white,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      icon: const Icon(Icons.add_rounded, size: 16),
                                      label: const Text('Add to Stock'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildAlertsTab() {
    final lowItems = _lowStockItems;
    final expItems = _expiringSoonItems;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      children: [
        const Text(
          'Low Stock Alerts',
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
            color: ColorTokens.darkNavy,
          ),
        ),
        const SizedBox(height: 8),
        if (lowItems.isEmpty)
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: ColorTokens.border),
            ),
            child: const ListTile(
              leading: Icon(Icons.check_circle_outline, color: ColorTokens.careGreen),
              title: Text('All stocked items are above reorder thresholds'),
            ),
          )
        else
          ...lowItems.map((it) {
            final stock = (it['stock_quantity'] as num?)?.toInt() ?? 0;
            final threshold = (it['reorder_threshold'] as num?)?.toInt() ?? 10;
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: ColorTokens.warning.withValues(alpha: 0.4)),
              ),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: ColorTokens.lightWarning,
                  child: Icon(Icons.warning_amber_rounded, color: ColorTokens.warning),
                ),
                title: Text(
                  (it['medicine_name'] ?? 'Medicine').toString(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  'Remaining: $stock (Threshold: $threshold)',
                ),
                trailing: TextButton(
                  onPressed: () => _showAdjustStockDialog(it),
                  child: const Text('Restock'),
                ),
              ),
            );
          }),
        const SizedBox(height: 18),
        const Text(
          'Expiring Within 90 Days',
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
            color: ColorTokens.darkNavy,
          ),
        ),
        const SizedBox(height: 8),
        if (expItems.isEmpty)
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: ColorTokens.border),
            ),
            child: const ListTile(
              leading: Icon(Icons.event_available_rounded, color: ColorTokens.careGreen),
              title: Text('No batches expiring within the next 90 days'),
            ),
          )
        else
          ...expItems.map((it) {
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: ColorTokens.error.withValues(alpha: 0.35)),
              ),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: ColorTokens.error.withValues(alpha: 0.12),
                  child: const Icon(Icons.schedule_rounded, color: ColorTokens.error),
                ),
                title: Text(
                  (it['medicine_name'] ?? 'Medicine').toString(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  'Batch: ${it['batch_number'] ?? 'N/A'} • Expiry: ${it['expiry_date'] ?? 'N/A'}',
                ),
                trailing: TextButton(
                  onPressed: () => _showAdjustStockDialog(it),
                  child: const Text('Review'),
                ),
              ),
            );
          }),
        const SizedBox(height: 18),
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: ColorTokens.border),
          ),
          child: const Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.gpp_maybe_outlined, color: ColorTokens.error),
                    SizedBox(width: 8),
                    Text(
                      'Regulatory & Safety Advisories',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: ColorTokens.darkNavy,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                Text(
                  '• Schedule H1 Audit: Maintain registers for antibacterial & anti-TB dispensations.\n'
                  '• Fixed-Dose Combination Compliance: Dispense only CDSCO-notified compliant formulations.\n'
                  '• Adverse Drug Reaction (ADR) Reporting: Report suspected events to PvPI (1800-180-3024).',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ColorTokens.textSecondary,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSuppliersTab() {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final it in _allItems) {
      final supplier = (it['supplier'] ?? '').toString().trim();
      final key = supplier.isNotEmpty ? supplier : 'Unassigned Supplier';
      grouped.putIfAbsent(key, () => []).add(it);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      children: [
        Card(
          elevation: 0,
          color: ColorTokens.lightBlue,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: ColorTokens.primaryBlue.withValues(alpha: 0.25)),
          ),
          child: const Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.local_shipping_rounded,
                      color: ColorTokens.primaryBlue,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Authorized Pharmaceutical Distribution',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: ColorTokens.darkNavy,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                Text(
                  'Source procurement strictly through licensed wholesale distributors (Form 20B/21B). '
                  'Maintain cold-chain verification records, batch certificates, and physical pack integrity logs.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ColorTokens.darkNavy,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Active Clinic Suppliers',
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
            color: ColorTokens.darkNavy,
          ),
        ),
        const SizedBox(height: 8),
        if (grouped.isEmpty)
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: ColorTokens.border),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const Icon(
                    Icons.store_mall_directory_outlined,
                    size: 40,
                    color: ColorTokens.muted,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'No Suppliers Recorded Yet',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Suppliers automatically appear here as you add stock items with distributor info.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: ColorTokens.muted),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => _showAddMedicineDialog(),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add Stock with Supplier'),
                  ),
                ],
              ),
            ),
          )
        else
          ...grouped.entries.map((entry) {
            final items = entry.value;
            final totalUnits = items.fold<int>(
              0,
              (acc, it) => acc + ((it['stock_quantity'] as num?)?.toInt() ?? 0),
            );
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: ColorTokens.border),
              ),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: ColorTokens.lightBlue,
                  child: Icon(
                    Icons.local_shipping_outlined,
                    color: ColorTokens.primaryBlue,
                  ),
                ),
                title: Text(
                  entry.key,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
                subtitle: Text(
                  '${items.length} SKU(s) • $totalUnits total units in stock',
                ),
                trailing: TextButton(
                  onPressed: () => _showAddMedicineDialog(
                    prefillSupplier:
                        entry.key == 'Unassigned Supplier' ? '' : entry.key,
                  ),
                  child: const Text('Add Stock'),
                ),
              ),
            );
          }),
      ],
    );
  }
}
