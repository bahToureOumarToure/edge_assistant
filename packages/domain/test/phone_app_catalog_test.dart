import 'package:domain/domain.dart';
import 'package:test/test.dart';

void main() {
  group('PhoneAppCatalog', () {
    const catalog = PhoneAppCatalog();

    test('resolves exact, accented and space-insensitive aliases', () {
      expect(catalog.resolve('WhatsApp'), equals('com.whatsapp'));
      expect(catalog.resolve('Paramètres'), equals('com.android.settings'));
      expect(catalog.resolve('play store'), equals('com.android.vending'));
      expect(catalog.resolve('PlayStore'), equals('com.android.vending'));
    });

    test('absorbs speech-to-text slips with a bounded distance', () {
      expect(catalog.resolve('watsapp'), equals('com.whatsapp'));
      expect(catalog.resolve('calculatrise'),
          equals('com.google.android.calculator'));
    });

    test('maps camera aliases to the camera intent action', () {
      expect(
        catalog.resolve('appareil photo'),
        equals(PhoneAppCatalog.cameraIntentAction),
      );
    });

    test('rejects names that are not allowlisted', () {
      expect(catalog.resolve(''), isNull);
      expect(catalog.resolve('instagram'), isNull);
      expect(catalog.resolve('banque'), isNull);
    });

    test('honours a custom allowlist', () {
      const custom = PhoneAppCatalog(aliases: {'notes': 'org.example.notes'});
      expect(custom.resolve('Notes'), equals('org.example.notes'));
      expect(custom.resolve('whatsapp'), isNull);
    });
  });
}
