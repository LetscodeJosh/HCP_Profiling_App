enum AppMode {
  hcp,
}

enum Environment {
  development,
  staging,
  production,
}

class AppConfig {
  static AppMode mode = AppMode.hcp;

  // ===========================================================================
  // 🚀 SERVER ENVIRONMENT SWITCH (BRANCH DEFAULT + OPTIONAL --dart-define=APP_ENV)
  // Branch targets:
  //   dev     -> Environment.development (https://dev.pmii-marketing.com)
  //   staging -> Environment.staging     (https://staging.pmii-marketing.com)
  //   prod    -> Environment.production  (https://hris.pmii-marketing.com)
  // ===========================================================================
  static const Environment defaultEnvironment = Environment.development;
  static const String _envOverride = String.fromEnvironment('APP_ENV', defaultValue: '');

  static Environment resolveEnvironment(
    String rawOverride, {
    Environment fallback = defaultEnvironment,
  }) {
    switch (rawOverride.trim().toLowerCase()) {
      case 'dev':
      case 'development':
        return Environment.development;
      case 'staging':
      case 'stg':
        return Environment.staging;
      case 'prod':
      case 'production':
        return Environment.production;
      default:
        return fallback;
    }
  }

  static Environment environment = resolveEnvironment(_envOverride);

  // Development Server URL
  static const String devServerUrl = 'https://dev.pmii-marketing.com';

  // Staging Server URL
  static const String stagingServerUrl = 'https://staging.pmii-marketing.com';

  // Production Server URL
  static const String prodServerUrl = 'https://hris.pmii-marketing.com';

  /// Active server URL determined dynamically by the environment setting
  static String get serverUrl {
    switch (environment) {
      case Environment.development:
        return devServerUrl;
      case Environment.staging:
        return stagingServerUrl;
      case Environment.production:
        return prodServerUrl;
    }
  }
}
