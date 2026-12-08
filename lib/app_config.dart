enum AppMode {
  hcp,
}

enum AppVariant {
  general,
  dental,
}

enum Environment {
  development,
  staging,
  production,
}

class AppConfig {
  static AppMode mode = AppMode.hcp;

  // ===========================================================================
  // 🦷 APP PRODUCT VARIANT SWITCH (BRANCH DEFAULT + OPTIONAL --dart-define=APP_VARIANT)
  //   general -> Universal HCP Nexus App (com.pims.hcpnexus)
  //   dental  -> HCP Nexus Dental App (com.pims.hcpnexus.dental)
  // ===========================================================================
  static const AppVariant defaultVariant = AppVariant.general;
  static const String _variantOverride = String.fromEnvironment('APP_VARIANT', defaultValue: '');

  static AppVariant resolveVariant(
    String rawOverride, {
    AppVariant fallback = defaultVariant,
  }) {
    switch (rawOverride.trim().toLowerCase()) {
      case 'general':
      case 'gen':
        return AppVariant.general;
      case 'dental':
      case 'inova':
        return AppVariant.dental;
      default:
        return fallback;
    }
  }

  static AppVariant variant = resolveVariant(_variantOverride);

  /// True strictly when running the HCP Nexus Dental App variant.
  static bool get isDentalApp => variant == AppVariant.dental;

  // ===========================================================================
  // 🚀 SERVER ENVIRONMENT SWITCH (BRANCH DEFAULT + OPTIONAL --dart-define=APP_ENV)
  // Branch targets:
  //   dev / dev-dental -> Environment.development (https://dev.pmii-marketing.com)
  //   staging*         -> Environment.staging     (https://staging.pmii-marketing.com)
  //   prod*            -> Environment.production  (https://hris.pmii-marketing.com)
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
