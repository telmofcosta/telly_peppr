// Receives the files macOS hands to the app ("Open With", double-click, drop on
// the Dock icon). GLFW's application delegate does not implement
// application:openFiles:, so the file would be lost. At load time this library
// asks to be told when the app is about to finish launching, which is before
// macOS delivers the open-file event, and adds that method to the delegate then.
// The Crystal side polls `mac_open_take`.

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static char *pending = NULL;

static void remember(NSString *path) {
  char *copy = strdup([path fileSystemRepresentation]);
  pthread_mutex_lock(&lock);
  free(pending);
  pending = copy;
  pthread_mutex_unlock(&lock);
}

static void open_files(id self, SEL cmd, NSApplication *app, NSArray<NSString *> *files) {
  if (files.count > 0) remember(files.firstObject);
  [app replyToOpenOrPrint:NSApplicationDelegateReplySuccess];
}

static BOOL open_file(id self, SEL cmd, NSApplication *app, NSString *file) {
  remember(file);
  return YES;
}

__attribute__((constructor)) static void install(void) {
  [[NSNotificationCenter defaultCenter]
      addObserverForName:NSApplicationWillFinishLaunchingNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
    Class delegate = [[NSApp delegate] class];
    if (!delegate) return;
    class_addMethod(delegate, @selector(application:openFiles:), (IMP)open_files, "v@:@@");
    class_addMethod(delegate, @selector(application:openFile:), (IMP)open_file, "c@:@@");
  }];
}

// Returns the path received since the last call (valid until the next call), or NULL.
const char *mac_open_take(void) {
  static char *last = NULL;
  pthread_mutex_lock(&lock);
  free(last);
  last = pending;
  pending = NULL;
  pthread_mutex_unlock(&lock);
  return last;
}
