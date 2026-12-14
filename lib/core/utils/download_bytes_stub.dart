import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

Future<void> downloadPngBytes({
  required Uint8List bytes,
  required String filename,
}) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'image/png', name: filename)],
      fileNameOverrides: [filename],
    ),
  );
}
