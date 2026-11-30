import 'package:dio/dio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

/// 非 Web 端（Android/桌面）：下载 .docx 到临时目录并调用系统默认应用打开
Future<void> openWordReportUrl(
    String url, String fileName, String token) async {
  final dir = await getTemporaryDirectory();
  final safeName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final savePath = '${dir.path}/$safeName';
  await Dio().download(
    url,
    savePath,
    options: Options(headers: {'Authorization': 'Bearer $token'}),
  );
  await OpenFilex.open(savePath);
}
