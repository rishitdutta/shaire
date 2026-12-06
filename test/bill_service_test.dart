import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/services/bill_service.dart';

void main() {
  test('BillService cleanJsonString extracts valid JSON from markdown code blocks', () {
    const raw = '```json\n{"merchant_name": "Test Store", "total_amount": 10.0}\n```';
    expect(BillService.cleanJsonString(raw), '{"merchant_name": "Test Store", "total_amount": 10.0}');
  });
}
