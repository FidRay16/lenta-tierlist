import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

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
class UpdateService {
  static const String currentVersion = '0.2.0';
  static const String repoOwner = 'FidRay16';
  static const String repoName = 'lenta-tierlist';

  static String get latestReleaseApi =>
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';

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
      if (!_isNewer(remoteVersion, currentVersion)) return null;

      final assets = (data['assets'] as List<dynamic>? ?? []);
      String? apkUrl;
      String? winZipUrl;
      for (final rawAsset in assets) {
        if (rawAsset is Map<String, dynamic>) {
          final name = (rawAsset['name'] ?? '').toString().toLowerCase();
          final url = (rawAsset['browser_download_url'] ?? '').toString();
          if (name.endsWith('.apk') && url.isNotEmpty) apkUrl = url;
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

  static bool _isNewer(String remote, String local) {
    final rParts = remote.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final lParts = local.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final maxLen = rParts.length > lParts.length ? rParts.length : lParts.length;
    for (var i = 0; i < maxLen; i++) {
      final r = i < rParts.length ? rParts[i] : 0;
      final l = i < lParts.length ? lParts[i] : 0;
      if (r > l) return true;
      if (r < l) return false;
    }
    return false;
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
      final apkPath = '${tmp.path}/lenta_tierlist_${release.version}.apk';
      await _downloadFile(url, apkPath, onProgress, 'Скачиваю APK...');
      onProgress(1.0, 'Запускаю установку Android...');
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
      final zipPath = '${tmp.path}/lenta_tierlist_${release.version}_win.zip';
      await _downloadFile(url, zipPath, onProgress, 'Скачиваю обновление Windows...');

      onProgress(1.0, 'Подготовка перезапуска...');
      final exePath = Platform.resolvedExecutable;
      final appDir = File(exePath).parent.path;
      final scriptPath = '${tmp.path}/update_lenta_tierlist.ps1';

      final scriptLines = [
        'param([int]\$TargetPid, [string]\$ZipPath, [string]\$AppDir, [string]\$ExePath)',
        'while (Get-Process -Id \$TargetPid -ErrorAction SilentlyContinue) { Start-Sleep -Milliseconds 300 }',
        'Expand-Archive -Path \$ZipPath -DestinationPath \$AppDir -Force',
        'Start-Process -FilePath \$ExePath',
        'Remove-Item -Path \$ZipPath -Force -ErrorAction SilentlyContinue',
      ];
      await File(scriptPath).writeAsString(scriptLines.join('\r\n'));

      await Process.start(
        'powershell.exe',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          scriptPath,
          '-TargetPid',
          '$pid',
          '-ZipPath',
          zipPath,
          '-AppDir',
          appDir,
          '-ExePath',
          exePath,
        ],
        mode: ProcessStartMode.detached,
      );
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
