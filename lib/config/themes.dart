import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'app_config.dart';

abstract class FluffyThemes {
  static const double columnWidth = 380.0;

  static const double maxTimelineWidth = columnWidth * 2;

  static const double navRailWidth = 80.0;

  static bool isColumnModeByWidth(double width) =>
      width > columnWidth * 2 + navRailWidth;

  static bool isColumnMode(BuildContext context) =>
      isColumnModeByWidth(MediaQuery.sizeOf(context).width);

  /// A snackbar's outline: rounded like the app's cards, with a 2px border in
  /// [borderColor]. The theme uses primary; an error snackbar passes error.
  static ShapeBorder snackBarShape(Color borderColor) => RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppConfig.borderRadius),
    side: BorderSide(color: borderColor, width: 2),
  );

  static bool isThreeColumnMode(BuildContext context) =>
      MediaQuery.sizeOf(context).width > FluffyThemes.columnWidth * 3.5;

  /// A window shorter than this is short (#10024). Every screen that checks it
  /// fits a short window by one rule, so practice and calls match:
  /// - Nothing is cut off.
  /// - Decoration shrinks first, then spacing.
  /// - A laptop uses the text sizes a phone uses. The device's text size
  ///   setting still applies.
  /// - Whatever still does not fit scrolls, with its scrollbar showing.
  /// - When two things cannot both fit, the one the learner asked for takes
  ///   the other's place.
  static const double shortScreenHeight = 640.0;

  static bool isShortScreen(BuildContext context) =>
      MediaQuery.sizeOf(context).height < shortScreenHeight;

  static const Duration animationDuration = Duration(milliseconds: 250);
  static const Curve animationCurve = Curves.easeInOut;

  /// The app's dark theme, whatever mode the learner is in, for a surface that
  /// is always dark: the app's own, so it follows the colour they chose.
  static ThemeData darkOf(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.brightness == Brightness.dark) return theme;
    return context.findAncestorWidgetOfExactType<MaterialApp>()?.darkTheme ??
        buildTheme(context, Brightness.dark);
  }

  static ThemeData buildTheme(
    BuildContext context,
    Brightness brightness, [
    Color? seed,
  ]) {
    final colorScheme = ColorScheme.fromSeed(
      brightness: brightness,
      seedColor: seed ?? Color(AppSettings.colorSchemeSeedInt.value),
      // Keeps the seed's chroma so primary is the brand purple rather than
      // the pastel the default tonalSpot expansion produces.
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    final isColumnMode = FluffyThemes.isColumnMode(context);
    // The theme's bodyMedium, rebuilt because a component theme is not
    // localized the way ThemeData.textTheme is: a colour alone would drop the
    // default snackbar text's font, size and spacing. Geometry goes first, as
    // in ThemeData.localize; it is not inheritable, so merged second it would
    // replace the font rather than add to it.
    final typography = Typography.material2021(colorScheme: colorScheme);
    final snackBarTextStyle = typography.englishLike.bodyMedium!
        .merge(
          (brightness == Brightness.dark ? typography.white : typography.black)
              .bodyMedium,
        )
        .copyWith(color: colorScheme.onSurface);
    return ThemeData(
      visualDensity: VisualDensity.standard,
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      extensions: [PangeaColors.of(brightness)],
      dividerColor: brightness == Brightness.dark
          ? colorScheme.surfaceContainerHighest
          : colorScheme.surfaceContainer,
      popupMenuTheme: PopupMenuThemeData(
        color: colorScheme.surfaceContainerLow,
        iconColor: colorScheme.onSurface,
        textStyle: TextStyle(color: colorScheme.onSurface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          iconColor: colorScheme.onSurface,
          disabledIconColor: colorScheme.onSurface,
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: colorScheme.onSurface.withAlpha(128),
        selectionHandleColor: colorScheme.secondary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        ),
        contentPadding: const EdgeInsets.all(12),
        // #Pangea
        // Flutter truncates errorText to a single line by default, so a
        // sentence-length error (server errors especially) is unreadable on a
        // narrow screen. Let it wrap app-wide.
        errorMaxLines: AppConfig.inputErrorMaxLines,
        // Pangea#
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        backgroundColor: colorScheme.surfaceContainer,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        ),
      ),
      appBarTheme: AppBarTheme(
        toolbarHeight: isColumnMode ? 72 : 56,
        shadowColor: isColumnMode
            ? colorScheme.surfaceContainer.withAlpha(128)
            : null,
        // #Pangea
        // surfaceTintColor: isColumnMode ? colorScheme.surface : null,
        // backgroundColor: isColumnMode ? colorScheme.surface : null,
        surfaceTintColor: colorScheme.surface,
        backgroundColor: colorScheme.surface,
        // Pangea#
        actionsPadding: isColumnMode
            ? const EdgeInsets.symmetric(horizontal: 16.0)
            : null,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: brightness.reversed,
          statusBarBrightness: brightness,
          systemNavigationBarIconBrightness: brightness.reversed,
          systemNavigationBarColor: colorScheme.surface,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: BorderSide(width: 1, color: colorScheme.primary),
          shape: RoundedRectangleBorder(
            side: BorderSide(color: colorScheme.primary),
            borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
          ),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        strokeCap: StrokeCap.round,
        color: colorScheme.primary,
      ),
      // A raised card with the primary border the word card uses, so a
      // snackbar reads as part of the app in both modes. Material's default is
      // the inverse surface, which is light in dark mode (#10017).
      snackBarTheme: SnackBarThemeData(
        showCloseIcon: isColumnMode ? true : null,
        behavior: SnackBarBehavior.floating,
        width: isColumnMode ? FluffyThemes.columnWidth * 1.5 : null,
        backgroundColor: colorScheme.surfaceContainerHigh,
        contentTextStyle: snackBarTextStyle,
        closeIconColor: colorScheme.onSurfaceVariant,
        actionTextColor: colorScheme.primary,
        // Material's default is inversePrimary, which fades into this fill
        // when a tapped action disables itself as the snackbar closes.
        disabledActionTextColor: colorScheme.onSurface.withValues(alpha: 0.38),
        elevation: 3,
        shape: snackBarShape(colorScheme.primary),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: colorScheme.secondaryContainer,
          foregroundColor: colorScheme.onSecondaryContainer,
          elevation: 0,
          padding: const EdgeInsets.all(16),
          textStyle: const TextStyle(fontSize: 16),
        ),
      ),
      // #Pangea
      cupertinoOverrideTheme: const CupertinoThemeData(
        textTheme: CupertinoTextThemeData(),
      ),
      // Pangea#
    );
  }
}

extension on Brightness {
  Brightness get reversed =>
      this == Brightness.dark ? Brightness.light : Brightness.dark;
}

extension BubbleColorTheme on ThemeData {
  Color get bubbleColor => brightness == Brightness.light
      ? colorScheme.primary
      : colorScheme.primaryContainer;

  Color get onBubbleColor => brightness == Brightness.light
      ? colorScheme.onPrimary
      : colorScheme.onPrimaryContainer;

  /// The red of an error icon drawn inside a message bubble filled with [fill].
  /// `error` sits at the same tone as `primary`, so on the user's own bubble,
  /// and on their failed bubble, which is `error` itself, it disappears.
  Color errorIconOnBubble(Color fill) =>
      fill == colorScheme.primary || fill == colorScheme.error
      ? colorScheme.errorContainer
      : colorScheme.error;
}
