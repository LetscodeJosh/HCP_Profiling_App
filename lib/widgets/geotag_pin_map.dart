import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../services/geotag_service.dart';

/// Compact dark-themed interactive geotag pin map for `SubmissionHistoryScreen`.
/// Safely omits network tile requests when offline or in widget tests (rendering an interactive
/// coordinate-grid canvas with pin marker and pan/zoom controls with zero pending HTTP timers).
class GeotagPinMapCard extends StatefulWidget {
  final SubmissionGeotag geotag;
  final bool allowNetworkTiles;
  final TileProvider? tileProviderOverride;

  /// Optional global test switch to suppress live OSM network tile fetches in widget tests.
  @visibleForTesting
  static bool disableNetworkTilesForTesting = false;

  const GeotagPinMapCard({
    Key? key,
    required this.geotag,
    this.allowNetworkTiles = true,
    this.tileProviderOverride,
  }) : super(key: key);

  @override
  State<GeotagPinMapCard> createState() => _GeotagPinMapCardState();
}

class _GeotagPinMapCardState extends State<GeotagPinMapCard> {
  final MapController _mapController = MapController();
  double _currentZoom = 16.0;

  LatLng get _pinPoint => LatLng(widget.geotag.latitude, widget.geotag.longitude);

  void _recenter() {
    setState(() => _currentZoom = 16.0);
    _mapController.move(_pinPoint, _currentZoom);
  }

  void _zoomBy(double delta) {
    final next = (_currentZoom + delta).clamp(4.0, 18.0);
    setState(() => _currentZoom = next);
    _mapController.move(_mapController.camera.center, next);
  }

  String _formatCapturedAt(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final mon = months[(dt.month - 1).clamp(0, 11)];
    final hour12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final min = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$mon ${dt.day}, ${dt.year} • $hour12:$min $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final useNetworkTiles =
        widget.allowNetworkTiles && !GeotagPinMapCard.disableNetworkTilesForTesting;
    final tag = widget.geotag;
    final isOfflinePin = tag.source == 'gps_offline';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF27272A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF3F3F46)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF0066FF).withOpacity(0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.location_on_rounded, color: Color(0xFF38BDF8), size: 17),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Profiling Location (Geotag)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isOfflinePin
                      ? const Color(0xFF4F46E5).withOpacity(0.25)
                      : const Color(0xFF059669).withOpacity(0.22),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isOfflinePin ? const Color(0xFF818CF8) : const Color(0xFF34D399),
                    width: 0.7,
                  ),
                ),
                child: Text(
                  isOfflinePin ? 'GPS Offline' : 'GPS Verified',
                  style: TextStyle(
                    color: isOfflinePin ? const Color(0xFFC7D2FE) : const Color(0xFFA7F3D0),
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Specific Human-Readable Location
          Text(
            tag.displayLocation,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 6),

          // Coordinates + Accuracy + Capture Timestamp
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              _buildMetaPill(
                Icons.my_location_rounded,
                'Lat/Lng: ${tag.formattedCoordinates}',
              ),
              if (tag.accuracyMeters != null)
                _buildMetaPill(
                  Icons.radar_rounded,
                  '±${tag.accuracyMeters!.toStringAsFixed(0)} m',
                ),
              _buildMetaPill(
                Icons.schedule_rounded,
                _formatCapturedAt(tag.capturedAt),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Compact Interactive Pin Map
          SizedBox(
            height: 205,
            width: double.infinity,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                children: [
                  Container(
                    color: const Color(0xFF0F172A),
                    child: FlutterMap(
                      mapController: _mapController,
                      options: MapOptions(
                        initialCenter: _pinPoint,
                        initialZoom: _currentZoom,
                        minZoom: 4.0,
                        maxZoom: 18.0,
                        backgroundColor: const Color(0xFF0F172A),
                      ),
                      children: [
                        if (useNetworkTiles || widget.tileProviderOverride != null)
                          TileLayer(
                            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.pims.hcpnexus',
                            tileDisplay: const TileDisplay.instantaneous(),
                            tileProvider: widget.tileProviderOverride,
                          ),
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: _pinPoint,
                              width: 48,
                              height: 48,
                              alignment: Alignment.topCenter,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFDC2626),
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white, width: 2),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withOpacity(0.45),
                                          blurRadius: 6,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.location_on_rounded,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Offline / No-tile indicator pill
                  if (!useNetworkTiles && widget.tileProviderOverride == null)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0B192C).withOpacity(0.88),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.map_outlined, color: Color(0xFF38BDF8), size: 12),
                            SizedBox(width: 5),
                            Text(
                              'Offline Map Canvas (Pin Recorded)',
                              style: TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Interactive Zoom & Recenter Controls
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildMapControlBtn(Icons.add_rounded, 'Zoom in', () => _zoomBy(1.0)),
                        const SizedBox(height: 4),
                        _buildMapControlBtn(Icons.remove_rounded, 'Zoom out', () => _zoomBy(-1.0)),
                        const SizedBox(height: 4),
                        _buildMapControlBtn(Icons.my_location_rounded, 'Recenter pin', _recenter),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaPill(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF18181B),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF3F3F46)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: const Color(0xFF94A3B8), size: 12),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 11, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }

  Widget _buildMapControlBtn(IconData icon, String tooltip, VoidCallback onTap) {
    return Material(
      color: const Color(0xFF0B192C).withOpacity(0.9),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(icon, color: Colors.white, size: 16),
          ),
        ),
      ),
    );
  }
}
