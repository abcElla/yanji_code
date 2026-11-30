import 'dart:async';
import 'package:flutter/material.dart';

void showNotice(BuildContext context, String message) {
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  entry = OverlayEntry(
      builder: (c) => _NoticeLifetime(
          onClose: () {
            if (entry.mounted) entry.remove();
          },
          child: Positioned(
              top: 24,
              left: 24,
              right: 24,
              child: SafeArea(
                  child: Align(
                      alignment: Alignment.topCenter,
                      child: Material(
                          elevation: 6,
                          borderRadius: BorderRadius.circular(8),
                          color: const Color(0xFFFFF4DE),
                          child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 560),
                              child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 20, vertical: 14),
                                  child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.warning_amber_rounded,
                                            color: Color(0xFF9B6400)),
                                        const SizedBox(width: 10),
                                        Flexible(child: Text(message)),
                                        IconButton(
                                            tooltip: '关闭',
                                            onPressed: () {
                                              if (entry.mounted) entry.remove();
                                            },
                                            icon: const Icon(Icons.close,
                                                size: 18))
                                      ])))))))));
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
    timer = Timer(const Duration(seconds: 5), widget.onClose);
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
