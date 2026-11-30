import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'file_transfer_native.dart'
    if (dart.library.html) 'file_transfer_web.dart' as platform;

Future<Digest> pickedFileDigest(PlatformFile file) async => sha256
    .bind(file.bytes != null
        ? Stream.value(file.bytes!)
        : platform.readFile(file.path!))
    .first;

Future<MultipartFile> pickedMultipart(PlatformFile file) async {
  final type = DioMediaType.parse(file.extension?.toLowerCase() == 'pdf'
      ? 'application/pdf'
      : 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
  if (file.bytes != null) {
    return MultipartFile.fromBytes(file.bytes!,
        filename: file.name, contentType: type);
  }
  return MultipartFile.fromStream(
      () => platform.readFile(file.path!), file.size,
      filename: file.name, contentType: type);
}

Future<void> saveDownloadedFile(
        List<int> bytes, String filename, String mime) =>
    platform.saveFile(bytes, filename, mime);
