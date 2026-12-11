import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../services/youtube_service.dart';
import '../../theme/platine_theme.dart';

/// Connexion à YouTube dans l'appli (Android). Une fois connecté, les cookies
/// de la session sont transmis à yt-dlp pour passer « Sign in to confirm you're not a bot ».
class YoutubeLoginScreen extends StatefulWidget {
  const YoutubeLoginScreen({super.key});

  /// Renvoie true si la connexion a réussi.
  static Route<bool> route() => MaterialPageRoute(builder: (_) => const YoutubeLoginScreen());

  @override
  State<YoutubeLoginScreen> createState() => _YoutubeLoginScreenState();
}

class _YoutubeLoginScreenState extends State<YoutubeLoginScreen> {
  late final WebViewController _web;
  bool _saving = false;
  int _progress = 0;

  // Agent de Chrome mobile : la page de connexion Google refuse parfois les WebView signalées comme telles.
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_userAgent)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) => setState(() => _progress = p),
        onPageFinished: (url) {
          // Retour sur YouTube après la connexion : on essaie de récupérer la session.
          final host = Uri.tryParse(url)?.host ?? '';
          if (host.endsWith('youtube.com')) _finish(auto: true);
        },
      ))
      ..loadRequest(Uri.parse(
          'https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fm.youtube.com%2F'));
  }

  Future<void> _finish({bool auto = false}) async {
    if (_saving) return;
    _saving = true;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ok = await context.read<YoutubeService>().saveCookiesFromWebView();
      if (ok) {
        messenger.showSnackBar(const SnackBar(content: Text('Connecté à YouTube.')));
        nav.pop(true);
      } else if (!auto) {
        messenger.showSnackBar(const SnackBar(content: Text('Pas encore connecté : termine la connexion Google.')));
      }
    } catch (e) {
      if (!auto) messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF221A16),
        title: Text('Connexion YouTube', style: theme.display(22)),
        actions: [
          TextButton(onPressed: _finish, child: const Text('Terminé')),
        ],
        bottom: _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(value: _progress / 100, minHeight: 2),
              )
            : null,
      ),
      body: WebViewWidget(controller: _web),
    );
  }
}
