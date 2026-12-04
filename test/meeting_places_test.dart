import 'package:flutter_test/flutter_test.dart';
import 'package:llamalla/data/meeting_places.dart';
import 'package:llamalla/services/location_service.dart';
import 'package:llamalla/utils/haversine.dart';
import 'package:llamalla/viewmodels/friends_view_model.dart';

class _FakeLocationService extends LocationService {
  _FakeLocationService(this.location);

  final UserLocation? location;

  @override
  Future<LocationResult> current() async => LocationResult(location: location);
}

void main() {
  test('catalog contains exactly the specified places and coordinates', () {
    expect(meetingPlaces.map((place) => place.name).toList(), [
      'Bistro',
      'Villa Paulina',
      'Centro del Japón',
      'Cinemateca de Bogotá',
      'Estatua de Alberto Magno ("El Bobo")',
      'Tostao (cerca del bloque IP)',
    ]);
    expect(
      meetingPlaces.map((place) => [place.latitude, place.longitude]).toList(),
      [
        [4.601000, -74.065000],
        [4.601370, -74.063600],
        [4.60105457720723, -74.06651223362803],
        [4.603207437233361, -74.06767613450646],
        [4.601216469209401, -74.06553740986553],
        [4.600324889919839, -74.0654061511275],
      ],
    );
    expect(meetingPlaces, hasLength(6));
  });

  test('calculates and sorts distances from the current location', () {
    const latitude = 4.601;
    const longitude = -74.065;
    final places = meetingPlacesForLocation(
      latitude: latitude,
      longitude: longitude,
    );

    expect(places.first.name, 'Bistro');
    expect(places.first.distance, '0 m');
    for (var index = 1; index < places.length; index++) {
      final previousDistance = Haversine.calculateDistanceKm(
        latitude1: latitude,
        longitude1: longitude,
        latitude2: places[index - 1].latitude,
        longitude2: places[index - 1].longitude,
      )!;
      final distance = Haversine.calculateDistanceKm(
        latitude1: latitude,
        longitude1: longitude,
        latitude2: places[index].latitude,
        longitude2: places[index].longitude,
      )!;
      expect(previousDistance, lessThanOrEqualTo(distance));
      expect(places[index].distance, isNotEmpty);
    }
  });

  test('creation selector loads and selects the local catalog', () async {
    final viewModel = ActivityCreationViewModel(
      locationService: _FakeLocationService(const UserLocation(4.601, -74.065)),
    );

    await viewModel.loadPlaces();

    expect(viewModel.placesError, isNull);
    expect(viewModel.visiblePlaces, hasLength(6));
    final selected = viewModel.visiblePlaces.last;
    viewModel.selectPlace(selected);
    expect(viewModel.selectedPlace, same(selected));

    viewModel.setPlaceQuery('tostao');
    expect(viewModel.visiblePlaces, hasLength(1));
    expect(viewModel.visiblePlaces.single.name, 'Tostao (cerca del bloque IP)');
  });

  test(
    'catalog remains available if current location is unavailable',
    () async {
      final viewModel = ActivityCreationViewModel(
        locationService: _FakeLocationService(null),
      );

      await viewModel.loadPlaces();

      expect(viewModel.visiblePlaces, hasLength(6));
      expect(
        viewModel.visiblePlaces.every((place) => place.distance.isEmpty),
        isTrue,
      );
    },
  );
}
