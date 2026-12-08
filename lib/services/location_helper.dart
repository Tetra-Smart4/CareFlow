import 'package:geolocator/geolocator.dart';

class CapturedLocation {
  final double latitude;
  final double longitude;
  final String displaySummary;

  const CapturedLocation({
    required this.latitude,
    required this.longitude,
    required this.displaySummary,
  });
}

class LocationHelper {
  /// Captures the device/browser's current GPS coordinates using `geolocator`
  /// with clear user-facing errors when disabled or denied.
  static Future<({CapturedLocation? location, String? error})>
      captureCurrentLocation() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return (
          location: null,
          error:
              'Location services are turned off. Please enable GPS or browser location access.',
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied) {
        return (
          location: null,
          error:
              'Location permission denied. Please allow location access and try again.',
        );
      }

      if (permission == LocationPermission.deniedForever) {
        return (
          location: null,
          error:
              'Location permission is permanently blocked. Enable it in browser or device settings, or enter your city manually.',
        );
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );

      final summary =
          'GPS (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})';

      return (
        location: CapturedLocation(
          latitude: pos.latitude,
          longitude: pos.longitude,
          displaySummary: summary,
        ),
        error: null,
      );
    } catch (e) {
      return (
        location: null,
        error: 'Could not read current location: $e',
      );
    }
  }
}
