import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_colors.dart';

class AlphabetSidebar extends StatefulWidget {
  final List<String> alphabet;
  final Set<String> availableLetters;
  final ValueChanged<String> onLetterSelected;

  const AlphabetSidebar({
    super.key,
    required this.alphabet,
    required this.availableLetters,
    required this.onLetterSelected,
  });

  @override
  State<AlphabetSidebar> createState() => _AlphabetSidebarState();
}

class _AlphabetSidebarState extends State<AlphabetSidebar> {
  String? _selectedLetter;
  double? _bubbleTop;

  void _handleTouch(Offset localPosition, double totalHeight) {
    if (totalHeight <= 0 || widget.alphabet.isEmpty) return;

    final singleItemHeight = totalHeight / widget.alphabet.length;
    final rawIndex = (localPosition.dy / singleItemHeight).floor();
    final clampedIndex = rawIndex.clamp(0, widget.alphabet.length - 1);
    final letter = widget.alphabet[clampedIndex];

    if (_selectedLetter != letter) {
      HapticFeedback.selectionClick();
      setState(() {
        _selectedLetter = letter;
        // Center the bubble near the touched position
        _bubbleTop = (localPosition.dy - 28).clamp(0.0, totalHeight - 56);
      });
      widget.onLetterSelected(letter);
    }
  }

  void _handleTouchEnd() {
    setState(() {
      _selectedLetter = null;
      _bubbleTop = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalHeight = constraints.maxHeight;

        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.centerRight,
          children: [
            // Alphabet letter column
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragDown: (details) => _handleTouch(details.localPosition, totalHeight),
              onVerticalDragUpdate: (details) => _handleTouch(details.localPosition, totalHeight),
              onVerticalDragEnd: (_) => _handleTouchEnd(),
              onVerticalDragCancel: () => _handleTouchEnd(),
              onTapDown: (details) => _handleTouch(details.localPosition, totalHeight),
              onTapUp: (_) => _handleTouchEnd(),
              child: Container(
                width: 22,
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  // Fondo solo mientras se usa, para que no estorbe sobre la lista.
                  color: _selectedLetter != null ? Colors.black.withValues(alpha: 0.6) : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: widget.alphabet.map((letter) {
                    final isAvailable = widget.availableLetters.contains(letter);
                    final isSelected = _selectedLetter == letter;

                    return Expanded(
                      child: Center(
                        child: Text(
                          letter,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: isSelected || isAvailable ? FontWeight.bold : FontWeight.normal,
                            color: isSelected
                                ? AppColors.primary
                                : isAvailable
                                    ? Colors.white.withValues(alpha: 0.6)
                                    : Colors.white.withValues(alpha: 0.15),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),

            // Floating letter bubble
            if (_selectedLetter != null && _bubbleTop != null)
              Positioned(
                right: 36,
                top: _bubbleTop,
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E1E),
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.primary, width: 2),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withValues(alpha: 0.35),
                        blurRadius: 10,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Center(
                    child: Text(
                      _selectedLetter!,
                      style: const TextStyle(
                        color: AppColors.primary,
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
