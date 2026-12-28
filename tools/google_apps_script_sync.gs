/**
 * Безопасная неразрушающая синхронизация цен из приложения Lenta Chocolate Tierlist
 * с Google Таблицей.
 *
 * ГАРАНТИИ:
 * - НИКОГДА не удаляет существующие строки/шоколадки.
 * - Обновляет цены, наличие и дату только у совпавших SKU и пересчитывает Тир 2.
 * - Добавляет новые SKU в конец листа "Весь каталог", если они появились.
 * - Пишет каждую правку/добавление/смену цены в СТРОКУ 2 (сверху) листа "Changelog" по МСК.
 *
 * Как подключить (в КОПИИ таблицы или в основной):
 * 1. Расширения → Apps Script.
 * 2. Вставьте весь этот код и сохраните.
 * 3. Начать развертывание → Новое развертывание → Веб-приложение.
 * 4. Запуск от имени: «Я», Доступ: «Все».
 * 5. Скопируйте выданный URL (/exec) и вставьте в приложении: «Синхронизация» → URL Google Apps Script.
 */

const CATALOG_SHEET_NAME = 'Весь каталог';
const CHANGELOG_SHEET_NAME = 'Changelog';

function getMskTimestamp() {
  return Utilities.formatDate(new Date(), 'Europe/Moscow', 'dd.MM.yyyy HH:mm:ss МСК');
}

function calcTier2(tier1, priceRub, weightG) {
  if (!weightG || weightG <= 0 || !priceRub || priceRub <= 0) return 'Трэш';
  const ppg = priceRub / weightG;
  if (tier1 === 'Отлично') {
    if (ppg <= 2.00) return 'Отлично';
    if (ppg <= 2.80) return 'Хорошо';
    return 'Норм';
  }
  if (tier1 === 'Хорошо') {
    if (ppg < 1.30) return 'Отлично';
    if (ppg <= 2.00) return 'Хорошо';
    if (ppg <= 2.80) return 'Норм';
    return 'Трэш';
  }
  if (tier1 === 'Норм') {
    if (ppg < 1.30) return 'Хорошо';
    if (ppg <= 2.00) return 'Норм';
    return 'Трэш';
  }
  return ppg < 1.30 ? 'Норм' : 'Трэш';
}

function prependChangelog(ss, ts, action, sku, name, details) {
  let log = ss.getSheetByName(CHANGELOG_SHEET_NAME);
  if (!log) {
    log = ss.insertSheet(CHANGELOG_SHEET_NAME);
    log.appendRow(['Дата (МСК)', 'Действие', 'SKU', 'Товар', 'Подробности']);
  }
  log.insertRowAfter(1);
  log.getRange(2, 1, 1, 5).setValues([[ts, action, sku, name, details]]);
}

