// The few AppKit things the Blood UI toolkit doesn't offer: Yes/No/Cancel alerts, a password
// prompt, files dropped on the window or opened from Finder, and trackpad pinches.
//
// Everything runs on the main thread. Events are queued, and a byte written to a pipe wakes
// the app's event loop; `pe_next_event` hands them out one at a time.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <fcntl.h>
#include <stdint.h>
#include <unistd.h>

enum { EVENT_NONE = 0, EVENT_OPEN = 1, EVENT_DRAG_OVER = 2, EVENT_DRAG_LEFT = 3, EVENT_MAGNIFY = 4 };

@interface PEEvent : NSObject
@property int32_t kind;
@property(copy) NSString *path;
@property double value;
@end
@implementation PEEvent
@end

static NSMutableArray<PEEvent *> *g_events;
static int g_pipe[2] = {-1, -1};

static void push_event(int32_t kind, NSString *path, double value) {
    PEEvent *last = g_events.lastObject;
    if (kind == EVENT_MAGNIFY && last.kind == EVENT_MAGNIFY) {
        last.value = (1.0 + last.value) * (1.0 + value) - 1.0;
        return;
    }
    PEEvent *e = [PEEvent new];
    e.kind = kind;
    e.path = path;
    e.value = value;
    [g_events addObject:e];
    if (g_events.count == 1 && g_pipe[1] >= 0) {
        ssize_t ignored = write(g_pipe[1], "e", 1);
        (void)ignored;
    }
}

static NSString *string_from(const uint8_t *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding] ?: @"";
}

// ------------------------------------------------------------------- dropped files

static NSString *dragged_pdf(id<NSDraggingInfo> info) {
    NSDictionary *only_files = @{NSPasteboardURLReadingFileURLsOnlyKey : @YES};
    NSArray<NSURL *> *urls = [info.draggingPasteboard readObjectsForClasses:@[ NSURL.class ] options:only_files];
    return urls.firstObject.path;
}

static NSDragOperation drag_entered(id self, SEL _cmd, id<NSDraggingInfo> info) {
    (void)self, (void)_cmd;
    if (!dragged_pdf(info)) return NSDragOperationNone;
    push_event(EVENT_DRAG_OVER, nil, 0);
    return NSDragOperationCopy;
}

static void drag_exited(id self, SEL _cmd, id<NSDraggingInfo> info) {
    (void)self, (void)_cmd, (void)info;
    push_event(EVENT_DRAG_LEFT, nil, 0);
}

static BOOL drag_performed(id self, SEL _cmd, id<NSDraggingInfo> info) {
    (void)self, (void)_cmd;
    push_event(EVENT_DRAG_LEFT, nil, 0);
    NSString *path = dragged_pdf(info);
    if (!path) return NO;
    push_event(EVENT_OPEN, path, 0);
    return YES;
}

// ------------------------------------------------------------ files from Finder

@interface PEOpenHandler : NSObject
- (void)openDocuments:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply;
@end
@implementation PEOpenHandler
- (void)openDocuments:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    NSAppleEventDescriptor *files = [event paramDescriptorForKeyword:keyDirectObject];
    NSAppleEventDescriptor *first = files.numberOfItems > 0 ? [files descriptorAtIndex:1] : files;
    NSURL *url = first.fileURLValue;
    if (url) push_event(EVENT_OPEN, url.path, 0);
}
@end

// Runs before main. When a PDF starts the app, the file arrives while AppKit is still
// launching, long before there is a window, so the handler has to be there by then.
__attribute__((constructor)) static void prepare(void) {
    @autoreleasepool {
        g_events = [NSMutableArray new];
        // `main` opens the file named on the command line; AppKit shouldn't do it as well.
        [NSUserDefaults.standardUserDefaults registerDefaults:@{@"NSTreatUnknownArgumentsAsOpen" : @"NO"}];
        static PEOpenHandler *handler;
        handler = [PEOpenHandler new];
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *n) {
                                                        (void)n;
                                                        [NSAppleEventManager.sharedAppleEventManager
                                                            setEventHandler:handler
                                                                andSelector:@selector(openDocuments:reply:)
                                                              forEventClass:kCoreEventClass
                                                                 andEventID:kAEOpenDocuments];
                                                    }];
    }
}

// ------------------------------------------------------------------------- window

// The toolkit draws up to the window's top edge, under the close button. Use an ordinary title
// bar instead: it shows the file name, and the window can be moved by it.
static void use_title_bar(NSWindow *window) {
    NSSize size = [window contentRectForFrameRect:window.frame].size;
    window.styleMask &= ~NSWindowStyleMaskFullSizeContentView;
    window.titleVisibility = NSWindowTitleVisible;
    window.titlebarAppearsTransparent = YES; // Shows the background color.
    window.backgroundColor = [NSColor colorWithSRGBRed:0x2a / 255.0 green:0x2b / 255.0 blue:0x33 / 255.0 alpha:1];
    [window setContentSize:size];
}

