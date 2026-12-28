import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../models/chocolate_item.dart';
import 'storage_service.dart';

class CatalogLoadResult {
  final List<ChocolateItem> items;
  final String version;
  final String updatedAt;
  final String sourceLabel;

  const CatalogLoadResult({
    required this.items,
    required this.version,
    required this.updatedAt,
    required this.sourceLabel,
  });
}

/// Загрузка встроенной базы catalog_v1.json и обновление по URL (например GitHub Raw)
/// без переустановки приложения.
class CatalogService {
  final StorageService storage;

  CatalogService(this.storage);

  Future<CatalogLoadResult> loadInitial() async {
    final savedRemote = await storage.loadSavedCatalogJson();
    if (savedRemote != null && savedRemote.isNotEmpty) {
      try {
        return _parseCatalog(savedRemote, sourceLabel: 'Локальный кэш (обновлённый)');
      } catch (_) {
        // Откат к встроенной базе
      }
    }
    final bundled = await rootBundle.loadString('assets/catalog_v1.json');
    return _parseCatalog(bundled, sourceLabel: 'Встроенная база v1');
  }

  Future<CatalogLoadResult> fetchFromUrl(String url) async {
    final uri = Uri.parse(url.trim());
    final res = await http.get(uri).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Ошибка загрузки базы: HTTP ${res.statusCode}');
    }
    final body = utf8.decode(res.bodyBytes);
    final parsed = _parseCatalog(body, sourceLabel: 'Обновлено из URL');
    await storage.saveCatalogJson(body);
    await storage.saveRemoteCatalogUrl(url);
    return parsed;
  }

  CatalogLoadResult _parseCatalog(String raw, {required String sourceLabel}) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final list = (data['items'] as List<dynamic>? ?? [])
        .map((e) => ChocolateItem.fromJson(e as Map<String, dynamic>))
        .toList();
    if (list.isEmpty) {
      throw const FormatException('В файле каталога нет ни одного SKU.');
    }
    return CatalogLoadResult(
      items: list,
      version: (data['catalog_version'] ?? '1.0.0').toString(),
      updatedAt: (data['updated_at'] ?? '').toString(),
      sourceLabel: sourceLabel,
    );
  }
}
