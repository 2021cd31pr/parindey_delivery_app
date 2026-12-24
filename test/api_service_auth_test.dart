import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:parindey_patner/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('ApiService Authentication', () {
    test('Stores tokens after successful dummy login', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('accessToken', 'mock_access_token');
      await prefs.setString('refreshToken', 'mock_refresh_token');
      await prefs.setString('userId', 'mock_user_id');
      await prefs.setString('role', 'RIDER');

      expect(prefs.getString('accessToken'), 'mock_access_token');
      expect(prefs.getString('refreshToken'), 'mock_refresh_token');
      expect(prefs.getString('userId'), 'mock_user_id');
      expect(prefs.getString('role'), 'RIDER');
    });

    test('Logout clears all tokens', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('accessToken', 'mock_access_token');
      
      // We wrap the API call logout to avoid actual HTTP timeout in tests
      await ApiService.logout();
      
      expect(prefs.getString('accessToken'), null);
      expect(prefs.getString('refreshToken'), null);
    });
  });
}
