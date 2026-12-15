import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/screens/components/propose_institution_dialog.dart';
import 'package:hcp_profiling/services/api_service.dart';

class _LocationTestApiService extends ApiService {
  @override
  Future<List<PsgcLocation>> fetchPsgcLocations() async => [];

  @override
  Future<List<String>> fetchPsgcBarangaysForCity(
    String cityNameOrCode, {
    String? provinceFilter,
  }) async {
    final local = LocationResolver.getBarangaysForCity(
      cityNameOrCode,
      provinceFilter: provinceFilter,
    );
    if (local.isNotEmpty) return local;
    if (cityNameOrCode.toLowerCase().contains('dumaguete')) {
      return const ['Bagacay', 'Poblacion No. 1'];
    }
    return const [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocationResolver.initializePsgc();
  });

  group('PSGC Location Details 1:1 ERPNext Tree Alignment', () {
    test('Region IV-A (CALABARZON) resolves ID 0400000000 and lists all 5 provinces & their cities', () {
      expect(LocationResolver.resolveRegionId('Region IV-A (CALABARZON)'), '0400000000');
      expect(LocationResolver.resolveRegionId('Region IV - Calabarzon'), '0400000000');
      expect(LocationResolver.resolveRegionId('CALABARZON'), '0400000000');

      final provinces = LocationResolver.getProvincesForRegion('Region IV-A (CALABARZON)');
      expect(provinces, containsAll(['Batangas', 'Cavite', 'Laguna', 'Quezon', 'Rizal']));
      expect(provinces.length, 5);

      final caviteCities = LocationResolver.getCitiesForProvince('Cavite');
      expect(caviteCities, containsAll(['Bacoor City', 'Carmona', 'Dasmariñas City', 'Cavite City']));
      expect(caviteCities.length, 23);

      final lagunaCities = LocationResolver.getCitiesForProvince('Laguna');
      expect(lagunaCities, containsAll(['Calamba City', 'Biñan City', 'Cabuyao City']));
      expect(lagunaCities.length, 30);

      final batangasCities = LocationResolver.getCitiesForProvince('Batangas');
      expect(batangasCities, containsAll(['Batangas City', 'Calaca City']));
      expect(batangasCities.length, 34);

      final rizalCities = LocationResolver.getCitiesForProvince('Rizal');
      expect(rizalCities, containsAll(['Antipolo City', 'Cainta', 'Angono']));
      expect(rizalCities.length, 15);
    });

    test('NCR contains strictly the 17 official ERPNext Metro Manila-* provinces and NO standalone Metro Manila', () {
      final ncrProvinces = LocationResolver.getProvincesForRegion('NCR');
      expect(ncrProvinces.contains('Metro Manila'), isFalse);
      expect(ncrProvinces.length, 17);
      expect(
        ncrProvinces,
        containsAll([
          'Metro Manila-Caloocan',
          'Metro Manila-Las Piñas',
          'Metro Manila-Makati',
          'Metro Manila-Manila',
          'Metro Manila-Quezon City',
          'Metro Manila-Taguig',
          'Metro Manila-Pateros',
        ]),
      );

      // Unfiltered provinces list also omits standalone "Metro Manila"
      final allProvinces = LocationResolver.getProvincesForRegion(null);
      expect(allProvinces.contains('Metro Manila'), isFalse);
    });

    test('Negros Island Region (NIR) resolves ID 1800000000 and lists all 3 provinces and all their cities', () {
      expect(LocationResolver.resolveRegionId('Negros Island Region (NIR)'), '1800000000');
      expect(LocationResolver.resolveRegionId('NIR'), '1800000000');

      final nirProvinces = LocationResolver.getProvincesForRegion('Negros Island Region (NIR)');
      expect(nirProvinces, containsAll(['Negros Occidental', 'Negros Oriental', 'Siquijor']));
      expect(nirProvinces.length, 3);

      expect(LocationResolver.resolveProvinceId('Negros Occidental'), '1804500000');
      expect(LocationResolver.resolveProvinceId('Negros Oriental'), '1804600000');
      expect(LocationResolver.resolveProvinceId('Siquijor'), '1806100000');

      final negOccCities = LocationResolver.getCitiesForProvince('Negros Occidental');
      expect(negOccCities.length, 31);
      expect(negOccCities, containsAll(['Bago City', 'Cadiz City', 'Kabankalan City', 'Silay City', 'Talisay City', 'Victorias City']));

      final negOrCities = LocationResolver.getCitiesForProvince('Negros Oriental');
      expect(negOrCities.length, 25);
      expect(negOrCities, containsAll(['Dumaguete City', 'Bais City', 'Bayawan City', 'Canlaon City', 'Tanjay City']));

      // Province Siquijor (1806100000) must NOT collide with City Siquijor (1806106000)
      final siquijorCities = LocationResolver.getCitiesForProvince('Siquijor');
      expect(siquijorCities.length, 7);
      expect(siquijorCities, containsAll(['Enrique Villanueva', 'Larena', 'Lazi', 'Maria', 'San Juan', 'Siquijor', 'Bacolod City']));
    });

    test('NO REGION cascades cleanly to NO PROVINCE, NO CITY, and NO BARANGAY with exact ERPNext PSGC IDs', () {
      expect(LocationResolver.getRegions(), contains('NO REGION'));
      expect(LocationResolver.resolveRegionId('NO REGION'), '2000000000');
      expect(LocationResolver.resolveRegionId('No Region'), '2000000000');

      final noRegionProvs = LocationResolver.getProvincesForRegion('NO REGION');
      expect(noRegionProvs, ['NO PROVINCE']);
      expect(LocationResolver.resolveProvinceId('NO PROVINCE'), '2000700000');

      final noProvCities = LocationResolver.getCitiesForProvince('NO PROVINCE');
      expect(noProvCities, ['NO CITY']);
      expect(LocationResolver.resolveCityId('NO CITY'), '2090101000');

      final noCityBarangays = LocationResolver.getBarangaysForCity('NO CITY');
      expect(noCityBarangays, ['NO BARANGAY']);
      expect(LocationResolver.resolveBarangayId('NO BARANGAY', cityFilter: 'NO CITY'), '2090101002');
      expect(LocationResolver.resolveBarangayName('2090101002'), 'NO BARANGAY');

      // Upward resolution
      expect(LocationResolver.resolveProvinceFromCity('NO CITY'), 'NO PROVINCE');
      expect(LocationResolver.resolveRegionFromProvince('NO PROVINCE'), 'NO REGION');
    });

    testWidgets('ProposeInstitutionDialog Step 3 supports CALABARZON, NCR (no Metro Manila), NIR, and NO REGION', (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _LocationTestApiService();

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: Scaffold(
              body: ProposeInstitutionDialog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unlock Step 3: enter a unique facility name and check mandatory certification box
      await tester.enterText(find.byType(TextFormField).first, 'Unique Specialty Dental Clinic');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();

      final certifyCheckbox = find.byType(Checkbox);
      await tester.ensureVisible(certifyCheckbox);
      await tester.tap(certifyCheckbox);
      await tester.pumpAndSettle();

      // 1. Select Region IV-A (CALABARZON) -> verify Batangas/Cavite/Laguna/Quezon/Rizal appear
      await tester.ensureVisible(find.byKey(const Key('propose_inst_region_picker')));
      await tester.tap(find.byKey(const Key('propose_inst_region_picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Region IV-A (CALABARZON)'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('propose_inst_province_picker')));
      await tester.pumpAndSettle();
      expect(find.text('Cavite'), findsOneWidget);
      expect(find.text('Laguna'), findsOneWidget);
      expect(find.text('Batangas'), findsOneWidget);
      await tester.tap(find.text('Cavite'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('propose_inst_city_picker')));
      await tester.pumpAndSettle();
      expect(find.text('Bacoor City'), findsOneWidget);
      expect(find.text('Carmona'), findsOneWidget);
      await tester.tap(find.text('Carmona'));
      await tester.pumpAndSettle();

      // 2. Select NCR -> verify NO standalone 'Metro Manila' option appears in Province picker
      await tester.tap(find.byKey(const Key('propose_inst_region_picker')));
      await tester.pumpAndSettle();
      final ncrSearch = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.enterText(ncrSearch, 'NCR');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'NCR'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('propose_inst_province_picker')));
      await tester.pumpAndSettle();
      expect(find.text('Metro Manila'), findsNothing);
      expect(find.text('Metro Manila-Makati'), findsOneWidget);
      await tester.tap(find.text('Metro Manila-Makati'));
      await tester.pumpAndSettle();

      // 3. Select Negros Island Region (NIR) -> verify Negros Oriental & Dumaguete City appear
      await tester.tap(find.byKey(const Key('propose_inst_region_picker')));
      await tester.pumpAndSettle();
      final regSearch = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.enterText(regSearch, 'Negros');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Negros Island Region (NIR)'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('propose_inst_province_picker')));
      await tester.pumpAndSettle();
      expect(find.text('Negros Occidental'), findsOneWidget);
      expect(find.text('Negros Oriental'), findsOneWidget);
      expect(find.text('Siquijor'), findsOneWidget);
      await tester.tap(find.text('Negros Oriental'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('propose_inst_city_picker')));
      await tester.pumpAndSettle();
      final citySearch = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.enterText(citySearch, 'Dumaguete');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Dumaguete City'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Dumaguete City'));
      await tester.pumpAndSettle();

      // 4. Select NO REGION -> verifies NO PROVINCE, NO CITY, and NO BARANGAY populate & display cleanly
      await tester.tap(find.byKey(const Key('propose_inst_region_picker')));
      await tester.pumpAndSettle();
      final noRegSearch = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.enterText(noRegSearch, 'NO REGION');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'NO REGION'));
      await tester.pumpAndSettle();

      expect(find.text('NO PROVINCE'), findsOneWidget);
      expect(find.text('NO CITY'), findsOneWidget);
      expect(find.text('NO BARANGAY'), findsOneWidget);

      // Opening Barangay picker for NO CITY also lists NO BARANGAY cleanly
      await tester.tap(find.byKey(const Key('propose_inst_barangay_picker')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'NO BARANGAY'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'NO BARANGAY'));
      await tester.pumpAndSettle();

      api.dispose();
    });
  });
}
