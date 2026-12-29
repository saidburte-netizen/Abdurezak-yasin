/// Build-time configuration. Values come from `--dart-define`.
///
/// Never put the Supabase service role key in the app.
class AppConfig {
  const AppConfig._();

  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );

  /// Keep these two values in step with `version:` in pubspec.yaml.
  static const String appVersion = '1.0.0';
  static const String appBuildNumber = '1';

  static String get versionLabel =>
      'Version $appVersion (build $appBuildNumber)';

  /// True when the Supabase URL and anon key were given at build time.
  static bool get isConfigured =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;
}
