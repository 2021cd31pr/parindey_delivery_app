import 'package:flutter_test/flutter_test.dart';
import 'package:parindey_patner/models/models.dart';

void main() {
  test('city UUID stays a string for rider signup', () {
    const id = 'aec9b667-4f70-4e11-8551-231d6e1879d8';
    final city = CityModel.fromJson({'id': id, 'name': 'Indore'});
    expect(city.id, id);
    expect(city.toJson()['id'], id);
  });
}
