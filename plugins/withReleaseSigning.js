// Signs the release APK with a real key when ANDROID_KEYSTORE_PATH (and the
// password/alias variables) are set while `expo prebuild` runs. Without them
// the template's debug key is left in place.
const { withAppBuildGradle } = require('expo/config-plugins');

module.exports = function withReleaseSigning(config) {
  const { ANDROID_KEYSTORE_PATH, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD } = process.env;
  if (!ANDROID_KEYSTORE_PATH || !ANDROID_KEYSTORE_PASSWORD || !ANDROID_KEY_ALIAS || !ANDROID_KEY_PASSWORD) {
    return config;
  }
  return withAppBuildGradle(config, (cfg) => {
    let gradle = cfg.modResults.contents;
    if (gradle.includes('signingConfigs.release')) return cfg;
    // Credentials are read from the environment by Gradle, never written to the file.
    const releaseConfig = `
        release {
            storeFile file(System.getenv("ANDROID_KEYSTORE_PATH"))
            storePassword System.getenv("ANDROID_KEYSTORE_PASSWORD")
            keyAlias System.getenv("ANDROID_KEY_ALIAS")
            keyPassword System.getenv("ANDROID_KEY_PASSWORD")
        }`;
    gradle = gradle.replace(/(signingConfigs\s*\{[\s\S]*?\n {4}\})/, (m) => m.slice(0, -5) + releaseConfig + '\n    }');
    gradle = gradle.replace(/(buildTypes\s*\{[\s\S]*?release\s*\{[\s\S]*?)signingConfig signingConfigs\.debug/, '$1signingConfig signingConfigs.release');
    if (!gradle.includes('signingConfig signingConfigs.release')) {
      throw new Error('withReleaseSigning: could not patch android/app/build.gradle');
    }
    cfg.modResults.contents = gradle;
    return cfg;
  });
};
