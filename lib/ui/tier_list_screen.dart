import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants.dart';
import '../models/chocolate_item.dart';
import '../services/catalog_service.dart';
import '../services/price_normalizer.dart';
import '../services/storage_service.dart';
import '../services/sync_service.dart';
import '../services/tier_calculator.dart';
import '../services/update_service.dart';
import 'price_webview_screen.dart';

enum SugarFilter { all, withSugar, sugarFree }
enum _ChangelogTab { changed, unchanged, outOfStock }

class TierListScreen extends StatefulWidget {
  const TierListScreen({super.key});

  @override
  State<TierListScreen> createState() => _TierListScreenState();
}

class _TierListScreenState extends State<TierListScreen> {
  final StorageService _storage = StorageService();
  late final CatalogService _catalogService = CatalogService(_storage);
  final SyncService _syncService = SyncService();
  final UpdateService _updateService = UpdateService();

  static const Map<String, Color> _tierColors = {
    'Отлично': Color(0xFF22C55E),
    'Хорошо': Color(0xFF84CC16),
    'Норм': Color(0xFFF59E0B),
    'Трэш': Color(0xFFEF4444),
  };

  bool _loading = true;
  bool _headerExpanded = true; // Всегда раскрыта по умолчанию, ручное сворачивание
  bool _isTier2 = false; // false = Тир 1: Качество, true = Тир 2: Выгода

  Map<String, ChocolateItem> _baseCatalogBySku = {};
  List<ChocolateItem> _allItems = [];
  List<String> _allTypes = [];
  Set<String> _selectedTypes = {};
  SugarFilter _sugarFilter = SugarFilter.all;
  List<PriceRefreshReport> _refreshHistory = [];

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
    final healed = await _storage.healCorruptedCacheIfNeeded(
      storeId: store.storeId,
      catalogItems: catalog.items,
    );
    final cachedPrices = await _storage.loadPriceCache(store.storeId);
    final history = await _storage.loadRefreshHistory();

    final baseBySku = {for (final it in catalog.items) it.sku: it};
    final merged = catalog.items.map((item) {
      var updated = item;
      if (overrides.containsKey(item.sku)) {
        updated = updated.copyWith(tier1: overrides[item.sku]);
      }
      final rawSnap = cachedPrices[item.sku];
      if (rawSnap != null) {
        final snap = StorageService.sanitizeSnapshot(
          rawSnap,
          item,
          onRepaired: () {},
        )!;
        updated = updated.copyWith(
          priceCard: snap.priceCard > 0 ? snap.priceCard : updated.priceCard,
          priceReg: snap.priceReg > 0 ? snap.priceReg : updated.priceReg,
          priceLast: snap.effectivePrice > 0 ? snap.effectivePrice : updated.priceLast,
          inStock: snap.inStock,
          fullComposition: snap.fullComposition.isNotEmpty
              ? snap.fullComposition
              : updated.fullComposition,
          updatedAt: snap.updatedAt,
        );
      }
      return updated;
    }).toList();

    final types = merged.map((e) => e.type).toSet().toList()..sort();

    if (!mounted) return;
    setState(() {
      _selectedStore = store;
      _baseCatalogBySku = baseBySku;
      _allItems = merged;
      _allTypes = types;
      _selectedTypes = types.toSet();
      _refreshHistory = history;
      _catalogSource = '${catalog.sourceLabel} · ${catalog.items.length} SKU';
      _loading = false;
      if (healed) {
        _statusText = 'Обнаружен повреждённый кэш цен (копейки) — автоматически сброшен к базе.';
      }
    });

    _checkUpdates(silent: true);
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
    final result = await Navigator.push<Map<String, PriceSnapshot>>(
      context,
      MaterialPageRoute(
        builder: (_) => PriceWebViewScreen(
          store: _selectedStore,
          items: _allItems,
        ),
      ),
    );
    if (result == null || result.isEmpty) return;

    // Считаем журнал изменений цен до перезаписи (с авто-защитой от битых старых цен)
    final changes = <PriceChangeItem>[];
    final unchangedItems = <PriceChangeItem>[];
    final outOfStockItems = <PriceChangeItem>[];
    final sanitizedResult = <String, PriceSnapshot>{};

