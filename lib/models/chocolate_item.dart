class StoreInfo {
  final String city;
  final String address;
  final String storeId;
  final String? regionSlug;

  const StoreInfo({
    required this.city,
    required this.address,
    required this.storeId,
    this.regionSlug,
  });

  String get displayLabel => '$city, $address (ID: $storeId)';
  String get shortLabel => '$city ($storeId)';

  Map<String, dynamic> toJson() => {
        'city': city,
        'address': address,
        'store_id': storeId,
        if (regionSlug != null) 'region_slug': regionSlug,
      };

  factory StoreInfo.fromJson(Map<String, dynamic> json) => StoreInfo(
        city: json['city'] as String? ?? 'Брянск',
        address: json['address'] as String? ?? 'Объездная ул., 30 (ТЦ Аэропарк)',
        storeId: (json['store_id'] ?? '3313').toString(),
        regionSlug: json['region_slug'] as String?,
      );

  static const StoreInfo defaultBryansk = StoreInfo(
    city: 'Брянск',
    address: 'Объездная ул., 30 (ТЦ Аэропарк)',
    storeId: '3313',
  );
}

class PriceSnapshot {
  final double priceCard;
  final double priceReg;
  final bool inStock;
  final String fullComposition;
  final String updatedAt;

  const PriceSnapshot({
    required this.priceCard,
    required this.priceReg,
    this.inStock = true,
    this.fullComposition = '',
    required this.updatedAt,
  });

  double get effectivePrice => priceCard > 0 ? priceCard : priceReg;

  Map<String, dynamic> toJson() => {
        'price_card': priceCard,
        'price_reg': priceReg,
        'in_stock': inStock,
        if (fullComposition.isNotEmpty) 'full_composition': fullComposition,
        'updated_at': updatedAt,
      };

  factory PriceSnapshot.fromJson(Map<String, dynamic> json) => PriceSnapshot(
        priceCard: (json['price_card'] as num?)?.toDouble() ?? 0.0,
        priceReg: (json['price_reg'] as num?)?.toDouble() ?? 0.0,
        inStock: json['in_stock'] as bool? ?? true,
        fullComposition: json['full_composition'] as String? ?? '',
        updatedAt: json['updated_at'] as String? ?? '',
      );
}

class PriceChangeItem {
  final String sku;
  final String name;
  final double oldPrice;
  final double newPrice;
  final String newTier2;
  final bool inStock;

  const PriceChangeItem({
    required this.sku,
    required this.name,
    required this.oldPrice,
    required this.newPrice,
    required this.newTier2,
    required this.inStock,
  });

  double get diffRub => newPrice - oldPrice;
  double get diffPct => oldPrice > 0 ? ((newPrice - oldPrice) / oldPrice) * 100.0 : 0.0;

  Map<String, dynamic> toJson() => {
        'sku': sku,
        'name': name,
        'old_price': oldPrice,
        'new_price': newPrice,
        'new_tier2': newTier2,
        'in_stock': inStock,
      };

  factory PriceChangeItem.fromJson(Map<String, dynamic> json) => PriceChangeItem(
        sku: (json['sku'] ?? '').toString(),
        name: json['name'] as String? ?? '',
        oldPrice: (json['old_price'] as num?)?.toDouble() ?? 0.0,
        newPrice: (json['new_price'] as num?)?.toDouble() ?? 0.0,
        newTier2: json['new_tier2'] as String? ?? 'Трэш',
        inStock: json['in_stock'] as bool? ?? true,
      );
}

class PriceRefreshReport {
  final String timestampIso;
  final String storeLabel;
  final int updatedCount;
  final int unchangedCount;
  final int outOfStockCount;
  final List<PriceChangeItem> changes;
  final List<PriceChangeItem> unchangedItems;
  final List<PriceChangeItem> outOfStockItems;

  const PriceRefreshReport({
    required this.timestampIso,
    required this.storeLabel,
    required this.updatedCount,
    required this.unchangedCount,
    required this.outOfStockCount,
    required this.changes,
    this.unchangedItems = const [],
    this.outOfStockItems = const [],
  });

  String get shortTimestamp {
    final dt = DateTime.tryParse(timestampIso)?.toLocal();
    if (dt == null) return timestampIso;
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    return '$dd.$mm $hh:$mi';
  }

  Map<String, dynamic> toJson() => {
        'timestamp_iso': timestampIso,
        'store_label': storeLabel,
        'updated_count': updatedCount,
        'unchanged_count': unchangedCount,
        'out_of_stock_count': outOfStockCount,
        'changes': changes.map((c) => c.toJson()).toList(),
        'unchanged_items': unchangedItems.map((c) => c.toJson()).toList(),
        'out_of_stock_items': outOfStockItems.map((c) => c.toJson()).toList(),
      };

