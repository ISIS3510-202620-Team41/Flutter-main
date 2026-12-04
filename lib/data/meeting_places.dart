import '../models/activity_draft.dart';
import '../utils/haversine.dart';

const List<PlaceOption> meetingPlaces = [
  PlaceOption(
    name: 'Bistro',
    distance: '',
    durationMinutes: 60,
    price: '',
    latitude: 4.601000,
    longitude: -74.065000,
    capacity: 10,
    description:
        'Punto de encuentro original de la aplicación, ubicado cerca del campus.',
  ),
  PlaceOption(
    name: 'Villa Paulina',
    distance: '',
    durationMinutes: 60,
    price: '',
    latitude: 4.601370,
    longitude: -74.063600,
    capacity: 10,
    description:
        'Espacio de la Universidad de los Andes adecuado para reunirse.',
  ),
  PlaceOption(
    name: 'Centro del Japón',
    distance: '',
    durationMinutes: 60,
    price: '',
    latitude: 4.60105457720723,
    longitude: -74.06651223362803,
    capacity: 10,
    description:
        'Espacio cultural de la Universidad de los Andes, útil como punto de referencia para encontrarse.',
  ),
  PlaceOption(
    name: 'Cinemateca de Bogotá',
    distance: '',
    durationMinutes: 60,
    price: '',
    latitude: 4.603207437233361,
    longitude: -74.06767613450646,
    capacity: 10,
    description:
        'Espacio cultural ubicado en el centro de Bogotá, cerca de la universidad.',
  ),
  PlaceOption(
    name: 'Estatua de Alberto Magno ("El Bobo")',
    distance: '',
    durationMinutes: 60,
    price: '',
    latitude: 4.601216469209401,
    longitude: -74.06553740986553,
    capacity: 10,
    description:
        'Punto de referencia dentro de la Universidad de los Andes, fácil de identificar para encontrarse.',
  ),
  PlaceOption(
    name: 'Tostao (cerca del bloque IP)',
    distance: '',
    durationMinutes: 60,
    price: '',
    latitude: 4.600324889919839,
    longitude: -74.0654061511275,
    capacity: 10,
    description:
        'Cafetería cercana al bloque IP, adecuada para reunirse o tomar algo.',
  ),
];

List<PlaceOption> meetingPlacesForLocation({
  required double? latitude,
  required double? longitude,
}) {
  final placesWithDistance = meetingPlaces.map((place) {
    final distanceKm = Haversine.calculateDistanceKm(
      latitude1: latitude,
      longitude1: longitude,
      latitude2: place.latitude,
      longitude2: place.longitude,
    );
    return (place: place, distanceKm: distanceKm);
  }).toList();

  if (latitude != null && longitude != null) {
    placesWithDistance.sort(
      (a, b) => (a.distanceKm ?? double.infinity).compareTo(
        b.distanceKm ?? double.infinity,
      ),
    );
  }

  return placesWithDistance
      .map((item) {
        final distanceKm = item.distanceKm;
        final distance = distanceKm == null
            ? ''
            : distanceKm < 1
            ? '${(distanceKm * 1000).round()} m'
            : '${distanceKm.toStringAsFixed(1)} km';

        return PlaceOption(
          name: item.place.name,
          distance: distance,
          durationMinutes: item.place.durationMinutes,
          price: item.place.price,
          latitude: item.place.latitude,
          longitude: item.place.longitude,
          capacity: item.place.capacity,
          description: item.place.description,
          imageUrl: item.place.imageUrl,
        );
      })
      .toList(growable: false);
}
