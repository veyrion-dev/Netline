import 'package:flutter_test/flutter_test.dart';
import 'package:netline/i18n.dart';

void main() {
  test('i18n has Arabic and English for core keys', () {
    for (final key in ['appName', 'searchHint', 'settings', 'shield']) {
      expect(L.t(key, 'ar'), isNotEmpty);
      expect(L.t(key, 'en'), isNotEmpty);
    }
  });
}
