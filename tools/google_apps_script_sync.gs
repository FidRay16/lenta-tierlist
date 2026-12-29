/**
 * Безопасная неразрушающая синхронизация цен из приложения Lenta Chocolate Tierlist
 * с Google Таблицей «Реестр шоколада lenta.com».
 *
 * ГАРАНТИИ:
 * - НИКОГДА не удаляет существующие строки/шоколадки.
 * - Принимает цены ТОЛЬКО в рублях (с дополнительной защитой от аномалий ×100).
 * - Обновляет цены, наличие и Тир 2 по SKU/артикулу в листах
 *   «Весь каталог», «Тир 1», «Тир 2» (и любых других листах с колонкой SKU/Артикул).
 * - Пишет сводную запись (и до 50 изменённых позиций) СВЕРХУ в лист «Changelog» по времени МСК.
 *
 * Как подключить один раз:
 * 1. Откройте вашу Google-таблицу → меню «Расширения» → «Apps Script».
 * 2. Удалите всё в редакторе, вставьте этот код целиком и нажмите «Сохранить» (дискета).
 * 3. Нажмите «Начать развёртывание» → «Новое развёртывание» → тип «Веб-приложение».
 * 4. «Запуск от имени»: Я, «У кого есть доступ»: Все → нажмите «Развернуть».
 * 5. Скопируйте ссылку вида https://script.google.com/macros/s/.../exec
 *    и вставьте её в Настройки приложения (иконка шестерёнки → URL Google Apps Script).
 */

const PREFERRED_SHEETS = ['Весь каталог', 'Тир 1', 'Тир 2'];
const CHANGELOG_SHEET_NAME = 'Changelog';
const MAX_DETAIL_CHANGELOG_ROWS = 50;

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

function round2(v) {
  return Math.round(v * 100) / 100;
}

function isSuspiciousPrice(newRub, oldRub) {
  if (!newRub || newRub <= 0) return false;
  if (newRub > 5000) return true;
  if (oldRub > 0 && oldRub < 1000 && newRub > 3000) return true;
  if (oldRub > 0 && newRub >= oldRub * 20) return true;
  return false;
}

function ensureChangelogSheet(ss) {
  let log = ss.getSheetByName(CHANGELOG_SHEET_NAME);
  if (!log) {
    log = ss.insertSheet(CHANGELOG_SHEET_NAME);
    log.appendRow(['Дата (МСК)', 'Действие', 'SKU', 'Товар', 'Подробности']);
  }
  return log;
}

function prependChangelogRows(ss, rows) {
  if (!rows || rows.length === 0) return;
  const log = ensureChangelogSheet(ss);
  log.insertRowsAfter(1, rows.length);
  log.getRange(2, 1, rows.length, 5).setValues(rows);
}

function findColumnIndexes(headers) {
  const lower = headers.map(h => String(h).trim().toLowerCase());
  return {
    idxSku: lower.findIndex(h => h.includes('sku') || h.includes('артикул') || h === 'код' || h.includes('код товара')),
    idxName: lower.findIndex(h => h.includes('название') || h.includes('товар') || h.includes('наименование')),
    idxPriceCard: lower.findIndex(h => h.includes('карт') && (h.includes('цен') || h.includes('₽') || h.includes('руб'))),
    idxPriceReg: lower.findIndex(h => h.includes('обычн') || h.includes('регуляр') || (h === 'цена') || (h.includes('цена') && !h.includes('карт') && !h.includes('грамм') && !h.includes('/г'))),
    idxPricePerGram: lower.findIndex(h => h.includes('₽/г') || h.includes('руб/г') || h.includes('за грамм')),
    idxStock: lower.findIndex(h => h.includes('наличи') || h.includes('статус')),
    idxTier1: lower.findIndex(h => h.includes('тир 1') || h.includes('tier 1')),
    idxTier2: lower.findIndex(h => h.includes('тир 2') || h.includes('tier 2')),
    idxWeight: lower.findIndex(h => h.includes('вес')),
    idxUpdated: lower.findIndex(h => h.includes('обновл') || h.includes('дата')),
  };
}

