import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'app_logger.dart';

/// Immutable geotag metadata captured silently when Step 1 privacy consent is confirmed.
/// Persisted inside `HCP Profile Submission` (`changes_json['geotag']` & `change_summary_html`)
/// so ERPNext v15 accepts it without requiring custom schema migrations and survives offline sync.
class SubmissionGeotag {
  final double latitude;
  final double longitude;
  final double? accuracyMeters;
  final String? address;
  final String? street;
  final String? barangay;
  final String? city;
  final String? province;
  final String capturedAt;
  final String source; // 'gps_online', 'gps_offline', 'gps_last_known'

  const SubmissionGeotag({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
    this.address,
    this.street,
    this.barangay,
    this.city,
    this.province,
    required this.capturedAt,
    this.source = 'gps_online',
  });

  String get formattedCoordinates =>
      '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';

  bool get isOfflineUnresolved {
    final addr = (address ?? '').trim();
    final isFallbackLabel = addr.isEmpty || addr.contains('(Offline GPS Pin)');
    final hasStructuredAddress =
        (street ?? '').trim().isNotEmpty ||
        (barangay ?? '').trim().isNotEmpty ||
        (city ?? '').trim().isNotEmpty ||
        (province ?? '').trim().isNotEmpty;
    return isFallbackLabel && !hasStructuredAddress;
  }

  /// Clean, human-readable location summary prioritizing specific street/barangay/city/province.
  String get displayLocation {
    final parts = <String>[
      if ((street ?? '').trim().isNotEmpty) street!.trim(),
      if ((barangay ?? '').trim().isNotEmpty) barangay!.trim(),
      if ((city ?? '').trim().isNotEmpty) city!.trim(),
      if ((province ?? '').trim().isNotEmpty) province!.trim(),
    ];
    if (parts.isNotEmpty) {
      // Deduplicate consecutive identical segments (case-insensitive)
      final deduped = <String>[];
      for (final p in parts) {
        if (!deduped.any((d) => d.toLowerCase() == p.toLowerCase())) {
          deduped.add(p);
        }
      }
      return deduped.join(', ');
    }
    if ((address ?? '').trim().isNotEmpty) {
      return address!.trim();
    }
    final latDir = latitude >= 0 ? 'N' : 'S';
    final lngDir = longitude >= 0 ? 'E' : 'W';
    return 'GPS ${latitude.abs().toStringAsFixed(5)}° $latDir, ${longitude.abs().toStringAsFixed(5)}° $lngDir (Offline GPS Pin)';
  }

  SubmissionGeotag copyWith({
    double? latitude,
    double? longitude,
    double? accuracyMeters,
    String? address,
    String? street,
    String? barangay,
    String? city,
    String? province,
    String? capturedAt,
    String? source,
  }) {
    return SubmissionGeotag(
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      accuracyMeters: accuracyMeters ?? this.accuracyMeters,
      address: address ?? this.address,
      street: street ?? this.street,
      barangay: barangay ?? this.barangay,
      city: city ?? this.city,
      province: province ?? this.province,
      capturedAt: capturedAt ?? this.capturedAt,
      source: source ?? this.source,
    );
  }

  static const String erpNextHtmlStartMarker = '<!--GEOTAG_VERIFICATION_START-->';
  static const String erpNextHtmlEndMarker = '<!--GEOTAG_VERIFICATION_END-->';
  static const String erpNextAuditTag = '[HCP_GEOTAG_VERIFIED]';
  static const HtmlEscape _htmlEscaper = HtmlEscape(HtmlEscapeMode.element);

  bool get hasValidCoordinates =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude.abs() <= 90 &&
      longitude.abs() <= 180 &&
      !(latitude == 0 && longitude == 0);

  static String _sanitizeAuditToken(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n|<>]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Generates a Frappe-sanitizer-proof structured audit comment stored on ERPNext `Comment`
  /// (never overwritten by the `HCP Profile Submission` Python controller and filtered out of mobile UI).
  String toErpNextAuditComment() {
    if (!hasValidCoordinates) return '';
    final loc = _sanitizeAuditToken(displayLocation);
    final coords = formattedCoordinates;
    final acc = (accuracyMeters != null && accuracyMeters!.isFinite && accuracyMeters! >= 0)
        ? '±${accuracyMeters!.round()}m'
        : 'N/A';
    final captured = _sanitizeAuditToken(capturedAt);
    final src = _sanitizeAuditToken(source.isNotEmpty ? source : 'gps_online');
    return '$erpNextAuditTag | Location: $loc | Coordinates: $coords | Accuracy: $acc | Captured: $captured | Source: $src';
  }

