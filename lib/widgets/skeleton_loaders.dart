import 'package:flutter/material.dart';

/// Flat, gradient-free pulsing skeleton placeholder for initial dashboard loads.
class HomeDashboardSkeleton extends StatefulWidget {
  const HomeDashboardSkeleton({super.key});

  @override
  State<HomeDashboardSkeleton> createState() => _HomeDashboardSkeletonState();
}

class _HomeDashboardSkeletonState extends State<HomeDashboardSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      lowerBound: 0.45,
      upperBound: 1.0,
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _box(Color color, double height, {double? width, double radius = 12}) {
    return Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final boneColor = theme.colorScheme.surfaceContainerHighest;

    return Scaffold(
      body: SafeArea(
        top: false,
        child: FadeTransition(
          opacity: _controller,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              // Balance card skeleton
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _box(boneColor, 16, width: 110, radius: 6),
                    const SizedBox(height: 12),
                    _box(boneColor, 32, width: 160, radius: 8),
                    const SizedBox(height: 18),
                    _box(boneColor, 54, radius: 12),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: _box(boneColor, 20, width: 140, radius: 6),
              ),
              const SizedBox(height: 14),
              for (int i = 0; i < 4; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(14),
                      border:
                          Border.all(color: theme.colorScheme.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        _box(boneColor, 40, width: 40, radius: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _box(boneColor, 14, width: 150, radius: 6),
                              const SizedBox(height: 8),
                              _box(boneColor, 12, width: 90, radius: 6),
                            ],
                          ),
                        ),
                        _box(boneColor, 16, width: 64, radius: 6),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