function syncSingleSheet(sheet, itemBySku, ts, storeLabel, collectLogs) {
  const values = sheet.getDataRange().getValues();
  if (values.length < 2) return { updated: 0, skippedCorrupted: 0, logs: [] };

  const cols = findColumnIndexes(values[0]);
  if (cols.idxSku < 0) return { updated: 0, skippedCorrupted: 0, logs: [] };

  let updated = 0;
  let skippedCorrupted = 0;
  const logs = [];

  for (let r = 1; r < values.length; r++) {
    const sku = String(values[r][cols.idxSku] || '').trim();
    if (!sku) continue;
    const it = itemBySku[sku];
    if (!it) continue;

    const sheetRow = r + 1;
    const rawCard = Number(it.price_card || 0);
    const rawReg = Number(it.price_reg || 0);
    const card = rawCard > 0 ? round2(rawCard) : 0;
    const reg = rawReg > 0 ? round2(rawReg) : 0;
    const eff = card > 0 ? card : reg;
    const inStock = it.in_stock === false ? 'Нет в наличии' : 'В наличии';

    const oldCard = cols.idxPriceCard >= 0 ? Number(values[r][cols.idxPriceCard] || 0) : 0;
    const oldReg = cols.idxPriceReg >= 0 ? Number(values[r][cols.idxPriceReg] || 0) : 0;
    const oldEff = oldCard > 0 ? oldCard : oldReg;
    const oldStock = cols.idxStock >= 0 ? String(values[r][cols.idxStock] || '').trim() : '';

    // Дополнительный предохранитель: не записываем подозрительные копеечные цены ×100
    if (isSuspiciousPrice(eff, oldEff)) {
      skippedCorrupted++;
      continue;
    }

    const tier1 = cols.idxTier1 >= 0
      ? String(values[r][cols.idxTier1] || it.tier1 || 'Норм').trim()
      : String(it.tier1 || 'Норм').trim();
    const weight = cols.idxWeight >= 0
      ? Number(values[r][cols.idxWeight] || it.weight_g || 0)
      : Number(it.weight_g || 0);
    const tier2 = calcTier2(tier1, eff, weight);

    const cardChanged = cols.idxPriceCard >= 0 && card > 0 && Math.abs(card - oldCard) >= 0.01;
    const regChanged = cols.idxPriceReg >= 0 && reg > 0 && Math.abs(reg - oldReg) >= 0.01;
    const stockChanged = cols.idxStock >= 0 && oldStock !== inStock;

    if (cardChanged || regChanged || stockChanged) {
      if (cols.idxPriceCard >= 0 && card > 0) {
        sheet.getRange(sheetRow, cols.idxPriceCard + 1).setValue(card);
      }
      if (cols.idxPriceReg >= 0 && reg > 0) {
        sheet.getRange(sheetRow, cols.idxPriceReg + 1).setValue(reg);
      }
      if (cols.idxPricePerGram >= 0 && eff > 0 && weight > 0) {
        sheet.getRange(sheetRow, cols.idxPricePerGram + 1).setValue(round2(eff / weight));
      }
      if (cols.idxStock >= 0) {
        sheet.getRange(sheetRow, cols.idxStock + 1).setValue(inStock);
      }
      if (cols.idxTier2 >= 0) {
        sheet.getRange(sheetRow, cols.idxTier2 + 1).setValue(tier2);
      }
      if (cols.idxUpdated >= 0) {
        sheet.getRange(sheetRow, cols.idxUpdated + 1).setValue(ts);
      }

      updated++;
      if (collectLogs && logs.length < MAX_DETAIL_CHANGELOG_ROWS) {
        const name = String(it.name || (cols.idxName >= 0 ? values[r][cols.idxName] : ''));
        logs.push([
          ts,
          'Обновление (' + sheet.getName() + ')',
          sku,
          name,
          storeLabel + ' | ' + oldEff + ' → ' + eff + ' ₽ | ' + inStock + ' | Т2: ' + tier2,
        ]);
      }
    }
  }

  return { updated, skippedCorrupted, logs };
}

function doPost(e) {
  const lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    const body = JSON.parse(e.postData.contents);
    const items = body.items || [];
    const storeLabel = body.store_label || body.store_id || '';
    const summary = body.summary || null;

    const itemBySku = {};
    let outOfStockTotal = 0;
    for (const it of items) {
      const sku = String(it.sku || '').trim();
      if (!sku) continue;
      itemBySku[sku] = it;
      if (it.in_stock === false) outOfStockTotal++;
    }

    const ss = SpreadsheetApp.getActiveSpreadsheet();
    const ts = getMskTimestamp();

    const targetSheets = [];
    for (const name of PREFERRED_SHEETS) {
      const sh = ss.getSheetByName(name);
      if (sh) targetSheets.push(sh);
    }

    // Если стандартные названия отличаются, ищем любые листы с колонкой SKU/Артикул (кроме Changelog)
    if (targetSheets.length === 0) {
      for (const sh of ss.getSheets()) {
        if (sh.getName() === CHANGELOG_SHEET_NAME) continue;
        targetSheets.push(sh);
      }
    }

    let totalUpdated = 0;
    let totalSkipped = 0;
    const detailLogs = [];
    const updatedSheets = [];

    for (let i = 0; i < targetSheets.length; i++) {
      const sh = targetSheets[i];
      const res = syncSingleSheet(sh, itemBySku, ts, storeLabel, i === 0);
      totalUpdated += res.updated;
      totalSkipped += res.skippedCorrupted;
      if (res.updated > 0) updatedSheets.push(sh.getName() + ' (' + res.updated + ')');
      for (const row of res.logs) {
        if (detailLogs.length < MAX_DETAIL_CHANGELOG_ROWS) detailLogs.push(row);
      }
    }

    const outOfStockCount = summary && typeof summary.out_of_stock_count === 'number'
      ? summary.out_of_stock_count
      : outOfStockTotal;
    const unchangedCount = summary && typeof summary.unchanged_count === 'number'
      ? summary.unchanged_count
      : Math.max(0, items.length - totalUpdated);

    const summaryRow = [
      ts,
      'Синхронизация цен',
      '-',
      storeLabel || 'Брянск (3313)',
      'Обновлено ячеек/строк: ' + totalUpdated +
        ' | Без изменений: ' + unchangedCount +
        ' | Нет в наличии: ' + outOfStockCount +
        (totalSkipped > 0 ? ' | Пропущено аномалий: ' + totalSkipped : '') +
        (updatedSheets.length > 0 ? ' | Листы: ' + updatedSheets.join(', ') : ''),
    ];

    prependChangelogRows(ss, [summaryRow, ...detailLogs]);

    return ContentService.createTextOutput(
      JSON.stringify({
        ok: true,
        updated: totalUpdated,
        skipped_corrupted: totalSkipped,
        timestamp: ts,
      })
    ).setMimeType(ContentService.MimeType.JSON);
  } catch (err) {
    return ContentService.createTextOutput(
      JSON.stringify({ ok: false, error: String(err) })
    ).setMimeType(ContentService.MimeType.JSON);
  } finally {
    lock.releaseLock();
  }
}
