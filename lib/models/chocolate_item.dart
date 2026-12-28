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
  final String updatedAt;

  const PriceSnapshot({
    required this.priceCard,
    required this.priceReg,
    this.inStock = true,
    required this.updatedAt,
  });

  double get effectivePrice => priceCard > 0 ? priceCard : priceReg;

  Map<String, dynamic> toJson() => {
        'price_card': priceCard,
        'price_reg': priceReg,
        'in_stock': inStock,
        'updated_at': updatedAt,
      };

  factory PriceSnapshot.fromJson(Map<String, dynamic> json) => PriceSnapshot(
        priceCard: (json['price_card'] as num?)?.toDouble() ?? 0.0,
        priceReg: (json['price_reg'] as num?)?.toDouble() ?? 0.0,
        inStock: json['in_stock'] as bool? ?? true,
        updatedAt: json['updated_at'] as String? ?? '',
      );
}

class ChocolateItem {
  final String sku;
  final String name;
  final String type;
  final bool sugarFree;
  final String tier1;
  final String composition;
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
