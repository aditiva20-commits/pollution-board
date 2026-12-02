import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pollution_board/widgets/common.dart';

void main() {
  testWidgets('barcode and status widgets render', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          const BarcodeView('LKO2612-0001-SW1'),
          StatusChip.forSub(const {'status': 'sealed'}),
        ]),
      ),
    ));
    expect(find.text('LKO2612-0001-SW1'), findsOneWidget);
    expect(find.text('Sealed'), findsOneWidget);
  });
}
