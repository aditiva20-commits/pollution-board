// Screen catalogue: renders every screen of this edition against a fake server and saves PNG screenshots.
//   flutter test --update-goldens catalogue/catalogue_test.dart                       (video app)
//   flutter test --update-goldens --dart-define=EDITION=photo catalogue/catalogue_test.dart  (photo app)
// Pictures land in catalogue/goldens/<edition>/. Fonts are copied into catalogue/fonts by the CI job.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pollution_board/api.dart';
import 'package:pollution_board/demo.dart';
import 'package:pollution_board/edition.dart';
import 'package:pollution_board/screens/approvals_screen.dart';
import 'package:pollution_board/screens/home_screen.dart';
import 'package:pollution_board/screens/lab_photo_screen.dart';
import 'package:pollution_board/screens/lab_screen.dart';
import 'package:pollution_board/screens/login_screen.dart';
import 'package:pollution_board/screens/new_txn_screen.dart';
import 'package:pollution_board/screens/photo_capture_screen.dart';
import 'package:pollution_board/screens/point_screen.dart';
import 'package:pollution_board/screens/recorder_screen.dart';
import 'package:pollution_board/screens/sample_detail.dart';
import 'package:pollution_board/screens/settings_screen.dart';
import 'package:pollution_board/screens/sub_screen.dart';
import 'package:pollution_board/screens/txn_screen.dart';
import 'package:pollution_board/screens/video_screen.dart';
import 'package:pollution_board/services/printer_service.dart';
import 'package:pollution_board/session.dart';
import 'package:pollution_board/theme.dart';
import 'package:pollution_board/widgets/reprint_dialog.dart';

import 'fixtures.dart' as fx;

/// Which state /subs/s1 and /samples/... return for the current shot.
String subState = 'open';
Map<String, dynamic> currentUser = fx.officer;

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json; charset=utf-8'});

final fakeServer = MockClient((req) async {
  final p = req.url.path.replaceFirst(RegExp(r'^/api'), '');
  final m = req.method;
  if (p == '/regions') return _json(fx.regions);
  if (p == '/auth/otp/channels') return _json({'sms': true, 'email': true, 'testMode': false, 'fixedCode': false, 'ttlMin': 5});
  if (p == '/auth/otp/request') return _json({'requestId': 'q1', 'channel': 'sms', 'sentTo': '+91 98•••••001', 'codeLength': 6, 'expiresInSec': 300});
  if (p == '/transactions' && m == 'GET') return _json(fx.txns);
  if (p == '/transactions/filters') return _json(fx.filters);
  if (p.startsWith('/transactions/')) return _json(fx.txn);
  if (p == '/test-types') return _json(fx.testTypes);
  if (p == '/purposes') return _json(fx.purposes);
  if (p == '/places/nearby') return _json(fx.places);
  if (p == '/places/reverse') return _json(fx.reverse);
  if (p == '/reprints') return _json(req.url.queryParameters['status'] == 'pending' ? fx.reprints.where((r) => r['status'] == 'pending').toList() : fx.reprints);
  if (p == '/samples' && m == 'GET') return _json(fx.labSamples);
  if (p.endsWith('/verify')) return _json(fx.integrity());
  if (p.startsWith('/samples/')) return _json(fx.sample(subState, user: currentUser));
  if (p.startsWith('/subs/') && p.endsWith('/events')) return _json({'ok': true});
  if (p.startsWith('/subs/')) return _json(fx.sample(subState, user: currentUser));
  return _json({'error': 'not in catalogue: $m $p'}, 404);
});

Future<void> loadFonts() async {
  final dir = Directory('catalogue/fonts');
  if (!dir.existsSync()) return;
  final roboto = FontLoader('Roboto');
  for (final f in dir.listSync().whereType<File>().where((f) => f.path.contains('Roboto'))) {
    roboto.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
  }
  await roboto.load();
  final mono = File('catalogue/fonts/DejaVuSansMono.ttf');
  if (mono.existsSync()) {
    await (FontLoader('monospace')..addFont(Future.value(ByteData.sublistView(mono.readAsBytesSync())))).load();
  }
  final icons = File('catalogue/fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
  }
}

const w = 411.0; // logical width of a typical Android phone (1080 px at 2.625)

