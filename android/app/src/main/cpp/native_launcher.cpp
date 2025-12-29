// android/app/src/main/cpp/native_launcher.cpp
#include <jni.h>
#include <string>
#include <vector>
#include <unistd.h>
#include <sys/wait.h>
#include <android/log.h>
#include <dlfcn.h>

#define LOG_TAG "NativeLauncher"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

// Function pointer types for JNI
typedef jint (*JNI_CreateJavaVM_t)(JavaVM**, JNIEnv**, void*);

extern "C" JNIEXPORT jint JNICALL
Java_com_pocket_1server_NativeLauncher_executeJava(
    JNIEnv* env,
    jobject /* this */,
    jstring javaHome,
    jobjectArray args) {
    
    const char* javaHomePath = env->GetStringUTFChars(javaHome, nullptr);
    LOGI("Java Home: %s", javaHomePath);
    
    // Build path to libjli.so (Java Launcher Interface)
    std::string jliPath = std::string(javaHomePath) + "/lib/jli/libjli.so";
    LOGI("Loading JLI from: %s", jliPath.c_str());
    
    // Load Java libraries dynamically
    void* jliHandle = dlopen(jliPath.c_str(), RTLD_NOW | RTLD_GLOBAL);
    if (!jliHandle) {
        LOGE("Failed to load libjli.so: %s", dlerror());
        env->ReleaseStringUTFChars(javaHome, javaHomePath);
        return -1;
    }
    
    // Get JLI_Launch function
    typedef int (*JLI_Launch_t)(int argc, char** argv,
                                int jargc, const char** jargv,
                                int appclassc, const char** appclassv,
                                const char* fullversion,
                                const char* dotversion,
                                const char* pname,
                                const char* lname,
                                jboolean javaargs,
                                jboolean cpwildcard,
                                jboolean javaw,
                                jint ergo);
    
    JLI_Launch_t JLI_Launch = (JLI_Launch_t)dlsym(jliHandle, "JLI_Launch");
    if (!JLI_Launch) {
        LOGE("Failed to find JLI_Launch: %s", dlerror());
        dlclose(jliHandle);
        env->ReleaseStringUTFChars(javaHome, javaHomePath);
        return -2;
    }
    
    // Convert Java string array to C array
    int argc = env->GetArrayLength(args);
    std::vector<char*> argv(argc + 1);
    argv[0] = (char*)"java"; // Program name
    
    for (int i = 0; i < argc; i++) {
        jstring jstr = (jstring)env->GetObjectArrayElement(args, i);
        const char* str = env->GetStringUTFChars(jstr, nullptr);
        argv[i + 1] = strdup(str);
        env->ReleaseStringUTFChars(jstr, str);
        LOGI("Arg[%d]: %s", i, argv[i + 1]);
    }
    
    LOGI("Launching Java with %d arguments", argc);
    
    // Launch Java
    int result = JLI_Launch(
        argc + 1,           // argc
        argv.data(),        // argv
        0,                  // jargc
        nullptr,            // jargv
        0,                  // appclassc
        nullptr,            // appclassv
        "",                 // fullversion
        "",                 // dotversion
        "java",             // pname
        "java",             // lname
        JNI_FALSE,          // javaargs
        JNI_TRUE,           // cpwildcard
        JNI_FALSE,          // javaw
        0                   // ergo
    );
    
    // Cleanup
    for (int i = 1; i < argc + 1; i++) {
        free(argv[i]);
    }
    
    dlclose(jliHandle);
    env->ReleaseStringUTFChars(javaHome, javaHomePath);
    
    LOGI("Java execution completed with result: %d", result);
    return result;
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_pocket_1server_NativeLauncher_getJavaVersion(
    JNIEnv* env,
    jobject /* this */,
    jstring javaHome) {
    
    const char* javaHomePath = env->GetStringUTFChars(javaHome, nullptr);
    
    // Try to get version by loading Java library
    std::string jliPath = std::string(javaHomePath) + "/lib/jli/libjli.so";
    void* jliHandle = dlopen(jliPath.c_str(), RTLD_NOW | RTLD_GLOBAL);
    
    if (!jliHandle) {
        env->ReleaseStringUTFChars(javaHome, javaHomePath);
        return env->NewStringUTF("Unknown - Failed to load JVM");
    }
    
    // Get version string (simplified - would need proper version check)
    dlclose(jliHandle);
    env->ReleaseStringUTFChars(javaHome, javaHomePath);
    
    return env->NewStringUTF("Java 17 (Native)");
}