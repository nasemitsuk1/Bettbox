import 'dart:async';
import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/models/models.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart';

class CustomFontException implements Exception {
  final String message;

  const CustomFontException(this.message);

  @override
  String toString() => message;
}

typedef ImportedCustomFont = ({
  String fileName,
  String displayName,
  String familyName,
});

/// Manages validation, local persistence, and runtime registration of custom fonts.
class CustomFontManager {
  static CustomFontManager? _instance;
  static const int _minFontBytes = 12;
  static const int _maxFontBytes = 64 * 1024 * 1024;
  static const Set<String> _supportedExtensions = {'.ttf', '.otf'};

  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  final Map<String, String> _loadedFamilies = {};
  final Map<String, Future<String?>> _inFlightLoads = {};

  CustomFontManager._internal();

  factory CustomFontManager() {
    _instance ??= CustomFontManager._internal();
    return _instance!;
  }

  static String familyNameFor(String fileName) {
    return 'CustomFont_${basenameWithoutExtension(fileName)}';
  }

  static bool isSupportedExtension(String nameOrPath) {
    return _supportedExtensions.contains(extension(nameOrPath).toLowerCase());
  }

  /// Checks whether [bytes] starts with a valid SFNT signature (`0x00010000`, `OTTO`, `true`, or `typ1`).
  static bool isValidSfntHeader(Uint8List bytes) {
    if (bytes.length < _minFontBytes) return false;
    final b0 = bytes[0];
    final b1 = bytes[1];
    final b2 = bytes[2];
    final b3 = bytes[3];
    // 0x00010000 (TrueType)
    if (b0 == 0x00 && b1 == 0x01 && b2 == 0x00 && b3 == 0x00) return true;
    // 'OTTO' (OpenType CFF)
    if (b0 == 0x4F && b1 == 0x54 && b2 == 0x54 && b3 == 0x4F) return true;
    // 'true' (Apple TrueType)
    if (b0 == 0x74 && b1 == 0x72 && b2 == 0x75 && b3 == 0x65) return true;
    // 'typ1' (PostScript Type 1 SFNT)
    if (b0 == 0x74 && b1 == 0x79 && b2 == 0x70 && b3 == 0x31) return true;
    return false;
  }

  String? loadedFamilyFor(String? fileName) {
    final safeName = _sanitizeFileName(fileName);
    if (safeName == null) return null;
    return _loadedFamilies[safeName];
  }

  String? resolveFontFamily(ThemeProps themeProps) {
    if (themeProps.useCustomFont && themeProps.customFontFile != null) {
      final family = loadedFamilyFor(themeProps.customFontFile);
      if (family != null) return family;
    }
    if (themeProps.useHarmonyFont) {
      return 'HarmonyOS_Sans';
    }
    return null;
  }

  Future<bool> fontFileExists(String? fileName) async {
    final safeName = _sanitizeFileName(fileName);
    if (safeName == null) return false;
    try {
      final file = File(join(await appPath.fontsPath, safeName));
      return await file.exists();
    } catch (_) {
      return false;
    }
  }

  /// Preloads a previously saved font file from `<dataDir>/fonts/`, returning null if missing or invalid.
  Future<String?> loadSavedFont(String? fileName) {
    final safeName = _sanitizeFileName(fileName);
    if (safeName == null || !isSupportedExtension(safeName)) {
      return Future.value(null);
    }
    final cached = _loadedFamilies[safeName];
    if (cached != null) return Future.value(cached);
    return _inFlightLoads[safeName] ??= _loadSavedFontInternal(
      safeName,
    ).whenComplete(() => unawaited(_inFlightLoads.remove(safeName)));
  }

  Future<String?> _loadSavedFontInternal(String safeName) async {
    try {
      final file = File(join(await appPath.fontsPath, safeName));
      if (!await file.exists()) {
        return null;
      }
      final bytes = await file.readAsBytes();
      if (bytes.length > _maxFontBytes || !isValidSfntHeader(bytes)) {
        commonPrint.warn(
          'Invalid saved font file ignored: $safeName',
          module: 'Font',
        );
        return null;
      }
      final familyName = familyNameFor(safeName);
      await _registerFontBytes(familyName, bytes);
      _loadedFamilies[safeName] = familyName;
      revision.value++;
      return familyName;
    } catch (e) {
      commonPrint.warn('Load saved font failed ($safeName): $e', module: 'Font');
      return null;
    }
  }

