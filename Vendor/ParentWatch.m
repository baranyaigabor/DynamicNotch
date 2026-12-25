// Part of DynamicNotch, not of the upstream adapter. Compiled into the same framework.
#import <Foundation/Foundation.h>

/// The adapter ignores a closed stdout until the next track change. Without this it
/// would outlive a crashed or killed app. Uses a kernel exit event, no polling.
__attribute__((constructor)) static void watchParent(void) {
    const char *value = getenv("DYNAMICNOTCH_PARENT_PID");
    pid_t parent = value ? atoi(value) : 0;
    if (parent <= 1) return;
    static dispatch_source_t source;
    source = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, parent, DISPATCH_PROC_EXIT,
                                    dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_event_handler(source, ^{ _exit(0); });
    dispatch_resume(source);
    // The parent may have died before the source was armed.
    if (getppid() != parent) _exit(0);
}
