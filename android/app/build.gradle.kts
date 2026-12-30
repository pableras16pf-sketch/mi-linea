import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Clave de firma propia: android/key.properties (fuera de git, ver README).
// Sin ella, la compilación de release falla a propósito: si se firmara con la
// clave de depuración, cada ordenador firmaría distinto y para actualizar
// habría que desinstalar la app y perder notas, turno y grupo.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "es.conductores.linea_conductor"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "es.conductores.linea_conductor"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keyProps.getProperty("storeFile") != null) {
            create("release") {
                storeFile = rootProject.file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Sin clave queda sin firmar; la comprobación de abajo lo para antes.
            signingConfig = signingConfigs.findByName("release")
        }
    }
}

// Sólo se exige la clave cuando se va a generar un APK o AAB de release:
// para desarrollar (debug, profile, análisis) no hace falta.
gradle.taskGraph.whenReady {
    val release = setOf(
        "assembleRelease", "bundleRelease", "installRelease",
        "packageRelease", "packageReleaseBundle", "signReleaseBundle",
    )
    if (keyProps.getProperty("storeFile") == null &&
        allTasks.any { it.project == project && it.name in release }
    ) {
        throw GradleException(
            "Falta android/key.properties con la clave de firma propia. " +
                "Mira la sección «Firmar el APK» del README. No se firma con la clave " +
                "de depuración para no obligar a desinstalar al actualizar."
        )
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
