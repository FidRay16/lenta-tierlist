import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../constants.dart';

class ReleaseInfo {
  final String tag;
  final String version;
  final String notes;
  final String? androidApkUrl;
  final String? windowsZipUrl;

  const ReleaseInfo({
    required this.tag,
    required this.version,
    required this.notes,
    this.androidApkUrl,
    this.windowsZipUrl,
  });
}

/// Автообновление напрямую из GitHub Releases (FidRay16/lenta-tierlist).
/// На Windows корректно работает с кириллицей в пути (например, F:\Мусорка\...)
/// за счёт UTF-8 с BOM PowerShell-скрипта и -LiteralPath.
class UpdateService {
  static const String currentVersion = kAppVersion;

  static String get latestReleaseApi =>
      'https://api.github.com/repos/$kGithubRepoOwner/$kGithubRepoName/releases/latest';

  Future<ReleaseInfo?> checkForUpdate() async {
    try {
      final res = await http.get(
        Uri.parse(latestReleaseApi),
        headers: {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 12));

      if (res.statusCode != 200) return null;

      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final tag = (data['tag_name'] ?? '').toString().trim();
      final remoteVersion = tag.startsWith('v') ? tag.substring(1) : tag;
      if (!isNewerVersion(remoteVersion, currentVersion)) return null;

      final assets = (data['assets'] as List<dynamic>? ?? []);
      String? apkUrl;
      String? winZipUrl;
      for (final rawAsset in assets) {
        if (rawAsset is Map<String, dynamic>) {
          final name = (rawAsset['name'] ?? '').toString().toLowerCase();
          final url = (rawAsset['browser_download_url'] ?? '').toString();
          if (name.endsWith('.apk') && url.isNotEmpty) {
            apkUrl = url;
          }
          if (name.endsWith('.zip') && name.contains('windows') && url.isNotEmpty) {
            winZipUrl = url;
          }
        }
      }

      return ReleaseInfo(
        tag: tag,
        version: remoteVersion,
        notes: (data['body'] ?? 'Доступна новая версия приложения.').toString(),
        androidApkUrl: apkUrl,
        windowsZipUrl: winZipUrl,
      );
    } catch (_) {
      return null;
    }
  }

  /// Сравнивает семантические версии (например, '0.3.2' > '0.3.0').
  static bool isNewerVersion(String remote, String local) {
    final cleanRemote = remote.trim().replaceFirst(RegExp(r'^v'), '').split('+').first;
    final cleanLocal = local.trim().replaceFirst(RegExp(r'^v'), '').split('+').first;
    final rParts = cleanRemote.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final lParts = cleanLocal.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final maxLen = rParts.length > lParts.length ? rParts.length : lParts.length;
    for (var i = 0; i < maxLen; i++) {
      final r = i < rParts.length ? rParts[i] : 0;
      final l = i < lParts.length ? lParts[i] : 0;
      if (r > l) return true;
      if (r < l) return false;
    }
    return false;
  }

  /// Экранирование строки для однокавычечного PowerShell-литерала.
  static String _psQuote(String value) {
    final escaped = value.replaceAll("'", "''");
    return "'$escaped'";
  }

