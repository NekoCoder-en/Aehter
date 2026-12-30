import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:screen_recorder/screens/home_screen.dart';
import 'package:screen_recorder/services/audio_manager.dart';
import 'package:screen_recorder/services/download_manager.dart';
import 'package:screen_recorder/services/playlist_manager.dart';
import 'package:just_audio_background/just_audio_background.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await JustAudioBackground.init(
    androidNotificationChannelId:
        'com.example.screenrecorder.screen_recorder.channel.audio',
    androidNotificationChannelName: 'Reproducción',
    androidNotificationOngoing: false,
    androidNotificationIcon: 'drawable/ic_notification',
    // La portada de la notificación no necesita ir a 1080 px.
    artDownscaleWidth: 480,
    artDownscaleHeight: 480,
  );

  final playlistManager = PlaylistManager();
  await playlistManager.loadPlaylists();
  final downloadManager = DownloadManager();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AudioManager()),
        ChangeNotifierProvider.value(value: downloadManager),
        ChangeNotifierProvider.value(value: playlistManager),
      ],
      child: const MyApp(),
    ),
  );
  await downloadManager.restoreDownloads();
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Aether Player',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF121212),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}
