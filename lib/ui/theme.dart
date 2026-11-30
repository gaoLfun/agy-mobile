import 'package:material_ui/material_ui.dart';

class AgyTheme {
  static const Color seed = Color(0xFF2563EB);

  /// 测试环境字体覆写（生产环境为 null，不影响原生系统字体）。
  @visibleForTesting
  static String? testFontFamily;
  @visibleForTesting
  static List<String>? testFontFallback;
  @visibleForTesting
  static String? testMonoFontFamily;

  static String get monoFont => testMonoFontFamily ?? 'monospace';
  static List<String>? get fontFallback => testFontFallback;

  static ThemeData? _cachedLight;
  static ThemeData? _cachedDark;
  static String? _cachedLightFontKey;
  static String? _cachedDarkFontKey;

  static String _fontCacheKey() =>
      '${testFontFamily ?? ''}|${testFontFallback?.join('\x00') ?? ''}';

  /// 缓存后的浅色主题单例。
  static ThemeData get lightTheme => light();

  /// 缓存后的深色主题单例。
  static ThemeData get darkTheme => dark();

  /// 返回缓存的浅色主题实例，避免每次构建重复生成 ColorScheme 与 ThemeData。
  /// 当测试字体覆写变化时自动失效重建，确保金图测试字体生效。
  static ThemeData light() {
    final key = _fontCacheKey();
    if (_cachedLight != null && _cachedLightFontKey == key) {
      return _cachedLight!;
    }
    _cachedLightFontKey = key;
    return _cachedLight = _buildLight();
  }

  /// 返回缓存的深色主题实例，避免重复构建开销。
  static ThemeData dark() {
    final key = _fontCacheKey();
    if (_cachedDark != null && _cachedDarkFontKey == key) {
      return _cachedDark!;
    }
    _cachedDarkFontKey = key;
    return _cachedDark = _buildDark();
  }

  static ThemeData _buildLight() {
    final base = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.light,
    );
    // 精调品牌主色与琥珀警示色，消除 Material 3 默认偏灰紫/偏粉倾向
    final scheme = base.copyWith(
      primary: const Color(0xFF2563EB),
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFDBEAFE),
      onPrimaryContainer: const Color(0xFF1E3A8A),
      tertiary: const Color(0xFFD97706),
      onTertiary: Colors.white,
      tertiaryContainer: const Color(0xFFFEF3C7),
      onTertiaryContainer: const Color(0xFF92400E),
      surface: Colors.white,
      surfaceContainerLow: const Color(0xFFF8FAFC),
      surfaceContainerHighest: const Color(0xFFEEF2F6),
      outlineVariant: const Color(0xFFE2E8F0),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: testFontFamily,
      fontFamilyFallback: testFontFallback,
      scaffoldBackgroundColor: const Color(0xFFF5F6FA),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.7),
        thickness: 0.5,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF1F5F9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.55),
            width: 0.6,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(
            color: scheme.primary.withValues(alpha: 0.65),
            width: 1.2,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
    );
  }

  static ThemeData _buildDark() {
    final base = ColorScheme.fromSeed(
      seedColor: const Color(0xFF3B82F6),
      brightness: Brightness.dark,
    );
    final scheme = base.copyWith(
      primary: const Color(0xFF3B82F6),
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFF1E3A5F),
      onPrimaryContainer: const Color(0xFFBFDBFE),
      tertiary: const Color(0xFFF59E0B),
      onTertiary: const Color(0xFF1F1600),
      tertiaryContainer: const Color(0xFF3A280A),
      onTertiaryContainer: const Color(0xFFFDE68A),
      surface: const Color(0xFF141821),
      surfaceContainerLow: const Color(0xFF181D28),
      surfaceContainerHighest: const Color(0xFF232936),
      outlineVariant: const Color(0xFF2B3242),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: testFontFamily,
      fontFamilyFallback: testFontFallback,
      scaffoldBackgroundColor: const Color(0xFF0B0E14),
      appBarTheme: AppBarTheme(
        backgroundColor: const Color(0xFF141821),
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: Color(0xFF141821),
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Color(0xFF141821),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: const Color(0xFF141821),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.65)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.65),
        thickness: 0.5,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF1B202C),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
            width: 0.6,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(
            color: scheme.primary.withValues(alpha: 0.75),
            width: 1.2,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
    );
  }
}