// The toolkit's own view in the window, the one that receives input.
static NSView *input_view(NSView *view) {
    if ([view conformsToProtocol:@protocol(NSTextInputClient)]) return view;
    for (NSView *child in view.subviews) {
        NSView *found = input_view(child);
        if (found) return found;
    }
    return nil;
}

// Install the handlers on the app's window. Returns a file descriptor that becomes readable
// when there are events, or -1.
int32_t pe_start(void) {
    if (g_pipe[0] >= 0) return g_pipe[0];
    NSWindow *window = NSApp.windows.firstObject;
    NSView *view = input_view(window.contentView);
    if (!view || pipe(g_pipe) != 0) return -1;
    fcntl(g_pipe[0], F_SETFL, O_NONBLOCK);
    fcntl(g_pipe[1], F_SETFL, O_NONBLOCK);
    use_title_bar(window);

    // The toolkit's view class doesn't handle drags, so these are added, not replaced.
    Class cls = object_getClass(view);
    class_addMethod(cls, @selector(draggingEntered:), (IMP)drag_entered, "Q@:@");
    class_addMethod(cls, @selector(draggingExited:), (IMP)drag_exited, "v@:@");
    class_addMethod(cls, @selector(performDragOperation:), (IMP)drag_performed, "c@:@");
    [view registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];

    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMagnify
                                          handler:^NSEvent *(NSEvent *e) {
                                              push_event(EVENT_MAGNIFY, nil, e.magnification);
                                              return e;
                                          }];
    return g_pipe[0];
}

// Take the next event. Returns its kind, or 0 when there is none. An opened file's path goes
// to `out` (its length to `out_len`); a pinch's magnification goes to `value`.
int32_t pe_next_event(uint8_t *out, size_t cap, uint64_t *out_len, double *value) {
    *out_len = 0;
    *value = 0;
    PEEvent *e = g_events.firstObject;
    if (!e) {
        char drained[16];
        while (g_pipe[0] >= 0 && read(g_pipe[0], drained, sizeof drained) > 0) {
        }
        return EVENT_NONE;
    }
    [g_events removeObjectAtIndex:0];
    NSData *path = [e.path dataUsingEncoding:NSUTF8StringEncoding];
    if (path && path.length <= cap) {
        memcpy(out, path.bytes, path.length);
        *out_len = path.length;
    }
    *value = e.value;
    return e.kind;
}

// ------------------------------------------------------------------------- alerts

// 1 = Save, 2 = Don't Save, 0 = Cancel.
int32_t pe_ask_save(const uint8_t *title, size_t title_len, const uint8_t *text, size_t text_len) {
    @autoreleasepool {
        NSAlert *alert = [NSAlert new];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = string_from(title, title_len);
        alert.informativeText = string_from(text, text_len);
        [alert addButtonWithTitle:@"Save"];
        [alert addButtonWithTitle:@"Cancel"];
        NSButton *discard = [alert addButtonWithTitle:@"Don’t Save"];
        discard.keyEquivalent = @"d";
        discard.keyEquivalentModifierMask = NSEventModifierFlagCommand;
        discard.hasDestructiveAction = YES;
        switch ([alert runModal]) {
            case NSAlertFirstButtonReturn: return 1;
            case NSAlertThirdButtonReturn: return 2;
            default: return 0;
        }
    }
}

void pe_show_error(const uint8_t *title, size_t title_len, const uint8_t *text, size_t text_len) {
    @autoreleasepool {
        NSAlert *alert = [NSAlert new];
        alert.alertStyle = NSAlertStyleCritical;
        alert.messageText = string_from(title, title_len);
        alert.informativeText = string_from(text, text_len);
        [alert runModal];
    }
}

// Ask for a password. Returns its length in bytes, or -1 when cancelled.
int64_t pe_ask_password(const uint8_t *title, size_t title_len, const uint8_t *text, size_t text_len, uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSAlert *alert = [NSAlert new];
        alert.messageText = string_from(title, title_len);
        alert.informativeText = string_from(text, text_len);
        [alert addButtonWithTitle:@"Open"];
        [alert addButtonWithTitle:@"Cancel"];
        NSSecureTextField *field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
        field.placeholderString = @"Password";
        alert.accessoryView = field;
        alert.window.initialFirstResponder = field;
        if ([alert runModal] != NSAlertFirstButtonReturn) return -1;
        NSData *typed = [field.stringValue dataUsingEncoding:NSUTF8StringEncoding];
        if (typed.length > cap) return -1;
        memcpy(out, typed.bytes, typed.length);
        return (int64_t)typed.length;
    }
}
