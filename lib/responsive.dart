import 'dart:math' as math;

import 'package:flutter/material.dart';

enum RoomlyScreenClass { compact, medium, expanded }

/// Responsive typography, spacing, and density helpers for Roomly.
///
/// Breakpoints:
/// - Compact (phone): width < 600 px
/// - Medium (tablet / small laptop): 600 <= width < 1024 px
/// - Expanded (desktop / wide monitor): width >= 1024 px
class RoomlyResponsive {
  RoomlyResponsive._();

  static const double compactBreakpoint = 600.0;
  static const double expandedBreakpoint = 1024.0;
  static const double maxContentWidth = 1280.0;

  static const double minEffectiveTextScale = 0.85;
  static const double maxEffectiveTextScale = 1.35;

  static RoomlyScreenClass screenClassForWidth(double width) {
    if (width < compactBreakpoint) return RoomlyScreenClass.compact;
    if (width < expandedBreakpoint) return RoomlyScreenClass.medium;
    return RoomlyScreenClass.expanded;
  }

  static RoomlyScreenClass of(BuildContext context) =>
      screenClassForWidth(MediaQuery.sizeOf(context).width);

  static bool isCompact(BuildContext context) =>
      of(context) == RoomlyScreenClass.compact;

  static bool isMedium(BuildContext context) =>
      of(context) == RoomlyScreenClass.medium;

  static bool isExpanded(BuildContext context) =>
      of(context) == RoomlyScreenClass.expanded;

  /// Smooth width-based font multiplier.
  ///
  /// - Very narrow phones (< 360 px): 0.86x
  /// - Phones (360..600 px): 0.88x -> 0.95x
  /// - Tablets / small laptops (600..1024 px): 1.0x
  /// - Desktops (1024..1440+ px): 1.0x -> 1.06x
  static double textScaleFactorForWidth(double width) {
    if (width <= 0) return 1.0;
    if (width < 360) return 0.86;
    if (width < compactBreakpoint) {
      final t = (width - 360) / (compactBreakpoint - 360);
      return 0.88 + (0.95 - 0.88) * t;
    }
    if (width < expandedBreakpoint) {
      return 1.0;
    }
    final t = ((width - expandedBreakpoint) / (1440 - expandedBreakpoint))
        .clamp(0.0, 1.0);
    return 1.0 + (1.06 - 1.0) * t;
  }

  /// Composes the OS accessibility [TextScaler] with the device-width factor,
  /// clamped safely so text stays legible and avoids severe overflows.
  static TextScaler effectiveTextScaler(MediaQueryData media) {
    final widthFactor = textScaleFactorForWidth(media.size.width);
    final osScale = media.textScaler.scale(16.0) / 16.0;
    final combined = (osScale * widthFactor).clamp(
      minEffectiveTextScale,
      maxEffectiveTextScale,
    );
    return TextScaler.linear(combined);
  }

  static EdgeInsets pagePadding(BuildContext context) {
    switch (of(context)) {
      case RoomlyScreenClass.compact:
        return const EdgeInsets.symmetric(horizontal: 12, vertical: 12);
      case RoomlyScreenClass.medium:
        return const EdgeInsets.symmetric(horizontal: 20, vertical: 16);
      case RoomlyScreenClass.expanded:
        return const EdgeInsets.symmetric(horizontal: 24, vertical: 16);
    }
  }

  static VisualDensity visualDensityForWidth(double width) {
    return width < compactBreakpoint
        ? VisualDensity.compact
        : VisualDensity.standard;
  }

  static EdgeInsets inputPaddingForWidth(double width) {
    if (width < compactBreakpoint) {
      return const EdgeInsets.symmetric(horizontal: 12, vertical: 14);
    }
    if (width < expandedBreakpoint) {
      return const EdgeInsets.symmetric(horizontal: 14, vertical: 16);
    }
    return const EdgeInsets.symmetric(horizontal: 16, vertical: 18);
  }

  static Size buttonMinSizeForWidth(double width) {
    return width < compactBreakpoint
        ? const Size(44, 44)
        : const Size(48, 52);
  }

  static EdgeInsets buttonPaddingForWidth(double width) {
    return width < compactBreakpoint
        ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10)
        : const EdgeInsets.symmetric(horizontal: 20, vertical: 14);
  }

  /// Wraps the app subtree with automatic text scaling and breakpoint-aware
  /// theme density/padding. Re-evaluates automatically on resize or rotation.
  static Widget applyGlobalScaling(BuildContext context, Widget child) {
    final media = MediaQuery.of(context);
    final width = media.size.width;
    final effectiveScaler = effectiveTextScaler(media);
    final baseTheme = Theme.of(context);
    final density = visualDensityForWidth(width);
    final inputPadding = inputPaddingForWidth(width);
    final minButtonSize = buttonMinSizeForWidth(width);
    final buttonPadding = buttonPaddingForWidth(width);

    final responsiveTheme = baseTheme.copyWith(
      visualDensity: density,
      inputDecorationTheme: baseTheme.inputDecorationTheme.copyWith(
        contentPadding: inputPadding,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: (baseTheme.filledButtonTheme.style ?? const ButtonStyle())
            .copyWith(
          minimumSize: WidgetStatePropertyAll(minButtonSize),
          padding: WidgetStatePropertyAll(buttonPadding),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: (baseTheme.outlinedButtonTheme.style ?? const ButtonStyle())
            .copyWith(
          minimumSize: WidgetStatePropertyAll(minButtonSize),
          padding: WidgetStatePropertyAll(buttonPadding),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: (baseTheme.textButtonTheme.style ?? const ButtonStyle())
            .copyWith(
          minimumSize: WidgetStatePropertyAll(
            Size(minButtonSize.width, math.min(48.0, minButtonSize.height)),
          ),
          padding: WidgetStatePropertyAll(
            width < compactBreakpoint
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                : const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
        ),
      ),
    );

    return MediaQuery(
      data: media.copyWith(textScaler: effectiveScaler),
      child: Theme(
        data: responsiveTheme,
        child: child,
      ),
    );
  }
}
