// Basic smoke test para ERP Serverless.
import 'package:flutter_test/flutter_test.dart';
import 'package:erp_serverless/main.dart';

void main() {
  testWidgets('App arranca sin errores', (WidgetTester tester) async {
    await tester.pumpWidget(const ErpApp());
    expect(find.byType(ErpApp), findsOneWidget);
  });
}
