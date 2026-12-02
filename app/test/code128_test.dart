import 'package:flutter_test/flutter_test.dart';
import 'package:pollution_board/services/code128.dart';

void main() {
  test('Code 128-B encodes start, data, checksum and stop', () {
    final w = Code128.widths('LKO2612-0001-SW1');
    // 15 chars + start + checksum = 17 symbols x 6 widths, stop has 7
    expect(w.length, 17 * 6 + 7);
    expect(Code128.modules('LKO2612-0001-SW1'), 17 * 11 + 13);
    expect(w.sublist(0, 6), [2, 1, 1, 2, 1, 4]); // Start B
    expect(w.sublist(w.length - 7), [2, 3, 3, 1, 1, 1, 2]); // Stop
  });

  test('rejects characters outside Code 128-B', () {
    expect(() => Code128.widths('é'), throwsArgumentError);
  });
}