function doPost(e) {
  const lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    const body = JSON.parse(e.postData.contents);
    const items = body.items || [];
    const storeLabel = body.store_label || body.store_id || '';
    const ss = SpreadsheetApp.getActiveSpreadsheet();
    const sheet = ss.getSheetByName(CATALOG_SHEET_NAME);
    if (!sheet) {
      return ContentService.createTextOutput(
        JSON.stringify({ ok: false, error: 'Не найден лист: ' + CATALOG_SHEET_NAME })
      ).setMimeType(ContentService.MimeType.JSON);
    }

    const values = sheet.getDataRange().getValues();
    if (values.length === 0) {
      return ContentService.createTextOutput(
        JSON.stringify({ ok: false, error: 'Лист пуст' })
      ).setMimeType(ContentService.MimeType.JSON);
    }

    const headers = values[0].map(h => String(h).trim().toLowerCase());
    const idxSku = headers.findIndex(h => h.includes('sku') || h.includes('код'));
    const idxName = headers.findIndex(h => h.includes('название') || h.includes('товар'));
    const idxPriceCard = headers.findIndex(h => h.includes('карт') && h.includes('цен'));
    const idxPriceReg = headers.findIndex(h => h.includes('обычн') || h.includes('регуляр'));
    const idxStock = headers.findIndex(h => h.includes('наличи'));
    const idxTier1 = headers.findIndex(h => h.includes('тир 1') || h.includes('tier 1'));
    const idxTier2 = headers.findIndex(h => h.includes('тир 2') || h.includes('tier 2'));
    const idxWeight = headers.findIndex(h => h.includes('вес'));
    const idxUpdated = headers.findIndex(h => h.includes('обновл') || h.includes('дата'));

    const rowBySku = {};
    for (let r = 1; r < values.length; r++) {
      const skuVal = idxSku >= 0 ? String(values[r][idxSku]).trim() : '';
      if (skuVal) rowBySku[skuVal] = r + 1;
    }

    const ts = getMskTimestamp();
    let updatedCount = 0;
    let addedCount = 0;

    for (const it of items) {
      const sku = String(it.sku || '').trim();
      if (!sku) continue;
      const name = String(it.name || '');
      const card = Number(it.price_card || 0);
      const reg = Number(it.price_reg || 0);
      const eff = card > 0 ? card : reg;
      const inStock = it.in_stock === false ? 'Нет в наличии' : 'В наличии';
      const existingRow = rowBySku[sku];

      if (existingRow) {
        const oldCard = idxPriceCard >= 0 ? Number(values[existingRow - 1][idxPriceCard] || 0) : 0;
        const oldStock = idxStock >= 0 ? String(values[existingRow - 1][idxStock] || '') : '';
        const tier1 = idxTier1 >= 0 ? String(values[existingRow - 1][idxTier1] || it.tier1 || 'Норм') : String(it.tier1 || 'Норм');
        const weight = idxWeight >= 0 ? Number(values[existingRow - 1][idxWeight] || it.weight_g || 0) : Number(it.weight_g || 0);
        const tier2 = calcTier2(tier1, eff, weight);

        const changed = (card > 0 && Math.abs(card - oldCard) >= 0.01) || (oldStock && oldStock !== inStock);
        if (changed) {
          if (idxPriceCard >= 0 && card > 0) sheet.getRange(existingRow, idxPriceCard + 1).setValue(card);
          if (idxPriceReg >= 0 && reg > 0) sheet.getRange(existingRow, idxPriceReg + 1).setValue(reg);
          if (idxStock >= 0) sheet.getRange(existingRow, idxStock + 1).setValue(inStock);
          if (idxTier2 >= 0) sheet.getRange(existingRow, idxTier2 + 1).setValue(tier2);
          if (idxUpdated >= 0) sheet.getRange(existingRow, idxUpdated + 1).setValue(ts);

          prependChangelog(
            ss,
            ts,
            'Обновление цены',
            sku,
            name,
            storeLabel + ' | Карта: ' + oldCard + ' → ' + card + ' ₽ | ' + inStock + ' | Т2: ' + tier2
          );
          updatedCount++;
        }
      } else {
        const newRow = new Array(headers.length).fill('');
        if (idxSku >= 0) newRow[idxSku] = sku;
        if (idxName >= 0) newRow[idxName] = name;
        if (idxPriceCard >= 0 && card > 0) newRow[idxPriceCard] = card;
        if (idxPriceReg >= 0 && reg > 0) newRow[idxPriceReg] = reg;
        if (idxStock >= 0) newRow[idxStock] = inStock;
        if (idxTier1 >= 0) newRow[idxTier1] = it.tier1 || 'Норм';
        if (idxTier2 >= 0) newRow[idxTier2] = calcTier2(it.tier1 || 'Норм', eff, Number(it.weight_g || 0));
        if (idxWeight >= 0) newRow[idxWeight] = Number(it.weight_g || 0);
        if (idxUpdated >= 0) newRow[idxUpdated] = ts;

        sheet.appendRow(newRow);
        prependChangelog(ss, ts, 'Новый SKU', sku, name, storeLabel + ' | ' + eff + ' ₽ | ' + inStock);
        addedCount++;
      }
    }

    return ContentService.createTextOutput(
      JSON.stringify({ ok: true, updated: updatedCount, added: addedCount, timestamp: ts })
    ).setMimeType(ContentService.MimeType.JSON);
  } catch (err) {
    return ContentService.createTextOutput(
      JSON.stringify({ ok: false, error: String(err) })
    ).setMimeType(ContentService.MimeType.JSON);
  } finally {
    lock.releaseLock();
  }
}
