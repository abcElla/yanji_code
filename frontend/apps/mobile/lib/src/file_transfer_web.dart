// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:typed_data';

Stream<List<int>> readFile(String path) =>
    throw UnsupportedError('浏览器上传需要读取文件内容');

Future<void> saveFile(List<int> bytes, String filename, String mime) async {
  final url = html.Url.createObjectUrlFromBlob(
      html.Blob([Uint8List.fromList(bytes)], mime));
  final anchor = html.AnchorElement(href: url)..download = filename;
  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  // Allow the browser to start reading before releasing the object URL.
  Future<void>.delayed(
      const Duration(seconds: 30), () => html.Url.revokeObjectUrl(url));
}
