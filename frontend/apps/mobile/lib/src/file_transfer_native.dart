import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

Stream<List<int>> readFile(String path) => File(path).openRead();

Future<void> saveFile(List<int> bytes, String filename, String mime) async {
  final folder = await getTemporaryDirectory();
  final file = File('${folder.path}/$filename');
  await file.writeAsBytes(bytes, flush: true);
  final result = await OpenFilex.open(file.path);
  if (result.type != ResultType.done) {
    await FilePicker.saveFile(
        fileName: filename, bytes: await file.readAsBytes());
  }
}
