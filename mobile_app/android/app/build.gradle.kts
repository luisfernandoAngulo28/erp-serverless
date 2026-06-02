plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.erp.erp_serverless"
    compileSdk = flutter.compileSdkVersion
    // NDK 27+ requerido por llama_cpp_dart para incluir libmtmd.so y libllama.so
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    // llama_cpp_dart no se declara como Flutter plugin, compilamos su CMake aquí
    val pubCacheDir = System.getenv("LOCALAPPDATA")?.replace("\\", "/")
        ?: (System.getenv("USERPROFILE")?.replace("\\", "/") + "/AppData/Local")
    val llamaCmakePath = "$pubCacheDir/Pub/Cache/hosted/pub.dev/llama_cpp_dart-0.2.2/src/CMakeLists.txt"

    externalNativeBuild {
        cmake {
            path = file(llamaCmakePath)
            version = "3.22.1"
        }
    }

    defaultConfig {
        applicationId = "com.erp.erp_serverless"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters.clear()
            abiFilters.add("arm64-v8a")
        }
        externalNativeBuild {
            cmake {
                cppFlags += listOf("-std=c++17", "-fexceptions", "-frtti")
                arguments += listOf(
                    "-DBUILD_SHARED_LIBS=ON",
                    "-DLLAMA_CURL=OFF",
                    "-DLLAMA_BUILD_TESTS=OFF",
                    "-DLLAMA_BUILD_EXAMPLES=OFF",
                    "-DLLAMA_BUILD_SERVER=OFF",
                    "-DLLAMA_BUILD_TOOLS=ON",
                    "-DGGML_OPENCL=OFF",      // desactivado: requiere Python3 en el host
                    "-DGGML_VULKAN=OFF",
                    "-DANDROID_PLATFORM=android-29",
                    "-DANDROID_STL=c++_shared",
                    "-DLLAMA_NATIVE=OFF"
                )
            }
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}
