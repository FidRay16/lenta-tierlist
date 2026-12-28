import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/chocolate_item.dart';
import '../services/catalog_service.dart';
import '../services/lenta_price_service.dart';
import '../services/storage_service.dart';
import '../services/tier_calculator.dart';

enum SugarFilter { all, withSugar, sugarFree }

class TierListScreen extends StatefulWidget {
  const TierListScreen({super.key});

  @override
  State<TierListScreen> createState() => _TierListScreenState();
}

class _TierListScreenState extends State<TierListScreen> {
  final StorageService _storage = StorageService();
  late final CatalogService _catalogService = CatalogService(_storage);
  final LentaPriceService _priceService = LentaPriceService();

  static const Map<String, Color> _tierColors = {
    'Отлично': Color(0xFF22C55E),
    'Хорошо': Color(0xFF84CC16),
    'Норм': Color(0xFFF59E0B),
    'Трэш': Color(0xFFEF4444),
  };

  static const List<StoreInfo> _presetStores = [
    StoreInfo.defaultBryansk,
    StoreInfo(city: 'Москва', address: 'Пример магазина (задаётся вручную)', storeId: '4161'),
    StoreInfo(city: 'Санкт-Петербург', address: 'Пример магазина', storeId: '3135'),
  ];

  bool _loading = true;
  bool _headerExpanded = true; // Всегда раскрыта по умолчанию, ручное сворачивание
  bool _isTier2 = false; // false = Тир 1: Качество, true = Тир 2: Выгода

  List<ChocolateItem> _allItems = [];
  List<String> _allTypes = [];
  Set<String> _selectedTypes = {};
  SugarFilter _sugarFilter = SugarFilter.all;

  StoreInfo _selectedStore = StoreInfo.defaultBryansk;
  String _catalogSource = '';
  String _statusText = '';

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final store = await _storage.loadSelectedStore();
    final catalog = await _catalogService.loadInitial();
    final overrides = await _storage.loadTier1Overrides();
    final cachedPrices = await _storage.loadPriceCache(store.storeId);

    final merged = catalog.items.map((item) {
      var updated = item;
      if (overrides.containsKey(item.sku)) {
        updated = updated.copyWith(tier1: overrides[item.sku]);
      }
      final snap = cachedPrices[item.sku];
      if (snap != null) {
        updated = updated.copyWith(
          priceCard: snap.priceCard,
          priceReg: snap.priceReg,
          priceLast: snap.effectivePrice,
          updatedAt: snap.updatedAt,
        );
      }
      return updated;
    }).toList();

    final types = merged.map((e) => e.type).toSet().toList()..sort();