  /// Validates, persists, registers via [FontLoader], and cleans up orphaned font files.
  Future<ImportedCustomFont> importFont(PlatformFile picked) async {
    final sourceExt = _resolveExtension(picked);
    if (sourceExt == null) {
      throw CustomFontException(appLocalizations.invalidFontFile);
    }

    final fileLength = picked.lengthSync() ?? await picked.length();
    if (fileLength != null && fileLength > _maxFontBytes) {
      throw CustomFontException(appLocalizations.invalidFontFile);
    }

    final bytes = await _readPickedBytes(picked);
    if (bytes.length > _maxFontBytes || !isValidSfntHeader(bytes)) {
      throw CustomFontException(appLocalizations.invalidFontFile);
    }

    final hash = md5.convert(bytes).toString().substring(0, 12);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = 'custom_${hash}_$stamp$sourceExt';
    final familyName = familyNameFor(fileName);
    final displayName = _resolveDisplayName(picked);

    final fontsDir = Directory(await appPath.fontsPath);
    await fontsDir.create(recursive: true);
    final targetFile = File(join(fontsDir.path, fileName));
    final tempFile = File('${targetFile.path}.tmp');
    await tempFile.writeAsBytes(bytes, flush: true);
    try {
      await tempFile.rename(targetFile.path);
    } catch (_) {
      await tempFile.copy(targetFile.path);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }

    try {
      await _registerFontBytes(familyName, bytes);
    } catch (e) {
      if (await targetFile.exists()) {
        try {
          await targetFile.delete();
        } catch (_) {}
      }
      commonPrint.warn('FontLoader failed ($fileName): $e', module: 'Font');
      throw CustomFontException(appLocalizations.invalidFontFile);
    }

    _loadedFamilies[fileName] = familyName;
    revision.value++;
    await cleanOrphanedFonts(keep: {fileName});

    return (
      fileName: fileName,
      displayName: displayName,
      familyName: familyName,
    );
  }

  Future<void> clearAllFonts() async {
    _loadedFamilies.clear();
    revision.value++;
    await cleanOrphanedFonts();
  }

  Future<void> cleanOrphanedFonts({Set<String> keep = const {}}) async {
    try {
      final dir = Directory(await appPath.fontsPath);
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        final name = basename(entity.path);
        if (keep.contains(name)) continue;
        _loadedFamilies.remove(name);
        try {
          await entity.delete(recursive: true);
        } catch (e) {
          commonPrint.warn(
            'Delete font file failed ($name): $e',
            module: 'Font',
          );
        }
      }
    } catch (e) {
      commonPrint.warn('Clean fonts dir failed: $e', module: 'Font');
    }
  }

  Future<void> _registerFontBytes(String familyName, Uint8List bytes) async {
    final loader = FontLoader(familyName);
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  String? _sanitizeFileName(String? fileName) {
    if (fileName == null || fileName.isEmpty) return null;
    if (fileName.contains('/') || fileName.contains('\\')) return null;
    final base = basename(fileName);
    if (base.isEmpty || base != fileName) return null;
    return base;
  }

  String? _resolveExtension(PlatformFile file) {
    final nameExt = extension(file.name).toLowerCase();
    if (_supportedExtensions.contains(nameExt)) return nameExt;
    final path = file.path;
    if (path != null && path.isNotEmpty) {
      final pathExt = extension(path).toLowerCase();
      if (_supportedExtensions.contains(pathExt)) return pathExt;
    }
    return null;
  }

  String _resolveDisplayName(PlatformFile file) {
    final fromName = basenameWithoutExtension(file.name).trim();
    if (fromName.isNotEmpty) return fromName;
    final path = file.path;
    if (path != null && path.isNotEmpty) {
      final fromPath = basenameWithoutExtension(path).trim();
      if (fromPath.isNotEmpty) return fromPath;
    }
    return appLocalizations.customFont;
  }

  Future<Uint8List> _readPickedBytes(PlatformFile file) async {
    final path = file.path;
    if (path != null && path.isNotEmpty) {
      final diskFile = File(path);
      if (await diskFile.exists()) {
        return await diskFile.readAsBytes();
      }
    }
    return await file.readAsBytes();
  }
}

final customFontManager = CustomFontManager();
