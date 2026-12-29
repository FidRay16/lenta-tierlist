import 'dart:convert';

import '../models/chocolate_item.dart';

/// Генератор ускоренного JS-сборщика цен (батчами по 6 параллельных запросов
/// с автоматической паузой при 429/QRATOR), нормализацией копеек в рубли
/// и подавлением запроса геолокации.
class LentaJsCollector {
  /// JS-скрипт, который подавляет браузерный запрос геолокации lenta.com.
  static const String suppressGeolocationScript =
      'try { if (navigator.geolocation) { '
      'navigator.geolocation.getCurrentPosition = function(_, err){ if (err) err({code:1, message:"denied"}); }; '
      'navigator.geolocation.watchPosition = function(_, err){ if (err) err({code:1, message:"denied"}); return 0; }; '
      '} } catch(e) {}';

  static String buildCollectorScript({
    required String storeId,
    required List<ChocolateItem> items,
    required bool isWindowsBridge,
    int concurrency = 6,
  }) {
    final targets = items
        .map((it) => {
              'sku': it.sku,
              'url': it.url,
            })
        .toList();
    final targetsJson = jsonEncode(targets);
    final sendFn = isWindowsBridge
        ? 'function send(msg){ window.chrome.webview.postMessage(msg); }'
        : 'function send(msg){ LentaBridge.postMessage(JSON.stringify(msg)); }';

    return [
      '(async function() {',
      '  $sendFn',
      '  if (window.__lentaCollectorRunning) return;',
      '  window.__lentaCollectorRunning = true;',
      '  window.__lentaCollectorCancel = false;',
      '  const items = $targetsJson;',
      '  const storeId = "$storeId";',
      '  const BATCH = $concurrency;',
      '  const sleep = (ms) => new Promise(r => setTimeout(r, ms));',
      '  let done = 0, ok = 0, oos = 0, errs = 0, backoffMs = 180;',
      '  function toRubles(rawStr) {',
      '    if (!rawStr) return 0;',
      '    const num = parseFloat(rawStr) || 0;',
      '    if (num <= 0) return 0;',
      '    // В JSON API lenta.com цены приходят в ЦЕЛЫХ КОПЕЙКАХ (17999 -> 179.99 ₽).',
      '    if (!rawStr.includes(".") && num >= 500) return Math.round(num) / 100;',
      '    return Math.round(num * 100) / 100;',
      '  }',
      '  function parseProductHtml(html) {',
      '    let reg = 0, card = 0, inStock = true, fullComp = "";',
      r'    if (/нет в наличии|товар закончился|outofstock/i.test(html)) inStock = false;',
      r'    const mCard = html.match(/"cardPrice"\s*:\s*\{[^}]*"value"\s*:\s*([0-9]+(?:\.[0-9]+)?)/i) || html.match(/"price"\s*:\s*([0-9]+(?:\.[0-9]+)?)/i);',
      r'    const mReg = html.match(/"regularPrice"\s*:\s*\{[^}]*"value"\s*:\s*([0-9]+(?:\.[0-9]+)?)/i) || html.match(/"priceRegular"\s*:\s*([0-9]+(?:\.[0-9]+)?)/i);',
      r'    const mComp = html.match(/"composition"\s*:\s*"([^"]{15,1200})"/i);',
      '    if (mCard) card = toRubles(mCard[1]);',
      '    if (mReg) reg = toRubles(mReg[1]);',
      '    if (mComp) fullComp = mComp[1].replace(/\\u003c[^>]*>/g, " ").replace(/\\n/g, " ").trim();',
      '    if (card === 0 && reg > 0) card = reg;',
      '    if (reg === 0 && card > 0) reg = card;',
      '    return { card, reg, inStock, fullComp };',
      '  }',
      '  async function processOne(item) {',
      '    if (window.__lentaCollectorCancel) return;',
      '    try {',
      '      const resp = await fetch(item.url, { credentials: "include" });',
      '      if (resp.status === 429 || resp.status === 503) {',
      '        backoffMs = Math.min(2500, backoffMs + 400);',
      '        errs++;',
      '      } else if (resp.status === 404) {',
      '        oos++;',
      '        send({ type: "item", sku: item.sku, in_stock: false, price_card: 0, price_reg: 0, full_comp: "", store_id: storeId });',
      '      } else if (resp.ok) {',
      '        const html = await resp.text();',
      '        const parsed = parseProductHtml(html);',
      '        if (parsed.card > 0 || parsed.reg > 0) {',
      '          ok++;',
      '          backoffMs = Math.max(120, backoffMs - 20);',
      '          send({ type: "item", sku: item.sku, in_stock: parsed.inStock, price_card: parsed.card, price_reg: parsed.reg, full_comp: parsed.fullComp, store_id: storeId });',
      '        } else if (!parsed.inStock) {',
      '          oos++;',
      '          send({ type: "item", sku: item.sku, in_stock: false, price_card: 0, price_reg: 0, full_comp: parsed.fullComp, store_id: storeId });',
      '        } else {',
      '          errs++;',
      '        }',
      '      } else {',
      '        errs++;',
      '      }',
      '    } catch (e) {',
      '      errs++;',
      '    }',
      '    done++;',
      '  }',
      '  for (let i = 0; i < items.length; i += BATCH) {',
      '    if (window.__lentaCollectorCancel) {',
      '      send({ type: "cancelled", done, total: items.length, ok, oos, errs });',
      '      window.__lentaCollectorRunning = false;',
      '      return;',
      '    }',
      '    const slice = items.slice(i, i + BATCH);',
      '    await Promise.all(slice.map(processOne));',
      '    send({ type: "progress", done, total: items.length, ok, oos, errs });',
      '    await sleep(backoffMs);',
      '  }',
      '  window.__lentaCollectorRunning = false;',
      '  send({ type: "done", done, total: items.length, ok, oos, errs });',
      '})();',
    ].join('\n');
  }

  static const String cancelScript = 'window.__lentaCollectorCancel = true;';
}
