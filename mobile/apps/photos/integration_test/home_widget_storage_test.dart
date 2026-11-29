import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:photos/services/home_widget_service.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('widget data can be saved, cleared, and saved again on iOS', (
    tester,
  ) async {
    final widgets = HomeWidgetService.instance;
    const key = 'widget_storage_regression_test';
    await widgets.setAppGroup();

    try {
      await widgets.setData<int>(key, 7);
      expect(await widgets.getData<int>(key), 7);

      // Dart null must remove the value, not write NSNull to UserDefaults.
      await widgets.setData<int>(key, null);
      expect(await widgets.getData<int>(key), isNull);
      await widgets.setData<int>(key, null);

      await widgets.setData<int>(key, 3);
      expect(await widgets.getData<int>(key), 3);

      await widgets.setData<String>(key, 'widget thumbnail path');
      expect(await widgets.getData<String>(key), 'widget thumbnail path');

      await widgets.setData<Map<String, dynamic>>(key, {
        'title': 'Album',
        'generatedId': 42,
      });
      expect(await widgets.getData<dynamic>(key), {
        'title': 'Album',
        'generatedId': 42,
      });

      final bytes = Uint8List.fromList([0, 17, 255]);
      await widgets.setData<Uint8List>(key, bytes);
      expect(await widgets.getData<Uint8List>(key), bytes);
    } finally {
      await widgets.setData<int>(key, null);
    }
  }, skip: !Platform.isIOS);
}
