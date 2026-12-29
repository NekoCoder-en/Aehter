import 'package:flutter/material.dart';

import '../services/aether_channel.dart';
import '../theme/app_colors.dart';
import 'app_toast.dart';

const String _repositoryUrl = 'https://github.com/NekoCoder-en/Aehter';

/// Información de la app.
Future<void> showAboutSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1C1C1E),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    showDragHandle: true,
    builder: (_) => const _AboutSheet(),
  );
}

class _AboutSheet extends StatefulWidget {
  const _AboutSheet();

  @override
  State<_AboutSheet> createState() => _AboutSheetState();
}

class _AboutSheetState extends State<_AboutSheet> {
  String? _version;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final version = await AetherChannel.appVersion();
      if (mounted) setState(() => _version = version);
    } catch (e) {
      debugPrint('No se pudo leer la versión: $e');
    }
  }

  Future<void> _openRepository() async {
    try {
      await AetherChannel.openUrl(_repositoryUrl);
    } catch (e) {
      if (mounted) AppToast.show(context, 'No se pudo abrir el enlace', type: AppToastType.error);
    }
  }

  Widget _logo(double size) => ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.24),
        child: Image.asset('assets/Logo.png', width: size, height: size, fit: BoxFit.cover),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
        child: Column(
          children: [
            _logo(84),
            const SizedBox(height: 14),
            const Text(
              'Aether Player',
              style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4),
            ),
            if (_version != null) ...[
              const SizedBox(height: 2),
              Text('Versión $_version', style: const TextStyle(color: AppColors.primary, fontSize: 13)),
            ],
            const SizedBox(height: 12),
            const Text(
              'Reproductor de música con letras sincronizadas, karaoke, playlists y ecualizador.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 14, height: 1.4),
            ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.code_rounded, color: Colors.white70),
              title: const Text('Hecho por NekoCoder-en'),
              subtitle: const Text('Ver el proyecto en GitHub', style: TextStyle(color: Colors.white54)),
              trailing: const Icon(Icons.open_in_new_rounded, color: Colors.white38, size: 18),
              onTap: _openRepository,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.description_outlined, color: Colors.white70),
              title: const Text('Licencias'),
              subtitle: const Text('Librerías que usa la app', style: TextStyle(color: Colors.white54)),
              trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Aether Player',
                applicationVersion: _version,
                applicationIcon: Padding(padding: const EdgeInsets.all(12), child: _logo(64)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
