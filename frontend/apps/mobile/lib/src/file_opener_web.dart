// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

/// Web 浏览器端：直接触发浏览器打开或下载原始 Word (.docx) 文件
Future<void> openWordReportUrl(
    String url, String fileName, String token) async {
  final sep = url.contains('?') ? '&' : '?';
  final authUrl = '$url${sep}token=${Uri.encodeComponent(token)}';
  final anchor = html.AnchorElement(href: authUrl)
    ..setAttribute('download', fileName)
    ..target = '_blank';
  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
}
