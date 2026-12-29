import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/session.dart';

const _system = MethodChannel('cacophony/system');

/// The embedded browser that runs a module's host page.
///
/// It may only show this launch's loopback address, and it must stay mounted
/// for as long as the activity exists: the module's state lives inside it.
class HostView extends StatefulWidget {
  const HostView(this.session, this.url, {super.key});
  final SessionController session;
  final Uri url;

  @override
  State<HostView> createState() => _HostViewState();
}

class _HostViewState extends State<HostView> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    final s = widget.session;
    final activity = s.activity;
    final prefix = '${widget.url.origin}/h/${widget.url.pathSegments[1]}/';
    // A late callback from a page we already left must not affect the next one.
    void failed(String reason) {
      if (mounted && identical(s.activity, activity)) s.reportHostViewFailure(reason);
    }

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (r) =>
              r.url.startsWith(prefix) ? NavigationDecision.navigate : NavigationDecision.prevent,
          // See MainActivity.kt: lets go of a connection that could close the app.
          onPageFinished: (_) {
            if (Platform.isAndroid) unawaited(_system.invokeMethod<void>('pageLoaded'));
          },
          onWebResourceError: (e) {
            if (e.errorType == WebResourceErrorType.webContentProcessTerminated) {
              failed('The activity crashed.');
            } else if (e.isForMainFrame ?? false) {
              failed('The activity could not be loaded.');
            }
          },
          onHttpError: (e) {
            if (e.request?.uri == widget.url) failed('The activity could not be loaded.');
          },
        ),
      )
      ..setOnConsoleMessage((m) {
        if (m.level == JavaScriptLogLevel.error) {
          s.log.warn('host_module.console', {'message': m.message});
        }
      })
      ..loadRequest(widget.url);
  }

  @override
  void dispose() {
    // Stops scripts and sockets now rather than whenever the view is collected.
    _controller.loadRequest(Uri.parse('about:blank'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);
}
