plugins { id("com.android.application"); id("org.jetbrains.kotlin.android") }
android {
    namespace = "com.innomotion.app"
    compileSdk = 34
    defaultConfig { applicationId = "com.innomotion.app"; minSdk = 29; targetSdk = 34; versionCode = 7; versionName = "0.7" }
    signingConfigs.getByName("debug") {
        storeFile = file("debug.p12"); storeType = "pkcs12"
        storePassword = "android"; keyAlias = "inno"; keyPassword = "android"
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
}

dependencies {
    implementation("androidx.media3:media3-transformer:1.4.1")
    implementation("androidx.media3:media3-effect:1.4.1")
    implementation("androidx.media3:media3-common:1.4.1")
}
