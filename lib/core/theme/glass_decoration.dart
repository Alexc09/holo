import 'package:flutter/material.dart';
import 'app_colors.dart';

/// DEPRECATED (holo redesign): cards are solid `surface` now and real glass
/// is `GlassSurface` (package C1) reading `context.holo.glass`. Kept only as
/// a compat shim; colours come through the [AppColors] mapping. Removed in
/// Phase 4.
class GlassDecoration {
  GlassDecoration._();

  static BoxDecoration get card => BoxDecoration(
        color: AppColors.glassFill,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.border,
          width: 0.5,
        ),
      );

  static BoxDecoration get cardElevated => BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.border,
          width: 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      );

  static BoxDecoration get bottomBar => BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.9),
        border: Border(
          top: BorderSide(color: AppColors.border, width: 0.5),
        ),
      );
}