  /// Returns true if a Frappe `Comment.content` string is an internal geotag audit record.
  static bool isGeotagAuditComment(String raw) {
    return raw.contains(erpNextAuditTag) || raw.contains('HCP_GEOTAG_META');
  }

  /// Parses a `[HCP_GEOTAG_VERIFIED]` audit comment back into a [SubmissionGeotag].
  static SubmissionGeotag? fromAuditComment(String raw) {
    if (!isGeotagAuditComment(raw)) return null;
    final clean = raw
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll(r'&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final coordMatch = RegExp(
      r'Coordinates:\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)',
      caseSensitive: false,
    ).firstMatch(clean);
    if (coordMatch == null) return null;
    final lat = double.tryParse(coordMatch.group(1) ?? '');
    final lng = double.tryParse(coordMatch.group(2) ?? '');
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) return null;
    if (lat.abs() > 90 || lng.abs() > 180 || (lat == 0 && lng == 0)) return null;

    String? extractField(String key) {
      final m = RegExp('$key:\\s*([^|]+)', caseSensitive: false).firstMatch(clean);
      final val = m?.group(1)?.trim() ?? '';
      return val.isNotEmpty ? val : null;
    }

    final rawLoc = extractField('Location');
    final parsedAddr = (rawLoc != null && !rawLoc.contains('(Offline GPS Pin)')) ? rawLoc : null;
    final rawAcc = extractField('Accuracy') ?? '';
    final accMatch = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(rawAcc);
    final acc = accMatch != null ? double.tryParse(accMatch.group(1)!) : null;
    final captured = extractField('Captured') ?? DateTime.now().toIso8601String();
    final src = extractField('Source') ?? 'gps_online';