  Future<void> downloadAndInstall({
    required ReleaseInfo release,
    required void Function(double progress, String status) onProgress,
  }) async {
    if (Platform.isAndroid) {
      final url = release.androidApkUrl;
      if (url == null) {
        throw Exception('В релизе ${release.tag} не найден APK-файл для Android.');
      }
      final tmp = await getTemporaryDirectory();
      final apkPath = '${tmp.path}/lenta-chocolate-android-${release.version}.apk';
      await _downloadFile(url, apkPath, onProgress, 'Скачивание обновления...');
      onProgress(1.0, 'Запуск установщика...');
      final result = await OpenFilex.open(
        apkPath,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        throw Exception('Не удалось открыть установщик APK: ${result.message}');
      }
      return;
    }

    if (Platform.isWindows) {
      final url = release.windowsZipUrl;
      if (url == null) {
        throw Exception('В релизе ${release.tag} не найден ZIP-архив для Windows.');
      }
      final tmp = await getTemporaryDirectory();
      final zipPath = '${tmp.path}\\lenta_tierlist_${release.version}_win.zip';
      final extractDir = '${tmp.path}\\lenta_tierlist_extract_${release.version}';
      final logPath = '${tmp.path}\\lenta_updater.log';
      final scriptPath = '${tmp.path}\\update_lenta_tierlist.ps1';

      await _downloadFile(url, zipPath, onProgress, 'Скачивание обновления...');

      onProgress(1.0, 'Перезапуск...');
      final exePath = Platform.resolvedExecutable;
      final appDir = File(exePath).parent.path;

      // Пишем UTF-8 С BOM, чтобы Windows PowerShell 5.1 гарантированно корректно
      // читал кириллические пути (например, F:\Мусорка\Chocolate_tierlist\...).
      final scriptLines = [
        '\$ErrorActionPreference = "Stop"',
        '\$logPath = ${_psQuote(logPath)}',
        '\$targetPid = $pid',
        '\$zipPath = ${_psQuote(zipPath)}',
        '\$extractDir = ${_psQuote(extractDir)}',
        '\$appDir = ${_psQuote(appDir)}',
        '\$exePath = ${_psQuote(exePath)}',
        '\$selfScript = ${_psQuote(scriptPath)}',
        'function Log([string]\$msg) { "\$(Get-Date -Format s) \$msg" | Out-File -FilePath \$logPath -Append -Encoding utf8 }',
        'try {',
        '  Log "Start updater pid=\$targetPid appDir=\$appDir"',
        '  Wait-Process -Id \$targetPid -Timeout 30 -ErrorAction SilentlyContinue',
        '  Start-Sleep -Milliseconds 600',
        '  if (Test-Path -LiteralPath \$extractDir) { Remove-Item -LiteralPath \$extractDir -Recurse -Force }',
        '  Expand-Archive -LiteralPath \$zipPath -DestinationPath \$extractDir -Force',
        '  Copy-Item -LiteralPath (Join-Path \$extractDir "*") -Destination \$appDir -Recurse -Force',
        '  Log "Extracted successfully, launching \$exePath"',
        '  Start-Process -FilePath \$exePath -WorkingDirectory \$appDir',
        '  Log "Launched"',
        '} catch {',
        '  Log "ERROR: \$(\$_.Exception.Message)"',
        '} finally {',
        '  if (Test-Path -LiteralPath \$extractDir) { Remove-Item -LiteralPath \$extractDir -Recurse -Force -ErrorAction SilentlyContinue }',
        '  if (Test-Path -LiteralPath \$zipPath) { Remove-Item -LiteralPath \$zipPath -Force -ErrorAction SilentlyContinue }',
        '  Remove-Item -LiteralPath \$selfScript -Force -ErrorAction SilentlyContinue',
        '}',
      ];

      final scriptBytes = <int>[
        0xEF, 0xBB, 0xBF, // UTF-8 BOM
        ...utf8.encode(scriptLines.join('\r\n')),
      ];
      await File(scriptPath).writeAsBytes(scriptBytes, flush: true);

      try {
        await Process.start(
          'powershell.exe',
          [
            '-NoProfile',
            '-ExecutionPolicy',
            'Bypass',
            '-WindowStyle',
            'Hidden',
            '-File',
            scriptPath,
          ],
          mode: ProcessStartMode.detached,
        );
      } catch (e) {
        throw Exception(
          'Не удалось запустить скрипт автообновления PowerShell ($e). '
          'Скачайте архив вручную со страницы релизов GitHub.',
        );
      }
      exit(0);
    }

    throw Exception('Автообновление поддерживается на Android и Windows.');
  }

  Future<void> _downloadFile(
    String url,
    String targetPath,
    void Function(double progress, String status) onProgress,
    String label,
  ) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url));
      final res = await client.send(req);
      if (res.statusCode != 200) {
        throw Exception('Ошибка скачивания: HTTP ${res.statusCode}');
      }
      final total = res.contentLength ?? 0;
      var received = 0;
      final file = File(targetPath);
      final sink = file.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress(received / total, '$label ${(received * 100 / total).round()}%');
        } else {
          onProgress(0.0, '$label ${(received / 1024 / 1024).toStringAsFixed(1)} МБ');
        }
      }
      await sink.flush();
      await sink.close();
    } finally {
      client.close();
    }
  }
}
