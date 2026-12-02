import 'dart:async';
import 'package:flutter/material.dart';

OverlayEntry? _activeNoticeEntry;

bool _isSuccessNotice(String message) {
  return message.contains('已保存') ||
      message.contains('已提交') ||
      message.contains('已完成') ||
      message.contains('已删除') ||
      message.contains('成功') ||
      message.contains('已标记') ||
      message.contains('已取消') ||
      message.contains('已采纳') ||
      message.contains('已同意') ||
      message.contains('已更新') ||
      message.contains('已发送') ||
      message.contains('已解除') ||
      message.contains('已回复') ||
      message.contains('已创建');
}

void showNotice(BuildContext context, String message) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true) ?? Overlay.maybeOf(context);
  if (overlay == null) return;
  if (_activeNoticeEntry != null && _activeNoticeEntry!.mounted) {
    _activeNoticeEntry!.remove();
  }
  final success = _isSuccessNotice(message);
  final accent = success ? const Color(0xFF178A5B) : const Color(0xFFB45309);
  final bg = success ? const Color(0xFFF2FBF7) : const Color(0xFFFFFBF2);
  final border = success ? const Color(0xFFBCE6D3) : const Color(0xFFF2D69B);
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (c) => _NoticeLifetime(
      onClose: () {
        if (entry.mounted) entry.remove();
        if (_activeNoticeEntry == entry) _activeNoticeEntry = null;
      },
      child: Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Material(
                elevation: 14,
                shadowColor: Colors.black.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(14),
                color: bg,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 220, maxWidth: 460),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: border, width: 1.2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        success
                            ? Icons.check_circle_rounded
                            : Icons.info_outline_rounded,
                        color: accent,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          message,
                          style: const TextStyle(
                            fontSize: 14,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1E2430),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          if (entry.mounted) entry.remove();
                          if (_activeNoticeEntry == entry) _activeNoticeEntry = null;
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.close, size: 17, color: Color(0xFF6B7280)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  _activeNoticeEntry = entry;
  overlay.insert(entry);
}

class _NoticeLifetime extends StatefulWidget {
  const _NoticeLifetime({required this.child, required this.onClose});
  final Widget child;
  final VoidCallback onClose;
  @override
  State<_NoticeLifetime> createState() => _NoticeLifetimeState();
}

class _NoticeLifetimeState extends State<_NoticeLifetime> {
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer(const Duration(milliseconds: 2800), widget.onClose);
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
