import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roomly/responsive.dart';

void main() {
  group('RoomlyResponsive breakpoints', () {
    test('classifies compact, medium, and expanded widths', () {
      expect(
        RoomlyResponsive.screenClassForWidth(320),
        RoomlyScreenClass.compact,
      );
      expect(
        RoomlyResponsive.screenClassForWidth(599),
        RoomlyScreenClass.compact,
      );
      expect(
        RoomlyResponsive.screenClassForWidth(600),
        RoomlyScreenClass.medium,
      );
      expect(
        RoomlyResponsive.screenClassForWidth(1023),
        RoomlyScreenClass.medium,
      );
      expect(
        RoomlyResponsive.screenClassForWidth(1024),
        RoomlyScreenClass.expanded,
      );
      expect(
        RoomlyResponsive.screenClassForWidth(1440),
        RoomlyScreenClass.expanded,
      );
    });
  });

  group('RoomlyResponsive text scaling', () {
    test('scales down gently on narrow phones and up gently on wide desktops', () {
      expect(RoomlyResponsive.textScaleFactorForWidth(320), 0.86);
      expect(RoomlyResponsive.textScaleFactorForWidth(360), 0.88);
      expect(
        RoomlyResponsive.textScaleFactorForWidth(480),
        inInclusiveRange(0.90, 0.93),
      );
      expect(RoomlyResponsive.textScaleFactorForWidth(768), 1.0);
      expect(RoomlyResponsive.textScaleFactorForWidth(1024), 1.0);
      expect(RoomlyResponsive.textScaleFactorForWidth(1440), 1.06);
      expect(RoomlyResponsive.textScaleFactorForWidth(2560), 1.06);
    });

    test('composes OS accessibility textScaler and clamps safely', () {
      const tinyMedia = MediaQueryData(
        size: Size(320, 640),
        textScaler: TextScaler.linear(0.7),
      );
      expect(
        RoomlyResponsive.effectiveTextScaler(tinyMedia).scale(16),
        closeTo(16 * RoomlyResponsive.minEffectiveTextScale, 0.01),
      );

      const hugeMedia = MediaQueryData(
        size: Size(1440, 900),
        textScaler: TextScaler.linear(2.0),
      );
      expect(
        RoomlyResponsive.effectiveTextScaler(hugeMedia).scale(16),
        closeTo(16 * RoomlyResponsive.maxEffectiveTextScale, 0.01),
      );
    });
  });
}
