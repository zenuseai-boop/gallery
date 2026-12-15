import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DeviceMediaRecord {
  final String id;
  final String uri;
  final String name;
  final bool isVideo;
  final int dateAddedMs;
  final int dateModifiedMs;
  final int sizeBytes;
  final int width;
  final int height;
  final String mime;
  final String album;
  final int durationMs;

  const DeviceMediaRecord({
    required this.id,
    required this.uri,
    required this.name,
    required this.isVideo,
    required this.dateAddedMs,
    required this.dateModifiedMs,
    required this.sizeBytes,
    required this.width,
    required this.height,
    required this.mime,
    required this.album,
    required this.durationMs,
  });
}

/// Production native bridge to Android MediaStore / WallpaperManager / FileProvider / PdfDocument.
/// Includes an in-memory LRU thumbnail cache for 120fps lag-free scrolling.
class NativeGalleryBridge {
  static const _ch = MethodChannel('mochi/gallery_media');
  static final LinkedHashMap<String, Uint8List> _thumbMemCache = LinkedHashMap<String, Uint8List>();
  static final Map<String, Future<Uint8List?>> _inFlight = <String, Future<Uint8List?>>{};
  static const int _maxCachedThumbs = 180;

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  static Uint8List? getCachedThumb(String uri, {int size = 320}) => _thumbMemCache['$uri@$size'];

  static Future<bool> hasPermissions() async {
    if (!isSupported) return false;
    try {
      return await _ch.invokeMethod<bool>('hasPermissions') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestPermissions() async {
    if (!isSupported) return false;
    try {
      return await _ch.invokeMethod<bool>('requestPermissions') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<List<DeviceMediaRecord>> queryMedia({int limit = 360}) async {
    if (!isSupported) return const [];
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('queryMedia', {'limit': limit}) ?? const [];
      final out = <DeviceMediaRecord>[];
      for (final item in raw) {
        if (item is Map) {
          out.add(DeviceMediaRecord(
            id: (item['id'] ?? '').toString(),
            uri: (item['uri'] ?? '').toString(),
            name: (item['name'] ?? 'Photo').toString(),
            isVideo: item['isVideo'] == true,
            dateAddedMs: (item['dateAdded'] as num?)?.toInt() ?? 0,
            dateModifiedMs: (item['dateModified'] as num?)?.toInt() ?? 0,
            sizeBytes: (item['sizeBytes'] as num?)?.toInt() ?? 0,
            width: (item['width'] as num?)?.toInt() ?? 0,
            height: (item['height'] as num?)?.toInt() ?? 0,
            mime: (item['mime'] ?? 'image/jpeg').toString(),
            album: (item['album'] ?? 'Camera').toString(),
            durationMs: (item['durationMs'] as num?)?.toInt() ?? 0,
          ));
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static Future<Uint8List?> loadThumbnail(String uri, {int size = 320, bool isVideo = false}) {
    final key = '$uri@$size';
    final cached = _thumbMemCache[key];
    if (cached != null) return Future<Uint8List?>.value(cached);
    if (!isSupported) return Future<Uint8List?>.value(null);
    return _inFlight.putIfAbsent(key, () async {
      try {
        final bytes = await _ch.invokeMethod<Uint8List>('loadThumbnail', {
          'uri': uri,
          'width': size,
          'height': size,
          'isVideo': isVideo,
        });
        if (bytes != null && bytes.isNotEmpty) {
          if (_thumbMemCache.length >= _maxCachedThumbs) {
            _thumbMemCache.remove(_thumbMemCache.keys.first);
          }
          _thumbMemCache[key] = bytes;
        }
        return bytes;
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  static Future<Uint8List?> loadFullBytes(String uri, {int maxDim = 2048}) async {
    if (!isSupported) return null;
    try {
      return await _ch.invokeMethod<Uint8List>('loadFullBytes', {'uri': uri, 'maxDim': maxDim});
    } catch (_) {
      return null;
    }
  }

  static Future<String?> saveEditedImage(Uint8List bytes, String fileName) async {
    if (!isSupported) return null;
    try {
      return await _ch.invokeMethod<String>('saveEditedImage', {'bytes': bytes, 'fileName': fileName});
    } catch (_) {
      return null;
    }
  }

  static Future<bool> setWallpaper({String? uri, Uint8List? bytes}) async {
    if (!isSupported) return false;
    try {
      return await _ch.invokeMethod<bool>('setWallpaper', {'uri': uri, 'bytes': bytes}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareFiles({List<String> uris = const [], Uint8List? bytes, String? fileName}) async {
    if (!isSupported) return false;
    try {
      return await _ch.invokeMethod<bool>('shareFiles', {
        'uris': uris,
        'bytes': bytes,
        'fileName': fileName ?? 'mochi_share.png',
      }) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> createPdf({String? uri, Uint8List? bytes, required String title}) async {
    if (!isSupported) return null;
    try {
      return await _ch.invokeMethod<String>('createPdf', {'uri': uri, 'bytes': bytes, 'title': title});
    } catch (_) {
      return null;
    }
  }

  static Future<String?> hideToVault(String uri, String id) async {
    if (!isSupported) return null;
    try {
      return await _ch.invokeMethod<String>('hideToVault', {'uri': uri, 'id': id});
    } catch (_) {
      return null;
    }
  }

  static Future<bool> deleteMedia(List<String> uris) async {
    if (!isSupported || uris.isEmpty) return true;
    try {
      return await _ch.invokeMethod<bool>('deleteMedia', {'uris': uris}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openVideo(String uri) async {
    if (!isSupported) return false;
    try {
      return await _ch.invokeMethod<bool>('openVideo', {'uri': uri}) ?? false;
    } catch (_) {
      return false;
    }
  }
}
