import 'dart:ui';

import 'package:auraf/auraf_telemetry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:auraf_midterm_demo/main.dart';

class _FakeCollector extends DeviceStateCollector {
  @override
  Future<TelemetrySample> sample() async => const TelemetrySample(
        timestamp: 1796600000000,
        batteryLevelPercent: 84,
        batteryCurrentMa: 310,
        currentAvailable: true,
        batteryVoltageMv: 4100,
        chargeCounterUah: 3500000,
        isCharging: false,
        temperatureCelsius: 33.2,
        temperatureAvailable: true,
        thermalStatus: 0,
        availableRamMb: 4120,
        totalRamMb: 8192,
        lowMemory: false,
        rssMb: 128,
        peakRssMb: 156,
        networkCondition: NetworkCondition.stable,
      );
}

void main() {
  testWidgets('AurafMidtermDemoApp renders all 4 tabs and switches strategies',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(AurafMidtermDemoApp(collector: _FakeCollector()));
    await tester.pumpAndSettle();

    expect(find.text('Interactive token_guard Playground'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('100% Budget OK'), 150);
    expect(find.text('100% Budget OK'), findsOneWidget);
    expect(find.text('PRESERVED'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Sliding Window (Naive)'), -150);
    await tester.tap(find.text('Sliding Window (Naive)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('LOST'), 150);
    expect(find.text('LOST'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Extractive Summary'), -150);
    await tester.tap(find.text('Extractive Summary'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('100% Budget OK'), 150);
    expect(find.text('100% Budget OK'), findsOneWidget);

    await tester.tap(find.text('Versus & M4'));
    await tester.pumpAndSettle();
    expect(find.text('M4 Live Cloud A/B Gates'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('token_guard vs. Competitors'),
      200,
    );
    expect(find.text('token_guard vs. Competitors'), findsOneWidget);

    await tester.tap(find.text('M3 Winners'));
    await tester.pumpAndSettle();
    expect(find.text('M3 Locked Winners (28-Prompt Suite)'), findsOneWidget);
    expect(find.text('llama3_2_1b_q4_llamacpp'), findsOneWidget);

    await tester.tap(find.text('Sensors'));
    await tester.pumpAndSettle();
    expect(find.text('84%'), findsOneWidget);
    expect(find.text('33.2 C'), findsOneWidget);
  });
}
