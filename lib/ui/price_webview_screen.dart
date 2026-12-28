import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_flutter_windows/webview_flutter_windows.dart' as ww;

import '../models/chocolate_item.dart';
import '../services/lenta_js_collector.dart';

/// Встроенный мини-браузер (Android WebView / Windows WebView2) для обновления
/// цен прямо внутри открытой сессии lenta.com (после прохождения QRATOR/капчи).
class PriceWebViewScreen extends StatefulWidget {
  final StoreInfo store;
  final List<ChocolateItem> items;

  const PriceWebViewScreen({
    super.key,
    required this.store,
    required this.items,
  });

  @override
  State<PriceWebViewScreen> createState() => _PriceWebViewScreenState();
}

class _PriceWebViewScreenState extends State<PriceWebViewScreen> {
  wf.WebViewController? _androidCtrl;
  ww.WebviewController? _winCtrl;
  StreamSubscription<dynamic>? _winMsgSub;
  bool _winReady = false;
  String? _initError;

  bool _collecting = false;
  int _done = 0;
  int _ok = 0;
  int _oos = 0;
  int _errs = 0;
  String _status = 'Откройте lenta.com, дождитесь загрузки магазина (при необходимости пройдите капчу) и нажмите «Запустить сбор цен».';

  final Map<String, PriceSnapshot> _collected = {};

  @override
  void initState() {
    super.initState();
    _initWebView();
  }