  factory PriceRefreshReport.fromJson(Map<String, dynamic> json) => PriceRefreshReport(
        timestampIso: json['timestamp_iso'] as String? ?? '',
        storeLabel: json['store_label'] as String? ?? '',
        updatedCount: (json['updated_count'] as num?)?.toInt() ?? 0,
        unchangedCount: (json['unchanged_count'] as num?)?.toInt() ?? 0,
        outOfStockCount: (json['out_of_stock_count'] as num?)?.toInt() ?? 0,
        changes: (json['changes'] as List<dynamic>? ?? [])
            .map((e) => PriceChangeItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        unchangedItems: (json['unchanged_items'] as List<dynamic>? ?? [])
            .map((e) => PriceChangeItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        outOfStockItems: (json['out_of_stock_items'] as List<dynamic>? ?? [])
            .map((e) => PriceChangeItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class ChocolateItem {
  final String sku;
  final String name;
  final String type;
  final bool sugarFree;
  final String tier1;
  final String composition; // Наш разбор / почему такой тир
  final String fullComposition; // Полный состав с сайта lenta.com
  final double weightG;
  final String photoUrl;
  final String url;
  final double priceLast;
  final double priceCard;
  final double priceReg;
  final bool inStock;
  final String verdict;
  final List<String> tags;
  final String updatedAt;

  const ChocolateItem({
    required this.sku,
    required this.name,
    required this.type,
    required this.sugarFree,
    required this.tier1,
    required this.composition,
    this.fullComposition = '',
    required this.weightG,
    required this.photoUrl,
    required this.url,
    required this.priceLast,
    this.priceCard = 0,
    this.priceReg = 0,
    this.inStock = true,
    this.verdict = '',
    this.tags = const [],
    required this.updatedAt,
  });

  double get effectivePrice =>
      priceCard > 0 ? priceCard : (priceReg > 0 ? priceReg : priceLast);

  double get pricePerGram => weightG > 0 ? effectivePrice / weightG : 0.0;

  ChocolateItem copyWith({
    String? tier1,
    String? fullComposition,
    double? priceLast,
    double? priceCard,
    double? priceReg,
    bool? inStock,
    String? updatedAt,
  }) {
    return ChocolateItem(
      sku: sku,
      name: name,
      type: type,
      sugarFree: sugarFree,
      tier1: tier1 ?? this.tier1,
      composition: composition,
      fullComposition: fullComposition ?? this.fullComposition,
      weightG: weightG,
      photoUrl: photoUrl,
      url: url,
      priceLast: priceLast ?? this.priceLast,
      priceCard: priceCard ?? this.priceCard,
      priceReg: priceReg ?? this.priceReg,
      inStock: inStock ?? this.inStock,
      verdict: verdict,
      tags: tags,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory ChocolateItem.fromJson(Map<String, dynamic> json) {
    final priceLast = (json['price_last'] as num?)?.toDouble() ?? 0.0;
    final priceCard = (json['price_card'] as num?)?.toDouble() ?? priceLast;
    final priceReg = (json['price_reg'] as num?)?.toDouble() ?? priceLast;
    return ChocolateItem(
      sku: (json['sku'] ?? '').toString(),
      name: json['name'] as String? ?? '',
      type: json['type'] as String? ?? 'Прочее',
      sugarFree: json['sugar_free'] as bool? ?? false,
      tier1: json['tier1'] as String? ?? 'Норм',
      composition: json['composition'] as String? ?? '',
      fullComposition: json['full_composition'] as String? ?? '',
      weightG: (json['weight_g'] as num?)?.toDouble() ?? 0.0,
      photoUrl: json['photo_url'] as String? ?? '',
      url: json['url'] as String? ?? '',
      priceLast: priceLast,
      priceCard: priceCard,
      priceReg: priceReg,
      inStock: json['in_stock'] as bool? ?? true,
      verdict: json['verdict'] as String? ?? '',
      tags: (json['tags'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      updatedAt: json['updated_at'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'sku': sku,
        'name': name,
        'type': type,
        'sugar_free': sugarFree,
        'tier1': tier1,
        'composition': composition,
        'full_composition': fullComposition,
        'weight_g': weightG,
        'photo_url': photoUrl,
        'url': url,
        'price_last': priceLast,
        'price_card': priceCard,
        'price_reg': priceReg,
        'in_stock': inStock,
        'verdict': verdict,
        'tags': tags,
        'updated_at': updatedAt,
      };
}
