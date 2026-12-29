import 'dart:io';
import 'dart:ui' as ui;

import 'package:alfiya/core/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phone size used for every screenshot (logical pixels).
const Size phoneSize = Size(390, 844);

/// Loads Roboto, Material icons and Ethiopic from the Flutter SDK and the
/// project so test screenshots look like the real app.
Future<void> loadScreenshotFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '';
  final fontsDir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (!fontsDir.existsSync()) {
    throw StateError('Flutter material fonts not found at ${fontsDir.path}');
  }
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
      );
    }
    await loader.load();
  }

  await load('Roboto', [
    '${fontsDir.path}/Roboto-Regular.ttf',
    '${fontsDir.path}/Roboto-Medium.ttf',
    '${fontsDir.path}/Roboto-Bold.ttf',
    '${fontsDir.path}/Roboto-Black.ttf',
  ]);
  await load('MaterialIcons', ['${fontsDir.path}/MaterialIcons-Regular.otf']);
  await load('NotoEthiopic', [
    'assets/fonts/NotoSansEthiopic-Regular.ttf',
    'assets/fonts/NotoSansEthiopic-Bold.ttf',
  ]);
}

/// Pumps one screen at phone size and writes a PNG under docs/screenshots.
Future<void> captureScreen(
  WidgetTester tester, {
  required String path,
  required Widget screen,
  Size size = phoneSize,
  Future<void> Function(WidgetTester tester)? afterPump,
}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: screen,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  if (afterPump != null) await afterPump(tester);

  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  late Uint8List bytes;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    bytes = data!.buffer.asUint8List();
  });
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
}