    return SubmissionGeotag(
      latitude: lat,
      longitude: lng,
      accuracyMeters: acc,
      address: parsedAddr,
      capturedAt: captured,
      source: src,
    );
  }

  /// Generates an HTML-escaped Geotag Verification Card + interactive OpenStreetMap pin map
  /// strictly for ERPNext Desk (`HCP Profile Submission.change_summary_html`).
  /// Never rendered inside the Flutter mobile app (MedRep/DSM invisible).
  String toErpNextHtmlBlock() {
    if (!latitude.isFinite || !longitude.isFinite || latitude.abs() > 90 || longitude.abs() > 180) {
      return '';
    }
    const double delta = 0.0045;
    final String latStr = latitude.toStringAsFixed(6);
    final String lngStr = longitude.toStringAsFixed(6);
    final String minLng = (longitude - delta).clamp(-180.0, 180.0).toStringAsFixed(6);
    final String minLat = (latitude - delta).clamp(-90.0, 90.0).toStringAsFixed(6);
    final String maxLng = (longitude + delta).clamp(-180.0, 180.0).toStringAsFixed(6);
    final String maxLat = (latitude + delta).clamp(-90.0, 90.0).toStringAsFixed(6);

    final bool isOfflinePin = source == 'gps_offline';
    final String statusText = isOfflinePin ? 'GPS Offline Pin' : 'GPS Verified';
    final String badgeBg = isOfflinePin ? '#e0e7ff' : '#d1fae5';
    final String badgeFg = isOfflinePin ? '#3730a3' : '#065f46';

    final String escLocation = _htmlEscaper.convert(displayLocation);
    final String escCoords = _htmlEscaper.convert(formattedCoordinates);
    final String escCaptured = _htmlEscaper.convert(capturedAt);
    final String escAccuracy = accuracyMeters != null && accuracyMeters!.isFinite
        ? ' &bull; <b>Accuracy:</b> &plusmn;${accuracyMeters!.toStringAsFixed(0)}m'
        : '';

    final String embedUrl =
        'https://www.openstreetmap.org/export/embed.html?bbox=$minLng%2C$minLat%2C$maxLng%2C$maxLat&amp;layer=mapnik&amp;marker=$latStr%2C$lngStr';
    final String osmUrl = 'https://www.openstreetmap.org/?mlat=$latStr&amp;mlon=$lngStr#map=17/$latStr/$lngStr';
    final String gmapsUrl = 'https://www.google.com/maps/search/?api=1&amp;query=$latStr%2C$lngStr';

    return '$erpNextHtmlStartMarker'
        '<div style="margin-top:14px; padding:12px 14px; border:1px solid #cbd5e1; border-radius:8px; background:#f8fafc; font-size:12px; color:#1e293b;">'
        '<div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:6px;">'
        '<b style="font-size:13px; color:#0f172a;">Profiling Location Verification (Geotag)</b>'
        '<span style="background:$badgeBg; color:$badgeFg; padding:2px 8px; border-radius:10px; font-size:11px; font-weight:600;">$statusText</span>'
        '</div>'
        '<div style="margin-bottom:4px;"><b>Specific Location:</b> $escLocation</div>'
        '<div style="margin-bottom:4px;"><b>Coordinates (Lat, Lng):</b> <code>$escCoords</code>$escAccuracy</div>'
        '<div style="margin-bottom:8px; color:#475569;"><b>Captured At:</b> $escCaptured</div>'
        '<iframe width="100%" height="220" frameborder="0" scrolling="no" loading="lazy" '
        'referrerpolicy="no-referrer-when-downgrade" '
        'style="border:1px solid #cbd5e1; border-radius:6px; display:block;" '
        'src="$embedUrl"></iframe>'
        '<div style="margin-top:8px; font-size:11.5px;">'
        '<a href="$osmUrl" target="_blank" rel="noopener noreferrer" style="color:#0284c7; font-weight:600; text-decoration:none; margin-right:14px;">Open Pin on OpenStreetMap &#8599;</a>'
        '<a href="$gmapsUrl" target="_blank" rel="noopener noreferrer" style="color:#0284c7; font-weight:600; text-decoration:none;">Open Pin in Google Maps &#8599;</a>'
        '</div>'
        '</div>'
        '$erpNextHtmlEndMarker';
  }

  /// Replaces an existing geotag HTML block inside `change_summary_html` cleanly on reconnect sync
  /// without disturbing any existing `HCP Profile Submission` summary sections.
  static String replaceErpNextHtmlBlock(
    String existingHtml,
    SubmissionGeotag updatedTag, {
    SubmissionGeotag? previousTag,
  }) {
    final newBlock = updatedTag.toErpNextHtmlBlock();
    final startIdx = existingHtml.indexOf(erpNextHtmlStartMarker);
    final endIdx = existingHtml.indexOf(erpNextHtmlEndMarker);
    if (startIdx != -1 && endIdx != -1 && endIdx >= startIdx) {
      return existingHtml.substring(0, startIdx) +
          newBlock +
          existingHtml.substring(endIdx + erpNextHtmlEndMarker.length);
    }
    if (previousTag != null && existingHtml.contains('(Offline GPS Pin)')) {
      return existingHtml.replaceAll(previousTag.displayLocation, updatedTag.displayLocation);
    }
    return existingHtml + newBlock;
  }

  Map<String, dynamic> toJson() {
    return {
      'latitude': latitude,
      'longitude': longitude,
      if (accuracyMeters != null) 'accuracy_meters': accuracyMeters,
      if ((address ?? '').trim().isNotEmpty) 'address': address!.trim(),
      if ((street ?? '').trim().isNotEmpty) 'street': street!.trim(),
      if ((barangay ?? '').trim().isNotEmpty) 'barangay': barangay!.trim(),
      if ((city ?? '').trim().isNotEmpty) 'city': city!.trim(),
      if ((province ?? '').trim().isNotEmpty) 'province': province!.trim(),
      'display_location': displayLocation,
      'captured_at': capturedAt,
      'source': source,
    };
  }

  static double? _parseDouble(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw.toString().trim());
  }

  static SubmissionGeotag? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final lat = _parseDouble(map['latitude'] ?? map['lat'] ?? map['geotag_latitude']);
    final lng = _parseDouble(map['longitude'] ?? map['lng'] ?? map['lon'] ?? map['geotag_longitude']);
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    if (lat == 0 && lng == 0) return null;

    String? nonEmpty(dynamic v) {
      final s = (v ?? '').toString().trim();
      return s.isNotEmpty ? s : null;
    }

    final fallbackDisplay = nonEmpty(map['display_location']);
    final parsedAddress = nonEmpty(map['address'] ?? map['geotag_address']) ??
        ((fallbackDisplay != null && !fallbackDisplay.contains('(Offline GPS Pin)'))
            ? fallbackDisplay
            : null);

    return SubmissionGeotag(
      latitude: lat,
      longitude: lng,
      accuracyMeters: _parseDouble(map['accuracy_meters'] ?? map['accuracy']),
      address: parsedAddress,
      street: nonEmpty(map['street']),
      barangay: nonEmpty(map['barangay']),
      city: nonEmpty(map['city']),
      province: nonEmpty(map['province']),
      capturedAt: nonEmpty(map['captured_at'] ?? map['timestamp']) ?? DateTime.now().toIso8601String(),
      source: nonEmpty(map['source']) ?? 'gps_online',
    );
  }
}

