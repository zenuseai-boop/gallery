import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'mochi_gallery_app.dart';
import 'services/gallery_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await GalleryStore.init();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );
  runApp(const MochiGalleryRoot());
}

class MochiGalleryRoot extends StatefulWidget {
  const MochiGalleryRoot({super.key});

  @override
  State<MochiGalleryRoot> createState() => _MochiGalleryRootState();
}

class _MochiGalleryRootState extends State<MochiGalleryRoot> {
  late ThemeMode _themeMode = GalleryStore.isDark ? ThemeMode.dark : ThemeMode.light;
  late bool _isGlass = GalleryStore.isGlass;

  void _toggleTheme() {
    final nextDark = _themeMode != ThemeMode.dark;
    setState(() => _themeMode = nextDark ? ThemeMode.dark : ThemeMode.light);
    GalleryStore.setDark(nextDark);
  }

  void _setGlass(bool glass) {
    if (_isGlass == glass) return;
    setState(() => _isGlass = glass);
    GalleryStore.setGlass(glass);
  }

  @override
  Widget build(BuildContext context) {
    return MochiStyleScope(
      isGlass: _isGlass,
      child: MaterialApp(
        title: 'Mochi Gallery',
        debugShowCheckedModeBanner: false,
        themeMode: _themeMode,
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.light,
          colorSchemeSeed: const Color(0xFF7B46FA),
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          colorSchemeSeed: const Color(0xFF7B46FA),
        ),
        home: MochiGalleryScreen(
          isDark: _themeMode == ThemeMode.dark,
          isGlass: _isGlass,
          onToggleTheme: _toggleTheme,
          onSetGlass: _setGlass,
        ),
      ),
    );
  }
}
