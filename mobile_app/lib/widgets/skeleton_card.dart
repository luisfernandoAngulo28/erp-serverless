import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';

/// Lista de N tarjetas esqueleto pulsantes — reemplaza CircularProgressIndicator
/// mientras carga la pantalla.
/// Uso: SkeletonList(count: 5, tileHeight: 80)
class SkeletonList extends StatelessWidget {
  final int count;
  final double tileHeight;
  final EdgeInsetsGeometry padding;

  const SkeletonList({
    super.key,
    this.count = 5,
    this.tileHeight = 80,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 100),
  });

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: padding,
      itemCount: count,
      itemBuilder: (_, i) => _SkeletonCard(height: tileHeight, delay: i * 60),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  final double height;
  final int delay;
  const _SkeletonCard({required this.height, required this.delay});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF2A2A3E)),
      ),
      child: Row(children: [
        // Ícono / avatar placeholder
        Container(
          width: 42, height: 42,
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A3E),
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        const SizedBox(width: 12),
        // Texto placeholder
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _pill(w: 140, h: 11),
              const SizedBox(height: 8),
              _pill(w: 100, h: 9),
            ],
          ),
        ),
        // Trailing placeholder
        _pill(w: 40, h: 32, radius: 10),
      ]),
    )
        .animate(delay: delay.ms, onPlay: (c) => c.repeat(reverse: true))
        .fadeIn(duration: 400.ms)
        .then()
        .custom(
          duration: 900.ms,
          builder: (_, value, child) => Opacity(
            opacity: 0.5 + value * 0.5,
            child: child,
          ),
        );
  }

  Widget _pill({required double w, required double h, double radius = 6}) =>
      Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          color: const Color(0xFF2A2A3E),
          borderRadius: BorderRadius.circular(radius),
        ),
      );
}