/// Silent background geotagging & reverse-geocoding helper for Step 1 consent confirmation.
/// Never displays dialogs, snackbars, or settings redirects and never blocks profiling.
class GeotagService {
  @visibleForTesting
  static Future<SubmissionGeotag?> Function({required bool isOffline})? captureOverrideForTesting;

  @visibleForTesting
  static Future<SubmissionGeotag?> Function({required bool isOffline})? lastKnownOverrideForTesting;

  @visibleForTesting
  static Future<Map<String, String>?> Function(double lat, double lng)? reverseGeocodeOverrideForTesting;

  /// Ultra-fast (<50ms) non-prompting lookup of the device's cached last-known GPS fix.
  /// Never requests OS permissions or calls reverse geocoding so offline/indoor submits capture instantly.
  static Future<SubmissionGeotag?> captureLastKnownGeotag({
    required bool isOffline,
  }) async {
    if (lastKnownOverrideForTesting != null) {
      return lastKnownOverrideForTesting!(isOffline: isOffline);
    }
    try {
      final platform = GeolocatorPlatform.instance;
      final permission = await platform.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return null;
      }
      final pos = await platform.getLastKnownPosition();
      if (pos == null ||
          !pos.latitude.isFinite ||
          !pos.longitude.isFinite ||
          pos.latitude.abs() > 90 ||
          pos.longitude.abs() > 180 ||
          (pos.latitude == 0 && pos.longitude == 0)) {
        return null;
      }
      return SubmissionGeotag(
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: (pos.accuracy.isFinite && pos.accuracy >= 0) ? pos.accuracy : null,
        capturedAt: DateTime.now().toIso8601String(),
        source: isOffline ? 'gps_offline' : 'gps_last_known',
      );
    } catch (e) {
      AppLogger.d('GeotagService', 'Last-known GPS lookup skipped: $e');
      return null;
    }
  }

  /// Silently captures device GPS coordinates and resolves human-readable location when online.
  /// Returns `null` cleanly if GPS hardware or permissions are unavailable.
  static Future<SubmissionGeotag?> captureCurrentGeotag({
    required bool isOffline,
    http.Client? httpClient,
  }) async {
    if (captureOverrideForTesting != null) {
      return captureOverrideForTesting!(isOffline: isOffline);
    }

    try {
      final platform = GeolocatorPlatform.instance;
      LocationPermission permission = await platform.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await platform.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever ||
          permission == LocationPermission.unableToDetermine) {
        AppLogger.d('GeotagService', 'Location permission not granted ($permission); skipping geotag silently.');
        return null;
      }

      Position? pos;
      String source = isOffline ? 'gps_offline' : 'gps_online';

      final serviceEnabled = await platform.isLocationServiceEnabled();
      if (serviceEnabled) {
        try {
          pos = await platform.getCurrentPosition(
            locationSettings: LocationSettings(
              accuracy: isOffline ? LocationAccuracy.medium : LocationAccuracy.high,
              timeLimit: Duration(seconds: isOffline ? 3 : 6),
            ),
          );
        } catch (e) {
          AppLogger.d('GeotagService', 'Live GPS fix notice (trying last known): $e');
        }
      }

      if (pos == null) {
        try {
          pos = await platform.getLastKnownPosition();
          if (pos != null) {
            source = isOffline ? 'gps_offline' : 'gps_last_known';
          }
        } catch (e) {
          AppLogger.d('GeotagService', 'Last-known GPS unavailable: $e');
        }
      }

      if (pos == null ||
          !pos.latitude.isFinite ||
          !pos.longitude.isFinite ||
          pos.latitude.abs() > 90 ||
          pos.longitude.abs() > 180 ||
          (pos.latitude == 0 && pos.longitude == 0)) {
        return null;
      }

      final capturedAt = DateTime.now().toIso8601String();
      var geotag = SubmissionGeotag(
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy >= 0 ? pos.accuracy : null,
        capturedAt: capturedAt,
        source: source,
      );

      if (!isOffline) {
        final resolved = await reverseGeocode(
          pos.latitude,
          pos.longitude,
          httpClient: httpClient,
        );
        if (resolved != null) {
          geotag = geotag.copyWith(
            address: resolved['address'],
            street: resolved['street'],
            barangay: resolved['barangay'],
            city: resolved['city'],
            province: resolved['province'],
            source: 'gps_online',
          );
        }
      }

      return geotag;
    } catch (e) {
      AppLogger.d('GeotagService', 'Silent geotag capture skipped: $e');
      return null;
    }
  }

  /// Resolves latitude/longitude into street, barangay, city, province, and full address via HTTPS Nominatim.
  /// Returns `null` silently on offline/timeout/error without throwing.
  static Future<Map<String, String>?> reverseGeocode(
    double latitude,
    double longitude, {
    http.Client? httpClient,
  }) async {
    if (reverseGeocodeOverrideForTesting != null) {
      return reverseGeocodeOverrideForTesting!(latitude, longitude);
    }
    final client = httpClient ?? http.Client();
    final shouldClose = httpClient == null;
    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/reverse'
        '?format=jsonv2&lat=${latitude.toStringAsFixed(6)}&lon=${longitude.toStringAsFixed(6)}'
        '&addressdetails=1&zoom=18',
      );
      final resp = await client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': 'HCPNexus/1.1.1 (PIMS Field Verification)',
            },
          )
          .timeout(const Duration(seconds: 4));

      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        if (body is Map<String, dynamic>) {
          final addr = body['address'] is Map
              ? Map<String, dynamic>.from(body['address'] as Map)
              : const <String, dynamic>{};

          String pick(List<String> keys) {
            for (final k in keys) {
              final v = (addr[k] ?? '').toString().trim();
              if (v.isNotEmpty) return v;
            }
            return '';
          }

          final houseNum = pick(const ['house_number']);
          final road = pick(const ['road', 'pedestrian', 'footway', 'highway']);
          final building = pick(const ['hospital', 'clinic', 'amenity', 'building']);
          final streetParts = [
            if (building.isNotEmpty) building,
            if (houseNum.isNotEmpty && road.isNotEmpty) '$houseNum $road' else if (road.isNotEmpty) road,
          ];
          final street = streetParts.join(', ');
          final barangay = pick(const ['quarter', 'suburb', 'neighbourhood', 'village', 'hamlet']);
          final city = pick(const ['city', 'town', 'municipality', 'city_district']);
          final province = pick(const ['province', 'state', 'county', 'region']);
          final displayName = (body['display_name'] ?? '').toString().trim();

          return {
            if (displayName.isNotEmpty) 'address': displayName,
            if (street.isNotEmpty) 'street': street,
            if (barangay.isNotEmpty) 'barangay': barangay,
            if (city.isNotEmpty) 'city': city,
            if (province.isNotEmpty) 'province': province,
          };
        }
      }
    } catch (e) {
      AppLogger.d('GeotagService', 'Reverse geocode skipped: $e');
    } finally {
      if (shouldClose) {
        client.close();
      }
    }
    return null;
  }

  /// Enriches an offline-captured GPS pin with a human-readable address once internet reconnects.
  static Future<SubmissionGeotag> enrichAddressIfNeeded(
    SubmissionGeotag tag, {
    http.Client? httpClient,
  }) async {
    if (!tag.isOfflineUnresolved) return tag;
    final resolved = await reverseGeocode(
      tag.latitude,
      tag.longitude,
      httpClient: httpClient,
    );
    if (resolved == null) return tag;
    return tag.copyWith(
      address: resolved['address'],
      street: resolved['street'],
      barangay: resolved['barangay'],
      city: resolved['city'],
      province: resolved['province'],
      source: 'gps_online',
    );
  }
}