  Future<void> _initWebView() async {
    try {
      if (Platform.isAndroid) {
        final ctrl = wf.WebViewController()
          ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
          ..addJavaScriptChannel(
            'LentaBridge',
            onMessageReceived: (msg) => _handleJsMessage(msg.message),
          )
          ..loadRequest(Uri.parse('https://lenta.com/'));
        setState(() => _androidCtrl = ctrl);
      } else if (Platform.isWindows) {
        final version = await ww.WebviewController.getWebViewVersion();
        if (version == null) {
          setState(() => _initError = 'Не установлен Microsoft Edge WebView2 Runtime.');
          return;
        }
        final ctrl = ww.WebviewController();
        await ctrl.initialize();
        _winMsgSub = ctrl.webMessage.listen((msg) => _handleJsMessage(msg));
        await ctrl.loadUrl('https://lenta.com/');
        if (!mounted) return;
        setState(() {
          _winCtrl = ctrl;
          _winReady = true;
        });
      } else {
        setState(() => _initError = 'Встроенный WebView поддерживается на Android и Windows.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _initError = 'Ошибка запуска WebView: $e');
    }
  }

  void _handleJsMessage(dynamic raw) {
    Map<String, dynamic>? msg;
    if (raw is Map<String, dynamic>) {
      msg = raw;
    } else if (raw is Map) {
      msg = raw.map((k, v) => MapEntry(k.toString(), v));
    } else if (raw is String) {
      try {
        msg = jsonDecode(raw) as Map<String, dynamic>;
      } catch (_) {
        return;
      }
    }
    if (msg == null || !mounted) return;

    final type = (msg['type'] ?? '').toString();
    final nowIso = DateTime.now().toUtc().toIso8601String();

    if (type == 'item') {
      final sku = (msg['sku'] ?? '').toString();
      if (sku.isEmpty) return;
      final inStock = msg['in_stock'] as bool? ?? true;
      final card = (msg['price_card'] as num?)?.toDouble() ?? 0.0;
      final reg = (msg['price_reg'] as num?)?.toDouble() ?? 0.0;
      // Не затираем старую цену нулями, если товар временно пропал из наличия
      final prev = widget.items.firstWhere(
        (e) => e.sku == sku,
        orElse: () => widget.items.first,
      );
      final finalCard = card > 0 ? card : prev.priceCard;
      final finalReg = reg > 0 ? reg : prev.priceReg;
      _collected[sku] = PriceSnapshot(
        priceCard: finalCard,
        priceReg: finalReg,
        inStock: inStock,
        updatedAt: nowIso,
      );
    } else if (type == 'progress') {
      setState(() {
        _done = (msg!['done'] as num?)?.toInt() ?? _done;
        _ok = (msg['ok'] as num?)?.toInt() ?? _ok;
        _oos = (msg['oos'] as num?)?.toInt() ?? _oos;
        _errs = (msg['errs'] as num?)?.toInt() ?? _errs;
        _status = 'Сбор цен: $_done/${widget.items.length} · обновлено: $_ok · нет в наличии: $_oos · ошибок: $_errs';
      });
    } else if (type == 'done' || type == 'cancelled') {
      setState(() {
        _collecting = false;
        _done = (msg!['done'] as num?)?.toInt() ?? _done;
        _ok = (msg['ok'] as num?)?.toInt() ?? _ok;
        _oos = (msg['oos'] as num?)?.toInt() ?? _oos;
        _errs = (msg['errs'] as num?)?.toInt() ?? _errs;
        _status = type == 'done'
            ? 'Готово! Обновлено: $_ok · нет в наличии: $_oos · ошибок: $_errs'
            : 'Остановлено пользователем. Сохранено записей: ${_collected.length}';
      });
    }
  }

  Future<void> _startCollection() async {
    if (_collecting) return;
    setState(() {
      _collecting = true;
      _done = 0;
      _ok = 0;
      _oos = 0;
      _errs = 0;
      _collected.clear();
      _status = 'Запускаю сбор цен для магазина ${widget.store.storeId}...';
    });

    final js = LentaJsCollector.buildCollectorScript(
      storeId: widget.store.storeId,
      items: widget.items,
      isWindowsBridge: Platform.isWindows,
    );

    if (Platform.isAndroid && _androidCtrl != null) {
      await _androidCtrl!.runJavaScript(js);
    } else if (Platform.isWindows && _winCtrl != null && _winReady) {
      await _winCtrl!.executeScript(js);
    }
  }

  Future<void> _cancelCollection() async {
    if (Platform.isAndroid && _androidCtrl != null) {
      await _androidCtrl!.runJavaScript(LentaJsCollector.cancelScript);
    } else if (Platform.isWindows && _winCtrl != null && _winReady) {
      await _winCtrl!.executeScript(LentaJsCollector.cancelScript);
    }
  }

  @override
  void dispose() {
    _winMsgSub?.cancel();
    _winCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.items.isEmpty ? 1 : widget.items.length;
    final progress = _done / total;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF171A21),
        title: Text(
          'Обновление цен · ${widget.store.city} (${widget.store.storeId})',
          style: const TextStyle(fontSize: 15),
        ),
        actions: [
          if (_collected.isNotEmpty)
            TextButton.icon(
              onPressed: () => Navigator.pop(context, _collected),
              icon: const Icon(Icons.check, color: Color(0xFF22C55E)),
              label: Text(
                'Сохранить (${_collected.length})',
                style: const TextStyle(color: Color(0xFF22C55E)),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            color: const Color(0xFF171A21),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _status,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFD0D5DD)),
                ),
                const SizedBox(height: 8),
                if (_collecting || _done > 0) ...[
                  LinearProgressIndicator(value: progress.clamp(0.0, 1.0)),
                  const SizedBox(height: 8),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (!_collecting)
                      FilledButton.icon(
                        onPressed: _initError == null ? _startCollection : null,
                        icon: const Icon(Icons.play_arrow, size: 18),
                        label: const Text('Запустить сбор цен'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _cancelCollection,
                        icon: const Icon(Icons.stop, size: 18),
                        label: const Text('Остановить'),
                      ),
                    if (_collected.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed: () => Navigator.pop(context, _collected),
                        icon: const Icon(Icons.save, size: 18),
                        label: Text('Применить (${_collected.length})'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: _initError != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _initError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFF59E0B)),
                      ),
                    ),
                  )
                : _buildWebView(),
          ),
        ],
      ),
    );
  }

  Widget _buildWebView() {
    if (Platform.isAndroid && _androidCtrl != null) {
      return wf.WebViewWidget(controller: _androidCtrl!);
    }
    if (Platform.isWindows && _winCtrl != null && _winReady) {
      return ww.Webview(_winCtrl!);
    }
    return const Center(child: CircularProgressIndicator());
  }
}
