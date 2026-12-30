import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Estructura común de las pantallas de configuración.
class SettingsPage extends StatelessWidget {
  final String title;
  final List<Widget>? actions;
  final List<Widget> children;

  /// Botón fijo en la esquina inferior derecha.
  final Widget? corner;

  /// Barra fija inferior, por ejemplo para la acción principal.
  final Widget? bottom;

  const SettingsPage({super.key, required this.title, required this.children, this.actions, this.corner, this.bottom});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        title: Text(
          title,
          style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4),
        ),
        actions: actions,
      ),
      bottomNavigationBar: bottom,
      body: SafeArea(
        top: false,
        child: Stack(
          children: [
            ListView(
              padding: EdgeInsets.fromLTRB(16, 8, 16, corner != null ? 80 : 24),
              children: children,
            ),
            if (corner != null) Positioned(right: 12, bottom: 12, child: corner!),
          ],
        ),
      ),
    );
  }
}

/// Tarjeta de configuración, con o sin toque.
class SettingsCard extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  const SettingsCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF1C1C1E),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Ícono en un cuadro tenue, para encabezar una tarjeta.
class SettingsIcon extends StatelessWidget {
  final IconData icon;
  final bool active;

  const SettingsIcon(this.icon, {super.key, this.active = true});

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.primary : Colors.white38;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Icon(icon, color: color, size: 24),
    );
  }
}

/// Título y texto secundario de una tarjeta.
class SettingsLabel extends StatelessWidget {
  final String title;
  final String subtitle;

  const SettingsLabel({super.key, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 13)),
      ],
    );
  }
}

/// Interruptor con los colores de la app.
class SettingsSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const SettingsSwitch({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Switch(
      value: value,
      onChanged: onChanged,
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? Colors.black : Colors.white70,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? AppColors.primary : Colors.white12,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    );
  }
}
