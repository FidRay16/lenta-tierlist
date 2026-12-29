/// Нормализация цен из API lenta.com (копейки -> рубли) и защита от битого кэша.
class PriceNormalizer {
  /// Максимально правдоподобная цена шоколадки/набора в рублях (выше считается копейками/сбоем).
  static const double maxReasonableRubPrice = 5000.0;

  /// Преобразует цену из ответа lenta.com в рубли.
  ///
  /// API lenta.com возвращает цены в целых копейках (например, 17999 = 179.99 ₽,
  /// 29900 = 299.00 ₽). Если передан флаг [fromKopecks] или значение целое и >= 500,
  /// делим на 100.0.
  static double normalizeLentaPrice(double raw, {bool fromKopecks = false}) {
    if (raw <= 0) return 0.0;
    if (fromKopecks) {
      return _round2(raw / 100.0);
    }
    // Если число уже содержит дробную часть (например, 179.99), это рубли.
    final isWhole = (raw - raw.roundToDouble()).abs() < 0.0001;
    if (isWhole && raw >= 500.0) {
      return _round2(raw / 100.0);
    }
    return _round2(raw);
  }

  /// Проверяет, выглядит ли кэшированная цена явно повреждённой (например, из кэша v0.3.0/v0.3.1 в копейках).
  static bool isCorruptedPrice(double cachedPrice, double catalogPrice) {
    if (cachedPrice <= 0) return false;
    if (cachedPrice > maxReasonableRubPrice) return true;
    // Защита для товаров с обычной базовой ценой (< 1000 ₽): цена > 3000 ₽ явно аномальна
    if (catalogPrice > 0 && catalogPrice < 1000.0 && cachedPrice > 3000.0) {
      return true;
    }
    // Если цена внезапно выросла в >= 20 раз относительно базы (включая эффект копеек 80–120×)
    if (catalogPrice > 0 && cachedPrice >= catalogPrice * 20.0) return true;
    return false;
  }

  /// Возвращает безопасную цену: при обнаружении аномалии откатывает к базовой цене из каталога.
  static double sanitizeCachedPrice(double cachedPrice, double catalogPrice) {
    if (cachedPrice <= 0) return catalogPrice;
    if (isCorruptedPrice(cachedPrice, catalogPrice)) {
      return catalogPrice;
    }
    return cachedPrice;
  }

  static double _round2(double v) => (v * 100.0).roundToDouble() / 100.0;
}