Future<void> shot(
  WidgetTester tester,
  String name,
  Widget screen, {
  Map<String, dynamic>? user,
  String state = 'open',
  double height = 891,
  double width = w,
  double dpr = 2.625,
  Future<void> Function(WidgetTester t)? act,
}) async {
  currentUser = user ?? fx.officer;
  Session.I.user = currentUser;
  subState = state;
  debugDisableShadows = false; // real shadows in the pictures (restored below – the test framework checks it)
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = Size(width * dpr, height * dpr);
  await tester.pumpWidget(MaterialApp(
    key: UniqueKey(),
    debugShowCheckedModeBanner: false,
    theme: Gov.theme(Brightness.light),
    home: screen,
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  await tester.runAsync(() async {
    final ctx = tester.element(find.byType(Scaffold).first);
    await precacheImage(const AssetImage('assets/images/logo.png'), ctx);
  });
  await tester.pump(const Duration(milliseconds: 100));
  if (act != null) {
    await act(tester);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/${Edition.id}/$name.png'));
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
  debugDisableShadows = true;
}

void main() {
  setUpAll(() async {
    Demo.on = true;
    Api.I.client = fakeServer;
    Api.I.token = 'catalogue';
    PrinterService.I.usePreview();
    await loadFonts();
  });
  tearDown(() {
    // nothing
  });

  final photo = Edition.isPhoto;

  testWidgets('01 sign in – mobile', (t) => shot(t, '01_sign_in', const LoginScreen(), act: (t) async {
        await t.enterText(find.byType(TextField).first, '9876500001');
      }));
  testWidgets('02 sign in – code', (t) => shot(t, '02_sign_in_code', const LoginScreen(), act: (t) async {
        await t.enterText(find.byType(TextField).first, '9876500001');
        await t.tap(find.text('Send code'));
        await t.pump(const Duration(milliseconds: 300));
        await t.enterText(find.byType(TextField).first, '48');
      }));
  testWidgets('03 home – field officer', (t) => shot(t, '03_home_officer', const HomeScreen(), height: 1250));
  Future<void> pickKanha(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('establishment-picker')));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300)); // let the sheet finish sliding in
    }
    await t.tap(find.text('Kanha Dyes & Chemicals Pvt. Ltd.').last);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('03b home – filters', (t) => shot(t, '03b_home_filters', const HomeScreen(), act: (t) async {
        await t.tap(find.text('Filter'));
      }));
  testWidgets('03c home – tablet', (t) => shot(t, '03c_home_tablet', const HomeScreen(), width: 800, height: 1280, dpr: 2));
  testWidgets('03d home – tablet landscape', (t) => shot(t, '03d_home_tablet_landscape', const HomeScreen(), width: 1280, height: 800, dpr: 2));
  testWidgets('04 new collection', (t) => shot(t, '04_new_collection', const NewTxnScreen(), act: pickKanha));
  testWidgets('04b new collection – site details', (t) => shot(t, '04b_new_collection_details', const NewTxnScreen(), act: (t) async {
        await pickKanha(t);
        await t.tap(find.text('Next'));
        await t.pump(const Duration(milliseconds: 400));
        final f = find.byType(TextFormField);
        await t.enterText(f.at(0), 'Mohan Lal (Plant manager)');
        await t.enterText(f.at(1), '9876511111');
      }));
  testWidgets('04c new collection – confirm', (t) => shot(t, '04c_new_collection_confirm', const NewTxnScreen(), act: (t) async {
        await pickKanha(t);
        await t.tap(find.text('Next'));
        await t.pump(const Duration(milliseconds: 400));
        final f = find.byType(TextFormField);
        await t.enterText(f.at(0), 'Mohan Lal (Plant manager)');
        await t.enterText(f.at(2), 'Amausi Industrial Area');
        await t.enterText(f.at(3), 'Lucknow');
        await t.tap(find.text('Next'));
        await t.pump(const Duration(milliseconds: 400));
      }));
  testWidgets('07b add collection point', (t) => shot(t, '07b_add_point', PointScreen(sub: fx.sample('details')..['points'] = []), act: (t) async {
        await t.enterText(find.byType(TextField).first, 'ETP outlet chamber');
      }));
  testWidgets('07d collection – tablet', (t) => shot(t, '07d_collection_tablet', const TxnScreen(txnId: 't1'), width: 800, height: 1280, dpr: 2));
  testWidgets('05 nearby establishments list', (t) => shot(t, '05_nearby_establishments', const NewTxnScreen(), act: (t) async {
        await t.tap(find.byKey(const ValueKey('establishment-picker')));
      }));
  testWidgets('06 other establishment typed in', (t) => shot(t, '06_other_establishment', const NewTxnScreen(), height: 1100, act: (t) async {
        await t.tap(find.byKey(const ValueKey('establishment-picker')));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 300));
        }
        await t.tap(find.text('Other – not in this list').last);
        await t.pump(const Duration(milliseconds: 500));
        await t.enterText(find.byType(TextFormField).first, 'Shiv Shakti Electroplating Works (unregistered unit)');
      }));
  testWidgets('07 collection (transaction)', (t) => shot(t, '07_collection', const TxnScreen(txnId: 't1'), height: 1500, state: 'photos', act: (t) async {
        await t.tap(find.text('Industrial effluent').first);
      }));
  testWidgets('04d new collection – tests', (t) => shot(t, '04d_new_collection_tests', const NewTxnScreen(), act: (t) async {
        await pickKanha(t);
        await t.tap(find.text('Next'));
        await t.pump(const Duration(milliseconds: 400));
        final f = find.byType(TextFormField);
        await t.enterText(f.at(2), 'Amausi Industrial Area');
        await t.enterText(f.at(3), 'Lucknow');
        await t.tap(find.text('Next'));
        await t.pump(const Duration(milliseconds: 400));
        await t.tap(find.text('Next'));
        await t.pump(const Duration(milliseconds: 400));
        await t.tap(find.text('Industrial effluent'));
        await t.tap(find.text('Groundwater'));
      }));
  testWidgets('08 start a test', (t) => shot(t, '08_start_test', const SubScreen(subId: 's1'), state: 'open'));
  testWidgets('09 step 1 details', (t) => shot(t, '09_step1_details', const SubScreen(subId: 's1'), state: 'details', height: 1400));
  testWidgets('10 step 2 location', (t) => shot(t, '10_step2_location', const SubScreen(subId: 's1'), state: 'location'));
  testWidgets('11 step 3 photos', (t) => shot(t, '11_step3_photos', const SubScreen(subId: 's1'), state: 'photos_partial', height: photo ? 1200 : 1100));
  testWidgets('12 step 4', (t) => shot(t, photo ? '12_step4_print_and_seal' : '12_step4_video_and_seal', const SubScreen(subId: 's1'),
      state: photo ? 'sealing' : 'photos', height: photo ? 2350 : 1100));
  if (photo) {
    testWidgets('13 guided photo camera', (t) => shot(t, '13_guided_photo_camera',
        PhotoCaptureScreen(sub: fx.sample('sealing'), stage: 'label_v', title: 'Label V applied across the seal',
            hint: 'Label V stuck vertically across the seal; barcode readable.', step: 6, of: 7)));
  } else {
    testWidgets('13 sealing video', (t) => shot(t, '13_sealing_video', RecorderScreen(sub: fx.sample('photos'))));
  }
  testWidgets('14 sealed sample', (t) => shot(t, '14_sealed_sample', const SubScreen(subId: 's1'), state: 'sealed', height: 2300));
  testWidgets('15 reprint request', (t) => shot(t, '15_reprint_request', const SubScreen(subId: 's1'), state: 'sealed', act: (t) async {
        requestReprintDialog(t.element(find.byType(Scaffold).first), 's1'); // opens the dialog (not awaited)
        await t.pump(const Duration(milliseconds: 600));
        await t.enterText(find.byType(TextField).last, 'Label V torn while tying the seal in rain');
      }));
  testWidgets('16 home – supervisor', (t) => shot(t, '16_home_supervisor', const HomeScreen(), user: fx.supervisor));
  testWidgets('17 reprint approvals', (t) => shot(t, '17_reprint_approvals', const ApprovalsScreen(), user: fx.supervisor));
  testWidgets('18 home – lab', (t) => shot(t, '18_home_lab', const HomeScreen(), user: fx.lab));
  testWidgets('19 lab – receive & verify', (t) => shot(t, '19_lab_receive_list', const LabScreen(), user: fx.lab));
  testWidgets('20 lab – scan barcode', (t) => shot(t, '20_lab_scan', const ScannerScreen(), user: fx.lab));
  testWidgets('21 lab – sample & integrity', (t) => shot(t, '21_lab_sample_integrity', const SampleScreen(code: 'LKO2612-0042-EF1'), user: fx.lab, state: 'sealed',
          height: 1500, act: (t) async {
        await t.tap(find.text('Run integrity check'));
      }));
  if (photo) {
    testWidgets('22 lab – photo receipt', (t) => shot(t, '22_lab_photo_receipt', LabPhotoReceiveScreen(sub: fx.sample('received', user: fx.lab)..['labReceipt'] = null),
            user: fx.lab, height: 1350, act: (t) async {
          await t.enterText(find.byType(TextField).first, 'TS-448812');
          await t.tap(find.text('Seal intact'));
        }));
  } else {
    testWidgets('22 lab – receiving video', (t) => shot(t, '22_lab_receiving_video', RecorderScreen(sub: fx.sample('sealed', user: fx.lab), lab: true), user: fx.lab));
    testWidgets('23 synced videos', (t) => shot(t, '23_synced_videos', VideoScreen(sub: fx.sample('received')), user: fx.lab, height: 1200));
  }
  testWidgets('24 received sample record', (t) => shot(t, '24_received_record', const SampleScreen(code: 'LKO2612-0042-EF1'), user: fx.supervisor, state: 'received', height: 2300));
  testWidgets('25 settings & printer', (t) => shot(t, '25_settings_printer', const SettingsScreen(), height: 1000));
}
