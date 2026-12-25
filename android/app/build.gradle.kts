plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "fr.zappio.zappio"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "fr.zappio.zappio"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Exactement le numéro de pubspec.yaml : le dépôt d'APK annonce le même.
        // Voir force-version-code-ignoring-abi dans gradle.properties.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    packaging {
        // libVLC et Flutter peuvent embarquer chacun cette bibliothèque.
        jniLibs.pickFirsts += "lib/**/libc++_shared.so"
    }

    signingConfigs {
        // Fournie par GitHub Actions (.github/workflows/android.yml).
        System.getenv("ZAPPIO_RELEASE_KEYSTORE")?.let { keystore ->
            create("publication") {
                storeFile = file(keystore)
                storePassword = System.getenv("ZAPPIO_RELEASE_STORE_PASSWORD")
                keyAlias = "zappio"
                keyPassword = System.getenv("ZAPPIO_RELEASE_STORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Sans clé de publication, on signe avec la clé de développement :
            // l'APK s'installe, mais ne met pas à jour une version publiée.
            signingConfig = signingConfigs.findByName("publication")
                ?: signingConfigs.getByName("debug")
            proguardFiles("proguard-rules.pro")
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
    // FileProvider, pour remettre l'APK d'une mise à jour à l'installateur.
    implementation("androidx.core:core:1.13.1")
}
