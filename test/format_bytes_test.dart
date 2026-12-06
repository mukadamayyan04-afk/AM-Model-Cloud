import 'package:flutter_test/flutter_test.dart';
import 'package:am_model_cloud/main.dart';

void main() {
  group('formatBytes', () {
    test('formats bytes and kilobytes', () {
      expect(formatBytes(512), '512 B');
      expect(formatBytes(2048), '2.0 KB');
    });
    test('formats megabytes and gigabytes', () {
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
      expect(formatBytes(2 * 1024 * 1024 * 1024), '2.00 GB');
    });
  });
}
