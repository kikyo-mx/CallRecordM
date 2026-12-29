plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.kikyo.callclean"
    compileSdk = 36
    ndkVersion = "28.2.13676358"
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        applicationId = "dev.kikyo.callclean"
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }
    val releaseKey = System.getenv("CALLRECORDM_KEYSTORE")
    if (releaseKey != null) {
        signingConfigs.create("distribution") {
            storeFile = file(releaseKey)
            storePassword = System.getenv("CALLRECORDM_STORE_PASSWORD")
            keyAlias = System.getenv("CALLRECORDM_KEY_ALIAS")
            keyPassword = System.getenv("CALLRECORDM_KEY_PASSWORD")
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (releaseKey == null) "debug" else "distribution")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}