    final bySku = {for (final it in _allItems) it.sku: it};
    result.forEach((sku, rawSnap) {
      final oldItem = bySku[sku];
      if (oldItem == null) return;
      final baseItem = _baseCatalogBySku[sku] ?? oldItem;
      final basePrice = baseItem.effectivePrice;

      final snap = StorageService.sanitizeSnapshot(
        rawSnap,
        baseItem,
        onRepaired: () {},
      )!;
      sanitizedResult[sku] = snap;

      final oldPrice = PriceNormalizer.sanitizeCachedPrice(
        oldItem.effectivePrice,
        basePrice,
      );
      final newPrice = snap.effectivePrice > 0
          ? PriceNormalizer.sanitizeCachedPrice(snap.effectivePrice, basePrice)
          : oldPrice;
      final newT2 = TierCalculator.calculateTier2(
        tier1: oldItem.tier1,
        priceRub: newPrice,
        weightG: oldItem.weightG,
      );
      final entry = PriceChangeItem(
        sku: sku,
        name: oldItem.name,
        oldPrice: oldPrice,
        newPrice: newPrice,
        newTier2: newT2,
        inStock: snap.inStock,
      );

      if (!snap.inStock) {
        outOfStockItems.add(entry);
      }

      final priceChanged = (newPrice - oldPrice).abs() >= 0.01;
      final stockChanged = oldItem.inStock != snap.inStock;
      if (priceChanged || stockChanged) {
        changes.add(entry);
      } else {
        unchangedItems.add(entry);
      }
    });

    final report = PriceRefreshReport(
      timestampIso: DateTime.now().toUtc().toIso8601String(),
      storeLabel: _selectedStore.displayLabel,
      updatedCount: changes.length,
      unchangedCount: unchangedItems.length,
      outOfStockCount: outOfStockItems.length,
      changes: changes,
      unchangedItems: unchangedItems,
      outOfStockItems: outOfStockItems,
    );

    if (!mounted) return;
    // Показываем ПРЕДПРОСМОТР изменений ДО сохранения: пользователь жмёт «Применить» или «Отмена»
    final confirmed = await _showChangelogDialog(latest: report, isPreview: true);
    if (confirmed != true || !mounted) {
      setState(() => _statusText = 'Обновление цен отменено — прежние цены сохранены.');
      return;
    }

    final existing = await _storage.loadPriceCache(_selectedStore.storeId);
    final sanitizedExisting = <String, PriceSnapshot>{};
    existing.forEach((sku, snap) {
      final clean = StorageService.sanitizeSnapshot(
        snap,
        _baseCatalogBySku[sku],
        onRepaired: () {},
      );
      if (clean != null) sanitizedExisting[sku] = clean;
    });
    sanitizedExisting.addAll(sanitizedResult);
    await _storage.savePriceCache(_selectedStore.storeId, sanitizedExisting);
    await _storage.prependRefreshReport(report);
    await _bootstrap();

    if (!mounted) return;
    setState(() {
      _statusText = 'Цены применены: изменилось ${report.updatedCount}, без изменений ${report.unchangedCount}.';
    });

