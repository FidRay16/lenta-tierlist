import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants.dart';
import '../models/chocolate_item.dart';
import 'price_normalizer.dart';

/// Локальное хранилище настроек, активного магазина, кэша цен,
/// журнала изменений цен и правок Тир 1.
class StorageService {
  static const _kSelectedStore = 'selected_store_json';
  static const _kCatalogUrl = 'remote_catalog_url';
  static const _kGasSyncUrl = 'gas_sync_url';
  static const _kTier1Overrides = 'tier1_overrides_json';
  static const _kRefreshHistory = 'refresh_history_json';
  static const _kCacheSchemaVersion = 'price_cache_schema_version';

  /// Активный магазин всегда зафиксирован на Брянск (3313), чтобы исключить
  /// случайную перезапись цен между городами.
  Future<StoreInfo> loadSelectedStore() async {
    return StoreInfo.defaultBryansk;
  }

  Future<void> saveSelectedStore(StoreInfo store) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSelectedStore, jsonEncode(store.toJson()));
  }

  Future<String> loadRemoteCatalogUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kCatalogUrl) ?? '';
  }

  Future<void> saveRemoteCatalogUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCatalogUrl, url.trim());
  }

  Future<String> loadGasSyncUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kGasSyncUrl) ?? '';
  }

  Future<void> saveGasSyncUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kGasSyncUrl, url.trim());
  }

  Future<Map<String, String>> loadTier1Overrides() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kTier1Overrides);
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveTier1Override(String sku, String tier1) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await loadTier1Overrides();
    current[sku] = tier1;
    await prefs.setString(_kTier1Overrides, jsonEncode(current));
  }

  Future<List<PriceRefreshReport>> loadRefreshHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kRefreshHistory);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => PriceRefreshReport.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> prependRefreshReport(PriceRefreshReport report) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await loadRefreshHistory();
    final updated = [report, ...current];
    if (updated.length > 20) updated.removeRange(20, updated.length);
    await prefs.setString(
      _kRefreshHistory,
      jsonEncode(updated.map((r) => r.toJson()).toList()),
    );
  }

  Future<void> clearRefreshHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kRefreshHistory);
  }

  Future<File> _priceCacheFile(String storeId) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/prices_cache_$storeId.json');
  }

  /// Санитизация снимка цен относительно базовой цены каталога.
  /// Если цена в кэше аномально завышена (например, старые копейки ×100 у товара
  /// «Нет в наличии»), откатывает её к базовой цене из catalog_v1.json.
  static PriceSnapshot? sanitizeSnapshot(
    PriceSnapshot snap,
    ChocolateItem? baseItem, {
    required void Function() onRepaired,
  }) {
    final baseCard = baseItem?.priceCard ?? 0.0;
    final baseReg = baseItem?.priceReg ?? 0.0;
    final baseEff = baseItem?.effectivePrice ?? 0.0;

    final badCard = PriceNormalizer.isCorruptedPrice(snap.priceCard, baseEff);
    final badReg = PriceNormalizer.isCorruptedPrice(snap.priceReg, baseEff);
    final badEff = PriceNormalizer.isCorruptedPrice(snap.effectivePrice, baseEff);

    if (!badCard && !badReg && !badEff) {
      return snap;
    }

    onRepaired();
    return PriceSnapshot(
      priceCard: badCard ? (baseCard > 0 ? baseCard : baseEff) : snap.priceCard,
      priceReg: badReg ? (baseReg > 0 ? baseReg : baseEff) : snap.priceReg,
      inStock: snap.inStock,
      fullComposition: snap.fullComposition,
      updatedAt: snap.updatedAt,
    );
  }

  /// Авто-исцеление повреждённого кэша v0.3.0/v0.3.1 (где цены хранились в копейках ×100).
  /// Также поштучно откатывает любые зависшие аномальные цены (включая «Нет в наличии»)
  /// к базовым ценам из catalog_v1.json.
  /// Возвращает true, если кэш был сброшен или поштучно исправлен.
  Future<bool> healCorruptedCacheIfNeeded({
    required String storeId,
    required List<ChocolateItem> catalogItems,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final savedVer = prefs.getInt(_kCacheSchemaVersion) ?? 1;
    if (savedVer < kPriceCacheSchemaVersion) {
      await clearPriceCache(storeId);
      await clearRefreshHistory();
      await prefs.setInt(_kCacheSchemaVersion, kPriceCacheSchemaVersion);
      return true;
    }

    final cached = await loadPriceCache(storeId);
    if (cached.isEmpty) return false;

    final bySku = {for (final it in catalogItems) it.sku: it};
    var corruptedCount = 0;
    final sanitized = <String, PriceSnapshot>{};

    cached.forEach((sku, snap) {
      final clean = sanitizeSnapshot(
        snap,
        bySku[sku],
        onRepaired: () => corruptedCount++,
      );
      if (clean != null) {
        sanitized[sku] = clean;
      }
    });

    if (corruptedCount >= 3) {
      await clearPriceCache(storeId);
      await clearRefreshHistory();
      return true;
    }

    if (corruptedCount > 0) {
      await savePriceCache(storeId, sanitized);
      return true;
    }

    return false;
  }

  Future<void> clearPriceCache(String storeId) async {
    try {
      final file = await _priceCacheFile(storeId);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // ignore
    }
  }

  Future<Map<String, PriceSnapshot>> loadPriceCache(String storeId) async {
    try {
      final file = await _priceCacheFile(storeId);
      if (!await file.exists()) return {};
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return raw.map(
        (k, v) => MapEntry(k, PriceSnapshot.fromJson(v as Map<String, dynamic>)),
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> savePriceCache(
    String storeId,
    Map<String, PriceSnapshot> prices,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kCacheSchemaVersion, kPriceCacheSchemaVersion);
    final file = await _priceCacheFile(storeId);
    final payload = prices.map((k, v) => MapEntry(k, v.toJson()));
    await file.writeAsString(jsonEncode(payload));
  }

  Future<File> _remoteCatalogFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/catalog_v1_remote.json');
  }

  Future<String?> loadSavedCatalogJson() async {
    try {
      final file = await _remoteCatalogFile();
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCatalogJson(String rawJson) async {
    final file = await _remoteCatalogFile();
    await file.writeAsString(rawJson);
  }
}
