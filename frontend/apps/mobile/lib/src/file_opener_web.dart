// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'package:dio/dio.dart';

/// Web 浏览器端：通过 Authorization Header 安全拉取字节并通过 Blob 下载原始 Word (.docx) 文件
Future<void> openWordReportUrl(
    String url, String fileName, String token) async {
  final response = await Dio().get<List<int>>(
    url,
    options: Options(
      responseType: ResponseType.bytes,
      headers: {'Authorization': 'Bearer $token'},
    ),
  );
  final bytes = response.data ?? const <int>[];
  final blob = html.Blob(
    [bytes],
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  );
  final blobUrl = html.Url.createObjectUrlFromBlob(blob);
  final anchor = html.AnchorElement(href: blobUrl)
    ..setAttribute('download', fileName);
  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  html.Url.revokeObjectUrl(blobUrl);
}