    // Автоматическая отправка в Google Таблицу, если в Настройках указан URL Apps Script
    final gasUrl = await _storage.loadGasSyncUrl();
    if (gasUrl.isNotEmpty) {
      setState(() => _statusText = 'Отправка обновлённых цен в Google Таблицу...');
      final syncRes = await _syncService.pushPricesToSheet(
        gasWebAppUrl: gasUrl,
        store: _selectedStore,
        items: _allItems,
        report: report,
      );
      if (!mounted) return;
      setState(() => _statusText = syncRes.message);
    } else {
      setState(() {
        _statusText =
            'Цены применены (изм.: ${report.updatedCount}). Для синхронизации с таблицей укажите URL Apps Script в Настройках.';
      });
    }
  }

  Future<void> _onManualSyncToSheet() async {
    final gasUrl = await _storage.loadGasSyncUrl();
    if (gasUrl.trim().isEmpty) {
      if (!mounted) return;
      setState(() {
        _statusText = 'URL Apps Script не указан — добавьте ссылку в Настройках (шестерёнка).';
      });
      await _showSettingsDialog();
      return;
    }
    if (!mounted) return;
    setState(() => _statusText = 'Отправка цен в Google Таблицу...');
    final latestReport = _refreshHistory.isNotEmpty ? _refreshHistory.first : null;
    final syncRes = await _syncService.pushPricesToSheet(
      gasWebAppUrl: gasUrl,
      store: _selectedStore,
      items: _allItems,
      report: latestReport,
    );
    if (!mounted) return;
    setState(() => _statusText = syncRes.message);
  }

  Widget _buildChangelogTabChip({
    required String label,
    required bool selected,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? accentColor.withValues(alpha: 0.2)
                : const Color(0xFF1D212B),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? accentColor : const Color(0xFF2A303E),
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? Colors.white : const Color(0xFFD0D5DD),
            ),
          ),
        ),
      ),
    );
  }

  Future<bool?> _showChangelogDialog({PriceRefreshReport? latest, bool isPreview = false}) {
    final report = latest ?? (_refreshHistory.isNotEmpty ? _refreshHistory.first : null);
    var activeTab = _ChangelogTab.changed;

    return showDialog<bool>(
      context: context,
      barrierDismissible: !isPreview,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          List<PriceChangeItem> activeItems = const [];
          int tabCount = 0;
          String emptyMessage = '';

          if (report != null) {
            switch (activeTab) {
              case _ChangelogTab.changed:
                activeItems = report.changes;
                tabCount = report.updatedCount;
                emptyMessage = 'Ни одна цена не изменилась.';
                break;
              case _ChangelogTab.unchanged:
                activeItems = report.unchangedItems;
                tabCount = report.unchangedCount;
                emptyMessage = tabCount > 0
                    ? 'В этой записи журнала сохранён только счётчик. После следующего обновления цен здесь появится полный список.'
                    : 'Все позиции изменились.';
                break;
              case _ChangelogTab.outOfStock:
                activeItems = report.outOfStockItems;
                tabCount = report.outOfStockCount;
                emptyMessage = tabCount > 0
                    ? 'В этой записи журнала сохранён только счётчик. После следующего обновления цен здесь появится полный список.'
                    : 'Все позиции в наличии.';
                break;
            }
          }

          return AlertDialog(
            title: Text(isPreview ? 'Предпросмотр изменений цен' : 'Журнал изменений цен'),
            content: SizedBox(
              width: 500,
              child: report == null
                  ? const Text('Обновлений цен ещё не было. Нажмите «Обновить цены», чтобы увидеть статистику изменений.')
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${report.shortTimestamp} · ${report.storeLabel}',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF98A2B3)),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _buildChangelogTabChip(
                              label: 'Изменилось: ${report.updatedCount}',
                              selected: activeTab == _ChangelogTab.changed,
                              accentColor: const Color(0xFF22C55E),
                              onTap: () => setDialogState(() => activeTab = _ChangelogTab.changed),
                            ),
                            _buildChangelogTabChip(
                              label: 'Без изменений: ${report.unchangedCount}',
                              selected: activeTab == _ChangelogTab.unchanged,
                              accentColor: const Color(0xFF60A5FA),
                              onTap: () => setDialogState(() => activeTab = _ChangelogTab.unchanged),
                            ),
                            _buildChangelogTabChip(
                              label: 'Нет в наличии: ${report.outOfStockCount}',
                              selected: activeTab == _ChangelogTab.outOfStock,
                              accentColor: const Color(0xFFEF4444),
                              onTap: () => setDialogState(() => activeTab = _ChangelogTab.outOfStock),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (activeItems.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              emptyMessage,
                              style: const TextStyle(fontSize: 13, color: Color(0xFFD0D5DD)),
                            ),
                          )
                        else
                          Flexible(
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: activeItems.length,
                              separatorBuilder: (_, __) => const Divider(height: 10),
                              itemBuilder: (_, idx) {
                                final c = activeItems[idx];
                                final String subtitle;
                                final Color color;

                                if (activeTab == _ChangelogTab.changed) {
                                  final up = c.diffRub > 0;
                                  color = !c.inStock
                                      ? const Color(0xFFEF4444)
                                      : (up ? const Color(0xFFEF4444) : const Color(0xFF22C55E));
                                  final sign = c.diffRub > 0 ? '+' : '';
                                  subtitle =
                                      '${c.oldPrice.toStringAsFixed(0)} → ${c.newPrice.toStringAsFixed(0)} ₽ '
                                      '($sign${c.diffRub.toStringAsFixed(0)} ₽, $sign${c.diffPct.toStringAsFixed(1)}%) '
                                      '· Т2: ${c.newTier2}${c.inStock ? "" : " · Нет в наличии"}';
                                } else if (activeTab == _ChangelogTab.unchanged) {
                                  color = c.inStock ? const Color(0xFF98A2B3) : const Color(0xFFEF4444);
                                  subtitle =
                                      'Цена: ${c.oldPrice.toStringAsFixed(0)} ₽ · Т2: ${c.newTier2}'
                                      ' · ${c.inStock ? "В наличии" : "Нет в наличии"}';
                                } else {
                                  color = const Color(0xFFEF4444);
                                  subtitle =
                                      'Прежняя цена: ${c.oldPrice.toStringAsFixed(0)} ₽ · Т2: ${c.newTier2} · Нет в наличии';
                                }

                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      c.name,
                                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitle,
                                      style: TextStyle(fontSize: 12, color: color),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                      ],
                    ),
            ),
            actions: isPreview
                ? [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Отмена'),
                    ),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.check),
                      label: const Text('Применить'),
                    ),
                  ]
                : [
                    TextButton.icon(
                      onPressed: () async {
                        Navigator.pop(ctx, false);
                        await _resetPriceCacheWithConfirm();
                      },
                      icon: const Icon(Icons.delete_outline, color: Color(0xFFEF4444)),
                      label: const Text(
                        'Сбросить кэш цен',
                        style: TextStyle(color: Color(0xFFEF4444)),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Закрыть'),
                    ),
                  ],
          );
        },
      ),
    );
  }

  Future<void> _checkUpdates({bool silent = false}) async {
    if (!silent) {
      setState(() => _statusText = 'Проверка обновлений...');
    }
    final release = await _updateService.checkForUpdate();
    if (!mounted) return;
    if (release == null) {
      if (!silent) {
        setState(() => _statusText = 'Установлена актуальная версия v$kAppVersion.');
      }
      return;
    }

    final shouldUpdate = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Доступна версия ${release.tag}'),
        content: SingleChildScrollView(
          child: Text(release.notes),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Позже'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.system_update_alt),
            label: const Text('Обновить'),
          ),
        ],
      ),
    );
    if (shouldUpdate != true || !mounted) return;

    double progress = 0.0;
    String status = 'Скачивание обновления...';
    StateSetter? setModalState;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDialog) {
          setModalState = setStateDialog;
          return AlertDialog(
            title: Text('Обновление до ${release.tag}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: progress > 0 ? progress : null),
                const SizedBox(height: 10),
                Text(status, style: const TextStyle(fontSize: 13)),
              ],
            ),
          );
        },
      ),
    );

    try {
      await _updateService.downloadAndInstall(
        release: release,
        onProgress: (p, msg) {
          progress = p;
          status = msg;
          setModalState?.call(() {});
        },
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        Navigator.pop(context);
        setState(() => _statusText = 'Ошибка обновления: $e');
      }
    }
  }

  Future<void> _resetPriceCacheWithConfirm() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Сбросить кэш цен?'),
        content: const Text(
          'Локальные обновлённые цены и журнал для текущего магазина будут очищены. '
          'Вернутся проверенные цены из встроенной базы.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Сбросить'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _storage.clearPriceCache(_selectedStore.storeId);
    await _storage.clearRefreshHistory();
    await _bootstrap();
    if (!mounted) return;
    setState(() => _statusText = 'Кэш цен сброшен к встроенной базе.');
  }

  Future<void> _showSettingsDialog() async {
    final currentGas = await _storage.loadGasSyncUrl();
    final currentCatalog = await _storage.loadRemoteCatalogUrl();
    final gasCtrl = TextEditingController(text: currentGas);
    final catCtrl = TextEditingController(text: currentCatalog);
    if (!mounted) return;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Настройки'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Это необязательно: приложение работает само по себе. '
                  'Ссылки нужны только если вы хотите синхронизировать цены с Google Таблицей.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF98A2B3)),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: gasCtrl,
                  decoration: const InputDecoration(
                    labelText: 'URL Google Apps Script (отправка цен)',
                    hintText: 'https://script.google.com/macros/s/.../exec',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: catCtrl,
                  decoration: const InputDecoration(
                    labelText: 'URL базы JSON (свежие оценки Тир 1)',
                    hintText: 'https://raw.githubusercontent.com/.../catalog_v1.json',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'reset_cache'),
            child: const Text(
              'Сбросить кэш цен',
              style: TextStyle(color: Color(0xFFEF4444)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Отмена'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, 'pull'),
            child: const Text('Загрузить базу'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );

    if (action == null || action == 'cancel') return;
    if (action == 'reset_cache') {
      await _resetPriceCacheWithConfirm();
      return;
    }

    await _storage.saveGasSyncUrl(gasCtrl.text.trim());
    await _storage.saveRemoteCatalogUrl(catCtrl.text.trim());

    if (action == 'pull' && catCtrl.text.trim().isNotEmpty) {
      setState(() => _statusText = 'Загрузка базы...');
      try {
        await _catalogService.fetchFromUrl(catCtrl.text.trim());
        await _bootstrap();
        if (!mounted) return;
        setState(() => _statusText = 'База успешно обновлена.');
      } catch (e) {
        if (!mounted) return;
        setState(() => _statusText = 'Ошибка загрузки базы: $e');
      }
    } else if (action == 'save') {
      if (!mounted) return;
      setState(() => _statusText = 'Настройки сохранены.');
    }
  }

  void _showItemDetails(ChocolateItem item) {
    final t2 = TierCalculator.calculateTier2(
      tier1: item.tier1,
      priceRub: item.effectivePrice,
      weightG: item.weightG,
    );
    final rawCompText = item.fullComposition.trim().isNotEmpty
        ? item.fullComposition.trim()
        : 'Полный текст состава ещё не загружен с карточки товара';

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
                  if (!item.inStock)
                    const Chip(
                      backgroundColor: Color(0xFF451A1A),
                      label: Text(
                        'Нет в наличии',
                        style: TextStyle(color: Color(0xFFEF4444)),
                      ),
                    ),
                  Chip(
                    label: Text(
                      '${item.effectivePrice.toStringAsFixed(2)} ₽ '
                      '(${item.pricePerGram.toStringAsFixed(2)} ₽/г)',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Блок 1: Полный состав (с сайта lenta.com)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1D212B),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF2A303E)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Полный состав (с сайта lenta.com)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF98A2B3)),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rawCompText,
                      style: TextStyle(
                        fontSize: 13,
                        color: item.fullComposition.trim().isNotEmpty
                            ? const Color(0xFFE4E7EC)
                            : const Color(0xFF98A2B3),
                        fontStyle: item.fullComposition.trim().isNotEmpty
                            ? FontStyle.normal
                            : FontStyle.italic,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              // Блок 2: Наш разбор / почему такой тир
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1D212B),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF2A303E)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Наш разбор / почему такой тир',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF22C55E)),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.composition.isEmpty ? 'Нет комментария' : item.composition,
                      style: const TextStyle(fontSize: 13, color: Color(0xFFE4E7EC)),
                    ),
                    if (item.tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: item.tags
                            .map((t) => Chip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(t, style: const TextStyle(fontSize: 11)),
                                ))
                            .toList(),
                      ),
                    ],
                  ],
                ),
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
    final latestReport = _refreshHistory.isNotEmpty ? _refreshHistory.first : null;
    final lastUpdatedLine = latestReport != null
        ? 'Обновлено: ${latestReport.shortTimestamp} · изм. ${latestReport.updatedCount}'
        : _catalogSource;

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
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                'Тир-лист шоколада Lenta (${visible.length}/${_allItems.length})',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'v$kAppVersion',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF98A2B3),
                              ),
                            ),
                          ],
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
                      '$lastUpdatedLine · Магазин: ${_selectedStore.displayLabel}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF98A2B3)),
                    ),
                    const SizedBox(height: 8),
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
                        Tooltip(
                          message: 'Активный магазин: ${_selectedStore.displayLabel}',
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1D212B),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF2A303E)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.store_outlined,
                                  size: 15,
                                  color: Color(0xFF22C55E),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _selectedStore.shortLabel,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFFE4E7EC),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: _onUpdatePrices,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Обновить цены'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _showChangelogDialog(),
                          icon: const Icon(Icons.history, size: 16),
                          label: const Text('Журнал цен'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _onManualSyncToSheet,
                          icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                          label: const Text('Отправить в таблицу'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _checkUpdates(silent: false),
                          icon: const Icon(Icons.system_update, size: 16),
                          label: const Text('Обновления'),
                        ),
                        IconButton(
                          tooltip: 'Настройки',
                          onPressed: _showSettingsDialog,
                          icon: const Icon(Icons.settings, size: 20),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Тип:',
                          style: TextStyle(fontSize: 12, color: Color(0xFF98A2B3)),
                        ),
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
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Сахар:',
                          style: TextStyle(fontSize: 12, color: Color(0xFF98A2B3)),
                        ),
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
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final avail = constraints.maxWidth - 46;
                  final cardWidth = avail < 360
                      ? ((avail - 8) / 2).clamp(130.0, 200.0)
                      : 174.0;
                  return ListView(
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
                                              .map((it) => _buildCard(it, color, cardWidth))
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
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(ChocolateItem item, Color tierColor, double width) {
    return InkWell(
      onTap: () => _showItemDetails(item),
      borderRadius: BorderRadius.circular(6),
      child: Opacity(
        opacity: item.inStock ? 1.0 : 0.62,
        child: Container(
          width: width,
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
              if (!item.inStock)
                const Padding(
                  padding: EdgeInsets.only(top: 3),
                  child: Text(
                    'Нет в наличии',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFEF4444),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