    if (!mounted) return;
    setState(() {
      _selectedStore = store;
      _allItems = merged;
      _allTypes = types;
      _selectedTypes = types.toSet();
      _catalogSource = '${catalog.sourceLabel} · ${catalog.items.length} SKU';
      _loading = false;
    });
  }

  List<ChocolateItem> get _filteredItems {
    return _allItems.where((item) {
      if (!_selectedTypes.contains(item.type)) return false;
      if (_sugarFilter == SugarFilter.withSugar && item.sugarFree) return false;
      if (_sugarFilter == SugarFilter.sugarFree && !item.sugarFree) return false;
      return true;
    }).toList();
  }

  String _tierFor(ChocolateItem item) {
    if (!_isTier2) return item.tier1;
    return TierCalculator.calculateTier2(
      tier1: item.tier1,
      priceRub: item.effectivePrice,
      weightG: item.weightG,
    );
  }

  void _toggleAllTypes() {
    setState(() {
      if (_selectedTypes.length == _allTypes.length) {
        _selectedTypes.clear();
      } else {
        _selectedTypes = _allTypes.toSet();
      }
    });
  }

  Future<void> _onUpdatePrices() async {
    setState(() => _statusText = 'Проверяю прямой доступ к lenta.com...');
    final res = await _priceService.fetchDirect(
      store: _selectedStore,
      items: _allItems,
    );
    if (!mounted) return;
    setState(() => _statusText = res.message);

    if (res.blockedByAntiBot) {
      _showImportFallbackDialog(res.message);
    }
  }

  Future<void> _importPricesFromFile() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (picked == null || picked.files.single.path == null) return;

    final res = await _priceService.importFromJsonFile(picked.files.single.path!);
    if (res.success && res.prices.isNotEmpty) {
      await _storage.savePriceCache(_selectedStore.storeId, res.prices);
      await _bootstrap();
    }
    if (!mounted) return;
    setState(() => _statusText = res.message);
  }

  Future<void> _showImportFallbackDialog(String reason) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Антибот-защита lenta.com'),
        content: Text(
          '$reason\n\n'

          'Вы можете прямо сейчас загрузить JSON цен, собранный локальным '
          'скриптом tools/fetch_prices_playwright.py.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Закрыть'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _importPricesFromFile();
            },
            icon: const Icon(Icons.upload_file),
            label: const Text('Импортировать JSON'),
          ),
        ],
      ),
    );
  }

  Future<void> _showCatalogUrlDialog() async {
    final current = await _storage.loadRemoteCatalogUrl();
    final ctrl = TextEditingController(text: current);
    if (!mounted) return;
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Обновить базу catalog_v1.json'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'URL (например, GitHub Raw)',
            hintText: 'https://raw.githubusercontent.com/.../catalog_v1.json',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Загрузить'),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;

    setState(() => _statusText = 'Загружаю базу по URL...');
    try {
      await _catalogService.fetchFromUrl(url);
      await _bootstrap();
      if (!mounted) return;
      setState(() => _statusText = 'База успешно обновлена.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusText = 'Ошибка обновления базы: $e');
    }
  }

  Future<void> _selectStore(StoreInfo store) async {
    await _storage.saveSelectedStore(store);
    await _bootstrap();
  }

  void _showItemDetails(ChocolateItem item) {
    final t2 = TierCalculator.calculateTier2(
      tier1: item.tier1,
      priceRub: item.effectivePrice,
      weightG: item.weightG,
    );
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171A21),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                item.name,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(label: Text(item.type)),
                  Chip(label: Text(item.sugarFree ? 'Без сахара' : 'С сахаром')),
                  Chip(label: Text('Тир 1: ${item.tier1}')),
                  Chip(label: Text('Тир 2: $t2')),
                  Chip(
                    label: Text(
                      '${item.effectivePrice.toStringAsFixed(2)} ₽ '
                      '(${item.pricePerGram.toStringAsFixed(2)} ₽/г)',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Состав: ${item.composition.isEmpty ? "не указан" : item.composition}',
                style: const TextStyle(fontSize: 13, color: Color(0xFFD0D5DD)),
              ),
              const SizedBox(height: 8),
              Text(
                'SKU: ${item.sku} · Вес: ${item.weightG.toStringAsFixed(0)} г · '
                'Обычная: ${item.priceReg.toStringAsFixed(2)} ₽ · '
                'Карта №1: ${item.priceCard.toStringAsFixed(2)} ₽',
                style: const TextStyle(fontSize: 12, color: Color(0xFF98A2B3)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (item.url.isNotEmpty)
                    FilledButton.icon(
                      onPressed: () => launchUrl(
                        Uri.parse(item.url),
                        mode: LaunchMode.externalApplication,
                      ),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Открыть на lenta.com'),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Закрыть'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final visible = _filteredItems;
    final allSelected = _selectedTypes.length == _allTypes.length;

    final Map<String, List<ChocolateItem>> grouped = {
      for (final tier in TierCalculator.order) tier: [],
    };
    for (final item in visible) {
      final tier = _tierFor(item);
      (grouped[tier] ?? grouped['Трэш']!).add(item);
    }

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Шапка всегда раскрыта по умолчанию, сворачивается вручную
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: const BoxDecoration(
                color: Color(0xFF171A21),
                border: Border(bottom: BorderSide(color: Color(0xFF2A303E))),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Тир-лист шоколада Lenta (${visible.length}/${_allItems.length})',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () =>
                            setState(() => _headerExpanded = !_headerExpanded),
                        icon: Icon(
                          _headerExpanded
                              ? Icons.keyboard_arrow_up
                              : Icons.keyboard_arrow_down,
                          size: 18,
                        ),
                        label: Text(_headerExpanded ? 'Скрыть' : 'Меню'),
                      ),
                    ],
                  ),
                  if (_headerExpanded) ...[
                    Text(
                      '$_catalogSource · Магазин: ${_selectedStore.displayLabel}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF98A2B3)),
                    ),
                    const SizedBox(height: 8),
                    // Переключатель Тир 1 / Тир 2 и кнопки действий
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(
                              value: false,
                              label: Text('Тир 1: Качество'),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text('Тир 2: Выгода'),
                            ),
                          ],
                          selected: {_isTier2},
                          onSelectionChanged: (s) =>
                              setState(() => _isTier2 = s.first),
                        ),
                        DropdownButton<String>(
                          value: _presetStores
                                  .any((s) => s.storeId == _selectedStore.storeId)
                              ? _selectedStore.storeId
                              : null,
                          hint: Text(_selectedStore.city),
                          items: _presetStores
                              .map(
                                (s) => DropdownMenuItem(
                                  value: s.storeId,
                                  child: Text('${s.city} (${s.storeId})'),
                                ),
                              )
                              .toList(),
                          onChanged: (id) {
                            if (id == null) return;
                            final found =
                                _presetStores.firstWhere((s) => s.storeId == id);
                            _selectStore(found);
                          },
                        ),
                        FilledButton.icon(
                          onPressed: _onUpdatePrices,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Обновить цены'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _showCatalogUrlDialog,
                          icon: const Icon(Icons.cloud_download, size: 16),
                          label: const Text('База JSON'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // Группа фильтров 1: Тип + умная кнопка «Снять все / Выбрать все»
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text('Тип:',
                            style: TextStyle(fontSize: 12, color: Color(0xFF98A2B3))),
                        ActionChip(
                          label: Text(allSelected ? 'Снять все' : 'Выбрать все'),
                          onPressed: _toggleAllTypes,
                        ),
                        ..._allTypes.map(
                          (type) => FilterChip(
                            label: Text(type, style: const TextStyle(fontSize: 12)),
                            selected: _selectedTypes.contains(type),
                            onSelected: (selected) {
                              setState(() {
                                if (selected) {
                                  _selectedTypes.add(type);
                                } else {
                                  _selectedTypes.remove(type);
                                }
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // Группа фильтров 2: Сахар (независимая)
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text('Сахар:',
                            style: TextStyle(fontSize: 12, color: Color(0xFF98A2B3))),
                        ChoiceChip(
                          label: const Text('Все'),
                          selected: _sugarFilter == SugarFilter.all,
                          onSelected: (_) =>
                              setState(() => _sugarFilter = SugarFilter.all),
                        ),
                        ChoiceChip(
                          label: const Text('С сахаром'),
                          selected: _sugarFilter == SugarFilter.withSugar,
                          onSelected: (_) =>
                              setState(() => _sugarFilter = SugarFilter.withSugar),
                        ),
                        ChoiceChip(
                          label: const Text('Без сахара'),
                          selected: _sugarFilter == SugarFilter.sugarFree,
                          onSelected: (_) =>
                              setState(() => _sugarFilter = SugarFilter.sugarFree),
                        ),
                      ],
                    ),
                    if (_statusText.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        _statusText,
                        style: const TextStyle(fontSize: 11, color: Color(0xFFF59E0B)),
                      ),
                    ],
                  ],
                ],
              ),
            ),
            // Список тиров с цветной левой полосой
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(10),
                children: TierCalculator.order.map((tierName) {
                  final items = grouped[tierName] ?? [];
                  final color = _tierColors[tierName] ?? Colors.grey;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF171A21),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF2A303E)),
                    ),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Вертикальная цветная полоса слева на всю высоту тира
                          Container(
                            width: 6,
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(8),
                                bottomLeft: Radius.circular(8),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$tierName (${items.length})',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      color: color,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  if (items.isEmpty)
                                    const Text(
                                      'Нет позиций по текущим фильтрам',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF98A2B3),
                                      ),
                                    )
                                  else
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: items
                                          .map((it) => _buildCard(it, color))
                                          .toList(),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(ChocolateItem item, Color tierColor) {
    return InkWell(
      onTap: () => _showItemDetails(item),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 170,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFF1D212B),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF2A303E)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (item.photoUrl.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.network(
                  item.photoUrl,
                  height: 84,
                  width: double.infinity,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Container(
                    height: 84,
                    color: const Color(0xFF0F1115),
                    alignment: Alignment.center,
                    child: const Icon(Icons.image_not_supported, size: 22),
                  ),
                ),
              ),
            const SizedBox(height: 6),
            Text(
              item.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '${item.effectivePrice.toStringAsFixed(0)} ₽ · '
              '${item.pricePerGram.toStringAsFixed(2)} ₽/г',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: tierColor,
              ),
            ),
            Text(
              '${item.weightG.toStringAsFixed(0)} г · ${item.type}',
              style: const TextStyle(fontSize: 10, color: Color(0xFF98A2B3)),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
