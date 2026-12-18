// One pure JavaScriptCore job per child. No Objective-C bridge, host callbacks,
// paths, tokens or video frames. This process only computes drawing coordinates.
#include <JavaScriptCore/JavaScript.h>
#include <sandbox.h>
#include <sys/resource.h>
#include <unistd.h>
#include <stdlib.h>
#include <stdio.h>
#include <pthread.h>

static void *monitor(void *unused) {
    for (;;) {
        struct rusage usage;
        if (getrusage(RUSAGE_SELF, &usage) || usage.ru_maxrss > 384 * 1024 * 1024)
            _exit(8);
        usleep(20000);
    }
}
#include <string.h>

static int output(JSContextRef ctx, JSValueRef value, int error) {
    JSStringRef str = JSValueToStringCopy(ctx, value, NULL);
    if (!str) return 2;
    size_t max = JSStringGetMaximumUTF8CStringSize(str);
    if (max > (error ? 8192 : 64000000)) return 3;
    char *result = malloc(max);
    if (!result) return 3;
    size_t size = JSStringGetUTF8CString(str, result, max);
    if (size == 0 || size > 20000000) return 3;
    if (fwrite(result, 1, size-1, stdout) != size-1) return 4;
    return error;
}

int main(void) {
    alarm(9);
    struct rlimit cpu = { 5, 6 };
    if (setrlimit(RLIMIT_CPU, &cpu) != 0) return 5;
    JSGlobalContextRef ctx = JSGlobalContextCreate(NULL);
    if (!ctx) return 5;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (sandbox_init(kSBXProfilePureComputation, SANDBOX_NAMED, NULL) != 0) return 5;
#pragma clang diagnostic pop
    pthread_t guard;
    if (pthread_create(&guard, NULL, monitor, NULL)) return 5;
    char source[65536];
    size_t n = fread(source, 1, sizeof(source), stdin);
    if (!n || n >= sizeof(source) || memchr(source, 0, n)) return 6;
    source[n] = 0;
    JSStringRef script = JSStringCreateWithUTF8CString(source);
    if (!script) return 6;
    JSValueRef exception = NULL;
    JSValueRef value = JSEvaluateScript(ctx, script, NULL, NULL, 1, &exception);
    if (exception) return output(ctx, exception, 1);
    if (!value || !JSValueIsString(ctx, value)) return 7;
    return output(ctx, value, 0);
}
