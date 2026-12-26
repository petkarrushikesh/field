import 'package:flutter_test/flutter_test.dart';
import 'package:field_agent/main.dart';

void main() {
  test('a failed offline send can be retried when online', () async {
    final endpoint = FakeVisitEndpoint(online: false);
    final visit = Visit(
      id: 'visit-1',
      shop: 'Green Leaf Market',
      outcome: 'Follow-up needed',
      note: 'Call Tuesday',
      createdAt: DateTime.utc(2026, 12, 18),
    );

    await expectLater(
      endpoint.send(visit),
      throwsA(isA<FakeNetworkException>()),
    );
    endpoint.online = true;
    await endpoint.send(visit);

    expect(endpoint.receivedIds, contains('visit-1'));
  });
}
