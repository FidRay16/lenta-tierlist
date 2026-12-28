import 'dart:convert';

import '../models/chocolate_item.dart';

/// Генератор JS-сборщика цен, который исполняется прямо внутри WebView
/// на открытой сессии https://lenta.com/ (после прохождения QRATOR/капчи).
class LentaJsCollector {
  /// [isWindowsBridge] = true использует `window.chrome.webview.postMessage(...)`,
  /// false (Android) использует `LentaBridge.postMessage(...)`.
  static String buildCollectorScript({
    required String storeId,
    required List<ChocolateItem> items,
    required bool isWindowsBridge,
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
      '  const sleep = (ms) => new Promise(r => setTimeout(r, ms));',
      '  let done = 0, ok = 0, oos = 0, errs = 0;',
      '  function parsePriceFromHtml(html) {',
      '    let reg = 0, card = 0, inStock = true;',
      '    if (/нет в наличии|товар закончился|outofstock/i.test(html)) inStock = false;',
      r'    const mCard = html.match(/"cardPrice"\s*:\s*\{[^}]*"value"\s*:\s*([0-9]+(?:\.[0-9]+)?)/i) || html.match(/"price"\s*:\s*([0-9]+(?:\.[0-9]+)?)/i);',
      r'    const mReg = html.match(/"regularPrice"\s*:\s*\{[^}]*"value"\s*:\s*([0-9]+(?:\.[0-9]+)?)/i) || html.match(/"priceRegular"\s*:\s*([0-9]+(?:\.[0-9]+)?)/i);',
      '    if (mCard) card = parseFloat(mCard[1]) || 0;',
      '    if (mReg) reg = parseFloat(mReg[1]) || 0;',
      '    if (card === 0 && reg > 0) card = reg;',
      '    if (reg === 0 && card > 0) reg = card;',
      '    return { card, reg, inStock };',
      '  }',
      '  for (const item of items) {',
      '    if (window.__lentaCollectorCancel) {',
      '      send({ type: "cancelled", done, total: items.length, ok, oos, errs });',
      '      window.__lentaCollectorRunning = false;',
      '      return;',
      '    }',
      '    try {',
      '      const resp = await fetch(item.url, { credentials: "include" });',
      '      if (resp.status === 404) {',
      '        oos++;',
      '        send({ type: "item", sku: item.sku, in_stock: false, price_card: 0, price_reg: 0, store_id: storeId });',
      '      } else if (resp.ok) {',
      '        const html = await resp.text();',
      '        const parsed = parsePriceFromHtml(html);',
      '        if (parsed.card > 0 || parsed.reg > 0) {',
      '          ok++;',
      '          send({ type: "item", sku: item.sku, in_stock: parsed.inStock, price_card: parsed.card, price_reg: parsed.reg, store_id: storeId });',
      '        } else if (!parsed.inStock) {',
      '          oos++;',
      '          send({ type: "item", sku: item.sku, in_stock: false, price_card: 0, price_reg: 0, store_id: storeId });',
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
      '    if (done % 1 === 0) {',
      '      send({ type: "progress", done, total: items.length, ok, oos, errs });',
      '    }',
      '    await sleep(380);',
      '  }',
      '  window.__lentaCollectorRunning = false;',
      '  send({ type: "done", done, total: items.length, ok, oos, errs });',
      '})();',
    ].join('\n');
  }

  static const String cancelScript = 'window.__lentaCollectorCancel = true;';
}
